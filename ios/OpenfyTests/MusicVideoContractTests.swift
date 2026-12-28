import AVFoundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import XCTest
@testable import Openfy

final class MusicVideoContractTests: XCTestCase {
    private let song = YouTubeSong(videoId: "songId00001", title: "Demo", artists: ["A"], duration: 8,
                                   artistRefs: [YouTubeArtistRef(id: "artist", name: "A")], videoType: "ATV")
    private let clip = YouTubeSong(videoId: "clipId00001", title: "Demo", artists: ["A"], duration: 12, videoType: "OMV")

    private func fixtureCatalog() -> Catalog {
        Catalog(runtime: ProviderRuntime(sources: {
            ProviderSources(polyfills: "", iosPolyfills: "", bundle: """
              var openfy = {
                resolveMusicVideo: async ({song}) =>
                  song.videoType === 'ATV' && song.artistRefs[0].id === 'artist'
                    ? {videoId:'clipId00001', duration:12, kind:'counterpart'}
                    : {videoId:null, duration:null, kind:null}
              };
              """)
        }))
    }

    private func recording(seconds: Int) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128000
            ])
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44100))
            buffer.frameLength = buffer.frameCapacity
            try XCTUnwrap(buffer.floatChannelData)[0].update(repeating: 0, count: 44100)
            for _ in 0..<seconds { try file.write(from: buffer) }
        }
        return try Data(contentsOf: url)
    }

    @MainActor
    private func waitUntil(timeout: Duration = .seconds(5), file: StaticString = #filePath, line: UInt = #line,
                           _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(condition(), "Timed out after \(timeout)", file: file, line: line)
    }

    /// Real AVPlayer items, two AAC files with different lengths and an in-memory
    /// provider. Observe which resource AVFoundation actually requested.
    @MainActor
    func testSwitchChangesAudioResourceAndPreservesSongQueueAndPausedPosition() async throws {
        let key = "openfy.video.tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let store = PlaybackSessionStore(defaults: defaults)
        let track = Track(song: song)
        store.save(PlaybackSession(queue: [track, Track(song: clip)], index: 0, position: 4,
                                   queueEntryKeys: ["a", "b"], queueContext: "Álbum"))
        let video = MusicVideoPlayer(catalog: fixtureCatalog(), defaults: defaults, network: .unrestricted)
        let files = [song.videoId: try recording(seconds: 8), clip.videoId: try recording(seconds: 12)]
        let loader = YouTubeResourceLoader { id in
            let data = files[id] ?? Data()
            return YouTubeAudioStream(videoId: id, resolve: { requested, _ in
                ResolvedAudio(url: "https://fixture.googlevideo.com/\(requested)", mime: "audio/mp4",
                              bytes: Int64(data.count), expires: 0, resource: requested)
            }, fetch: { _, range in
                data.subdata(in: Int(range.lowerBound)..<Int(range.upperBound))
            })
        }
        let playback = PlaybackController(loader: loader, store: store, musicVideo: video)
        defer { playback.pause() }
        XCTAssertEqual(playback.current, track)
        await video.resolve(track)
        XCTAssertTrue(video.canOffer(track))
        video.setEnabled(true)
        XCTAssertEqual(video.clipID, clip.videoId)
        XCTAssertEqual(playback.audibleTrack?.songId, "youtube:clipId00001")
        XCTAssertEqual(playback.duration, 12)
        XCTAssertEqual(playback.position, 6, accuracy: 0.001)
        XCTAssertEqual(playback.status, .paused)
        XCTAssertNil(playback.videoClock(for: song.videoId))
        // A still is available immediately, independently of the audio item's
        // readiness. Check the actual audio request separately.
        let still = try XCTUnwrap(playback.videoClock(for: clip.videoId))
        XCTAssertFalse(still.playing)
        XCTAssertEqual(still.position, 6, accuracy: 0.001)
        try await waitUntil(timeout: .seconds(20)) { loader.stream(for: self.clip.videoId).current != nil }
        XCTAssertEqual(loader.stream(for: clip.videoId).current?.resource, clip.videoId)
        XCTAssertNil(loader.stream(for: song.videoId).current)
        XCTAssertEqual(playback.current, track)
        XCTAssertEqual(video.queueCard(track).videoId, clip.videoId)
        // This silent H.264 fixture is only six seconds long. Scaling to its
        // container duration instead of reading the shared clock halves every seek.
        playback.seek(to: 2)
        XCTAssertEqual(playback.videoClock(for: clip.videoId)?.position, 2)
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ScreenshotVideo", withExtension: "mp4"))
        let renderer = MusicVideoRenderer(localClip: url)
        #if os(macOS)
        let surface = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        surface.wantsLayer = true
        renderer.layer.frame = surface.bounds
        surface.layer?.addSublayer(renderer.layer)
        let window = MacTestHost.show(surface, size: surface.bounds.size)
        defer { MacTestHost.close(window) }
        #else
        let surface = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        renderer.layer.frame = surface.bounds
        surface.layer.addSublayer(renderer.layer)
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.addSubview(surface)
        #endif
        let task = Task { await renderer.run(id: clip.videoId, cellular: false, video: video, playback: playback) }
        defer {
            task.cancel()
            renderer.stop()
            surface.removeFromSuperview()
        }
        let picture = try XCTUnwrap(renderer.layer.player)
        XCTAssertTrue(picture.isMuted)
        try await waitUntil(timeout: .seconds(20)) { renderer.state == .displaying }
        try await waitUntil { abs(picture.currentTime().seconds - 2) < 0.08 }
        playback.seek(to: 3)
        try await waitUntil { abs(picture.currentTime().seconds - 3) < 0.08 }
        playback.play()
        try await waitUntil(timeout: .seconds(20)) {
            guard let clock = playback.videoClock(for: self.clip.videoId) else { return false }
            return clock.playing && clock.position > 3.4 && picture.rate > 0
        }
        try await waitUntil {
            guard let clock = playback.videoClock(for: self.clip.videoId) else { return false }
            return clock.playing && abs(clock.position - picture.currentTime().seconds) < 0.4
        }
        playback.pause()
        try await waitUntil { picture.rate == 0 && abs(picture.currentTime().seconds - playback.position) < 0.08 }
        task.cancel()
        renderer.stop()
        XCTAssertNil(picture.currentItem)
        XCTAssertEqual(playback.audibleTrack?.videoId, clip.videoId)
        playback.seek(to: 9)
        XCTAssertEqual(playback.songPosition, 6, accuracy: 0.001)
        playback.save(force: true)
        let persisted = await store.restore()
        let saved = try XCTUnwrap(persisted)
        XCTAssertEqual(saved.position, 6, accuracy: 0.001)
        XCTAssertEqual(saved.queueEntryKeys, ["a", "b"])
        XCTAssertEqual(saved.queueContext, "Álbum")
        XCTAssertEqual(saved.queue.first, track)
        video.setEnabled(false)
        XCTAssertEqual(playback.position, 6, accuracy: 0.001)
        XCTAssertEqual(playback.duration, 8)
        XCTAssertEqual(playback.status, .paused)
        try await waitUntil { loader.stream(for: self.song.videoId).current != nil }
        XCTAssertEqual(loader.stream(for: song.videoId).current?.resource, song.videoId)
        playback.play()
        try await waitUntil { playback.status == .playing }
        // A sample taken before a jump must not bring the progress back, whatever moment the jump is asked at.
        for (turn, target) in [1.0, 2, 3, 4, 5].enumerated() {
            try await Task.sleep(for: .milliseconds(150 + turn * 70))
            playback.seek(to: target)
            for _ in 0..<60 {
                XCTAssertGreaterThan(playback.position, target - 0.05)
                try await Task.sleep(for: .milliseconds(2))
            }
        }
        video.setEnabled(true)
        try await waitUntil { playback.videoClock(for: self.clip.videoId)?.playing == true }
        XCTAssertEqual(playback.audibleTrack?.videoId, clip.videoId)
        XCTAssertEqual(playback.duration, 12)
        playback.pause()
        video.failedPlayback(of: "oldClip0001")
        XCTAssertEqual(video.clipID, clip.videoId)
        video.failedPlayback(of: clip.videoId)
        XCTAssertEqual(video.stage, .failed)
        XCTAssertEqual(video.queueCard(track).kind, .audio)
        XCTAssertEqual(playback.audibleTrack, track)
        XCTAssertEqual(playback.status, .paused)
        video.retry()
        XCTAssertEqual(video.clipID, clip.videoId)
        video.networkChanged(.offline)
        XCTAssertEqual(video.stage, .song)
        XCTAssertEqual(playback.audibleTrack, track)
        XCTAssertEqual(playback.status, .paused)
    }

    func testVideoQueueUsesSharedScrollGeometry() throws {
        struct Offset: Decodable {
            let scrollOffset, viewportHeight: Double
            let expected: Bool
        }
        struct Columns: Decodable {
            let containerWidth: Double
            let expected: Int
        }
        struct Target: Decodable {
            let viewportHeight, expected: Double
        }
        struct Scroll: Decodable {
            let isRevealed: [Offset]
            let gridColumns: [Columns]
            let revealOffset: [Target]
        }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "video-scroll-contract", withExtension: "json", subdirectory: "fixtures"
        ))
        let contract = try JSONDecoder().decode(Scroll.self, from: Data(contentsOf: url))
        for item in contract.isRevealed {
            XCTAssertEqual(MusicVideoSync.queueRevealed(offset: item.scrollOffset, height: item.viewportHeight), item.expected)
        }
        for item in contract.gridColumns {
            XCTAssertEqual(MusicVideoSync.columns(width: item.containerWidth), item.expected)
        }
        for item in contract.revealOffset {
            XCTAssertEqual((item.viewportHeight * MusicVideoSync.revealFraction).rounded(), item.expected)
        }
    }

    @MainActor
    func testVideoQueueSelfPlaybackAndNewSongQueue() async throws {
        let key = "openfy.video.queue.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let catalog = fixtureCatalog()
        let video = MusicVideoPlayer(catalog: catalog, defaults: defaults, network: .unrestricted)
        let playback = PlaybackController(loader: YouTubeResourceLoader(catalog: catalog),
                                          store: PlaybackSessionStore(defaults: defaults), musicVideo: video)
        let second = YouTubeSong(videoId: "clipId00002", title: "B", artists: [], videoType: "OMV")
        video.open(second, in: [clip, second], playback: playback)
        XCTAssertEqual(playback.index, 1)
        XCTAssertEqual(playback.queue.count, 2)
        XCTAssertEqual(video.clipID, second.videoId)
        XCTAssertEqual(playback.current, playback.audibleTrack)
        playback.previous()
        XCTAssertEqual(video.clipID, clip.videoId)
        video.failedPlayback(of: clip.videoId)
        XCTAssertEqual(playback.audibleTrack, Track(song: clip))
        playback.next()
        XCTAssertEqual(video.clipID, second.videoId)
        playback.previous()
        XCTAssertEqual(video.stage, .song)
        playback.play([Track(song: song)])
        XCTAssertFalse(video.isEnabled)
        XCTAssertEqual(playback.audibleTrack, Track(song: song))
        playback.pause()
    }

    @MainActor
    func testDirectClipAudioFailureOffersRetryInsteadOfWaitingForVideoClock() async throws {
        let key = "openfy.video.failure.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let video = MusicVideoPlayer(catalog: fixtureCatalog(), defaults: defaults, network: .unrestricted)
        let loader = YouTubeResourceLoader { id in
            YouTubeAudioStream(videoId: id, resolve: { _, _ in throw AudioStreamError.resolveFailed },
                               fetch: { _, _ in throw AudioStreamError.resolveFailed })
        }
        let playback = PlaybackController(loader: loader, store: PlaybackSessionStore(defaults: defaults), musicVideo: video)
        defer { playback.pause() }
        video.open(clip, in: [clip], playback: playback)
        try await waitUntil { video.stage == .failed }
        guard case .failed = playback.status else { return XCTFail("Missing audio failure") }
        video.retry()
        XCTAssertEqual(video.clipID, clip.videoId)
        XCTAssertTrue(playback.isPlaying)
        try await waitUntil { video.stage == .failed }
        XCTAssertEqual(playback.current, Track(song: clip))
    }

    @MainActor
    func testLateOrCancelledDiscoveryCannotReplaceSongAudio() async throws {
        let key = "openfy.video.late.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let catalog = fixtureCatalog()
        let track = Track(song: song)
        let store = PlaybackSessionStore(defaults: defaults)
        store.save(PlaybackSession(queue: [track], index: 0, position: 6))
        let video = MusicVideoPlayer(catalog: catalog, defaults: defaults, network: .unrestricted)
        let playback = PlaybackController(loader: YouTubeResourceLoader(catalog: catalog), store: store, musicVideo: video)
        video.startQueue(videoMode: true)
        XCTAssertNil(video.select(track))
        try await waitUntil { video.stage != .loading }
        XCTAssertEqual(video.stage, .song)
        XCTAssertEqual(playback.audibleTrack, track)
        video.setEnabled(false)
        XCTAssertTrue(video.canOffer(track))
        let other = Track(videoId: "songId00002", title: "B", artists: [], album: nil, artwork: nil,
                          duration: 8, videoType: "ATV", artistRefs: song.artistRefs)
        playback.play([other])
        video.setEnabled(true)
        playback.play([track])
        playback.pause()
        await video.resolve(other)
        XCTAssertEqual(playback.current, track)
        XCTAssertEqual(playback.audibleTrack, track)
        XCTAssertEqual(video.stage, .song)
    }

    func testVideoCardDecodesViewsAndFormatsMetadata() throws {
        let json = """
        {"videos":[{"videoId":"fixtureV001","title":"Mar","artists":[" A ","","B"],
                    "duration":3723.8,"views":" 12 M de vistas "}]}
        """
        let page = try JSONDecoder().decode(VideoPage.self, from: Data(json.utf8))
        let song = try XCTUnwrap(page.videos.first)
        let search = VideoCardMetadata(song, artistShelf: false)
        XCTAssertEqual(search.duration, "1:02:03")
        XCTAssertEqual(search.subtitle, "A, B · 12 M de vistas")
        XCTAssertEqual(VideoCardMetadata(song, artistShelf: true).subtitle, "12 M de vistas")
    }

    func testVideoCardsHandleMissingMetadata() {
        for duration: Double? in [nil, 0, -4, .infinity, .nan, .greatestFiniteMagnitude] {
            let song = YouTubeSong(videoId: "fixtureV002", title: "Mar", artists: ["A"], duration: duration)
            let meta = VideoCardMetadata(song, artistShelf: true)
            XCTAssertNil(meta.duration)
            XCTAssertEqual(meta.subtitle, "A")
        }
        let song = YouTubeSong(videoId: "fixtureV003", title: "Mar", artists: [], duration: 210, views: "123 vistas")
        XCTAssertEqual(VideoCardMetadata(song, artistShelf: false).subtitle, "123 vistas")
        XCTAssertEqual(VideoCardMetadata(song, artistShelf: false).duration, "3:30")
    }

    private struct Fixture: Decodable {
        struct Constants: Decodable {
            let retries: Int
            let retryDelaysMs: [Int]
            let hideControlsMs, firstFrameTimeoutMs, retryFrameTimeoutMs: Int
            let seekLeadSeconds, lateSwitchSeconds: Double
        }
        struct Mapping: Decodable {
            let name: String
            let position, expected: Double
            let from, to: Double?
        }
        struct Drift: Decodable {
            struct Expected: Decodable {
                let action: String
                let rate, to: Double?
            }
            let audio, video: Double
            let expected: Expected
        }
        struct SelfVideo: Decodable {
            enum CodingKeys: String, CodingKey { case videoType, expected = "self" }
            let videoType: String?
            let expected: Bool
        }
        struct LateSwitch: Decodable {
            enum CodingKeys: String, CodingKey { case position, expected = "switch" }
            let position: Double
            let expected: Bool
        }
        struct Controls: Decodable {
            let overlay, idle, playing, queueOpen, hidden: Bool
        }
        struct Failure: Decodable {
            let name, songVideoId, audibleVideoId: String
            let songDuration, audibleDuration: Double?
            let position: Double
            let expected: MusicVideoSync.Recovery?
        }
        struct Match: Decodable {
            let name: String
            let match, expected: MusicVideoMatch?
            let failed: Set<String>
        }
        struct Queue: Decodable {
            let name, source: String
            let videoType, songVideoId, matchVideoId: String?
            let resolved: Bool
            let failed: Set<String>
            let expected: MusicVideoSync.QueueCard
        }
        let constants: Constants
        let mapPosition: [Mapping]
        let drift: [Drift]
        let selfVideo: [SelfVideo]
        let lateSwitch: [LateSwitch]
        let controlsHidden: [Controls]
        let failureRecovery: [Failure]
        let usableMatch: [Match]
        let queueCard: [Queue]
    }

    func testSharedContract() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "music-video-contract", withExtension: "json", subdirectory: "fixtures"
        ))
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN"
        )
        let fixture = try decoder.decode(Fixture.self, from: Data(contentsOf: url))
        let constants = fixture.constants
        XCTAssertEqual(MusicVideoSync.retries, constants.retries)
        XCTAssertEqual(MusicVideoSync.retryDelaysMs, constants.retryDelaysMs)
        XCTAssertEqual(MusicVideoSync.hideControlsMs, constants.hideControlsMs)
        XCTAssertEqual(MusicVideoSync.seekLeadSeconds, constants.seekLeadSeconds)
        XCTAssertEqual(MusicVideoSync.firstFrameTimeoutMs, constants.firstFrameTimeoutMs)
        XCTAssertEqual(MusicVideoSync.retryFrameTimeoutMs, constants.retryFrameTimeoutMs)
        XCTAssertEqual(MusicVideoSync.lateSwitchSeconds, constants.lateSwitchSeconds)
        for item in fixture.mapPosition {
            XCTAssertEqual(MusicVideoSync.mapPosition(item.position, from: item.from, to: item.to),
                           item.expected, accuracy: 0.000001, item.name)
        }
        for item in fixture.drift {
            let drift = MusicVideoSync.drift(audio: item.audio, video: item.video)
            switch item.expected.action {
            case "none": XCTAssertEqual(drift, .none)
            case "nudge": XCTAssertEqual(drift, .nudge(try XCTUnwrap(item.expected.rate)))
            case "seek": XCTAssertEqual(drift, .seek(try XCTUnwrap(item.expected.to)))
            default: XCTFail("Unexpected drift action")
            }
        }
        for item in fixture.selfVideo {
            XCTAssertEqual(MusicVideoSync.isSelfVideo(item.videoType), item.expected)
        }
        for item in fixture.lateSwitch {
            XCTAssertEqual(MusicVideoSync.shouldLateSwitch(item.position), item.expected)
        }
        for item in fixture.controlsHidden {
            XCTAssertEqual(MusicVideoSync.controlsHidden(overlay: item.overlay, idle: item.idle,
                                                         playing: item.playing, queueOpen: item.queueOpen), item.hidden)
        }
        for item in fixture.failureRecovery {
            let recovery = MusicVideoSync.failureRecovery(
                songVideoId: item.songVideoId, songDuration: item.songDuration,
                audibleVideoId: item.audibleVideoId, audibleDuration: item.audibleDuration, position: item.position
            )
            XCTAssertEqual(recovery, item.expected, item.name)
        }
        for item in fixture.usableMatch {
            XCTAssertEqual(MusicVideoSync.usableMatch(item.match, failed: item.failed), item.expected, item.name)
        }
        for item in fixture.queueCard {
            let card = MusicVideoSync.queueCard(source: item.source, videoType: item.videoType,
                                                songVideoId: item.songVideoId, resolved: item.resolved,
                                                matchVideoId: item.matchVideoId, failed: item.failed)
            XCTAssertEqual(card, item.expected, item.name)
        }
    }

    @MainActor
    func testPendingPlaybackCanBePausedAndMissingStageDoesNotBlockAudio() async throws {
        let suite = "openfy.video.gate.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let video = MusicVideoPlayer(catalog: fixtureCatalog(), defaults: defaults, network: .unrestricted)
        let data = try recording(seconds: 8)
        let loader = YouTubeResourceLoader { key in
            YouTubeAudioStream(videoId: key, resolve: { _, _ in
                ResolvedAudio(url: "https://fixture.googlevideo.com/audio", mime: "audio/mp4",
                              bytes: Int64(data.count), expires: 0, resource: key)
            }, fetch: { _, range in data.subdata(in: Int(range.lowerBound)..<Int(range.upperBound)) })
        }
        let playback = PlaybackController(loader: loader, store: PlaybackSessionStore(defaults: defaults), musicVideo: video)
        defer { playback.pause() }
        video.open(clip, in: [clip], playback: playback)
        XCTAssertTrue(playback.waitingForVideo)
        playback.pause()
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertFalse(playback.waitingForVideo)
        XCTAssertEqual(playback.status, .paused)
        video.open(clip, in: [clip], playback: playback)
        try await waitUntil(timeout: .seconds(20)) { playback.status == .playing }
        XCTAssertFalse(playback.waitingForVideo)
        let clock = try XCTUnwrap(playback.videoClock(for: clip.videoId))
        XCTAssertTrue(clock.playing)
    }

    func testVideoFallbackOnlyRacesASlowPendingStart() {
        XCTAssertFalse(MusicVideoSync.shouldRaceVideo(waiting: true, ready: false, elapsed: .milliseconds(1499)))
        XCTAssertTrue(MusicVideoSync.shouldRaceVideo(waiting: true, ready: false, elapsed: .milliseconds(1500)))
        XCTAssertFalse(MusicVideoSync.shouldRaceVideo(waiting: false, ready: false, elapsed: .seconds(2)))
        XCTAssertFalse(MusicVideoSync.shouldRaceVideo(waiting: true, ready: true, elapsed: .seconds(2)))
    }

    func testVideoWaitUsesFrameBudgetOnlyWhileAttached() {
        XCTAssertEqual(MusicVideoSync.startWaitMs(attached: false), 800)
        XCTAssertEqual(MusicVideoSync.startWaitMs(attached: true), MusicVideoSync.firstFrameTimeoutMs)
    }

    func testVideoRangeRequiresEveryRequestedByte() throws {
        var buffer = ProviderHTTP.BoundedBuffer(limit: 4)
        for chunk in [Data(), Data([1, 2, 3])] {
            try buffer.append(chunk)
            XCTAssertThrowsError(try buffer.completedVideoRange()) { error in
                XCTAssertEqual(error as? AudioStreamError, .truncated)
            }
        }
        try buffer.append(Data([4]))
        XCTAssertEqual(try buffer.completedVideoRange(), Data([1, 2, 3, 4]))
        XCTAssertThrowsError(try buffer.append(Data([5])))
    }

    func testConstraintsTakePrecedenceOverConsent() {
        for consent in [true, false] {
            XCTAssertEqual(MusicVideoPlayer.access(for: .checking, consent: consent), .checking)
            XCTAssertEqual(MusicVideoPlayer.access(for: .offline, consent: consent), .offline)
            XCTAssertEqual(MusicVideoPlayer.access(for: .constrained, consent: consent), .constrained)
            XCTAssertEqual(MusicVideoPlayer.access(for: .unrestricted, consent: consent), .stream(cellular: false))
        }
        XCTAssertEqual(MusicVideoPlayer.access(for: .cellular, consent: false), .consent)
        XCTAssertEqual(MusicVideoPlayer.access(for: .cellular, consent: true), .stream(cellular: true))
    }

    func testVideoProviderUsesCursorSongQualityAndRenewal() async throws {
        let runtime = ProviderRuntime(sources: {
            ProviderSources(polyfills: "", iosPolyfills: "", bundle: """
            const video = {videoId:'abcdefghijk', title:'Demo', artists:['A'], videoType:'OMV'};
            var openfy = {
              searchVideos: async p => ({videos:[video], nextCursor:p.query + p.cursor}),
              artistVideos: async p => ({videos:[video], nextCursor:p.id + p.cursor}),
              resolveMusicVideo: async p => ({videoId:p.song.videoId, duration:123, kind:'self'}),
              resolveVideo: async p => ({
                url: p.id === 'bad' ? 'https://googlevideo.com.invalid/x' : 'https://rr.googlevideo.com/x',
                mime:'video/mp4; codecs="avc1.4d401e"', bytes:12345, expires:100,
                resource:p.id + ':' + p.quality + ':' + p.renew
              })
            };
            """)
        })
        let catalog = Catalog(runtime: runtime)
        let search = try await catalog.searchVideos("demo", cursor: "-2")
        XCTAssertEqual(search.nextCursor, "demo-2")
        let shelf = try await catalog.artistVideos("artist", cursor: "-3")
        XCTAssertEqual(shelf.nextCursor, "artist-3")
        XCTAssertEqual(search.videos, shelf.videos)
        let song = try XCTUnwrap(search.videos.first)
        let match = try await catalog.resolveMusicVideo(song)
        XCTAssertEqual(match.videoId, song.videoId)
        let cellular = try await catalog.resolveVideo(song.videoId, cellular: true, renew: false)
        XCTAssertEqual(cellular.resource, "abcdefghijk:360:false")
        let wifi = try await catalog.resolveVideo(song.videoId, cellular: false, renew: true)
        XCTAssertEqual(wifi.resource, "abcdefghijk:1080:true")
        do {
            _ = try await catalog.resolveVideo("bad", cellular: false, renew: false)
            XCTFail("Unexpected host accepted")
        } catch ProviderError.invalidResponse {}
    }
}

#if OPENFY_VIDEO_PERF
// Explicit simulator measurement only. No signed URLs, response bodies or user library data in results.
private actor VideoAccessProbe {
    private(set) var result = "noResponse"
    func observe(_ response: String) {
        guard let outer = try? JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any],
              let encoded = outer["base64"] as? String, let bytes = Data(base64Encoded: encoded),
              let body = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let playability = body["playabilityStatus"] as? [String: Any],
              let code = playability["status"] as? String else { return }
        result = ["OK", "LOGIN_REQUIRED", "ERROR", "UNPLAYABLE", "AGE_CHECK_REQUIRED"].contains(code) ? code : "other"
    }
    func reset() { result = "noResponse" }
}

extension MusicVideoContractTests {
    @MainActor
    func testYouTubeVideoTiming() async throws {
        let access = VideoAccessProbe()
        let catalog = Catalog(runtime: ProviderRuntime(http: { request in
            let response = try await ProviderHTTP.shared.perform(request)
            if request.contains("/player") { await access.observe(response) }
            return response
        }))
        for id in ["4NRXx6U8ABQ", "kJQP7kiw5Fk", "JGwWNGJdvx8"] {
            await access.reset()
            try await measureClip(id: id, catalog: catalog, local: false, access: access)
            if await access.result == "LOGIN_REQUIRED" { break }
        }
    }

    @MainActor
    func testControlledVideoTiming() async throws {
        let access = VideoAccessProbe()
        for id in ["lab00000001", "lab00000002", "lab00000003"] {
            try await measureClip(id: id, catalog: fixtureCatalog(), local: true, access: access)
        }
    }

    @MainActor
    private func measureClip(id: String, catalog: Catalog, local: Bool, access: VideoAccessProbe) async throws {
        let key = "openfy.timing.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let video = MusicVideoPlayer(catalog: catalog, defaults: defaults, network: .unrestricted)
        let loader: YouTubeResourceLoader
        let url: URL?
        if local {
            let data = try recording(seconds: 10)
            loader = YouTubeResourceLoader { key in
                YouTubeAudioStream(videoId: key, resolve: { _, _ in
                    try await Task.sleep(for: .milliseconds(100))
                    return ResolvedAudio(url: "https://fixture.googlevideo.com/audio", mime: "audio/mp4",
                                         bytes: Int64(data.count), expires: 0, resource: key)
                }, fetch: { _, range in data.subdata(in: Int(range.lowerBound)..<Int(range.upperBound)) })
            }
            url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ScreenshotVideo", withExtension: "mp4"))
        } else {
            loader = YouTubeResourceLoader(catalog: catalog)
            url = nil
        }
        let playback = PlaybackController(loader: loader, store: PlaybackSessionStore(defaults: defaults), musicVideo: video)
        let renderer = MusicVideoRenderer(localClip: url)
        let picture = try XCTUnwrap(renderer.layer.player)
        #if os(macOS)
        let surface = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        surface.wantsLayer = true
        renderer.layer.frame = surface.bounds
        surface.layer?.addSublayer(renderer.layer)
        let window = MacTestHost.show(surface, size: surface.bounds.size)
        defer { MacTestHost.close(window) }
        #else
        let surface = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        renderer.layer.frame = surface.bounds
        surface.layer.addSublayer(renderer.layer)
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.addSubview(surface)
        #endif
        let song = YouTubeSong(videoId: id, title: "Timing", artists: ["Openfy"], duration: local ? 10 : 240, videoType: "OMV")
        var result: [String: Any] = ["id": id, "local": local]
        var drift: [Int] = []
        let start = ProcessInfo.processInfo.systemUptime
        video.open(song, in: [song], playback: playback)
        let task = Task { @MainActor in
            if local { try? await Task.sleep(for: .milliseconds(400)) }
            guard !Task.isCancelled else { return }
            await renderer.run(id: id, cellular: false, video: video, playback: playback)
        }
        defer { task.cancel(); renderer.stop(); playback.pause(); surface.removeFromSuperview() }
        var previous = playback.status
        while true {
            let ms = Int(1000 * (ProcessInfo.processInfo.systemUptime - start))
            if ms >= (local ? 8500 : 15000) { break }
            if playback.status != previous {
                previous = playback.status
                renderer.synchronize(playback)
            }
            if case .failed = playback.status { result["audioFailure"] = true; break }
            if video.stage == .failed { result["videoFailure"] = true; break }
            let seconds = picture.currentTime().seconds
            if renderer.layer.isReadyForDisplay && result["frame"] == nil { result["frame"] = ms }
            if renderer.state == .displaying && result["visible"] == nil { result["visible"] = ms }
            if picture.timeControlStatus == .playing && seconds > 0 && result["video"] == nil { result["video"] = ms }
            if let audio = playback.videoClock(for: id), audio.playing && audio.position > 0 {
                if result["audio"] == nil { result["audio"] = ms }
                if let t = result["audio"] as? Int {
                    if seconds.isFinite && ms - t >= 500 { drift.append(Int(abs(audio.position - seconds) * 1000)) }
                    if ms - t >= 4000 { break }
                }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let code = await access.result
        result["provider"] = local ? "local" : code
        result["duration"] = Int(1000 * (ProcessInfo.processInfo.systemUptime - start))
        result["samples"] = drift.count
        if !drift.isEmpty {
            drift.sort()
            result["median"] = drift[drift.count / 2]
            result["p95"] = drift[drift.count * 95 / 100]
        }
        let json = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        let report = XCTAttachment(string: String(decoding: json, as: UTF8.self))
        report.name = "video-perf-\(id)"
        report.lifetime = .keepAlways
        add(report)
    }
}
#endif

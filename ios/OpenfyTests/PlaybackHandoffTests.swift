import AVFoundation
#if os(macOS)
import MediaPlayer
#endif
import XCTest
@testable import Openfy

enum PlaybackTestTone {
    static func write(seconds: Int = 8) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        do {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
            buffer.frameLength = buffer.frameCapacity
            let lane = try XCTUnwrap(buffer.floatChannelData)[0]
            for i in 0..<48_000 { lane[i] = Float(0.05 * sin(Double(i) * .pi / 24)) }
            for _ in 0..<seconds { try file.write(from: buffer) }
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}

@MainActor
final class PlaybackHandoffTests: XCTestCase {
    private let fileHash = String(repeating: "a", count: 64)

    private func controller(video: MusicVideoPlayer? = nil) throws -> PlaybackController {
        let key = "openfy.handoff.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        let store = PlaybackSessionStore(defaults: defaults)
        let song = Track(videoId: "", title: "Fixture", artists: [], album: nil, artwork: "/private/image",
                         duration: 8, songId: "portable:" + fileHash, source: "local", localPath: "/private/song")
        store.save(PlaybackSession(queue: [song], index: 0, position: 1, queueEntryKeys: ["first"],
                                   origin: .album(id: "album", title: "Fixture", subtitle: "", artwork: "/private/album")))
        addTeardownBlock {
            _ = await store.restore()
            defaults.removePersistentDomain(forName: key)
        }
        return PlaybackController(loader: YouTubeResourceLoader(catalog: Catalog(runtime: ProviderRuntime())),
                                  store: store, mixSettings: MixSettings(defaults: defaults), musicVideo: video)
    }

    func testStoredPositionAdvancesWithoutRewritingTheQueue() async throws {
        let name = "openfy.session.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PlaybackSessionStore(defaults: defaults)
        let song = Track(videoId: "cat11111111", title: "Fixture", artists: [], album: nil, artwork: nil, duration: 200)
        store.save(PlaybackSession(queue: [song, song], index: 0, position: 1, queueEntryKeys: ["a", "b"], origin: nil))
        _ = await store.restore()
        let record = defaults.data(forKey: store.key)
        store.save(PlaybackSession(queue: [song, song], index: 0, position: 42, queueEntryKeys: ["a", "b"], origin: nil))
        let moved = await PlaybackSessionStore(defaults: defaults).restore()
        XCTAssertEqual(moved?.position, 42)
        XCTAssertEqual(defaults.data(forKey: store.key), record)
        store.save(PlaybackSession(queue: [song, song], index: 1, position: 3, queueEntryKeys: ["a", "b"], origin: nil))
        let next = await PlaybackSessionStore(defaults: defaults).restore()
        XCTAssertEqual(next?.index, 1)
        XCTAssertEqual(next?.position, 3)
        store.save(nil)
        let empty = await PlaybackSessionStore(defaults: defaults).restore()
        XCTAssertNil(empty)
    }

    func testSnapshotKeepsEntryKeysAndNeverExportsPaths() throws {
        let player = try controller()
        defer { player.close() }
        let revision = player.queueRevision
        let song = try XCTUnwrap(player.current)
        player.addToQueue([song, song])
        XCTAssertGreaterThan(player.queueRevision, revision)
        let added = player.queueRevision
        player.moveUpcoming(fromOffsets: IndexSet(integer: 0), toOffset: 2)
        XCTAssertGreaterThan(player.queueRevision, added)
        let moved = player.queueRevision
        player.removeUpcoming(id: try XCTUnwrap(player.upcoming.first).id)
        XCTAssertGreaterThan(player.queueRevision, moved)
        player.setSleepAtTrackEnd()
        let snapshot = player.handoffSnapshot()
        XCTAssertTrue(snapshot.sleepAtTrackEnd)
        XCTAssertNil(snapshot.sleepEndsAtMs)
        XCTAssertTrue(snapshot.isValid)
        let entry = try XCTUnwrap(ListeningEntryCodec.trackEntry(for: song))
        XCTAssertEqual(entry.trackKey, "portable:" + fileHash)
        XCTAssertFalse(entry.entryJson.contains("private"))
        XCTAssertEqual(Set(snapshot.session.queueEntryKeys ?? []).count, 2)
        let payload = try JSONEncoder().encode(snapshot)
        XCTAssertFalse(String(decoding: payload, as: UTF8.self).contains("private"))
        XCTAssertEqual(try JSONDecoder().decode(PlaybackHandoff.self, from: payload), snapshot)
    }

    func testRejectsBrokenSessionAndUnresolvedSource() async throws {
        let player = try controller()
        defer { player.close() }
        var offer = player.handoffSnapshot()
        offer.session.queueEntryKeys = []
        XCTAssertFalse(offer.isValid)
        offer = player.handoffSnapshot()
        offer.session.position = .nan
        XCTAssertFalse(offer.isValid)
        offer = player.handoffSnapshot()
        offer.session.queue[0] = Track(videoId: "", title: "Fixture", artists: [], album: nil,
                                       artwork: nil, duration: 8, songId: "portable:invalid", source: "local")
        XCTAssertFalse(offer.isValid)
        offer = player.handoffSnapshot()
        offer.session.index = Int.max
        XCTAssertFalse(offer.isValid)
        do {
            try await player.prepareHandoff(player.handoffSnapshot())
            XCTFail("An unresolved hash cannot play")
        } catch { XCTAssertEqual((error as? URLError)?.code, .resourceUnavailable) }
        XCTAssertEqual(player.status, .paused)
    }

    func testSilentPreparationCancellationCommitAndRelease() async throws {
        let url = try await PlaybackTestTone.write()
        defer { try? FileManager.default.removeItem(at: url) }
        let player = try controller()
        defer { player.close() }
        let expected = fileHash
        player.handoffFile = { $0 == expected ? url : nil }
        var offer = player.handoffSnapshot()
        offer.carriedMs = 2_000
        offer.carriedQualified = true
        offer.sleepAtTrackEnd = true
        let original = player.activeDeck
        try await player.prepareHandoff(offer)
        XCTAssertTrue(original === player.activeDeck)
        XCTAssertEqual(original.rate, 0)
        player.cancelHandoff()
        do {
            try await player.commitHandoff(position: 2, playing: true)
            XCTFail("Cancelled preparation committed")
        } catch { XCTAssertEqual((error as? URLError)?.code, .resourceUnavailable) }
        try await player.prepareHandoff(offer)
        try await player.commitHandoff(position: 2, playing: false)
        XCTAssertEqual(player.status, .paused)
        #if os(macOS)
        XCTAssertFalse(player.hasPlaybackActivity)
        XCTAssertEqual(MPNowPlayingInfoCenter.default().playbackState, .paused)
        #endif
        XCTAssertEqual(player.position, 2, accuracy: 0.05)
        XCTAssertEqual(player.handoffSnapshot().carriedMs, 2_000)
        XCTAssertTrue(player.handoffSnapshot().carriedQualified)
        try await player.prepareHandoff(offer)
        try await player.commitHandoff(position: 3, playing: true)
        XCTAssertEqual(player.activeDeck.timeControlStatus, .playing)
        XCTAssertTrue(player.sleepAtTrackEnd)
        #if os(macOS)
        XCTAssertTrue(player.hasPlaybackActivity)
        XCTAssertEqual(MPNowPlayingInfoCenter.default().playbackState, .playing)
        #endif
        player.releaseForHandoff()
        #if os(macOS)
        XCTAssertFalse(player.hasPlaybackActivity)
        XCTAssertEqual(MPNowPlayingInfoCenter.default().playbackState, .paused)
        #endif
        XCTAssertEqual(player.activeDeck.rate, 0)
        XCTAssertEqual(player.status, .paused)
        XCTAssertFalse(player.sleepAtTrackEnd)
        XCTAssertEqual(player.queue.count, 1)
        XCTAssertEqual(player.handoffSnapshot().carriedMs, 0)
    }

    func testExpiredSleepTimerRestoresPaused() async throws {
        let url = try await PlaybackTestTone.write()
        defer { try? FileManager.default.removeItem(at: url) }
        let player = try controller()
        defer { player.close() }
        player.handoffFile = { _ in url }
        var offer = player.handoffSnapshot()
        offer.sleepEndsAtMs = offer.sampledAtMs - 1
        try await player.prepareHandoff(offer)
        try await player.commitHandoff(position: 2, playing: true)
        XCTAssertEqual(player.status, .paused)
        XCTAssertEqual(player.activeDeck.rate, 0)
        XCTAssertNil(player.sleepTimerEnd)
    }

    #if os(macOS)
    func testVideoFollowsMasterGainWithoutDuplicatingAudio() throws {
        let video = MusicVideoPlayer(catalog: Catalog(runtime: ProviderRuntime()), network: .offline)
        let player = try controller(video: video)
        defer { player.close() }
        let renderer = MusicVideoRenderer()
        player.setVolume(0.35)
        video.attach(renderer)
        let picture = try XCTUnwrap(renderer.layer.player)
        XCTAssertEqual(picture.volume, 0.35, accuracy: 0.001)
        player.setMuted(true)
        XCTAssertEqual(picture.volume, 0)
        player.setVolume(0.7)
        player.setMuted(false)
        XCTAssertEqual(picture.volume, player.activeDeck.volume, accuracy: 0.001)
        XCTAssertTrue(picture.isMuted)
    }
    #endif

    func testMasterFaderPreservesMuteAndRejectsNonFiniteValues() throws {
        let player = try controller()
        defer { player.close() }
        player.setVolume(2)
        XCTAssertEqual(player.volume, 1)
        player.setVolume(-1)
        #if os(macOS)
        XCTAssertEqual(player.volume, 0)
        player.setVolume(0.35)
        player.setVolume(.nan)
        XCTAssertEqual(player.activeDeck.volume, 0.35, accuracy: 0.001)
        player.setMuted(true)
        player.setVolume(0.75)
        XCTAssertEqual(player.activeDeck.volume, 0)
        player.setMuted(false)
        XCTAssertEqual(player.activeDeck.volume, 0.75, accuracy: 0.001)
        #else
        player.setMuted(true)
        XCTAssertFalse(player.isMuted)
        XCTAssertEqual(player.volume, 1)
        #endif
    }
}

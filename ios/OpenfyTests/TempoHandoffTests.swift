import AVFoundation
import XCTest
@testable import Openfy

@MainActor
final class TempoHandoffTests: XCTestCase {
    private func toneFile(seconds: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128000
        ])
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44100))
        buffer.frameLength = buffer.frameCapacity
        let samples = try XCTUnwrap(buffer.floatChannelData)[0]
        for i in 0..<44100 { samples[i] = Float(0.05 * sin(Double(i) * 2 * .pi * 440 / 44100)) }
        for _ in 0..<seconds { try file.write(from: buffer) }
        return url
    }

    private func deck(_ url: URL) -> AVPlayer {
        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = .spectral
        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = false
        return player
    }

    func testOnlyAnUnexpectedStopAfterTheHandoffIsResumed() {
        func resumes(_ elapsed: Double?, _ attempts: Int = 0, ready: Bool = true, remaining: Double = 180) -> Bool {
            PlaybackController.resumesHandoff(elapsed: elapsed, attempts: attempts, ready: ready, remaining: remaining)
        }
        XCTAssertTrue(resumes(0.1))
        XCTAssertTrue(resumes(1.9, 1))
        XCTAssertTrue(resumes(0.1, remaining: .nan), "The length may still be unknown")
        XCTAssertFalse(resumes(nil), "No handoff")
        XCTAssertFalse(resumes(2))
        XCTAssertFalse(resumes(0.1, 2))
        XCTAssertFalse(resumes(0.1, ready: false))
        XCTAssertFalse(resumes(1, remaining: 0.2), "The song ended")
    }

    func testStartAlignsBothDecksWhenTheFadeBegins() throws {
        for rate in [0.94, 1.0, 1.06] {
            let start = try XCTUnwrap(TempoHandoff.startHost(now: 100, position: 20, rate: rate, cue: 23, settle: 0.4))
            let fade = start + 0.4
            XCTAssertEqual(20 + (fade - 100) * rate, 23.4, accuracy: 1e-9)
        }
    }

    func testLateCueIsRejectedAndRetriesGetMoreRoom() {
        XCTAssertNil(TempoHandoff.startHost(now: 100, position: 23, rate: 1.06, cue: 23))
        XCTAssertNil(TempoHandoff.startHost(now: 100, position: 25, rate: 1.06, cue: 23))
        XCTAssertNil(TempoHandoff.startHost(now: 100, position: .nan, rate: 1, cue: 23))
        XCTAssertNil(TempoHandoff.startHost(now: 100, position: 20, rate: 0, cue: 23))
        XCTAssertEqual((0..<TempoHandoff.maxAttempts).map { TempoHandoff.lead(attempt: $0) }, [3, 6, 12])
    }

    /// The audible deck must never be retimed, paused or sought: that is what cuts the sound.
    func testRealDecksHandOffWithoutRetimingTheAudibleOne() async throws {
        let url = try toneFile(seconds: 40)
        defer { try? FileManager.default.removeItem(at: url) }
        let active = deck(url)
        let standby = deck(url)
        standby.volume = 0
        defer { active.pause(); standby.pause() }
        active.playImmediately(atRate: 1.06)
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while active.currentTime().seconds < 0.5, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertGreaterThan(active.currentTime().seconds, 0.5)

        let changes = Changes()
        let observation = active.observe(\.rate, options: [.new]) { _, _ in changes.add() }
        defer { observation.invalidate() }
        // A loaded CI host can miss a cue; the app retries the same way.
        var aligned = false
        for attempt in 0..<TempoHandoff.maxAttempts where !aligned {
            standby.pause()
            aligned = await TempoHandoff.align(active: active, standby: standby, attempt: attempt)
        }
        XCTAssertTrue(aligned)
        XCTAssertEqual(changes.count, 0)
        XCTAssertEqual(active.rate, 1.06, accuracy: 0.001)
        XCTAssertEqual(active.volume, 1)
        XCTAssertEqual(standby.rate, 1)
        XCTAssertEqual(standby.volume, 0)

        await TempoHandoff.fade(from: active, to: standby)
        XCTAssertEqual(changes.count, 0)
        XCTAssertEqual(active.volume, 0)
        XCTAssertEqual(standby.volume, 1)
        XCTAssertEqual(standby.timeControlStatus, .playing)
    }

    /// Whole path: a real AutoMix between two streamed songs, then the return to normal speed.
    func testAutomixReturnsToNormalSpeedOnAnotherDeck() async throws {
        let url = try toneFile(seconds: 40)
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try Data(contentsOf: url)
        let key = "openfy.tempo.tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let tracks = ["tempo000001", "tempo000002"].map {
            Track(videoId: $0, title: $0, artists: ["A"], album: nil, artwork: nil, duration: 40, source: "youtube")
        }
        let store = PlaybackSessionStore(defaults: defaults)
        store.save(PlaybackSession(queue: tracks, index: 0, position: 28, queueEntryKeys: ["a", "b"], queueContext: nil))
        let settings = MixSettings(defaults: defaults)
        settings.setTransitionMode(.automix)
        settings.setSmartDuration(false)
        settings.setCrossfadeSeconds(4)
        let mixStore = MixStore()
        for (track, bpm) in zip(tracks, [126.0, 120.0]) {
            mixStore.cacheInMemory(songId: track.songId, videoId: track.videoId, analysis: MixAnalysisResult(
                bpm: bpm, beatOffsetMs: 0, camelot: "8A", bpmConfidence: 1, keyConfidence: 1,
                introBpm: bpm, introDownbeatMs: 0, introGridConfidence: 1,
                outroBpm: bpm, outroDownbeatMs: 0, outroGridConfidence: 1))
        }
        let loader = YouTubeResourceLoader { id in
            YouTubeAudioStream(videoId: id, resolve: { requested, _ in
                ResolvedAudio(url: "https://fixture.googlevideo.com/\(requested)", mime: "audio/mp4",
                              bytes: Int64(data.count), expires: 0, resource: requested)
            }, fetch: { _, range in data.subdata(in: Int(range.lowerBound)..<Int(range.upperBound)) })
        }
        let playback = PlaybackController(loader: loader, store: store, mixSettings: settings, mixStore: mixStore)
        defer { playback.close() }
        #if os(macOS)
        let outgoing = playback.activeDeck
        #endif
        playback.play()

        func wait(_ seconds: Int, _ message: String, until condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
            while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertTrue(condition(), message)
        }
        try await wait(25, "AutoMix did not start") { playback.index == 1 }
        let mixed = playback.activeDeck
        #if os(macOS)
        try await wait(3, "No audible overlap") { mixed.volume > 0.01 && outgoing.volume > 0.01 }
        let initial = (mixed.volume, outgoing.volume)
        playback.setVolume(0.4)
        XCTAssertEqual(mixed.volume, initial.0 * 0.4, accuracy: 0.001)
        XCTAssertEqual(outgoing.volume, initial.1 * 0.4, accuracy: 0.001)
        playback.setMuted(true)
        XCTAssertEqual(mixed.volume, 0)
        XCTAssertEqual(outgoing.volume, 0)
        playback.setVolume(1)
        playback.setMuted(false)
        XCTAssertEqual(mixed.volume, initial.0, accuracy: 0.001)
        XCTAssertEqual(outgoing.volume, initial.1, accuracy: 0.001)
        #endif
        XCTAssertEqual(mixed.rate, 1.05, accuracy: 0.001)
        var rates: Set<Float> = []
        try await wait(25, "The song kept the transition tempo") {
            if playback.activeDeck === mixed { rates.insert(mixed.rate) }
            return playback.activeDeck !== mixed
        }
        XCTAssertEqual(rates.count, 1, "The audible deck was retimed: \(rates)")
        XCTAssertEqual(playback.activeDeck.rate, 1)
        XCTAssertEqual(playback.index, 1)
        XCTAssertEqual(playback.status, .playing)
        try await wait(2, "The new deck stayed quiet") { playback.activeDeck.volume == 1 && mixed.currentItem == nil }
        let position = playback.activeDeck.currentTime().seconds
        try await wait(3, "The song stopped after the handoff") {
            playback.activeDeck.currentTime().seconds > position + 0.5
        }
    }

    func testStoppedSongIsNotHandedOff() async throws {
        let url = try toneFile(seconds: 5)
        defer { try? FileManager.default.removeItem(at: url) }
        let active = deck(url)
        let standby = deck(url)
        let aligned = await TempoHandoff.align(active: active, standby: standby)
        XCTAssertFalse(aligned)
        XCTAssertEqual(standby.rate, 0)
    }
}

private final class Changes: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func add() { lock.withLock { value += 1 } }
    var count: Int { lock.withLock { value } }
}

#if os(iOS)
import Foundation
import XCTest
@testable import Openfy

private actor PhoneTestChannel: LinkTransport {
    nonisolated let incoming = AsyncStream<LinkEnvelope> { $0.finish() }
    private(set) var sent: [LinkEnvelope] = []
    func send(_ envelope: LinkEnvelope) async throws { sent.append(envelope) }
    func close() async {}
}

@MainActor
final class PhoneHandoffTests: XCTestCase {
    private func snapshot(_ count: Int = 1) -> LinkSnapshot {
        let track = Track(videoId: "abcdefghijk", title: "Song", artists: ["A"], album: nil,
                          artwork: nil, duration: 60, songId: "youtube:abcdefghijk", source: "youtube")
        let session = PlaybackSession(queue: Array(repeating: track, count: count), index: 0, position: 6,
                                      queueEntryKeys: (0..<count).map { String($0) })
        return LinkSnapshot(id: UUID(), session: session, playing: true, sampledAtMs: 40000,
                            videoMode: false, sleepEndsAtMs: 99000, sleepAtTrackEnd: false,
                            carriedMs: 5700, carriedQualified: false)
    }

    func testMultipartPreservesMeasuredTimeAndClockOffset() async throws {
        let original = snapshot(201)
        let offer = try PhoneHandoffDriver.playback(original, offset: 0)
        let messages = try await PhoneHandoffDriver.messages(offer)
        XCTAssertGreaterThan(messages.count, 1)
        let assembly = PhoneAssembly()
        var snapshot: LinkSnapshot?
        for message in messages {
            let wire = try XCTUnwrap(LinkEnvelope.decode(try message.encoded()))
            snapshot = try await assembly.accept(wire)
        }
        let received = try PhoneHandoffDriver.playback(XCTUnwrap(snapshot), offset: 120)
        XCTAssertEqual(received.carriedMs, 5700)
        XCTAssertEqual(received.sleepEndsAtMs, 98880)
        XCTAssertEqual(received.session.queueEntryKeys, original.session.queueEntryKeys)
        XCTAssertThrowsError(try PhoneHandoffDriver.playback(original, offset: .min))
        var invalid = original
        invalid.session.index = Int.max
        XCTAssertThrowsError(try PhoneHandoffDriver.playback(invalid, offset: 0))
    }

    func testActivationFailureCancelsBeforeReadyWithoutTouchingQueue() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = PlaybackController(loader: YouTubeResourceLoader(catalog: Catalog(runtime: ProviderRuntime())),
                                        store: PlaybackSessionStore(defaults: defaults),
                                        mixSettings: MixSettings(defaults: defaults), musicVideo: nil)
        let transport = PhoneTestChannel()
        var activations = 0
        let driver = PhoneHandoffDriver(player: player, active: { true }, activate: {
            activations += 1
            throw LinkFailure.unavailable
        }, route: { _, _ in XCTFail("Asset prepared before activation") }, publish: {})
        defer { driver.close(); player.close() }
        let value = snapshot()
        let offer = try XCTUnwrap(value.messages().first)
        let revision = player.queueRevision
        await driver.receive(offer, snapshot: value, from: "mac", transport: transport, offsetMs: 0)
        for _ in 0..<100 {
            let messages = await transport.sent
            if !messages.isEmpty { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let replies = await transport.sent
        XCTAssertEqual(activations, 1)
        XCTAssertEqual(replies.map(\.type), [.handoffCancel])
        XCTAssertEqual(replies.first?.body.reason, .preparation)
        XCTAssertEqual(player.queueRevision, revision)
        let attempt = Task { try await driver.begin(peer: "mac", channel: transport, pull: true) }
        for _ in 0..<100 {
            let messages = await transport.sent
            if messages.count > 1 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        driver.disconnect("mac")
        do { try await attempt.value; XCTFail("Disconnected transfer succeeded") }
        catch { XCTAssertEqual(error as? HandoffFailure, .disconnected) }
    }
}
#endif

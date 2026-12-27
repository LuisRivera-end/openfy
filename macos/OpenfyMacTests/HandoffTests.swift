import Foundation
import XCTest
@testable import Openfy

final class HandoffTests: XCTestCase {
    private func offer(count: Int) -> PlaybackHandoff {
        let track = Track(videoId: "abcdefghijk", title: "A", artists: ["B"], album: nil,
                          artwork: "file:///private/cover.png", duration: 90)
        let keys = (0..<count).map { "k\($0)" }
        let session = PlaybackSession(queue: Array(repeating: track, count: count), index: 0, position: 4,
            queueEntryKeys: keys, originalOrder: keys, repeatMode: .all, manualKeys: ["k0"],
            origin: .playlist(id: "private"), addedKeys: ["k0"])
        return PlaybackHandoff(id: UUID(), session: session, playing: true, sampledAtMs: 1000,
            videoMode: true, sleepEndsAtMs: 9000, sleepAtTrackEnd: false, carriedMs: 4321, carriedQualified: true)
    }

    func testMultipartAssemblyKeepsAccountingAndRemovesPrivateContextAndArtwork() async throws {
        let value = offer(count: 501)
        let messages = try await HandoffDriver.messages(value, privateLists: ["private"])
        XCTAssertGreaterThan(messages.count, 1)
        var assembly = HandoffAssembly()
        var result: LinkSnapshot?
        for message in messages {
            let bytes = try message.encoded()
            XCTAssertLessThanOrEqual(bytes.count, LinkLimits.message)
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("file:///"))
            let decoded = try XCTUnwrap(LinkEnvelope.decode(bytes))
            if decoded.type == .handoffPart { XCTAssertNil(try assembly.accept(decoded)) }
            result = try assembly.accept(decoded)
        }
        let converted = try HandoffDriver.playback(XCTUnwrap(result), offset: 200)
        XCTAssertEqual(converted.session.queue.count, 501)
        XCTAssertNil(converted.session.queue.first?.artwork)
        XCTAssertNil(converted.session.origin)
        XCTAssertEqual(converted.session.queueEntryKeys, value.session.queueEntryKeys)
        XCTAssertEqual(converted.sleepEndsAtMs, 8800)
        XCTAssertEqual(converted.carriedMs, 4321)
        XCTAssertTrue(converted.carriedQualified)
        XCTAssertThrowsError(try assembly.accept(XCTUnwrap(messages.last)))
    }

    func testOnlyMatchingStartOrConfirmedStateReleasesCommittedSourceOnce() {
        let id = UUID()
        let ready = LinkEnvelope(type: .handoffReady, body: .init(handoffId: id))
        let started = LinkEnvelope(type: .handoffStarted, body: .init(handoffId: id))
        var source = HandoffMachine(role: .source, id: id)
        XCTAssertEqual(source.handle(.start), [.send(.handoffOffer)])
        XCTAssertTrue(source.handle(.received(started)).isEmpty)
        XCTAssertEqual(source.handle(.received(ready)), [.send(.handoffCommit)])
        var lost = source
        XCTAssertEqual(source.handle(.received(started)), [.release, .finish])
        XCTAssertTrue(source.handle(.received(started)).isEmpty)
        XCTAssertFalse(lost.handle(.disconnected).contains(.release))
        var state = RemoteState()
        state.activeHandoff = UUID()
        XCTAssertTrue(lost.handle(.received(.init(type: .state, body: .init(state: state)))).isEmpty)
        state.activeHandoff = id
        let confirmed = LinkEnvelope(type: .state, body: .init(state: state))
        XCTAssertEqual(lost.handle(.received(confirmed)), [.release])
        XCTAssertTrue(lost.handle(.received(confirmed)).isEmpty)
    }

    func testTargetMustActuallyStartAndSourceKeepsPlayingOnTimeout() async throws {
        let snapshot = offer(count: 1)
        let messages = try await HandoffDriver.messages(snapshot, privateLists: ["private"])
        let offer = try XCTUnwrap(messages.first)
        var target = HandoffMachine(role: .target, id: snapshot.id)
        XCTAssertEqual(target.handle(.received(offer)), [.prepare])
        XCTAssertEqual(target.handle(.prepared), [.send(.handoffReady)])
        let commit = LinkEnvelope(type: .handoffCommit, body: .init(handoffId: snapshot.id, position: 4,
                                                                   sampledAtMs: 1000, playing: true))
        XCTAssertEqual(target.handle(.received(commit)), [.commit])
        var failed = target
        XCTAssertTrue(failed.handle(.prepareFailed).contains(.cancel(.preparation)))
        XCTAssertEqual(target.handle(.startedPlaying), [.send(.handoffStarted), .finish])
        XCTAssertEqual(target.handle(.received(commit)), [.send(.handoffStarted)])
        var source = HandoffMachine(role: .source, id: snapshot.id)
        _ = source.handle(.start)
        let effects = source.handle(.tick(nowMs: 8000))
        XCTAssertTrue(effects.contains(.cancel(.timeout)))
        XCTAssertFalse(effects.contains(.release))
        XCTAssertEqual(LinkClock.position(4, sampledAtMs: 1000, nowMs: 1400, offsetMs: 100, playing: true), 4.5)
    }
}

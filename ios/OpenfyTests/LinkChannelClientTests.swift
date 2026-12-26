#if os(iOS)
import Foundation
import XCTest
@testable import Openfy

final class LinkChannelClientTests: XCTestCase {
    func testBackoffRateAndCloseBeforeReady() async throws {
        XCTAssertEqual((0...6).map(LinkChannelClient.retry), [1, 2, 5, 15, 30, 30, 30])
        var gate = LinkGate()
        let packet = LinkEnvelope(type: .ping, body: .init(sentAtMs: 1))
        let data = try packet.encoded()
        for _ in 0..<20 { _ = try gate.receive(data, nowMs: 100) }
        XCTAssertThrowsError(try gate.receive(data, nowMs: 1099))
        XCTAssertNoThrow(try gate.receive(data, nowMs: 1100))
        let link = SyncLink(serviceId: "pc", pin: "", host: "127.0.0.1", port: 0, name: "", deviceId: "", token: "")
        let channel = LinkChannelClient(link)
        let pending = Task { try await channel.send(packet) }
        await channel.close()
        await channel.close()
        do { try await pending.value; XCTFail("Closed channel accepted a write") } catch {}
        var stream = channel.incoming.makeAsyncIterator()
        let next = await stream.next()
        XCTAssertNil(next)
    }

    func testRepeatedSongUsesEntryAndNeverPublishesPaths() async throws {
        let track = Track(videoId: "abcdefghijk", title: "Uno", artists: ["A"], album: nil,
                          artwork: "file:///private/art", duration: 45, source: "youtube")
        let queue = try await PhonePlayback.queue([track, track], keys: ["one", "two"], index: 1, revision: 8, records: [:])
        XCTAssertEqual(queue.entries.map(\.id), ["youtube:abcdefghijk", "youtube:abcdefghijk"])
        XCTAssertEqual(queue.entries.compactMap(\.entry), ["one", "two"])
        XCTAssertTrue(queue.entries.allSatisfy { $0.artwork == nil })
        let command = try await PhonePlayback.outgoing(.queueAdd([track]), records: [:])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(command), as: UTF8.self).contains("private"))
    }

    func testPortableResolutionForAllQueueCommands() async throws {
        let hash = String(repeating: "a", count: 64)
        let song = SongRecord(id: "local:fixture", title: "Local", duration: 45, source: "local",
                              path: "originals/example.m4a", hash: hash)
        let local = try XCTUnwrap(song.track)
        let portable = try local.forLink(hash: hash)
        for action: RemoteCommand in [.queueAdd([portable]), .queuePlayNext([portable]), .playTracks([portable], startAt: 0)] {
            let resolved = await PhonePlayback.resolve(action, songs: [song])
            XCTAssertEqual(resolved, PhonePlayback.map(action) { _ in local })
            let streamed = await PhonePlayback.resolve(action, songs: [])
            XCTAssertEqual(streamed, action)
            let outgoing = try await PhonePlayback.outgoing(resolved, records: [song.id: song])
            XCTAssertEqual(outgoing, action)
        }
    }
}
#endif

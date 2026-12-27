import Foundation
import XCTest
@testable import Openfy

final class RemoteControlTests: XCTestCase {
    private let digest = String(repeating: "a", count: 64)
    private var record: SongRecord {
        .init(id: "local-row", title: "One", artist: "Artist", artwork: "openfy-art://private",
              source: "local", path: "originals/one.mp3", hash: digest)
    }

    func testQueueUsesSongIdAndDistinctEntryKeysForDuplicates() throws {
        let track = try XCTUnwrap(record.track)
        let envelope = try MacRemotePlayback.queue([track,track], keys: ["k1","k2"], index: 1, revision: 4,
                                                   records: [record.id: record])
        let bytes = try envelope.encoded()
        let decoded = try XCTUnwrap(LinkEnvelope.decode(bytes))
        let entries = try XCTUnwrap(decoded.body.entries)
        XCTAssertEqual(entries.map(\.id), ["portable:" + digest, "portable:" + digest])
        XCTAssertEqual(entries.compactMap(\.entry), ["k1","k2"])
        XCTAssertTrue(entries.allSatisfy { $0.artwork == nil })
        for command in [RemoteCommand.jump("k2"), .queueMove(id: "k2", before: "k1"), .queueRemove("k2")] {
            let data = try JSONEncoder().encode(command)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
            XCTAssertEqual(object["id"], "k2")
            XCTAssertEqual(try JSONDecoder().decode(RemoteCommand.self, from: data), command)
        }
    }

    func testQueueCommandsCarryEntryAndRejectContradictoryIds() throws {
        for command in [RemoteCommand.jump("k"), .queueMove(id: "k", before: "other"), .queueRemove("k")] {
            let message = LinkEnvelope(type: .command, body: .init(commandId: UUID(), expectedRevision: 1, command: command))
            let data = try MacLinkWire.encode(message)
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let body = try XCTUnwrap(root["body"] as? [String: Any])
            let value = try XCTUnwrap(body["command"] as? [String: String])
            XCTAssertEqual(value["entry"], "k")
            XCTAssertEqual(value["id"], "k")
            XCTAssertEqual(try LinkEnvelope.decode(MacLinkWire.incoming(data))?.body.command, command)
            let bad = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"entry\":\"k\"", with: "\"entry\":\"different\"")
            XCTAssertThrowsError(try MacLinkWire.incoming(Data(bad.utf8)))
        }
    }

    func testMixedPlaylistPagesUseOnlyContentKeysAndContiguousOffsets() throws {
        let id = UUID().uuidString
        let local = RemoteTrack(id: "portable:" + digest, title: "A", artist: "B", hash: digest)
        let online = RemoteTrack(id: "youtube:abcdefghijk", title: "C", artist: "D")
        let start = LinkBody(entries: [local], index: 0, revision: 4, trackId: id, total: 2)
        let end = LinkBody(entries: [online], index: 1, revision: 4, trackId: id, total: 2)
        var pages = MacPlaylistPages()
        XCTAssertThrowsError(try pages.accept(end))
        XCTAssertFalse(try pages.accept(start))
        XCTAssertTrue(try pages.accept(end))
        let page = try XCTUnwrap(pages.complete[id])
        XCTAssertEqual(page.keys, [local.id, online.id])
        pages.applied(page)
        XCTAssertTrue(pages.complete.isEmpty)
        let malicious = RemoteTrack(id: "file:///private", title: "A", artist: "B", hash: digest)
        XCTAssertThrowsError(try pages.accept(.init(entries: [malicious], index: 0, revision: 1, trackId: id, total: 1)))
    }

    func testPortableCommandsResolveToLocalRecordAndNeverExportPath() async throws {
        let track = try XCTUnwrap(record.track)
        for original in [RemoteCommand.playTracks([track], startAt: 0), .queuePlayNext([track]), .queueAdd([track])] {
            let wire = try await MacRemotePlayback.outgoing(original, records: [record.id: record])
            let text = String(decoding: try JSONEncoder().encode(wire), as: UTF8.self)
            XCTAssertFalse(text.contains("originals"))
            XCTAssertFalse(text.contains("openfy-art"))
            let resolved = await MacRemotePlayback.resolve(wire, songs: [record])
            XCTAssertEqual(resolved, original)
            let missing = await MacRemotePlayback.resolve(wire, songs: [])
            XCTAssertEqual(missing, wire)
        }
        let bad = Track(videoId: "abcdefghijk", title: "A", artists: [], album: nil,
                        artwork: "https://ytimg.com.invalid/a", duration: 3)
        XCTAssertNil(try MacRemotePlayback.track(bad, records: [:]).artwork)
    }

    func testGateRateTrackLimitsAndCommandReplay() throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "openfy-link-contract",
                                                              withExtension: "json", subdirectory: "fixtures"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as? [String: Any])
        let limits = try XCTUnwrap(root["limits"] as? [String: Int])
        XCTAssertEqual(limits["perSecond"], LinkLimits.perSecond)
        XCTAssertEqual(limits["tracks"], LinkLimits.tracks)
        let track = try XCTUnwrap(record.track).forLink(hash: digest)
        let songs = Array(repeating: track, count: 500)
        XCTAssertTrue(RemoteCommand.playTracks(songs, startAt: 499).valid)
        XCTAssertTrue(RemoteCommand.queueAdd(songs).valid)
        XCTAssertFalse(RemoteCommand.queueAdd(songs + [track]).valid)
        var history = CommandHistory()
        var runs = 0
        let body = LinkBody(commandId: UUID(), expectedRevision: 3, command: .bigPictureOpen)
        for rev in [3,4] {
            let answer = history.perform(body, revision: rev, volumeAvailable: true) { _ in runs += 1; return .accepted }
            XCTAssertEqual(answer, .accepted)
        }
        XCTAssertEqual(runs, 1)
        var gate = LinkGate()
        let data = try LinkEnvelope(type: .command, body: body).encoded()
        for _ in 0..<20 { XCTAssertNotNil(try gate.receive(data, nowMs: 0)) }
        XCTAssertThrowsError(try gate.receive(data, nowMs: 999))
        XCTAssertNotNil(try gate.receive(data, nowMs: 1000))
        XCTAssertThrowsError(try LinkEnvelope.decode(Data(count: LinkLimits.message + 1)))
    }

    func testRandomDecoderForSixtySeconds() throws {
        var seed: UInt64 = 0x52534334
        func random() -> UInt64 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return seed >> 16
        }
        let valid = try LinkEnvelope(type: .command, body: .init(commandId: UUID(), expectedRevision: 0,
                                                               command: .seek(15))).encoded()
        let end = ContinuousClock.now.advanced(by: .seconds(60))
        var iterations = 0
        repeat {
            var bytes = valid
            if iterations.isMultiple(of: 2) {
                bytes = Data((0..<Int(random() % 1024)).map { _ in UInt8(truncatingIfNeeded: random()) })
            } else {
                for _ in 0...Int(random() % 8) {
                    bytes[Int(random() % UInt64(bytes.count))] = UInt8(truncatingIfNeeded: random())
                }
            }
            if let message = try? LinkEnvelope.decode(MacLinkWire.incoming(bytes)) {
                XCTAssertNotNil(try LinkEnvelope.decode(message.encoded()))
            }
            iterations += 1
        } while ContinuousClock.now < end
        XCTAssertGreaterThan(iterations, 100)
    }
}

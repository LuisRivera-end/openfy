#if os(iOS)
import Foundation
import GRDB
import XCTest
@testable import Openfy

private actor PageRecorder: LinkTransport {
    nonisolated let incoming = AsyncStream<LinkEnvelope> { $0.finish() }
    private(set) var messages: [LinkEnvelope] = []
    func send(_ envelope: LinkEnvelope) async throws { messages.append(envelope) }
    func close() async {}
}

final class PhonePlaylistPagesTests: XCTestCase {
    private let digest = String(repeating: "a", count: 64)

    func testCatalogOnlyExportsPortableKeysAndSkipsPrivateLists() async throws {
        let local = SongRecord(id: "local:phone", title: "Local", artwork: "file:///private/art",
                               source: "local", path: "originals/song.aac", hash: digest)
        let video = SongRecord(id: "youtube:abcdefghijk", title: "Catalog")
        let list = PlaylistRecord(id: UUID().uuidString, name: "Mix", entries: CollectionRules.encode([local.id, video.id]))
        var hidden = list
        hidden.id = UUID().uuidString
        hidden.localOnly = true
        let recorder = PageRecorder()
        try await PhonePlaylistPages.send([hidden, list], records: [local.id: local, video.id: video], socket: recorder)
        let messages = await recorder.messages
        XCTAssertEqual(messages.count, 1)
        let data = try PhoneWire.encode(XCTUnwrap(messages.first))
        let text = String(decoding: data, as: UTF8.self)
        for value in [local.id, "originals/", "file://", hidden.id] { XCTAssertFalse(text.contains(value)) }
        let message = try XCTUnwrap(LinkEnvelope.decode(data))
        XCTAssertEqual(message.type, .libraryChanged)
        var pages = PhonePlaylistPages()
        XCTAssertTrue(try pages.accept(message.body))
        XCTAssertEqual(pages.complete[list.id]?.keys, ["portable:" + digest, video.id])
    }

    func testContiguousPagesRequireKnownLocalHashAndNeverCreateAnEcho() async throws {
        let id = UUID().uuidString
        let link = SyncLink(serviceId: "mac", kind: .mac, pin: "pin", host: "10.0.0.1", port: 1,
                            name: "Mac", deviceId: UUID().uuidString, token: "token")
        let db = try LibraryDatabase.inMemory()
        let video = "youtube:abcdefghijk"
        let playlist = PlaylistRecord(id: id, name: "Playlist", entries: CollectionRules.encode([video, "own"]))
        try await db.writer.write { connection in
            try SyncJournal.save(connection, link, kind: .mac)
            try playlist.insert(connection)
        }
        var pages = PhonePlaylistPages()
        let first = RemoteTrack(id: "portable:" + digest, title: "Local", artist: "", hash: digest)
        let last = RemoteTrack(id: video, title: "Video", artist: "")
        let start = LinkBody(entries: [first], index: 0, revision: 2, trackId: id, total: 2)
        let end = LinkBody(entries: [last], index: 1, revision: 2, trackId: id, total: 2)
        XCTAssertThrowsError(try pages.accept(end))
        XCTAssertFalse(try pages.accept(start))
        XCTAssertTrue(try pages.accept(end))
        let page = try XCTUnwrap(pages.complete[id])
        let before = try await PhonePlaylistPages.apply(page, database: db, link: link)
        XCTAssertEqual(before, .waiting)
        let song = SongRecord(id: "mine", title: "Local", source: "local", hash: digest)
        try await db.writer.write { try song.insert($0) }
        let after = try await PhonePlaylistPages.apply(page, database: db, link: link)
        XCTAssertEqual(after, .changed)
        try await db.writer.read { connection in
            XCTAssertEqual(try PlaylistRecord.fetchOne(connection, key: id)?.entryIds, ["mine", video, "own"])
            XCTAssertEqual(try Int.fetchOne(connection, sql: "SELECT COUNT(*) FROM sync_journal"), 0)
        }
        pages.applied(page)
        XCTAssertTrue(pages.complete.isEmpty)
        let again = try await PhonePlaylistPages.apply(page, database: db, link: link)
        XCTAssertEqual(again, .same)

        // A file removed on either side stays removed. One the other device never had stays here.
        let without = PhonePlaylistPages.Page(id: id, revision: 3, count: 1, keys: [video])
        let removed = try await PhonePlaylistPages.apply(without, database: db, link: link)
        XCTAssertEqual(removed, .changed)
        let left = try await db.writer.read { try PlaylistRecord.fetchOne($0, key: id)?.entryIds }
        XCTAssertEqual(left, [video, "own"])
    }

    func testFilesRemovedHereDoNotReturn() {
        let video = "youtube:abcdefghijk"
        XCTAssertEqual(LinkedPlaylist.merge(mine: [video], theirs: ["a", video], shared: ["a"]), [video])
        XCTAssertEqual(LinkedPlaylist.merge(mine: [video], theirs: ["a", video], shared: []), ["a", video])
        XCTAssertEqual(LinkedPlaylist.merge(mine: ["a", video, "b"], theirs: [video], shared: ["a"]), [video, "b"])
    }
}
#endif

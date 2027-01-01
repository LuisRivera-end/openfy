import CryptoKit
import Foundation
import GRDB
import XCTest
@testable import Openfy

final class LinkFilesTests: XCTestCase {
    private let audio = Data("ID3-1234567".utf8)
    private func digest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    func testRangesAndOverflows() throws {
        XCTAssertEqual(try LinkFileRoutes.range("bytes=-4", size: 8), 4..<8)
        XCTAssertEqual(try LinkFileRoutes.range("bytes=2-999", size: 8), 2..<8)
        XCTAssertEqual(try LinkFileRoutes.range("bytes=1-", size: 8), 1..<8)
        for value in ["bytes=4-2", "bytes=-0", "bytes=8-", "bytes=0-0,3-4", "bytes=99999999999999999999999-"] {
            XCTAssertThrowsError(try LinkFileRoutes.range(value, size: 8))
        }
        for value in ["bytes 1-0/1", "bytes 0-1/2", "bytes 0-0/0", "bytes 0-0/9223372036854775807"] {
            XCTAssertThrowsError(try FileInbox.Upload(value, count: 1))
        }
        XCTAssertThrowsError(try FileInbox.Upload("bytes 0-1048576/1048577", count: LinkLimits.chunk + 1))
    }

    func testInterruptedFilePlaysFromPrefixAndResumesAfterSleep() async throws {
        try await withMacLink { h in
            let hash = digest(audio)
            let track = Track(videoId: "", title: "../../sync-identity.json", artists: [], album: nil,
                              artwork: nil, duration: nil, songId: "portable:" + hash, source: "local")
            let start = try await h.inbox.request(hash, from: "a", track: track)
            XCTAssertEqual(start, 0)
            let prefix = try FileInbox.Upload("bytes 0-3/11", count: 4)
            let rest = try FileInbox.Upload("bytes 4-10/11", count: 7)
            do { try await h.inbox.validate(hash, device: "b", range: prefix); XCTFail() }
            catch { XCTAssertEqual(error as? RouteError, .unauthorized) }
            do { try await h.inbox.validate(hash, device: "a", range: rest); XCTFail() }
            catch { XCTAssertEqual(error as? RouteError, .range) }
            try await h.inbox.put(hash, device: "a", range: prefix, bytes: audio.prefix(4))
            try await h.inbox.put(hash, device: "a", range: prefix, bytes: audio.prefix(4))
            do { try await h.inbox.put(hash, device: "a", range: prefix, bytes: Data(count: 4)); XCTFail() }
            catch { XCTAssertEqual(error as? RouteError, .range) }
            let unreadable = try await h.inbox.source(hash)
            XCTAssertNil(unreadable)
            let slice = try await h.inbox.slice(hash, at: 1, limit: Int64.max)
            XCTAssertEqual(slice?.1, audio.subdata(in: 1..<4))
            await h.inbox.pause(true)
            do { try await h.inbox.validate(hash, device: "a", range: rest); XCTFail() }
            catch { XCTAssertEqual(error as? RouteError, .unauthorized) }
            await h.inbox.pause(false)
            await h.inbox.cancel("a")
            let offset = try await h.inbox.request(hash, from: "a", track: track)
            XCTAssertEqual(offset, 4)
            try await h.inbox.put(hash, device: "a", range: rest, bytes: Data(audio.suffix(7)))
            try await h.inbox.put(hash, device: "a", range: rest, bytes: Data(audio.suffix(7)))
            let result = try await h.inbox.source(hash)
            let source = try XCTUnwrap(result)
            XCTAssertEqual(source.url.lastPathComponent, hash + ".mp3")
            XCTAssertEqual(try source.read(0..<11), audio)
            XCTAssertEqual(try LinkIdentity.load(root: h.root).pin, h.identity.pin)
        }
    }

    func testFalseHashTraversalAndDiskMarginFailWithoutPublication() async throws {
        try await withMacLink { h in
            let hash = String(repeating: "0", count: 64)
            let range = try FileInbox.Upload("bytes 0-10/11", count: 11)
            do { _ = try await h.inbox.request("../sync-identity.json", from: "a"); XCTFail() }
            catch { XCTAssertEqual(error as? RouteError, .invalid) }
            _ = try await h.inbox.request(hash, from: "a")
            do { try await h.inbox.put(hash, device: "a", range: range, bytes: audio); XCTFail() }
            catch { XCTAssertEqual(error as? RouteError, .invalid) }
            let result = try await h.inbox.source(hash)
            XCTAssertNil(result)
            let inbox = FileInbox(root: h.root, database: try LibraryDatabase.inMemory(), free: { _ in 500_000_010 })
            _ = try await inbox.request(hash, from: "a")
            do { try await inbox.validate(hash, device: "a", range: range); XCTFail() }
            catch { XCTAssertEqual(error as? RouteError, .disk) }
            await inbox.close()
            let paths = try FileManager.default.contentsOfDirectory(atPath: h.root.appendingPathComponent("originals").path)
            XCTAssertTrue(paths.isEmpty)
        }
    }

    func testHeadGetRangeAndPutOverPinnedHTTPS() async throws {
        try await withMacLink { h in
            let hash = digest(audio)
            let port = try await h.server.listen(identity: h.identity, preferred: 0)
            let device = try await h.pair(port: port)
            let path = "/api/link/v1/files/" + hash
            _ = try await h.inbox.request(hash, from: device.deviceId)
            let put = try await h.request(path, port: port, body: audio, token: device.token, method: "PUT",
                                          headers: ["Content-Range": "bytes 0-10/11"])
            XCTAssertEqual(put.0, 200)
            let head = try await h.request(path, port: port, token: device.token, method: "HEAD")
            XCTAssertEqual(head.0, 200)
            XCTAssertTrue(head.1.isEmpty)
            let get = try await h.request(path, port: port, token: device.token, method: "GET", headers: ["Range": "bytes=2-4"])
            XCTAssertEqual(get.0, 206)
            XCTAssertEqual(get.1, audio.subdata(in: 2..<5))
            let bad = try await h.request(path, port: port, token: device.token, method: "GET", headers: ["Range": "bytes=12-"])
            XCTAssertEqual(bad.0, 416)
        }
    }

    func testDownloadedAudioBecomesAReadyDownloadWithoutASecondLocalSong() async throws {
        try await withMacLink { h in
            let data = Data("0000ftypM4A ".utf8)
            let hash = digest(data)
            let track = Track(videoId: "abcdefghijk", title: "One", artists: ["A"], album: nil, artwork: nil, duration: nil)
            let size = Int64(data.count)
            _ = try await h.inbox.request(hash, from: "a", track: track, size: size)
            let range = try FileInbox.Upload("bytes 0-\(size - 1)/\(size)", count: data.count)
            try await h.inbox.put(hash, device: "a", range: range, bytes: data)
            let result = try await h.inbox.source(hash)
            XCTAssertEqual(result?.url.lastPathComponent, "abcdefghijk.m4a")
            let downloaded = try await h.database.writer.read { db in try DownloadRecord.fetchOne(db, key: track.songId) }
            XCTAssertEqual(downloaded?.state, "ready")
            XCTAssertEqual(downloaded?.hash, hash)
            let songs = try await h.database.writer.read { db in try SongRecord.fetchAll(db) }
            XCTAssertEqual(songs.map(\.id), [track.songId])
        }
    }

    /// The first copy must go on when the Mac already downloaded the same video with other bytes.
    func testOwnDownloadSurvivesACopyWithOtherBytes() async throws {
        try await withMacLink { h in
            let track = Track(videoId: "abcdefghijk", title: "One", artists: ["A"], album: nil, artwork: nil, duration: nil)
            for text in ["0000ftypM4A ", "0000ftypM4A other"] {
                let data = Data(text.utf8)
                let hash = digest(data)
                _ = try await h.inbox.request(hash, from: "a", track: track, size: Int64(data.count))
                let range = try FileInbox.Upload("bytes 0-\(data.count - 1)/\(data.count)", count: data.count)
                try await h.inbox.put(hash, device: "a", range: range, bytes: data)
            }
            let first = digest(Data("0000ftypM4A ".utf8))
            let row = try await h.database.writer.read { db in try DownloadRecord.fetchOne(db, key: track.songId) }
            XCTAssertEqual(row?.hash, first)
            let kept = try await h.inbox.source(first)
            XCTAssertEqual(kept?.size, 12)
        }
    }

    func testMixedPlaylistResolvesAfterUploadWithoutEchoingToJournal() async throws {
        try await withMacLink { h in
            let id = UUID().uuidString
            let device = UUID().uuidString
            let hash = digest(audio)
            try await h.store.pair(deviceId: device, name: "Test", tokenHash: Data(repeating: 1, count: 32), now: 1)
            let playlist = PlaylistRecord(id: id, name: "Test", entries: CollectionRules.encode(["youtube:abcdefghijk"]))
            try await h.database.writer.write { db in try playlist.insert(db) }
            let page = MacPlaylistPages.Page(id: id, revision: 1, count: 2, keys: ["portable:" + hash, "youtube:abcdefghijk"])
            let before = try await MacPlaylistPages.apply(page, database: h.database, device: device)
            XCTAssertEqual(before, .waiting)
            _ = try await h.inbox.request(hash, from: device)
            try await h.inbox.put(hash, device: device, range: .init("bytes 0-10/11", count: 11), bytes: audio)
            let after = try await MacPlaylistPages.apply(page, database: h.database, device: device)
            XCTAssertEqual(after, .changed)
            let list = try await h.database.writer.read { db in try PlaylistRecord.fetchOne(db, key: id) }
            let local = try await h.database.writer.read { db in try SongRecord.fetchOne(db, sql: "SELECT * FROM songs WHERE hash=?", arguments: [hash]) }
            XCTAssertEqual(list?.entryIds, [try XCTUnwrap(local).id, "youtube:abcdefghijk"])
            let journal = try await h.database.writer.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM sync_journal") }
            XCTAssertEqual(journal, 0)
        }
    }

    func testFirstCopyRejectsSpoofedFileAndSettings() throws {
        let hash = digest(audio)
        let entry = RemoteTrack(id: "portable:" + hash, title: "A", artist: "B", hash: hash)
        var body = LinkBody(entries: [entry], index: 0, total: 1, hash: hash, offset: 11)
        XCTAssertEqual(try MacFirstCopy.Item(body).part, .localFiles)
        body.entries = [.init(id: "youtube:../../../etc", title: "X", artist: "B", hash: hash)]
        XCTAssertThrowsError(try MacFirstCopy.Item(body))
        body.entries = [entry]
        body.index = Int.max
        XCTAssertThrowsError(try MacFirstCopy.Item(body))
        XCTAssertThrowsError(try MacFirstCopy.validateSettings(.init(equalizer: [1])))
        XCTAssertThrowsError(try MacFirstCopy.validateSettings(.init(equalizer: Array(repeating: .infinity, count: 10))))
        XCTAssertNoThrow(try MacFirstCopy.validateSettings(.init(equalizer: Array(repeating: 0, count: 10))))
    }
}

import Foundation
import GRDB
import XCTest
@testable import Openfy

final class SavedAlbumsTests: XCTestCase {
    private struct Contract: Decodable {
        struct Stamp: Decodable { let name: String; let now: Int64; let stored: Int64?; let expected: Int64 }
        struct Merge: Decodable { let name: String; let stored: Int64?; let incoming: Int64; let accepted: Bool }
        struct Song: Decodable { let source: String; let videoId, albumId: String? }
        struct Group: Decodable { let name, album: String; let videoIds: [String]; let songs: [Song]; let covered: Bool }
        struct Item: Decodable { let id: String; let savedAt: Int64 }
        struct Order: Decodable { let albums: [Item]; let expected: [String] }
        let stamps: [Stamp]
        let merges: [Merge]
        let groups: [Group]
        let order: Order
        let wire: SavedAlbumWire
    }

    private func contractData() throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "saved-albums-contract", withExtension: "json", subdirectory: "fixtures")))
    }

    private func contract() throws -> Contract { try JSONDecoder().decode(Contract.self, from: contractData()) }

    @MainActor
    private func makeRepository() throws -> LibraryRepository {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("openfy-saved-albums-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return LibraryRepository(database: try LibraryDatabase.inMemory(), filesRoot: root)
    }

    /// Synced rows reach the published list through an asynchronous observation, so read the table.
    @MainActor
    private func stored(_ library: LibraryRepository) throws -> Set<String> {
        Set(try library.database.writer.read { try SavedAlbums.live($0) }.map(\.id))
    }

    func testRulesMatchTheSharedContract() throws {
        let contract = try contract()
        for item in contract.stamps { XCTAssertEqual(SavedAlbums.nextStamp(now: item.now, stored: item.stored), item.expected, item.name) }
        for item in contract.merges { XCTAssertEqual(SavedAlbums.accepts(stored: item.stored, incoming: item.incoming), item.accepted, item.name) }
        for item in contract.groups {
            let songs = item.songs.map {
                SongRecord(id: $0.videoId.map(SongRecord.youtubeId) ?? "local", title: "", source: $0.source, albumId: $0.albumId)
            }
            let ids = Set(item.videoIds.map(SongRecord.youtubeId))
            XCTAssertEqual(SavedAlbums.coversGroup(albumId: item.album, songIds: ids, group: songs), item.covered, item.name)
        }
        let rows = contract.order.albums.map {
            SavedAlbumRecord(id: $0.id, title: "", artists: [], songs: [], savedAt: $0.savedAt, updatedAt: 0)
        }
        XCTAssertEqual(SavedAlbums.newestFirst(rows).map(\.id), contract.order.expected)
    }

    func testWireKeepsEveryKeyTheServerRequires() throws {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: contractData()) as? [String: Any])
        let expected = try XCTUnwrap(root["wire"] as? NSDictionary)
        let encoded = try JSONEncoder().encode(contract().wire)
        XCTAssertEqual(try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? NSDictionary), expected)
    }

    @MainActor
    func testSavingKeepsLooseSongsApartAndRemovingLeavesATombstone() throws {
        let library = try makeRepository()
        let album = try contract().wire.record.detail
        try library.toggleSavedAlbum(album)
        XCTAssertEqual(library.savedAlbums.map(\.id), [album.id])
        XCTAssertEqual(library.savedAlbums.first?.songs.count, 2)
        XCTAssertTrue(library.songs.isEmpty)

        let data = try library.exportLibrary()
        let other = try makeRepository()
        try other.importLibrary(data)
        XCTAssertEqual(other.savedAlbums.map(\.savedAt), library.savedAlbums.map(\.savedAt))

        try library.toggleSavedAlbum(album)
        XCTAssertTrue(library.savedAlbums.isEmpty)
        let pending = library.pendingSavedAlbums(limit: 10)
        XCTAssertEqual(pending.map(\.deleted), [true])
        XCTAssertEqual(pending.first?.songs, [])
    }

    @MainActor
    func testExchangeClearsWhatThePcAcceptedAndAppliesNewerChanges() throws {
        let library = try makeRepository()
        let wire = try contract().wire
        try library.toggleSavedAlbum(wire.record.detail)
        let sent = try XCTUnwrap(library.pendingSavedAlbums(limit: 10).first)

        var other = wire
        other.id = "MPREb_other"
        XCTAssertFalse(library.applySavedAlbums(SyncSavedAlbumsExchange(
            accepted: [.init(id: sent.id, updatedAt: sent.updatedAt)], changes: [other], cursor: 7, hasMore: false)))
        XCTAssertTrue(library.pendingSavedAlbums(limit: 10).isEmpty)
        XCTAssertEqual(library.savedAlbumsCursor(), 7)
        XCTAssertEqual(try stored(library), [wire.id, "MPREb_other"])

        var stale = SavedAlbumWire(sent.record)
        stale.deleted = true
        _ = library.applySavedAlbums(SyncSavedAlbumsExchange(accepted: [], changes: [stale], cursor: 8, hasMore: false))
        XCTAssertEqual(try stored(library).count, 2)

        try library.resetAndSeedLibrary()
        XCTAssertEqual(library.pendingSavedAlbums(limit: 10).count, 2)
        XCTAssertEqual(library.savedAlbumsCursor(), 0)
    }

    func testASavedAlbumReplacesTheGroupOfItsLooseSongs() throws {
        let album = try contract().wire.record
        let loose = SongRecord(id: "youtube:aaaaaaaaaaa", title: "Uno", artist: "Artista", album: album.title, albumId: album.id)
        let file = SongRecord(id: "local", title: "Otro", artist: "Alguien", album: "Archivo", source: "local")
        let groups = LibraryQuery.albumGroups(from: [loose, file], saved: [album])
        XCTAssertEqual(groups.map(\.albumId), [album.id, nil])
        XCTAssertEqual(groups.first?.count, 2)
    }

    func testMigrationAddsTheTableToAnExistingLibrary() throws {
        let queue = try DatabaseQueue()
        try LibraryDatabase.migrator.migrate(queue, upTo: "v6-mix-confidence")
        try queue.write { try SongRecord(id: "youtube:aaaaaaaaaaa", title: "Uno").save($0) }
        try LibraryDatabase.migrator.migrate(queue)
        XCTAssertEqual(try queue.read { try SavedAlbums.live($0).count }, 0)
        XCTAssertEqual(try queue.read { try SongRecord.fetchCount($0) }, 1)
    }

    @MainActor
    func testASavedAlbumOpensWithoutConnection() async throws {
        let album = try contract().wire.record.detail
        let model = DetailModel(target: .album(id: album.id, title: ""), catalog: Catalog(runtime: ProviderRuntime(sources: { throw URLError(.notConnectedToInternet) })),
                                storedAlbum: { $0 == album.id ? album : nil })
        await model.load()
        XCTAssertEqual(model.title, album.title)
        XCTAssertEqual(model.songs.count, 2)
        XCTAssertNil(model.errorMessage)
    }
}

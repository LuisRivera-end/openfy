import GRDB
import XCTest
@testable import Openfy

final class CollectionDownloadTests: XCTestCase {
    func testSelectionSkipsDuplicatesLocalInvalidAndAlreadyActiveSongs() {
        let songs = (0...8).map { SongRecord(id: "youtube:abcdefghij\($0)", title: "Test") }
        let states: [DownloadState] = [.ready, .downloading, .verifying, .queued, .removing, .paused, .error]
        var records: [String: DownloadRecord] = [:]
        for (song, state) in zip(songs, states) {
            records[song.id] = DownloadRecord(id: song.id, state: state.rawValue)
        }
        let extra = [
            SongRecord(id: "local:1", title: "Local", source: "local"),
            SongRecord(id: "youtube:", title: "Sin vídeo"),
            SongRecord(id: "youtube:abcdefghij9", title: "Lista", offlineReady: true),
            songs[7]
        ]
        let manual = CollectionRules.downloadableSongs(songs + extra, downloads: records)
        XCTAssertEqual(manual, Array(songs[5...]))
        let automatic = CollectionRules.downloadableSongs(songs + extra, downloads: records, automatic: true)
        XCTAssertEqual(automatic, Array(songs[7...]))
    }

    func testArtistGroupsUseMostFrequentSpellingAcrossCaseAndAccents() {
        let songs = ["CÁRTEL DE SANTA", "Cartel De Santa", "Cartel De Santa", "Otro"].enumerated().map {
            SongRecord(id: String($0.offset), title: "Test", artist: $0.element)
        }
        let groups = LibraryQuery.artistGroups(from: songs)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups.first?.name, "Cartel De Santa")
        XCTAssertEqual(groups.first?.count, 3)
        XCTAssertEqual(LibraryQuery.artistKey("CÁRTEL DE SANTA"), LibraryQuery.artistKey("Cartel De Santa"))
    }

    @MainActor
    func testFavoritesPersistAndOnlyNewRemoteFavoritesAreEnqueued() throws {
        let suite = "test.favorites.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let db = try LibraryDatabase.inMemory()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let records = [
            SongRecord(id: "youtube:abcdefghij0", title: "Uno", saved: true),
            SongRecord(id: "youtube:abcdefghij1", title: "Dos", saved: true),
            SongRecord(id: "local:1", title: "Local", source: "local", saved: true),
            SongRecord(id: "missing", title: "Sin vídeo", saved: true)
        ]
        try db.writer.write { db in
            for song in records { try song.save(db) }
        }
        let repo = LibraryRepository(database: db, filesRoot: root, defaults: defaults)
        var received: [String] = []
        repo.keepDownloadedEnqueuer = { received.append(contentsOf: $0) }
        try repo.toggleFavorite(id: records[0].id)
        XCTAssertTrue(received.isEmpty)
        repo.setKeepFavoritesDownloaded(true)
        XCTAssertEqual(received, [records[0].id])
        for record in records.dropFirst() { try repo.toggleFavorite(id: record.id) }
        XCTAssertEqual(received, [records[0].id, records[1].id])
        let restored = LibraryRepository(database: db, filesRoot: root, defaults: defaults)
        XCTAssertTrue(restored.keepFavoritesDownloaded)
        XCTAssertEqual(Set(restored.pendingKeepDownloadedSongIds()), Set(received))
        try repo.setDownload(DownloadRecord(id: records[0].id))
        repo.setKeepFavoritesDownloaded(false)
        XCTAssertNotNil(repo.download(id: records[0].id))
        XCTAssertTrue(repo.pendingKeepDownloadedSongIds().isEmpty)
        try repo.toggleFavorite(id: records[1].id)
        try repo.toggleFavorite(id: records[1].id)
        XCTAssertEqual(received.count, 2)
    }

    @MainActor
    func testGlobalActionsPreserveUnrelatedStates() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: db, filesRoot: root)
        let manager = DownloadManager(resolve: { _, _ in throw URLError(.notConnectedToInternet) },
                                      library: repo, filesRoot: root)
        let states: [DownloadState] = [.queued, .downloading, .paused, .error, .ready, .verifying]
        let ids = states.indices.map { "youtube:abcdefghij\($0)" }
        try repo.setDownloads(zip(ids, states).map { DownloadRecord(id: $0.0, state: $0.1.rawValue) })
        func current() -> [DownloadState] { ids.compactMap { repo.downloads[$0]?.downloadState } }
        manager.pauseAll()
        XCTAssertEqual(current(), [.paused, .paused, .paused, .error, .ready, .verifying])
        manager.resumeAll()
        XCTAssertEqual(current(), [.queued, .queued, .queued, .error, .ready, .verifying])
        manager.retryFailed()
        XCTAssertEqual(current(), [.queued, .queued, .queued, .queued, .ready, .verifying])
        manager.pauseAll()
    }
}

import Combine
import GRDB
import Observation
import XCTest
@testable import Openfy

final class DownloadPerformanceTests: XCTestCase {
    @MainActor
    func testLargeQueuePublishesOriginalLibraryUpdates() async throws {
        let database = try LibraryDatabase.inMemory()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let songs = (0..<519).map { index in
            SongRecord(id: String(format: "youtube:%011d", index), title: "Song \(index)", favorite: true)
        }
        try await database.writer.write { db in
            for song in songs { try song.insert(db) }
        }
        let library = LibraryRepository(database: database, filesRoot: root)
        XCTAssertEqual(library.favorites.count, songs.count)
        var libraryEvents = 0
        let observer = library.objectWillChange.sink { libraryEvents += 1 }
        defer { observer.cancel() }
        try library.setDownloads(songs.map { DownloadRecord(id: $0.id) })


        let id = songs[0].id
        for bytes in 1...12 {
            let row = DownloadRecord(id: id, state: "downloading", bytes: Int64(bytes), total: 12)
            try library.setDownload(row)
            XCTAssertEqual(library.downloads[id], row)
        }
        try library.setDownload(DownloadRecord(id: id, state: "verifying"))
        XCTAssertEqual(libraryEvents, 84)
    }

    func testDefaultAndOfflineCollectionFiltersDecodeArtistsInBaseline() {
        var artistLookups = 0
        let songs = Array(0..<519)
        for offline in [false, true] {
            let result = CollectionFilterEngine.apply(
                items: songs, state: CollectionFilterState(query: " ", onlyDownloaded: offline),
                title: { String($0) }, artists: { _ in artistLookups += 1; return [] },
                album: { _ in nil }, isDownloaded: { $0 < 81 }, addedAt: { _ in 0 }, stableId: { String($0) }
            )
            XCTAssertEqual(result, offline ? Array(0..<81) : songs)
        }
        XCTAssertEqual(artistLookups, 1038)
    }

}

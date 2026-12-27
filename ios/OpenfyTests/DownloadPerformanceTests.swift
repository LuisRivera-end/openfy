import Combine
import GRDB
import Observation
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import XCTest
@testable import Openfy

final class DownloadPerformanceTests: XCTestCase {
    @MainActor
    func testReadingOneRowDoesNotSubscribeToOtherTransfers() throws {
        let database = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: database, filesRoot: FileManager.default.temporaryDirectory)
        let id = "youtube:abcdefghijk"
        let changed = CurrentValueSubject<Bool, Never>(false)
        withObservationTracking { _ = repo.downloadRow(id) } onChange: { changed.send(true) }
        try repo.setDownload(DownloadRecord(id: "youtube:anotherSong"))
        XCTAssertFalse(changed.value)
        try repo.setDownload(DownloadRecord(id: id))
        XCTAssertTrue(changed.value)
        XCTAssertEqual(repo.downloadRow(id)?.downloadState, .queued)
    }

    @MainActor
    func testClosedMenuDoesNotPrepareTracks() {
        var calls = 0
        func makeItems() -> [OpenfySheetMenuItem] {
            calls += 1
            return []
        }
        _ = Color.clear.openfySheetMenu(
            isPresented: .constant(false), header: OpenfySheetMenuHeader(title: "Menu"), items: makeItems()
        )
        XCTAssertEqual(calls, 0)
    }

    @MainActor
    func testArtworkThumbnailPreservesAspectRatioAndOriginalSize() throws {
        #if os(macOS)
        let size = CGSize(width: 1280, height: 640)
        let data = MacTestHost.png(size)
        #else
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 1280, height: 640)
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        #endif
        let thumb = try XCTUnwrap(ArtworkDecoder.image(data, maxPixelSize: 256))
        XCTAssertEqual(thumb.size, CGSize(width: 256, height: 128))
        XCTAssertEqual(ArtworkDecoder.image(data)?.size, size)
        XCTAssertNil(ArtworkDecoder.image(Data(), maxPixelSize: 256))
    }

    @MainActor
    func testLargeQueueKeepsTransferChangesLocalAndPersistsReadySongs() async throws {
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
        var homeEvents = 0
        let libraryObserver = library.objectWillChange.sink { libraryEvents += 1 }
        let homeObserver = library.homeChanges.sink { homeEvents += 1 }
        defer { libraryObserver.cancel(); homeObserver.cancel() }
        let revision = library.downloadRevision
        try library.setDownloads(songs.map { DownloadRecord(id: $0.id) })
        XCTAssertEqual(library.downloadRevision, revision + 1)

        let id = songs[0].id
        for bytes in 1...12 {
            let row = DownloadRecord(id: id, state: "downloading", bytes: Int64(bytes), total: 12)
            try await library.persistTransfer(row, isValid: { true })
            XCTAssertEqual(library.downloads[id], row)
        }
        try await library.persistTransfer(DownloadRecord(id: id, state: "verifying"), isValid: { true })
        XCTAssertEqual(libraryEvents, 0)
        XCTAssertEqual(homeEvents, 0)
        let ready = DownloadRecord(id: id, state: "ready", bytes: 12, total: 12, hash: "test")
        try await library.persistTransfer(ready, isValid: { true })
        for _ in 0..<100 where library.songsById[id]?.offlineReady != true {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(library.songsById[id]?.offlineReady, true)
        XCTAssertEqual(homeEvents, 0)
        let restored = LibraryRepository(database: database, filesRoot: root)
        XCTAssertEqual(restored.downloads.count, 519)
        XCTAssertEqual(restored.downloads[id], ready)
        try library.removeDownloads(ids: songs.map(\.id))
        XCTAssertTrue(library.downloads.isEmpty)
        XCTAssertEqual(library.song(id: id)?.offlineReady, false)
        XCTAssertNil(library.download(id: id))
    }

    @MainActor
    func testStaleTransferCannotReplacePausedOrRemovedRow() async throws {
        let database = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: database, filesRoot: FileManager.default.temporaryDirectory)
        let id = "youtube:abcdefghijk"
        try repo.setDownload(DownloadRecord(id: id, state: "paused"))
        for expected in [DownloadState.paused, nil] {
            if expected == nil { try repo.removeDownload(id: id) }
            do {
                try await repo.persistTransfer(DownloadRecord(id: id, state: "ready"), isValid: { false })
                XCTFail("An invalidated transfer committed")
            } catch is CancellationError {}
            XCTAssertEqual(repo.downloads[id]?.downloadState, expected)
            XCTAssertEqual(repo.download(id: id)?.downloadState, expected)
        }
    }

    func testDownloadsKeepStableOrderAndReadyPlaybackQueue() {
        let rows = ["ready", "queued", "downloading", "verifying", "paused", "error", "ready", "removed"]
            .enumerated().map { DownloadRecord(id: String($0.offset), state: $0.element) }
        let records = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        let songs = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, SongRecord(id: $0.id, title: "Same")) })
        let result = DownloadListSnapshot(records: records, songs: songs)
        XCTAssertEqual(result.entries.map(\.id), ["2", "3", "1", "4", "5", "0", "6"])
        XCTAssertEqual(result.readySongs.map(\.id), ["0", "6"])
    }

    func testDefaultAndOfflineCollectionFiltersNeverDecodeArtists() {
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
        XCTAssertEqual(artistLookups, 0)
    }

    @MainActor
    func testClockStillUpdatesPositionObservers() {
        let clock = PlaybackClock()
        let tick = expectation(description: "A playhead reader receives position changes")
        withObservationTracking { _ = clock.position } onChange: { tick.fulfill() }
        clock.position = 0.5
        wait(for: [tick], timeout: 1)
    }
}

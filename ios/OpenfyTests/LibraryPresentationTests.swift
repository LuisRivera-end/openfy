import XCTest
@testable import Openfy

final class LibraryPresentationTests: XCTestCase {
    private let playlists = [
        PlaylistRecord(id: "night", name: "Noche", entries: CollectionRules.encode(["a", "b"]), createdAt: 10),
        PlaylistRecord(id: "day", name: "Día", entries: CollectionRules.encode(["c"]), createdAt: 30),
        PlaylistRecord(id: "empty", name: "Acústica", createdAt: 20)
    ]

    func testPlaylistOrderRetainsEmptyPlaylistsWithoutPredicates() {
        let names = LibraryPlaylistQuery.select(playlists, search: " ", eligibleSongIDs: nil, sort: .alphabetical)
        XCTAssertEqual(names.map(\.id), ["empty", "day", "night"])
        let recent = LibraryPlaylistQuery.select(playlists, search: "", eligibleSongIDs: nil, sort: .dateAdded)
        XCTAssertEqual(recent.map(\.id), ["day", "empty", "night"])
    }

    func testPlaylistSearchAndSongFiltersAreCombined() {
        let matches = LibraryPlaylistQuery.select(playlists, search: " NOC ", eligibleSongIDs: ["b"], sort: .dateAdded)
        XCTAssertEqual(matches.map(\.id), ["night"])
        XCTAssertTrue(LibraryPlaylistQuery.select(
            playlists, search: "Noche", eligibleSongIDs: ["c"], sort: .alphabetical
        ).isEmpty)
        XCTAssertTrue(LibraryPlaylistQuery.select(
            playlists, search: "", eligibleSongIDs: [], sort: .alphabetical
        ).isEmpty)
    }

    func testContextMenuAndSheetDownloadChoices() {
        XCTAssertEqual(SongDownloadAction.available(for: nil), [.enqueue])
        XCTAssertEqual(SongDownloadAction.available(for: .removed), [.enqueue])
        XCTAssertEqual(SongDownloadAction.available(for: .removing), [.enqueue])
        XCTAssertEqual(SongDownloadAction.available(for: .queued), [.pause, .remove])
        XCTAssertEqual(SongDownloadAction.available(for: .downloading), [.pause, .remove])
        XCTAssertEqual(SongDownloadAction.available(for: .paused), [.resume, .remove])
        XCTAssertEqual(SongDownloadAction.available(for: .error), [.retry, .remove])
        XCTAssertEqual(SongDownloadAction.available(for: .verifying), [.remove])
        XCTAssertEqual(SongDownloadAction.available(for: .ready), [.remove])
    }

    func testOfflineBadgeUsesStoredFlagOnlyWhenNoLiveDownloadExists() {
        let song = SongActionTarget.record(SongRecord(id: "youtube:abcdefghijk", title: "Sol", offlineReady: true))
        XCTAssertEqual(song.resolvedDownloadState(nil), .ready)
        XCTAssertEqual(song.resolvedDownloadState(.removed), .removed)
        XCTAssertEqual(song.resolvedDownloadState(.downloading), .downloading)
        let local = SongActionTarget.record(SongRecord(id: "local-1", title: "Sol", source: "local", offlineReady: true))
        XCTAssertNil(local.resolvedDownloadState(nil))
    }
}

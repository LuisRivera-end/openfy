import XCTest
@testable import Openfy

@MainActor
final class SongTableTests: XCTestCase {
    private func makeRow(
        index: Int,
        title: String? = nil,
        artist: String = "Artista",
        album: String? = "Álbum",
        genre: String? = "Indie",
        durationMs: Int64 = 180_000,
        source: String = "youtube",
        favorite: Bool = false,
        offlineReady: Bool = false,
        plays: Int = 0,
        listenedMs: Int64 = 0,
        playlistRawIndex: Int? = nil
    ) -> SongTableRowItem {
        let id = source == "local" ? "local:\(index)" : "youtube:vid\(String(format: "%08d", index))"
        let record = SongRecord(
            id: id,
            title: title ?? "Canción \(index)",
            artist: artist,
            album: album,
            duration: durationMs,
            source: source,
            path: source == "local" ? "/tmp/song\(index).flac" : nil,
            favorite: favorite,
            saved: true,
            offlineReady: offlineReady,
            artistId: source == "youtube" ? "UCartist\(index)" : nil,
            albumId: source == "youtube" ? "MPREalbum\(index)" : nil,
            addedAt: Int64(index * 1000)
        )
        return SongTableRowItem(
            record: record,
            number: index,
            downloads: [:],
            stats: SongListeningStats(plays: plays, listenedMs: listenedMs),
            genre: genre,
            rowId: playlistRawIndex.map { "\($0):\(id)" },
            playlistRawIndex: playlistRawIndex,
            showFormatBadge: source == "local"
        )
    }

    // MARK: - Column Order & Priority Hiding (Paridad Rows 7 & 17)

    func testColumnOrderKeepsArtistNextToTitleWithoutDurationBetweenThem() {
        let wide = SongTableLayout.visibleColumns(forWidth: 900, mode: .standard)
        XCTAssertEqual(
            wide,
            [.number, .title, .artist, .album, .genre, .duration, .favorite, .plays, .minutes, .more]
        )
        let titleIdx = wide.firstIndex(of: .title)
        let artistIdx = wide.firstIndex(of: .artist)
        let durationIdx = wide.firstIndex(of: .duration)
        XCTAssertNotNil(titleIdx)
        XCTAssertNotNil(artistIdx)
        XCTAssertNotNil(durationIdx)
        XCTAssertEqual(artistIdx, (titleIdx ?? -1) + 1, "Duration must not separate Title from Artist")
    }

    func testPriorityHidingAtNarrowAndCompactWidths() {
        let compact860 = SongTableLayout.visibleColumns(forWidth: 616, mode: .standard)
        XCTAssertEqual(compact860, [.number, .title, .artist, .duration, .favorite, .plays, .more])
        XCTAssertFalse(compact860.contains(.genre))
        XCTAssertFalse(compact860.contains(.album))
        XCTAssertFalse(compact860.contains(.minutes))
        XCTAssertFalse(SongTableLayout.showsInlineArtistSubtitle(forWidth: 616, mode: .standard))

        let veryNarrow = SongTableLayout.visibleColumns(forWidth: 380, mode: .standard)
        XCTAssertEqual(veryNarrow, [.number, .title, .more])
        XCTAssertTrue(SongTableLayout.showsInlineArtistSubtitle(forWidth: 380, mode: .standard))
    }

    func testAlbumModeOmitsAlbumAndGenreColumns() {
        let albumWide = SongTableLayout.visibleColumns(forWidth: 900, mode: .album)
        XCTAssertEqual(albumWide, [.number, .title, .artist, .duration, .favorite, .plays, .minutes, .more])
        XCTAssertFalse(albumWide.contains(.album))
        XCTAssertFalse(albumWide.contains(.genre))
    }

    // MARK: - Multi-Selection & Context Menu Actions

    func testSelectionClickCommandShiftAndSelectAll() {
        let ids = ["r1", "r2", "r3", "r4", "r5"]
        var selection = SongTableSelection()

        selection.click(id: "r2", orderedIds: ids, command: false, shift: false)
        XCTAssertEqual(selection.selectedIds, ["r2"])

        selection.click(id: "r4", orderedIds: ids, command: false, shift: true)
        XCTAssertEqual(selection.selectedIds, ["r2", "r3", "r4"])

        selection.click(id: "r3", orderedIds: ids, command: true, shift: false)
        XCTAssertEqual(selection.selectedIds, ["r2", "r4"])

        selection.click(id: "r5", orderedIds: ids, command: true, shift: false)
        XCTAssertEqual(selection.selectedIds, ["r2", "r4", "r5"])

        // Right-clicking a selected item targets all selected items in visual order.
        XCTAssertEqual(selection.targetIds(for: "r4", orderedIds: ids), ["r2", "r4", "r5"])
        // Right-clicking an unselected item targets only that item.
        XCTAssertEqual(selection.targetIds(for: "r1", orderedIds: ids), ["r1"])

        selection.selectAll(orderedIds: ids)
        XCTAssertEqual(selection.selectedIds, Set(ids))
    }

    func testMultiSelectionRemovesSingleSongOnlyContextActions() {
        let first = makeRow(index: 1, playlistRawIndex: 0)
        let second = makeRow(index: 2, playlistRawIndex: 1)

        let singleActions = SongTableSelection.availableActions(
            for: [first],
            inPlaylist: true,
            canReorderPlaylist: true,
            playlistTotalCount: 2
        )
        XCTAssertTrue(singleActions.contains(.goToAlbum))
        XCTAssertTrue(singleActions.contains(.goToArtist))
        XCTAssertTrue(singleActions.contains(.share))
        XCTAssertTrue(singleActions.contains(.moveDownInPlaylist))
        XCTAssertTrue(singleActions.contains(.removeFromPlaylist))

        let multiActions = SongTableSelection.availableActions(
            for: [first, second],
            inPlaylist: true,
            canReorderPlaylist: true,
            playlistTotalCount: 2
        )
        XCTAssertFalse(multiActions.contains(.goToAlbum))
        XCTAssertFalse(multiActions.contains(.goToArtist))
        XCTAssertFalse(multiActions.contains(.share))
        XCTAssertFalse(multiActions.contains(.moveUpInPlaylist))
        XCTAssertFalse(multiActions.contains(.moveDownInPlaylist))
        XCTAssertTrue(multiActions.contains(.playNext))
        XCTAssertTrue(multiActions.contains(.addToQueue))
        XCTAssertTrue(multiActions.contains(.toggleFavorite))
        XCTAssertTrue(multiActions.contains(.addToPlaylist))
        XCTAssertTrue(multiActions.contains(.removeFromPlaylist))
    }

    func testDeleteLocalActionOnlyAppearsWhenAllSelectedAreLocal() {
        let local1 = makeRow(index: 1, source: "local")
        let local2 = makeRow(index: 2, source: "local")
        let remote = makeRow(index: 3, source: "youtube")

        XCTAssertTrue(SongTableSelection.availableActions(for: [local1, local2], inPlaylist: false).contains(.deleteLocal))
        XCTAssertFalse(SongTableSelection.availableActions(for: [local1, remote], inPlaylist: false).contains(.deleteLocal))
    }

    // MARK: - Dragging with MacDraggedSongs & Playlist Reordering

    func testDraggedSongsCarriesFullSelectionWhenDraggingSelectedRow() {
        let rows = [makeRow(index: 1), makeRow(index: 2), makeRow(index: 3)]
        let ordered = rows.map(\.id)
        var selection = SongTableSelection()
        selection.click(id: rows[0].id, orderedIds: ordered, command: false, shift: false)
        selection.click(id: rows[2].id, orderedIds: ordered, command: true, shift: false)

        let payload = selection.draggedSongs(for: rows[2], rows: rows)
        XCTAssertEqual(payload, MacDraggedSongs(songIds: [rows[0].songId, rows[2].songId]))

        let singlePayload = selection.draggedSongs(for: rows[1], rows: rows)
        XCTAssertEqual(singlePayload, MacDraggedSongs(songIds: [rows[1].songId]))
    }

    func testPlaylistReorderDestinationValidation() {
        XCTAssertEqual(PlaylistReorderLogic.destinationIndex(from: 0, onto: 3, count: 5), 3)
        XCTAssertEqual(PlaylistReorderLogic.destinationIndex(from: 4, onto: 1, count: 5), 1)
        XCTAssertNil(PlaylistReorderLogic.destinationIndex(from: 2, onto: 2, count: 5))
        XCTAssertNil(PlaylistReorderLogic.destinationIndex(from: -1, onto: 2, count: 5))
        XCTAssertNil(PlaylistReorderLogic.destinationIndex(from: 0, onto: 5, count: 5))
        XCTAssertNil(PlaylistReorderLogic.destinationIndex(from: 0, onto: 0, count: 1))
    }

    // MARK: - Column Sorting & 5000-Row Scale

    func testSortToggleAndFiveThousandSongPerformance() {
        let rows = (1...5000).map { i in
            makeRow(
                index: i,
                title: "Pista \(String(format: "%04d", 5001 - i))",
                artist: "Artista \(i % 25)",
                durationMs: Int64((120 + (i % 240)) * 1000),
                plays: i % 100,
                listenedMs: Int64((i % 100) * 180_000)
            )
        }

        var sort = SongTableSort.original
        sort.toggle(.plays)
        XCTAssertEqual(sort.column, .plays)
        XCTAssertTrue(sort.descending)

        let sortedByPlays = SongTableSort.sort(rows, by: sort)
        XCTAssertEqual(sortedByPlays.count, 5000)
        XCTAssertEqual(sortedByPlays.first?.plays, 99)
        XCTAssertEqual(sortedByPlays.last?.plays, 0)

        sort.toggle(.title)
        XCTAssertEqual(sort.column, .title)
        XCTAssertFalse(sort.descending)

        let sortedByTitle = SongTableSort.sort(rows, by: sort)
        XCTAssertEqual(sortedByTitle.first?.title, "Pista 0001")
        XCTAssertEqual(sortedByTitle.last?.title, "Pista 5000")
    }

    // MARK: - O(1) Keyed Current Row Tracker

    func testCurrentTrackerTracksActiveAndPlayingStatePerSong() {
        let tracker = SongTableCurrentTracker()
        XCTAssertEqual(tracker["youtube:a"], SongTableRowPlaybackState(isCurrent: false, isPlaying: false))

        tracker.update(songId: "youtube:a", isPlaying: true)
        XCTAssertEqual(tracker["youtube:a"], SongTableRowPlaybackState(isCurrent: true, isPlaying: true))
        XCTAssertEqual(tracker["youtube:b"], SongTableRowPlaybackState(isCurrent: false, isPlaying: false))

        tracker.update(songId: "youtube:b", isPlaying: false)
        XCTAssertEqual(tracker["youtube:a"], SongTableRowPlaybackState(isCurrent: false, isPlaying: false))
        XCTAssertEqual(tracker["youtube:b"], SongTableRowPlaybackState(isCurrent: true, isPlaying: false))

        tracker.stop()
    }
}

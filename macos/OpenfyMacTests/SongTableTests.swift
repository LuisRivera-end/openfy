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
        let wide = SongTableLayout.visibleColumns(forWidth: 890, mode: .standard)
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
        // The smallest window leaves 605 pt: the artist goes under the title, which keeps room for a few words.
        let smallest = SongTableLayout.visibleColumns(forWidth: 605, mode: .standard)
        XCTAssertEqual(smallest, [.number, .title, .duration, .favorite, .plays, .more])
        XCTAssertTrue(SongTableLayout.showsInlineArtistSubtitle(forWidth: 605, mode: .standard))
        XCTAssertGreaterThan(SongRowColumns.resolved(smallest, available: 605 - SongTableLayout.rowPadding * 2)[1], 240)
        XCTAssertFalse(SongTableLayout.showsInlineArtistSubtitle(forWidth: 660, mode: .standard))
        XCTAssertFalse(SongTableLayout.showsInlineArtistSubtitle(forWidth: 580, mode: .album))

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

    func testEveryVisibleColumnFitsInTheTable() {
        for mode in [SongTableMode.standard, .album] {
            for width in stride(from: CGFloat(320), through: 1_300, by: 1) {
                let columns = SongTableLayout.visibleColumns(forWidth: width, mode: mode)
                let used = SongRowColumns.resolved(columns, available: 0).reduce(0, +)
                    + SongRowColumns.spacing * CGFloat(columns.count - 1) + SongTableLayout.rowPadding * 2
                XCTAssertLessThanOrEqual(used, width, "\(mode) \(width)")
            }
        }
    }

    func testRepresentativeWidthPreservesVisibleColumnsAcrossAllBreakpoints() {
        let probeWidths: [CGFloat] = [320, 439, 440, 469, 470, 519, 520, 579, 580, 659, 660, 809, 810, 889, 890, 1200]
        for mode in [SongTableMode.standard, .album] {
            for width in probeWidths {
                let snapped = SongTableLayout.representativeWidth(for: width)
                XCTAssertEqual(
                    SongTableLayout.visibleColumns(forWidth: snapped, mode: mode),
                    SongTableLayout.visibleColumns(forWidth: width, mode: mode),
                    "Snapped width \(snapped) diverged from raw width \(width) in mode \(mode)"
                )
                XCTAssertEqual(
                    SongTableLayout.showsInlineArtistSubtitle(forWidth: snapped, mode: mode),
                    SongTableLayout.showsInlineArtistSubtitle(forWidth: width, mode: mode)
                )

                let layout = SongTableColumnLayout(width: snapped, mode: mode)
                XCTAssertEqual(layout.columns, SongTableLayout.visibleColumns(forWidth: width, mode: mode))
                XCTAssertEqual(layout.hasArtist, layout.columns.contains(.artist))
                XCTAssertEqual(layout.hasAlbum, layout.columns.contains(.album))
                XCTAssertEqual(layout.hasGenre, layout.columns.contains(.genre))
                XCTAssertEqual(layout.hasDuration, layout.columns.contains(.duration))
                XCTAssertEqual(layout.hasFavorite, layout.columns.contains(.favorite))
                XCTAssertEqual(layout.hasPlays, layout.columns.contains(.plays))
                XCTAssertEqual(layout.hasMinutes, layout.columns.contains(.minutes))
            }
        }
    }

    func testRowItemPrecomputesFormattedFieldsAndNavigationFlags() {
        let youtubeRow = makeRow(index: 7, durationMs: 3_665_000, source: "youtube", plays: 12_345, listenedMs: 150_000)
        XCTAssertEqual(youtubeRow.trackNumberText, "7")
        XCTAssertEqual(youtubeRow.formattedDuration, "1:01:05")
        XCTAssertEqual(youtubeRow.formattedPlays, "12,345")
        XCTAssertEqual(youtubeRow.formattedMinutes, "2.5")
        XCTAssertTrue(youtubeRow.hasArtistTarget)
        XCTAssertTrue(youtubeRow.hasAlbumTarget)

        let localRow = makeRow(index: 1, durationMs: 0, source: "local", plays: 42, listenedMs: 0)
        XCTAssertEqual(localRow.formattedDuration, "—")
        XCTAssertEqual(localRow.formattedPlays, "42")
        XCTAssertEqual(localRow.formattedMinutes, "0.0")
        XCTAssertFalse(localRow.hasArtistTarget)
        XCTAssertFalse(localRow.hasAlbumTarget)
    }

    func testRowItemPrecomputesAccessibilityLabelsForStandardAndAlbumModes() {
        let full = makeRow(index: 3, title: "Brisa", artist: "Solsticio", album: "Horizontes", durationMs: 185_000)
        XCTAssertEqual(full.baseAccessibilityLabel, "3. Brisa, Solsticio, Horizontes, 3:05")
        XCTAssertEqual(full.albumAccessibilityLabel, "3. Brisa, Solsticio, 3:05")

        let minimal = makeRow(index: 1, title: "Intro", artist: "", album: nil, durationMs: 0)
        XCTAssertEqual(minimal.baseAccessibilityLabel, "1. Intro")
        XCTAssertEqual(minimal.albumAccessibilityLabel, "1. Intro")
    }

    func testSelectionTrackerHasPendingSelectionLifecycle() {
        let tracker = SongTableSelectionTracker()
        let before = [makeRow(index: 1), makeRow(index: 2)]
        tracker.syncRows(before)
        XCTAssertFalse(tracker.hasPendingSelection)

        tracker.click(id: before[0].id, command: false, shift: false)
        let after = [before[1], makeRow(index: 3)]
        tracker.selectAfterReload(id: after[1].id)
        XCTAssertTrue(tracker.hasPendingSelection)

        tracker.syncRows(before)
        XCTAssertTrue(tracker.hasPendingSelection)

        tracker.syncRows(after)
        XCTAssertFalse(tracker.hasPendingSelection)
        XCTAssertEqual(tracker.selectedIds, [after[1].id])

        tracker.selectAfterReload(id: after[0].id)
        XCTAssertTrue(tracker.hasPendingSelection)
        tracker.click(id: after[0].id, command: false, shift: false)
        XCTAssertFalse(tracker.hasPendingSelection)
    }

    func testSelectionTrackerHasSelectionFastPathTransitionsCleanly() {
        let rows = [makeRow(index: 1), makeRow(index: 2), makeRow(index: 3)]
        let tracker = SongTableSelectionTracker()
        tracker.syncRows(rows)

        XCTAssertFalse(tracker.hasSelection)
        XCTAssertFalse(tracker[rows[0].id])

        tracker.click(id: rows[0].id, command: false, shift: false)
        XCTAssertTrue(tracker.hasSelection)
        XCTAssertTrue(tracker[rows[0].id])
        XCTAssertFalse(tracker[rows[1].id])

        tracker.click(id: rows[2].id, command: true, shift: false)
        XCTAssertTrue(tracker.hasSelection)
        XCTAssertEqual(tracker.selectionCount, 2)

        tracker.deselect(ids: [rows[0].id])
        XCTAssertTrue(tracker.hasSelection)
        XCTAssertFalse(tracker[rows[0].id])
        XCTAssertTrue(tracker[rows[2].id])

        tracker.clear()
        XCTAssertFalse(tracker.hasSelection)
        XCTAssertEqual(tracker.selectionCount, 0)
        XCTAssertFalse(tracker[rows[2].id])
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

    private func applySteps(_ steps: [PlaylistReorderStep], to count: Int) -> [Int] {
        var order = Array(0..<count)
        for step in steps {
            let moved = order.remove(at: step.from)
            order.insert(moved, at: step.to)
        }
        return order
    }

    func testPlaylistMultiSelectionReorderPreservesOrderInAllDirections() {
        // Move non-contiguous selection downward: [1, 3] onto 5 -> [0, 2, 4, 5, 1, 3]
        let downSteps = PlaylistReorderLogic.moveSteps(from: [1, 3], onto: 5, count: 6)
        XCTAssertEqual(applySteps(downSteps, to: 6), [0, 2, 4, 5, 1, 3])
        XCTAssertEqual(PlaylistReorderLogic.reorderedOrder(from: [1, 3], onto: 5, count: 6), [0, 2, 4, 5, 1, 3])

        // Move non-contiguous selection upward: [3, 5] onto 1 -> [0, 3, 5, 1, 2, 4]
        let upSteps = PlaylistReorderLogic.moveSteps(from: [3, 5], onto: 1, count: 6)
        XCTAssertEqual(applySteps(upSteps, to: 6), [0, 3, 5, 1, 2, 4])

        // Straddling selection: [0, 1, 5] onto 4 -> [2, 3, 0, 1, 5, 4]
        let straddleA = PlaylistReorderLogic.moveSteps(from: [0, 1, 5], onto: 4, count: 6)
        XCTAssertEqual(applySteps(straddleA, to: 6), [2, 3, 0, 1, 5, 4])

        // Straddling selection: [0, 2, 5] onto 3 -> [1, 0, 2, 5, 3, 4]
        let straddleB = PlaylistReorderLogic.moveSteps(from: [0, 2, 5], onto: 3, count: 6)
        XCTAssertEqual(applySteps(straddleB, to: 6), [1, 0, 2, 5, 3, 4])

        // Dropping contiguous selection onto itself is a no-op
        XCTAssertTrue(PlaylistReorderLogic.moveSteps(from: [1, 2], onto: 1, count: 5).isEmpty)
    }

    func testDuplicateSongsInPlaylistDragUsesExactDraggedRowIndex() {
        // Same songId appears at raw indices 0 and 3 in the same playlist.
        let dupA = makeRow(index: 1, playlistRawIndex: 0)
        let other1 = makeRow(index: 2, playlistRawIndex: 1)
        let other2 = makeRow(index: 3, playlistRawIndex: 2)
        let dupB = makeRow(index: 1, playlistRawIndex: 3)
        let rows = [dupA, other1, other2, dupB]

        let tracker = SongTableSelectionTracker()
        tracker.syncRows(rows)

        // Drag the SECOND occurrence (raw index 3) without selecting index 0.
        let payload = tracker.beginDrag(for: dupB, rows: rows, playlistId: "pl-dup")
        XCTAssertEqual(payload, MacDraggedSongs(songIds: [dupB.songId]))

        let consumed = tracker.consumePlaylistDrag(matching: payload, playlistId: "pl-dup")
        XCTAssertEqual(consumed, [3], "Dragging the second duplicate must carry raw index 3, not 0")

        // Consuming twice returns nil (cleared after drop).
        XCTAssertNil(tracker.consumePlaylistDrag(matching: payload, playlistId: "pl-dup"))

        // Multi-selecting both occurrences carries both exact indices [0, 3].
        tracker.click(id: dupA.id, command: false, shift: false)
        tracker.click(id: dupB.id, command: true, shift: false)
        let multiPayload = tracker.beginDrag(for: dupB, rows: rows, playlistId: "pl-dup")
        let multiConsumed = tracker.consumePlaylistDrag(matching: multiPayload, playlistId: "pl-dup")
        XCTAssertEqual(multiConsumed, [0, 3])
    }

    func testSelectionFollowsMovedRowAfterReload() {
        let tracker = SongTableSelectionTracker()
        let before = [makeRow(index: 1), makeRow(index: 2), makeRow(index: 3)]
        tracker.syncRows(before)
        tracker.click(id: before[0].id, command: false, shift: false)

        let after = [before[1], makeRow(index: 9), before[2]]
        tracker.selectAfterReload(id: after[1].id)
        tracker.syncRows(before)
        XCTAssertTrue(tracker[before[0].id], "Stale rows must not consume the pending selection")
        tracker.syncRows(after)
        XCTAssertEqual(tracker.selectedIds, [after[1].id])
    }

    func testPartialBatchRemovalKeepsFailedRowsSelected() {
        let rows = [makeRow(index: 1), makeRow(index: 2), makeRow(index: 3)]
        let tracker = SongTableSelectionTracker()
        tracker.syncRows(rows)
        tracker.selectAll()
        XCTAssertEqual(tracker.selectionCount, 3)

        // Simulate row 3 removed successfully, while rows 1 and 2 failed to delete.
        tracker.deselect(ids: [rows[2].id])
        XCTAssertEqual(tracker.selectionCount, 2)
        XCTAssertTrue(tracker[rows[0].id])
        XCTAssertTrue(tracker[rows[1].id])
        XCTAssertFalse(tracker[rows[2].id])
    }

    func testIndexedKeyboardSelectionOnFiveThousandRows() {
        let rows = (1...5000).map { makeRow(index: $0) }
        let tracker = SongTableSelectionTracker()
        tracker.syncRows(rows)

        tracker.click(id: rows[2499].id, command: false, shift: false)
        XCTAssertEqual(tracker.selectedRows(in: rows).map(\.id), [rows[2499].id])

        let next = tracker.move(delta: 1, extend: false)
        XCTAssertEqual(next, rows[2500].id)
        XCTAssertEqual(tracker.selectedRows(in: rows).map(\.id), [rows[2500].id])

        let extended = tracker.move(delta: 1, extend: true)
        XCTAssertEqual(extended, rows[2501].id)
        XCTAssertEqual(tracker.selectedRows(in: rows).map(\.id), [rows[2500].id, rows[2501].id])
    }

    // MARK: - Column Sorting & 5000-Row Scale

    func testSortToggleAndFiveThousandSongPerformance() {
        let rows = (1...5000).map { (i: Int) -> SongTableRowItem in
            let number = String(format: "%04d", 5001 - i)
            let seconds = 120 + i % 240
            let plays = i % 100
            return makeRow(
                index: i,
                title: "Pista \(number)",
                artist: "Artista \(i % 25)",
                durationMs: Int64(seconds * 1000),
                plays: plays,
                listenedMs: Int64(plays * 180_000)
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

    func testListeningPatchesUpdateOnlyChangedRows() {
        let rows = [
            makeRow(index: 1, title: "Uno", artist: "A", plays: 2, listenedMs: 120_000),
            makeRow(index: 2, title: "Dos", artist: "B", plays: 5, listenedMs: 300_000),
            makeRow(index: 3, title: "Tres", artist: "C", plays: 0, listenedMs: 0),
        ]

        let unchangedStats: [String: SongListeningStats] = [
            rows[0].songId: SongListeningStats(plays: 2, listenedMs: 120_000),
            rows[1].songId: SongListeningStats(plays: 5, listenedMs: 300_000),
        ]
        XCTAssertTrue(SongTableRowItem.listeningPatches(in: rows, stats: unchangedStats).isEmpty)

        var updatedStats = unchangedStats
        updatedStats[rows[1].songId] = SongListeningStats(plays: 6, listenedMs: 450_000)

        let patches = SongTableRowItem.listeningPatches(in: rows, stats: updatedStats)
        XCTAssertEqual(patches.count, 1)
        XCTAssertEqual(patches[0].0, 1)
        let patched = patches[0].1
        XCTAssertEqual(patched.id, rows[1].id)
        XCTAssertEqual(patched.songId, rows[1].songId)
        XCTAssertEqual(patched.title, rows[1].title)
        XCTAssertEqual(patched.trackNumber, rows[1].trackNumber)
        XCTAssertEqual(patched.plays, 6)
        XCTAssertEqual(patched.listenedMs, 450_000)
        XCTAssertEqual(patched.formattedPlays, "6")
        XCTAssertEqual(patched.formattedMinutes, "7.5")
    }
}

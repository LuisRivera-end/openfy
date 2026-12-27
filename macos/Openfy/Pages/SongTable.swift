import AppKit
import Observation
import SwiftUI

// MARK: - Columns, Layout Priority & Sorting (Pure, Unit-Tested)

/// Columns of `SongTable`.
/// Order matches Windows desktop parity with Row 17 refinement:
/// Duration does NOT separate Title from Artist (`#`, `Título`, `Artista`, `Álbum`, `Género`, `Duración`, `☆`, `Reproducciones`, `Minutos`, `···`).
enum SongTableColumn: String, CaseIterable, Identifiable, Hashable, Sendable {
    case number
    case title
    case artist
    case album
    case genre
    case duration
    case favorite
    case plays
    case minutes
    case more

    var id: String { rawValue }

    var headerTitle: String {
        switch self {
        case .number: return "#"
        case .title: return "Título"
        case .artist: return "Artista"
        case .album: return "Álbum"
        case .genre: return "Género"
        case .duration: return "Duración"
        case .favorite: return "☆"
        case .plays: return "Reproducciones"
        case .minutes: return "Minutos"
        case .more: return ""
        }
    }

    /// The title has none: it takes the remaining space.
    var width: CGFloat? {
        switch self {
        case .number: return 28
        case .title: return nil
        case .artist, .album: return 124
        case .genre: return 78
        case .duration: return 56
        case .favorite: return 30
        case .plays: return 96
        case .minutes, .more: return 54
        }
    }

    var isSortable: Bool {
        self != .more
    }

    var isRightAligned: Bool {
        self == .duration || self == .plays || self == .minutes
    }

    var isCentered: Bool {
        self == .number || self == .favorite || self == .more
    }
}

enum SongTableMode: Equatable, Hashable, Sendable {
    case standard
    case album
}

/// Pure responsive column-visibility calculator.
/// Hides columns strictly by priority as available content width narrows.
enum SongTableLayout {
    static let standardArtistThreshold: CGFloat = 440
    static let standardPlaysThreshold: CGFloat = 520
    static let standardDurationThreshold: CGFloat = 580
    static let standardAlbumThreshold: CGFloat = 740
    static let standardMinutesThreshold: CGFloat = 740
    static let standardGenreThreshold: CGFloat = 820

    static let albumDurationThreshold: CGFloat = 440
    static let albumMinutesThreshold: CGFloat = 580

    static func visibleColumns(forWidth width: CGFloat, mode: SongTableMode) -> [SongTableColumn] {
        var columns: [SongTableColumn] = [.number, .title]

        if width >= standardArtistThreshold {
            columns.append(.artist)
        }

        if mode == .standard {
            if width >= standardAlbumThreshold {
                columns.append(.album)
            }
            if width >= standardGenreThreshold {
                columns.append(.genre)
            }
        }

        let durationMin = mode == .album ? albumDurationThreshold : standardDurationThreshold
        if width >= durationMin {
            columns.append(.duration)
        }

        if width >= standardArtistThreshold {
            columns.append(.favorite)
        }

        if width >= standardPlaysThreshold {
            columns.append(.plays)
        }

        let minutesMin = mode == .album ? albumMinutesThreshold : standardMinutesThreshold
        if width >= minutesMin {
            columns.append(.minutes)
        }

        columns.append(.more)
        return columns
    }

    /// When the `Artista` column is hidden by width, the artist name folds directly under `Título`.
    static func showsInlineArtistSubtitle(forWidth width: CGFloat, mode: SongTableMode) -> Bool {
        width < standardArtistThreshold
    }
}

/// Pure column sort state for `SongTable`.
struct SongTableSort: Equatable, Hashable, Sendable {
    var column: SongTableColumn?
    var descending: Bool

    static let original = SongTableSort(column: nil, descending: false)

    mutating func toggle(_ target: SongTableColumn) {
        guard target.isSortable else { return }
        if target == .number {
            if column == nil {
                descending.toggle()
            } else {
                column = nil
                descending = false
            }
            return
        }
        if column == target {
            descending.toggle()
        } else {
            column = target
            // Numeric listening metrics naturally start descending (most played / most minutes first).
            descending = (target == .plays || target == .minutes || target == .favorite)
        }
    }

    static func sort(_ rows: [SongTableRowItem], by sort: SongTableSort) -> [SongTableRowItem] {
        guard let column = sort.column else {
            return sort.descending ? Array(rows.reversed()) : rows
        }
        return rows.sorted { lhs, rhs in
            let order = compare(lhs, rhs, by: column)
            if order == .orderedSame {
                if lhs.trackNumber != rhs.trackNumber {
                    return lhs.trackNumber < rhs.trackNumber
                }
                return lhs.id < rhs.id
            }
            return sort.descending ? (order == .orderedDescending) : (order == .orderedAscending)
        }
    }

    private static func compare(
        _ lhs: SongTableRowItem,
        _ rhs: SongTableRowItem,
        by column: SongTableColumn
    ) -> ComparisonResult {
        switch column {
        case .number, .more:
            if lhs.trackNumber != rhs.trackNumber {
                return lhs.trackNumber < rhs.trackNumber ? .orderedAscending : .orderedDescending
            }
            return .orderedSame
        case .title:
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        case .artist:
            let primary = lhs.artistLine.localizedCaseInsensitiveCompare(rhs.artistLine)
            return primary != .orderedSame ? primary : lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        case .album:
            let primary = (lhs.albumTitle ?? "").localizedCaseInsensitiveCompare(rhs.albumTitle ?? "")
            return primary != .orderedSame ? primary : lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        case .genre:
            let primary = (lhs.genre ?? "").localizedCaseInsensitiveCompare(rhs.genre ?? "")
            return primary != .orderedSame ? primary : lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        case .duration:
            let l = lhs.durationSeconds ?? 0
            let r = rhs.durationSeconds ?? 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        case .favorite:
            if lhs.isFavorite != rhs.isFavorite {
                return (!lhs.isFavorite && rhs.isFavorite) ? .orderedAscending : .orderedDescending
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        case .plays:
            if lhs.plays != rhs.plays {
                return lhs.plays < rhs.plays ? .orderedAscending : .orderedDescending
            }
            if lhs.listenedMs != rhs.listenedMs {
                return lhs.listenedMs < rhs.listenedMs ? .orderedAscending : .orderedDescending
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        case .minutes:
            if lhs.listenedMs != rhs.listenedMs {
                return lhs.listenedMs < rhs.listenedMs ? .orderedAscending : .orderedDescending
            }
            if lhs.plays != rhs.plays {
                return lhs.plays < rhs.plays ? .orderedAscending : .orderedDescending
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        }
    }
}

// MARK: - Unified Row Model

/// Lightweight immutable row snapshot rendered by `SongTable`.
/// Built off-main-thread or lazily per update so `body` never decodes JSON or filters rows.
struct SongTableRowItem: Identifiable, Hashable, Sendable {
    let id: String
    let songId: String
    let trackNumber: Int
    let title: String
    let artistLine: String
    let albumTitle: String?
    let genre: String?
    let durationSeconds: Double?
    let plays: Int
    let listenedMs: Int64
    let artwork: String?
    let isLocal: Bool
    let isDownloaded: Bool
    let isFavorite: Bool
    let canDownload: Bool
    let actionTarget: SongActionTarget
    let track: Track?
    let playlistRawIndex: Int?
    let formatBadge: String?

    init(
        record: SongRecord,
        number: Int,
        downloads: [String: DownloadRecord],
        stats: SongListeningStats? = nil,
        genre: String? = nil,
        rowId: String? = nil,
        playlistRawIndex: Int? = nil,
        showFormatBadge: Bool = false
    ) {
        let resolvedGenre = genre
        let ready = record.isLocal || record.offlineReady || downloads[record.id]?.downloadState == .ready
        let joinedArtists = record.artists.joined(separator: ", ")
        self.id = rowId ?? record.id
        self.songId = record.id
        self.trackNumber = number
        self.title = record.title
        self.artistLine = joinedArtists.isEmpty ? record.artist : joinedArtists
        self.albumTitle = record.album
        self.genre = resolvedGenre
        self.durationSeconds = record.duration > 0 ? Double(record.duration) / 1000.0 : nil
        self.plays = stats?.plays ?? 0
        self.listenedMs = stats?.listenedMs ?? 0
        self.artwork = record.artwork
        self.isLocal = record.isLocal
        self.isDownloaded = ready
        self.isFavorite = record.favorite
        self.canDownload = !record.isLocal && record.videoId != nil
        self.actionTarget = .record(record)
        self.track = record.track
        self.playlistRawIndex = playlistRawIndex
        self.formatBadge = showFormatBadge && record.isLocal ? MacPageFormat.localFileExtensionBadge(for: record.path) : nil
    }

    init(
        song: YouTubeSong,
        number: Int,
        library: [String: SongRecord],
        downloads: [String: DownloadRecord],
        favoriteIds: Set<String>,
        stats: SongListeningStats? = nil,
        genre: String? = nil
    ) {
        let songId = SongRecord.youtubeId(song.videoId)
        let stored = library[songId]
        let ready = stored?.offlineReady == true || downloads[songId]?.downloadState == .ready
        self.id = songId
        self.songId = songId
        self.trackNumber = number
        self.title = song.title
        self.artistLine = song.artists.joined(separator: ", ")
        self.albumTitle = song.album ?? stored?.album
        self.genre = genre
        self.durationSeconds = song.duration ?? (stored.flatMap { $0.duration > 0 ? Double($0.duration) / 1000.0 : nil })
        self.plays = stats?.plays ?? 0
        self.listenedMs = stats?.listenedMs ?? 0
        self.artwork = song.artwork ?? stored?.artwork
        self.isLocal = false
        self.isDownloaded = ready
        self.isFavorite = favoriteIds.contains(songId)
        self.canDownload = true
        self.actionTarget = .youtube(song)
        self.track = Track(song: song)
        self.playlistRawIndex = nil
        self.formatBadge = nil
    }

    var formattedDuration: String {
        guard let durationSeconds, durationSeconds.isFinite, durationSeconds > 0 else { return "—" }
        return Theme.TimeFormat.mmss(durationSeconds)
    }

    var formattedMinutes: String {
        MacPageFormat.minutesDecimal(listenedMs)
    }
}

// MARK: - Selection & Context Menu Rules (Pure, Unit-Tested)

enum SongTableContextAction: Equatable, Hashable, Sendable {
    case playNext
    case addToQueue
    case toggleFavorite
    case addToPlaylist
    case download
    case pauseDownload
    case resumeDownload
    case retryDownload
    case removeDownload
    case goToAlbum
    case goToArtist
    case share
    case moveUpInPlaylist
    case moveDownInPlaylist
    case removeFromPlaylist
    case deleteLocal
}

/// Pure multi-selection and context-action resolution for `SongTable`.
struct SongTableSelection: Equatable, Sendable {
    var selectedIds: Set<String> = []
    var anchorId: String?

    mutating func click(
        id: String,
        orderedIds: [String],
        indexById: [String: Int]? = nil,
        command: Bool,
        shift: Bool
    ) {
        if shift, let anchor = anchorId,
           let start = indexById?[anchor] ?? orderedIds.firstIndex(of: anchor),
           let end = indexById?[id] ?? orderedIds.firstIndex(of: id) {
            let lower = min(start, end)
            let upper = max(start, end)
            let range = Set(orderedIds[lower...upper])
            if command {
                selectedIds.formUnion(range)
            } else {
                selectedIds = range
            }
            return
        }
        if command {
            if selectedIds.contains(id) {
                selectedIds.remove(id)
            } else {
                selectedIds.insert(id)
                anchorId = id
            }
            return
        }
        selectedIds = [id]
        anchorId = id
    }

    mutating func selectAll(orderedIds: [String]) {
        selectedIds = Set(orderedIds)
        anchorId = orderedIds.first
    }

    mutating func clear() {
        selectedIds.removeAll()
        anchorId = nil
    }

    mutating func remove(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        selectedIds.subtract(ids)
        if let anchorId, !selectedIds.contains(anchorId) {
            self.anchorId = selectedIds.first
        }
    }

    mutating func prune(validIds: Set<String>) {
        selectedIds = selectedIds.intersection(validIds)
        if let anchorId, !validIds.contains(anchorId) {
            self.anchorId = selectedIds.first
        }
    }

    mutating func prune(contains: (String) -> Bool) {
        guard !selectedIds.isEmpty || anchorId != nil else { return }
        selectedIds = selectedIds.filter(contains)
        if let anchorId, !contains(anchorId) {
            self.anchorId = selectedIds.first
        }
    }

    mutating func move(
        delta: Int,
        orderedIds: [String],
        indexById: [String: Int]? = nil,
        extend: Bool
    ) -> String? {
        guard !orderedIds.isEmpty else { return nil }
        let currentIndex: Int
        if let anchor = anchorId, let idx = indexById?[anchor] ?? orderedIds.firstIndex(of: anchor) {
            currentIndex = idx
        } else if let idx = firstSelectedIndex(orderedIds: orderedIds, indexById: indexById) {
            currentIndex = idx
        } else {
            currentIndex = delta >= 0 ? -1 : orderedIds.count
        }
        let nextIndex = min(max(currentIndex + delta, 0), orderedIds.count - 1)
        let targetId = orderedIds[nextIndex]
        if extend {
            selectedIds.insert(targetId)
        } else {
            selectedIds = [targetId]
        }
        anchorId = targetId
        return targetId
    }

    private func firstSelectedIndex(orderedIds: [String], indexById: [String: Int]?) -> Int? {
        guard !selectedIds.isEmpty else { return nil }
        if let indexById, selectedIds.count * 4 < orderedIds.count {
            return selectedIds.compactMap { indexById[$0] }.min()
        }
        return orderedIds.firstIndex(where: { selectedIds.contains($0) })
    }

    /// Resolves which rows a context menu or drag acts on.
    /// If the clicked row is part of the current selection, acts on ALL selected rows in visual order;
    /// otherwise acts only on the clicked row.
    func targetIds(
        for clickedId: String,
        orderedIds: [String],
        indexById: [String: Int]? = nil
    ) -> [String] {
        guard selectedIds.contains(clickedId) else {
            return [clickedId]
        }
        if let indexById, selectedIds.count * 4 < orderedIds.count {
            return selectedIds
                .compactMap { id -> (Int, String)? in
                    guard let idx = indexById[id] else { return nil }
                    return (idx, id)
                }
                .sorted { $0.0 < $1.0 }
                .map(\.1)
        }
        return orderedIds.filter { selectedIds.contains($0) }
    }

    /// Resolves selected rows in visual order without scanning all rows when the selection is small.
    func selectedRows(
        in rows: [SongTableRowItem],
        indexById: [String: Int]? = nil
    ) -> [SongTableRowItem] {
        guard !selectedIds.isEmpty else { return [] }
        if selectedIds.count == 1, let onlyId = selectedIds.first,
           let idx = indexById?[onlyId], rows.indices.contains(idx) {
            return [rows[idx]]
        }
        if let indexById, selectedIds.count * 4 < rows.count {
            let indices = selectedIds.compactMap { indexById[$0] }.sorted()
            return indices.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
        }
        return rows.filter { selectedIds.contains($0.id) }
    }

    /// Resolves dragged rows in visual order (all selected rows if `row` is selected, otherwise `[row]`).
    func draggedRows(
        for row: SongTableRowItem,
        rows: [SongTableRowItem],
        indexById: [String: Int]? = nil
    ) -> [SongTableRowItem] {
        guard selectedIds.contains(row.id) else {
            return [row]
        }
        let selected = selectedRows(in: rows, indexById: indexById)
        return selected.isEmpty ? [row] : selected
    }

    /// Builds `MacDraggedSongs` payload for dragging a row (or the entire active multi-selection).
    func draggedSongs(
        for row: SongTableRowItem,
        rows: [SongTableRowItem],
        indexById: [String: Int]? = nil
    ) -> MacDraggedSongs {
        let targets = draggedRows(for: row, rows: rows, indexById: indexById)
        var seen = Set<String>()
        let songIds = targets.compactMap { candidate -> String? in
            seen.insert(candidate.songId).inserted ? candidate.songId : nil
        }
        return MacDraggedSongs(songIds: songIds)
    }

    /// Computes which context-menu actions are valid for `items`.
    /// Single-song-only actions (`goToAlbum`, `goToArtist`, `share`, `moveUpInPlaylist`, `moveDownInPlaylist`)
    /// disappear automatically when multiple rows are selected (Requirement 3).
    static func availableActions(
        for items: [SongTableRowItem],
        inPlaylist: Bool,
        canReorderPlaylist: Bool = false,
        playlistTotalCount: Int = 0,
        downloadStates: [String: DownloadState] = [:]
    ) -> [SongTableContextAction] {
        guard !items.isEmpty else { return [] }
        let isSingle = items.count == 1
        var actions: [SongTableContextAction] = []

        if items.contains(where: { $0.track != nil }) {
            actions.append(.playNext)
            actions.append(.addToQueue)
        }
        actions.append(.toggleFavorite)
        actions.append(.addToPlaylist)

        if isSingle, let only = items.first {
            if only.canDownload {
                let state = only.actionTarget.resolvedDownloadState(downloadStates[only.songId])
                for dlAction in SongDownloadAction.available(for: state) {
                    switch dlAction {
                    case .enqueue: actions.append(.download)
                    case .pause: actions.append(.pauseDownload)
                    case .resume: actions.append(.resumeDownload)
                    case .retry: actions.append(.retryDownload)
                    case .remove: actions.append(.removeDownload)
                    }
                }
            }
            if only.actionTarget.albumTarget != nil {
                actions.append(.goToAlbum)
            }
            if !only.actionTarget.artistTargets.isEmpty {
                actions.append(.goToArtist)
            }
            if !only.isLocal, let videoId = only.actionTarget.videoId,
               ListeningEntryCodec.isValidYouTubeVideoId(videoId) {
                actions.append(.share)
            }
            if inPlaylist, canReorderPlaylist, let rawIndex = only.playlistRawIndex {
                if rawIndex > 0 { actions.append(.moveUpInPlaylist) }
                if rawIndex + 1 < playlistTotalCount { actions.append(.moveDownInPlaylist) }
            }
        } else {
            let hasDownloadable = items.contains { item in
                item.canDownload && !item.isDownloaded
            }
            if hasDownloadable {
                actions.append(.download)
            }
        }

        if inPlaylist {
            actions.append(.removeFromPlaylist)
        }

        if items.allSatisfy(\.isLocal) {
            actions.append(.deleteLocal)
        }

        return actions
    }
}

/// One sequential `movePlaylistEntry(from:to:)` operation.
struct PlaylistReorderStep: Equatable, Hashable, Sendable {
    let from: Int
    let to: Int
}

/// Active in-table playlist drag metadata keeping exact row indices even for duplicate songs.
struct PlaylistDragContext: Equatable, Sendable {
    let playlistId: String
    let sourceRawIndices: [Int]
    let songIds: [String]
}

/// Pure playlist drag-and-drop index calculation supporting single and multi-row moves.
enum PlaylistReorderLogic {
    /// Resolves destination index when moving a single `sourceIndex` onto `targetIndex` within `count` entries.
    static func destinationIndex(from sourceIndex: Int, onto targetIndex: Int, count: Int) -> Int? {
        guard count > 1,
              (0..<count).contains(sourceIndex),
              (0..<count).contains(targetIndex),
              sourceIndex != targetIndex else {
            return nil
        }
        return targetIndex
    }

    /// Computes the desired index permutation after moving all valid `sourceIndices` onto `targetIndex`,
    /// preserving the relative order of the dragged selection.
    static func reorderedOrder(from sourceIndices: [Int], onto targetIndex: Int, count: Int) -> [Int] {
        let identity = Array(0..<max(0, count))
        guard count > 1, (0..<count).contains(targetIndex) else { return identity }
        let moving = Array(Set(sourceIndices.filter { (0..<count).contains($0) })).sorted()
        guard !moving.isEmpty else { return identity }

        let movingSet = Set(moving)
        let remaining = identity.filter { !movingSet.contains($0) }
        let removedBefore = moving.prefix(while: { $0 < targetIndex }).count
        let allMovingDown = moving.allSatisfy { $0 < targetIndex }
        let rawInsertion = allMovingDown ? (targetIndex - removedBefore + 1) : (targetIndex - removedBefore)
        let insertionOffset = max(0, min(rawInsertion, remaining.count))

        var result: [Int] = []
        result.reserveCapacity(count)
        result.append(contentsOf: remaining[..<insertionOffset])
        result.append(contentsOf: moving)
        result.append(contentsOf: remaining[insertionOffset...])
        return result
    }

    /// Computes the exact minimal sequence of single-item `movePlaylistEntry(from:to:)` steps
    /// that transforms `0..<count` into `reorderedOrder(from:onto:count:)`, preserving selection order.
    static func moveSteps(from sourceIndices: [Int], onto targetIndex: Int, count: Int) -> [PlaylistReorderStep] {
        guard count > 1, (0..<count).contains(targetIndex) else { return [] }
        let moving = Array(Set(sourceIndices.filter { (0..<count).contains($0) })).sorted()
        guard !moving.isEmpty else { return [] }

        let desired = reorderedOrder(from: moving, onto: targetIndex, count: count)
        let identity = Array(0..<count)
        guard desired != identity else { return [] }

        let removedBefore = moving.prefix(while: { $0 < targetIndex }).count
        let allMovingDown = moving.allSatisfy { $0 < targetIndex }
        let remainingCount = count - moving.count
        let rawInsertion = allMovingDown ? (targetIndex - removedBefore + 1) : (targetIndex - removedBefore)
        let blockStart = max(0, min(rawInsertion, remainingCount))

        var current = identity
        var steps: [PlaylistReorderStep] = []
        steps.reserveCapacity(moving.count)

        // Pass 1: move items that belong to the right of their current position (descending order).
        for k in stride(from: moving.count - 1, through: 0, by: -1) {
            let item = moving[k]
            let dest = blockStart + k
            guard let from = current.firstIndex(of: item), from < dest else { continue }
            let moved = current.remove(at: from)
            current.insert(moved, at: dest)
            steps.append(PlaylistReorderStep(from: from, to: dest))
        }

        // Pass 2: move items that belong to the left of their current position (ascending order).
        for k in 0..<moving.count {
            let item = moving[k]
            let dest = blockStart + k
            guard let from = current.firstIndex(of: item), from > dest else { continue }
            let moved = current.remove(at: from)
            current.insert(moved, at: dest)
            steps.append(PlaylistReorderStep(from: from, to: dest))
        }

        return steps
    }
}

// MARK: - O(1) Keyed Observation Trackers (Zero Full-Table Redraws)

/// Keyed `@Observable` selection tracker with cached row index so clicking, keyboard navigation,
/// dragging, and context menus never scan 5,000 rows per redraw.
@MainActor
@Observable
final class SongTableSelectionTracker {
    @ObservationIgnored private var model = SongTableSelection()
    @ObservationIgnored private var cachedOrderedIds: [String] = []
    @ObservationIgnored private var cachedIndexById: [String: Int] = [:]
    @ObservationIgnored private var activePlaylistDrag: PlaylistDragContext?
    @ObservationIgnored private var pendingSelectionId: String?
    private(set) var selectionCount = 0

    subscript(_ rowId: String) -> Bool {
        access(keyPath: \.[rowId])
        return model.selectedIds.contains(rowId)
    }

    var selectedIds: Set<String> { model.selectedIds }

    /// Synchronizes the cached ID index when the table's row array changes and prunes vanished selections.
    func syncRows(_ rows: [SongTableRowItem]) {
        if cachedOrderedIds.count == rows.count {
            var identical = true
            for index in rows.indices where cachedOrderedIds[index] != rows[index].id {
                identical = false
                break
            }
            if identical { return }
        }

        var ids: [String] = []
        ids.reserveCapacity(rows.count)
        var map: [String: Int] = [:]
        map.reserveCapacity(rows.count)
        for (index, row) in rows.enumerated() {
            ids.append(row.id)
            map[row.id] = index
        }
        cachedOrderedIds = ids
        cachedIndexById = map
        let movedId = pendingSelectionId
        pendingSelectionId = nil
        mutate { selection in
            if let movedId, map[movedId] != nil {
                selection.selectedIds = [movedId]
                selection.anchorId = movedId
            } else {
                selection.prune { map[$0] != nil }
            }
        }
    }

    /// Playlist row ids contain their index, so a moved row gets a new id once the table reloads.
    func selectAfterReload(id: String) {
        pendingSelectionId = id
    }

    func click(id: String, command: Bool, shift: Bool) {
        pendingSelectionId = nil
        mutate {
            $0.click(
                id: id,
                orderedIds: cachedOrderedIds,
                indexById: cachedIndexById,
                command: command,
                shift: shift
            )
        }
    }

    func selectAll() {
        mutate { $0.selectAll(orderedIds: cachedOrderedIds) }
    }

    func clear() {
        mutate { $0.clear() }
    }

    func deselect(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        mutate { $0.remove(ids: ids) }
    }

    @discardableResult
    func move(delta: Int, extend: Bool) -> String? {
        var result: String?
        mutate {
            result = $0.move(
                delta: delta,
                orderedIds: cachedOrderedIds,
                indexById: cachedIndexById,
                extend: extend
            )
        }
        return result
    }

    func selectedRows(in rows: [SongTableRowItem]) -> [SongTableRowItem] {
        model.selectedRows(in: rows, indexById: cachedIndexById)
    }

    func targetRows(for row: SongTableRowItem, in rows: [SongTableRowItem], multiSelectAware: Bool) -> [SongTableRowItem] {
        guard multiSelectAware else { return [row] }
        return model.draggedRows(for: row, rows: rows, indexById: cachedIndexById)
    }

    func beginDrag(
        for row: SongTableRowItem,
        rows: [SongTableRowItem],
        playlistId: String?
    ) -> MacDraggedSongs {
        let targets = model.draggedRows(for: row, rows: rows, indexById: cachedIndexById)
        var seen = Set<String>()
        let songIds = targets.compactMap { candidate -> String? in
            seen.insert(candidate.songId).inserted ? candidate.songId : nil
        }
        if let playlistId {
            let rawIndices = targets.compactMap(\.playlistRawIndex).sorted()
            activePlaylistDrag = PlaylistDragContext(
                playlistId: playlistId,
                sourceRawIndices: rawIndices,
                songIds: songIds
            )
        } else {
            activePlaylistDrag = nil
        }
        return MacDraggedSongs(songIds: songIds)
    }

    func consumePlaylistDrag(matching payload: MacDraggedSongs, playlistId: String) -> [Int]? {
        defer { activePlaylistDrag = nil }
        guard let active = activePlaylistDrag,
              active.playlistId == playlistId,
              active.songIds == payload.songIds,
              !active.sourceRawIndices.isEmpty else {
            return nil
        }
        return active.sourceRawIndices
    }

    private func mutate(_ work: (inout SongTableSelection) -> Void) {
        let before = model.selectedIds
        work(&model)
        let after = model.selectedIds
        let diff = before.symmetricDifference(after)
        for id in diff {
            withMutation(keyPath: \.[id]) {}
        }
        if selectionCount != after.count {
            selectionCount = after.count
        }
    }
}

// MARK: - Playlist Context Callback Bundle

struct SongTablePlaylistBehavior {
    let playlistId: String
    let totalCount: Int
    let canReorder: Bool
    /// Moves one or more raw playlist indices onto `targetRawIndex`, returning `true` when all moves succeeded.
    let onReorderIndices: ([Int], Int) -> Bool
    /// Removes raw playlist indices, returning the exact subset of indices actually deleted.
    let onRemoveIndices: ([Int]) -> Set<Int>
}

// MARK: - Main SongTable View

/// High-performance macOS song table supporting 5,000+ rows with lazy virtualization,
/// O(1) current-song and selection invalidation, priority column hiding, column sorting,
/// multi-selection, native context menus, Delete/Return/Arrow keys, `MacDraggedSongs`,
/// and playlist drag-to-reorder.
struct SongTable: View {
    let rows: [SongTableRowItem]
    let mode: SongTableMode
    let sort: SongTableSort
    let onSortChange: ((SongTableColumn) -> Void)?
    let playlist: SongTablePlaylistBehavior?
    let onPlay: (SongTableRowItem, [SongTableRowItem]) -> Void
    let onToggleFavorite: ([SongTableRowItem]) -> Void
    let onDeleteLocal: (([SongTableRowItem]) -> Void)?
    let onError: (String) -> Void

    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyOpenSongDetail) private var openDetail
    @Environment(\.requestDownloadRemoval) private var requestDownloadRemoval
    @Environment(\.locale) private var locale
    @Environment(\.displayScale) private var displayScale

    @State private var selectionTracker = SongTableSelectionTracker()
    @State private var tableWidth: CGFloat = 880
    @State private var addToPlaylistItems: [SongTableRowItem]?
    @State private var pendingLocalDeleteItems: [SongTableRowItem]?
    @State private var dropTargetedRowId: String?

    init(
        rows: [SongTableRowItem],
        mode: SongTableMode = .standard,
        sort: SongTableSort = .original,
        onSortChange: ((SongTableColumn) -> Void)? = nil,
        playlist: SongTablePlaylistBehavior? = nil,
        onPlay: @escaping (SongTableRowItem, [SongTableRowItem]) -> Void,
        onToggleFavorite: @escaping ([SongTableRowItem]) -> Void,
        onDeleteLocal: (([SongTableRowItem]) -> Void)? = nil,
        onError: @escaping (String) -> Void = { _ in }
    ) {
        self.rows = rows
        self.mode = mode
        self.sort = sort
        self.onSortChange = onSortChange
        self.playlist = playlist
        self.onPlay = onPlay
        self.onToggleFavorite = onToggleFavorite
        self.onDeleteLocal = onDeleteLocal
        self.onError = onError
    }

    private var visibleColumns: [SongTableColumn] {
        SongTableLayout.visibleColumns(forWidth: tableWidth, mode: mode)
    }

    private var showsInlineArtist: Bool {
        SongTableLayout.showsInlineArtistSubtitle(forWidth: tableWidth, mode: mode)
    }

    private var localDeleteAlertBinding: Binding<Bool> {
        Binding(
            get: { pendingLocalDeleteItems != nil },
            set: { if !$0 { pendingLocalDeleteItems = nil } }
        )
    }

    var body: some View {
        let columns = visibleColumns
        let inlineArtist = showsInlineArtist
        let rowHeight: CGFloat = mode == .album ? 46 : 52

        tableContainer(columns: columns, inlineArtist: inlineArtist, rowHeight: rowHeight)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                if newWidth > 0, abs(newWidth - tableWidth) > 2 {
                    tableWidth = newWidth
                }
            }
            .onAppear {
                selectionTracker.syncRows(rows)
            }
            .onChange(of: rows) { _, updated in
                selectionTracker.syncRows(updated)
            }
            .sheet(
                isPresented: Binding(
                    get: { addToPlaylistItems != nil },
                    set: { if !$0 { addToPlaylistItems = nil } }
                )
            ) {
                if let targets = addToPlaylistItems {
                    MacBatchAddToPlaylistSheet(items: targets, onError: onError)
                        .environment(\.openfyColors, colors)
                }
            }
            .alert(localDeleteTitle, isPresented: localDeleteAlertBinding) {
                Button("Cancelar", role: .cancel) { pendingLocalDeleteItems = nil }
                Button("Eliminar", role: .destructive) { confirmDeleteLocalItems() }
            } message: {
                Text(verbatim: localDeleteMessage)
            }
    }

    private func tableContainer(
        columns: [SongTableColumn],
        inlineArtist: Bool,
        rowHeight: CGFloat
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
        let hairline = 1.0 / max(displayScale, 1.0)

        return LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
            Section {
                SongRowWindow(rows: rows, rowHeight: rowHeight) { row in
                    songRowView(
                        row: row,
                        columns: columns,
                        inlineArtist: inlineArtist,
                        rowHeight: rowHeight
                    )
                }
            } header: {
                SongTableHeaderBar(
                    columns: columns,
                    sort: sort,
                    isSortable: onSortChange != nil,
                    onHeaderClick: { column in onSortChange?(column) }
                )
            }
        }
        .background {
            if colors.style == .minimal {
                shape.fill(colors.surface)
                    .overlay(shape.strokeBorder(colors.line, lineWidth: hairline))
            } else if colors.style == .clay {
                Color.clear.openfySurface(.surface, cornerRadius: colors.radii.card)
            } else {
                shape.fill(colors.surface.opacity(colors.isDark ? 0.52 : 0.72))
                    .overlay(shape.strokeBorder(colors.line, lineWidth: hairline))
            }
        }
        .clipShape(shape)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.return) { handleReturnKey() }
        .onKeyPress(.delete) { handleDeleteKey() }
        .onKeyPress(.deleteForward) { handleDeleteKey() }
        .onKeyPress(.upArrow) { handleArrowKey(delta: -1) }
        .onKeyPress(.downArrow) { handleArrowKey(delta: 1) }
        .onKeyPress(characters: CharacterSet(charactersIn: "aA")) { press in
            guard press.modifiers.contains(.command) else { return .ignored }
            selectionTracker.syncRows(rows)
            selectionTracker.selectAll()
            return .handled
        }
    }

    @ViewBuilder
    private func songRowView(
        row: SongTableRowItem,
        columns: [SongTableColumn],
        inlineArtist: Bool,
        rowHeight: CGFloat
    ) -> some View {
        let canReorder = playlist?.canReorder == true
        let baseRow = SongTableRowCell(
            row: row,
            columns: columns,
            mode: mode,
            showsInlineArtist: inlineArtist,
            rowHeight: rowHeight,
            isDropTargeted: dropTargetedRowId == row.id,
            selectionTracker: selectionTracker,
            onSingleClick: { handleRowClick(row) },
            onDoubleClick: { playRow(row) },
            onPlayToggle: { togglePlayRow(row) },
            onToggleFavorite: { onToggleFavorite([row]) },
            onQuickAddToQueue: { quickEnqueue(row) },
            onOpenAlbum: {
                if let album = row.actionTarget.albumTarget { openDetail(album) }
            },
            onOpenArtist: {
                if let artist = row.actionTarget.artistTarget { openDetail(artist) }
            },
            menuContent: {
                OnDemandMenu { rowContextMenu(for: row, multiSelectAware: false) }
            }
        )
        .draggable(
            selectionTracker.beginDrag(
                for: row,
                rows: rows,
                playlistId: canReorder ? playlist?.playlistId : nil
            )
        )
        .contextMenu {
            OnDemandMenu { rowContextMenu(for: row, multiSelectAware: true) }
        }

        if canReorder, let playlistBehavior = playlist {
            baseRow.dropDestination(for: MacDraggedSongs.self) { payloads, _ in
                dropTargetedRowId = nil
                return handlePlaylistDrop(payloads, onto: row, playlist: playlistBehavior)
            } isTargeted: { targeted in
                if targeted {
                    dropTargetedRowId = row.id
                } else if dropTargetedRowId == row.id {
                    dropTargetedRowId = nil
                }
            }
        } else {
            baseRow
        }
    }

    // MARK: - Selection, Playback & Keyboard Handlers

    private func handleRowClick(_ row: SongTableRowItem) {
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        selectionTracker.syncRows(rows)
        selectionTracker.click(
            id: row.id,
            command: flags.contains(.command),
            shift: flags.contains(.shift)
        )
    }

    private func playRow(_ row: SongTableRowItem) {
        onPlay(row, rows)
    }

    private func togglePlayRow(_ row: SongTableRowItem) {
        if playback.isCurrent(songId: row.songId) {
            playback.togglePlayPause()
        } else {
            onPlay(row, rows)
        }
    }

    private func quickEnqueue(_ row: SongTableRowItem) {
        guard let track = row.track else { return }
        playback.userAddToQueue([track])
    }

    private func handleReturnKey() -> KeyPress.Result {
        selectionTracker.syncRows(rows)
        guard let first = selectionTracker.selectedRows(in: rows).first else { return .ignored }
        onPlay(first, rows)
        return .handled
    }

    private func handleDeleteKey() -> KeyPress.Result {
        selectionTracker.syncRows(rows)
        let selected = selectionTracker.selectedRows(in: rows)
        guard !selected.isEmpty else { return .ignored }

        if let playlistBehavior = playlist {
            let indices = selected.compactMap(\.playlistRawIndex).sorted(by: >)
            guard !indices.isEmpty else { return .ignored }
            let removedIndices = playlistBehavior.onRemoveIndices(indices)
            let removedRowIds = Set(selected.compactMap { row -> String? in
                guard let raw = row.playlistRawIndex, removedIndices.contains(raw) else { return nil }
                return row.id
            })
            selectionTracker.deselect(ids: removedRowIds)
            return .handled
        }

        let localItems = selected.filter(\.isLocal)
        if !localItems.isEmpty && localItems.count == selected.count {
            pendingLocalDeleteItems = localItems
            return .handled
        }
        return .ignored
    }

    private func handleArrowKey(delta: Int) -> KeyPress.Result {
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        selectionTracker.syncRows(rows)
        if flags.contains(.option), let playlistBehavior = playlist, playlistBehavior.canReorder {
            let selected = selectionTracker.selectedRows(in: rows)
            if selected.count == 1, let only = selected.first, let rawIndex = only.playlistRawIndex {
                let target = rawIndex + delta
                if let dest = PlaylistReorderLogic.destinationIndex(
                    from: rawIndex,
                    onto: target,
                    count: playlistBehavior.totalCount
                ) {
                    if playlistBehavior.onReorderIndices([rawIndex], dest) {
                        selectionTracker.selectAfterReload(id: "\(dest):\(only.songId)")
                    }
                }
                return .handled
            }
        }
        _ = selectionTracker.move(delta: delta, extend: flags.contains(.shift))
        return .handled
    }

    private func handlePlaylistDrop(
        _ payloads: [MacDraggedSongs],
        onto targetRow: SongTableRowItem,
        playlist: SongTablePlaylistBehavior
    ) -> Bool {
        guard let targetRaw = targetRow.playlistRawIndex,
              let payload = payloads.first else {
            return false
        }
        let sourceRawIndices: [Int]
        if let tracked = selectionTracker.consumePlaylistDrag(matching: payload, playlistId: playlist.playlistId) {
            // A sync may have changed the playlist during the drag: the indices must still name the same songs.
            let wanted = Set(tracked)
            var seen = Set<String>()
            let current = rows
                .filter { $0.playlistRawIndex.map(wanted.contains) ?? false }
                .map(\.songId)
                .filter { seen.insert($0).inserted }
            guard current == payload.songIds else { return false }
            sourceRawIndices = tracked
        } else {
            // Fallback only when a drop arrives without local drag metadata (never guess duplicate indices blindly).
            let wanted = Set(payload.songIds)
            let matched = rows.filter { wanted.contains($0.songId) }.compactMap(\.playlistRawIndex)
            guard matched.count == payload.songIds.count else { return false }
            sourceRawIndices = matched.sorted()
        }
        guard !PlaylistReorderLogic.moveSteps(
            from: sourceRawIndices,
            onto: targetRaw,
            count: playlist.totalCount
        ).isEmpty else {
            return false
        }
        return playlist.onReorderIndices(sourceRawIndices, targetRaw)
    }

    // MARK: - Context Menu Builder (Single & Multi-Selection)

    @ViewBuilder
    private func rowContextMenu(for row: SongTableRowItem, multiSelectAware: Bool) -> some View {
        let items = selectionTracker.targetRows(for: row, in: rows, multiSelectAware: multiSelectAware)
        let downloadStates = items.reduce(into: [String: DownloadState]()) { map, item in
            if let state = library.downloadRow(item.songId)?.downloadState {
                map[item.songId] = state
            }
        }
        let actions = SongTableSelection.availableActions(
            for: items,
            inPlaylist: playlist != nil,
            canReorderPlaylist: playlist?.canReorder == true,
            playlistTotalCount: playlist?.totalCount ?? 0,
            downloadStates: downloadStates
        )

        if items.count > 1 {
            Text(verbatim: String(
                format: AppearancePreferences.localized("%lld canciones seleccionadas", locale: locale),
                items.count
            ))
            Divider()
        }

        contextActionItems(items: items, actions: actions)
    }

    @ViewBuilder
    private func contextActionItems(
        items: [SongTableRowItem],
        actions: [SongTableContextAction]
    ) -> some View {
        let tracks = items.compactMap(\.track)
        let allFavorites = !items.isEmpty && items.allSatisfy { library.favoriteIds.contains($0.songId) }

        if actions.contains(.playNext) {
            Button {
                playback.userPlayNext(tracks)
            } label: {
                Label("Reproducir a continuación", systemImage: "text.insert")
            }
        }

        if actions.contains(.addToQueue) {
            Button {
                playback.userAddToQueue(tracks)
            } label: {
                Label("Añadir a la cola", systemImage: "text.append")
            }
        }

        Divider()

        if actions.contains(.toggleFavorite) {
            Button {
                onToggleFavorite(items)
            } label: {
                Label(
                    allFavorites ? "Quitar de favoritas" : "Añadir a favoritas",
                    systemImage: allFavorites ? "heart.slash" : "heart"
                )
            }
        }

        if actions.contains(.addToPlaylist) {
            addToPlaylistSubmenu(items: items)
        }

        downloadContextButtons(items: items, actions: actions)

        if items.count == 1, let only = items.first {
            singleItemNavigationAndShare(only: only, actions: actions)
        }

        if let playlistBehavior = playlist {
            playlistContextButtons(items: items, actions: actions, playlist: playlistBehavior)
        }

        if actions.contains(.deleteLocal) {
            Divider()
            Button(role: .destructive) {
                pendingLocalDeleteItems = items
            } label: {
                Label("Eliminar de la biblioteca", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func addToPlaylistSubmenu(items: [SongTableRowItem]) -> some View {
        Menu {
            Button {
                addToPlaylistItems = items
            } label: {
                Label("Nueva playlist…", systemImage: "plus.circle")
            }

            if !library.playlists.isEmpty {
                Divider()
                ForEach(library.playlists) { playlist in
                    Button {
                        addItems(items, to: playlist)
                    } label: {
                        Text(verbatim: playlist.name)
                    }
                }
            }
        } label: {
            Label("Añadir a playlist", systemImage: "text.badge.plus")
        }
    }

    @ViewBuilder
    private func downloadContextButtons(
        items: [SongTableRowItem],
        actions: [SongTableContextAction]
    ) -> some View {
        if actions.contains(.download) {
            Button {
                enqueueDownloads(for: items)
            } label: {
                Label("Descargar", systemImage: "arrow.down.circle")
            }
        }
        if actions.contains(.pauseDownload), let only = items.first {
            Button {
                downloads.pause(only.songId)
            } label: {
                Label("Pausar descarga", systemImage: "pause.circle")
            }
        }
        if actions.contains(.resumeDownload), let only = items.first {
            Button {
                downloads.resume(only.songId)
            } label: {
                Label("Reanudar descarga", systemImage: "play.circle")
            }
        }
        if actions.contains(.retryDownload), let only = items.first {
            Button {
                downloads.retry(only.songId)
            } label: {
                Label("Reintentar descarga", systemImage: "arrow.clockwise")
            }
        }
        if actions.contains(.removeDownload), let only = items.first {
            let state = only.actionTarget.resolvedDownloadState(library.downloadRow(only.songId)?.downloadState)
            Button(role: .destructive) {
                requestDownloadRemoval(only.songId)
            } label: {
                Label(LocalizedStringKey(DownloadRemoval.title(for: state)), systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func singleItemNavigationAndShare(
        only: SongTableRowItem,
        actions: [SongTableContextAction]
    ) -> some View {
        let hasAny = actions.contains(.goToAlbum) || actions.contains(.goToArtist) || actions.contains(.share)
        if hasAny {
            Divider()
        }
        if actions.contains(.goToAlbum), let album = only.actionTarget.albumTarget {
            Button {
                openDetail(album)
            } label: {
                Label("Ir al álbum", systemImage: "opticaldisc")
            }
        }
        if actions.contains(.goToArtist) {
            let artists = only.actionTarget.artistTargets
            if artists.count > 1 {
                Menu {
                    ForEach(artists, id: \.self) { target in
                        if case let .artist(_, name) = target {
                            Button {
                                openDetail(target)
                            } label: {
                                Text(verbatim: name)
                            }
                        }
                    }
                } label: {
                    Label("Ir al artista", systemImage: "person.circle")
                }
            } else if let first = artists.first {
                Button {
                    openDetail(first)
                } label: {
                    Label("Ir al artista", systemImage: "person.circle")
                }
            }
        }
        if actions.contains(.share),
           let videoId = only.actionTarget.videoId,
           let url = URL(string: "https://music.youtube.com/watch?v=\(videoId)") {
            Button {
                PlatformActions.share([url])
            } label: {
                Label("Compartir", systemImage: "square.and.arrow.up")
            }
        }
    }

    @ViewBuilder
    private func playlistContextButtons(
        items: [SongTableRowItem],
        actions: [SongTableContextAction],
        playlist: SongTablePlaylistBehavior
    ) -> some View {
        Divider()
        if actions.contains(.moveUpInPlaylist), let rawIndex = items.first?.playlistRawIndex {
            Button {
                _ = playlist.onReorderIndices([rawIndex], rawIndex - 1)
            } label: {
                Label("Subir en la playlist", systemImage: "arrow.up")
            }
        }
        if actions.contains(.moveDownInPlaylist), let rawIndex = items.first?.playlistRawIndex {
            Button {
                _ = playlist.onReorderIndices([rawIndex], rawIndex + 1)
            } label: {
                Label("Bajar en la playlist", systemImage: "arrow.down")
            }
        }
        if actions.contains(.removeFromPlaylist) {
            let indices = items.compactMap(\.playlistRawIndex).sorted(by: >)
            Button(role: .destructive) {
                let removedIndices = playlist.onRemoveIndices(indices)
                let removedRowIds = Set(items.compactMap { row -> String? in
                    guard let raw = row.playlistRawIndex, removedIndices.contains(raw) else { return nil }
                    return row.id
                })
                selectionTracker.deselect(ids: removedRowIds)
            } label: {
                Label("Quitar de esta playlist", systemImage: "minus.circle")
            }
        }
    }

    private func addItems(_ items: [SongTableRowItem], to playlist: PlaylistRecord) {
        do {
            for item in items {
                switch item.actionTarget {
                case let .youtube(song):
                    try library.addToPlaylist(id: playlist.id, song: song)
                case let .record(record):
                    try library.addToPlaylist(id: playlist.id, songId: record.id)
                }
            }
            NoticeCenter.shared.show(.addedToPlaylist(playlist.name))
        } catch {
            onError(libraryErrorMessage(error))
        }
    }

    private func enqueueDownloads(for items: [SongTableRowItem]) {
        for item in items where item.canDownload && !item.isDownloaded {
            switch item.actionTarget {
            case let .youtube(song):
                downloads.enqueue(song)
            case let .record(record):
                downloads.enqueue(songId: record.id)
            }
        }
    }

    private var localDeleteTitle: String {
        guard let items = pendingLocalDeleteItems else { return "" }
        if items.count == 1, let only = items.first {
            return String(format: AppearancePreferences.localized("Eliminar «%@»", locale: locale), only.title)
        }
        return String(format: AppearancePreferences.localized("Eliminar %lld canciones", locale: locale), items.count)
    }

    private var localDeleteMessage: String {
        guard let items = pendingLocalDeleteItems, items.count > 1 else {
            return AppearancePreferences.localized(
                "Se eliminará esta canción importada de tu biblioteca y de las playlists donde aparezca.",
                locale: locale
            )
        }
        return AppearancePreferences.localized(
            "Se eliminarán estas canciones importadas de tu biblioteca y de las playlists donde aparezcan.",
            locale: locale
        )
    }

    private func confirmDeleteLocalItems() {
        guard let items = pendingLocalDeleteItems else { return }
        pendingLocalDeleteItems = nil
        if let onDeleteLocal {
            onDeleteLocal(items)
            return
        }
        var removedRowIds = Set<String>()
        var firstError: Error?
        for item in items where item.isLocal {
            do {
                let deleted = try library.deleteLocalSong(id: item.songId)
                if deleted {
                    playback.removeLocalSong(id: item.songId)
                }
                removedRowIds.insert(item.id)
            } catch {
                firstError = error
                break
            }
        }
        selectionTracker.deselect(ids: removedRowIds)
        if let firstError {
            onError(libraryErrorMessage(firstError))
        }
    }
}

/// Menu builders run with every row. A nested body waits until the menu opens, so scrolling never walks all the songs.
private struct OnDemandMenu<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

// MARK: - Table Header Bar

private struct SongTableHeaderBar: View {
    let columns: [SongTableColumn]
    let sort: SongTableSort
    let isSortable: Bool
    let onHeaderClick: (SongTableColumn) -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: SongRowColumns.spacing) {
                ForEach(columns) { column in
                    headerCell(column)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(colors.surface)

            Rectangle()
                .fill(colors.line)
                .frame(height: 1.0 / max(displayScale, 1.0))
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func headerCell(_ column: SongTableColumn) -> some View {
        let isSorted = (sort.column == column) || (column == .number && sort.column == nil && sort.descending)
        let alignment: Alignment = column.isRightAligned ? .trailing : (column.isCentered ? .center : .leading)

        if isSortable && column.isSortable {
            Button {
                onHeaderClick(column)
            } label: {
                HStack(spacing: 3) {
                    if column.isRightAligned, isSorted {
                        sortGlyph
                    }
                    Text(LocalizedStringKey(column.headerTitle))
                        .appFont(Theme.Typography(size: 11, relativeTo: .caption2, emphasis: .semibold))
                        .foregroundStyle(isSorted ? colors.text : colors.secondaryForeground)
                        .lineLimit(1)
                    if !column.isRightAligned, isSorted {
                        sortGlyph
                    }
                }
                .frame(maxWidth: .infinity, alignment: alignment)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(SongTableColumnFrame(column: column))
            .accessibilityAddTraits(isSorted ? [.isButton, .isSelected] : .isButton)
        } else {
            Text(LocalizedStringKey(column.headerTitle))
                .appFont(Theme.Typography(size: 11, relativeTo: .caption2, emphasis: .semibold))
                .foregroundStyle(colors.secondaryForeground)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: alignment)
                .modifier(SongTableColumnFrame(column: column))
        }
    }

    private var sortGlyph: some View {
        Image(systemName: sort.descending ? "chevron.down" : "chevron.up")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(colors.accentText)
            .accessibilityHidden(true)
    }
}

// MARK: - Single Virtualized Row Cell

private struct SongTableRowCell<MenuContent: View>: View {
    let row: SongTableRowItem
    let columns: [SongTableColumn]
    let mode: SongTableMode
    let showsInlineArtist: Bool
    let rowHeight: CGFloat
    let isDropTargeted: Bool
    let selectionTracker: SongTableSelectionTracker
    let onSingleClick: () -> Void
    let onDoubleClick: () -> Void
    let onPlayToggle: () -> Void
    let onToggleFavorite: () -> Void
    let onQuickAddToQueue: () -> Void
    let onOpenAlbum: () -> Void
    let onOpenArtist: () -> Void
    @ViewBuilder let menuContent: () -> MenuContent

    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.locale) private var locale
    // The view is reused for other rows while scrolling.
    @State private var hoveredId: String?

    private var isHovered: Bool { hoveredId == row.id }
    private var isSelected: Bool { selectionTracker[row.id] }
    private var isFavorite: Bool { library.favoriteIds.contains(row.songId) }
    private var isDownloaded: Bool {
        row.isLocal || row.isDownloaded || library.downloadRow(row.songId)?.downloadState == .ready
    }

    var body: some View {
        let isCurrent = playback.isCurrent(songId: row.songId)
        let isPlaying = playback.isPlaying(songId: row.songId)

        SongRowColumns(widths: columns.map(\.width), height: rowHeight) {
            ForEach(columns) { column in
                cellView(for: column, isCurrent: isCurrent, isPlaying: isPlaying)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: rowHeight)
        .background(rowBackground(isCurrent: isCurrent))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(colors.line.opacity(0.65))
                .frame(height: 1.0 / max(displayScale, 1.0))
                .accessibilityHidden(true)
        }
        .overlay(alignment: .top) {
            if isDropTargeted {
                Rectangle()
                    .fill(colors.accent)
                    .frame(height: 2)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .gesture(TapGesture(count: 2).onEnded { onDoubleClick() })
        .simultaneousGesture(TapGesture(count: 1).onEnded { onSingleClick() })
        .onHover { hovering in
            let next = hovering ? row.id : nil
            if reduceMotion {
                hoveredId = next
            } else {
                withAnimation(.easeOut(duration: ShellMetrics.selectionDuration)) { hoveredId = next }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: accessibilityLabel(isCurrent: isCurrent)))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: Text("Reproducir")) { onDoubleClick() }
        .accessibilityAction(named: isFavorite ? Text("Quitar de favoritas") : Text("Añadir a favoritas")) {
            onToggleFavorite()
        }
        .accessibilityAction(named: Text("Añadir a la cola")) { onQuickAddToQueue() }
    }

    @ViewBuilder
    private func rowBackground(isCurrent: Bool) -> some View {
        if isSelected {
            colors.accent.opacity(colors.isDark ? 0.22 : 0.16)
        } else if isHovered {
            colors.overlay.opacity(colors.isDark ? 0.06 : 0.05)
        } else if isCurrent && colors.style == .clay {
            colors.accent.opacity(0.10)
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private func cellView(for column: SongTableColumn, isCurrent: Bool, isPlaying: Bool) -> some View {
        switch column {
        case .number:
            numberCell(isCurrent: isCurrent, isPlaying: isPlaying)
                .modifier(SongTableColumnFrame(column: .number))

        case .title:
            titleCell(isCurrent: isCurrent, isPlaying: isPlaying)
                .modifier(SongTableColumnFrame(column: .title))

        case .artist:
            artistCell
                .modifier(SongTableColumnFrame(column: .artist))

        case .album:
            albumCell
                .modifier(SongTableColumnFrame(column: .album))

        case .genre:
            Group {
                if let genre = row.genre, !genre.isEmpty, genre != SongFilterOptions.noGenre {
                    Text(verbatim: genre)
                } else {
                    Text(LocalizedStringKey(SongFilterOptions.noGenre))
                }
            }
            .appFont(Theme.Typography(size: 12, relativeTo: .caption))
            .foregroundStyle(colors.secondaryForeground)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(SongTableColumnFrame(column: .genre))

        case .duration:
            Text(verbatim: row.formattedDuration)
                .appFont(Theme.Typography(size: 12, relativeTo: .caption, digits: true))
                .foregroundStyle(colors.secondaryForeground)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .modifier(SongTableColumnFrame(column: .duration))

        case .favorite:
            favoriteCell
                .modifier(SongTableColumnFrame(column: .favorite))

        case .plays:
            Text(verbatim: RecapStoryFormat.integer(row.plays))
                .appFont(Theme.Typography(size: 12, relativeTo: .caption, emphasis: .medium, digits: true))
                .foregroundStyle(colors.text)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .modifier(SongTableColumnFrame(column: .plays))

        case .minutes:
            Text(verbatim: row.formattedMinutes)
                .appFont(Theme.Typography(size: 12, relativeTo: .caption, digits: true))
                .foregroundStyle(colors.secondaryForeground)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .modifier(SongTableColumnFrame(column: .minutes))

        case .more:
            moreCell
                .modifier(SongTableColumnFrame(column: .more))
        }
    }

    @ViewBuilder
    private func numberCell(isCurrent: Bool, isPlaying: Bool) -> some View {
        if mode == .album && isHovered {
            Button(action: onPlayToggle) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(colors.text)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? Text("Pausar") : Text("Reproducir"))
        } else if isCurrent {
            Image(systemName: isPlaying ? "waveform" : "play.fill")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(colors.accentText)
                .accessibilityLabel(isPlaying ? Text("Reproduciendo") : Text("Pista actual"))
        } else {
            Text(verbatim: "\(row.trackNumber)")
                .appFont(Theme.Typography(size: 12, relativeTo: .caption, digits: true))
                .foregroundStyle(colors.secondaryForeground)
                .lineLimit(1)
        }
    }

    private func titleCell(isCurrent: Bool, isPlaying: Bool) -> some View {
        HStack(spacing: 10) {
            if mode != .album {
                let thumbRadius: CGFloat = colors.style == .minimal ? 4 : 7
                ZStack {
                    ArtworkView(
                        source: row.artwork,
                        resolution: .sized(34),
                        cornerRadius: thumbRadius
                    )
                    .frame(width: 34, height: 34)

                    if isHovered {
                        Button(action: onPlayToggle) {
                            ZStack {
                                RoundedRectangle(cornerRadius: thumbRadius, style: .continuous)
                                    .fill(colors.scrim.opacity(0.55))
                                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            .frame(width: 34, height: 34)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHidden(true)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(verbatim: row.title)
                        .appFont(Theme.Typography(
                            size: 13,
                            relativeTo: .body,
                            emphasis: isCurrent ? .semibold : .medium
                        ))
                        .foregroundStyle(isCurrent ? colors.accentText : colors.text)
                        .lineLimit(1)

                    if isDownloaded && !row.isLocal {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(colors.accent)
                            .accessibilityLabel(Text("Descargada"))
                    }

                    if let badge = row.formatBadge {
                        Text(verbatim: badge)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(colors.secondaryForeground)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(colors.raised)
                            )
                    }
                }

                if showsInlineArtist && !row.artistLine.isEmpty {
                    Text(verbatim: row.artistLine)
                        .appFont(Theme.Typography(size: 11.5, relativeTo: .caption))
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var artistCell: some View {
        if row.actionTarget.artistTarget != nil {
            Button(action: onOpenArtist) {
                Text(verbatim: row.artistLine)
                    .appFont(Theme.Typography(size: 12.5, relativeTo: .footnote))
                    .foregroundStyle(colors.secondaryForeground)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        } else {
            Text(verbatim: row.artistLine)
                .appFont(Theme.Typography(size: 12.5, relativeTo: .footnote))
                .foregroundStyle(colors.secondaryForeground)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var albumCell: some View {
        let text = row.albumTitle ?? ""
        if row.actionTarget.albumTarget != nil, !text.isEmpty {
            Button(action: onOpenAlbum) {
                Text(verbatim: text)
                    .appFont(Theme.Typography(size: 12.5, relativeTo: .footnote))
                    .foregroundStyle(colors.secondaryForeground)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        } else {
            Text(verbatim: text)
                .appFont(Theme.Typography(size: 12.5, relativeTo: .footnote))
                .foregroundStyle(colors.secondaryForeground)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var favoriteCell: some View {
        Button(action: onToggleFavorite) {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isFavorite ? colors.accent : colors.secondaryForeground.opacity(isHovered ? 1 : 0.65))
                .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorite ? Text("Quitar de favoritas") : Text("Añadir a favoritas"))
    }

    private var moreIcon: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(colors.secondaryForeground)
            .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
    }

    private var moreCell: some View {
        HStack(spacing: 2) {
            if isHovered, row.track != nil {
                Button(action: onQuickAddToQueue) {
                    Image(systemName: "text.append")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(colors.secondaryForeground)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Añadir a la cola")
                .accessibilityLabel(Text("Añadir a la cola"))
            }

            // Each menu is a native control. Only the row in use needs one; the context menu covers the rest.
            if isHovered || isSelected {
                Menu {
                    menuContent()
                } label: {
                    moreIcon.contentShape(Circle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
                .accessibilityLabel(
                    Text(verbatim: String(
                        format: AppearancePreferences.localized("Más opciones de %@", locale: locale),
                        row.title
                    ))
                )
            } else {
                moreIcon.accessibilityHidden(true)
            }
        }
    }

    private func accessibilityLabel(isCurrent: Bool) -> String {
        var parts = ["\(row.trackNumber). \(row.title)"]
        if !row.artistLine.isEmpty { parts.append(row.artistLine) }
        if let album = row.albumTitle, !album.isEmpty, mode != .album { parts.append(album) }
        if row.durationSeconds != nil { parts.append(row.formattedDuration) }
        if isFavorite { parts.append(AppearancePreferences.localized("Favorita", locale: locale)) }
        if isDownloaded && !row.isLocal { parts.append(AppearancePreferences.localized("Descargada", locale: locale)) }
        if isCurrent { parts.append(AppearancePreferences.localized("Reproduciendo", locale: locale)) }
        return parts.joined(separator: ", ")
    }
}

private struct SongTableColumnFrame: ViewModifier {
    let column: SongTableColumn

    @ViewBuilder
    func body(content: Content) -> some View {
        if let width = column.width {
            content.frame(width: width, alignment: alignment)
        } else {
            content.frame(minWidth: SongRowColumns.minimumTitle, maxWidth: .infinity, alignment: .leading)
        }
    }

    private var alignment: Alignment {
        switch column {
        case .number, .favorite: return .center
        case .duration, .plays, .minutes, .more: return .trailing
        case .title, .artist, .album, .genre: return .leading
        }
    }
}

// MARK: - Batch Add-to-Playlist Sheet (Supports 1 or Many Selected Songs)

struct MacBatchAddToPlaylistSheet: View {
    let items: [SongTableRowItem]
    let onError: (String) -> Void

    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    @State private var newName = ""
    @State private var localError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Añadir a una playlist")
                    .openfyFont(.titleMedium)
                    .foregroundStyle(colors.text)
                Spacer()
                Button("Cerrar") { dismiss() }
                    .buttonStyle(.plain)
                    .foregroundStyle(colors.secondaryForeground)
            }

            HStack(spacing: 8) {
                TextField("Nueva playlist…", text: $newName)
                    .textFieldStyle(.roundedBorder)
                MacActionPill("Crear", style: .primary) {
                    createAndAdd()
                }
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let localError {
                Text(verbatim: localError)
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.danger)
            }

            OpenfyDivider()

            if library.playlists.isEmpty {
                Text("Aún no tienes playlists")
                    .openfyFont(.bodyMedium)
                    .foregroundStyle(colors.secondaryForeground)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(library.playlists) { playlist in
                            Button {
                                add(to: playlist)
                            } label: {
                                HStack(spacing: 10) {
                                    Text(verbatim: playlist.name)
                                        .openfyFont(.bodyMedium)
                                        .foregroundStyle(colors.text)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(verbatim: MacPageFormat.songCount(playlist.entryIds.count, locale: locale))
                                        .openfyFont(.bodySmall)
                                        .foregroundStyle(colors.secondaryForeground)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .openfySurface(.control, cornerRadius: colors.radii.row)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 360, height: 380)
        .background(colors.surface)
    }

    private func add(to playlist: PlaylistRecord) {
        do {
            for item in items {
                switch item.actionTarget {
                case let .youtube(song):
                    try library.addToPlaylist(id: playlist.id, song: song)
                case let .record(record):
                    try library.addToPlaylist(id: playlist.id, songId: record.id)
                }
            }
            NoticeCenter.shared.show(.addedToPlaylist(playlist.name))
            dismiss()
        } catch {
            localError = libraryErrorMessage(error)
        }
    }

    private func createAndAdd() {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            localError = AppearancePreferences.localized("Escribe un nombre para la playlist.", locale: locale)
            return
        }
        do {
            let created = try library.createPlaylist(name: trimmed)
            add(to: created)
        } catch {
            localError = libraryErrorMessage(error)
        }
    }
}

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
        case .artist: return 124
        case .album: return 104
        case .genre: return 70
        case .duration: return 56
        case .favorite: return 30
        case .plays: return 100
        case .minutes: return 50
        case .more: return 36
        }
    }

    /// With room for the minutes, the last column also has the queue button that hovering adds. Narrower tables leave
    /// that space to the title and keep the action in the menu.
    func width(among columns: [SongTableColumn]) -> CGFloat? {
        self == .more && columns.contains(.minutes) ? 24 + 2 + ShellMetrics.minClickTarget : width
    }

    /// Takes part of the space left once the title has enough.
    var grows: Bool { self == .artist || self == .album }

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

    /// Album rows have no artwork.
    var rowHeight: CGFloat { self == .album ? 46 : 52 }
}

/// Pure responsive column-visibility calculator.
/// Hides columns strictly by priority as available content width narrows. Each threshold is the width that its
/// columns need with the shortest title; below it the last ones would be cut off. The album, the minutes and the genre
/// wait until the title keeps room for a few words.
enum SongTableLayout {
    /// Below it the artist goes under the title, which would otherwise have room for only 14 letters.
    static let standardArtistThreshold: CGFloat = 660
    static let albumArtistThreshold: CGFloat = 440
    static let favoriteThreshold: CGFloat = 440
    static let standardPlaysThreshold: CGFloat = 520
    static let standardDurationThreshold: CGFloat = 580
    static let standardAlbumThreshold: CGFloat = 810
    static let standardMinutesThreshold: CGFloat = 810
    static let standardGenreThreshold: CGFloat = 890

    static let albumDurationThreshold: CGFloat = 470
    static let albumPlaysThreshold: CGFloat = 580
    static let albumMinutesThreshold: CGFloat = 660

    /// Space on both sides of a row.
    static let rowPadding: CGFloat = 14

    static func visibleColumns(forWidth width: CGFloat, mode: SongTableMode) -> [SongTableColumn] {
        var columns: [SongTableColumn] = [.number, .title]

        if !showsInlineArtistSubtitle(forWidth: width, mode: mode) {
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

        if width >= favoriteThreshold {
            columns.append(.favorite)
        }

        if width >= (mode == .album ? albumPlaysThreshold : standardPlaysThreshold) {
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
        width < (mode == .album ? albumArtistThreshold : standardArtistThreshold)
    }

    /// Snaps any table width to a canonical value within its breakpoint bucket so continuous
    /// window resizing only rebuilds the table when visible columns actually change.
    static func representativeWidth(for width: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0 else { return 960 }
        if width < favoriteThreshold { return 380 }
        if width < albumDurationThreshold { return 445 }
        if width < standardPlaysThreshold { return 480 }
        if width < standardDurationThreshold { return 540 }
        if width < albumMinutesThreshold { return 600 }
        if width < standardAlbumThreshold { return 735 }
        if width < standardGenreThreshold { return 850 }
        return 960
    }
}

/// Precomputed column visibility and widths for `SongTableRowCell` so rows render static
/// column slots directly without a per-row `ForEach` or 10-way conditional switch.
struct SongTableColumnLayout: Equatable, Sendable {
    let columns: [SongTableColumn]
    let showsInlineArtist: Bool
    let hasArtist: Bool
    let hasAlbum: Bool
    let hasGenre: Bool
    let hasDuration: Bool
    let hasFavorite: Bool
    let hasPlays: Bool
    let hasMinutes: Bool

    init(width: CGFloat, mode: SongTableMode) {
        let visible = SongTableLayout.visibleColumns(forWidth: width, mode: mode)
        self.columns = visible
        self.showsInlineArtist = SongTableLayout.showsInlineArtistSubtitle(forWidth: width, mode: mode)
        self.hasArtist = visible.contains(.artist)
        self.hasAlbum = visible.contains(.album)
        self.hasGenre = visible.contains(.genre)
        self.hasDuration = visible.contains(.duration)
        self.hasFavorite = visible.contains(.favorite)
        self.hasPlays = visible.contains(.plays)
        self.hasMinutes = visible.contains(.minutes)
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

    // Precomputed off the main thread when rows are built so scrolling never formats or decodes JSON.
    let trackNumberText: String
    let formattedDuration: String
    let formattedPlays: String
    let formattedMinutes: String
    let hasArtistTarget: Bool
    let hasAlbumTarget: Bool
    let baseAccessibilityLabel: String
    let albumAccessibilityLabel: String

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
        let artistLine = joinedArtists.isEmpty ? record.artist : joinedArtists
        let resolvedDuration = record.duration > 0 ? Double(record.duration) / 1000.0 : nil
        let resolvedPlays = stats?.plays ?? 0
        let resolvedListenedMs = stats?.listenedMs ?? 0
        let target = SongActionTarget.record(record)
        let trackNumberText = String(number)
        let formattedDuration = Self.formatDuration(resolvedDuration)
        let labels = Self.makeAccessibilityLabels(
            trackNumberText: trackNumberText,
            title: record.title,
            artistLine: artistLine,
            albumTitle: record.album,
            durationSeconds: resolvedDuration,
            formattedDuration: formattedDuration
        )
        self.id = rowId ?? record.id
        self.songId = record.id
        self.trackNumber = number
        self.title = record.title
        self.artistLine = artistLine
        self.albumTitle = record.album
        self.genre = resolvedGenre
        self.durationSeconds = resolvedDuration
        self.plays = resolvedPlays
        self.listenedMs = resolvedListenedMs
        self.artwork = record.artwork
        self.isLocal = record.isLocal
        self.isDownloaded = ready
        self.isFavorite = record.favorite
        self.canDownload = !record.isLocal && record.videoId != nil
        self.actionTarget = target
        self.track = record.track
        self.playlistRawIndex = playlistRawIndex
        self.formatBadge = showFormatBadge && record.isLocal ? MacPageFormat.localFileExtensionBadge(for: record.path) : nil
        self.trackNumberText = trackNumberText
        self.formattedDuration = formattedDuration
        self.formattedPlays = MacPageFormat.groupedInteger(resolvedPlays)
        self.formattedMinutes = MacPageFormat.minutesDecimal(resolvedListenedMs)
        self.hasArtistTarget = target.artistTarget != nil
        self.hasAlbumTarget = target.albumTarget != nil
        self.baseAccessibilityLabel = labels.standard
        self.albumAccessibilityLabel = labels.album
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
        let artistLine = song.artists.joined(separator: ", ")
        let albumTitle = song.album ?? stored?.album
        let resolvedDuration = song.duration ?? (stored.flatMap { $0.duration > 0 ? Double($0.duration) / 1000.0 : nil })
        let resolvedPlays = stats?.plays ?? 0
        let resolvedListenedMs = stats?.listenedMs ?? 0
        let target = SongActionTarget.youtube(song)
        let trackNumberText = String(number)
        let formattedDuration = Self.formatDuration(resolvedDuration)
        let labels = Self.makeAccessibilityLabels(
            trackNumberText: trackNumberText,
            title: song.title,
            artistLine: artistLine,
            albumTitle: albumTitle,
            durationSeconds: resolvedDuration,
            formattedDuration: formattedDuration
        )
        self.id = songId
        self.songId = songId
        self.trackNumber = number
        self.title = song.title
        self.artistLine = artistLine
        self.albumTitle = albumTitle
        self.genre = genre
        self.durationSeconds = resolvedDuration
        self.plays = resolvedPlays
        self.listenedMs = resolvedListenedMs
        self.artwork = song.artwork ?? stored?.artwork
        self.isLocal = false
        self.isDownloaded = ready
        self.isFavorite = favoriteIds.contains(songId)
        self.canDownload = true
        self.actionTarget = target
        self.track = Track(song: song)
        self.playlistRawIndex = nil
        self.formatBadge = nil
        self.trackNumberText = trackNumberText
        self.formattedDuration = formattedDuration
        self.formattedPlays = MacPageFormat.groupedInteger(resolvedPlays)
        self.formattedMinutes = MacPageFormat.minutesDecimal(resolvedListenedMs)
        self.hasArtistTarget = target.artistTarget != nil
        self.hasAlbumTarget = target.albumTarget != nil
        self.baseAccessibilityLabel = labels.standard
        self.albumAccessibilityLabel = labels.album
    }

    private init(copying item: SongTableRowItem, plays: Int, listenedMs: Int64) {
        self.id = item.id
        self.songId = item.songId
        self.trackNumber = item.trackNumber
        self.title = item.title
        self.artistLine = item.artistLine
        self.albumTitle = item.albumTitle
        self.genre = item.genre
        self.durationSeconds = item.durationSeconds
        self.plays = plays
        self.listenedMs = listenedMs
        self.artwork = item.artwork
        self.isLocal = item.isLocal
        self.isDownloaded = item.isDownloaded
        self.isFavorite = item.isFavorite
        self.canDownload = item.canDownload
        self.actionTarget = item.actionTarget
        self.track = item.track
        self.playlistRawIndex = item.playlistRawIndex
        self.formatBadge = item.formatBadge
        self.trackNumberText = item.trackNumberText
        self.formattedDuration = item.formattedDuration
        self.formattedPlays = MacPageFormat.groupedInteger(plays)
        self.formattedMinutes = MacPageFormat.minutesDecimal(listenedMs)
        self.hasArtistTarget = item.hasArtistTarget
        self.hasAlbumTarget = item.hasAlbumTarget
        self.baseAccessibilityLabel = item.baseAccessibilityLabel
        self.albumAccessibilityLabel = item.albumAccessibilityLabel
    }

    /// Returns a copy with updated listening metrics, or `self` when unchanged.
    func updatingListeningStats(_ stats: SongListeningStats?) -> SongTableRowItem {
        let nextPlays = stats?.plays ?? 0
        let nextMs = stats?.listenedMs ?? 0
        guard nextPlays != plays || nextMs != listenedMs else { return self }
        return SongTableRowItem(copying: self, plays: nextPlays, listenedMs: nextMs)
    }

    /// Computes minimal in-place row patches for listening-only updates when row order is unaffected.
    static func listeningPatches(
        in rows: [SongTableRowItem],
        stats: [String: SongListeningStats]
    ) -> [(Int, SongTableRowItem)] {
        var patches: [(Int, SongTableRowItem)] = []
        for (index, row) in rows.enumerated() {
            let next = stats[row.songId]
            let nextPlays = next?.plays ?? 0
            let nextMs = next?.listenedMs ?? 0
            if nextPlays != row.plays || nextMs != row.listenedMs {
                patches.append((index, SongTableRowItem(copying: row, plays: nextPlays, listenedMs: nextMs)))
            }
        }
        return patches
    }

    private static func makeAccessibilityLabels(
        trackNumberText: String,
        title: String,
        artistLine: String,
        albumTitle: String?,
        durationSeconds: Double?,
        formattedDuration: String
    ) -> (standard: String, album: String) {
        var prefix = "\(trackNumberText). \(title)"
        if !artistLine.isEmpty { prefix += ", \(artistLine)" }
        var standard = prefix
        if let albumTitle, !albumTitle.isEmpty { standard += ", \(albumTitle)" }
        var albumMode = prefix
        if durationSeconds != nil {
            standard += ", \(formattedDuration)"
            albumMode += ", \(formattedDuration)"
        }
        return (standard, albumMode)
    }

    private static func formatDuration(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds > 0 else { return "—" }
        return MacPageFormat.durationMMSS(seconds)
    }

    static func == (lhs: SongTableRowItem, rhs: SongTableRowItem) -> Bool {
        lhs.id == rhs.id
            && lhs.songId == rhs.songId
            && lhs.trackNumber == rhs.trackNumber
            && lhs.title == rhs.title
            && lhs.artistLine == rhs.artistLine
            && lhs.albumTitle == rhs.albumTitle
            && lhs.genre == rhs.genre
            && lhs.durationSeconds == rhs.durationSeconds
            && lhs.plays == rhs.plays
            && lhs.listenedMs == rhs.listenedMs
            && lhs.artwork == rhs.artwork
            && lhs.isLocal == rhs.isLocal
            && lhs.isDownloaded == rhs.isDownloaded
            && lhs.isFavorite == rhs.isFavorite
            && lhs.canDownload == rhs.canDownload
            && lhs.actionTarget == rhs.actionTarget
            && lhs.track == rhs.track
            && lhs.playlistRawIndex == rhs.playlistRawIndex
            && lhs.formatBadge == rhs.formatBadge
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(songId)
        hasher.combine(trackNumber)
        hasher.combine(title)
        hasher.combine(artistLine)
        hasher.combine(albumTitle)
        hasher.combine(genre)
        hasher.combine(durationSeconds)
        hasher.combine(plays)
        hasher.combine(listenedMs)
        hasher.combine(artwork)
        hasher.combine(isLocal)
        hasher.combine(isDownloaded)
        hasher.combine(isFavorite)
        hasher.combine(canDownload)
        hasher.combine(actionTarget)
        hasher.combine(track)
        hasher.combine(playlistRawIndex)
        hasher.combine(formatBadge)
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
    /// The rows that still are where they were: a menu or a question can stay open while the playlist changes.
    static func current(_ items: [SongTableRowItem], in rows: [SongTableRowItem]) -> [SongTableRowItem] {
        var songs: [Int: String] = [:]
        for row in rows { if let index = row.playlistRawIndex { songs[index] = row.songId } }
        return items.filter { item in item.playlistRawIndex.map { songs[$0] == item.songId } ?? false }
    }

    static func rowIds(_ items: [SongTableRowItem], at indices: Set<Int>) -> Set<String> {
        Set(items.filter { item in item.playlistRawIndex.map(indices.contains) ?? false }.map(\.id))
    }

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
    private(set) var hasSelection = false
    private(set) var hasPendingSelection = false

    subscript(_ rowId: String) -> Bool {
        guard hasSelection else { return false }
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
        if hasPendingSelection {
            hasPendingSelection = false
        }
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
        if !hasPendingSelection {
            hasPendingSelection = true
        }
    }

    func click(id: String, command: Bool, shift: Bool) {
        pendingSelectionId = nil
        if hasPendingSelection {
            hasPendingSelection = false
        }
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
        let nextHasSelection = !after.isEmpty
        if hasSelection != nextHasSelection {
            hasSelection = nextHasSelection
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
    @Environment(\.openfyFontChoice) private var fontChoice
    @Environment(\.openfyOpenSongDetail) private var openDetail
    @Environment(\.locale) private var locale
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ScaledMetric(relativeTo: .caption2) private var headerSize: CGFloat = 11
    @ScaledMetric(relativeTo: .caption) private var captionSize: CGFloat = 12
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 13
    @ScaledMetric(relativeTo: .caption) private var inlineArtistSize: CGFloat = 11.5
    @ScaledMetric(relativeTo: .footnote) private var metaSize: CGFloat = 12.5

    @State private var selectionTracker = SongTableSelectionTracker()
    @State private var actions = SongTableActions()
    @State private var bucketWidth: CGFloat = 960
    @State private var addToPlaylistSheet: SongBatchSheetItem?
    @State private var pendingLocalDeleteItems: [SongTableRowItem]?
    @State private var isLocalDeleteAlertPresented = false
    @State private var pendingPlaylistRemoval: [SongTableRowItem] = []
    @State private var isPlaylistRemovalPresented = false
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

    private var selectionSyncToken: SongSelectionSyncToken? {
        guard selectionTracker.hasSelection || selectionTracker.hasPendingSelection else { return nil }
        return SongSelectionSyncToken(rows: rows)
    }

    var body: some View {
        let columnLayout = SongTableColumnLayout(width: bucketWidth, mode: mode)
        let rowHeight = mode.rowHeight
        let hairline = 1.0 / max(displayScale, 1.0)
        let localized = SongRowLocalizedStrings.cached(for: locale)
        let rowMetrics = SongRowMetrics(
            fontChoice: fontChoice,
            headerSize: headerSize,
            captionSize: captionSize,
            titleSize: titleSize,
            inlineArtistSize: inlineArtistSize,
            metaSize: metaSize,
            rowHeight: rowHeight,
            hairline: hairline,
            displayScale: displayScale,
            reduceMotion: reduceMotion
        )
        let addToPlaylistSheetBinding = $addToPlaylistSheet
        let pendingDeleteBinding = $pendingLocalDeleteItems
        let deleteAlertPresentedBinding = $isLocalDeleteAlertPresented
        let _ = actions.update(SongTableActions.Snapshot(
            rows: rows,
            playlist: playlist,
            onPlay: onPlay,
            onToggleFavorite: onToggleFavorite,
            onError: onError,
            openDetail: openDetail,
            playback: playback,
            library: library,
            selectionTracker: selectionTracker,
            presentAddToPlaylist: { items in
                addToPlaylistSheetBinding.wrappedValue = SongBatchSheetItem(items: items)
            },
            presentLocalDelete: { items in
                pendingDeleteBinding.wrappedValue = items
                deleteAlertPresentedBinding.wrappedValue = true
            }
        ))

        tableContainer(columnLayout: columnLayout, rowMetrics: rowMetrics, localized: localized)
            .onGeometryChange(for: CGFloat.self) { proxy in
                SongTableLayout.representativeWidth(for: proxy.size.width)
            } action: { nextBucket in
                if bucketWidth != nextBucket {
                    bucketWidth = nextBucket
                }
            }
            .onChange(of: selectionSyncToken) { _, token in
                guard token != nil else { return }
                selectionTracker.syncRows(rows)
            }
            .sheet(item: $addToPlaylistSheet) { batch in
                MacBatchAddToPlaylistSheet(items: batch.items, onError: onError)
            }
            .alert(localDeleteTitle, isPresented: $isLocalDeleteAlertPresented) {
                Button("Cancelar", role: .cancel) { pendingLocalDeleteItems = nil }
                Button("Eliminar", role: .destructive) { confirmDeleteLocalItems() }
            } message: {
                Text(verbatim: localDeleteMessage)
            }
            .onChange(of: isLocalDeleteAlertPresented) { _, presented in
                if !presented { pendingLocalDeleteItems = nil }
            }
            .background {
                // On its own view: two alerts on the same one hide each other.
                Color.clear.alert(playlistRemovalTitle, isPresented: $isPlaylistRemovalPresented) {
                    Button("Cancelar", role: .cancel) { pendingPlaylistRemoval = [] }
                    Button("Quitar", role: .destructive) {
                        if let playlist { removeFromPlaylist(pendingPlaylistRemoval, playlist: playlist) }
                        pendingPlaylistRemoval = []
                    }
                } message: {
                    Text("Se quitarán de esta playlist. Seguirán en tu biblioteca.")
                }
            }
    }

    private func tableContainer(
        columnLayout: SongTableColumnLayout,
        rowMetrics: SongRowMetrics,
        localized: SongRowLocalizedStrings
    ) -> some View {
        LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
            Section {
                SongRowWindow(rows: rows, rowHeight: rowMetrics.rowHeight, showsArtwork: mode != .album) { row in
                    songRowView(
                        row: row,
                        columnLayout: columnLayout,
                        rowMetrics: rowMetrics,
                        localized: localized
                    )
                }
            } header: {
                SongTableHeaderBar(
                    columns: columnLayout.columns,
                    sort: sort,
                    isSortable: onSortChange != nil,
                    metrics: rowMetrics,
                    localized: localized,
                    onHeaderClick: { column in onSortChange?(column) }
                )
            }
        }
        .modifier(SongTableChromeModifier(hairline: rowMetrics.hairline))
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
        columnLayout: SongTableColumnLayout,
        rowMetrics: SongRowMetrics,
        localized: SongRowLocalizedStrings
    ) -> some View {
        let isDownloaded = row.isLocal || row.isDownloaded || library.downloadRow(row.songId)?.downloadState == .ready
        let cell = SongTableRowCell(
            row: row,
            columnLayout: columnLayout,
            mode: mode,
            metrics: rowMetrics,
            isFavorite: library.favoriteIds.contains(row.songId),
            isDownloaded: isDownloaded,
            localized: localized,
            playback: playback,
            selectionTracker: selectionTracker,
            actions: actions
        )
        .equatable()

        if playlist?.canReorder == true, let playlistBehavior = playlist {
            cell
                .overlay(alignment: .top) {
                    if dropTargetedRowId == row.id {
                        SongRowDropIndicator()
                    }
                }
                .dropDestination(for: MacDraggedSongs.self) { payloads, _ in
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
            cell
        }
    }

    // MARK: - Selection, Playback & Keyboard Handlers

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
            let removable = selected.filter { $0.playlistRawIndex != nil }
            guard !removable.isEmpty else { return .ignored }
            // One key must not empty a playlist.
            if removable.count > 1 {
                pendingPlaylistRemoval = removable
                isPlaylistRemovalPresented = true
            } else {
                removeFromPlaylist(removable, playlist: playlistBehavior)
            }
            return .handled
        }

        let localItems = selected.filter(\.isLocal)
        if !localItems.isEmpty && localItems.count == selected.count {
            pendingLocalDeleteItems = localItems
            isLocalDeleteAlertPresented = true
            return .handled
        }
        return .ignored
    }

    private func removeFromPlaylist(_ items: [SongTableRowItem], playlist: SongTablePlaylistBehavior) {
        // The playlist may have changed while the question was open.
        let current = SongTableSelection.current(items, in: actions.snapshot.rows)
        let removed = playlist.onRemoveIndices(current.compactMap(\.playlistRawIndex).sorted(by: >))
        selectionTracker.deselect(ids: SongTableSelection.rowIds(current, at: removed))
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

    private var playlistRemovalTitle: String {
        String(format: AppearancePreferences.localized("Quitar %lld canciones", locale: locale), pendingPlaylistRemoval.count)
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
        do {
            let local = items.filter(\.isLocal)
            for id in try library.deleteLocalSongs(ids: local.map(\.songId)) { playback.removeLocalSong(id: id) }
            selectionTracker.deselect(ids: Set(local.map(\.id)))
        } catch {
            onError(libraryErrorMessage(error))
        }
    }
}

extension SongActionTarget {
    var reference: SongReference {
        switch self {
        case .youtube(let song): .remote(song)
        case .record(let record): .saved(record.id)
        }
    }
}

extension LibraryRepository {
    /// Marks them all, or removes them if all of them already were favorites.
    func toggleFavorites(_ items: [SongTableRowItem], onError: @escaping @MainActor (Error) -> Void) {
        guard !items.isEmpty else { return }
        let favorite = !items.allSatisfy { favoriteIds.contains($0.songId) }
        let changed = items.filter { favoriteIds.contains($0.songId) != favorite }.map(\.actionTarget.reference)
        // One song answers at once. A selection can be thousands.
        if changed.count == 1, let only = items.first(where: { favoriteIds.contains($0.songId) != favorite }) {
            do {
                switch only.actionTarget {
                case .youtube(let song): try toggleFavorite(song)
                case .record(let record): try toggleFavorite(id: record.id)
                }
            } catch { onError(error) }
            return
        }
        Task {
            do { try await setFavorite(changed, favorite: favorite) } catch { onError(error) }
        }
    }
}

private struct SongBatchSheetItem: Identifiable {
    let id = UUID()
    let items: [SongTableRowItem]
}

private struct SongSelectionSyncToken: Equatable {
    let count: Int
    let hash: Int

    init(rows: [SongTableRowItem]) {
        self.count = rows.count
        var hasher = Hasher()
        hasher.combine(rows.count)
        for row in rows {
            hasher.combine(row.id)
        }
        self.hash = hasher.finalize()
    }
}

/// Non-observable dispatch bridge owned by `SongTable` via `@State` so rows never receive fresh closures
/// or capture `SongTable` (and its row array) inside per-row bindings.
@MainActor
private final class SongTableActions {
    struct Snapshot {
        var rows: [SongTableRowItem] = []
        var playlist: SongTablePlaylistBehavior?
        var onPlay: (SongTableRowItem, [SongTableRowItem]) -> Void = { _, _ in }
        var onToggleFavorite: ([SongTableRowItem]) -> Void = { _ in }
        var onError: (String) -> Void = { _ in }
        var openDetail: (DetailModel.Target) -> Void = { _ in }
        var playback: PlaybackController?
        var library: LibraryRepository?
        var selectionTracker: SongTableSelectionTracker?
        var presentAddToPlaylist: ([SongTableRowItem]) -> Void = { _ in }
        var presentLocalDelete: ([SongTableRowItem]) -> Void = { _ in }
    }

    private(set) var snapshot = Snapshot()

    func update(_ next: Snapshot) { snapshot = next }

    func handleRowClick(_ row: SongTableRowItem) {
        guard let tracker = snapshot.selectionTracker else { return }
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        tracker.syncRows(snapshot.rows)
        tracker.click(
            id: row.id,
            command: flags.contains(.command),
            shift: flags.contains(.shift)
        )
    }

    func playRow(_ row: SongTableRowItem) {
        snapshot.onPlay(row, snapshot.rows)
    }

    func togglePlayRow(_ row: SongTableRowItem) {
        guard let playback = snapshot.playback else { return }
        if playback.isCurrent(songId: row.songId) {
            playback.togglePlayPause()
        } else {
            snapshot.onPlay(row, snapshot.rows)
        }
    }

    func toggleFavorite(_ items: [SongTableRowItem]) {
        snapshot.onToggleFavorite(items)
    }

    func quickEnqueue(_ row: SongTableRowItem) {
        guard let track = row.track, let playback = snapshot.playback else { return }
        playback.userAddToQueue([track])
    }

    func openAlbum(_ row: SongTableRowItem) {
        if let album = row.actionTarget.albumTarget {
            snapshot.openDetail(album)
        }
    }

    func openArtist(_ row: SongTableRowItem) {
        if let artist = row.actionTarget.artistTarget {
            snapshot.openDetail(artist)
        }
    }

    func beginDrag(for row: SongTableRowItem) -> MacDraggedSongs {
        guard let tracker = snapshot.selectionTracker else {
            return MacDraggedSongs(songIds: [row.songId])
        }
        if tracker.hasSelection {
            tracker.syncRows(snapshot.rows)
        }
        let playlistId = snapshot.playlist?.canReorder == true ? snapshot.playlist?.playlistId : nil
        return tracker.beginDrag(for: row, rows: snapshot.rows, playlistId: playlistId)
    }
}

/// Evaluates menu contents lazily only when the user actually opens a row's context or ellipsis menu.
private struct SongRowContextMenu: View {
    let actions: SongTableActions
    let row: SongTableRowItem
    let multiSelectAware: Bool

    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.requestDownloadRemoval) private var requestDownloadRemoval
    @Environment(\.locale) private var locale

    var body: some View {
        let snapshot = actions.snapshot
        if let library = snapshot.library,
           let playback = snapshot.playback,
           let selectionTracker = snapshot.selectionTracker {
            let items = selectionTracker.targetRows(
                for: row,
                in: snapshot.rows,
                multiSelectAware: multiSelectAware
            )
            let downloadStates = items.reduce(into: [String: DownloadState]()) { map, item in
                if let state = library.downloadRow(item.songId)?.downloadState {
                    map[item.songId] = state
                }
            }
            let available = SongTableSelection.availableActions(
                for: items,
                inPlaylist: snapshot.playlist != nil,
                canReorderPlaylist: snapshot.playlist?.canReorder == true,
                playlistTotalCount: snapshot.playlist?.totalCount ?? 0,
                downloadStates: downloadStates
            )

            if items.count > 1 {
                Text(verbatim: String(
                    format: AppearancePreferences.localized("%lld canciones seleccionadas", locale: locale),
                    items.count
                ))
                Divider()
            }

            contextActionItems(
                items: items,
                available: available,
                snapshot: snapshot,
                library: library,
                playback: playback,
                selectionTracker: selectionTracker
            )
        }
    }

    @ViewBuilder
    private func contextActionItems(
        items: [SongTableRowItem],
        available: [SongTableContextAction],
        snapshot: SongTableActions.Snapshot,
        library: LibraryRepository,
        playback: PlaybackController,
        selectionTracker: SongTableSelectionTracker
    ) -> some View {
        let tracks = items.compactMap(\.track)
        let allFavorites = !items.isEmpty && items.allSatisfy { library.favoriteIds.contains($0.songId) }

        if available.contains(.playNext) {
            Button {
                playback.userPlayNext(tracks)
            } label: {
                Label("Reproducir a continuación", systemImage: "text.insert")
            }
        }

        if available.contains(.addToQueue) {
            Button {
                playback.userAddToQueue(tracks)
            } label: {
                Label("Añadir a la cola", systemImage: "text.append")
            }
        }

        Divider()

        if available.contains(.toggleFavorite) {
            Button {
                snapshot.onToggleFavorite(items)
            } label: {
                Label(
                    allFavorites ? "Quitar de favoritas" : "Añadir a favoritas",
                    systemImage: allFavorites ? "heart.slash" : "heart"
                )
            }
        }

        if available.contains(.addToPlaylist) {
            addToPlaylistSubmenu(items: items, snapshot: snapshot, library: library)
        }

        downloadContextButtons(items: items, available: available, library: library)

        if items.count == 1, let only = items.first {
            singleItemNavigationAndShare(only: only, available: available, snapshot: snapshot)
        }

        if let playlistBehavior = snapshot.playlist {
            playlistContextButtons(
                items: items,
                available: available,
                playlist: playlistBehavior,
                selectionTracker: selectionTracker
            )
        }

        if available.contains(.deleteLocal) {
            Divider()
            Button(role: .destructive) {
                snapshot.presentLocalDelete(items)
            } label: {
                Label("Eliminar de la biblioteca", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func addToPlaylistSubmenu(
        items: [SongTableRowItem],
        snapshot: SongTableActions.Snapshot,
        library: LibraryRepository
    ) -> some View {
        Menu {
            Button {
                snapshot.presentAddToPlaylist(items)
            } label: {
                Label("Nueva playlist…", systemImage: "plus.circle")
            }

            if !library.playlists.isEmpty {
                Divider()
                ForEach(library.playlists) { playlist in
                    Button {
                        addItems(items, to: playlist, library: library, onError: snapshot.onError)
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
        available: [SongTableContextAction],
        library: LibraryRepository
    ) -> some View {
        if available.contains(.download) {
            Button {
                enqueueDownloads(for: items)
            } label: {
                Label("Descargar", systemImage: "arrow.down.circle")
            }
        }
        if available.contains(.pauseDownload), let only = items.first {
            Button {
                downloads.pause(only.songId)
            } label: {
                Label("Pausar descarga", systemImage: "pause.circle")
            }
        }
        if available.contains(.resumeDownload), let only = items.first {
            Button {
                downloads.resume(only.songId)
            } label: {
                Label("Reanudar descarga", systemImage: "play.circle")
            }
        }
        if available.contains(.retryDownload), let only = items.first {
            Button {
                downloads.retry(only.songId)
            } label: {
                Label("Reintentar descarga", systemImage: "arrow.clockwise")
            }
        }
        if available.contains(.removeDownload), let only = items.first {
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
        available: [SongTableContextAction],
        snapshot: SongTableActions.Snapshot
    ) -> some View {
        let hasAny = available.contains(.goToAlbum) || available.contains(.goToArtist) || available.contains(.share)
        if hasAny {
            Divider()
        }
        if available.contains(.goToAlbum), let album = only.actionTarget.albumTarget {
            Button {
                snapshot.openDetail(album)
            } label: {
                Label("Ir al álbum", systemImage: "opticaldisc")
            }
        }
        if available.contains(.goToArtist) {
            let artists = only.actionTarget.artistTargets
            if artists.count > 1 {
                Menu {
                    ForEach(artists, id: \.self) { target in
                        if case let .artist(_, name) = target {
                            Button {
                                snapshot.openDetail(target)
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
                    snapshot.openDetail(first)
                } label: {
                    Label("Ir al artista", systemImage: "person.circle")
                }
            }
        }
        if available.contains(.share),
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
        available: [SongTableContextAction],
        playlist: SongTablePlaylistBehavior,
        selectionTracker: SongTableSelectionTracker
    ) -> some View {
        Divider()
        if available.contains(.moveUpInPlaylist), let only = items.first {
            Button {
                guard let rawIndex = SongTableSelection.current([only], in: actions.snapshot.rows).first?.playlistRawIndex
                else { return }
                _ = playlist.onReorderIndices([rawIndex], rawIndex - 1)
            } label: {
                Label("Subir en la playlist", systemImage: "arrow.up")
            }
        }
        if available.contains(.moveDownInPlaylist), let only = items.first {
            Button {
                guard let rawIndex = SongTableSelection.current([only], in: actions.snapshot.rows).first?.playlistRawIndex
                else { return }
                _ = playlist.onReorderIndices([rawIndex], rawIndex + 1)
            } label: {
                Label("Bajar en la playlist", systemImage: "arrow.down")
            }
        }
        if available.contains(.removeFromPlaylist) {
            Button(role: .destructive) {
                let current = SongTableSelection.current(items, in: actions.snapshot.rows)
                let removed = playlist.onRemoveIndices(current.compactMap(\.playlistRawIndex).sorted(by: >))
                selectionTracker.deselect(ids: SongTableSelection.rowIds(current, at: removed))
            } label: {
                Label("Quitar de esta playlist", systemImage: "minus.circle")
            }
        }
    }

    private func addItems(
        _ items: [SongTableRowItem],
        to playlist: PlaylistRecord,
        library: LibraryRepository,
        onError: (String) -> Void
    ) {
        do {
            try library.addToPlaylist(id: playlist.id, songs: items.map(\.actionTarget.reference))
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
}

// MARK: - Row Ink

/// Theme colors for row content, resolved when drawing. Rows do not read the theme, so a theme change does not
/// rebuild them. The system hierarchical styles are not an option: macOS gives text its own gray.
private enum SongRowInk: ShapeStyle {
    case text, secondary, accent

    func resolve(in environment: EnvironmentValues) -> Color {
        let colors = environment.openfyColors
        switch self {
        case .text: return colors.text
        case .secondary: return colors.secondaryForeground
        case .accent: return colors.accent
        }
    }
}

// MARK: - Table Chrome & Header Bar

/// Applies table backdrop, border, clip shape and compact
/// row chrome once per table so theme switches never invalidate `SongTable.body` or `SongTableRowCell.body`.
private struct SongTableChromeModifier: ViewModifier {
    let hairline: CGFloat

    @Environment(\.openfyColors) private var colors

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
        content
            .environment(\.songRowChrome, SongRowChrome(colors: colors, hairline: hairline))
            .background {
                if colors.style == .minimal {
                    shape.fill(colors.surface)
                        .overlay(shape.strokeBorder(colors.line, lineWidth: hairline))
                } else if colors.style == .clay {
                    ClayTableSurface(shape: shape, colors: colors)
                } else {
                    shape.fill(colors.surface.opacity(colors.isDark ? 0.52 : 0.72))
                        .overlay(shape.strokeBorder(colors.line, lineWidth: hairline))
                }
            }
            .clipShape(shape)
    }
}

private struct SongRowDropIndicator: View {
    @Environment(\.openfyColors) private var colors

    var body: some View {
        colors.accent
            .frame(height: 2)
            .accessibilityHidden(true)
    }
}

private struct SongTableHeaderBar: View {
    let columns: [SongTableColumn]
    let sort: SongTableSort
    let isSortable: Bool
    let metrics: SongRowMetrics
    let localized: SongRowLocalizedStrings
    let onHeaderClick: (SongTableColumn) -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(spacing: 0) {
            SongRowColumns(columns: columns, height: 36, horizontalPadding: SongTableLayout.rowPadding) {
                ForEach(columns) { column in
                    headerCell(column)
                }
            }
            .background(colors.surface)

            colors.line
                .frame(height: metrics.hairline)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func headerCell(_ column: SongTableColumn) -> some View {
        let isSorted = (sort.column == column) || (column == .number && sort.column == nil && sort.descending)
        let alignment: Alignment = column.isRightAligned ? .trailing : (column.isCentered ? .center : .leading)
        let title = localized.headerTitle(for: column)

        if isSortable && column.isSortable {
            Button {
                onHeaderClick(column)
            } label: {
                HStack(spacing: 3) {
                    if column.isRightAligned, isSorted {
                        sortGlyph
                    }
                    Text(verbatim: title)
                        .font(metrics.headerFont)
                        .foregroundStyle(isSorted ? colors.text : colors.secondaryForeground)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    if !column.isRightAligned, isSorted {
                        sortGlyph
                    }
                }
                .frame(maxWidth: .infinity, alignment: alignment)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSorted ? [.isButton, .isSelected] : .isButton)
        } else {
            Text(verbatim: title)
                .font(metrics.headerFont)
                .foregroundStyle(colors.secondaryForeground)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: alignment)
        }
    }

    private var sortGlyph: some View {
        Image(systemName: sort.descending ? "chevron.down" : "chevron.up")
            .symbolRenderingMode(.monochrome)
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(colors.accentText)
            .accessibilityHidden(true)
    }
}

// MARK: - Single Virtualized Row Cell

private struct SongRowLocalizedStrings: Equatable, Sendable {
    let favorite: String
    let downloaded: String
    let playing: String
    let currentTrack: String
    let moreOptionsFormat: String
    let noGenre: String
    let play: String
    let pause: String
    let addFavorite: String
    let removeFavorite: String
    let addToQueue: String
    let headerTitle: String
    let headerArtist: String
    let headerAlbum: String
    let headerGenre: String
    let headerDuration: String
    let headerPlays: String
    let headerMinutes: String

    @MainActor private static var cache: [String: SongRowLocalizedStrings] = [:]

    @MainActor
    static func cached(for locale: Locale) -> SongRowLocalizedStrings {
        let key = locale.identifier
        if let hit = cache[key] { return hit }
        if cache.count >= 8 { cache.removeAll(keepingCapacity: true) }
        let value = SongRowLocalizedStrings(locale: locale)
        cache[key] = value
        return value
    }

    init(locale: Locale) {
        self.favorite = AppearancePreferences.localized("Favorita", locale: locale)
        self.downloaded = AppearancePreferences.localized("Descargada", locale: locale)
        self.playing = AppearancePreferences.localized("Reproduciendo", locale: locale)
        self.currentTrack = AppearancePreferences.localized("Pista actual", locale: locale)
        self.moreOptionsFormat = AppearancePreferences.localized("Más opciones de %@", locale: locale)
        self.noGenre = AppearancePreferences.localized(SongFilterOptions.noGenre, locale: locale)
        self.play = AppearancePreferences.localized("Reproducir", locale: locale)
        self.pause = AppearancePreferences.localized("Pausar", locale: locale)
        self.addFavorite = AppearancePreferences.localized("Añadir a favoritas", locale: locale)
        self.removeFavorite = AppearancePreferences.localized("Quitar de favoritas", locale: locale)
        self.addToQueue = AppearancePreferences.localized("Añadir a la cola", locale: locale)
        self.headerTitle = AppearancePreferences.localized("Título", locale: locale)
        self.headerArtist = AppearancePreferences.localized("Artista", locale: locale)
        self.headerAlbum = AppearancePreferences.localized("Álbum", locale: locale)
        self.headerGenre = AppearancePreferences.localized("Género", locale: locale)
        self.headerDuration = AppearancePreferences.localized("Duración", locale: locale)
        self.headerPlays = AppearancePreferences.localized("Reproducciones", locale: locale)
        self.headerMinutes = AppearancePreferences.localized("Minutos", locale: locale)
    }

    func headerTitle(for column: SongTableColumn) -> String {
        switch column {
        case .number: return "#"
        case .title: return headerTitle
        case .artist: return headerArtist
        case .album: return headerAlbum
        case .genre: return headerGenre
        case .duration: return headerDuration
        case .favorite: return "☆"
        case .plays: return headerPlays
        case .minutes: return headerMinutes
        case .more: return ""
        }
    }
}

private enum SongRowStaticFonts {
    static let badge = Font.system(size: 9.5, weight: .semibold, design: .monospaced)
    static let iconSmallBold = Font.system(size: 11.5, weight: .bold)
    static let iconSmallSemibold = Font.system(size: 11.5, weight: .semibold)
    static let iconMediumBold = Font.system(size: 12, weight: .bold)
    static let iconMediumSemibold = Font.system(size: 12.5, weight: .semibold)
}

@MainActor
private enum SongRowFontCache {
    struct Key: Hashable {
        let choice: AppearancePreferences.FontChoice
        let header: CGFloat
        let caption: CGFloat
        let title: CGFloat
        let inlineArtist: CGFloat
        let meta: CGFloat
    }

    struct Resolved {
        let headerSemibold: Font
        let caption: Font
        let captionDigits: Font
        let captionMediumDigits: Font
        let titleMedium: Font
        let titleSemibold: Font
        let inlineArtist: Font
        let meta: Font
    }

    private static var entries: [Key: Resolved] = [:]

    static func resolve(_ key: Key) -> Resolved {
        if let cached = entries[key] { return cached }
        if entries.count >= 16 { entries.removeAll(keepingCapacity: true) }
        let caption = Font(AppearancePreferences.uiFont(key.choice, size: key.caption, weight: .regular))
        let resolved = Resolved(
            headerSemibold: Font(AppearancePreferences.uiFont(key.choice, size: key.header, weight: .semibold)),
            caption: caption,
            captionDigits: caption.monospacedDigit(),
            captionMediumDigits: Font(AppearancePreferences.uiFont(key.choice, size: key.caption, weight: .medium)).monospacedDigit(),
            titleMedium: Font(AppearancePreferences.uiFont(key.choice, size: key.title, weight: .medium)),
            titleSemibold: Font(AppearancePreferences.uiFont(key.choice, size: key.title, weight: .semibold)),
            inlineArtist: Font(AppearancePreferences.uiFont(key.choice, size: key.inlineArtist, weight: .regular)),
            meta: Font(AppearancePreferences.uiFont(key.choice, size: key.meta, weight: .regular))
        )
        entries[key] = resolved
        return resolved
    }
}

/// Theme-independent fonts and metrics resolved once per table so individual rows read zero theme keys.
private struct SongRowMetrics: Equatable, Sendable {
    let fontChoice: AppearancePreferences.FontChoice
    let headerSize: CGFloat
    let captionSize: CGFloat
    let titleSize: CGFloat
    let inlineArtistSize: CGFloat
    let metaSize: CGFloat
    let rowHeight: CGFloat
    let hairline: CGFloat
    let displayScale: CGFloat
    let reduceMotion: Bool

    let headerFont: Font
    let captionFont: Font
    let captionDigitsFont: Font
    let captionMediumDigitsFont: Font
    let titleMediumFont: Font
    let titleSemiboldFont: Font
    let inlineArtistFont: Font
    let metaFont: Font

    @MainActor
    init(
        fontChoice: AppearancePreferences.FontChoice,
        headerSize: CGFloat,
        captionSize: CGFloat,
        titleSize: CGFloat,
        inlineArtistSize: CGFloat,
        metaSize: CGFloat,
        rowHeight: CGFloat,
        hairline: CGFloat,
        displayScale: CGFloat,
        reduceMotion: Bool
    ) {
        let fonts = SongRowFontCache.resolve(
            SongRowFontCache.Key(
                choice: fontChoice,
                header: headerSize,
                caption: captionSize,
                title: titleSize,
                inlineArtist: inlineArtistSize,
                meta: metaSize
            )
        )
        self.fontChoice = fontChoice
        self.headerSize = headerSize
        self.captionSize = captionSize
        self.titleSize = titleSize
        self.inlineArtistSize = inlineArtistSize
        self.metaSize = metaSize
        self.rowHeight = rowHeight
        self.hairline = hairline
        self.displayScale = displayScale
        self.reduceMotion = reduceMotion
        self.headerFont = fonts.headerSemibold
        self.captionFont = fonts.caption
        self.captionDigitsFont = fonts.captionDigits
        self.captionMediumDigitsFont = fonts.captionMediumDigits
        self.titleMediumFont = fonts.titleMedium
        self.titleSemiboldFont = fonts.titleSemibold
        self.inlineArtistFont = fonts.inlineArtist
        self.metaFont = fonts.meta
    }

    static func == (lhs: SongRowMetrics, rhs: SongRowMetrics) -> Bool {
        lhs.fontChoice == rhs.fontChoice
            && lhs.headerSize == rhs.headerSize
            && lhs.captionSize == rhs.captionSize
            && lhs.titleSize == rhs.titleSize
            && lhs.inlineArtistSize == rhs.inlineArtistSize
            && lhs.metaSize == rhs.metaSize
            && lhs.rowHeight == rhs.rowHeight
            && lhs.hairline == rhs.hairline
            && lhs.displayScale == rhs.displayScale
            && lhs.reduceMotion == rhs.reduceMotion
    }
}

/// Compact row border/divider chrome injected once per table for divider and thumbnail-border leaf views.
private struct SongRowChrome: Equatable, Sendable {
    let dividerColor: Color
    let thumbLineColor: Color
    let thumbRadius: CGFloat
    let thumbBorderWidth: CGFloat

    static let fallback = SongRowChrome(
        dividerColor: .clear,
        thumbLineColor: .clear,
        thumbRadius: 7,
        thumbBorderWidth: 0.5
    )

    init(dividerColor: Color, thumbLineColor: Color, thumbRadius: CGFloat, thumbBorderWidth: CGFloat) {
        self.dividerColor = dividerColor
        self.thumbLineColor = thumbLineColor
        self.thumbRadius = thumbRadius
        self.thumbBorderWidth = thumbBorderWidth
    }

    init(colors: OpenfyColors, hairline: CGFloat) {
        self.dividerColor = colors.line.opacity(0.65)
        self.thumbLineColor = colors.line
        self.thumbRadius = colors.style == .minimal ? 4 : 7
        self.thumbBorderWidth = colors.style == .minimal ? hairline : 0.5
    }
}

private struct SongRowChromeKey: EnvironmentKey {
    static let defaultValue = SongRowChrome.fallback
}

private extension EnvironmentValues {
    var songRowChrome: SongRowChrome {
        get { self[SongRowChromeKey.self] }
        set { self[SongRowChromeKey.self] = newValue }
    }
}

/// Fast 34x34 row artwork view sharing `ArtworkImageCache` without theme invalidation,
/// `URL(fileURLWithPath:)` `lstat()` syscalls, or cache-hit `@State` churn.
private struct SongRowThumbnail: View, Equatable {
    private static let side: CGFloat = 34
    private static let filesRoot: URL = PlatformArtwork.root

    private struct SourceInfo: Sendable {
        let key: String?
        let primaryURLString: String?
        let localURL: URL?
        let localPixelLimit: Int?
    }

    let source: String?
    let displayScale: CGFloat
    let reduceMotion: Bool

    @State private var loadedImage: PlatformImage?
    @State private var loadedKey: String?
    @State private var failedKey: String?
    @State private var imageOpacity: Double = 1

    nonisolated static func == (lhs: SongRowThumbnail, rhs: SongRowThumbnail) -> Bool {
        lhs.source == rhs.source
            && lhs.displayScale == rhs.displayScale
            && lhs.reduceMotion == rhs.reduceMotion
    }

    private static func pixelLimit(displayScale: CGFloat) -> Int? {
        let pixels = side * displayScale * 2
        return pixels <= 256 ? 256 : pixels <= 512 ? 512 : pixels <= 1024 ? 1024 : nil
    }

    private static func resolve(source: String?, displayScale: CGFloat) -> SourceInfo {
        guard let source, !source.isEmpty else {
            return SourceInfo(key: nil, primaryURLString: nil, localURL: nil, localPixelLimit: nil)
        }
        let limit = pixelLimit(displayScale: displayScale)
        if source.hasPrefix("https://") || source.hasPrefix("http://") {
            let pixels = max(1, Int((side * displayScale).rounded()))
            let primary = ArtworkUrls.sized(source, px: pixels)
            return SourceInfo(key: primary, primaryURLString: primary, localURL: nil, localPixelLimit: limit)
        }
        let localURL: URL?
        if source.hasPrefix("file://") {
            localURL = URL(string: source)
        } else if source.hasPrefix("/") {
            localURL = URL(fileURLWithPath: source, isDirectory: false)
        } else {
            localURL = filesRoot.appendingPathComponent(source, isDirectory: false)
        }
        guard let localURL else {
            return SourceInfo(key: nil, primaryURLString: nil, localURL: nil, localPixelLimit: limit)
        }
        let key = limit.map { "thumbnail:\($0):\(localURL.path)" } ?? "file:\(localURL.path)"
        return SourceInfo(key: key, primaryURLString: nil, localURL: localURL, localPixelLimit: limit)
    }

    var body: some View {
        let resolved = Self.resolve(source: source, displayScale: displayScale)
        let cached = resolved.key.flatMap { ArtworkImageCache.shared.image(forKey: $0) }
        let pendingKey: String? = cached == nil ? resolved.key : nil

        Group {
            if let image = cached ?? (resolved.key != nil && loadedKey == resolved.key ? loadedImage : nil) {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFill()
                    .opacity(resolved.key != nil && loadedKey == resolved.key ? imageOpacity : 1)
                    // The image fades in over its placeholder: alone, it would leave a hole first.
                    .background { if loadedKey == resolved.key { SongRowThumbnailPlaceholder() } }
            } else if resolved.key == nil || failedKey == resolved.key {
                SongRowThumbnailFallback()
            } else {
                SongRowThumbnailPlaceholder()
            }
        }
        .frame(width: Self.side, height: Self.side)
        .modifier(SongRowThumbnailChrome())
        .accessibilityHidden(true)
        .task(id: pendingKey) {
            guard let key = pendingKey else { return }
            await loadArtwork(key: key, resolved: resolved)
        }
    }

    @MainActor
    private func loadArtwork(key: String, resolved: SourceInfo) async {
        if let cached = ArtworkImageCache.shared.image(forKey: key) {
            if let source { ArtworkImageCache.shared.insertPreview(cached, for: source) }
            loadedImage = cached
            loadedKey = key
            failedKey = nil
            imageOpacity = 1
            return
        }

        let fetched: PlatformImage?
        if let primary = resolved.primaryURLString {
            let offlineLimit = max(1, Int((Self.side * displayScale).rounded()))
            let offline = await Task.detached(priority: .utility) { [source, offlineLimit] in
                source.flatMap { OfflineArtwork.data(for: $0) }.flatMap { ArtworkDecoder.image($0, maxPixelSize: offlineLimit) }
            }.value
            if let offline {
                fetched = offline
            } else {
                fetched = await fetchRemoteImage(primary: primary, decodeLimit: resolved.localPixelLimit)
            }
        } else if let fileURL = resolved.localURL {
            let limit = resolved.localPixelLimit
            fetched = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else { return nil }
                return ArtworkDecoder.image(data, maxPixelSize: limit)
            }.value
        } else {
            fetched = nil
        }

        guard !Task.isCancelled else { return }

        if let fetched {
            ArtworkImageCache.shared.insert(fetched, forKey: key)
            if let source { ArtworkImageCache.shared.insertPreview(fetched, for: source) }
            if reduceMotion {
                loadedImage = fetched
                loadedKey = key
                failedKey = nil
                imageOpacity = 1
            } else {
                imageOpacity = 0
                loadedImage = fetched
                loadedKey = key
                failedKey = nil
                withAnimation(.easeOut(duration: 0.18)) {
                    imageOpacity = 1
                }
            }
        } else {
            loadedImage = nil
            loadedKey = nil
            failedKey = key
            imageOpacity = 1
        }
    }

    private func fetchRemoteImage(primary: String, decodeLimit: Int?) async -> PlatformImage? {
        if let image = await downloadImage(urlString: primary, decodeLimit: decodeLimit) {
            return image
        }
        guard !Task.isCancelled,
              let fallback = ArtworkUrls.fallback(primary),
              fallback != primary else {
            return nil
        }
        return await downloadImage(urlString: fallback, decodeLimit: decodeLimit)
    }

    private func downloadImage(urlString: String, decodeLimit: Int?) async -> PlatformImage? {
        guard let url = URL(string: urlString) else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return nil
            }
            guard !Task.isCancelled else { return nil }
            return await Task.detached(priority: .utility) {
                ArtworkDecoder.image(data, maxPixelSize: decodeLimit)
            }.value
        } catch {
            return nil
        }
    }
}

private struct SongRowThumbnailChrome: ViewModifier {
    @Environment(\.songRowChrome) private var chrome

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: chrome.thumbRadius, style: .continuous)
        content
            .clipShape(shape)
            .overlay(shape.strokeBorder(chrome.thumbLineColor, lineWidth: chrome.thumbBorderWidth))
    }
}

private struct SongRowThumbnailFallback: View {
    @Environment(\.openfyColors) private var colors

    var body: some View {
        colors.artworkFallback.overlay {
            Image(systemName: "music.note")
                .symbolRenderingMode(.monochrome)
                .font(.body)
                .foregroundStyle(colors.secondaryForeground)
        }
    }
}

private struct SongRowThumbnailPlaceholder: View {
    @Environment(\.openfyColors) private var colors

    var body: some View {
        colors.artworkFallback
    }
}

private struct SongRowDivider: View {
    let hairline: CGFloat

    @Environment(\.songRowChrome) private var chrome

    var body: some View {
        chrome.dividerColor
            .frame(height: hairline)
            .accessibilityHidden(true)
    }
}

private struct SongRowHighlightBackground: View {
    let isCurrent: Bool
    let isSelected: Bool
    let isHovered: Bool

    @Environment(\.openfyColors) private var colors

    private var fillColor: Color {
        if isSelected {
            return colors.accent.opacity(colors.isDark ? 0.22 : 0.16)
        }
        if isHovered {
            return colors.overlay.opacity(colors.isDark ? 0.06 : 0.05)
        }
        if isCurrent && colors.style == .clay {
            return colors.accent.opacity(0.10)
        }
        return .clear
    }

    var body: some View {
        fillColor.accessibilityHidden(true)
    }
}

private struct SongRowCurrentNumberIcon: View {
    let isPlaying: Bool
    let label: String

    @Environment(\.openfyColors) private var colors

    var body: some View {
        Image(systemName: isPlaying ? "waveform" : "play.fill")
            .symbolRenderingMode(.monochrome)
            .font(SongRowStaticFonts.iconSmallBold)
            .foregroundStyle(colors.accentText)
            .accessibilityLabel(Text(verbatim: label))
    }
}

private struct SongRowCurrentTitleText: View {
    let title: String
    let font: Font

    @Environment(\.openfyColors) private var colors

    var body: some View {
        Text(verbatim: title)
            .font(font)
            .foregroundStyle(colors.accentText)
            .lineLimit(1)
    }
}

private struct SongRowFormatBadge: View {
    let badge: String

    @Environment(\.openfyColors) private var colors

    var body: some View {
        Text(verbatim: badge)
            .font(SongRowStaticFonts.badge)
            .foregroundStyle(colors.secondaryForeground)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(colors.raised)
            )
    }
}

private struct SongRowThumbnailHoverOverlay: View {
    let isPlaying: Bool
    let onToggle: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        let thumbRadius: CGFloat = colors.style == .minimal ? 4 : 7
        Button(action: onToggle) {
            RoundedRectangle(cornerRadius: thumbRadius, style: .continuous)
                .fill(colors.scrim.opacity(0.55))
                .overlay {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .symbolRenderingMode(.monochrome)
                        .font(SongRowStaticFonts.iconMediumBold)
                        .foregroundStyle(.white)
                }
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityHidden(true)
    }
}

private struct SongTableRowCell: View, Equatable {
    let row: SongTableRowItem
    let columnLayout: SongTableColumnLayout
    let mode: SongTableMode
    let metrics: SongRowMetrics
    let isFavorite: Bool
    let isDownloaded: Bool
    let localized: SongRowLocalizedStrings
    let playback: PlaybackController
    let selectionTracker: SongTableSelectionTracker
    let actions: SongTableActions

    // The view is reused for other rows while scrolling.
    @State private var hoveredId: String?

    nonisolated static func == (lhs: SongTableRowCell, rhs: SongTableRowCell) -> Bool {
        lhs.row == rhs.row
            && lhs.isFavorite == rhs.isFavorite
            && lhs.isDownloaded == rhs.isDownloaded
            && lhs.mode == rhs.mode
            && lhs.columnLayout == rhs.columnLayout
            && lhs.metrics == rhs.metrics
            && lhs.localized == rhs.localized
            && lhs.actions === rhs.actions
            && lhs.playback === rhs.playback
            && lhs.selectionTracker === rhs.selectionTracker
    }

    var body: some View {
        let isHovered = hoveredId == row.id
        let isSelected = selectionTracker[row.id]
        let isCurrent = playback.hasCurrent && playback.isCurrent(songId: row.songId)
        let isPlaying = isCurrent && playback.isPlaying

        SongRowColumns(
            columns: columnLayout.columns,
            height: metrics.rowHeight,
            horizontalPadding: SongTableLayout.rowPadding
        ) {
            numberCell(isCurrent: isCurrent, isPlaying: isPlaying, isHovered: isHovered)

            titleCell(isCurrent: isCurrent, isPlaying: isPlaying, isHovered: isHovered)

            if columnLayout.hasArtist {
                artistCell(isHovered: isHovered)
            }

            if columnLayout.hasAlbum {
                albumCell(isHovered: isHovered)
            }

            if columnLayout.hasGenre {
                genreCell
            }

            if columnLayout.hasDuration {
                Text(verbatim: row.formattedDuration)
                    .font(metrics.captionDigitsFont)
                    .foregroundStyle(SongRowInk.secondary)
                    .lineLimit(1)
            }

            if columnLayout.hasFavorite {
                favoriteCell(isHovered: isHovered)
            }

            if columnLayout.hasPlays {
                Text(verbatim: row.formattedPlays)
                    .font(metrics.captionMediumDigitsFont)
                    .foregroundStyle(SongRowInk.text)
                    .lineLimit(1)
            }

            if columnLayout.hasMinutes {
                Text(verbatim: row.formattedMinutes)
                    .font(metrics.captionDigitsFont)
                    .foregroundStyle(SongRowInk.secondary)
                    .lineLimit(1)
            }

            moreCell(isHovered: isHovered, isSelected: isSelected)
        }
        .background(alignment: .bottom) {
            SongRowDivider(hairline: metrics.hairline)
        }
        .background {
            if isSelected || isHovered || isCurrent {
                SongRowHighlightBackground(isCurrent: isCurrent, isSelected: isSelected, isHovered: isHovered)
            }
        }
        .contentShape(Rectangle())
        .gesture(TapGesture(count: 2).onEnded { actions.playRow(row) })
        .simultaneousGesture(TapGesture(count: 1).onEnded { actions.handleRowClick(row) })
        .onHover { hovering in
            let next = hovering ? row.id : nil
            if metrics.reduceMotion {
                hoveredId = next
            } else {
                withAnimation(.easeOut(duration: ShellMetrics.selectionDuration)) { hoveredId = next }
            }
        }
        .accessibilityElement(children: (isHovered || isSelected) ? .combine : .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityLabel(isCurrent: isCurrent)))
        .accessibilityIdentifier(row.songId)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: Text(verbatim: localized.play)) { actions.playRow(row) }
        .accessibilityAction(named: Text(verbatim: isFavorite ? localized.removeFavorite : localized.addFavorite)) {
            actions.toggleFavorite([row])
        }
        .accessibilityAction(named: Text(verbatim: localized.addToQueue)) { actions.quickEnqueue(row) }
        .draggable(actions.beginDrag(for: row))
        .contextMenu {
            SongRowContextMenu(actions: actions, row: row, multiSelectAware: true)
        }
    }

    private var genreCell: some View {
        let text: String
        if let genre = row.genre, !genre.isEmpty, genre != SongFilterOptions.noGenre {
            text = genre
        } else {
            text = localized.noGenre
        }
        return Text(verbatim: text)
            .font(metrics.captionFont)
            .foregroundStyle(SongRowInk.secondary)
            .lineLimit(1)
    }

    @ViewBuilder
    private func numberCell(isCurrent: Bool, isPlaying: Bool, isHovered: Bool) -> some View {
        if mode == .album && isHovered {
            Button {
                actions.togglePlayRow(row)
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .symbolRenderingMode(.monochrome)
                    .font(SongRowStaticFonts.iconSmallBold)
                    .foregroundStyle(SongRowInk.text)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: isPlaying ? localized.pause : localized.play))
        } else if isCurrent {
            SongRowCurrentNumberIcon(
                isPlaying: isPlaying,
                label: isPlaying ? localized.playing : localized.currentTrack
            )
        } else {
            Text(verbatim: row.trackNumberText)
                .font(metrics.captionDigitsFont)
                .foregroundStyle(SongRowInk.secondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func titleCell(isCurrent: Bool, isPlaying: Bool, isHovered: Bool) -> some View {
        if mode == .album {
            titleContent(isCurrent: isCurrent)
        } else {
            HStack(spacing: 10) {
                SongRowThumbnail(
                    source: row.artwork,
                    displayScale: metrics.displayScale,
                    reduceMotion: metrics.reduceMotion
                )
                .equatable()
                .overlay {
                    if isHovered {
                        SongRowThumbnailHoverOverlay(isPlaying: isPlaying) {
                            actions.togglePlayRow(row)
                        }
                    }
                }

                titleContent(isCurrent: isCurrent)
            }
        }
    }

    @ViewBuilder
    private func titleContent(isCurrent: Bool) -> some View {
        let showInlineArtist = columnLayout.showsInlineArtist && !row.artistLine.isEmpty
        if showInlineArtist {
            VStack(alignment: .leading, spacing: 1) {
                titleLine(isCurrent: isCurrent)
                Text(verbatim: row.artistLine)
                    .font(metrics.inlineArtistFont)
                    .foregroundStyle(SongRowInk.secondary)
                    .lineLimit(1)
            }
        } else {
            titleLine(isCurrent: isCurrent)
        }
    }

    @ViewBuilder
    private func titleLine(isCurrent: Bool) -> some View {
        let showDownloadBadge = isDownloaded && !row.isLocal
        if showDownloadBadge || row.formatBadge != nil {
            HStack(spacing: 6) {
                titleText(isCurrent: isCurrent)

                if showDownloadBadge {
                    Image(systemName: "arrow.down.circle.fill")
                        .symbolRenderingMode(.monochrome)
                        .font(SongRowStaticFonts.iconSmallSemibold)
                        .foregroundStyle(SongRowInk.accent)
                        .accessibilityLabel(Text(verbatim: localized.downloaded))
                }

                if let badge = row.formatBadge {
                    SongRowFormatBadge(badge: badge)
                }
            }
        } else {
            titleText(isCurrent: isCurrent)
        }
    }

    @ViewBuilder
    private func titleText(isCurrent: Bool) -> some View {
        if isCurrent {
            SongRowCurrentTitleText(title: row.title, font: metrics.titleSemiboldFont)
        } else {
            Text(verbatim: row.title)
                .font(metrics.titleMediumFont)
                .foregroundStyle(SongRowInk.text)
                .lineLimit(1)
        }
    }

    // The buttons of a row exist only under the pointer: three in every row are many views to build when a page opens
    // or the theme changes. The context menu, which VoiceOver also reaches, has the same actions.
    @ViewBuilder
    private func artistCell(isHovered: Bool) -> some View {
        if row.hasArtistTarget, isHovered {
            Button {
                actions.openArtist(row)
            } label: {
                Text(verbatim: row.artistLine)
                    .font(metrics.metaFont)
                    .foregroundStyle(SongRowInk.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Text(verbatim: row.artistLine)
                .font(metrics.metaFont)
                .foregroundStyle(SongRowInk.secondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func albumCell(isHovered: Bool) -> some View {
        let text = row.albumTitle ?? ""
        if row.hasAlbumTarget, isHovered, !text.isEmpty {
            Button {
                actions.openAlbum(row)
            } label: {
                Text(verbatim: text)
                    .font(metrics.metaFont)
                    .foregroundStyle(SongRowInk.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Text(verbatim: text)
                .font(metrics.metaFont)
                .foregroundStyle(SongRowInk.secondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func favoriteCell(isHovered: Bool) -> some View {
        if isHovered {
            Button {
                actions.toggleFavorite([row])
            } label: {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .symbolRenderingMode(.monochrome)
                    .font(SongRowStaticFonts.iconMediumSemibold)
                    .foregroundStyle(isFavorite ? SongRowInk.accent : .secondary)
                    .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: isFavorite ? localized.removeFavorite : localized.addFavorite))
        } else {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .symbolRenderingMode(.monochrome)
                .font(SongRowStaticFonts.iconMediumSemibold)
                .foregroundStyle(isFavorite ? SongRowInk.accent : .secondary)
                .opacity(isFavorite ? 1 : 0.65)
        }
    }

    @ViewBuilder
    private func moreCell(isHovered: Bool, isSelected: Bool) -> some View {
        if isHovered || isSelected {
            HStack(spacing: 2) {
                if isHovered, columnLayout.hasMinutes, row.track != nil {
                    Button {
                        actions.quickEnqueue(row)
                    } label: {
                        Image(systemName: "text.append")
                            .symbolRenderingMode(.monochrome)
                            .font(SongRowStaticFonts.iconSmallSemibold)
                            .foregroundStyle(SongRowInk.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(Text(verbatim: localized.addToQueue))
                    .accessibilityLabel(Text(verbatim: localized.addToQueue))
                }

                // Each menu is a native control. Only the row in use needs one; the context menu covers the rest.
                Menu {
                    SongRowContextMenu(actions: actions, row: row, multiSelectAware: false)
                } label: {
                    Image(systemName: "ellipsis")
                        .symbolRenderingMode(.monochrome)
                        .font(SongRowStaticFonts.iconMediumSemibold)
                        .foregroundStyle(SongRowInk.secondary)
                        .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
                        .contentShape(Circle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
                .accessibilityLabel(
                    Text(verbatim: String(format: localized.moreOptionsFormat, row.title))
                )
            }
        } else {
            Image(systemName: "ellipsis")
                .symbolRenderingMode(.monochrome)
                .font(SongRowStaticFonts.iconMediumSemibold)
                .foregroundStyle(SongRowInk.secondary)
                .frame(width: ShellMetrics.minClickTarget)
        }
    }

    private func accessibilityLabel(isCurrent: Bool) -> String {
        let base = mode == .album ? row.albumAccessibilityLabel : row.baseAccessibilityLabel
        let showDownloaded = isDownloaded && !row.isLocal
        guard isFavorite || showDownloaded || isCurrent else { return base }
        var result = base
        if isFavorite { result += ", \(localized.favorite)" }
        if showDownloaded { result += ", \(localized.downloaded)" }
        if isCurrent { result += ", \(localized.playing)" }
        return result
    }
}

/// The clay relief of a card, drawn only at both ends. The card gradient covers its whole height, and the processor
/// paints it: in a list of thousands of songs that took more than two seconds.
private struct ClayTableSurface: View {
    let shape: RoundedRectangle
    let colors: OpenfyColors
    private static let edge: CGFloat = 160

    var body: some View {
        if let clay = colors.clay {
            // No shadow: the table clips it.
            shape.fill(colors.surface)
                .overlay(alignment: .top) {
                    relief([clay.highlight, .clear])
                }
                .overlay(alignment: .bottom) {
                    relief([.clear, clay.shade])
                }
        }
    }

    private func relief(_ stops: [Color]) -> some View {
        shape.strokeBorder(LinearGradient(colors: stops, startPoint: .top, endPoint: .bottom), lineWidth: 1.25)
            .frame(maxHeight: Self.edge)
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
                                    Text(verbatim: MacPageFormat.songCount(MacPlaylistCache.entryIds(for: playlist).count, locale: locale))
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
            try library.addToPlaylist(id: playlist.id, songs: items.map(\.actionTarget.reference))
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

import Foundation
import SwiftUI

/// Sort orders available inside collection pages (albums, Favorites, playlists, local collections, Most Played).
enum CollectionTrackSort: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case original
    case title
    case artist
    case recentlyAdded

    var id: String { rawValue }

    func title(forPlaylist: Bool) -> String {
        if forPlaylist && self == .recentlyAdded {
            return "Añadidas a la biblioteca recientemente"
        }
        return title
    }

    var title: String {
        switch self {
        case .original: return "Orden original"
        case .title: return "Título"
        case .artist: return "Artista"
        case .recentlyAdded: return "Añadidas recientemente"
        }
    }
}

/// Active search, sort, and offline filter state for a collection screen.
struct CollectionFilterState: Equatable, Hashable, Sendable {
    var query: String = ""
    var sort: CollectionTrackSort = .original
    var onlyDownloaded: Bool = false

    /// Whether sort or filter toggles (excluding the text search box) are active.
    var hasActiveFilters: Bool {
        sort != .original || onlyDownloaded
    }

    /// Whether the list is narrowed or reordered by search text, sort, or offline filter.
    var isFilteringOrSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasActiveFilters
    }

    mutating func reset() {
        query = ""
        sort = .original
        onlyDownloaded = false
    }
}

/// Pure, locale-stable search, filter, and sort engine for any collection track type.
enum CollectionFilterEngine {
    /// Normalizes text for case-insensitive and diacritic-insensitive matching.
    static func normalize(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Returns `true` when `query` is blank or matches title, any artist, or album ignoring case and accents.
    static func matches(
        query: String,
        title: String,
        artists: [String],
        album: String?
    ) -> Bool {
        let needle = normalize(query)
        guard !needle.isEmpty else { return true }

        if normalize(title).contains(needle) {
            return true
        }
        if artists.contains(where: { normalize($0).contains(needle) }) {
            return true
        }
        if !artists.isEmpty, normalize(artists.joined(separator: ", ")).contains(needle) {
            return true
        }
        if let album, !album.isEmpty, normalize(album).contains(needle) {
            return true
        }
        return false
    }

    /// Filters and sorts any collection items according to `state` without duplicating DTOs.
    static func apply<Item>(
        items: [Item],
        state: CollectionFilterState,
        title: (Item) -> String,
        artists: (Item) -> [String],
        album: (Item) -> String?,
        isDownloaded: (Item) -> Bool,
        addedAt: (Item) -> Int64,
        stableId: (Item) -> String
    ) -> [Item] {
        let searching = !state.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !searching && !state.onlyDownloaded && state.sort == .original { return items }
        let indexed = items.enumerated().filter { _, item in
            guard !searching || matches(
                query: state.query,
                title: title(item),
                artists: artists(item),
                album: album(item)
            ) else {
                return false
            }
            if state.onlyDownloaded && !isDownloaded(item) {
                return false
            }
            return true
        }

        switch state.sort {
        case .original:
            return indexed.map(\.element)

        case .title:
            return indexed.sorted { lhs, rhs in
                let leftKey = normalize(title(lhs.element))
                let rightKey = normalize(title(rhs.element))
                if leftKey != rightKey {
                    return leftKey < rightKey
                }
                let rawOrder = title(lhs.element).localizedCaseInsensitiveCompare(title(rhs.element))
                if rawOrder != .orderedSame {
                    return rawOrder == .orderedAscending
                }
                return stableId(lhs.element) < stableId(rhs.element)
            }.map(\.element)

        case .artist:
            return indexed.sorted { lhs, rhs in
                let leftArtist = normalize(artists(lhs.element).first ?? "")
                let rightArtist = normalize(artists(rhs.element).first ?? "")
                if leftArtist != rightArtist {
                    return leftArtist < rightArtist
                }
                let leftTitle = normalize(title(lhs.element))
                let rightTitle = normalize(title(rhs.element))
                if leftTitle != rightTitle {
                    return leftTitle < rightTitle
                }
                return stableId(lhs.element) < stableId(rhs.element)
            }.map(\.element)

        case .recentlyAdded:
            return indexed.sorted { lhs, rhs in
                let leftDate = addedAt(lhs.element)
                let rightDate = addedAt(rhs.element)
                if leftDate != rightDate {
                    return leftDate > rightDate
                }
                // Deterministic tie-breaker: preserve original order when timestamps match.
                return lhs.offset < rhs.offset
            }.map(\.element)
        }
    }

    /// Convenience filter/sort for `SongRecord` collections (Favorites, LocalCollection).
    static func apply(
        records: [SongRecord],
        state: CollectionFilterState,
        downloads: [String: DownloadRecord]
    ) -> [SongRecord] {
        apply(
            items: records,
            state: state,
            title: \.title,
            artists: { record in
                let artists = record.artists
                return artists.isEmpty ? [record.artist] : artists
            },
            album: \.album,
            isDownloaded: { record in
                record.isLocal
                    || record.offlineReady
                    || downloads[record.id]?.downloadState == .ready
            },
            addedAt: \.addedAt,
            stableId: \.id
        )
    }

    /// Convenience filter/sort for `YouTubeSong` collections (remote albums).
    static func apply(
        songs: [YouTubeSong],
        state: CollectionFilterState,
        downloads: [String: DownloadRecord],
        songsById: [String: SongRecord]
    ) -> [YouTubeSong] {
        apply(
            items: songs,
            state: state,
            title: \.title,
            artists: \.artists,
            album: \.album,
            isDownloaded: { song in
                let songId = SongRecord.youtubeId(song.videoId)
                return songsById[songId]?.offlineReady == true
                    || downloads[songId]?.downloadState == .ready
            },
            addedAt: { song in
                songsById[SongRecord.youtubeId(song.videoId)]?.addedAt ?? 0
            },
            stableId: \.videoId
        )
    }
}

/// Computes the aggregate `CollectionDownloadState` displayed in `CollectionHeader`.
enum CollectionDownloadProgress {
    static func state(
        songIds: [String],
        downloads: [String: DownloadRecord],
        progress: [String: Double],
        songsById: [String: SongRecord],
        isKeptDownloaded: Bool
    ) -> CollectionDownloadState {
        var seen = Set<String>()
        let uniqueIds = songIds.filter { id in
            guard id.hasPrefix("youtube:"), seen.insert(id).inserted else { return false }
            let record = songsById[id]
            return record?.isLocal != true
        }

        guard !uniqueIds.isEmpty else {
            return isKeptDownloaded ? .keptDownloaded(progress: nil) : .idle
        }

        var readyCount = 0
        var activeDownloadingCount = 0
        var queuedCount = 0
        var progressSum = 0.0

        for id in uniqueIds {
            let record = downloads[id]
            let isReady = songsById[id]?.offlineReady == true || record?.downloadState == .ready
            if isReady {
                readyCount += 1
                progressSum += 1.0
                continue
            }
            switch record?.downloadState {
            case .downloading, .verifying:
                activeDownloadingCount += 1
                let fraction: Double
                if let live = progress[id], live.isFinite {
                    fraction = min(1.0, max(0.0, live))
                } else if let total = record?.total, total > 0, let bytes = record?.bytes {
                    fraction = min(1.0, max(0.0, Double(bytes) / Double(total)))
                } else {
                    fraction = 0
                }
                progressSum += fraction
            case .queued:
                queuedCount += 1
            default:
                break
            }
        }

        let totalCount = uniqueIds.count
        let aggregateFraction = progressSum / Double(totalCount)

        if isKeptDownloaded {
            if readyCount == totalCount {
                return .keptDownloaded(progress: nil)
            }
            if activeDownloadingCount > 0 || queuedCount > 0 {
                return .keptDownloaded(progress: aggregateFraction)
            }
            return .keptDownloaded(progress: nil)
        }

        if activeDownloadingCount > 0 {
            return .downloading(progress: aggregateFraction)
        }
        if queuedCount > 0 {
            return .queued
        }
        if readyCount == totalCount {
            return .downloaded
        }
        return .idle
    }
}

// MARK: - Persistent Album "Mantener descargado" Store

/// Persisted metadata for an album the user opted to keep downloaded offline.
struct KeptAlbumEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    let albumId: String
    let title: String
    let artwork: String?
    let songIds: [String]
    let updatedAt: Int64

    var id: String { albumId }
}

/// Persistent store backing "Mantener descargado" on remote album pages.
/// Persists across app launches in `UserDefaults` and synchronizes tracks into
/// `LibraryRepository` + `DownloadManager` whenever enabled or refreshed.
@MainActor
final class AlbumKeepDownloadedStore: ObservableObject {
    static let storageKey = "openfy.keepAlbumsDownloaded.v1"
    static let shared = AlbumKeepDownloadedStore()

    @Published private(set) var keptAlbums: [String: KeptAlbumEntry]

    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = AlbumKeepDownloadedStore.storageKey) {
        self.defaults = defaults
        self.key = key
        self.keptAlbums = Self.load(from: defaults, key: key)
    }

    func isKeptDownloaded(albumId: String) -> Bool {
        keptAlbums[albumId] != nil
    }

    /// Toggles persistent offline sync for `albumId`. When enabled, saves all album tracks
    /// to `library` and enqueues missing tracks in `downloads`. Disabling stops future sync
    /// without deleting already-downloaded files.
    @discardableResult
    func setKeepDownloaded(
        albumId: String,
        title: String,
        artwork: String?,
        songs: [YouTubeSong],
        enabled: Bool,
        library: LibraryRepository,
        downloads: DownloadManager
    ) -> [String] {
        guard !albumId.isEmpty else { return [] }
        if !enabled {
            keptAlbums.removeValue(forKey: albumId)
            persist()
            return []
        }

        let songIds = songs.map { SongRecord.youtubeId($0.videoId) }
        keptAlbums[albumId] = KeptAlbumEntry(
            albumId: albumId,
            title: title,
            artwork: artwork,
            songIds: songIds,
            updatedAt: Int64(Date().timeIntervalSince1970 * 1000)
        )
        persist()

        return enqueueMissingSongs(songs, automatic: false, library: library, downloads: downloads)
    }

    /// Automatically enqueues newly discovered or missing tracks when an album is marked kept-downloaded.
    @discardableResult
    func syncIfKept(
        albumId: String,
        title: String,
        artwork: String?,
        songs: [YouTubeSong],
        library: LibraryRepository,
        downloads: DownloadManager
    ) -> [String] {
        guard isKeptDownloaded(albumId: albumId), !songs.isEmpty else { return [] }
        let songIds = songs.map { SongRecord.youtubeId($0.videoId) }
        if keptAlbums[albumId]?.songIds != songIds || keptAlbums[albumId]?.title != title {
            keptAlbums[albumId] = KeptAlbumEntry(
                albumId: albumId,
                title: title,
                artwork: artwork,
                songIds: songIds,
                updatedAt: Int64(Date().timeIntervalSince1970 * 1000)
            )
            persist()
        }
        return enqueueMissingSongs(songs, automatic: true, library: library, downloads: downloads)
    }

    private func enqueueMissingSongs(
        _ songs: [YouTubeSong],
        automatic: Bool,
        library: LibraryRepository,
        downloads: DownloadManager
    ) -> [String] {
        try? library.saveMissingRemoteSongs(songs)
        let savedRecords = songs.compactMap { library.songsById[SongRecord.youtubeId($0.videoId)] }
        let pendingIds = CollectionRules.downloadableSongs(
            savedRecords,
            downloads: library.downloads,
            automatic: automatic
        ).map(\.id)
        if !pendingIds.isEmpty {
            downloads.enqueue(songIds: pendingIds)
        }
        return pendingIds
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(keptAlbums) else { return }
        defaults.set(data, forKey: key)
    }

    private static func load(from defaults: UserDefaults, key: String) -> [String: KeptAlbumEntry] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([String: KeptAlbumEntry].self, from: data) else {
            return [:]
        }
        return decoded
    }
}

// MARK: - Collection Filter & Sort Sheet

/// Bottom sheet letting the user sort a collection and filter to downloaded tracks only.
struct CollectionFilterSheet: View {
    @Binding var state: CollectionFilterState
    var forPlaylist = false

    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss

    private var sheetBackground: Color {
        switch colors.style {
        case .glass:
            return colors.glassSolid
        case .classic, .clay, .minimal:
            return colors.surface
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenfyLayout.itemGap) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Ordenar por")
                            .openfyFont(.titleSmall)
                            .foregroundStyle(colors.secondaryForeground)
                            .padding(.horizontal, OpenfyLayout.gutter)
                            .accessibilityAddTraits(.isHeader)

                        VStack(spacing: 0) {
                            ForEach(Array(CollectionTrackSort.allCases.enumerated()), id: \.element.id) { index, option in
                                let selected = state.sort == option
                                Button {
                                    state.sort = option
                                } label: {
                                    HStack(spacing: 12) {
                                        Text(option.title(forPlaylist: forPlaylist))
                                            .openfyFont(.bodyLarge)
                                            .foregroundStyle(selected ? colors.accentText : colors.text)

                                        Spacer(minLength: 8)

                                        if selected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(colors.accent)
                                                .accessibilityHidden(true)
                                        }
                                    }
                                    .padding(.horizontal, OpenfyLayout.gutter)
                                    .frame(maxWidth: .infinity, minHeight: OpenfyLayout.rowMinHeight, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)

                                if index < CollectionTrackSort.allCases.count - 1 {
                                    OpenfyDivider(leadingInset: OpenfyLayout.gutter)
                                }
                            }
                        }
                        .openfySurface(.raised, cornerRadius: colors.radii.card)
                        .padding(.horizontal, OpenfyLayout.gutter)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Mostrar")
                            .openfyFont(.titleSmall)
                            .foregroundStyle(colors.secondaryForeground)
                            .padding(.horizontal, OpenfyLayout.gutter)
                            .accessibilityAddTraits(.isHeader)

                        Toggle(isOn: $state.onlyDownloaded) {
                            Text("Solo descargadas")
                                .openfyFont(.bodyLarge)
                                .foregroundStyle(colors.text)
                        }
                        .tint(colors.accent)
                        .padding(.horizontal, OpenfyLayout.gutter)
                        .frame(minHeight: OpenfyLayout.rowMinHeight)
                        .openfySurface(.raised, cornerRadius: colors.radii.card)
                        .padding(.horizontal, OpenfyLayout.gutter)
                    }
                }
                .padding(.vertical, OpenfyLayout.itemGap)
            }
            .background(sheetBackground.ignoresSafeArea())
            .navigationTitle("Filtros y orden")
            .background(NavigationTitleFont().frame(width: 0, height: 0))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if state.hasActiveFilters {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Restablecer") {
                            state.sort = .original
                            state.onlyDownloaded = false
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(colors.radii.shell)
        .presentationBackground(sheetBackground)
    }
}

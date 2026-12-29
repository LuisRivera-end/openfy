import SwiftUI

/// macOS Local Collection page for a grouped local album or local artist in the library.
struct LocalCollectionPage: View {
    private struct ReloadKey: Equatable {
        let kind: LocalCollectionGroup.Kind
        let title: String
        let albumArtist: String?
        let songRevision: UInt64
        let downloadRevision: UInt64
        let listeningRevision: Int
        let filterState: CollectionFilterState
        let tableSort: SongTableSort
    }

    let kind: LocalCollectionGroup.Kind
    let title: String
    var albumArtist: String?
    var navigation: MacNavigation? = nil

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.macPageVisible) private var isPageVisible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    @State private var dominantTintHex: String?
    @State private var filterState = CollectionFilterState()
    @State private var filterStats: [String: SongListeningStats] = [:]
    @State private var tableSort = SongTableSort.original
    @State private var collectionSongs: [SongRecord] = []
    @State private var rows: [SongTableRowItem] = []
    @State private var hasLoadedRows = false
    @State private var lastCompletedKey: ReloadKey?
    @State private var isFilterPopoverPresented = false
    @State private var showDownloadConfirmation = false
    @State private var pendingDownloadCount = 0
    @State private var errorMessage: String?

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var artwork: String? {
        collectionSongs.compactMap(\.artwork).first(where: { !$0.isEmpty })
    }

    private var isTintedAlbum: Bool {
        kind == .album
    }

    private var activeColors: OpenfyColors {
        isTintedAlbum ? colors.resolvedTintedDark(tintHex: dominantTintHex) : colors
    }

    @State private var downloadable = DownloadableSongs<SongRecord>()

    private var downloadableSongs: [SongRecord] {
        downloadable(collectionSongs, downloads: library.downloads) { $0 }
    }

    private var subtitle: String {
        var parts: [String] = []
        if kind == .album, let albumArtist, !albumArtist.isEmpty {
            parts.append(albumArtist)
        } else {
            parts.append(AppearancePreferences.localized(kind == .album ? "Álbum" : "Artista", locale: locale))
        }
        parts.append(MacPageFormat.songCount(collectionSongs.count, locale: locale))
        let totalSeconds = collectionSongs.map { Double(max(0, $0.duration)) / 1000.0 }.reduce(0, +)
        let duration = DetailModel.formatCollectionDuration(totalSeconds)
        if !duration.isEmpty { parts.append(duration) }
        return parts.joined(separator: " · ")
    }

    private var activeReloadKey: ReloadKey? {
        guard isPageVisible, !(navigation?.expanded ?? false) else { return nil }
        return ReloadKey(
            kind: kind,
            title: title,
            albumArtist: albumArtist,
            songRevision: library.songRevision,
            downloadRevision: library.downloadRevision,
            listeningRevision: library.listeningRevision,
            filterState: filterState,
            tableSort: tableSort
        )
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    var body: some View {
        let active = activeColors
        let songIds = Set(collectionSongs.map(\.id))

        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                collectionHeader(colors: active, songIds: songIds)

                if !collectionSongs.isEmpty {
                    MacCollectionFilterBar(
                        searchText: $filterState.query,
                        onlyDownloaded: $filterState.onlyDownloaded,
                        activeFilterCount: MacFilterBadgeCount.count(for: filterState),
                        countText: filterState.isFilteringOrSearching
                            ? MacPageFormat.filteredCount(
                                rows.count,
                                of: MacPageFormat.songCount(collectionSongs.count, locale: locale),
                                locale: locale
                            )
                            : MacPageFormat.songCount(rows.count, locale: locale),
                        isFilterPopoverPresented: $isFilterPopoverPresented
                    ) {
                        CollectionFilterPopover(
                            state: $filterState,
                            songs: collectionSongs.map(SongFilterOptions.Song.init(record:))
                        )
                    }
                }

                if !hasLoadedRows {
                    SongTablePlaceholder(count: collectionSongs.isEmpty ? nil : collectionSongs.count,
                                         reservesFilters: collectionSongs.isEmpty,
                                         mode: kind == .album ? .album : .standard)
                } else if collectionSongs.isEmpty {
                    Text("No hay canciones en esta colección.")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(active.secondaryForeground)
                        .frame(maxWidth: .infinity)
                        .padding(36)
                } else if rows.isEmpty {
                    DetailEmptyMatchesState { filterState.reset() }
                } else {
                    SongTable(
                        rows: rows,
                        mode: kind == .album ? .album : .standard,
                        sort: tableSort,
                        onSortChange: { column in tableSort.toggle(column) },
                        onPlay: { row, ordered in playRows(startingAt: row, ordered: ordered) },
                        onToggleFavorite: { items in toggleFavorites(items) },
                        onError: { errorMessage = $0 }
                    )
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, isNarrow ? ShellMetrics.pageTopPaddingCompact : ShellMetrics.pageTopPaddingWide)
            .padding(.bottom, bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.openfyColors, active)
        .macVisibleDetailSurface(
            isVisible: isPageVisible && isTintedAlbum,
            kind: .album,
            colors: active,
            sidebarBleedColor: active.raised
        )
        .remembersFilters(
            $filterState,
            stats: $filterStats,
            key: "\(kind):\(LibraryQuery.artistKey(title)):\(LibraryQuery.artistKey(albumArtist ?? ""))"
        )
        .task(id: activeReloadKey) {
            guard let request = activeReloadKey else { return }
            await reloadRows(for: request)
        }
        .task(id: artwork ?? "none") {
            guard isTintedAlbum else { return }
            if let cached = AlbumTint.cachedDominantHex(for: artwork) {
                dominantTintHex = cached
                return
            }
            let extracted = await AlbumTint.extractDominantHex(fromArtwork: artwork)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                dominantTintHex = extracted
            } else {
                withAnimation(.easeInOut(duration: 0.25)) {
                    dominantTintHex = extracted
                }
            }
        }
        .confirmationDialog(
            String(
                format: AppearancePreferences.localized("¿Descargar %@?", locale: locale),
                MacPageFormat.songCount(pendingDownloadCount, locale: locale)
            ),
            isPresented: $showDownloadConfirmation,
            titleVisibility: .visible
        ) {
            Button("Descargar") {
                downloads.enqueue(songIds: downloadableSongs.map(\.id))
            }
            Button("Cancelar", role: .cancel) {}
        }
        .alert("No se pudo completar", isPresented: errorBinding) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
    }

    private func collectionHeader(colors active: OpenfyColors, songIds: Set<String>) -> some View {
        let coverSize: CGFloat = isNarrow ? 116 : 144
        let canPlay = !rows.isEmpty

        return HStack(alignment: .bottom, spacing: 20) {
            OpenfyArtwork(
                kind: .remote(artwork),
                resolutionSize: coverSize,
                cornerRadius: kind == .artist ? 0 : active.radii.card,
                isCircular: kind == .artist
            )
            .frame(width: coverSize, height: coverSize)

            VStack(alignment: .leading, spacing: 8) {
                Text("Colección local · Archivos en esta Mac")
                    .appFont(.caption.weight(.semibold))
                    .foregroundStyle(active.secondaryForeground)

                Text(verbatim: title)
                    .appFont(Theme.Typography(size: isNarrow ? 26 : 32, relativeTo: .largeTitle, emphasis: .bold))
                    .foregroundStyle(active.text)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)

                Text(verbatim: subtitle)
                    .appFont(.footnote.monospacedDigit())
                    .foregroundStyle(active.secondaryForeground)

                HStack(spacing: 8) {
                    MacPlayingScope(songIds: songIds) { isPlaying in
                        MacActionPill(
                            isPlaying ? LocalizedStringKey("Pausar") : LocalizedStringKey("Reproducir"),
                            systemImage: isPlaying ? "pause.fill" : "play.fill",
                            style: .primary
                        ) {
                            if isPlaying { playback.pause() } else { playAll(shuffled: false) }
                        }
                        .disabled(!canPlay)
                    }

                    MacActionPill("Aleatorio", systemImage: "shuffle") {
                        playAll(shuffled: true)
                    }
                    .disabled(!canPlay)

                    MacActionPill("Reproducir a continuación", systemImage: "text.insert") {
                        playback.userPlayNext(rows.compactMap(\.track))
                    }
                    .disabled(!canPlay)

                    Menu {
                        MacOnDemandMenu {
                            if rows.contains(where: { $0.track != nil }) {
                                Button("Reproducir a continuación", systemImage: "text.insert") {
                                    let tracks = rows.compactMap(\.track)
                                    if !tracks.isEmpty { playback.userPlayNext(tracks) }
                                }
                                Button("Añadir a la cola", systemImage: "text.append") {
                                    let tracks = rows.compactMap(\.track)
                                    if !tracks.isEmpty { playback.userAddToQueue(tracks) }
                                }
                            }
                            if !downloadableSongs.isEmpty {
                                Divider()
                                Button("Descargar", systemImage: "arrow.down.to.line") {
                                    requestDownloadAll()
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(active.text)
                            .frame(width: 34, height: 34)
                            .openfySurface(.control, cornerRadius: 17)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .frame(width: 34, height: 34)
                    .disabled(!canPlay)
                    .accessibilityLabel(Text("Opciones de la colección"))
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func reloadRows(for request: ReloadKey) async {
        guard request != lastCompletedKey else { return }
        let allSongs = library.songs
        let downloadsMap = library.downloads
        let currentKind = kind
        let currentTitle = title
        let currentAlbumArtist = albumArtist
        let currentFilter = filterState
        let currentSort = tableSort
        let stats = await library.fetchListeningStatsBySong()
        guard !Task.isCancelled else { return }

        let result = await Task.detached(priority: .userInitiated) { () -> ([SongRecord], [SongTableRowItem]) in
            let matched: [SongRecord]
            switch currentKind {
            case .album:
                matched = LibraryQuery.albumSongs(allSongs, name: currentTitle, artist: currentAlbumArtist)
            case .artist:
                let key = LibraryQuery.artistKey(currentTitle)
                matched = allSongs.filter { LibraryQuery.artistKey(LibraryQuery.primaryArtist($0)) == key }
            }
            let filtered = CollectionFilterEngine.apply(
                records: matched,
                state: currentFilter,
                downloads: downloadsMap,
                stats: stats
            )
            let mapped = filtered.enumerated().map { idx, record in
                SongTableRowItem(
                    record: record,
                    number: idx + 1,
                    downloads: downloadsMap,
                    stats: stats[record.id],
                    genre: LibraryQuery.genres(for: record).first,
                    showFormatBadge: true
                )
            }
            return (matched, SongTableSort.sort(mapped, by: currentSort))
        }.value

        guard !Task.isCancelled else { return }
        lastCompletedKey = request
        filterStats = stats
        collectionSongs = result.0
        rows = result.1
        hasLoadedRows = true
    }

    private func playAll(shuffled: Bool) {
        let tracks = rows.compactMap(\.track)
        guard !tracks.isEmpty else { return }
        if shuffled {
            playback.playShuffled(tracks, context: title)
        } else {
            playback.play(tracks, startAt: 0, context: title)
        }
    }

    private func playRows(startingAt row: SongTableRowItem, ordered: [SongTableRowItem]) {
        let tracks = ordered.compactMap(\.track)
        guard let idx = tracks.firstIndex(where: { $0.songId == row.songId }) else { return }
        playback.play(tracks, startAt: idx, context: title)
    }

    private func toggleFavorites(_ items: [SongTableRowItem]) {
        let allFavorites = !items.isEmpty && items.allSatisfy { library.favoriteIds.contains($0.songId) }
        do {
            for item in items {
                let isFav = library.favoriteIds.contains(item.songId)
                if allFavorites == isFav {
                    try library.toggleFavorite(id: item.songId)
                }
            }
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func requestDownloadAll() {
        let pending = downloadableSongs
        guard !pending.isEmpty else { return }
        if pending.count > 10 {
            pendingDownloadCount = pending.count
            showDownloadConfirmation = true
        } else {
            downloads.enqueue(songIds: pending.map(\.id))
        }
    }
}

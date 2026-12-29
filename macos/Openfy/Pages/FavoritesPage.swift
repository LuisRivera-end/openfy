import SwiftUI

/// macOS Favorites page ("Tus favoritas") with frame-wide dark tinting via `macDetailSurface`,
/// desktop horizontal header, "Mantener descargadas", inline filter bar, and `SongTable`.
struct FavoritesPage: View {
    fileprivate struct ReloadKey: Equatable {
        let songRevision: UInt64
        // The player can change them while it covers the page. The same array compares without walking it.
        let favorites: [SongRecord]
        let downloadRevision: UInt64
        let listeningRevision: Int
        let filterState: CollectionFilterState
        let tableSort: SongTableSort

        func isListeningOnlyChange(from previous: ReloadKey) -> Bool {
            songRevision == previous.songRevision
                && favorites == previous.favorites
                && downloadRevision == previous.downloadRevision
                && filterState == previous.filterState
                && tableSort == previous.tableSort
                && listeningRevision != previous.listeningRevision
        }
    }

    var navigation: MacNavigation? = nil

    @MainActor
    private final class DurationCache {
        private var lastKey: (count: Int, revision: UInt64)?
        private var lastSeconds: Double = 0

        func totalSeconds(for favorites: [SongRecord], songRevision: UInt64) -> Double {
            if let lastKey, lastKey.count == favorites.count, lastKey.revision == songRevision {
                return lastSeconds
            }
            var total: Double = 0
            for song in favorites {
                total += Double(max(0, song.duration)) / 1000.0
            }
            lastKey = (favorites.count, songRevision)
            lastSeconds = total
            return total
        }
    }

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.macPageVisible) private var isPageVisible
    @Environment(\.locale) private var locale

    @State private var filterState = CollectionFilterState()
    @State private var tableSort = SongTableSort.original
    /// Stages header, filter bar, table, and native options menu across separate frames.
    @State private var stage = 0
    @State private var rows: [SongTableRowItem] = []
    @State private var hasPlayableRows = false
    @State private var hasLoadedRows = false
    @State private var lastCompletedKey: ReloadKey?
    @State private var durationCache = DurationCache()
    @State private var isFilterPopoverPresented = false
    @State private var showDownloadConfirmation = false
    @State private var pendingDownloadCount = 0
    @State private var enableKeepOnConfirm = false
    @State private var showKeepDownloadedDialog = false
    @State private var errorMessage: String?

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var activeColors: OpenfyColors {
        FavoritesThemeColors.resolve(from: colors)
    }

    @State private var downloadable = DownloadableSongs<SongRecord>()

    private var downloadableFavorites: [SongRecord] {
        downloadable(library.favorites, downloads: library.downloads) { $0 }
    }

    private var downloadState: CollectionDownloadState {
        CollectionDownloadProgress.state(
            songIds: library.favorites.map(\.id),
            downloads: library.downloads,
            progress: downloads.progress,
            songsById: library.songsById,
            isKeptDownloaded: library.keepFavoritesDownloaded
        )
    }

    private var headerMeta: String {
        var parts = [MacPageFormat.songCount(library.favorites.count, locale: locale)]
        let totalSeconds = durationCache.totalSeconds(for: library.favorites, songRevision: library.songRevision)
        let duration = DetailModel.formatCollectionDuration(totalSeconds)
        if !duration.isEmpty { parts.append(duration) }
        if library.keepFavoritesDownloaded {
            parts.append(AppearancePreferences.localized("Se mantienen descargadas en esta Mac", locale: locale))
        }
        return parts.joined(separator: " · ")
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    var body: some View {
        let active = activeColors
        let songIdSet = library.favoriteIds

        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                favoritesHeader(colors: active, songIdSet: songIdSet)

                if !library.favorites.isEmpty {
                    if stage > 0 {
                        MacCollectionFilterBar(
                            searchText: $filterState.query,
                            onlyDownloaded: $filterState.onlyDownloaded,
                            activeFilterCount: MacFilterBadgeCount.count(for: filterState),
                            countText: filterState.isFilteringOrSearching
                                ? MacPageFormat.filteredCount(
                                    rows.count,
                                    of: MacPageFormat.songCount(library.favorites.count, locale: locale),
                                    locale: locale
                                )
                                : MacPageFormat.songCount(hasLoadedRows ? rows.count : library.favorites.count, locale: locale),
                            isFilterPopoverPresented: $isFilterPopoverPresented
                        ) {
                            CollectionFilterPopover(
                                state: $filterState,
                                songs: library.favorites.map(SongFilterOptions.Song.init(record:))
                            )
                        }
                    } else {
                        Color.clear
                            .frame(height: 32)
                            .accessibilityHidden(true)
                    }
                }

                if library.favorites.isEmpty {
                    emptyFavoritesView(colors: active)
                } else if stage < 2 {
                    Color.clear
                        .frame(minHeight: 360)
                        .accessibilityHidden(true)
                } else if rows.isEmpty && !hasLoadedRows {
                    SongRowsSkeleton(count: 6, label: "Cargando canciones…")
                } else if rows.isEmpty {
                    DetailEmptyMatchesState {
                        filterState.reset()
                    }
                } else {
                    SongTable(
                        rows: rows,
                        mode: .standard,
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
        .remembersFilters($filterState, stats: .constant([:]), key: "favorites")
        .macStagedMount($stage, upTo: 3)
        .onAppear { wireKeepDownloadedEnqueuer() }
        .background {
            FavoritesRefreshDriver(
                navigation: navigation,
                library: library,
                favorites: library.favorites,
                isPageVisible: isPageVisible,
                filterState: filterState,
                tableSort: tableSort,
                onReload: { request in
                    await reloadRows(for: request)
                }
            )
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
                if enableKeepOnConfirm {
                    enableKeepOnConfirm = false
                    library.setKeepFavoritesDownloaded(true)
                } else {
                    downloads.enqueue(songIds: downloadableFavorites.map(\.id))
                }
            }
            Button("Cancelar", role: .cancel) {
                enableKeepOnConfirm = false
            }
        }
        .confirmationDialog(
            "Descarga de Favoritas",
            isPresented: $showKeepDownloadedDialog,
            titleVisibility: .visible
        ) {
            if library.keepFavoritesDownloaded {
                Button("Dejar de mantener descargadas") {
                    library.setKeepFavoritesDownloaded(false)
                }
            } else {
                Button("Mantener descargadas") {
                    requestToggleKeepDownloaded()
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            if library.keepFavoritesDownloaded {
                Text("Las canciones ya descargadas seguirán disponibles sin conexión en esta Mac.")
            } else {
                Text("Descargará automáticamente las canciones nuevas que marques como favoritas en esta Mac.")
            }
        }
        .alert("No se pudo completar", isPresented: errorBinding) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
    }

    // MARK: - Horizontal Desktop Header

    private func favoritesHeader(colors active: OpenfyColors, songIdSet: Set<String>) -> some View {
        let coverSize: CGFloat = isNarrow ? 116 : 144

        return HStack(alignment: .bottom, spacing: 20) {
            OpenfyArtwork(
                kind: .favorites,
                resolutionSize: coverSize,
                cornerRadius: active.radii.card
            )
            .frame(width: coverSize, height: coverSize)

            VStack(alignment: .leading, spacing: 8) {
                Text("Hecha por ti")
                    .appFont(.caption.weight(.semibold))
                    .foregroundStyle(active.secondaryForeground)

                Text("Tus favoritas")
                    .appFont(Theme.Typography(size: isNarrow ? 26 : 32, relativeTo: .largeTitle, emphasis: .bold))
                    .foregroundStyle(active.text)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)

                Text(verbatim: headerMeta)
                    .appFont(.footnote.monospacedDigit())
                    .foregroundStyle(active.secondaryForeground)

                favoritesActionButtons(colors: active, songIdSet: songIdSet)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func favoritesActionButtons(colors active: OpenfyColors, songIdSet: Set<String>) -> some View {
        let canPlay = !rows.isEmpty
        let downloadLabel: LocalizedStringKey = library.keepFavoritesDownloaded
            ? "Mantener descargadas"
            : "Descargar favoritas"

        return HStack(spacing: 10) {
            MacPlayingScope(songIds: songIdSet) { isPlaying in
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

            MacActionPill(
                downloadLabel,
                systemImage: library.keepFavoritesDownloaded ? "arrow.down.circle.fill" : "arrow.down.to.line"
            ) {
                handleDownloadButtonTap()
            }
            .disabled(library.favorites.isEmpty)

            if stage >= 3 {
                FavoritesHeaderMenu(
                    active: active,
                    keepFavoritesDownloaded: library.keepFavoritesDownloaded,
                    hasPlayableRows: hasPlayableRows,
                    onToggleKeepDownloaded: { requestToggleKeepDownloaded() },
                    onPlayNext: {
                        let tracks = rows.compactMap(\.track)
                        guard !tracks.isEmpty else { return }
                        recents.record(.favorites)
                        playback.userPlayNext(tracks)
                    },
                    onAddToQueue: {
                        let tracks = rows.compactMap(\.track)
                        guard !tracks.isEmpty else { return }
                        recents.record(.favorites)
                        playback.userAddToQueue(tracks)
                    }
                )
            } else {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(active.text)
                    .frame(width: 34, height: 34)
                    .openfySurface(.control, cornerRadius: 17)
                    .accessibilityHidden(true)
            }
        }
    }

    private func emptyFavoritesView(colors active: OpenfyColors) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "heart")
                .font(.system(size: 32))
                .foregroundStyle(active.secondaryForeground)
                .accessibilityHidden(true)

            Text("Aquí van las que más te gustan.")
                .openfyFont(.titleMedium)
                .foregroundStyle(active.text)
                .multilineTextAlignment(.center)

            Text("Toca el corazón de cualquier canción para guardarla aquí.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(active.secondaryForeground)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(36)
    }

    // MARK: - Data & Actions

    private func reloadRows(for request: ReloadKey) async {
        guard request != lastCompletedKey else { return }
        if let previous = lastCompletedKey, request.isListeningOnlyChange(from: previous) {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard !Task.isCancelled else { return }
            let sortNeedsStats = request.filterState.sort == .plays
                || request.filterState.sort == .minutes
                || request.tableSort.column == .plays
                || request.tableSort.column == .minutes
            if !sortNeedsStats, !rows.isEmpty {
                let stats = await library.fetchListeningStatsBySong()
                guard !Task.isCancelled else { return }
                let existingRows = rows
                let patches = await Task.detached(priority: .userInitiated) {
                    SongTableRowItem.listeningPatches(in: existingRows, stats: stats)
                }.value
                guard !Task.isCancelled else { return }
                lastCompletedKey = request
                if !patches.isEmpty {
                    // One write: each write to the state copies the whole list.
                    var next = rows
                    for (index, updated) in patches where next.indices.contains(index) {
                        next[index] = updated
                    }
                    rows = next
                }
                return
            }
        }

        let favorites = request.favorites
        let downloadsMap = library.downloads
        let currentFilter = request.filterState
        let currentSort = request.tableSort
        let stats = await library.fetchListeningStatsBySong()
        guard !Task.isCancelled else { return }

        let built = await Task.detached(priority: .userInitiated) { () -> ([SongTableRowItem], Bool) in
            let filtered = CollectionFilterEngine.apply(
                records: favorites,
                state: currentFilter,
                downloads: downloadsMap,
                stats: stats
            )
            let mapped = filtered.enumerated().map { index, record in
                SongTableRowItem(
                    record: record,
                    number: index + 1,
                    downloads: downloadsMap,
                    stats: stats[record.id],
                    genre: LibraryQuery.genres(for: record).first
                )
            }
            let sorted = SongTableSort.sort(mapped, by: currentSort)
            let playable = sorted.contains(where: { $0.track != nil })
            return (sorted, playable)
        }.value

        guard !Task.isCancelled else { return }
        lastCompletedKey = request
        rows = built.0
        hasPlayableRows = built.1
        hasLoadedRows = true
    }

    private func wireKeepDownloadedEnqueuer() {
        guard library.keepDownloadedEnqueuer == nil else { return }
        let manager = downloads
        library.keepDownloadedEnqueuer = { [weak manager] songIds in
            manager?.enqueue(songIds: songIds)
        }
    }

    private func playAll(shuffled: Bool) {
        let tracks = rows.compactMap(\.track)
        guard !tracks.isEmpty else { return }
        recents.record(.favorites)
        if shuffled {
            playback.playShuffled(tracks, context: "Tus favoritas", origin: .favorites)
        } else {
            playback.play(tracks, startAt: 0, context: "Tus favoritas", origin: .favorites)
        }
    }

    private func playRows(startingAt row: SongTableRowItem, ordered: [SongTableRowItem]) {
        let tracks = ordered.compactMap(\.track)
        guard let idx = tracks.firstIndex(where: { $0.songId == row.songId }) else { return }
        recents.record(.favorites)
        playback.play(tracks, startAt: idx, context: "Tus favoritas", origin: .favorites)
    }

    private func toggleFavorites(_ items: [SongTableRowItem]) {
        do {
            for item in items {
                try library.toggleFavorite(id: item.songId)
            }
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func handleDownloadButtonTap() {
        switch downloadState {
        case .downloaded, .keptDownloaded, .queued, .downloading:
            showKeepDownloadedDialog = true
        case .idle:
            let pending = downloadableFavorites
            guard !pending.isEmpty else {
                showKeepDownloadedDialog = true
                return
            }
            if pending.count > 10 {
                pendingDownloadCount = pending.count
                enableKeepOnConfirm = false
                showDownloadConfirmation = true
            } else {
                downloads.enqueue(songIds: pending.map(\.id))
            }
        }
    }

    private func requestToggleKeepDownloaded() {
        wireKeepDownloadedEnqueuer()
        if library.keepFavoritesDownloaded {
            library.setKeepFavoritesDownloaded(false)
            return
        }
        let pendingCount = downloadableFavorites.count
        if pendingCount > 10 {
            pendingDownloadCount = pendingCount
            enableKeepOnConfirm = true
            showDownloadConfirmation = true
        } else {
            library.setKeepFavoritesDownloaded(true)
        }
    }
}

private struct FavoritesHeaderMenu: View {
    let active: OpenfyColors
    let keepFavoritesDownloaded: Bool
    let hasPlayableRows: Bool
    let onToggleKeepDownloaded: () -> Void
    let onPlayNext: () -> Void
    let onAddToQueue: () -> Void

    var body: some View {
        Menu {
            MacOnDemandMenu {
                Button(action: onToggleKeepDownloaded) {
                    Label(
                        keepFavoritesDownloaded
                            ? LocalizedStringKey("Dejar de mantener descargadas")
                            : LocalizedStringKey("Mantener descargadas"),
                        systemImage: keepFavoritesDownloaded ? "arrow.down.circle.fill" : "arrow.down.circle"
                    )
                }

                if hasPlayableRows {
                    Divider()
                    Button(action: onPlayNext) {
                        Label("Reproducir a continuación", systemImage: "text.insert")
                    }

                    Button(action: onAddToQueue) {
                        Label("Añadir a la cola", systemImage: "text.append")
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
        .accessibilityLabel(Text("Opciones de la colección"))
    }
}

private struct FavoritesRefreshDriver: View {
    let navigation: MacNavigation?
    let library: LibraryRepository
    let favorites: [SongRecord]
    let isPageVisible: Bool
    let filterState: CollectionFilterState
    let tableSort: SongTableSort
    let onReload: @MainActor (FavoritesPage.ReloadKey) async -> Void

    private var activeReloadKey: FavoritesPage.ReloadKey? {
        guard isPageVisible, !(navigation?.expanded ?? false) else { return nil }
        return FavoritesPage.ReloadKey(
            songRevision: library.songRevision,
            favorites: favorites,
            downloadRevision: library.downloadRevision,
            listeningRevision: library.listeningRevision,
            filterState: filterState,
            tableSort: tableSort
        )
    }

    var body: some View {
        let request = activeReloadKey
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: request) {
                guard let request else { return }
                await onReload(request)
            }
    }
}

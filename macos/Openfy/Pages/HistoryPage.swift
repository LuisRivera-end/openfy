import GRDB
import SwiftUI

/// Listening history page ("Historial") reached from the sidebar inside the Library stack.
struct HistoryPage: View {
    private struct ReloadKey: Equatable {
        let revision: Int
        let songRevision: UInt64
        let downloadRevision: UInt64
        let filterState: CollectionFilterState
        let tableSort: SongTableSort
    }

    let navigation: MacNavigation

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.macPageVisible) private var isPageVisible
    @Environment(\.locale) private var locale

    @State private var rawSongs: [SongRecord] = []
    @State private var rows: [SongTableRowItem] = []
    @State private var filterState = CollectionFilterState()
    @State private var filterStats: [String: SongListeningStats] = [:]
    @State private var tableSort = SongTableSort.original
    @State private var isFilterPopoverPresented = false
    @State private var hasLoaded = false
    @State private var lastCompletedKey: ReloadKey?
    @State private var errorMessage: String?

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var activeReloadKey: ReloadKey? {
        guard isPageVisible, !navigation.expanded else { return nil }
        return ReloadKey(
            revision: library.listeningRevision,
            songRevision: library.songRevision,
            downloadRevision: library.downloadRevision,
            filterState: filterState,
            tableSort: tableSort
        )
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(
                    eyebrow: AppearancePreferences.localized("Tu historial de escucha", locale: locale),
                    title: AppearancePreferences.localized("Historial", locale: locale),
                    // The blank line keeps the rows still when the count arrives.
                    subtitle: rawSongs.isEmpty
                        ? (hasLoaded ? nil : " ")
                        : MacPageFormat.songCount(rawSongs.count, locale: locale)
                ) {
                    HStack(spacing: 8) {
                        MacActionPill("Reproducir", systemImage: "play.fill", style: .primary) {
                            playAll(shuffled: false)
                        }
                        .disabled(rows.isEmpty)

                        MacActionPill("Aleatorio", systemImage: "shuffle") {
                            playAll(shuffled: true)
                        }
                        .disabled(rows.isEmpty)
                    }
                }

                if !rawSongs.isEmpty {
                    MacCollectionFilterBar(
                        searchText: $filterState.query,
                        onlyDownloaded: $filterState.onlyDownloaded,
                        activeFilterCount: MacFilterBadgeCount.count(for: filterState),
                        countText: filterState.isFilteringOrSearching
                            ? MacPageFormat.filteredCount(
                                rows.count,
                                of: MacPageFormat.songCount(rawSongs.count, locale: locale),
                                locale: locale
                            )
                            : MacPageFormat.songCount(rows.count, locale: locale),
                        isFilterPopoverPresented: $isFilterPopoverPresented
                    ) {
                        CollectionFilterPopover(
                            state: $filterState,
                            songs: rawSongs.map(SongFilterOptions.Song.init(record:))
                        )
                    }
                }

                if !hasLoaded {
                    SongTablePlaceholder(reservesFilters: rawSongs.isEmpty, label: "Cargando historial…")
                } else if rawSongs.isEmpty {
                    emptyHistoryView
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
        .remembersFilters($filterState, stats: $filterStats, key: "history")
        .task(id: activeReloadKey) {
            guard let request = activeReloadKey else { return }
            await reloadHistory(for: request)
        }
        .alert("No se pudo completar", isPresented: errorBinding) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
    }

    private var emptyHistoryView: some View {
        VStack(spacing: 10) {
            Image(systemName: "clock")
                .font(.system(size: 32))
                .foregroundStyle(colors.secondaryForeground)
                .accessibilityHidden(true)

            Text("Aún no hay historial")
                .openfyFont(.titleMedium)
                .foregroundStyle(colors.text)

            Text("Las canciones que escuches aparecerán aquí ordenadas por la última reproducción.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            MacActionPill("Buscar música", systemImage: "magnifyingglass", style: .primary) {
                navigation.focusSearch()
            }
            .padding(.top, 4)
        }
        .padding(36)
        .frame(maxWidth: .infinity)
    }

    private func reloadHistory(for request: ReloadKey) async {
        guard request != lastCompletedKey else { return }
        let database = library.database
        let downloads = library.downloads
        let currentFilter = filterState
        let currentSort = tableSort
        let stats = await library.fetchListeningStatsBySong()
        guard !Task.isCancelled else { return }

        let result = await Task.detached(priority: .userInitiated) { () -> ([SongRecord], [SongTableRowItem]) in
            let fetched: [SongRecord] = (try? database.writer.read { db in
                try SongRecord.fetchAll(
                    db,
                    sql: """
                    SELECT s.*
                    FROM songs s
                    INNER JOIN (
                        SELECT songId, MAX(lastPlayedAt) AS latestPlayedAt
                        FROM listening
                        GROUP BY songId
                    ) l ON l.songId = s.id
                    ORDER BY l.latestPlayedAt DESC, s.id ASC
                    LIMIT 200
                    """
                )
            }) ?? []

            let filtered = CollectionFilterEngine.apply(
                records: fetched,
                state: currentFilter,
                downloads: downloads,
                stats: stats
            )
            let built = filtered.enumerated().map { index, record in
                SongTableRowItem(
                    record: record,
                    number: index + 1,
                    downloads: downloads,
                    stats: stats[record.id],
                    genre: LibraryQuery.genres(for: record).first
                )
            }
            return (fetched, SongTableSort.sort(built, by: currentSort))
        }.value

        guard !Task.isCancelled else { return }
        lastCompletedKey = request
        filterStats = stats
        rawSongs = result.0
        rows = result.1
        hasLoaded = true
    }

    private func playAll(shuffled: Bool) {
        let tracks = rows.compactMap(\.track)
        guard !tracks.isEmpty else { return }
        if shuffled {
            playback.playShuffled(tracks, context: "Historial")
        } else {
            playback.play(tracks, startAt: 0, context: "Historial")
        }
    }

    private func playRows(startingAt row: SongTableRowItem, ordered: [SongTableRowItem]) {
        let tracks = ordered.compactMap(\.track)
        guard let idx = tracks.firstIndex(where: { $0.songId == row.songId }) else { return }
        playback.play(tracks, startAt: idx, context: "Historial")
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
}

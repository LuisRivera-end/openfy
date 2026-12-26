import SwiftUI

/// Dispatcher owning the `DetailModel` for remote Album and Artist routes on macOS.
struct DetailPage: View {
    let navigation: MacNavigation
    @StateObject private var model: DetailModel

    @MainActor
    init(
        model: @autoclosure @escaping @MainActor () -> DetailModel,
        navigation: MacNavigation
    ) {
        self.navigation = navigation
        _model = StateObject(wrappedValue: model())
    }

    var body: some View {
        switch model.target {
        case .album:
            MacAlbumPage(model: model, navigation: navigation)
        case .artist:
            MacArtistPage(model: model, navigation: navigation)
        }
    }
}

// MARK: - F038: Artist "Todas las canciones" Stack Subpage

struct ArtistAllSongsPage: View {
    let artistId: String
    let artistName: String
    let navigation: MacNavigation
    @StateObject private var model: DetailModel

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.macPageVisible) private var isPageVisible

    @State private var filterState = CollectionFilterState()
    @State private var filterStats: [String: SongListeningStats] = [:]
    @State private var tableSort = SongTableSort.original
    @State private var isFilterPopoverPresented = false
    @State private var errorMessage: String?

    @MainActor
    init(
        artistId: String,
        artistName: String,
        catalog: Catalog,
        navigation: MacNavigation
    ) {
        self.artistId = artistId
        self.artistName = artistName
        self.navigation = navigation
        _model = StateObject(wrappedValue: DetailModel(target: .artist(id: artistId, name: artistName), catalog: catalog))
    }

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var filteredSongs: [YouTubeSong] {
        CollectionFilterEngine.apply(
            songs: model.songs,
            state: filterState,
            downloads: library.downloads,
            songsById: library.songsById,
            stats: filterStats
        )
    }

    private var tableRows: [SongTableRowItem] {
        let mapped = filteredSongs.enumerated().map { idx, song in
            let songId = SongRecord.youtubeId(song.videoId)
            return SongTableRowItem(
                song: song,
                number: idx + 1,
                library: library.songsById,
                downloads: library.downloads,
                favoriteIds: library.favoriteIds,
                stats: filterStats[songId]
            )
        }
        return SongTableSort.sort(mapped, by: tableSort)
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(
                    eyebrow: artistName,
                    title: "Todas las canciones",
                    subtitle: model.songs.isEmpty ? nil : songCountText(model.songs.count)
                ) {
                    HStack(spacing: 8) {
                        MacActionPill("Reproducir", systemImage: "play.fill", style: .primary) {
                            playAll(shuffled: false)
                        }
                        .disabled(tableRows.isEmpty)

                        MacActionPill("Aleatorio", systemImage: "shuffle") {
                            playAll(shuffled: true)
                        }
                        .disabled(tableRows.isEmpty)
                    }
                }

                if model.isLoading && !model.hasLoaded {
                    SongRowsSkeleton(count: 8, label: "Cargando canciones…")
                } else if let error = model.errorMessage, !model.hasLoaded {
                    DetailErrorState(message: error) {
                        Task { await model.load() }
                    }
                } else if model.songs.isEmpty {
                    Text("Aún no hay canciones")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.secondaryForeground)
                        .frame(maxWidth: .infinity)
                        .padding(32)
                } else {
                    MacCollectionFilterBar(
                        searchText: $filterState.query,
                        onlyDownloaded: $filterState.onlyDownloaded,
                        activeFilterCount: MacFilterBadgeCount.count(for: filterState),
                        countText: songCountText(tableRows.count),
                        isFilterPopoverPresented: $isFilterPopoverPresented
                    ) {
                        CollectionFilterPopover(
                            state: $filterState,
                            songs: model.songs.map {
                                SongFilterOptions.Song(song: $0, record: library.songsById[SongRecord.youtubeId($0.videoId)])
                            }
                        )
                    }

                    if tableRows.isEmpty {
                        DetailEmptyMatchesState { filterState.reset() }
                    } else {
                        SongTable(
                            rows: tableRows,
                            mode: .standard,
                            sort: tableSort,
                            onSortChange: { column in tableSort.toggle(column) },
                            onPlay: { row, ordered in playRows(startingAt: row, ordered: ordered) },
                            onToggleFavorite: { items in toggleFavorites(items) },
                            onError: { errorMessage = $0 }
                        )
                    }

                    if model.hasMoreSongs {
                        HStack {
                            Spacer()
                            MacActionPill(
                                model.isLoadingMoreSongs ? "Cargando…" : "Ver más canciones",
                                systemImage: "plus.circle"
                            ) {
                                Task { await model.loadMoreArtistSongs() }
                            }
                            .disabled(model.isLoadingMoreSongs)
                            Spacer()
                        }
                    }
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, isNarrow ? ShellMetrics.pageTopPaddingCompact : ShellMetrics.pageTopPaddingWide)
            .padding(.bottom, bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            if !model.hasLoaded && !model.isLoading {
                await model.load()
                if model.hasMoreSongs {
                    await model.loadMoreArtistSongs()
                }
            }
        }
        .task(id: isPageVisible ? library.listeningRevision : -1) {
            guard isPageVisible else { return }
            filterStats = await library.fetchListeningStatsBySong()
        }
        .alert("No se pudo completar", isPresented: errorBinding) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var recentContext: RecentContext {
        RecentContext(kind: .artist, id: artistId, title: model.title, subtitle: "Artista", artwork: model.artwork)
    }

    private func playAll(shuffled: Bool) {
        let tracks = tableRows.compactMap(\.track)
        guard !tracks.isEmpty else { return }
        recents.record(recentContext)
        if shuffled {
            playback.playShuffled(tracks, context: model.title, origin: recentContext)
        } else {
            playback.play(tracks, startAt: 0, context: model.title, origin: recentContext)
        }
    }

    private func playRows(startingAt row: SongTableRowItem, ordered: [SongTableRowItem]) {
        let tracks = ordered.compactMap(\.track)
        guard let idx = tracks.firstIndex(where: { $0.songId == row.songId }) else { return }
        recents.record(recentContext)
        playback.play(tracks, startAt: idx, context: model.title, origin: recentContext)
    }

    private func toggleFavorites(_ items: [SongTableRowItem]) {
        let allFavorites = !items.isEmpty && items.allSatisfy { library.favoriteIds.contains($0.songId) }
        do {
            for item in items {
                let isFav = library.favoriteIds.contains(item.songId)
                if allFavorites == isFav {
                    switch item.actionTarget {
                    case let .youtube(song): try library.toggleFavorite(song)
                    case let .record(record): try library.toggleFavorite(id: record.id)
                    }
                }
            }
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }
}

// MARK: - F038: Artist "Discografía" Stack Subpage

struct ArtistDiscographyPage: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all, albums, singles
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "Todo"
            case .albums: return "Álbumes"
            case .singles: return "Singles y EPs"
            }
        }
    }

    let artistId: String
    let artistName: String
    let catalog: Catalog
    let navigation: MacNavigation

    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset

    @State private var selectedFilter: Filter = .all
    @State private var albums: [YouTubeAlbum] = []
    @State private var singles: [YouTubeAlbum] = []
    @State private var albumsCursor: String?
    @State private var singlesCursor: String?
    @State private var canExpandAlbums = false
    @State private var canExpandSingles = false
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var hasLoaded = false
    @State private var errorMessage: String?

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: isNarrow ? 148 : 164, maximum: 210), spacing: 18, alignment: .top)]
    }

    private var displayedReleases: [YouTubeAlbum] {
        switch selectedFilter {
        case .all:
            let combined = SearchCatalogLogic.deduplicateAlbums(albums + singles)
            return combined.sorted { ($0.year ?? Int.min) > ($1.year ?? Int.min) }
        case .albums:
            return albums
        case .singles:
            return singles
        }
    }

    private var canLoadMore: Bool {
        switch selectedFilter {
        case .all: return canExpandAlbums || albumsCursor != nil || canExpandSingles || singlesCursor != nil
        case .albums: return canExpandAlbums || albumsCursor != nil
        case .singles: return canExpandSingles || singlesCursor != nil
        }
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(
                    eyebrow: artistName,
                    title: "Discografía"
                )

                HStack(spacing: 6) {
                    ForEach(Filter.allCases) { filter in
                        let selected = selectedFilter == filter
                        let radius: CGFloat = colors.style == .minimal ? 8 : 999
                        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                        Button {
                            selectedFilter = filter
                        } label: {
                            Text(LocalizedStringKey(filter.title))
                                .appFont(.footnote.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? (colors.style == .clay ? colors.accentText : colors.onAccent) : colors.text)
                                .padding(.horizontal, 14)
                                .frame(height: 30)
                                .background {
                                    if selected {
                                        if colors.style == .clay {
                                            Color.clear.openfySurface(.well, cornerRadius: radius)
                                        } else {
                                            shape.fill(colors.accent)
                                        }
                                    } else {
                                        Color.clear.openfySurface(.control, cornerRadius: radius)
                                    }
                                }
                                .contentShape(shape)
                        }
                        .buttonStyle(OpenfyPressButtonStyle())
                        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    }
                    Spacer()
                }

                if isLoading && !hasLoaded {
                    CardGridSkeleton(columns: gridColumns, spacing: 18, label: "Cargando discografía…")
                } else if let errorMessage, !hasLoaded {
                    DetailErrorState(message: errorMessage) {
                        Task { await loadInitial() }
                    }
                } else if displayedReleases.isEmpty {
                    Text("No hay lanzamientos disponibles.")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.secondaryForeground)
                        .frame(maxWidth: .infinity)
                        .padding(32)
                } else {
                    LazyVGrid(columns: gridColumns, spacing: 22) {
                        ForEach(displayedReleases) { release in
                            OpenfyCard(
                                artwork: .remote(release.artwork),
                                title: release.title,
                                subtitle: release.year.map(String.init),
                                isCircular: false,
                                width: nil
                            ) {
                                navigation.open(.detail(.album(id: release.id, title: release.title)))
                            }
                            .accessibilityHint("Abre el lanzamiento")
                        }
                    }

                    if canLoadMore {
                        HStack {
                            Spacer()
                            MacActionPill(
                                isLoadingMore ? "Cargando…" : "Cargar más",
                                systemImage: "plus.circle"
                            ) {
                                Task { await loadMore() }
                            }
                            .disabled(isLoadingMore)
                            Spacer()
                        }
                    }
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, isNarrow ? ShellMetrics.pageTopPaddingCompact : ShellMetrics.pageTopPaddingWide)
            .padding(.bottom, bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            if !hasLoaded && !isLoading {
                await loadInitial()
            }
        }
    }

    private func loadInitial() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let profile = try await catalog.artist(artistId)
            guard !Task.isCancelled else { return }
            let separated = DetailModel.separateReleases(albums: profile.albums, singles: profile.singles)
            albums = separated.albums
            singles = separated.singles
            canExpandAlbums = profile.expandable?.albums == true
            canExpandSingles = profile.expandable?.singles == true
            hasLoaded = true
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = catalogMessage(error)
        }
    }

    private func loadMore() async {
        guard !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            if (selectedFilter == .all || selectedFilter == .albums), (canExpandAlbums || albumsCursor != nil) {
                let page = try await catalog.artistReleases(artistId, kind: "albums", cursor: albumsCursor)
                guard !Task.isCancelled else { return }
                albums = SearchCatalogLogic.deduplicateAlbums(albums + page.albums)
                albumsCursor = page.nextCursor
                canExpandAlbums = false
            }
            if (selectedFilter == .all || selectedFilter == .singles), (canExpandSingles || singlesCursor != nil) {
                let page = try await catalog.artistReleases(artistId, kind: "singles", cursor: singlesCursor)
                guard !Task.isCancelled else { return }
                let existingAlbumIds = Set(albums.map(\.id))
                singles = SearchCatalogLogic.deduplicateAlbums(singles + page.albums)
                    .filter { !existingAlbumIds.contains($0.id) }
                singlesCursor = page.nextCursor
                canExpandSingles = false
            }
        } catch {
            // Keep existing releases visible; user can retry via "Cargar más".
        }
    }
}

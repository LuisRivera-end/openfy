import SwiftUI

/// macOS Library page with Songs (`SongTable`), Albums, Artists, and Playlists sections,
/// `FilterPopover`, inline "Solo descargadas" toggle, and off-main-thread `LibraryQuery`.
struct LibraryPage: View {
    enum SectionKind: String, CaseIterable, Identifiable, Sendable {
        case songs, albums, artists, playlists

        var id: String { rawValue }

        var title: String {
            switch self {
            case .songs: return "Canciones"
            case .albums: return "Álbumes"
            case .artists: return "Artistas"
            case .playlists: return "Playlists"
            }
        }
    }

    fileprivate struct Query: Equatable, Sendable {
        let section: SectionKind
        let search: String
        let filters: LibraryFilters
        let sort: CollectionSortOrder
        let songs: UInt64
        let downloads: UInt64
        let playlists: [PlaylistRecord]
        let savedAlbums: UInt64
        let listening: Int

        func isListeningOnlyChange(from previous: Query) -> Bool {
            section == previous.section
                && search == previous.search
                && filters == previous.filters
                && sort == previous.sort
                && songs == previous.songs
                && downloads == previous.downloads
                && playlists == previous.playlists
                && savedAlbums == previous.savedAlbums
                && listening != previous.listening
        }
    }

    let navigation: MacNavigation

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.macOpenImportFiles) private var openImportFiles
    @Environment(\.macPageVisible) private var isPageVisible
    @Environment(\.locale) private var locale

    @State private var selectedSection: SectionKind = .songs
    @State private var searchQuery = ""
    @State private var filters: LibraryFilters = LibraryFilters.load()
    @State private var collectionSortOrder: CollectionSortOrder = .alphabetical
    /// Mounts header, filter bar, and table across separate frames while reserving heights.
    @State private var stage = 0
    @State private var songRows: [SongTableRowItem] = []
    /// The section whose content is ready. Before that an empty list means nothing yet.
    @State private var loadedSection: SectionKind?
    @State private var lastCompletedQuery: Query?
    @State private var filteredSongs: [SongRecord] = []
    @State private var albumGroups: [LocalCollectionGroup] = []
    @State private var artistGroups: [LocalCollectionGroup] = []
    @State private var visiblePlaylists: [PlaylistRecord] = []
    @State private var isFilterPopoverPresented = false
    @State private var showNewPlaylistAlert = false
    @State private var newPlaylistName = ""
    @State private var errorMessage: String?

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var hasSearchOrFilters: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || filters.hasActiveFilters
    }

    private var filterableSongs: [SongFilterOptions.Song] {
        guard selectedSection == .playlists else {
            return library.songs.map(SongFilterOptions.Song.init(record:))
        }
        let ids = Set(library.playlists.flatMap { MacPlaylistCache.entryIds(for: $0) })
        return ids.compactMap { library.songsById[$0] }.map(SongFilterOptions.Song.init(record:))
    }

    private var hasContent: Bool {
        switch selectedSection {
        case .songs: return !songRows.isEmpty
        case .albums: return !albumGroups.isEmpty
        case .artists: return !artistGroups.isEmpty
        case .playlists: return !visiblePlaylists.isEmpty
        }
    }

    private var tableSort: SongTableSort {
        let column: SongTableColumn? = {
            switch filters.sortOrder {
            case .original, .date: return nil
            case .title: return .title
            case .artist: return .artist
            case .album: return .album
            case .duration: return .duration
            case .plays: return .plays
            case .minutes: return .minutes
            }
        }()
        return SongTableSort(column: column, descending: filters.descending)
    }

    private var countText: String {
        guard loadedSection == selectedSection || hasContent else { return "" }
        switch selectedSection {
        case .songs:
            return hasSearchOrFilters
                ? MacPageFormat.filteredCount(
                    filteredSongs.count,
                    of: MacPageFormat.songCount(library.songs.count, locale: locale),
                    locale: locale
                )
                : MacPageFormat.songCount(filteredSongs.count, locale: locale)
        case .albums:
            return MacPageFormat.albumCount(albumGroups.count, locale: locale)
        case .artists:
            return MacPageFormat.artistCount(artistGroups.count, locale: locale)
        case .playlists:
            return MacPageFormat.playlistCount(visiblePlaylists.count, locale: locale)
        }
    }

    private var onlyDownloadedBinding: Binding<Bool> {
        Binding(
            get: { filters.onlyDownloaded },
            set: { newValue in
                filters.onlyDownloaded = newValue
                filters.save()
            }
        )
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(
                    eyebrow: AppearancePreferences.localized("Todo lo que te gusta, aquí", locale: locale),
                    title: AppearancePreferences.localized("Tu biblioteca", locale: locale)
                ) {
                    headerActions
                }

                LibrarySectionTabsBar(selectedSection: $selectedSection)

                if stage > 0 {
                    MacCollectionFilterBar(
                        searchText: $searchQuery,
                        placeholder: "Buscar en tu biblioteca",
                        onlyDownloaded: onlyDownloadedBinding,
                        activeFilterCount: MacFilterBadgeCount.count(for: filters),
                        countText: countText,
                        isFilterPopoverPresented: $isFilterPopoverPresented
                    ) {
                        LibraryFilterPopover(
                            filters: $filters,
                            collectionSort: selectedSection == .songs ? nil : $collectionSortOrder,
                            songs: filterableSongs
                        )
                    }
                } else {
                    Color.clear
                        .frame(height: 32)
                        .accessibilityHidden(true)
                }

                if stage > 1 {
                    activeSectionContent
                } else if selectedSection == .songs, !library.songs.isEmpty {
                    SongTablePlaceholder(count: library.songs.count)
                } else {
                    Color.clear
                        .frame(minHeight: 360)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, isNarrow ? ShellMetrics.pageTopPaddingCompact : ShellMetrics.pageTopPaddingWide)
            .padding(.bottom, bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .macStagedMount($stage, upTo: 2)
        .background {
            LibraryRefreshDriver(
                navigation: navigation,
                library: library,
                isPageVisible: isPageVisible,
                selectedSection: selectedSection,
                searchQuery: searchQuery,
                filters: filters,
                collectionSortOrder: collectionSortOrder,
                playlists: selectedSection == .playlists ? library.playlists : [],
                onRefresh: { request in
                    await refresh(request)
                }
            )
        }
        .alert("Crear playlist", isPresented: $showNewPlaylistAlert) {
            TextField("Nombre", text: $newPlaylistName)
            Button("Guardar") { createPlaylist() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Escribe un nombre para tu nueva playlist.")
        }
        .alert("No se pudo completar", isPresented: errorBinding) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
    }

    // MARK: - Header & Section Tabs

    private var headerActions: some View {
        let playable = !filteredSongs.isEmpty
        return HStack(spacing: 8) {
            MacActionPill("Reproducir", systemImage: "play.fill", style: .primary) {
                playAll(shuffled: false)
            }
            .disabled(!playable)

            MacActionPill("Aleatorio", systemImage: "shuffle") {
                playAll(shuffled: true)
            }
            .disabled(!playable)

            MacActionPill("Crear playlist", systemImage: "plus") {
                newPlaylistName = ""
                showNewPlaylistAlert = true
            }
        }
    }

    // MARK: - Section Content

    @ViewBuilder
    private var activeSectionContent: some View {
        if loadedSection != selectedSection && !hasContent {
            if selectedSection == .songs {
                SongTablePlaceholder(count: library.songs.isEmpty ? nil : library.songs.count)
            } else {
                SongRowsSkeleton(count: 6, label: "Cargando canciones…")
            }
        } else {
            switch selectedSection {
            case .songs:
                songsSection
            case .albums:
                collectionsGrid(groups: albumGroups)
            case .artists:
                collectionsGrid(groups: artistGroups)
            case .playlists:
                playlistsSection
            }
        }
    }

    @ViewBuilder
    private var songsSection: some View {
        if library.songs.isEmpty && !hasSearchOrFilters {
            emptyLibraryView
        } else if songRows.isEmpty {
            noFilterMatchesView
        } else {
            SongTable(
                rows: songRows,
                mode: .standard,
                sort: tableSort,
                onSortChange: { column in handleColumnSort(column) },
                onPlay: { row, ordered in playSongs(startingAt: row, ordered: ordered) },
                onToggleFavorite: { items in toggleFavorites(items) },
                onError: { errorMessage = $0 }
            )
        }
    }

    @ViewBuilder
    private func collectionsGrid(groups: [LocalCollectionGroup]) -> some View {
        if groups.isEmpty {
            if hasSearchOrFilters { noFilterMatchesView } else { emptyLibraryView }
        } else {
            let columns = [GridItem(.adaptive(minimum: isNarrow ? 148 : 164, maximum: 210), spacing: 18, alignment: .top)]
            LazyVGrid(columns: columns, spacing: 22) {
                ForEach(groups) { group in
                    OpenfyCard(
                        artwork: .remote(group.artwork),
                        title: group.name,
                        subtitle: collectionSubtitle(for: group),
                        isCircular: group.kind == .artist,
                        width: nil
                    ) {
                        openGroup(group)
                    }
                    .accessibilityHint(
                        group.kind == .album ? Text("Abre el álbum") : Text("Abre las canciones del artista")
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var playlistsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                OpenfyTile(
                    artwork: .favorites,
                    title: AppearancePreferences.localized("Tus favoritas", locale: locale),
                    subtitle: MacPageFormat.songCount(library.favorites.count, locale: locale)
                ) {
                    navigation.select(.favorites)
                }

                OpenfyTile(
                    artwork: .symbol("headphones"),
                    title: AppearancePreferences.localized("Más reproducidas", locale: locale),
                    subtitle: AppearancePreferences.localized("Tu historial de escucha", locale: locale)
                ) {
                    navigation.select(.mostPlayed)
                }
            }

            if visiblePlaylists.isEmpty && hasSearchOrFilters {
                noFilterMatchesView
            } else if library.playlists.isEmpty {
                LibraryEmptyPlaylistsView {
                    newPlaylistName = ""
                    showNewPlaylistAlert = true
                }
            } else {
                let columns = [GridItem(.adaptive(minimum: isNarrow ? 148 : 164, maximum: 210), spacing: 18, alignment: .top)]
                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(visiblePlaylists) { playlist in
                        OpenfyCard(
                            artwork: playlistArtwork(playlist),
                            title: playlist.name,
                            subtitle: "\(AppearancePreferences.localized("Playlist", locale: locale)) · \(MacPageFormat.songCount(MacPlaylistCache.entryIds(for: playlist).count, locale: locale))",
                            isCircular: false,
                            width: nil
                        ) {
                            navigation.select(.playlist(playlist.id))
                        }
                        .accessibilityIdentifier("openfy.library.playlist.\(playlist.id)")
                    }
                }
            }
        }
    }

    private var emptyLibraryView: some View {
        LibraryEmptyView(onImport: openImportFiles)
    }

    private var noFilterMatchesView: some View {
        LibraryNoFilterMatchesView {
            searchQuery = ""
            let reset = LibraryFilters.default
            filters = reset
            reset.save()
        }
    }

    // MARK: - Data Pipeline (Off-Main-Thread)

    private func refresh(_ request: Query) async {
        guard request != lastCompletedQuery else { return }
        if let previous = lastCompletedQuery, request.isListeningOnlyChange(from: previous) {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard !Task.isCancelled else { return }
            if request.section == .songs,
               request.filters.sortOrder != .plays,
               request.filters.sortOrder != .minutes,
               !songRows.isEmpty {
                let stats = await library.fetchListeningStatsBySong()
                guard !Task.isCancelled else { return }
                let existingRows = songRows
                let patches = await Task.detached(priority: .userInitiated) {
                    SongTableRowItem.listeningPatches(in: existingRows, stats: stats)
                }.value
                guard !Task.isCancelled else { return }
                lastCompletedQuery = request
                if !patches.isEmpty {
                    // One write: each write to the state copies the whole list.
                    var next = songRows
                    for (index, updated) in patches where next.indices.contains(index) {
                        next[index] = updated
                    }
                    songRows = next
                }
                return
            }
        }

        let songs = library.songs
        let savedAlbums = request.section == .albums ? library.savedAlbums : []
        let byID = library.songsById
        let downloads = library.downloads
        let stats = request.section == .songs ? await library.fetchListeningStatsBySong() : [:]
        guard !Task.isCancelled else { return }

        let result = await Task.detached(priority: .userInitiated) { () -> ([SongRecord], [SongTableRowItem], [LocalCollectionGroup], [PlaylistRecord]) in
            if request.section == .playlists {
                let eligible: Set<String>? = request.filters.hasActiveFilters
                    ? Set(LibraryQuery.filterAndSort(
                        songs: Array(byID.values), filters: request.filters, downloads: downloads
                    ).map(\.id))
                    : nil
                let lists = LibraryPlaylistQuery.select(
                    request.playlists, search: request.search, eligibleSongIDs: eligible, sort: request.sort
                )
                return ([], [], [], lists)
            }

            let filtered = LibraryQuery.filterAndSort(
                songs: songs,
                searchQuery: request.search,
                filters: request.filters,
                downloads: downloads,
                listeningStats: stats
            )

            if request.section == .albums {
                let visibleSaved = savedAlbums.filter { album in
                    !LibraryQuery.filterAndSort(
                        songs: SavedAlbums.items(album, library: byID),
                        searchQuery: request.search,
                        filters: request.filters,
                        downloads: downloads
                    ).isEmpty
                }
                return (filtered, [], LibraryQuery.albumGroups(from: filtered, saved: visibleSaved, sort: request.sort), [])
            }

            if request.section == .artists {
                return (filtered, [], LibraryQuery.artistGroups(from: filtered, sort: request.sort), [])
            }

            let rows = filtered.enumerated().map { index, record in
                let genres = LibraryQuery.genres(for: record)
                return SongTableRowItem(
                    record: record,
                    number: index + 1,
                    downloads: downloads,
                    stats: stats[record.id],
                    genre: genres.first
                )
            }
            return (filtered, rows, [], [])
        }.value

        guard !Task.isCancelled else { return }
        lastCompletedQuery = request
        filteredSongs = result.0
        loadedSection = request.section
        switch request.section {
        case .songs: songRows = result.1
        case .albums: albumGroups = result.2
        case .artists: artistGroups = result.2
        case .playlists: visiblePlaylists = result.3
        }
    }

    // MARK: - Actions

    private func handleColumnSort(_ column: SongTableColumn) {
        let mappedOrder: LibrarySortOrder? = {
            switch column {
            case .number: return .original
            case .title: return .title
            case .artist: return .artist
            case .album: return .album
            case .duration: return .duration
            case .plays: return .plays
            case .minutes: return .minutes
            case .genre, .favorite, .more: return nil
            }
        }()
        guard let mappedOrder else { return }
        if filters.sortOrder == mappedOrder {
            filters.descending.toggle()
        } else {
            filters.sortOrder = mappedOrder
            filters.descending = (mappedOrder == .plays || mappedOrder == .minutes)
        }
        filters.save()
    }

    private func openGroup(_ group: LocalCollectionGroup) {
        if let albumId = group.albumId {
            navigation.open(.detail(.album(id: albumId, title: group.name)))
        } else if group.kind == .album {
            navigation.open(.localAlbum(artist: group.artist ?? "", title: group.name))
        } else {
            navigation.open(.localArtist(group.name))
        }
    }

    private func collectionSubtitle(for group: LocalCollectionGroup) -> String {
        let prefix = group.kind == .album
            ? (group.artist ?? AppearancePreferences.localized("Álbum", locale: locale))
            : AppearancePreferences.localized("Artista", locale: locale)
        return "\(prefix) · \(MacPageFormat.songCount(group.count, locale: locale))"
    }

    private func playlistArtwork(_ playlist: PlaylistRecord) -> OpenfyArtworkKind {
        let covers = MacPlaylistCache.mosaicCovers(
            for: playlist,
            songsById: library.songsById,
            songRevision: library.songRevision
        )
        return covers.isEmpty ? .symbol("music.note.list") : .mosaic(covers)
    }

    private func playAll(shuffled: Bool) {
        let tracks = filteredSongs.compactMap(\.track)
        guard !tracks.isEmpty else { return }
        if shuffled {
            playback.playShuffled(tracks, context: "Tu biblioteca")
        } else {
            playback.play(tracks, startAt: 0, context: "Tu biblioteca")
        }
    }

    private func playSongs(startingAt row: SongTableRowItem, ordered: [SongTableRowItem]) {
        let tracks = ordered.compactMap(\.track)
        guard let index = tracks.firstIndex(where: { $0.songId == row.songId }) else { return }
        playback.play(tracks, startAt: index, context: "Tu biblioteca")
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

    private func createPlaylist() {
        let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = AppearancePreferences.localized("Escribe un nombre para la playlist.", locale: locale)
            return
        }
        do {
            let created = try library.createPlaylist(name: trimmed)
            navigation.select(.playlist(created.id))
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }
}

/// Isolates theme observation for the section tabs bar so theme changes never invalidate `LibraryPage.body`.
private struct LibrarySectionTabsBar: View {
    @Binding var selectedSection: LibraryPage.SectionKind

    @Environment(\.openfyColors) private var colors

    var body: some View {
        HStack(spacing: 6) {
            ForEach(LibraryPage.SectionKind.allCases) { section in
                let selected = selectedSection == section
                let radius: CGFloat = colors.style == .minimal ? 8 : 999
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                Button {
                    selectedSection = section
                } label: {
                    Text(LocalizedStringKey(section.title))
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
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.library.sections")
    }
}

private struct LibraryEmptyPlaylistsView: View {
    let onCreatePlaylist: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note.list")
                .font(.system(size: 32))
                .foregroundStyle(colors.secondaryForeground)
                .accessibilityHidden(true)

            Text("Aún no tienes playlists")
                .openfyFont(.titleMedium)
                .foregroundStyle(colors.text)

            Text("Crea una playlist con el botón Crear playlist o desde el menú de cualquier canción.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)
                .multilineTextAlignment(.center)

            MacActionPill("Crear playlist", systemImage: "plus", style: .primary, action: onCreatePlaylist)
                .padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

private struct LibraryEmptyView: View {
    let onImport: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "books.vertical")
                .font(.system(size: 32))
                .foregroundStyle(colors.secondaryForeground)
                .accessibilityHidden(true)

            Text("Tu biblioteca está vacía")
                .openfyFont(.titleMedium)
                .foregroundStyle(colors.text)

            Text("Guarda canciones o importa tus archivos.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)

            MacActionPill("Importar archivos", systemImage: "square.and.arrow.down", style: .primary, action: onImport)
                .padding(.top, 4)
        }
        .padding(36)
        .frame(maxWidth: .infinity)
    }
}

private struct LibraryNoFilterMatchesView: View {
    let onClearFilters: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 30))
                .foregroundStyle(colors.secondaryForeground)
                .accessibilityHidden(true)

            Text("Sin coincidencias")
                .openfyFont(.titleMedium)
                .foregroundStyle(colors.text)

            Text("Prueba con otro título, artista, álbum o ajusta tus filtros.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)

            MacActionPill("Limpiar filtros", style: .primary, action: onClearFilters)
                .padding(.top, 4)
        }
        .padding(36)
        .frame(maxWidth: .infinity)
    }
}

/// Observes `navigation.expanded` and revision counters in a zero-layout background view so
/// opening/closing `ExpandedPlayer` or listening updates during a mix never invalidate `LibraryPage.body`.
private struct LibraryRefreshDriver: View {
    let navigation: MacNavigation
    let library: LibraryRepository
    let isPageVisible: Bool
    let selectedSection: LibraryPage.SectionKind
    let searchQuery: String
    let filters: LibraryFilters
    let collectionSortOrder: CollectionSortOrder
    let playlists: [PlaylistRecord]
    let onRefresh: @MainActor (LibraryPage.Query) async -> Void

    private var activeQuery: LibraryPage.Query? {
        guard isPageVisible, !navigation.expanded else { return nil }
        return LibraryPage.Query(
            section: selectedSection,
            search: searchQuery,
            filters: filters,
            sort: collectionSortOrder,
            songs: library.songRevision,
            downloads: library.downloadRevision,
            playlists: playlists,
            savedAlbums: selectedSection == .albums ? library.savedAlbumRevision : 0,
            listening: selectedSection == .songs ? library.listeningRevision : 0
        )
    }

    var body: some View {
        let request = activeQuery
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: request) {
                guard let request else { return }
                await onRefresh(request)
            }
    }
}

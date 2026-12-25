import SwiftUI
import UniformTypeIdentifiers

/// Local library screen with Songs, Albums, Artists, and Playlists views, filtering, sorting, and file import.
struct LibraryView: View {
    private enum Route: Hashable {
        case favorites
        case mostPlayed
        case playlist(id: String)
        case collection(kind: LocalCollectionGroup.Kind, title: String, artist: String?)
    }

    var isActive = true

    enum SectionKind: String, CaseIterable, Identifiable, Sendable {
        case songs
        case albums
        case artists
        case playlists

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

    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openfyOpenSongDetail) private var openDetail

    @ScaledMetric(relativeTo: .body) private var searchHeight: CGFloat = 56
    @State private var selectedSection: SectionKind = .songs
    @State private var searchQuery = ""
    @State private var filters: LibraryFilters = LibraryFilters.load()
    @State private var collectionSortOrder: CollectionSortOrder = .alphabetical
    @State private var visiblePlaylists: [PlaylistRecord] = []
    @State private var filteredSongs: [SongRecord] = []
    @State private var albumGroups: [LocalCollectionGroup] = []
    @State private var artistGroups: [LocalCollectionGroup] = []
    @State private var isFilterSheetPresented = false
    @State private var isImporterPresented = false
    @State private var isImporting = false
    @State private var showNewPlaylistAlert = false
    @State private var newPlaylistName = ""
    @State private var importSummaryMessage: String?
    @State private var errorMessage: String?

    private static let importableAudioTypes: [UTType] = {
        var types: [UTType] = [.mp3, .mpeg4Audio]
        if let aac = UTType("public.aac-audio") ?? UTType(filenameExtension: "aac") {
            types.append(aac)
        }
        if let flac = UTType(filenameExtension: "flac") {
            types.append(flac)
        }
        return types
    }()

    private var hasSearchOrFilters: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || filters.hasActiveFilters
    }

    private var importSummaryBinding: Binding<Bool> {
        Binding(
            get: { importSummaryMessage != nil },
            set: { if !$0 { importSummaryMessage = nil } }
        )
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private var base: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                OpenfySearchField(text: $searchQuery, placeholder: "Buscar en tu biblioteca", identifier: "openfy.library.search.field")
                    .frame(height: searchHeight)
                Button { isFilterSheetPresented = true } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                        .overlay(alignment: .topTrailing) {
                            if filters.hasActiveFilters {
                                Circle().fill(colors.accent).frame(width: 8, height: 8)
                                    .padding(6).accessibilityHidden(true)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Filtros y orden")
                .accessibilityValue(filters.hasActiveFilters ? "Filtros activos" : "")
            }
            .padding(.horizontal, Theme.Spacing.md)
            sectionPicker

            if !colors.usesSystemGlass {
                OpenfyDivider()
            }

            if isImporting {
                HStack(spacing: Theme.Spacing.xs) {
                    ProgressView()
                        .tint(colors.accent)
                    Text("Importando archivos…")
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.textMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.xs)
                .background(colors.surface)
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OpenfyScreenBackground())
        .background(KeepDownloadedSyncBridge())
    }

    private struct Query: Equatable, Sendable {
        let section: SectionKind
        let search: String
        let filters: LibraryFilters
        let sort: CollectionSortOrder
        let songs: UInt64
        let playlists: [PlaylistRecord]
        let savedAlbums: UInt64
        let listening: Int
    }

    private var query: Query? {
        guard isActive else { return nil }
        if selectedSection == .songs && searchQuery.isEmpty && filters == .default { return nil }
        return Query(
            section: selectedSection, search: searchQuery, filters: filters, sort: collectionSortOrder,
            songs: library.songRevision, playlists: selectedSection == .playlists ? library.playlists : [],
            savedAlbums: selectedSection == .albums ? library.savedAlbumRevision : 0,
            listening: filters.sortOrder == .plays || filters.sortOrder == .minutes ? library.listeningRevision : 0
        )
    }

    private var withTriggers: some View {
        let request = query
        return base.task(id: request) {
            guard let request else { return }
            await refresh(request)
        }
    }

    var body: some View {
        withTriggers
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .favorites:
                    FavoritesView()
                case .mostPlayed:
                    MostPlayedView()
                case .playlist(let id):
                    PlaylistDetailView(playlistId: id)
                case .collection(let kind, let title, let artist):
                    LocalCollectionView(kind: kind, title: title, albumArtist: artist)
                }
            }
            .sheet(isPresented: $isFilterSheetPresented) {
                LibraryFilterSheet(
                    filters: $filters,
                    collectionSort: selectedSection == .songs ? nil : $collectionSortOrder
                )
            }
            .fileImporter(
                isPresented: $isImporterPresented,
                allowedContentTypes: Self.importableAudioTypes,
                allowsMultipleSelection: true
            ) { result in
                handleFileImport(result)
            }
            .alert("Crear playlist", isPresented: $showNewPlaylistAlert) {
                TextField("Nombre", text: $newPlaylistName)
                Button("Guardar") {
                    createPlaylist()
                }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("Escribe un nombre para tu nueva playlist.")
            }
            .alert(
                "Importación completada",
                isPresented: importSummaryBinding
            ) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(importSummaryMessage ?? "")
            }
            .alert(
                "No se pudo completar",
                isPresented: errorBinding
            ) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    private var sectionPicker: some View {
        HStack(spacing: Theme.Spacing.xxs) {
            ViewThatFits(in: .horizontal) {
                compactChips.fixedSize(horizontal: true, vertical: false)
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        chips
                    }
                    .onAppear { reader.scrollTo(selectedSection, anchor: .center) }
                    .onChange(of: selectedSection) { _, section in
                        reader.scrollTo(section, anchor: .center)
                    }
                }
            }

            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("openfy.library.sections")

            Spacer(minLength: 0)
            Menu {
                Button("Crear playlist", systemImage: "text.badge.plus") {
                    newPlaylistName = ""
                    showNewPlaylistAlert = true
                }
                Button("Importar archivos", systemImage: "square.and.arrow.down") {
                    isImporterPresented = true
                }
            } label: {
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Circle())
            }
            .accessibilityLabel("Añadir")
        }
        .padding(.horizontal, Theme.Spacing.sm)
        .padding(.vertical, Theme.Spacing.xxs)
        .background(colors.bg)
    }

    // Use compact labels when all sections fit. At larger type sizes, scroll full-sized pills instead.
    private var compactChips: some View {
        HStack(spacing: Theme.Spacing.xxs) {
            ForEach(SectionKind.allCases) { section in
                let selected = selectedSection == section
                Button {
                    selectedSection = section
                } label: {
                    Text(LocalizedStringKey(section.title))
                        .appFont(.footnote.weight(selected ? .bold : .medium))
                        .lineLimit(1)
                        .padding(.horizontal, Theme.Spacing.xs)
                        .padding(.vertical, Theme.Spacing.xs)
                        .foregroundStyle(selected ? colors.onAccent : colors.text)
                        .background(selected ? colors.accent : colors.surface,
                                    in: RoundedRectangle(cornerRadius: colors.radii.control))
                        .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var chips: some View {
        HStack(spacing: Theme.Spacing.xxs) {
            ForEach(SectionKind.allCases) { section in
                OpenfyPill(section.title, variant: .filter(isSelected: selectedSection == section)) {
                    selectedSection = section
                }
                .id(section)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch selectedSection {
        case .songs:
            songsSection
        case .albums:
            collectionsSection(groups: albumGroups)
        case .artists:
            collectionsSection(groups: artistGroups)
        case .playlists:
            playlistsSection
        }
    }

    private var songsSection: some View {
        let songs = searchQuery.isEmpty && filters == .default ? library.songs : filteredSongs
        return List {
            Section {
                favoritesShortcutRow(showsChevron: false)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: Theme.Spacing.md))
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(colors.line)

                mostPlayedShortcutRow(showsChevron: false)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: Theme.Spacing.md))
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(colors.line)
            }

            if !songs.isEmpty {
                Section {
                    LibraryPlaybackActions(songs: songs, context: "Tu biblioteca")
                        .listRowInsets(EdgeInsets(
                            top: Theme.Spacing.xs,
                            leading: Theme.Spacing.md,
                            bottom: Theme.Spacing.xs,
                            trailing: Theme.Spacing.md
                        ))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }

            if hasSearchOrFilters {
                Section {
                    Text(matchCountText(songs.count))
                        .appFont(.caption.weight(.medium))
                        .foregroundStyle(colors.textMuted)
                        .listRowInsets(EdgeInsets(
                            top: Theme.Spacing.xs,
                            leading: Theme.Spacing.md,
                            bottom: Theme.Spacing.xxs,
                            trailing: Theme.Spacing.md
                        ))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }

            if library.songs.isEmpty && !hasSearchOrFilters {
                Section {
                    emptyLibraryView
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            } else if songs.isEmpty {
                Section {
                    noFilterMatchesView
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            } else {
                Section {
                    ForEach(songs) { song in
                        LibrarySongRow(record: song, songs: songs, context: "Tu biblioteca")
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier(song.id == songs.last?.id ? "openfy.library.lastSong" : "openfy.library.song")
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparatorTint(colors.line)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaPadding(.bottom, Theme.Spacing.lg)
    }

    private func collectionsSection(groups: [LocalCollectionGroup]) -> some View {
        ScrollView {
            if groups.isEmpty {
                if hasSearchOrFilters { noFilterMatchesView } else { emptyLibraryView }
            } else {
                let columns = [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 240 : 140),
                                        spacing: Theme.Spacing.md, alignment: .top)]
                LazyVGrid(columns: columns, spacing: Theme.Spacing.lg) {
                    ForEach(groups) { group in
                        Group {
                            if let albumId = group.albumId {
                                Button { openDetail(.album(id: albumId, title: group.name)) } label: { collectionCard(group) }
                            } else {
                                NavigationLink(value: Route.collection(kind: group.kind, title: group.name, artist: group.artist)) {
                                    collectionCard(group)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityHint(group.kind == .album ? "Abre el álbum" : "Abre las canciones del artista")
                    }
                }
                .padding(Theme.Spacing.md)
            }
        }
    }

    private func collectionCard(_ group: LocalCollectionGroup) -> some View {
        OpenfyCard(
            artwork: .remote(group.artwork),
            title: group.name,
            subtitle: collectionSubtitle(for: group),
            isCircular: group.kind == .artist,
            width: nil
        )
    }

    private var playlistsSection: some View {
        let playlists = visiblePlaylists
        return ScrollView {
            LazyVStack(spacing: 0) {
                favoritesShortcutRow(showsChevron: true)
                rowDivider
                mostPlayedShortcutRow(showsChevron: true)
                rowDivider

                if playlists.isEmpty && hasSearchOrFilters {
                    noFilterMatchesView
                } else if library.playlists.isEmpty {
                    VStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: "music.note.list")
                            .font(.largeTitle)
                            .foregroundStyle(colors.textMuted)
                            .accessibilityHidden(true)

                        Text("Aún no tienes playlists")
                            .openfyFont(.titleMedium)
                            .foregroundStyle(colors.text)
                            .multilineTextAlignment(.center)

                        Text("Crea una playlist con el botón Añadir o desde el menú de cualquier canción.")
                            .openfyFont(.bodyMedium)
                            .foregroundStyle(colors.textMuted)
                            .multilineTextAlignment(.center)

                        Button("Crear playlist") {
                            newPlaylistName = ""
                            showNewPlaylistAlert = true
                        }
                        .buttonStyle(AccentPillButtonStyle())
                        .padding(.top, Theme.Spacing.xs)
                    }
                    .padding(Theme.Spacing.xl)
                } else {
                    ForEach(playlists) { playlist in
                        NavigationLink(value: Route.playlist(id: playlist.id)) {
                            HStack(spacing: Theme.Spacing.sm) {
                                ArtworkView(
                                    source: playlistArtwork(playlist),
                                    resolution: .sized(Theme.Size.rowArtwork),
                                    cornerRadius: colors.radii.art
                                )
                                .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)

                                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                                    Text(playlist.name)
                                        .openfyFont(.titleSmall)
                                        .foregroundStyle(colors.text)
                                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                        .multilineTextAlignment(.leading)

                                    Text("Playlist · \(songCountText(playlist.entryIds.count))")
                                        .openfyFont(.bodyMedium)
                                        .foregroundStyle(colors.textMuted)
                                        .lineLimit(1)
                                }

                                Spacer(minLength: Theme.Spacing.xs)

                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(colors.textMuted)
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, Theme.Spacing.md)
                            .padding(.vertical, Theme.Spacing.xs)
                            .frame(minHeight: Theme.Size.minTouchTarget + Theme.Spacing.sm)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("openfy.library.playlist.\(playlist.id)")
                        .accessibilityHint("Abre la playlist")

                        rowDivider
                    }
                }
            }
            .padding(.bottom, Theme.Spacing.lg)
        }
    }

    private func favoritesShortcutRow(showsChevron: Bool) -> some View {
        NavigationLink(value: Route.favorites) {
            HStack(spacing: Theme.Spacing.sm) {
                ZStack {
                    Image(systemName: "heart.fill")
                        .font(.title3)
                        .foregroundStyle(colors.accent)
                }
                .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)
                .openfySurface(.surface, cornerRadius: colors.radii.art)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    Text("Tus favoritas")
                        .openfyFont(.titleSmall)
                        .foregroundStyle(colors.text)
                        .lineLimit(1)

                    Text("Playlist")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.textMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: Theme.Spacing.xs)

                if !library.favorites.isEmpty {
                    Text("\(library.favorites.count)")
                        .appFont(.duration)
                        .foregroundStyle(colors.textMuted)
                        .accessibilityHidden(true)
                }

                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(colors.textMuted)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.xs)
            .frame(minHeight: Theme.Size.minTouchTarget + Theme.Spacing.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("openfy.library.favorites")
        .accessibilityValue(songCountText(library.favorites.count))
        .accessibilityHint("Abre tus canciones favoritas")
    }

    private func mostPlayedShortcutRow(showsChevron: Bool) -> some View {
        NavigationLink(value: Route.mostPlayed) {
            HStack(spacing: Theme.Spacing.sm) {
                ZStack {
                    Image(systemName: "chart.bar.fill")
                        .font(.title3)
                        .foregroundStyle(colors.accent)
                }
                .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)
                .openfySurface(.surface, cornerRadius: colors.radii.art)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    Text("Más reproducidas")
                        .openfyFont(.titleSmall)
                        .foregroundStyle(colors.text)
                        .lineLimit(1)

                    Text("Historial")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.textMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: Theme.Spacing.xs)

                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(colors.textMuted)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.xs)
            .frame(minHeight: Theme.Size.minTouchTarget + Theme.Spacing.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("openfy.library.mostPlayed")
        .accessibilityHint("Abre tu historial de canciones más reproducidas")
    }

    private var emptyLibraryView: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "books.vertical")
                .font(.largeTitle)
                .foregroundStyle(colors.textMuted)
                .accessibilityHidden(true)

            Text("Tu biblioteca está vacía")
                .openfyFont(.titleMedium)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Text("Guarda canciones o importa tus archivos.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.textMuted)
                .multilineTextAlignment(.center)

            Button("Importar archivos") {
                isImporterPresented = true
            }
            .buttonStyle(AccentPillButtonStyle())
            .padding(.top, Theme.Spacing.xs)
        }
        .padding(Theme.Spacing.xl)
    }

    private var noFilterMatchesView: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.largeTitle)
                .foregroundStyle(colors.textMuted)
                .accessibilityHidden(true)

            Text("Sin coincidencias")
                .openfyFont(.titleMedium)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Text("Prueba con otro título, artista, álbum o ajusta tus filtros.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.textMuted)
                .multilineTextAlignment(.center)

            Button("Limpiar filtros") {
                searchQuery = ""
                let reset = LibraryFilters.default
                filters = reset
                reset.save()
            }
            .buttonStyle(AccentPillButtonStyle())
            .padding(.top, Theme.Spacing.xs)
        }
        .padding(Theme.Spacing.xl)
    }

    private var rowDivider: some View {
        OpenfyDivider(leadingInset: Theme.Spacing.md + Theme.Size.rowArtwork + Theme.Spacing.sm)
    }

    private func collectionSubtitle(for group: LocalCollectionGroup) -> String {
        let prefix = group.kind == .album ? group.artist ?? "Álbum" : "Artista"
        return "\(prefix) · \(songCountText(group.count))"
    }

    private func matchCountText(_ count: Int) -> String {
        count == 1 ? "1 coincidencia" : "\(count) coincidencias"
    }

    private func playlistArtwork(_ playlist: PlaylistRecord) -> String? {
        for entryId in playlist.entryIds {
            if let artwork = library.songsById[entryId]?.artwork, !artwork.isEmpty {
                return artwork
            }
        }
        return nil
    }

    /// Compute only the selected section. An older search or tab must never
    /// replace the results of a newer one.
    private func refresh(_ request: Query) async {
        let songs = library.songs
        let savedAlbums = request.section == .albums ? library.savedAlbums : []
        let byID = request.section == .playlists || !savedAlbums.isEmpty ? library.songsById : [:]
        let downloads = request.filters.onlyDownloaded ? library.downloads : [:]
        let order = request.filters.sortOrder
        let stats: [String: SongListeningStats]
        if order == .plays || order == .minutes {
            stats = await library.fetchListeningStatsBySong()
        } else {
            stats = [:]
        }
        guard !Task.isCancelled else { return }
        let result = await Task.detached(priority: .userInitiated) { () -> ([SongRecord], [LocalCollectionGroup], [PlaylistRecord]) in
            if request.section == .playlists {
                let eligible: Set<String>? = request.filters.hasActiveFilters
                    ? Set(LibraryQuery.filterAndSort(
                        songs: Array(byID.values), filters: request.filters, downloads: downloads
                    ).map(\.id)) : nil
                return ([], [], LibraryPlaylistQuery.select(
                    request.playlists, search: request.search, eligibleSongIDs: eligible, sort: request.sort
                ))
            }
            let filtered = LibraryQuery.filterAndSort(
                songs: songs, searchQuery: request.search, filters: request.filters,
                downloads: downloads, listeningStats: stats
            )
            if request.section == .albums {
                // A saved album shows while any of its songs passes the filters.
                let visible = savedAlbums.filter { album in
                    !LibraryQuery.filterAndSort(
                        songs: SavedAlbums.items(album, library: byID), searchQuery: request.search,
                        filters: request.filters, downloads: downloads
                    ).isEmpty
                }
                return ([], LibraryQuery.albumGroups(from: filtered, saved: visible, sort: request.sort), [])
            }
            if request.section == .artists {
                return ([], LibraryQuery.artistGroups(from: filtered, sort: request.sort), [])
            }
            return (filtered, [], [])
        }.value
        guard !Task.isCancelled, request == query else { return }
        switch request.section {
        case .songs: filteredSongs = result.0
        case .albums: albumGroups = result.1
        case .artists: artistGroups = result.1
        case .playlists: visiblePlaylists = result.2
        }
    }

    private func createPlaylist() {
        let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Escribe un nombre para la playlist."
            return
        }
        do {
            _ = try library.createPlaylist(name: trimmed)
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            guard !urls.isEmpty else { return }
            Task {
                isImporting = true
                let summary = await library.importFiles(urls)
                isImporting = false
                importSummaryMessage = formatImportSummary(summary)
            }
        case let .failure(error):
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func formatImportSummary(_ summary: ImportSummary) -> String {
        var parts: [String] = []
        if summary.imported == 1 {
            parts.append("Se importó 1 canción.")
        } else if summary.imported > 1 {
            parts.append("Se importaron \(summary.imported) canciones.")
        } else {
            parts.append("No se importaron canciones nuevas.")
        }

        if summary.duplicates == 1 {
            parts.append("1 duplicada omitida.")
        } else if summary.duplicates > 1 {
            parts.append("\(summary.duplicates) duplicadas omitidas.")
        }

        if summary.failed.count == 1 {
            parts.append("1 archivo falló al importar.")
        } else if summary.failed.count > 1 {
            parts.append("\(summary.failed.count) archivos fallaron al importar.")
        }

        return parts.joined(separator: " ")
    }
}

/// Isolated song row that observes `PlaybackController` so parent list views do not recompute on position ticks.
struct LibrarySongRow: View {
    let record: SongRecord
    let songs: [SongRecord]
    let context: String?
    var onBeforePlay: (() -> Void)? = nil

    @EnvironmentObject private var playback: PlaybackController

    var body: some View {
        SongRowView(
            record: record,
            isCurrent: playback.current?.songId == record.id,
            isPlaying: playback.isPlaying(songId: record.id)
        ) {
            let tracks = songs.compactMap(\.track)
            guard let startIndex = tracks.firstIndex(where: { $0.songId == record.id }) else { return }
            onBeforePlay?()
            playback.play(tracks, startAt: startIndex, context: context)
        }
    }
}

/// Isolated Play/Shuffle bar that observes `PlaybackController` without forcing parent list recomputation.
struct LibraryPlaybackActions: View {
    let songs: [SongRecord]
    let context: String?
    var playHint: String? = nil
    var onBeforePlay: (() -> Void)? = nil

    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors

    var body: some View {
        let hasPlayableSong = songs.contains { $0.track != nil }
        HStack(spacing: Theme.Spacing.sm) {
            Button {
                let tracks = songs.compactMap(\.track)
                guard !tracks.isEmpty else { return }
                onBeforePlay?()
                playback.play(tracks, startAt: 0, context: context)
            } label: {
                Label("Reproducir", systemImage: "play.fill")
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AccentPillButtonStyle())
            .disabled(!hasPlayableSong)
            .accessibilityLabel("Reproducir")
            .accessibilityHint(playHint ?? "")

            Button {
                let tracks = songs.compactMap(\.track)
                guard !tracks.isEmpty else { return }
                onBeforePlay?()
                playback.playShuffled(tracks, context: context)
            } label: {
                Label("Aleatorio", systemImage: "shuffle")
                    .appFont(.buttonLabel)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(colors.accentText)
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
                    .padding(.horizontal, Theme.Spacing.md)
                    .modifier(SecondaryActionPillBackground())
            }
            .buttonStyle(.plain)
            .disabled(!hasPlayableSong)
            .accessibilityLabel("Aleatorio")
        }
    }
}

/// Zero-layout bridge that connects `LibraryRepository`'s keep-downloaded auto-enqueue hook to `DownloadManager`
/// without making `LibraryView` observe `DownloadManager.progress`.
private struct KeepDownloadedSyncBridge: View {
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                if library.keepDownloadedEnqueuer == nil {
                    let manager = downloads
                    library.keepDownloadedEnqueuer = { [weak manager] songIds in
                        manager?.enqueue(songIds: songIds)
                    }
                }
                downloads.enqueue(songIds: library.pendingKeepDownloadedSongIds())
            }
    }
}

/// Applies Liquid Glass capsule on Classic/Glass and themed surface on Clay/Minimal for secondary pills.
struct SecondaryActionPillBackground: ViewModifier {
    @Environment(\.openfyColors) private var colors

    func body(content: Content) -> some View {
        if colors.usesSystemGlass {
            content
                .openfyGlass(Capsule(), interactive: true)
                .contentShape(Capsule())
        } else {
            let cornerRadius: CGFloat = colors.style == .minimal ? 4 : 999
            content
                .openfySurface(.control, cornerRadius: cornerRadius)
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

/// Search playlist names independently of the song predicates. All filters must match the same entry.
enum LibraryPlaylistQuery {
    static func select(
        _ playlists: [PlaylistRecord], search: String, eligibleSongIDs: Set<String>?, sort: CollectionSortOrder
    ) -> [PlaylistRecord] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return playlists.filter { playlist in
            guard term.isEmpty || playlist.name.containsFolded(term) else { return false }
            guard let eligibleSongIDs else { return true }
            return !eligibleSongIDs.isDisjoint(with: playlist.entryIds)
        }.sorted { lhs, rhs in
            if sort == .dateAdded, lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }
}

/// Grouping model for local albums and artists in `LibraryView`.
struct LocalCollectionGroup: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case album
        case artist
    }

    let kind: Kind
    let name: String
    /// Album artist, only for albums.
    let artist: String?
    let artwork: String?
    let count: Int
    let latestAddedAt: Int64
    /// YouTube album, only when it is saved whole in the library.
    let albumId: String?

    var id: String { albumId.map { "saved:\($0)" } ?? "\(kind):\(name):\(artist.map(LibraryQuery.artistKey) ?? "")" }

    init(
        kind: Kind,
        name: String,
        artist: String? = nil,
        artwork: String?,
        count: Int,
        latestAddedAt: Int64 = 0,
        albumId: String? = nil
    ) {
        self.kind = kind
        self.name = name
        self.artist = artist
        self.artwork = artwork
        self.count = count
        self.latestAddedAt = latestAddedAt
        self.albumId = albumId
    }
}

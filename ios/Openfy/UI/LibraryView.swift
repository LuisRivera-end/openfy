import SwiftUI
import UniformTypeIdentifiers

/// Local library screen with Songs, Albums, Artists, and Playlists views, filtering, sorting, and file import.
struct LibraryView: View {
    enum SectionKind: String, CaseIterable, Identifiable {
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
            case .playlists: return "Listas"
            }
        }
    }

    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var selectedSection: SectionKind = .songs
    @State private var searchQuery = ""
    @State private var filters: LibraryFilters = LibraryFilters.load()
    @State private var collectionSortOrder: CollectionSortOrder = .alphabetical
    @State private var listeningStats: [String: SongListeningStats] = [:]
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
            sectionPicker

            if !colors.usesSystemGlass {
                OpenfyDivider()
            }

            if isImporting {
                HStack(spacing: Theme.Spacing.xs) {
                    ProgressView()
                        .tint(colors.accent)
                    Text("Importando archivos…")
                        .font(Theme.Typography.caption)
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
        .navigationTitle("Biblioteca")
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if selectedSection == .songs {
                    Button {
                        isFilterSheetPresented = true
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.body.weight(.semibold))
                                .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
                                .contentShape(Rectangle())

                            if filters.hasActiveFilters {
                                Circle()
                                    .fill(colors.accent)
                                    .frame(width: 8, height: 8)
                                    .offset(x: -8, y: 10)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .accessibilityLabel(
                        filters.hasActiveFilters
                            ? "Filtros y orden, filtros activos"
                            : "Filtros y orden"
                    )
                } else if selectedSection == .albums || selectedSection == .artists {
                    Menu {
                        ForEach(CollectionSortOrder.allCases) { option in
                            Button {
                                collectionSortOrder = option
                            } label: {
                                if collectionSortOrder == option {
                                    Label(option.title, systemImage: "checkmark")
                                } else {
                                    Text(option.title)
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.body.weight(.semibold))
                            .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Ordenar")
                }

                Menu {
                    Button {
                        isImporterPresented = true
                    } label: {
                        Label("Importar archivos", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        newPlaylistName = ""
                        showNewPlaylistAlert = true
                    } label: {
                        Label("Crear playlist", systemImage: "text.badge.plus")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Añadir")
            }
        }
        .modifier(
            ConditionalSearchableModifier(
                enabled: selectedSection == .songs,
                text: $searchQuery,
                prompt: "Buscar en tu biblioteca"
            )
        )
    }

    private var withTriggers: some View {
        base
            .onAppear {
                recomputeFilteredSongs()
                recomputeCollections()
            }
            .task {
                if filters.sortOrder == .plays || filters.sortOrder == .minutes {
                    await reloadListeningStats()
                }
            }
            .onChange(of: library.songs) { _, _ in
                recomputeFilteredSongs()
                recomputeCollections()
            }
            .onChange(of: searchQuery) { _, _ in
                recomputeFilteredSongs()
            }
            .onChange(of: filters) { _, next in
                recomputeFilteredSongs()
                if next.sortOrder == .plays || next.sortOrder == .minutes {
                    Task { await reloadListeningStats() }
                }
            }
            .onChange(of: library.downloads) { _, _ in
                if filters.onlyDownloaded {
                    recomputeFilteredSongs()
                }
            }
            .onChange(of: listeningStats) { _, _ in
                if filters.sortOrder == .plays || filters.sortOrder == .minutes {
                    recomputeFilteredSongs()
                }
            }
            .onChange(of: collectionSortOrder) { _, _ in
                recomputeCollections()
            }
            .onChange(of: library.listeningRevision) { _, _ in
                if filters.sortOrder == .plays || filters.sortOrder == .minutes {
                    Task { await reloadListeningStats() }
                }
            }
    }

    var body: some View {
        withTriggers
            .sheet(isPresented: $isFilterSheetPresented) {
                LibraryFilterSheet(filters: $filters)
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
                Text("Escribe un nombre para tu nueva lista.")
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

    @ViewBuilder
    private var sectionPicker: some View {
        if colors.usesSystemGlass {
            Picker("Sección de biblioteca", selection: $selectedSection) {
                ForEach(SectionKind.allCases) { section in
                    Text(section.title).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.xs)
        } else if dynamicTypeSize.isAccessibilitySize {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Spacing.xs) {
                    ForEach(SectionKind.allCases) { section in
                        let isSelected = selectedSection == section
                        Button {
                            selectedSection = section
                        } label: {
                            sectionChipLabel(title: section.title, isSelected: isSelected, compact: false)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.xs)
            }
            .background(colors.bg)
        } else {
            HStack(spacing: Theme.Spacing.xxs) {
                ForEach(SectionKind.allCases) { section in
                    let isSelected = selectedSection == section
                    Button {
                        selectedSection = section
                    } label: {
                        sectionChipLabel(title: section.title, isSelected: isSelected, compact: true)
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.xs)
            .background(colors.bg)
        }
    }

    @ViewBuilder
    private func sectionChipLabel(title: String, isSelected: Bool, compact: Bool) -> some View {
        let isClay = colors.style == .clay
        let isMinimal = colors.style == .minimal
        let chipRadius: CGFloat = isMinimal ? 4 : colors.radii.control

        let textColor: Color = {
            if !isSelected { return colors.text }
            if isClay { return colors.accentText }
            if isMinimal { return colors.text }
            return colors.onAccent
        }()

        let labelContent = HStack(spacing: Theme.Spacing.xxs) {
            if !compact && isSelected && isClay {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
                    .accessibilityHidden(true)
            } else if isSelected && isMinimal {
                Rectangle()
                    .fill(colors.text)
                    .frame(width: 5, height: 5)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(Theme.Typography.rowSubtitle.weight(isSelected ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: !compact, vertical: false)
        }
        .foregroundStyle(textColor)
        .padding(.horizontal, compact ? Theme.Spacing.xs : Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.xs)
        .frame(maxWidth: compact ? .infinity : nil, minHeight: Theme.Size.minTouchTarget)

        if isSelected && isClay {
            labelContent
                .openfySurface(.well, cornerRadius: chipRadius)
                .contentShape(RoundedRectangle(cornerRadius: chipRadius, style: .continuous))
        } else if isSelected && isMinimal {
            labelContent
                .background(RoundedRectangle(cornerRadius: chipRadius, style: .continuous).fill(colors.surface))
                .overlay(
                    RoundedRectangle(cornerRadius: chipRadius, style: .continuous)
                        .strokeBorder(colors.text, lineWidth: 1.5)
                )
                .contentShape(RoundedRectangle(cornerRadius: chipRadius, style: .continuous))
        } else if isSelected {
            labelContent
                .background(Capsule().fill(colors.accent))
                .contentShape(Capsule())
        } else {
            labelContent
                .openfySurface(.control, cornerRadius: chipRadius)
                .contentShape(RoundedRectangle(cornerRadius: chipRadius, style: .continuous))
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
        let songs = filteredSongs
        return List {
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

            Section {
                favoritesShortcutRow(showsChevron: false)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(colors.line)

                mostPlayedShortcutRow(showsChevron: false)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(colors.line)
            }

            if hasSearchOrFilters {
                Section {
                    Text(matchCountText(songs.count))
                        .font(Theme.Typography.caption.weight(.medium))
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
        Group {
            if groups.isEmpty {
                ScrollView {
                    emptyLibraryView
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(groups) { group in
                            NavigationLink {
                                LocalCollectionView(kind: group.kind, title: group.name)
                            } label: {
                                HStack(spacing: Theme.Spacing.sm) {
                                    ArtworkView(
                                        source: group.artwork,
                                        resolution: .sized(Theme.Size.rowArtwork),
                                        cornerRadius: group.kind == .artist ? 0 : colors.radii.art,
                                        isCircular: group.kind == .artist
                                    )
                                    .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)

                                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                                        Text(group.name)
                                            .font(Theme.Typography.rowTitle)
                                            .foregroundStyle(colors.text)
                                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                            .multilineTextAlignment(.leading)

                                        Text(collectionSubtitle(for: group))
                                            .font(Theme.Typography.rowSubtitle)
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
                            .accessibilityHint(group.kind == .album ? "Abre el álbum" : "Abre las canciones del artista")

                            rowDivider
                        }
                    }
                    .padding(.bottom, Theme.Spacing.lg)
                }
            }
        }
    }

    private var playlistsSection: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                favoritesShortcutRow(showsChevron: true)
                rowDivider
                mostPlayedShortcutRow(showsChevron: true)
                rowDivider

                if library.playlists.isEmpty {
                    VStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: "music.note.list")
                            .font(.largeTitle)
                            .foregroundStyle(colors.textMuted)
                            .accessibilityHidden(true)

                        Text("Aún no tienes listas")
                            .font(Theme.Typography.sectionTitle)
                            .foregroundStyle(colors.text)
                            .multilineTextAlignment(.center)

                        Text("Crea una lista con el botón Añadir o desde el menú de cualquier canción.")
                            .font(Theme.Typography.rowSubtitle)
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
                    ForEach(library.playlists) { playlist in
                        NavigationLink {
                            PlaylistDetailView(playlistId: playlist.id)
                        } label: {
                            HStack(spacing: Theme.Spacing.sm) {
                                ArtworkView(
                                    source: playlistArtwork(playlist),
                                    resolution: .sized(Theme.Size.rowArtwork),
                                    cornerRadius: colors.radii.art
                                )
                                .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)

                                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                                    Text(playlist.name)
                                        .font(Theme.Typography.rowTitle)
                                        .foregroundStyle(colors.text)
                                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                        .multilineTextAlignment(.leading)

                                    Text("Playlist · \(songCountText(playlist.entryIds.count))")
                                        .font(Theme.Typography.rowSubtitle)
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
                        .accessibilityHint("Abre la lista")

                        rowDivider
                    }
                }
            }
            .padding(.bottom, Theme.Spacing.lg)
        }
    }

    private func favoritesShortcutRow(showsChevron: Bool) -> some View {
        NavigationLink {
            FavoritesView()
        } label: {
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
                        .font(Theme.Typography.rowTitle)
                        .foregroundStyle(colors.text)
                        .lineLimit(1)

                    Text("Playlist")
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(colors.textMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: Theme.Spacing.xs)

                if !library.favorites.isEmpty {
                    Text("\(library.favorites.count)")
                        .font(Theme.Typography.duration)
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
        .accessibilityValue(songCountText(library.favorites.count))
        .accessibilityHint("Abre tus canciones favoritas")
    }

    private func mostPlayedShortcutRow(showsChevron: Bool) -> some View {
        NavigationLink {
            MostPlayedView()
        } label: {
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
                        .font(Theme.Typography.rowTitle)
                        .foregroundStyle(colors.text)
                        .lineLimit(1)

                    Text("Historial")
                        .font(Theme.Typography.rowSubtitle)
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
        .accessibilityHint("Abre tu historial de canciones más escuchadas")
    }

    private var emptyLibraryView: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "books.vertical")
                .font(.largeTitle)
                .foregroundStyle(colors.textMuted)
                .accessibilityHidden(true)

            Text("Tu biblioteca está vacía")
                .font(Theme.Typography.sectionTitle)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Text("Guarda canciones o importa tus archivos.")
                .font(Theme.Typography.rowSubtitle)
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
                .font(Theme.Typography.sectionTitle)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Text("Prueba con otro título, artista, álbum o ajusta tus filtros.")
                .font(Theme.Typography.rowSubtitle)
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
        let prefix = group.kind == .album ? "Álbum" : "Artista"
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

    private func recomputeFilteredSongs() {
        filteredSongs = LibraryQuery.filterAndSort(
            songs: library.songs,
            searchQuery: searchQuery,
            filters: filters,
            downloads: library.downloads,
            listeningStats: listeningStats
        )
    }

    private func recomputeCollections() {
        albumGroups = LibraryQuery.albumGroups(from: library.songs, sort: collectionSortOrder)
        artistGroups = LibraryQuery.artistGroups(from: library.songs, sort: collectionSortOrder)
    }

    private func reloadListeningStats() async {
        let stats = await library.fetchListeningStatsBySong()
        guard !Task.isCancelled else { return }
        listeningStats = stats
    }

    private func createPlaylist() {
        let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Escribe un nombre para la lista."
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
private struct LibrarySongRow: View {
    let record: SongRecord
    let songs: [SongRecord]
    let context: String?
    var onBeforePlay: (() -> Void)? = nil

    @EnvironmentObject private var playback: PlaybackController

    var body: some View {
        SongRowView(
            record: record,
            isCurrent: playback.current?.songId == record.id,
            isPlaying: playback.isPlaying
        ) {
            let tracks = songs.compactMap(\.track)
            guard let startIndex = tracks.firstIndex(where: { $0.songId == record.id }) else { return }
            onBeforePlay?()
            playback.play(tracks, startAt: startIndex, context: context)
        }
    }
}

/// Isolated Play/Shuffle bar that observes `PlaybackController` without forcing parent list recomputation.
private struct LibraryPlaybackActions: View {
    let songs: [SongRecord]
    let context: String?
    var playHint: String? = nil
    var onBeforePlay: (() -> Void)? = nil

    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors

    var body: some View {
        let tracks = songs.compactMap(\.track)
        HStack(spacing: Theme.Spacing.sm) {
            Button {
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
            .disabled(tracks.isEmpty)
            .accessibilityLabel("Reproducir")
            .accessibilityHint(playHint ?? "")

            Button {
                guard !tracks.isEmpty else { return }
                onBeforePlay?()
                playback.playShuffled(tracks, context: context)
            } label: {
                Label("Aleatorio", systemImage: "shuffle")
                    .font(Theme.Typography.buttonLabel)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(colors.accentText)
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
                    .padding(.horizontal, Theme.Spacing.md)
                    .modifier(SecondaryActionPillBackground())
            }
            .buttonStyle(.plain)
            .disabled(tracks.isEmpty)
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
                        for songId in songIds {
                            manager?.enqueue(songId: songId)
                        }
                    }
                }
                for songId in library.pendingKeepDownloadedSongIds() {
                    downloads.enqueue(songId: songId)
                }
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

private struct ConditionalSearchableModifier: ViewModifier {
    let enabled: Bool
    @Binding var text: String
    let prompt: String

    func body(content: Content) -> some View {
        if enabled {
            content.searchable(
                text: $text,
                placement: .navigationBarDrawer(displayMode: .automatic),
                prompt: prompt
            )
        } else {
            content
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
    let artwork: String?
    let count: Int
    let latestAddedAt: Int64

    var id: String { "\(kind):\(name)" }

    init(
        kind: Kind,
        name: String,
        artwork: String?,
        count: Int,
        latestAddedAt: Int64 = 0
    ) {
        self.kind = kind
        self.name = name
        self.artwork = artwork
        self.count = count
        self.latestAddedAt = latestAddedAt
    }
}

/// Local detail view for a grouped album or artist from the user's library.
struct LocalCollectionView: View {
    let kind: LocalCollectionGroup.Kind
    let title: String

    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var songs: [SongRecord] {
        library.songs.filter { song in
            switch kind {
            case .album:
                let albumName = (song.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return (albumName.isEmpty ? "Sin álbum" : albumName) == title
            case .artist:
                let primary = song.artists.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let fallback = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                let artistName = primary.isEmpty ? fallback : primary
                return (artistName.isEmpty ? "Artista desconocido" : artistName) == title
            }
        }
    }

    private var artwork: String? {
        songs.compactMap(\.artwork).first(where: { !$0.isEmpty })
    }

    private var subtitle: String {
        let label = kind == .album ? "Álbum" : "Artista"
        return "\(label) · \(songCountText(songs.count))"
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: Theme.Spacing.md) {
                    ArtworkView(
                        source: artwork,
                        resolution: .large,
                        cornerRadius: kind == .artist ? 0 : colors.radii.card,
                        isCircular: kind == .artist
                    )
                    .frame(width: 176, height: 176)
                    .padding(.top, Theme.Spacing.sm)

                    VStack(spacing: Theme.Spacing.xxs) {
                        Text(title)
                            .font(Theme.Typography.screenTitle)
                            .foregroundStyle(colors.text)
                            .multilineTextAlignment(.center)

                        Text(subtitle)
                            .font(Theme.Typography.rowSubtitle)
                            .foregroundStyle(colors.textMuted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, Theme.Spacing.md)

                    LibraryPlaybackActions(
                        songs: songs,
                        context: title,
                        playHint: "Reproduce todas las canciones"
                    )
                    .padding(.horizontal, Theme.Spacing.md)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, Theme.Spacing.md)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if songs.isEmpty {
                Section {
                    Text("No hay canciones en esta colección.")
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(colors.textMuted)
                        .frame(maxWidth: .infinity)
                        .padding(Theme.Spacing.xl)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            } else {
                Section {
                    ForEach(songs) { song in
                        LibrarySongRow(record: song, songs: songs, context: title)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparatorTint(colors.line)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(OpenfyScreenBackground())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
        .safeAreaPadding(.bottom, Theme.Spacing.lg)
    }
}

/// Dedicated live view for the user's favorite songs.
struct FavoritesView: View {
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        List {
            Section {
                VStack(spacing: Theme.Spacing.md) {
                    ZStack {
                        Image(systemName: "heart.fill")
                            .font(.largeTitle)
                            .foregroundStyle(colors.accent)
                    }
                    .frame(width: 140, height: 140)
                    .openfySurface(.surface, cornerRadius: colors.radii.card)
                    .padding(.top, Theme.Spacing.sm)
                    .accessibilityHidden(true)

                    VStack(spacing: Theme.Spacing.xxs) {
                        Text("Tus favoritas")
                            .font(Theme.Typography.screenTitle)
                            .foregroundStyle(colors.text)
                            .multilineTextAlignment(.center)

                        Text("Playlist · \(songCountText(library.favorites.count))")
                            .font(Theme.Typography.rowSubtitle)
                            .foregroundStyle(colors.textMuted)
                    }

                    LibraryPlaybackActions(
                        songs: library.favorites,
                        context: "Tus favoritas",
                        playHint: "Reproduce tus canciones favoritas",
                        onBeforePlay: { recents.record(.favorites) }
                    )
                    .padding(.horizontal, Theme.Spacing.md)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, Theme.Spacing.md)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if library.favorites.isEmpty {
                Section {
                    VStack(spacing: Theme.Spacing.sm) {
                        Text("Aquí van las que más te gustan.")
                            .font(Theme.Typography.sectionTitle)
                            .foregroundStyle(colors.text)
                            .multilineTextAlignment(.center)

                        Text("Toca el corazón de cualquier canción para guardarla aquí.")
                            .font(Theme.Typography.rowSubtitle)
                            .foregroundStyle(colors.textMuted)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(Theme.Spacing.xl)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            } else {
                Section {
                    ForEach(library.favorites) { song in
                        LibrarySongRow(
                            record: song,
                            songs: library.favorites,
                            context: "Tus favoritas",
                            onBeforePlay: { recents.record(.favorites) }
                        )
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparatorTint(colors.line)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(OpenfyScreenBackground())
        .navigationTitle("Tus favoritas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
        .safeAreaPadding(.bottom, Theme.Spacing.lg)
    }
}

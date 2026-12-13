import SwiftUI
import UniformTypeIdentifiers

/// Local library screen with Songs, Albums, Artists, and Playlists views plus file import.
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
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var selectedSection: SectionKind = .songs
    @State private var searchQuery = ""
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

    private var filteredSongs: [SongRecord] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return library.songs }
        return library.songs.filter { song in
            song.title.localizedCaseInsensitiveContains(trimmed)
                || song.artist.localizedCaseInsensitiveContains(trimmed)
                || (song.album?.localizedCaseInsensitiveContains(trimmed) ?? false)
        }
    }

    private var albumGroups: [LocalCollectionGroup] {
        let grouped = Dictionary(grouping: library.songs) { song -> String in
            let name = (song.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "Sin álbum" : name
        }
        return grouped
            .map { key, songs in
                LocalCollectionGroup(
                    kind: .album,
                    name: key,
                    artwork: songs.compactMap(\.artwork).first(where: { !$0.isEmpty }),
                    count: songs.count
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var artistGroups: [LocalCollectionGroup] {
        let grouped = Dictionary(grouping: library.songs) { song -> String in
            let primary = song.artists.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let fallback = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = primary.isEmpty ? fallback : primary
            return name.isEmpty ? "Artista desconocido" : name
        }
        return grouped
            .map { key, songs in
                LocalCollectionGroup(
                    kind: .artist,
                    name: key,
                    artwork: songs.compactMap(\.artwork).first(where: { !$0.isEmpty }),
                    count: songs.count
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            sectionChips

            OpenfyDivider()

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
        .navigationTitle("Biblioteca")
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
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
                        Label("Nueva lista", systemImage: "text.badge.plus")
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
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: Self.importableAudioTypes,
            allowsMultipleSelection: true
        ) { result in
            handleFileImport(result)
        }
        .alert("Nueva lista", isPresented: $showNewPlaylistAlert) {
            TextField("Por ejemplo, Gym", text: $newPlaylistName)
            Button("Crear") {
                createPlaylist()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Escribe un nombre para tu nueva lista.")
        }
        .alert(
            "Importación completada",
            isPresented: Binding(
                get: { importSummaryMessage != nil },
                set: { if !$0 { importSummaryMessage = nil } }
            )
        ) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(importSummaryMessage ?? "")
        }
        .alert(
            "No se pudo completar",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var sectionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.xs) {
                ForEach(SectionKind.allCases) { section in
                    let isSelected = selectedSection == section
                    Button {
                        selectedSection = section
                    } label: {
                        sectionChipLabel(title: section.title, isSelected: isSelected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.xs)
        }
        .background(colors.bg)
    }

    @ViewBuilder
    private func sectionChipLabel(title: String, isSelected: Bool) -> some View {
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
            if isSelected && isClay {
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
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle(textColor)
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.xs)
        .frame(minHeight: Theme.Size.minTouchTarget)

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
        ScrollView {
            LazyVStack(spacing: 0) {
                favoritesShortcutRow
                rowDivider

                if library.songs.isEmpty && searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    emptyLibraryView
                } else if filteredSongs.isEmpty {
                    noFilterMatchesView
                } else {
                    ForEach(filteredSongs) { song in
                        SongRowView(
                            record: song,
                            isCurrent: playback.current?.songId == song.id,
                            isPlaying: playback.isPlaying
                        ) {
                            playSongs(filteredSongs, startingAt: song)
                        }
                        rowDivider
                    }
                }
            }
            .padding(.bottom, Theme.Spacing.md)
        }
        .scrollDismissesKeyboard(.interactively)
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

                                        Text(songCountText(group.count))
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
                    .padding(.bottom, Theme.Spacing.md)
                }
            }
        }
    }

    private var playlistsSection: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                favoritesShortcutRow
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

                        Button("Nueva lista") {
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

                                    Text(songCountText(playlist.entryIds.count))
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
            .padding(.bottom, Theme.Spacing.md)
        }
    }

    private var favoritesShortcutRow: some View {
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

                    Text(songCountText(library.favorites.count))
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
        .accessibilityHint("Abre tus canciones favoritas")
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

            Text("Marca canciones como favoritas, añádelas a listas, descárgalas o importa archivos de audio desde Archivos.")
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

            Text("Ninguna canción coincide.")
                .font(Theme.Typography.sectionTitle)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Text("Prueba con otro título, artista o álbum.")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)
                .multilineTextAlignment(.center)
        }
        .padding(Theme.Spacing.xl)
    }

    private var rowDivider: some View {
        OpenfyDivider(leadingInset: Theme.Spacing.md + Theme.Size.rowArtwork + Theme.Spacing.sm)
    }

    private func playlistArtwork(_ playlist: PlaylistRecord) -> String? {
        for entryId in playlist.entryIds {
            if let artwork = library.songsById[entryId]?.artwork, !artwork.isEmpty {
                return artwork
            }
        }
        return nil
    }

    private func playSongs(_ songs: [SongRecord], startingAt song: SongRecord) {
        let tracks = songs.compactMap(\.track)
        guard let startIndex = tracks.firstIndex(where: { $0.songId == song.id }) else { return }
        playback.play(tracks, startAt: startIndex)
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
struct LocalCollectionGroup: Identifiable, Hashable {
    enum Kind: Hashable {
        case album
        case artist
    }

    let kind: Kind
    let name: String
    let artwork: String?
    let count: Int

    var id: String { "\(kind):\(name)" }
}

/// Local detail view for a grouped album or artist from the user's library.
struct LocalCollectionView: View {
    let kind: LocalCollectionGroup.Kind
    let title: String

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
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
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                VStack(spacing: Theme.Spacing.md) {
                    ArtworkView(
                        source: artwork,
                        resolution: .large,
                        cornerRadius: kind == .artist ? 0 : colors.radii.card,
                        isCircular: kind == .artist
                    )
                    .frame(maxWidth: 200)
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

                    Button {
                        playback.play(songs.compactMap(\.track), startAt: 0)
                    } label: {
                        Label("Reproducir", systemImage: "play.fill")
                    }
                    .buttonStyle(AccentPillButtonStyle())
                    .disabled(songs.isEmpty)
                    .accessibilityLabel("Reproducir")
                    .accessibilityHint("Reproduce todas las canciones")
                }
                .frame(maxWidth: .infinity)

                if songs.isEmpty {
                    Text("No hay canciones en esta colección.")
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(colors.textMuted)
                        .padding(Theme.Spacing.xl)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(songs) { song in
                            SongRowView(
                                record: song,
                                isCurrent: playback.current?.songId == song.id,
                                isPlaying: playback.isPlaying
                            ) {
                                let tracks = songs.compactMap(\.track)
                                if let index = tracks.firstIndex(where: { $0.songId == song.id }) {
                                    playback.play(tracks, startAt: index)
                                }
                            }

                            OpenfyDivider(leadingInset: Theme.Spacing.md + Theme.Size.rowArtwork + Theme.Spacing.sm)
                        }
                    }
                }
            }
            .padding(.bottom, Theme.Spacing.lg)
        }
        .background(OpenfyScreenBackground())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
    }
}

/// Dedicated live view for the user's favorite songs.
struct FavoritesView: View {
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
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

                        Text(songCountText(library.favorites.count))
                            .font(Theme.Typography.rowSubtitle)
                            .foregroundStyle(colors.textMuted)
                    }

                    Button {
                        recents.record(.favorites)
                        playback.play(library.favorites.compactMap(\.track), startAt: 0)
                    } label: {
                        Label("Reproducir", systemImage: "play.fill")
                    }
                    .buttonStyle(AccentPillButtonStyle())
                    .disabled(library.favorites.isEmpty)
                    .accessibilityLabel("Reproducir")
                    .accessibilityHint("Reproduce tus canciones favoritas")
                }
                .frame(maxWidth: .infinity)

                if library.favorites.isEmpty {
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
                    .padding(Theme.Spacing.xl)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(library.favorites) { song in
                            SongRowView(
                                record: song,
                                isCurrent: playback.current?.songId == song.id,
                                isPlaying: playback.isPlaying
                            ) {
                                let tracks = library.favorites.compactMap(\.track)
                                if let index = tracks.firstIndex(where: { $0.songId == song.id }) {
                                    recents.record(.favorites)
                                    playback.play(tracks, startAt: index)
                                }
                            }

                            OpenfyDivider(leadingInset: Theme.Spacing.md + Theme.Size.rowArtwork + Theme.Spacing.sm)
                        }
                    }
                }
            }
            .padding(.bottom, Theme.Spacing.lg)
        }
        .background(OpenfyScreenBackground())
        .navigationTitle("Tus favoritas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
    }
}

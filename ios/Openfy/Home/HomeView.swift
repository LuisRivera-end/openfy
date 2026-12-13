import SwiftUI

/// Home screen: quick access, personalized suggestions, current-year releases,
/// recently played contexts/songs, user collections, and empty-state onboarding.
struct HomeView: View {
    let onOpenSearch: () -> Void
    let onOpenSettings: () -> Void

    @EnvironmentObject private var home: HomeModel
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var playlistTarget: SongActionTarget?
    @State private var actionErrorMessage: String?

    init(
        onOpenSearch: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {}
    ) {
        self.onOpenSearch = onOpenSearch
        self.onOpenSettings = onOpenSettings
    }

    private var quickAccessColumns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(
            repeating: GridItem(.flexible(), spacing: Theme.Spacing.xs, alignment: .top),
            count: count
        )
    }

    private var shouldShowSuggestionsSection: Bool {
        !home.suggestions.isEmpty
            || home.discoveryState == .loading
            || isDiscoveryFailed
    }

    private var isDiscoveryFailed: Bool {
        if case .failed = home.discoveryState { return true }
        return false
    }

    private var discoveryErrorMessage: String? {
        if case let .failed(message) = home.discoveryState { return message }
        return nil
    }

    private var shouldShowQuickAccess: Bool {
        !home.quickAccess.isEmpty || !library.songsById.isEmpty
    }

    /// Prevents "Tus favoritas" from repeating in both "Escuchado recientemente" and "Tus favoritas y playlists".
    private var displayedRecentContexts: [RecentContext] {
        let hasFavoritesInCollections = home.collections.contains { $0.kind == .favorites }
        if hasFavoritesInCollections {
            return home.recentContexts.filter { $0.kind != .favorites }
        }
        return home.recentContexts
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                if shouldShowQuickAccess {
                    quickAccessSection
                }

                if shouldShowSuggestionsSection {
                    suggestionsSection
                }

                if home.isEmpty {
                    emptyStateSection
                }

                if !home.releases.isEmpty {
                    releasesSection
                }

                if !displayedRecentContexts.isEmpty || !home.recentSongs.isEmpty {
                    recentSection
                }

                if !home.collections.isEmpty {
                    collectionsSection
                }
            }
            .padding(.bottom, Theme.Spacing.xl)
        }
        .contentMargins(.top, Theme.Spacing.sm, for: .scrollContent)
        .contentMargins(.bottom, Theme.Spacing.lg, for: .scrollContent)
        .openfyTopScrollEdgeEffect()
        .background(OpenfyScreenBackground())
        .navigationTitle("Inicio")
        .navigationBarTitleDisplayMode(.large)
        .openfyNavigationBarBackground(colors: colors, reduceTransparency: reduceTransparency)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: onOpenSettings) {
                    Image(systemName: "person.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(colors.text)
                }
                .accessibilityLabel("Ajustes")
            }
        }
        .task {
            home.setActiveSongId(playback.current?.songId)
            await home.discover(force: false)
        }
        .onChange(of: playback.current?.songId) { _, newValue in
            home.setActiveSongId(newValue)
        }
        .sheet(item: $playlistTarget) { target in
            AddToPlaylistSheet(target: target)
        }
        .alert(
            "No se pudo completar",
            isPresented: Binding(
                get: { actionErrorMessage != nil },
                set: { if !$0 { actionErrorMessage = nil } }
            )
        ) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(actionErrorMessage ?? "")
        }
    }

    // MARK: - Sections

    private var quickAccessSection: some View {
        let displayedQuickAccess = Array(home.quickAccess.prefix(max(0, Discovery.maxQuickAccess - 1)))

        return LazyVGrid(columns: quickAccessColumns, spacing: Theme.Spacing.xs) {
            ForEach(displayedQuickAccess, id: \.homeKey) { item in
                quickAccessLink(for: item)
            }

            NavigationLink {
                MostPlayedView()
            } label: {
                HomeMostPlayedTile()
            }
            .buttonStyle(HomeCardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Más escuchadas, Tu resumen")
            .accessibilityHint("Abre tus canciones más escuchadas")
        }
        .padding(.horizontal, Theme.Spacing.md)
    }

    private var suggestionsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(alignment: .center, spacing: Theme.Spacing.xs) {
                sectionHeading("Sugerencias para ti")
                    .frame(maxWidth: .infinity, alignment: .leading)

                suggestionsActionControl
            }
            .padding(.horizontal, Theme.Spacing.md)

            if !home.suggestions.isEmpty {
                horizontalRail {
                    ForEach(Array(home.suggestions.enumerated()), id: \.element.videoId) { index, song in
                        HomeSuggestionCard(
                            song: song,
                            isCurrent: playback.current?.songId == SongRecord.youtubeId(song.videoId),
                            onPlay: {
                                playSuggestions(startingAt: index)
                            },
                            onAddToPlaylist: {
                                playlistTarget = .youtube(song)
                            },
                            onError: { message in
                                actionErrorMessage = message
                            }
                        )
                    }
                }
            } else if home.discoveryState == .loading {
                HStack(spacing: Theme.Spacing.sm) {
                    ProgressView()
                        .tint(colors.accent)
                    Text("Buscando sugerencias…")
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(colors.textMuted)
                }
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .padding(.horizontal, Theme.Spacing.md)
                .accessibilityElement(children: .combine)
            } else if let errorMessage = discoveryErrorMessage {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text(errorMessage)
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(colors.textMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    Button("Reintentar") {
                        Task { await home.discover(force: true) }
                    }
                    .font(Theme.Typography.buttonLabel)
                    .foregroundStyle(colors.onAccent)
                    .padding(.horizontal, Theme.Spacing.md)
                    .frame(minHeight: Theme.Size.minTouchTarget)
                    .background(Capsule().fill(colors.accent))
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
        }
    }

    @ViewBuilder
    private var suggestionsActionControl: some View {
        if home.discoveryState == .loading && !home.suggestions.isEmpty {
            ProgressView()
                .tint(colors.accent)
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .accessibilityLabel("Actualizando sugerencias")
        } else if isDiscoveryFailed && !home.suggestions.isEmpty {
            Button("Reintentar") {
                Task { await home.discover(force: true) }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(colors.accentText)
            .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
        } else if home.discoveryState != .loading {
            Button {
                Task { await home.discover(force: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(colors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Actualizar sugerencias")
        }
    }

    private var releasesSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeading("Lanzamientos de \(home.currentYear)")
                .padding(.horizontal, Theme.Spacing.md)

            horizontalRail {
                ForEach(home.releases) { album in
                    NavigationLink(value: DetailModel.Target.album(id: album.id, title: album.title)) {
                        HomeCollectionCard(
                            title: album.title,
                            subtitle: album.artistLine,
                            artwork: album.artwork
                        )
                    }
                    .buttonStyle(HomeCardButtonStyle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(album.artistLine.isEmpty ? album.title : "\(album.title), \(album.artistLine)")
                    .accessibilityHint("Abre el álbum")
                }
            }
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeading("Escuchado recientemente")
                .padding(.horizontal, Theme.Spacing.md)

            horizontalRail {
                if !displayedRecentContexts.isEmpty {
                    ForEach(displayedRecentContexts, id: \.homeKey) { context in
                        contextCardLink(for: context)
                    }
                } else {
                    ForEach(Array(home.recentSongs.enumerated()), id: \.element.id) { index, song in
                        Button {
                            playRecentSongs(startingAt: index)
                        } label: {
                            HomeCollectionCard(
                                title: song.title,
                                subtitle: song.artist,
                                artwork: song.artwork
                            )
                        }
                        .buttonStyle(HomeCardButtonStyle())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(song.artist.isEmpty ? song.title : "\(song.title), \(song.artist)")
                        .accessibilityHint("Toca dos veces para reproducir")
                        .accessibilityAction(named: "Reproducir") {
                            playRecentSongs(startingAt: index)
                        }
                        .contextMenu {
                            SongActionsMenuContent(
                                target: .record(song),
                                onAddToPlaylist: { playlistTarget = .record(song) },
                                onError: { actionErrorMessage = $0 }
                            )
                        }
                    }
                }
            }
        }
    }

    private var collectionsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeading("Tus favoritas y playlists")
                .padding(.horizontal, Theme.Spacing.md)

            horizontalRail {
                ForEach(home.collections, id: \.homeKey) { collection in
                    contextCardLink(for: collection)
                }
            }
        }
    }

    private var emptyStateSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeading("Empieza con tu música")

            Text("Busca canciones o añade música a tu biblioteca para ver sugerencias y accesos rápidos aquí.")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                onOpenSearch()
            } label: {
                Label("Buscar música", systemImage: "magnifyingglass")
                    .font(Theme.Typography.buttonLabel)
                    .foregroundStyle(colors.onAccent)
                    .padding(.horizontal, Theme.Spacing.lg)
                    .frame(minHeight: Theme.Size.minTouchTarget)
                    .background(Capsule().fill(colors.accent))
            }
            .buttonStyle(HomeCardButtonStyle())
            .padding(.top, Theme.Spacing.xxs)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.top, Theme.Spacing.sm)
    }

    // MARK: - Navigation & card helpers

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(Theme.Typography.sectionTitle)
            .foregroundStyle(colors.text)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .accessibilityAddTraits(.isHeader)
    }

    private func horizontalRail<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: Theme.Spacing.sm) {
                content()
            }
            .scrollTargetLayout()
            .padding(.horizontal, Theme.Spacing.md)
        }
        .scrollTargetBehavior(.viewAligned)
    }

    @ViewBuilder
    private func quickAccessLink(for context: RecentContext) -> some View {
        let subtitle = contextSubtitle(context)
        let tile = HomeQuickAccessTile(context: context, subtitle: subtitle)
        let spokenLabel = subtitle.isEmpty ? context.title : "\(context.title), \(subtitle)"

        switch context.kind {
        case .favorites:
            NavigationLink {
                FavoritesView()
            } label: {
                tile
            }
            .buttonStyle(HomeCardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenLabel)
            .accessibilityHint("Abre tus canciones favoritas")

        case .playlist:
            NavigationLink {
                PlaylistDetailView(playlistId: context.id)
            } label: {
                tile
            }
            .buttonStyle(HomeCardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenLabel)
            .accessibilityHint("Abre la lista")

        case .album:
            NavigationLink(value: DetailModel.Target.album(id: context.id, title: context.title)) {
                tile
            }
            .buttonStyle(HomeCardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenLabel)
            .accessibilityHint("Abre el álbum")

        case .artist:
            NavigationLink(value: DetailModel.Target.artist(id: context.id, name: context.title)) {
                tile
            }
            .buttonStyle(HomeCardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenLabel)
            .accessibilityHint("Abre el artista")

        case .song:
            Button {
                playRecentSongContext(context)
            } label: {
                tile
            }
            .buttonStyle(HomeCardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenLabel)
            .accessibilityHint("Toca dos veces para reproducir")
            .accessibilityAction(named: "Reproducir") {
                playRecentSongContext(context)
            }
        }
    }

    @ViewBuilder
    private func contextCardLink(for context: RecentContext) -> some View {
        let subtitle = contextSubtitle(context)
        let card = HomeCollectionCard(
            title: context.title,
            subtitle: subtitle,
            artwork: context.artwork,
            isFavorite: context.kind == .favorites,
            isArtist: context.kind == .artist
        )
        let spokenLabel = subtitle.isEmpty ? context.title : "\(context.title), \(subtitle)"

        switch context.kind {
        case .favorites:
            NavigationLink {
                FavoritesView()
            } label: {
                card
            }
            .buttonStyle(HomeCardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenLabel)
            .accessibilityHint("Abre tus canciones favoritas")

        case .playlist:
            NavigationLink {
                PlaylistDetailView(playlistId: context.id)
            } label: {
                card
            }
            .buttonStyle(HomeCardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenLabel)
            .accessibilityHint("Abre la lista")

        case .album:
            NavigationLink(value: DetailModel.Target.album(id: context.id, title: context.title)) {
                card
            }
            .buttonStyle(HomeCardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenLabel)
            .accessibilityHint("Abre el álbum")

        case .artist:
            NavigationLink(value: DetailModel.Target.artist(id: context.id, name: context.title)) {
                card
            }
            .buttonStyle(HomeCardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenLabel)
            .accessibilityHint("Abre el artista")

        case .song:
            Button {
                playRecentSongContext(context)
            } label: {
                card
            }
            .buttonStyle(HomeCardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenLabel)
            .accessibilityHint("Toca dos veces para reproducir")
            .accessibilityAction(named: "Reproducir") {
                playRecentSongContext(context)
            }
        }
    }

    private func contextSubtitle(_ context: RecentContext) -> String {
        switch context.kind {
        case .playlist:
            return context.subtitle.isEmpty ? "Playlist" : context.subtitle
        case .album:
            return "Álbum"
        case .artist:
            return "Artista"
        case .favorites:
            return songCountText(library.favorites.count)
        case .song:
            return context.subtitle
        }
    }

    // MARK: - Playback actions

    private func playSuggestions(startingAt index: Int) {
        guard home.suggestions.indices.contains(index) else { return }
        let selected = home.suggestions[index]
        let tracks = home.suggestions.map(Track.init(song:))
        recents.record(RecentContext(
            kind: .song,
            id: SongRecord.youtubeId(selected.videoId),
            title: selected.title,
            subtitle: selected.artists.joined(separator: ", "),
            artwork: selected.artwork
        ))
        playback.play(tracks, startAt: index)
    }

    private func playRecentSongs(startingAt index: Int) {
        guard home.recentSongs.indices.contains(index) else { return }
        let selected = home.recentSongs[index]
        let tracks = home.recentSongs.compactMap(\.track)
        guard let trackIndex = tracks.firstIndex(where: { $0.songId == selected.id }) else { return }
        playback.play(tracks, startAt: trackIndex)
    }

    private func playRecentSongContext(_ context: RecentContext) {
        if let record = library.songsById[context.id], let track = record.track {
            playback.play([track], startAt: 0)
            return
        }
        if context.id.hasPrefix("youtube:") {
            let videoId = String(context.id.dropFirst("youtube:".count))
            guard !videoId.isEmpty else { return }
            let artists = context.subtitle.isEmpty ? [] : [context.subtitle]
            let track = Track(
                videoId: videoId,
                title: context.title,
                artists: artists,
                album: nil,
                artwork: context.artwork,
                duration: nil
            )
            playback.play([track], startAt: 0)
        }
    }
}

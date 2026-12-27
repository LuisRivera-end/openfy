import SwiftUI

/// Home screen: equal-height quick access grid, personalized suggestions (with a stable Phase 8
/// Recap insertion slot), current-year releases, recently played contexts/songs, user collections,
/// and empty-state onboarding. The top `OpenfyPageHeader` with settings gear is injected by `RootView`.
struct HomeView: View {
    private enum QuickAccessEntry: Identifiable {
        case context(RecentContext)
        case mostPlayed

        var id: String {
            switch self {
            case let .context(context):
                return context.homeKey
            case .mostPlayed:
                return "system:most-played"
            }
        }
    }

    let onOpenSearch: () -> Void
    let onOpenSettings: () -> Void
    let socialSummary: [String]
    let onOpenFriends: () -> Void

    @EnvironmentObject private var home: HomeModel
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale

    @AppStorage(RecapSeenStore.storageKey) private var seenRecapPeriods = ""

    @State private var playlistTarget: SongActionTarget?
    @State private var actionErrorMessage: String?
    @State private var isImporterPresented = false
    @State private var isImporting = false
    @State private var annualRecap: RecapAnnual?
    @State private var presentedRecap: RecapSummary?

    init(
        onOpenSearch: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        socialSummary: [String] = [],
        onOpenFriends: @escaping () -> Void = {}
    ) {
        self.onOpenSearch = onOpenSearch
        self.onOpenSettings = onOpenSettings
        self.socialSummary = socialSummary
        self.onOpenFriends = onOpenFriends
    }

    private var horizontalPadding: CGFloat {
        OpenfyShellMetrics.headerHorizontalPadding
    }

    private var quickAccessSpacing: CGFloat {
        switch colors.style {
        case .minimal:
            return Theme.Spacing.sm
        case .clay:
            return 10
        case .classic, .glass:
            return Theme.Spacing.xs
        }
    }

    private var quickAccessRowSpacing: CGFloat {
        (colors.style == .minimal || colors.style == .clay) ? 10 : Theme.Spacing.xs
    }

    private var isDiscoveryFailed: Bool {
        if case .failed = home.discoveryState { return true }
        return false
    }

    private var discoveryErrorMessage: String? {
        if case let .failed(message) = home.discoveryState { return message }
        return nil
    }

    /// Home offers the annual Recap only during December of its own year, like the other clients.
    private var homeRecap: RecapSummary? {
        annualRecap?.summary.flatMap { Recap.isHomePeriodEligible($0.periodId) ? $0 : nil }
    }

    private var hasRecapCard: Bool { homeRecap != nil }

    /// Leading Recap card in "Sugerencias para ti" when an annual Recap is available.
    @ViewBuilder
    private var recapLeadingCard: some View {
        if let summary = homeRecap {
            RecapHomeCard(
                summary: summary,
                seen: RecapSeenStore.isSeen(summary.periodId, stored: seenRecapPeriods)
            ) {
                presentedRecap = summary
            }
        }
    }

    private var shouldShowSuggestionsSection: Bool {
        !home.suggestions.isEmpty
            || hasRecapCard
            || home.discoveryState == .loading
            || isDiscoveryFailed
    }

    private var shouldShowQuickAccess: Bool {
        !home.quickAccess.isEmpty || !library.songsById.isEmpty
    }

    private var displayedQuickAccessContexts: [RecentContext] {
        Array(home.quickAccess.prefix(3))
    }

    private var quickAccessEntries: [QuickAccessEntry] {
        displayedQuickAccessContexts.map(QuickAccessEntry.context) + [.mostPlayed]
    }

    /// Prevents "Tus favoritas" from repeating in both "Escuchado recientemente" and "Tus favoritas y playlists".
    private var displayedRecentContexts: [RecentContext] {
        let hasFavoritesInCollections = home.collections.contains { $0.kind == .favorites }
        if hasFavoritesInCollections {
            return home.recentContexts.filter { $0.kind != .favorites }
        }
        return home.recentContexts
    }

    /// Current-year releases deduplicated internally and against adjacent sections
    /// ("Escuchado recientemente" below, and quick access above when suggestions are hidden)
    /// so the same release never appears in two consecutive blocks.
    private var displayedReleases: [YouTubeAlbum] {
        var adjacentAlbumIds = Set<String>()
        var adjacentAlbumSignatures = Set<String>()

        func markAdjacent(albumId: String?, title: String?, artist: String?) {
            if let id = albumId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
                adjacentAlbumIds.insert(id)
            }
            if let title, let artist {
                let normalizedTitle = Discovery.discoveryTitle(title)
                let normalizedArtist = Discovery.discoveryArtist(artist)
                if !normalizedTitle.isEmpty && !normalizedArtist.isEmpty {
                    adjacentAlbumSignatures.insert("\(normalizedArtist)\u{001F}\(normalizedTitle)")
                }
            }
        }

        if !displayedRecentContexts.isEmpty {
            for context in displayedRecentContexts where context.kind == .album {
                markAdjacent(albumId: context.id, title: context.title, artist: context.subtitle)
            }
        } else {
            for song in home.recentSongs {
                markAdjacent(albumId: song.albumId, title: song.album, artist: song.artist)
            }
        }

        if shouldShowQuickAccess && !shouldShowSuggestionsSection {
            for context in displayedQuickAccessContexts where context.kind == .album {
                markAdjacent(albumId: context.id, title: context.title, artist: context.subtitle)
            }
        }

        var seenIds = Set<String>()
        var seenSignatures = Set<String>()
        var filtered: [YouTubeAlbum] = []
        filtered.reserveCapacity(home.releases.count)

        for album in home.releases {
            let trimmedId = album.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedId.isEmpty else { continue }
            let normalizedTitle = Discovery.discoveryTitle(album.title)
            let normalizedArtist = Discovery.discoveryArtist(album.artistLine)
            let signature = "\(normalizedArtist)\u{001F}\(normalizedTitle)"

            if adjacentAlbumIds.contains(trimmedId) { continue }
            if !normalizedArtist.isEmpty && !normalizedTitle.isEmpty && adjacentAlbumSignatures.contains(signature) { continue }
            if !seenIds.insert(trimmedId).inserted { continue }
            if !normalizedArtist.isEmpty && !normalizedTitle.isEmpty && !seenSignatures.insert(signature).inserted { continue }

            filtered.append(album)
        }
        return filtered
    }

    var body: some View {
        let _ = MixStallTrace.shared.redraw("home")
        ScrollView {
            LazyVStack(alignment: .leading, spacing: OpenfyLayout.sectionGap) {
                if !socialSummary.isEmpty {
                    Button(action: onOpenFriends) {
                        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            Label("Amigos", systemImage: "person.2").appFont(.sectionTitle).foregroundStyle(colors.text)
                            ForEach(socialSummary.indices, id: \.self) { index in
                                Text(verbatim: socialSummary[index])
                                    .appFont(.rowSubtitle).foregroundStyle(colors.textMuted).lineLimit(2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, Theme.Spacing.sm)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if shouldShowQuickAccess {
                    quickAccessSection
                }

                if shouldShowSuggestionsSection {
                    suggestionsSection
                }

                if home.isEmpty && !hasRecapCard {
                    emptyStateSection
                }

                if !displayedReleases.isEmpty {
                    releasesSection
                }

                if !displayedRecentContexts.isEmpty || !home.recentSongs.isEmpty {
                    recentSection
                }

                if !home.collections.isEmpty {
                    collectionsSection
                }
            }
            .padding(.top, Theme.Spacing.xs)
            .padding(.bottom, Theme.Spacing.xl)
        }
        .openfyTopScrollEdgeEffect()
        .background(OpenfyScreenBackground())
        .navigationTitle("Inicio")
        .task {
            home.setActiveSongId(playback.current?.songId)
            await home.discover(force: false)
        }
        .task(id: library.listeningRevision) {
            do {
                // Coalesce rapid pause/resume sequences outside the transport gesture.
                if annualRecap != nil { try await Task.sleep(for: .milliseconds(450)) }
                let result = try await RecapRepository.annual(library: library)
                guard !Task.isCancelled else { return }
                annualRecap = result
            } catch {
                guard !Task.isCancelled else { return }
                actionErrorMessage = "No se pudo consultar el historial para tu Recap."
            }
        }
        .onChange(of: playback.current?.songId) { _, newValue in
            MixStallTrace.shared.measure("home.recompute") { home.setActiveSongId(newValue) }
        }
        .importsAudioFiles(isPresented: $isImporterPresented, isImporting: $isImporting)
        .fullScreenCover(item: $presentedRecap) { summary in
            RecapStoryView(summary: summary)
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
        let entries = quickAccessEntries

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: quickAccessRowSpacing) {
                    ForEach(entries) { entry in
                        quickAccessCell(for: entry)
                    }
                }
            } else {
                let rowIndices = stride(from: 0, to: entries.count, by: 2).map { $0 }
                VStack(spacing: quickAccessRowSpacing) {
                    ForEach(rowIndices, id: \.self) { startIndex in
                        let first = entries[startIndex]
                        let second = startIndex + 1 < entries.count ? entries[startIndex + 1] : nil
                        HStack(spacing: quickAccessSpacing) {
                            quickAccessCell(for: first)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)

                            if let second {
                                quickAccessCell(for: second)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                Color.clear
                                    .frame(maxWidth: .infinity)
                                    .accessibilityHidden(true)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.horizontal, horizontalPadding)
    }

    @ViewBuilder
    private func quickAccessCell(for entry: QuickAccessEntry) -> some View {
        switch entry {
        case let .context(item):
            quickAccessLink(for: item)
        case .mostPlayed:
            NavigationLink {
                MostPlayedView()
            } label: {
                HomeMostPlayedTile()
            }
            .buttonStyle(HomeCardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Más reproducidas, Tu resumen")
            .accessibilityHint("Abre tus canciones más escuchadas")
        }
    }

    private var suggestionsHeaderAction: OpenfySectionAction? {
        let hasContent = !home.suggestions.isEmpty || hasRecapCard
        if home.discoveryState == .loading && !hasContent {
            return nil
        }
        if home.discoveryState == .loading {
            return .reload(
                accessibilityLabel: "Actualizando sugerencias",
                isLoading: true,
                action: {}
            )
        }
        if isDiscoveryFailed && hasContent {
            return .custom(title: "Reintentar") {
                Task { await home.discover(force: true) }
            }
        }
        return .reload(
            accessibilityLabel: "Actualizar sugerencias",
            isLoading: false,
            action: {
                Task { await home.discover(force: true) }
            }
        )
    }

    private var suggestionsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            OpenfySectionHeader("Sugerencias para ti", action: suggestionsHeaderAction)
                .padding(.horizontal, horizontalPadding)

            if !home.suggestions.isEmpty || hasRecapCard {
                horizontalRail {
                    recapLeadingCard

                    ForEach(Array(home.suggestions.enumerated()), id: \.element.videoId) { index, song in
                        HomeSuggestionCard(
                            song: song,
                            isCurrent: playback.isCurrent(songId: SongRecord.youtubeId(song.videoId)),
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
                SuggestionRailSkeleton(horizontalPadding: horizontalPadding)
            } else if let errorMessage = discoveryErrorMessage {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text(errorMessage)
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.secondaryForeground)
                        .fixedSize(horizontal: false, vertical: true)

                    OpenfyPill("Reintentar", systemImage: "arrow.clockwise", variant: .primary) {
                        Task { await home.discover(force: true) }
                    }
                }
                .padding(.horizontal, horizontalPadding)
            }
        }
    }

    private var releasesSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            OpenfySectionHeader("Lanzamientos de \(home.currentYear)")
                .padding(.horizontal, horizontalPadding)

            horizontalRail {
                ForEach(displayedReleases) { album in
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
            OpenfySectionHeader("Escuchado recientemente")
                .padding(.horizontal, horizontalPadding)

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
            OpenfySectionHeader("Tus favoritas y playlists")
                .padding(.horizontal, horizontalPadding)

            horizontalRail {
                ForEach(home.collections, id: \.homeKey) { collection in
                    contextCardLink(for: collection)
                }
            }
        }
    }

    private var emptyStateSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            OpenfySectionHeader("Empieza con tu música")

            Text("Busca canciones o añade música a tu biblioteca para ver sugerencias y accesos rápidos aquí.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)
                .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Spacing.xs) { emptyStateActions }
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) { emptyStateActions }
            }
            .padding(.top, Theme.Spacing.xxs)
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.top, Theme.Spacing.sm)
    }

    @ViewBuilder
    private var emptyStateActions: some View {
        OpenfyPill(translated("Buscar música"), systemImage: "magnifyingglass", variant: .primary) {
            onOpenSearch()
        }
        .fixedSize()
        OpenfyPill(
            translated(isImporting ? "Importando archivos…" : "Importar archivos"),
            systemImage: "square.and.arrow.down"
        ) {
            isImporterPresented = true
        }
        .fixedSize()
        .disabled(isImporting)
    }

    private func translated(_ key: String) -> String {
        AppearancePreferences.localized(key, locale: locale)
    }

    // MARK: - Navigation & card helpers

    private func horizontalRail<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: Theme.Spacing.sm) {
                content()
            }
            .scrollTargetLayout()
            .padding(.horizontal, horizontalPadding)
            // Keep vertical headroom so Clay and Glass card shadows never clip inside horizontal scrolls.
            .padding(.vertical, colors.style == .clay ? Theme.Spacing.xs : 2)
        }
        .scrollTargetBehavior(.viewAligned)
    }

    private func artworkKind(for context: RecentContext) -> OpenfyArtworkKind {
        switch context.kind {
        case .favorites:
            return .favorites
        case .playlist:
            if let playlist = library.playlists.first(where: { $0.id == context.id }) {
                var seen = Set<String>()
                var covers: [String] = []
                for entryId in playlist.entryIds {
                    guard let artwork = library.songsById[entryId]?.artwork,
                          !artwork.isEmpty,
                          seen.insert(artwork).inserted else {
                        continue
                    }
                    covers.append(artwork)
                    if covers.count == 4 { break }
                }
                if !covers.isEmpty {
                    return .mosaic(covers)
                }
            }
            if let artwork = context.artwork, !artwork.isEmpty {
                return .remote(artwork)
            }
            return .symbol("music.note.list")
        case .album, .artist, .song:
            return .remote(context.artwork)
        }
    }

    @ViewBuilder
    private func quickAccessLink(for context: RecentContext) -> some View {
        let subtitle = contextSubtitle(context)
        let tile = HomeQuickAccessTile(
            context: context,
            subtitle: subtitle,
            artworkKind: artworkKind(for: context)
        )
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
            artworkKind: artworkKind(for: context),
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

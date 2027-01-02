import SwiftUI

/// Pure deduplication and quick-access helpers shared by `HomePage` and unit tests.
enum MacHomePresentation {
    /// Current-year releases deduplicated internally and against adjacent sections
    /// ("Escuchado recientemente" below, and quick access above when suggestions are hidden),
    /// matching `HomeView.displayedReleases`.
    static func displayedReleases(
        releases: [YouTubeAlbum],
        recentContexts: [RecentContext],
        recentSongs: [SongRecord],
        quickAccess: [RecentContext],
        showsQuickAccess: Bool,
        showsSuggestions: Bool
    ) -> [YouTubeAlbum] {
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

        if !recentContexts.isEmpty {
            for context in recentContexts where context.kind == .album {
                markAdjacent(albumId: context.id, title: context.title, artist: context.subtitle)
            }
        } else {
            for song in recentSongs {
                markAdjacent(albumId: song.albumId, title: song.album, artist: song.artist)
            }
        }

        if showsQuickAccess && !showsSuggestions {
            for context in quickAccess where context.kind == .album {
                markAdjacent(albumId: context.id, title: context.title, artist: context.subtitle)
            }
        }

        var seenIds = Set<String>()
        var seenSignatures = Set<String>()
        var filtered: [YouTubeAlbum] = []
        filtered.reserveCapacity(releases.count)

        for album in releases {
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

    static func displayedRecentContexts(
        recentContexts: [RecentContext],
        collections: [RecentContext]
    ) -> [RecentContext] {
        if collections.contains(where: { $0.kind == .favorites }) {
            return recentContexts.filter { $0.kind != .favorites }
        }
        return recentContexts
    }
}

/// macOS Home page backed directly by iOS's `HomeModel`, `LibraryRepository`, and `RecentContextStore`.
struct HomePage: View {
    private enum RecapBannerColors {
        static let mint = Color(openfyHex: "#6CF5BA")
        static let detail = Color(openfyHex: "#C5E6DC")
        static let ctaDarkText = Color(openfyHex: "#062216")
        static let gradient = [
            Color(openfyHex: "#0D3236"),
            Color(openfyHex: "#14273A"),
            Color(openfyHex: "#211938"),
        ]
        static let seenBorder = Color(openfyHex: "#8CB2FF5C")
    }

    @MainActor
    private final class DerivedCache {
        private struct ReleasesKey: Equatable {
            let releases: [YouTubeAlbum]
            let recentContexts: [RecentContext]
            let recentSongs: [SongRecord]
            let quickAccess: [RecentContext]
            let showsQuickAccess: Bool
            let showsSuggestions: Bool
        }

        private var lastKey: ReleasesKey?
        private var lastReleases: [YouTubeAlbum] = []

        func displayedReleases(
            releases: [YouTubeAlbum],
            recentContexts: [RecentContext],
            recentSongs: [SongRecord],
            quickAccess: [RecentContext],
            showsQuickAccess: Bool,
            showsSuggestions: Bool
        ) -> [YouTubeAlbum] {
            let key = ReleasesKey(
                releases: releases,
                recentContexts: recentContexts,
                recentSongs: recentSongs,
                quickAccess: quickAccess,
                showsQuickAccess: showsQuickAccess,
                showsSuggestions: showsSuggestions
            )
            if let lastKey, lastKey == key {
                return lastReleases
            }
            let computed = MacHomePresentation.displayedReleases(
                releases: releases,
                recentContexts: recentContexts,
                recentSongs: recentSongs,
                quickAccess: quickAccess,
                showsQuickAccess: showsQuickAccess,
                showsSuggestions: showsSuggestions
            )
            lastKey = key
            lastReleases = computed
            return computed
        }
    }

    private enum QuickAccessEntry: Identifiable {
        case context(RecentContext)
        case mostPlayed

        var id: String {
            switch self {
            case let .context(context): return context.homeKey
            case .mostPlayed: return "system:most-played"
            }
        }
    }

    let navigation: MacNavigation

    @EnvironmentObject private var home: HomeModel
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.macOpenImportFiles) private var openImportFiles
    @Environment(\.macPageVisible) private var isPageVisible
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @AppStorage(RecapSeenStore.storageKey) private var seenRecapPeriods = ""

    @State private var annualRecap: RecapAnnual?
    @State private var lastAnnualRevision: Int?
    @State private var eligibleHomeRecap: RecapSummary?
    @State private var derivedCache = DerivedCache()
    @State private var playlistTarget: SongActionTarget?
    @State private var showCreatePlaylist = false
    @State private var newPlaylistName = ""
    @State private var actionErrorMessage: String?

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var cardWidth: CGFloat {
        isNarrow ? 148 : 164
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

    private var shouldShowSuggestions: Bool {
        !home.suggestions.isEmpty
            || home.discoveryState == .loading
            || isDiscoveryFailed
    }

    private var quickAccessEntries: [QuickAccessEntry] {
        Array(home.quickAccess.prefix(3)).map(QuickAccessEntry.context) + [.mostPlayed]
    }

    private var displayedRecentContexts: [RecentContext] {
        MacHomePresentation.displayedRecentContexts(
            recentContexts: home.recentContexts,
            collections: home.collections
        )
    }

    private var syncSubtitle: String? {
        guard let peer = MacServices.shared.link.peers.first(where: { $0.status == .online })
            ?? MacServices.shared.link.peers.first else {
            return nil
        }
        return String(
            format: AppearancePreferences.localized("Sincronizado con %@", locale: locale),
            peer.name
        )
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { actionErrorMessage != nil }, set: { if !$0 { actionErrorMessage = nil } })
    }

    var body: some View {
        let recentContexts = displayedRecentContexts
        let releases = derivedCache.displayedReleases(
            releases: home.releases,
            recentContexts: recentContexts,
            recentSongs: home.recentSongs,
            quickAccess: Array(home.quickAccess.prefix(3)),
            showsQuickAccess: shouldShowQuickAccess,
            showsSuggestions: shouldShowSuggestions
        )

        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 26) {
                PageHeader(
                    title: MacPageFormat.greeting(locale: locale),
                    subtitle: syncSubtitle
                ) {
                    MacActionPill("Crear playlist", systemImage: "plus") {
                        newPlaylistName = ""
                        showCreatePlaylist = true
                    }
                }

                SocialHomeSummary(model: MacServices.shared.social)

                if shouldShowQuickAccess {
                    quickAccessSection
                }

                if let summary = eligibleHomeRecap {
                    recapBanner(summary: summary)
                }

                if shouldShowSuggestions {
                    suggestionsSection
                }

                if home.isEmpty && eligibleHomeRecap == nil {
                    emptyStateSection
                }

                if !releases.isEmpty {
                    releasesSection(releases)
                }

                if !recentContexts.isEmpty || !home.recentSongs.isEmpty {
                    recentSection(recentContexts)
                }

                if !home.collections.isEmpty {
                    collectionsSection
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, isNarrow ? ShellMetrics.pageTopPaddingCompact : ShellMetrics.pageTopPaddingWide)
            .padding(.bottom, bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: isPageVisible) {
            guard isPageVisible else { return }
            home.setActiveSongId(playback.current?.songId)
            await home.discover(force: false)
        }
        .task(id: (isPageVisible && !navigation.expanded) ? library.listeningRevision : -1) {
            guard isPageVisible, !navigation.expanded else { return }
            let revision = library.listeningRevision
            guard lastAnnualRevision != revision || annualRecap == nil else { return }
            do {
                if annualRecap != nil { try await Task.sleep(for: .milliseconds(450)) }
                let result = try await MacRecapCache.annual(library: library)
                guard !Task.isCancelled else { return }
                annualRecap = result
                lastAnnualRevision = revision
                eligibleHomeRecap = result.summary.flatMap { Recap.isHomePeriodEligible($0.periodId) ? $0 : nil }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                actionErrorMessage = AppearancePreferences.localized(
                    "No se pudo consultar el historial para tu Recap.",
                    locale: locale
                )
            }
        }
        .onChange(of: playback.current?.songId) { _, newValue in
            guard isPageVisible else { return }
            home.setActiveSongId(newValue)
        }
        .sheet(item: $playlistTarget) { target in
            AddToPlaylistSheet(target: target)
                .environment(\.openfyColors, colors)
        }
        .alert("Crear playlist", isPresented: $showCreatePlaylist) {
            TextField("Nombre", text: $newPlaylistName)
            Button("Crear") { createPlaylist() }
            Button("Cancelar", role: .cancel) { newPlaylistName = "" }
        } message: {
            Text("Escribe un nombre para tu nueva playlist.")
        }
        .alert("No se pudo completar", isPresented: errorBinding) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(verbatim: actionErrorMessage ?? "")
        }
    }

    // MARK: - Quick Access Grid

    private var quickAccessSection: some View {
        let columnCount = dynamicTypeSize.isAccessibilitySize ? 1 : (isNarrow ? 2 : 4)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: columnCount)

        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(quickAccessEntries) { entry in
                quickAccessTile(for: entry)
            }
        }
    }

    @ViewBuilder
    private func quickAccessTile(for entry: QuickAccessEntry) -> some View {
        switch entry {
        case .mostPlayed:
            OpenfyTile(
                artwork: .symbol("headphones"),
                title: AppearancePreferences.localized("Más reproducidas", locale: locale),
                subtitle: AppearancePreferences.localized("Tu historial de escucha", locale: locale)
            ) {
                navigation.select(.mostPlayed)
            }
            .accessibilityHint(Text("Abre tus canciones más escuchadas"))

        case let .context(context):
            OpenfyTile(
                artwork: artworkKind(for: context),
                title: context.title,
                subtitle: contextSubtitle(context)
            ) {
                openContext(context)
            }
            .accessibilityHint(Text(contextAccessibilityHint(for: context)))
        }
    }

    // MARK: - Wide Recap Banner

    private func recapBanner(summary: RecapSummary) -> some View {
        let seen = RecapSeenStore.isSeen(summary.periodId, stored: seenRecapPeriods)
        let yearLabel = RecapStoryFormat.readySubject(for: summary.periodId)
        let covers = RecapStoryFormat.coverURLs(from: summary, max: 4)
        let topArtists = summary.top.artists.prefix(2).map(\.name).joined(separator: ", ")
        let minutesText = String(
            format: AppearancePreferences.localized("%@ min escuchados", locale: locale),
            RecapStoryFormat.minutes(summary.totals.listenedMs)
        )
        let detailLine = topArtists.isEmpty ? minutesText : "\(minutesText) · \(topArtists)"
        let ctaKey: LocalizedStringKey = seen ? "Volver a ver" : "Ver resumen"
        let ctaLocalized = AppearancePreferences.localized(seen ? "Volver a ver" : "Ver resumen", locale: locale)
        let titleLocalized = String(
            format: AppearancePreferences.localized("Tu resumen %@", locale: locale),
            yearLabel
        )
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)

        return Button {
            seenRecapPeriods = RecapSeenStore.markingSeen(summary.periodId, stored: seenRecapPeriods)
            MacServices.shared.windows?.openRecap(summary.periodId)
        } label: {
            HStack(spacing: 16) {
                OpenfyArtwork(
                    kind: covers.isEmpty ? .symbol("sparkles") : .mosaic(covers),
                    resolutionSize: 64,
                    cornerRadius: colors.radii.art
                )
                .frame(width: 64, height: 64)

                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: String(
                        format: AppearancePreferences.localized("Mejores momentos · %@", locale: locale),
                        yearLabel
                    ))
                    .appFont(.caption.weight(.semibold))
                    .foregroundStyle(RecapBannerColors.mint)
                    .lineLimit(1)

                    Text(verbatim: titleLocalized)
                        .openfyFont(.titleMedium)
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(verbatim: detailLine)
                        .appFont(.footnote.monospacedDigit())
                        .foregroundStyle(RecapBannerColors.detail)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(ctaKey)
                    .appFont(.footnote.weight(.bold))
                    .foregroundStyle(seen ? .white : RecapBannerColors.ctaDarkText)
                    .padding(.horizontal, 16)
                    .frame(height: 34)
                    .background(
                        Capsule().fill(seen ? Color.white.opacity(0.12) : RecapBannerColors.mint)
                    )
                    .overlay {
                        if seen {
                            Capsule().strokeBorder(Color.white.opacity(0.4), lineWidth: 1)
                        }
                    }
            }
            .padding(14)
            .background(
                LinearGradient(
                    colors: RecapBannerColors.gradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    seen ? RecapBannerColors.seenBorder : RecapBannerColors.mint.opacity(0.65),
                    lineWidth: 1.25
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(HomeCardButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(titleLocalized), \(detailLine), \(ctaLocalized)"))
        .accessibilityHint(Text("Abre la historia de tu resumen anual"))
        .accessibilityIdentifier("openfy.home.recapCard")
    }

    // MARK: - Suggestions Section

    private var suggestionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !home.suggestions.isEmpty {
                MacHorizontalRail(
                    title: AppearancePreferences.localized("Sugerencias para ti", locale: locale),
                    items: home.suggestions,
                    spacing: 14,
                    stepCount: isNarrow ? 2 : 3
                ) {
                    suggestionsRefreshButton
                } card: { song in
                    let index = home.suggestions.firstIndex(where: { $0.videoId == song.videoId }) ?? 0
                    suggestionCard(song: song, index: index)
                }
            } else if home.discoveryState == .loading {
                Text("Sugerencias para ti")
                    .openfyFont(.titleLarge)
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)
                SuggestionRailSkeleton(horizontalPadding: 0)
            } else if let errorMessage = discoveryErrorMessage {
                HStack(spacing: 12) {
                    Text("Sugerencias para ti")
                        .openfyFont(.titleLarge)
                        .foregroundStyle(colors.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: errorMessage)
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.secondaryForeground)
                    MacActionPill("Reintentar", systemImage: "arrow.clockwise", style: .primary) {
                        Task { await home.discover(force: true) }
                    }
                }
            }
        }
    }

    private var suggestionsRefreshButton: some View {
        let isLoading = home.discoveryState == .loading
        let labelKey = isDiscoveryFailed ? "Reintentar" : "Actualizar"
        return Button {
            Task { await home.discover(force: true) }
        } label: {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(colors.accent)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(LocalizedStringKey(labelKey))
                    .appFont(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(colors.text)
            .padding(.horizontal, 12)
            .frame(height: ShellMetrics.minClickTarget)
            .openfySurface(.control, cornerRadius: colors.style == .minimal ? 8 : 999)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .disabled(isLoading)
        .accessibilityLabel(Text("Actualizar sugerencias"))
    }

    private func suggestionCard(song: YouTubeSong, index: Int) -> some View {
        let artistLine = song.artists.joined(separator: ", ")
        let target = SongActionTarget.youtube(song)
        let isCurrent = playback.isCurrent(songId: SongRecord.youtubeId(song.videoId))

        return ZStack(alignment: .topTrailing) {
            OpenfyCard(
                artwork: .remote(song.artwork),
                title: song.title,
                subtitle: artistLine,
                isCircular: false,
                width: cardWidth
            ) {
                playSuggestions(startingAt: index)
            }
            .accessibilityValue(isCurrent ? Text("Reproduciendo") : Text(verbatim: ""))

            if isCurrent {
                Image(systemName: "waveform")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(colors.onAccent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
                            .fill(colors.accent)
                    )
                    .padding(8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .contextMenu {
            SongActionsMenuContent(
                target: target,
                onAddToPlaylist: { playlistTarget = target },
                onError: { actionErrorMessage = $0 }
            )
        }
    }

    // MARK: - Releases, Recents & Collections Rails

    private func releasesSection(_ releases: [YouTubeAlbum]) -> some View {
        MacHorizontalRail(
            title: String(
                format: AppearancePreferences.localized("Lanzamientos de %lld", locale: locale),
                home.currentYear
            ),
            items: releases,
            spacing: 14,
            stepCount: isNarrow ? 2 : 3
        ) { album in
            OpenfyCard(
                artwork: .remote(album.artwork),
                title: album.title,
                subtitle: album.artistLine,
                isCircular: false,
                width: cardWidth
            ) {
                navigation.open(.detail(.album(id: album.id, title: album.title)))
            }
            .accessibilityHint("Abre el álbum")
        }
    }

    private func recentSection(_ recentContexts: [RecentContext]) -> some View {
        Group {
            if !recentContexts.isEmpty {
                let items = recentContexts.map { IdentifiableContext(context: $0) }
                MacHorizontalRail(
                    title: AppearancePreferences.localized("Escuchado recientemente", locale: locale),
                    items: items,
                    spacing: 14,
                    stepCount: isNarrow ? 2 : 3
                ) { entry in
                    contextCard(for: entry.context)
                }
            } else {
                MacHorizontalRail(
                    title: AppearancePreferences.localized("Escuchado recientemente", locale: locale),
                    items: home.recentSongs,
                    spacing: 14,
                    stepCount: isNarrow ? 2 : 3
                ) { song in
                    let index = home.recentSongs.firstIndex(where: { $0.id == song.id }) ?? 0
                    OpenfyCard(
                        artwork: .remote(song.artwork),
                        title: song.title,
                        subtitle: song.artist,
                        isCircular: false,
                        width: cardWidth
                    ) {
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

    private var collectionsSection: some View {
        let items = home.collections.map { IdentifiableContext(context: $0) }
        return MacHorizontalRail(
            title: AppearancePreferences.localized("Tus favoritas y playlists", locale: locale),
            items: items,
            spacing: 14,
            stepCount: isNarrow ? 2 : 3
        ) { entry in
            contextCard(for: entry.context)
        }
    }

    private func contextCard(for context: RecentContext) -> some View {
        OpenfyCard(
            artwork: artworkKind(for: context),
            title: context.title,
            subtitle: contextSubtitle(context),
            isCircular: context.kind == .artist,
            width: cardWidth
        ) {
            openContext(context)
        }
        .accessibilityHint(Text(contextAccessibilityHint(for: context)))
    }

    // MARK: - Empty State (F002)

    private var emptyStateSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "headphones")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(colors.accent)
                .accessibilityHidden(true)

            Text("Empieza con tu música")
                .openfyFont(.headlineMedium)
                .foregroundStyle(colors.text)
                .accessibilityAddTraits(.isHeader)

            Text("Importa tus archivos locales o trae tu biblioteca, playlists e historial desde tu iPhone en la red local.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)
                .frame(maxWidth: ShellMetrics.readableMaxWidth, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                MacActionPill("Buscar música", systemImage: "magnifyingglass", style: .primary) {
                    navigation.focusSearch()
                }

                MacActionPill("Importar archivos", systemImage: "square.and.arrow.down") {
                    openImportFiles()
                }

                MacActionPill("Traer desde el iPhone", systemImage: "iphone.and.arrow.forward.outward") {
                    MacServices.shared.windows?.openSettings(.devices)
                }
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .openfySurface(.surface, cornerRadius: colors.radii.card)
    }

    // MARK: - Helpers & Actions

    private struct IdentifiableContext: Identifiable {
        let context: RecentContext
        var id: String { context.homeKey }
    }

    private func artworkKind(for context: RecentContext) -> OpenfyArtworkKind {
        switch context.kind {
        case .favorites:
            return .favorites
        case .playlist:
            if let playlist = library.playlists.first(where: { $0.id == context.id }) {
                let covers = MacPlaylistCache.mosaicCovers(
                    for: playlist,
                    songsById: library.songsById,
                    songRevision: library.songRevision
                )
                if !covers.isEmpty { return .mosaic(covers) }
            }
            if let artwork = context.artwork, !artwork.isEmpty { return .remote(artwork) }
            return .symbol("music.note.list")
        case .album, .artist, .song:
            return .remote(context.artwork)
        }
    }

    private func contextSubtitle(_ context: RecentContext) -> String {
        switch context.kind {
        case .playlist:
            return context.subtitle.isEmpty
                ? AppearancePreferences.localized("Playlist", locale: locale)
                : context.subtitle
        case .album:
            return AppearancePreferences.localized("Álbum", locale: locale)
        case .artist:
            return AppearancePreferences.localized("Artista", locale: locale)
        case .favorites:
            return MacPageFormat.songCount(library.favorites.count, locale: locale)
        case .song:
            return context.subtitle
        }
    }

    private func contextAccessibilityHint(for context: RecentContext) -> LocalizedStringKey {
        switch context.kind {
        case .favorites: return "Abre tus canciones favoritas"
        case .playlist: return "Abre la lista"
        case .album: return "Abre el álbum"
        case .artist: return "Abre el artista"
        case .song: return "Reproduce la canción"
        }
    }

    private func openContext(_ context: RecentContext) {
        switch context.kind {
        case .favorites:
            navigation.select(.favorites)
        case .playlist:
            navigation.select(.playlist(context.id))
        case .album:
            navigation.open(.detail(.album(id: context.id, title: context.title)))
        case .artist:
            navigation.open(.detail(.artist(id: context.id, name: context.title)))
        case .song:
            playRecentSongContext(context)
        }
    }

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

    private func createPlaylist() {
        let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            actionErrorMessage = AppearancePreferences.localized("Escribe un nombre para la playlist.", locale: locale)
            return
        }
        do {
            let created = try library.createPlaylist(name: trimmed)
            newPlaylistName = ""
            navigation.select(.playlist(created.id))
        } catch {
            actionErrorMessage = libraryErrorMessage(error)
        }
    }
}

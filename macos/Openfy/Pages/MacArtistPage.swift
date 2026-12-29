import SwiftUI

/// macOS Artist detail page with full-bleed banner reaching beneath the transparent toolbar
/// and bleeding behind the sidebar, dynamic scroll toolbar wash, centered name, circular action triad,
/// 2-column popular tracks + latest release layout, discography/all-songs links, music videos, and similar artists.
struct MacArtistPage: View {
    @ObservedObject var model: DetailModel
    let navigation: MacNavigation

    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.macPageVisible) private var isPageVisible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    @State private var artistTheme: ArtistThemeColors = ArtistTheme.neutral
    @State private var toolbarWashOpacity: Double = 0
    @State private var showBiographySheet = false
    @State private var showDownloadConfirmation = false
    @State private var pendingDownloadCount = 0
    @State private var playlistTarget: SongActionTarget?
    @State private var errorMessage: String?

    private var artistId: String {
        if case let .artist(id, _) = model.target { return id }
        return ""
    }

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var heroSource: String? {
        model.banner ?? model.artwork
    }

    private var activeColors: OpenfyColors {
        colors.resolvedArtistTintedDark(artistTheme)
    }

    private var hasDownloadedArtistSong: Bool {
        model.songs.contains { song in
            let id = SongRecord.youtubeId(song.videoId)
            return library.songsById[id]?.offlineReady == true
                || library.downloads[id]?.downloadState == .ready
        }
    }

    private var artistMotionAlbums: [String] {
        (model.albums + model.singles)
            .map(\.title)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var downloadablePopularSongs: [YouTubeSong] {
        model.songs.filter { song in
            let id = SongRecord.youtubeId(song.videoId)
            let isReady = library.songsById[id]?.offlineReady == true
                || library.downloads[id]?.downloadState == .ready
            return !isReady
        }
    }

    private var shareURL: URL? {
        let trimmed = artistId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        return URL(string: "https://music.youtube.com/channel/\(encoded)")
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    var body: some View {
        let active = activeColors
        let bottomColor = (active.style == .clay || active.style == .minimal) ? active.bg : artistTheme.deepColor
        let songIds = Set(model.songs.map { SongRecord.youtubeId($0.videoId) })

        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 26) {
                artistHero(colors: active, songIds: songIds)

                VStack(alignment: .leading, spacing: 26) {
                    if model.isLoading && !model.hasLoaded {
                        DetailLoadingSkeleton(kind: .artist)
                    } else if let error = model.errorMessage, !model.hasLoaded {
                        DetailErrorState(message: error) {
                            Task { await model.load() }
                        }
                    } else {
                        artistSections(colors: active)
                    }
                }
                .padding(.horizontal, horizontalPadding)
            }
            .padding(.bottom, bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.openfyColors, active)
        .macVisibleDetailSurface(
            isVisible: isPageVisible,
            kind: .artist,
            colors: active,
            bottomColor: bottomColor,
            sidebarBleedColor: artistTheme.baseColor,
            toolbarOverlay: true,
            toolbarWashOpacity: toolbarWashOpacity
        )
        .task {
            if !model.hasLoaded && !model.isLoading {
                await model.load()
            }
        }
        .task(id: heroSource ?? "neutral") {
            if let cached = ArtistTheme.cached(for: heroSource) {
                artistTheme = cached
                return
            }
            let computed = await ArtistTheme.extract(fromArtwork: heroSource)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                artistTheme = computed
            } else {
                withAnimation(.easeInOut(duration: 0.25)) {
                    artistTheme = computed
                }
            }
        }
        .sheet(isPresented: $showBiographySheet) {
            if let biography = model.descriptionText {
                DetailDescriptionSheet(
                    heading: AppearancePreferences.localized("Acerca de", locale: locale),
                    subjectTitle: model.title,
                    artwork: model.artwork ?? model.banner,
                    isCircularArtwork: true,
                    text: biography,
                    attribution: nil
                )
                .environment(\.openfyColors, active)
            }
        }
        .sheet(item: $playlistTarget) { target in
            AddToPlaylistSheet(target: target)
                .environment(\.openfyColors, active)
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
                for song in downloadablePopularSongs { downloads.enqueue(song) }
            }
            Button("Cancelar", role: .cancel) {}
        }
        .alert("No se pudo completar", isPresented: errorBinding) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
    }

    // MARK: - Full-Bleed Artist Hero Banner

    private func artistHero(colors active: OpenfyColors, songIds: Set<String>) -> some View {
        let heroHeight: CGFloat = isNarrow ? 214 : 264
        let baseFadeColor = active.style == .clay ? active.bg : artistTheme.baseColor
        let artistName = model.title.trimmingCharacters(in: .whitespacesAndNewlines)

        return ZStack(alignment: .bottom) {
            if model.isLoading && !model.hasLoaded && heroSource == nil {
                active.raised
                    .frame(maxWidth: .infinity)
                    .frame(height: heroHeight)
            } else {
                GeometryReader { proxy in
                    ZStack {
                        ArtworkView(
                            source: heroSource,
                            resolution: .large,
                            cornerRadius: 0,
                            isCircular: false,
                            aspectRatio: max(1.0, proxy.size.width / max(proxy.size.height, 1))
                        )
                        .frame(width: proxy.size.width, height: proxy.size.height)

                        if !artistName.isEmpty {
                            MotionArtworkOverlay(
                                artist: artistName,
                                album: nil,
                                artistAlbums: artistMotionAlbums,
                                isPlaying: true,
                                isDownloaded: hasDownloadedArtistSong
                            )
                            .windowScenePhase()
                        }
                    }
                    .clipped()
                }
                .frame(height: heroHeight)
            }

            // Top scrim for toolbar readability
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [active.scrim.opacity(0.55), active.scrim.opacity(0.18), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 88)
                Spacer(minLength: 0)
            }
            .frame(height: heroHeight)
            .allowsHitTesting(false)

            // Bottom gradient dissolving cleanly into artist page base
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: baseFadeColor.opacity(0.35), location: 0.50),
                    .init(color: baseFadeColor.opacity(0.88), location: 0.84),
                    .init(color: baseFadeColor, location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: heroHeight)
            .allowsHitTesting(false)

            // Centered artist name + circular action triad
            VStack(spacing: 14) {
                Text(verbatim: model.title)
                    .appFont(Theme.Typography(size: isNarrow ? 30 : 40, relativeTo: .largeTitle, emphasis: .bold))
                    .foregroundStyle(active.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, horizontalPadding)
                    .accessibilityAddTraits(.isHeader)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.frame(in: .scrollView).maxY
                    } action: { maxY in
                        let threshold = ShellMetrics.toolbarHeight + 12
                        let next: Double = maxY <= threshold ? 1 : (maxY < threshold + 48 ? Double((threshold + 48 - maxY) / 48) : 0)
                        if abs(next - toolbarWashOpacity) > 0.04 {
                            toolbarWashOpacity = min(max(next, 0), 1)
                        }
                    }

                artistCircularTriad(colors: active, songIds: songIds)
            }
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity)
        .frame(height: heroHeight)
        .clipped()
    }

    private func artistCircularTriad(colors active: OpenfyColors, songIds: Set<String>) -> some View {
        let isPlaceholder = !model.hasLoaded && model.errorMessage == nil
        let canPlay = !model.songs.isEmpty && !isPlaceholder
        let canShuffle = model.songs.count > 1 && !isPlaceholder
        let hasBio = model.descriptionText != nil
        let sideSize: CGFloat = isNarrow ? 34 : 38
        let playSize: CGFloat = isNarrow ? 44 : 50

        return HStack(spacing: 14) {
            if hasBio {
                let aboutLabel = String(
                    format: AppearancePreferences.localized("Acerca de %@", locale: locale),
                    model.title
                )
                Button { showBiographySheet = true } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(active.text)
                        .frame(width: sideSize, height: sideSize)
                        .openfySurface(.control, cornerRadius: sideSize / 2)
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .help(Text(verbatim: aboutLabel))
                .accessibilityLabel(Text(verbatim: aboutLabel))
            }

            MacPlayingScope(songIds: songIds) { isPlaying in
                Button {
                    if isPlaying { playback.pause() } else { playAll(shuffled: false) }
                } label: {
                    let bg: Color = active.style == .clay || active.style == .minimal ? active.accent : active.overlay
                    let ink: Color = active.style == .clay || active.style == .minimal ? active.onAccent : artistTheme.deepColor
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: isNarrow ? 18 : 20, weight: .bold))
                        .foregroundStyle(canPlay ? ink : active.textMuted)
                        .offset(x: isPlaying ? 0 : 1.5)
                        .frame(width: playSize, height: playSize)
                        .background(Circle().fill(canPlay ? bg : active.raised))
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .disabled(!canPlay)
                .accessibilityLabel(isPlaying ? Text("Pausar") : Text("Reproducir"))
            }

            Button { playAll(shuffled: true) } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(canShuffle ? active.text : active.textMuted)
                    .frame(width: sideSize, height: sideSize)
                    .openfySurface(.control, cornerRadius: sideSize / 2)
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .disabled(!canShuffle)
            .help("Aleatorio")
            .accessibilityLabel(Text("Aleatorio"))

            Menu {
                MacOnDemandMenu {
                    if !model.songs.isEmpty {
                        let pending = downloadablePopularSongs.count
                        Button {
                            handleDownloadPopularTap()
                        } label: {
                            Label(
                                pending == 0
                                    ? LocalizedStringKey("Ya descargadas")
                                    : LocalizedStringKey("Descargar populares"),
                                systemImage: pending == 0 ? "checkmark.circle" : "arrow.down.to.line"
                            )
                        }
                        .disabled(pending == 0)

                        Button("Reproducir a continuación", systemImage: "text.insert") {
                            recordRecentContext()
                            playback.userPlayNext(model.songs.map(Track.init(song:)))
                        }
                        Button("Añadir a la cola", systemImage: "text.append") {
                            recordRecentContext()
                            playback.userAddToQueue(model.songs.map(Track.init(song:)))
                        }
                    }
                    if let url = shareURL {
                        Divider()
                        Button("Compartir", systemImage: "square.and.arrow.up") {
                            PlatformActions.share([url])
                        }
                    }
                    if hasBio {
                        Button {
                            showBiographySheet = true
                        } label: {
                            Label {
                                Text(verbatim: String(
                                    format: AppearancePreferences.localized("Acerca de %@", locale: locale),
                                    model.title
                                ))
                            } icon: {
                                Image(systemName: "info.circle")
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(active.text)
                    .frame(width: sideSize, height: sideSize)
                    .openfySurface(.control, cornerRadius: sideSize / 2)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .frame(width: sideSize, height: sideSize)
            .disabled(isPlaceholder)
            .accessibilityLabel(Text("Opciones del artista"))
        }
    }

    // MARK: - Content Sections

    @ViewBuilder
    private func artistSections(colors active: OpenfyColors) -> some View {
        // 1 + 2: Latest Release & Popular Songs side by side on wide (>= 1000 pt)
        if model.latestRelease != nil || !model.songs.isEmpty {
            if !isNarrow, let latest = model.latestRelease, !model.songs.isEmpty {
                HStack(alignment: .top, spacing: 22) {
                    latestReleaseSection(latest, colors: active)
                        .frame(width: 224, alignment: .leading)
                    popularSongsSection(colors: active)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                if let latest = model.latestRelease {
                    latestReleaseSection(latest, colors: active)
                }
                if !model.songs.isEmpty {
                    popularSongsSection(colors: active)
                }
            }
        }

        // 3: Álbumes
        if !model.albums.isEmpty {
            releaseRail(
                title: AppearancePreferences.localized("Álbumes", locale: locale),
                releases: model.albums,
                showsDiscographyLink: true
            )
        }

        // 4: Singles y EPs
        if !model.singles.isEmpty {
            releaseRail(
                title: AppearancePreferences.localized("Singles y EPs", locale: locale),
                releases: model.singles,
                showsDiscographyLink: model.albums.isEmpty
            )
        }

        // 5: Music Videos
        if !artistId.isEmpty {
            MacMusicVideoResults(mode: .artistShelf(artistId: artistId))
                .id(artistId)
                .environment(\.openfyColors, active)
        }

        // 6: Fans también escuchan
        if !model.similarArtists.isEmpty {
            MacHorizontalRail(
                title: AppearancePreferences.localized("Fans también escuchan", locale: locale),
                items: model.similarArtists,
                spacing: 16,
                stepCount: isNarrow ? 2 : 3
            ) { artist in
                OpenfyCard(
                    artwork: .remote(artist.artwork),
                    title: artist.name,
                    isCircular: true,
                    width: isNarrow ? 112 : 138
                ) {
                    navigation.open(.detail(.artist(id: artist.id, name: artist.name)))
                }
                .accessibilityHint("Abre el perfil del artista")
            }
        }

        if model.songs.isEmpty && model.albums.isEmpty && model.singles.isEmpty {
            Text("Aún no hay canciones")
                .openfyFont(.bodyMedium)
                .foregroundStyle(active.secondaryForeground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
        }
    }

    private func latestReleaseSection(_ latest: ArtistLatestRelease, colors active: OpenfyColors) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Último lanzamiento")
                .openfyFont(.titleMedium)
                .foregroundStyle(active.text)
                .accessibilityAddTraits(.isHeader)

            Button {
                navigation.open(.detail(.album(id: latest.album.id, title: latest.album.title)))
            } label: {
                HStack(spacing: 12) {
                    ArtworkView(
                        source: latest.album.artwork,
                        resolution: .sized(68),
                        cornerRadius: active.radii.art
                    )
                    .frame(width: 68, height: 68)

                    VStack(alignment: .leading, spacing: 3) {
                        if let year = latest.album.year {
                            Text(verbatim: String(year))
                                .appFont(.caption.monospacedDigit())
                                .foregroundStyle(active.secondaryForeground)
                        }
                        Text(verbatim: latest.album.title)
                            .appFont(.footnote.weight(.semibold))
                            .foregroundStyle(active.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(LocalizedStringKey(latest.kindLabel))
                            .appFont(.caption)
                            .foregroundStyle(active.secondaryForeground)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .openfySurface(.surface, cornerRadius: active.radii.card)
                .contentShape(RoundedRectangle(cornerRadius: active.radii.card, style: .continuous))
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel(
                Text(verbatim: String(
                    format: AppearancePreferences.localized("Último lanzamiento: %@", locale: locale),
                    latest.album.title
                ))
            )
        }
    }

    private func popularSongsSection(colors active: OpenfyColors) -> some View {
        let displayed = Array(model.songs.prefix(isNarrow ? 5 : 6))
        let columns = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: isNarrow ? 1 : 2)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    navigation.open(.artistAllSongs(id: artistId, name: model.title))
                } label: {
                    HStack(spacing: 4) {
                        Text("Canciones populares")
                            .openfyFont(.titleMedium)
                            .foregroundStyle(active.text)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(active.secondaryForeground)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 8)

                Button("Ver todas las canciones") {
                    navigation.open(.artistAllSongs(id: artistId, name: model.title))
                }
                .buttonStyle(.plain)
                .appFont(.footnote.weight(.semibold))
                .foregroundStyle(active.accentText)
            }

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(displayed.enumerated()), id: \.element.videoId) { index, song in
                    ArtistPopularSongCell(
                        song: song,
                        isCurrent: playback.isCurrent(songId: SongRecord.youtubeId(song.videoId)),
                        onPlay: {
                            recordRecentContext()
                            playback.play(model.songs.map(Track.init(song:)), startAt: index, context: model.title, origin: recentContext)
                        },
                        onAddToPlaylist: { playlistTarget = .youtube(song) },
                        onError: { errorMessage = $0 }
                    )
                }
            }

            if model.hasMoreSongs {
                Button {
                    Task { await model.loadMoreArtistSongs() }
                } label: {
                    HStack(spacing: 6) {
                        if model.isLoadingMoreSongs {
                            ProgressView().controlSize(.small).tint(active.accent)
                        }
                        Text("Ver más canciones")
                            .appFont(.footnote.weight(.semibold))
                            .foregroundStyle(active.accentText)
                    }
                    .frame(minHeight: ShellMetrics.minClickTarget)
                }
                .buttonStyle(.plain)
                .disabled(model.isLoadingMoreSongs)
            }
        }
    }

    private func releaseRail(title: String, releases: [YouTubeAlbum], showsDiscographyLink: Bool) -> some View {
        MacHorizontalRail(
            title: title,
            items: releases,
            spacing: 16,
            stepCount: isNarrow ? 2 : 3
        ) {
            if showsDiscographyLink {
                Button {
                    navigation.open(.artistDiscography(id: artistId, name: model.title))
                } label: {
                    HStack(spacing: 3) {
                        Text("Ver discografía")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .appFont(.footnote.weight(.semibold))
                    .foregroundStyle(activeColors.accentText)
                }
                .buttonStyle(.plain)
            }
        } card: { release in
            OpenfyCard(
                artwork: .remote(release.artwork),
                title: release.title,
                subtitle: release.year.map(String.init),
                isCircular: false,
                width: isNarrow ? 140 : 158
            ) {
                navigation.open(.detail(.album(id: release.id, title: release.title)))
            }
            .accessibilityHint("Abre el lanzamiento")
        }
    }

    // MARK: - Actions

    private var recentContext: RecentContext? {
        guard case let .artist(id, _) = model.target else { return nil }
        return RecentContext(
            kind: .artist,
            id: id,
            title: model.title,
            subtitle: "Artista",
            artwork: model.artwork
        )
    }

    private func recordRecentContext() {
        if let recentContext { recents.record(recentContext) }
    }

    private func playAll(shuffled: Bool) {
        guard !model.songs.isEmpty else { return }
        recordRecentContext()
        let tracks = model.songs.map(Track.init(song:))
        if shuffled {
            playback.playShuffled(tracks, context: model.title, origin: recentContext)
        } else {
            playback.play(tracks, startAt: 0, context: model.title, origin: recentContext)
        }
    }

    private func handleDownloadPopularTap() {
        let pending = downloadablePopularSongs
        guard !pending.isEmpty else { return }
        if pending.count > 10 {
            pendingDownloadCount = pending.count
            showDownloadConfirmation = true
        } else {
            for song in pending { downloads.enqueue(song) }
        }
    }
}

private struct ArtistPopularSongCell: View {
    let song: YouTubeSong
    let isCurrent: Bool
    let onPlay: () -> Void
    let onAddToPlaylist: () -> Void
    let onError: (String) -> Void

    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.openfyColors) private var colors
    @State private var isHovered = false

    private var songId: String { SongRecord.youtubeId(song.videoId) }
    private var isFavorite: Bool { library.favoriteIds.contains(songId) }
    private var isDownloaded: Bool {
        library.songsById[songId]?.offlineReady == true || library.downloadRow(songId)?.downloadState == .ready
    }

    private var metaLine: String {
        var parts: [String] = []
        if let album = song.album, !album.isEmpty { parts.append(album) }
        if let duration = song.duration, duration.isFinite, duration > 0 {
            parts.append(Theme.TimeFormat.mmss(duration))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            ArtworkView(
                source: song.artwork,
                resolution: .sized(38),
                cornerRadius: colors.style == .minimal ? 4 : 7
            )
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(verbatim: song.title)
                        .appFont(Theme.Typography(size: 13, relativeTo: .body, emphasis: isCurrent ? .semibold : .medium))
                        .foregroundStyle(isCurrent ? colors.accentText : colors.text)
                        .lineLimit(1)
                    if isDownloaded {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(colors.accent)
                            .accessibilityLabel(Text("Descargada"))
                    }
                }
                if !metaLine.isEmpty {
                    Text(verbatim: metaLine)
                        .appFont(.caption.monospacedDigit())
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                do { try library.toggleFavorite(song) }
                catch { onError(libraryErrorMessage(error)) }
            } label: {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isFavorite ? colors.accent : colors.secondaryForeground)
                    .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFavorite ? Text("Quitar de favoritas") : Text("Añadir a favoritas"))

            SongMoreButton(
                target: .youtube(song),
                onAddToPlaylist: onAddToPlaylist,
                onError: onError
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: colors.radii.row, style: .continuous)
                .fill(isHovered ? colors.overlay.opacity(0.08) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onPlay() }
        .onHover { isHovered = $0 }
        .contextMenu {
            SongActionsMenuContent(
                target: .youtube(song),
                onAddToPlaylist: onAddToPlaylist,
                onError: onError
            )
        }
    }
}

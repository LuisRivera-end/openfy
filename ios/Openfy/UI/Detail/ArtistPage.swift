import SwiftUI
import UIKit

/// Artist detail page with artwork-derived always-dark tinting, full-bleed faded hero,
/// centered artist heading, circular action triad + sheet menu, strict section ordering,
/// and viewport-locked layout preventing horizontal overflow.
struct ArtistDetailPage: View {
    @ObservedObject var model: DetailModel

    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyDockHeight) private var dockHeight
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var artistTheme: ArtistThemeColors = ArtistTheme.neutral
    @State private var isHeaderScrolled = false
    @State private var showBiographySheet = false
    @State private var showOptionsSheet = false
    @State private var showDownloadConfirmation = false
    @State private var errorMessage: String?

    private var artistId: String {
        if case let .artist(id, _) = model.target { return id }
        return ""
    }

    private var heroSource: String? {
        model.banner ?? model.artwork
    }

    private var tintTaskId: String {
        heroSource ?? "neutral"
    }

    private var activeColors: OpenfyColors {
        colors.resolvedArtistTintedDark(artistTheme)
    }

    private var isArtistPlaying: Bool {
        guard playback.isPlaying, let currentId = playback.current?.songId else { return false }
        return model.songs.contains(where: { SongRecord.youtubeId($0.videoId) == currentId })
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

    var body: some View {
        let active = activeColors

        GeometryReader { proxy in
            let viewportWidth = max(1, proxy.size.width)

            ScrollView {
                VStack(alignment: .leading, spacing: OpenfyLayout.sectionGap) {
                    artistHeader(colors: active, viewportWidth: viewportWidth, topInset: proxy.safeAreaInsets.top)

                    if model.isLoading && !model.hasLoaded {
                        DetailLoadingSkeleton(kind: .artist)
                    } else if let error = model.errorMessage, !model.hasLoaded {
                        DetailErrorState(message: error) {
                            Task { await model.load() }
                        }
                    } else {
                        artistContentSections(colors: active, viewportWidth: viewportWidth)
                    }
                }
                .frame(width: viewportWidth, alignment: .leading)
                .padding(.bottom, Theme.Spacing.xl + dockHeight)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("openfy.artist.content")
            }
            .clipped()
            .ignoresSafeArea(edges: .top)
        }
        .background {
            artistPageBackground(colors: active)
                .ignoresSafeArea()
        }
        .detailSurface(active, bottom: active.style == .clay || active.style == .minimal ? active.bg : artistTheme.deepColor)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showOptionsSheet = true
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
                        .contentShape(Rectangle())
                }
                .tint(active.text)
                .disabled(!model.hasLoaded && model.errorMessage == nil)
                .accessibilityLabel("Opciones del artista")
                .accessibilityIdentifier("openfy.artist.options")
            }
        }
        .modifier(DetailNavigationBarChrome(
            colors: active,
            isTransparentHero: !isHeaderScrolled && !reduceTransparency,
            isAlwaysDark: true,
            reduceTransparency: reduceTransparency
        ))
        .sheet(isPresented: $showBiographySheet) {
            if let biography = model.descriptionText {
                DetailDescriptionSheet(
                    heading: "Acerca de",
                    subjectTitle: model.title,
                    artwork: model.artwork ?? model.banner,
                    isCircularArtwork: true,
                    text: biography,
                    attribution: nil
                )
                .environment(\.openfyColors, active)
                .environment(\.colorScheme, .dark)
            }
        }
        .openfySheetMenu(
            isPresented: $showOptionsSheet,
            header: OpenfySheetMenuHeader(
                title: model.title,
                subtitle: "Artista",
                artwork: .remote(model.artwork ?? model.banner),
                isCircularArtwork: true
            ),
            items: artistMenuItems
        )
        .environment(\.openfyColors, active)
        .environment(\.colorScheme, .dark)
        .confirmationDialog(
            "¿Descargar \(songCountText(downloadablePopularSongs.count))?",
            isPresented: $showDownloadConfirmation,
            titleVisibility: .visible
        ) {
            Button("Descargar") {
                enqueuePopularDownloads()
            }
            Button("Cancelar", role: .cancel) {}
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
        .task {
            if !model.hasLoaded && !model.isLoading {
                await model.load()
            }
        }
        .task(id: tintTaskId) {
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
    }

    // MARK: - Tinted Always-Dark Page Background

    @ViewBuilder
    private func artistPageBackground(colors active: OpenfyColors) -> some View {
        if active.style == .clay || active.style == .minimal {
            active.bg
        } else {
            LinearGradient(
                stops: [
                    .init(color: artistTheme.baseColor, location: 0.0),
                    .init(color: artistTheme.baseColor, location: 0.42),
                    .init(color: artistTheme.secondaryColor, location: 0.72),
                    .init(color: artistTheme.deepColor, location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    // MARK: - Artist Header (Wide Faded Banner or Portrait, Centered Name, Circular Actions)

    private func artistHeader(colors active: OpenfyColors, viewportWidth: CGFloat, topInset: CGFloat) -> some View {
        let usesWideBanner = !model.hasLoaded || model.banner != nil
        let baseFadeColor = active.style == .clay ? active.bg : artistTheme.baseColor

        return VStack(spacing: 16) {
            if usesWideBanner {
                // MARK: - Artist Hero Media (Phase 6 motion art insertion point)
                let heroHeight: CGFloat = min(
                    dynamicTypeSize.isAccessibilitySize ? 320 : 288,
                    max(220, viewportWidth * 0.72)
                )

                ZStack(alignment: .bottom) {
                    if model.isLoading && !model.hasLoaded && heroSource == nil {
                        active.raised
                            .frame(width: viewportWidth, height: heroHeight)
                    } else {
                        let artistName = model.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        Color.clear
                            .frame(width: viewportWidth, height: heroHeight)
                            .overlay {
                                ArtistHeroBackdropImage(
                                    source: heroSource,
                                    fallbackColor: active.artworkFallback
                                )
                            }
                            .overlay {
                                if !artistName.isEmpty {
                                    MotionArtworkOverlay(
                                        artist: artistName,
                                        album: nil,
                                        artistAlbums: artistMotionAlbums,
                                        isPlaying: true,
                                        isDownloaded: hasDownloadedArtistSong
                                    )
                                }
                            }
                            .clipped()
                    }

                    // Top scrim keeps status bar and back button crisp over bright photos.
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [active.scrim.opacity(0.55), active.scrim.opacity(0.20), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 112)
                        Spacer(minLength: 0)
                    }
                    .frame(width: viewportWidth, height: heroHeight)
                    .accessibilityHidden(true)

                    // Bottom fade seamlessly merges the hero photo into the artist's tinted page base.
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .clear, location: 0.36),
                            .init(color: baseFadeColor.opacity(0.45), location: 0.64),
                            .init(color: baseFadeColor.opacity(0.90), location: 0.86),
                            .init(color: baseFadeColor, location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(width: viewportWidth, height: heroHeight)
                    .accessibilityHidden(true)
                }
                .frame(width: viewportWidth, height: heroHeight)
                .clipped()
            } else {
                let portraitSize: CGFloat = viewportWidth < 340 ? 136 : 168
                let artistName = model.title.trimmingCharacters(in: .whitespacesAndNewlines)
                ArtworkView(
                    source: model.artwork,
                    resolution: .sized(portraitSize),
                    cornerRadius: 0,
                    isCircular: true
                )
                .overlay {
                    if !artistName.isEmpty {
                        MotionArtworkOverlay(
                            artist: artistName,
                            album: nil,
                            artistAlbums: artistMotionAlbums,
                            isPlaying: true,
                            isDownloaded: hasDownloadedArtistSong
                        )
                        .clipShape(Circle())
                    }
                }
                .frame(width: portraitSize, height: portraitSize)
                .shadow(
                    color: active.style == .minimal ? .clear : active.scrim.opacity(0.32),
                    radius: 12,
                    x: 0,
                    y: 6
                )
                .padding(.top, 96)
            }

            Text(model.title)
                .accessibilityIdentifier(model.hasLoaded ? "openfy.artist.loadedTitle" : "openfy.artist.pendingTitle")
                .appFont(.init(size: 32, relativeTo: .largeTitle, emphasis: .bold))
                .foregroundStyle(active.text)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, OpenfyLayout.gutter)
                .frame(width: viewportWidth, alignment: .center)
                .accessibilityAddTraits(.isHeader)
                .onGeometryChange(for: Bool.self) { proxy in
                    proxy.frame(in: .scrollView).minY <= topInset
                } action: { underBar in
                    isHeaderScrolled = underBar
                }

            artistCircularActions(colors: active)
                .padding(.horizontal, OpenfyLayout.gutter)
                .frame(width: viewportWidth, alignment: .center)
        }
        .frame(width: viewportWidth)
    }

    private func artistCircularActions(colors active: OpenfyColors) -> some View {
        let isPlaceholder = !model.hasLoaded && model.errorMessage == nil
        let canPlay = !model.songs.isEmpty
        let canShuffle = model.songs.count > 1
        let hasBiography = model.descriptionText != nil
        let secondaryStyle: IconCircleStyle = active.style == .clay || active.style == .minimal ? .normal : .glass

        return HStack(spacing: 16) {
            if hasBiography {
                IconCircleButton(
                    systemImage: "info.circle",
                    accessibilityLabel: "Acerca de \(model.title)",
                    style: secondaryStyle,
                    size: 44
                ) {
                    showBiographySheet = true
                }
            } else {
                // Keep play on the title's center line even without a biography.
                Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
            }

            artistPlayCircleButton(colors: active, isEnabled: canPlay && !isPlaceholder)

            IconCircleButton(
                systemImage: "shuffle",
                accessibilityLabel: "Aleatorio",
                style: secondaryStyle,
                size: 44
            ) {
                playShuffled()
            }
            .disabled(!canShuffle || isPlaceholder)
        }
        .allowsHitTesting(!isPlaceholder)
        .opacity(isPlaceholder ? 0.65 : 1)
        .accessibilityHidden(isPlaceholder)
    }

    @ViewBuilder
    private func artistPlayCircleButton(colors active: OpenfyColors, isEnabled: Bool) -> some View {
        if active.style == .clay {
            PlayCircleButton(
                isPlaying: isArtistPlaying,
                size: 56,
                useClayPebble: false,
                accessibilityLabel: isArtistPlaying ? "Pausar" : "Reproducir"
            ) {
                if isArtistPlaying { playback.pause() } else { playAll() }
            }
            .disabled(!isEnabled)
        } else {
            let playBg: Color = isEnabled ? active.overlay : active.raised
            let playInk: Color = isEnabled ? artistTheme.deepColor : active.textMuted

            Button {
                if isArtistPlaying { playback.pause() } else { playAll() }
            } label: {
                Image(systemName: isArtistPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 23, weight: .bold))
                    .foregroundStyle(playInk)
                    .offset(x: isArtistPlaying ? 0 : 1.5)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(playBg))
                    .clipShape(Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .disabled(!isEnabled)
            .accessibilityLabel(isArtistPlaying ? "Pausar" : "Reproducir")
            .accessibilityHint("Reproduce las canciones populares")
        }
    }

    // MARK: - Artist Sheet Menu Items

    private var artistMenuItems: [OpenfySheetMenuItem] {
        var items: [OpenfySheetMenuItem] = []

        if !model.songs.isEmpty {
            let pendingCount = downloadablePopularSongs.count
            items.append(OpenfySheetMenuItem(
                id: "artist.downloadPopular",
                title: "Descargar populares",
                subtitle: pendingCount == 0 ? "Ya descargadas" : songCountText(pendingCount),
                systemImage: pendingCount == 0 ? "checkmark.circle" : "arrow.down.to.line",
                isDisabled: pendingCount == 0
            ) {
                handleDownloadPopularTap()
            })

            items.append(OpenfySheetMenuItem(
                id: "artist.playNext",
                title: "Reproducir a continuación",
                systemImage: "text.insert"
            ) {
                recordRecentContext()
                playback.playNext(model.songs.map(Track.init(song:)))
            })

            items.append(OpenfySheetMenuItem(
                id: "artist.addToQueue",
                title: "Añadir a la cola",
                systemImage: "text.append"
            ) {
                recordRecentContext()
                playback.addToQueue(model.songs.map(Track.init(song:)))
            })
        }

        if let url = shareURL {
            items.append(OpenfySheetMenuItem(
                id: "artist.share",
                title: "Compartir",
                systemImage: "square.and.arrow.up"
            ) {
                DetailSharePresenter.present(url: url)
            })
        }

        if model.descriptionText != nil {
            items.append(OpenfySheetMenuItem(
                id: "artist.about",
                title: "Acerca de \(model.title)",
                systemImage: "info.circle"
            ) {
                showBiographySheet = true
            })
        }

        return items
    }

    // MARK: - Strict Section Ordering

    @ViewBuilder
    private func artistContentSections(colors active: OpenfyColors, viewportWidth: CGFloat) -> some View {
        // 1. Último lanzamiento
        if let latest = model.latestRelease {
            VStack(alignment: .leading, spacing: 12) {
                OpenfySectionHeader("Último lanzamiento")
                    .padding(.horizontal, OpenfyLayout.gutter)

                NavigationLink(value: DetailModel.Target.album(id: latest.album.id, title: latest.album.title)) {
                    HStack(spacing: 12) {
                        ArtworkView(
                            source: latest.album.artwork,
                            resolution: .sized(72),
                            cornerRadius: active.radii.art
                        )
                        .frame(width: 72, height: 72)

                        VStack(alignment: .leading, spacing: 3) {
                            if let year = latest.album.year {
                                Text(String(year))
                                    .openfyFont(.bodySmall, monospacedDigits: true)
                                    .foregroundStyle(active.secondaryForeground)
                            }

                            Text(latest.album.title)
                                .openfyFont(.titleSmall)
                                .foregroundStyle(active.text)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                                .multilineTextAlignment(.leading)

                            Text(latest.kindLabel)
                                .openfyFont(.bodySmall)
                                .foregroundStyle(active.secondaryForeground)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(active.secondaryForeground)
                            .accessibilityHidden(true)
                    }
                    .padding(12)
                    .openfySurface(.surface, cornerRadius: active.radii.card)
                    .contentShape(RoundedRectangle(cornerRadius: active.radii.card, style: .continuous))
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .padding(.horizontal, OpenfyLayout.gutter)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Último lanzamiento: \(latest.album.title), \(latestReleaseMeta(latest))")
                .accessibilityHint("Abre el lanzamiento")
            }
            .frame(width: viewportWidth, alignment: .leading)
        }

        // 2. Canciones populares + Ver más
        if !model.songs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                OpenfySectionHeader(
                    "Canciones populares",
                    action: model.hasMoreSongs
                        ? .seeAll(title: "Ver más") {
                            Task { await model.loadMoreArtistSongs() }
                        }
                        : nil
                )
                .padding(.horizontal, OpenfyLayout.gutter)

                LazyVStack(spacing: 0) {
                    ForEach(Array(model.songs.enumerated()), id: \.element.videoId) { index, song in
                        CollectionSongRow(
                            target: .youtube(song),
                            isCurrent: playback.current?.songId == SongRecord.youtubeId(song.videoId),
                            isPlaying: playback.isPlaying,
                            leading: .artwork,
                            playlistContext: nil,
                            swipeEnabled: true,
                            onRemoveFromPlaylist: nil,
                            onSelect: {
                                recordRecentContext()
                                playback.play(model.songs.map(Track.init(song:)), startAt: index, context: model.title)
                            },
                            onError: { errorMessage = $0 }
                        )

                        if index < model.songs.count - 1 {
                            OpenfyDivider(leadingInset: Theme.Spacing.md + Theme.Size.rowArtwork + Theme.Spacing.sm)
                        }
                    }
                }

                if model.hasMoreSongs {
                    Button {
                        Task { await model.loadMoreArtistSongs() }
                    } label: {
                        HStack(spacing: Theme.Spacing.xs) {
                            if model.isLoadingMoreSongs {
                                ProgressView()
                                    .tint(active.accent)
                            }
                            Text("Ver más canciones")
                                .openfyFont(.labelLarge)
                                .foregroundStyle(active.style == .clay || active.style == .minimal ? active.accentText : active.text)
                        }
                        .frame(maxWidth: .infinity, minHeight: OpenfyLayout.minTouchTarget, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isLoadingMoreSongs)
                    .padding(.horizontal, OpenfyLayout.gutter)
                }
            }
            .frame(width: viewportWidth, alignment: .leading)
        }

        // 3. Álbumes
        if !model.albums.isEmpty {
            releaseCarouselSection(title: "Álbumes", releases: model.albums, viewportWidth: viewportWidth)
        }

        // 4. Singles y EPs
        if !model.singles.isEmpty {
            releaseCarouselSection(title: "Singles y EPs", releases: model.singles, viewportWidth: viewportWidth)
        }

        // 5. Music videos
        MusicVideoResults(source: .artist(artistId, width: viewportWidth))
            .id(artistId)
            .environment(\.openfyColors, active)
            .frame(width: viewportWidth, alignment: .leading)

        // 6. Fans también escuchan
        if !model.similarArtists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                OpenfySectionHeader("Fans también escuchan")
                    .padding(.horizontal, OpenfyLayout.gutter)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(model.similarArtists) { artist in
                            NavigationLink(value: DetailModel.Target.artist(id: artist.id, name: artist.name)) {
                                OpenfyCard(
                                    artwork: .remote(artist.artwork),
                                    title: artist.name,
                                    isCircular: true,
                                    width: 124
                                )
                            }
                            .buttonStyle(OpenfyPressButtonStyle())
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Artista: \(artist.name)")
                            .accessibilityHint("Abre el perfil del artista")
                        }
                    }
                    .padding(.horizontal, OpenfyLayout.gutter)
                    .scrollTargetLayout()
                }
                .scrollClipDisabled()
                .scrollTargetBehavior(.viewAligned)
                .frame(width: viewportWidth)
            }
            .frame(width: viewportWidth, alignment: .leading)
        }

        if model.songs.isEmpty && model.albums.isEmpty && model.singles.isEmpty {
            Text("Aún no hay canciones")
                .openfyFont(.bodyMedium)
                .foregroundStyle(active.secondaryForeground)
                .frame(width: viewportWidth, alignment: .center)
                .padding(.vertical, Theme.Spacing.xl)
        }
    }

    private func releaseCarouselSection(
        title: String,
        releases: [YouTubeAlbum],
        viewportWidth: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            OpenfySectionHeader(title)
                .padding(.horizontal, OpenfyLayout.gutter)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(releases) { release in
                        NavigationLink(value: DetailModel.Target.album(id: release.id, title: release.title)) {
                            OpenfyCard(
                                artwork: .remote(release.artwork),
                                title: release.title,
                                subtitle: release.year.map(String.init),
                                isCircular: false,
                                width: 152
                            )
                        }
                        .buttonStyle(OpenfyPressButtonStyle())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(release.year.map { "\(release.title), \($0)" } ?? release.title)
                        .accessibilityHint("Abre el lanzamiento")
                    }
                }
                .padding(.horizontal, OpenfyLayout.gutter)
                .scrollTargetLayout()
            }
            .scrollClipDisabled()
            .scrollTargetBehavior(.viewAligned)
            .frame(width: viewportWidth)
        }
        .frame(width: viewportWidth, alignment: .leading)
    }

    // MARK: - Actions

    private func recordRecentContext() {
        guard case let .artist(id, _) = model.target else { return }
        recents.record(RecentContext(
            kind: .artist,
            id: id,
            title: model.title,
            subtitle: "Artista",
            artwork: model.artwork
        ))
    }

    private func playAll() {
        guard !model.songs.isEmpty else { return }
        recordRecentContext()
        playback.play(model.songs.map(Track.init(song:)), startAt: 0, context: model.title)
    }

    private func playShuffled() {
        guard model.songs.count > 1 else { return }
        recordRecentContext()
        playback.playShuffled(model.songs.map(Track.init(song:)), context: model.title)
    }

    private func handleDownloadPopularTap() {
        let pending = downloadablePopularSongs
        guard !pending.isEmpty else { return }
        if pending.count > 10 {
            showDownloadConfirmation = true
        } else {
            enqueuePopularDownloads()
        }
    }

    private func enqueuePopularDownloads() {
        for song in downloadablePopularSongs {
            downloads.enqueue(song)
        }
    }

    private func latestReleaseMeta(_ latest: ArtistLatestRelease) -> String {
        if let year = latest.album.year {
            return "\(latest.kindLabel) · \(year)"
        }
        return latest.kindLabel
    }
}

// MARK: - Full-Bleed Artist Hero Image (Bounded to Container)

private struct ArtistHeroBackdropImage: View {
    let source: String?
    let fallbackColor: Color

    @State private var attemptedPrimary: String?
    @State private var fallbackURLString: String?

    private var primaryURLString: String? {
        guard let source, !source.isEmpty,
              source.hasPrefix("https://") || source.hasPrefix("http://") else {
            return nil
        }
        return ArtworkUrls.large(source)
    }

    private var activeURLString: String? {
        if let primary = primaryURLString, attemptedPrimary == primary, let fallback = fallbackURLString {
            return fallback
        }
        return primaryURLString
    }

    private var localImage: UIImage? {
        guard let source, !source.isEmpty,
              !source.hasPrefix("https://"), !source.hasPrefix("http://") else {
            return nil
        }
        let path: String
        if source.hasPrefix("file://"), let url = URL(string: source) {
            path = url.path
        } else {
            path = source
        }
        return UIImage(contentsOfFile: path)
    }

    private func aspectFillCanvas(_ image: Image) -> some View {
        Canvas { context, size in
            let resolved = context.resolve(image)
            let imageSize = resolved.size
            guard size.width > 0, size.height > 0,
                  imageSize.width > 0, imageSize.height > 0 else { return }

            let scale = max(size.width / imageSize.width, size.height / imageSize.height)
            let drawnSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
            let rect = CGRect(
                x: (size.width - drawnSize.width) / 2,
                y: (size.height - drawnSize.height) / 2,
                width: drawnSize.width,
                height: drawnSize.height
            )
            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            context.draw(resolved, in: rect)
        }
    }

    var body: some View {
        ZStack {
            fallbackColor
            if let localImage {
                aspectFillCanvas(Image(uiImage: localImage))
            } else if let urlString = activeURLString, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case let .success(image):
                        aspectFillCanvas(image)
                    case .failure:
                        if let primary = primaryURLString,
                           attemptedPrimary != primary,
                           let next = ArtworkUrls.fallback(primary),
                           next != primary {
                            fallbackColor
                                .task(id: primary) {
                                    attemptedPrimary = primary
                                    fallbackURLString = next
                                }
                        } else {
                            fallbackColor
                        }
                    default:
                        fallbackColor
                    }
                }
                .id(urlString)
            }
        }
        .accessibilityHidden(true)
    }
}

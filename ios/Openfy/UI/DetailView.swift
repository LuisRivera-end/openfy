import SwiftUI

/// Artist or album detail screen with reserved-height loading skeletons, immersive artist header,
/// separated albums/singles, related artists, numbered album tracks, and batch downloads.
struct DetailView: View {
    @StateObject private var model: DetailModel
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var artworkTintHex: String?
    @State private var showBiographySheet = false
    @State private var showAlbumDescriptionSheet = false
    @State private var showDownloadConfirmation = false

    @MainActor
    init(model: @autoclosure @escaping @MainActor () -> DetailModel) {
        _model = StateObject(wrappedValue: model())
    }

    private var isArtist: Bool {
        if case .artist = model.target { return true }
        return false
    }

    private var isClayTinted: Bool {
        colors.style == .clay
    }

    private var effectiveColors: OpenfyColors {
        guard isClayTinted else { return colors }
        return colors.applyingClayTint(ClayTint.from(artworkTintHex))
    }

    private var clayTintTaskId: String {
        "\(isClayTinted)-\(model.artwork ?? "")"
    }

    private var downloadableAlbumSongs: [YouTubeSong] {
        model.songs.filter { song in
            let id = SongRecord.youtubeId(song.videoId)
            return library.downloads[id]?.downloadState != .ready
        }
    }

    private var allAlbumSongsDownloaded: Bool {
        !model.songs.isEmpty && downloadableAlbumSongs.isEmpty
    }

    private func recordRecentContext() {
        switch model.target {
        case let .album(id, _):
            recents.record(RecentContext(
                kind: .album,
                id: id,
                title: model.title,
                subtitle: model.subtitle,
                artwork: model.artwork
            ))
        case let .artist(id, _):
            recents.record(RecentContext(
                kind: .artist,
                id: id,
                title: model.title,
                subtitle: "Artista",
                artwork: model.artwork
            ))
        }
    }

    var body: some View {
        let activeColors = effectiveColors

        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                if isArtist {
                    artistHeader(colors: activeColors)
                } else {
                    albumHeader(colors: activeColors)
                }

                if model.isLoading && !model.hasLoaded {
                    loadingSkeletonSections(colors: activeColors)
                } else if let error = model.errorMessage, !model.hasLoaded {
                    errorBlock(message: error, colors: activeColors)
                } else if isArtist {
                    artistContentSections(colors: activeColors)
                } else {
                    albumContentSections(colors: activeColors)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 136)
        }
        .ignoresSafeArea(edges: isArtist ? .top : [])
        .environment(\.openfyColors, activeColors)
        .background {
            if isClayTinted {
                activeColors.bg.ignoresSafeArea()
            } else {
                OpenfyScreenBackground()
            }
        }
        .navigationTitle(isArtist ? "" : model.title)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(DetailNavigationBarChrome(
            colors: activeColors,
            isArtist: isArtist,
            isClayTinted: isClayTinted,
            reduceTransparency: reduceTransparency
        ))
        .toolbar {
            toolbarContent(colors: activeColors)
        }
        .sheet(isPresented: $showBiographySheet) {
            if let biography = model.descriptionText {
                DetailDescriptionSheet(
                    title: "Acerca de \(model.title)",
                    artwork: model.artwork,
                    isCircularArtwork: true,
                    text: biography,
                    attribution: nil
                )
                .environment(\.openfyColors, activeColors)
            }
        }
        .sheet(isPresented: $showAlbumDescriptionSheet) {
            if let description = model.descriptionText {
                DetailDescriptionSheet(
                    title: model.title,
                    artwork: model.artwork,
                    isCircularArtwork: false,
                    text: description,
                    attribution: "Texto de YouTube Music"
                )
                .environment(\.openfyColors, activeColors)
            }
        }
        .confirmationDialog(
            "Descargar \(downloadableAlbumSongs.count) canciones",
            isPresented: $showDownloadConfirmation,
            titleVisibility: .visible
        ) {
            Button("Descargar") {
                enqueueAlbumDownloads()
            }
            Button("Cancelar", role: .cancel) {}
        }
        .task {
            if !model.hasLoaded && !model.isLoading {
                await model.load()
            }
        }
        .task(id: clayTintTaskId) {
            guard isClayTinted else {
                artworkTintHex = nil
                return
            }
            artworkTintHex = await ClayTint.extractHex(fromArtwork: model.artwork)
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func toolbarContent(colors: OpenfyColors) -> some ToolbarContent {
        if isArtist {
            if model.descriptionText != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showBiographySheet = true
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel("Acerca de \(model.title)")
                }
            }
        } else {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !model.songs.isEmpty {
                    Button {
                        handleAlbumDownloadTap()
                    } label: {
                        Image(systemName: allAlbumSongsDownloaded ? "checkmark.circle.fill" : "arrow.down.circle")
                    }
                    .disabled(allAlbumSongsDownloaded)
                    .accessibilityLabel(allAlbumSongsDownloaded ? "Álbum descargado" : "Descargar")
                }

                Menu {
                    if !model.songs.isEmpty {
                        Button {
                            playAll()
                        } label: {
                            Label("Reproducir", systemImage: "play.fill")
                        }

                        if model.songs.count > 1 {
                            Button {
                                playShuffled()
                            } label: {
                                Label("Aleatorio", systemImage: "shuffle")
                            }
                        }

                        Button {
                            recordRecentContext()
                            playback.playNext(model.songs.map(Track.init(song:)))
                        } label: {
                            Label("Reproducir a continuación", systemImage: "text.insert")
                        }

                        Button {
                            recordRecentContext()
                            playback.addToQueue(model.songs.map(Track.init(song:)))
                        } label: {
                            Label("Añadir a la cola", systemImage: "text.append")
                        }

                        if !downloadableAlbumSongs.isEmpty {
                            Divider()
                            Button {
                                handleAlbumDownloadTap()
                            } label: {
                                Label("Descargar", systemImage: "arrow.down.circle")
                            }
                        }
                    }

                    if model.descriptionText != nil {
                        Divider()
                        Button {
                            showAlbumDescriptionSheet = true
                        } label: {
                            Label("Acerca de este álbum", systemImage: "info.circle")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(minWidth: 32, minHeight: 32)
                }
                .accessibilityLabel("Opciones del álbum")
            }
        }
    }

    // MARK: - Artist Header (Immersive Full-Bleed, Reserved Height)

    private func artistHeader(colors: OpenfyColors) -> some View {
        let heroHeight: CGFloat = dynamicTypeSize.isAccessibilitySize ? 350 : 310
        let heroSource = model.banner ?? model.artwork

        return VStack(spacing: Theme.Spacing.md) {
            ZStack(alignment: .bottomLeading) {
                if model.isLoading && !model.hasLoaded {
                    Rectangle()
                        .fill(colors.raised)
                        .frame(maxWidth: .infinity)
                        .frame(height: heroHeight)
                } else {
                    colors.artworkFallback
                        .frame(height: heroHeight)
                        .overlay {
                            ArtistHeroImage(source: heroSource, fallbackColor: colors.artworkFallback)
                        }
                        .clipped()
                }

                // Scrim for AA contrast over any portrait/banner brightness, fading into page background.
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.28), location: 0.0),
                        .init(color: Color.black.opacity(0.08), location: 0.35),
                        .init(color: Color.black.opacity(0.55), location: 0.78),
                        .init(color: colors.bg, location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: heroHeight)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    Text("Artista")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.white.opacity(0.88))

                    Text(model.title)
                        .accessibilityIdentifier(model.hasLoaded ? "openfy.artist.loadedTitle" : "openfy.artist.pendingTitle")
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .shadow(color: Color.black.opacity(0.35), radius: 6, x: 0, y: 2)
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.bottom, Theme.Spacing.md)
            }
            .frame(maxWidth: .infinity)
            .frame(height: heroHeight)

            actionButtonsRow(colors: colors, showAboutButton: model.descriptionText != nil)
                .padding(.horizontal, Theme.Spacing.md)
        }
    }

    // MARK: - Album Header (Centered Cover, Reserved Height)

    private func albumHeader(colors: OpenfyColors) -> some View {
        let coverSize: CGFloat = 216

        return VStack(spacing: Theme.Spacing.md) {
            Group {
                if model.isLoading && !model.hasLoaded && model.artwork == nil {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(colors.raised)
                        .frame(width: coverSize, height: coverSize)
                } else {
                    ArtworkView(
                        source: model.artwork,
                        resolution: .large,
                        cornerRadius: 14,
                        isCircular: false
                    )
                    .frame(width: coverSize, height: coverSize)
                }
            }
            .shadow(
                color: isClayTinted ? (colors.clay?.dropContact ?? .clear) : Color.black.opacity(0.18),
                radius: 14,
                x: 0,
                y: 6
            )
            .padding(.top, Theme.Spacing.sm)

            VStack(spacing: Theme.Spacing.xxs) {
                Text(model.title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(colors.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 3)

                if !model.albumArtists.isEmpty {
                    albumArtistsLinks(colors: colors)
                } else if model.isLoading && !model.hasLoaded {
                    Text("Artista del álbum")
                        .font(.subheadline)
                        .foregroundStyle(colors.textMuted)
                        .redacted(reason: .placeholder)
                }

                if model.hasLoaded {
                    Text(model.albumMetadataSummary)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(colors.textMuted)
                        .multilineTextAlignment(.center)
                } else {
                    Text("Álbum · 2026 · 10 canciones · 35 min")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(colors.textMuted)
                        .redacted(reason: .placeholder)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)

            actionButtonsRow(colors: colors, showAboutButton: false)
                .padding(.horizontal, Theme.Spacing.md)

            if let description = model.descriptionText {
                albumDescriptionPreview(description, colors: colors)
                    .padding(.horizontal, Theme.Spacing.md)
            }
        }
        .padding(.bottom, isClayTinted ? Theme.Spacing.sm : 0)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func albumArtistsLinks(colors: OpenfyColors) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Spacing.xs) {
                albumArtistItems(colors: colors, separators: true)
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(spacing: Theme.Spacing.xxs) {
                albumArtistItems(colors: colors, separators: false)
            }
        }
        .lineLimit(2)
    }

    private func albumArtistItems(colors: OpenfyColors, separators: Bool) -> some View {
        ForEach(Array(model.albumArtists.enumerated()), id: \.offset) { index, artist in
            if separators && index > 0 {
                Text("·")
                    .font(.subheadline)
                    .foregroundStyle(colors.textMuted)
                    .accessibilityHidden(true)
            }
            if let artistId = artist.id, !artistId.isEmpty {
                NavigationLink(value: DetailModel.Target.artist(id: artistId, name: artist.name)) {
                    HStack(spacing: 2) {
                        Text(artist.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(colors.accentText)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(colors.accentText.opacity(0.8))
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: Theme.Size.minTouchTarget)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Artista: \(artist.name)")
                .accessibilityHint("Abre el perfil del artista")
            } else {
                Text(artist.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(colors.textMuted)
            }
        }
    }

    private func albumDescriptionPreview(_ text: String, colors: OpenfyColors) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            Text(text)
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)
                .lineLimit(3)
                .multilineTextAlignment(.leading)

            Button("Más") {
                showAlbumDescriptionSheet = true
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(colors.accentText)
            .frame(minHeight: Theme.Size.minTouchTarget, alignment: .leading)
            .accessibilityLabel("Más información sobre \(model.title)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Primary & Secondary Action Buttons

    private func actionLabel(_ title: String, icon: String) -> some View {
        ViewThatFits(in: .horizontal) {
            Label(title, systemImage: icon)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Image(systemName: icon)
        }
    }

    private func actionButtonsRow(colors: OpenfyColors, showAboutButton: Bool) -> some View {
        let isPlaceholder = !model.hasLoaded && model.errorMessage == nil
        return HStack(spacing: Theme.Spacing.sm) {
            Button {
                playAll()
            } label: {
                actionLabel("Reproducir", icon: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AccentPillButtonStyle())
            .disabled(model.songs.isEmpty && !isPlaceholder)
            .accessibilityLabel("Reproducir")
            .accessibilityHint("Reproduce todas las canciones")

            Button {
                playShuffled()
            } label: {
                actionLabel("Aleatorio", icon: "shuffle")
                    .font(Theme.Typography.buttonLabel)
                    .foregroundStyle(isPlaceholder || model.songs.count > 1 ? colors.accentText : colors.textMuted)
                    .padding(.horizontal, Theme.Spacing.md)
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
            }
            .buttonStyle(.plain)
            .modifier(DetailSecondaryCapsuleChrome(colors: colors))
            .disabled(model.songs.count < 2)
            .accessibilityLabel("Aleatorio")
            .accessibilityHint("Reproduce las canciones en orden aleatorio")

            if showAboutButton {
                Button {
                    showBiographySheet = true
                } label: {
                    Image(systemName: "info.circle")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(colors.accentText)
                        .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                }
                .buttonStyle(.plain)
                .modifier(DetailSecondaryCircleChrome(colors: colors))
                .accessibilityLabel("Acerca de \(model.title)")
            }
        }
        .allowsHitTesting(!isPlaceholder)
        .accessibilityHidden(isPlaceholder)
    }

    // MARK: - Loading Skeleton (Reserved Height, Zero Layout Jump)

    private func loadingSkeletonSections(colors: OpenfyColors) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            if isArtist {
                Text("Canciones populares")
                    .font(Theme.Typography.sectionTitle)
                    .foregroundStyle(colors.text)
                    .padding(.horizontal, Theme.Spacing.md)
                    .redacted(reason: .placeholder)
            }

            VStack(spacing: 0) {
                ForEach(0..<6, id: \.self) { index in
                    HStack(spacing: Theme.Spacing.sm) {
                        if isArtist {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(colors.raised)
                                .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)
                        } else {
                            Text("\(index + 1)")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(colors.textMuted)
                                .frame(width: 28, alignment: .trailing)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Título de canción de ejemplo")
                                .font(Theme.Typography.rowTitle)
                                .foregroundStyle(colors.text)
                            Text("Artista · Álbum")
                                .font(Theme.Typography.rowSubtitle)
                                .foregroundStyle(colors.textMuted)
                        }

                        Spacer()

                        Text("3:45")
                            .font(Theme.Typography.duration)
                            .foregroundStyle(colors.textMuted)
                    }
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.xs)
                    .frame(minHeight: Theme.Size.minTouchTarget + Theme.Spacing.sm)
                    .redacted(reason: .placeholder)

                    OpenfyDivider(leadingInset: Theme.Spacing.md + (isArtist ? Theme.Size.rowArtwork : 28) + Theme.Spacing.sm)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cargando contenido")
    }

    // MARK: - Error State

    private func errorBlock(message: String, colors: OpenfyColors) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(colors.danger)
                .accessibilityHidden(true)

            Text(message)
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Button("Reintentar") {
                Task { await model.load() }
            }
            .buttonStyle(AccentPillButtonStyle())
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Artist Sections (Strict Order)

    @ViewBuilder
    private func artistContentSections(colors: OpenfyColors) -> some View {
        // 1. Último lanzamiento
        if let latest = model.latestRelease {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                sectionHeader("Último lanzamiento", colors: colors)

                NavigationLink(value: DetailModel.Target.album(id: latest.album.id, title: latest.album.title)) {
                    HStack(spacing: Theme.Spacing.sm) {
                        ArtworkView(
                            source: latest.album.artwork,
                            resolution: .sized(72),
                            cornerRadius: 12
                        )
                        .frame(width: 72, height: 72)

                        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                            Text(latestReleaseMeta(latest))
                                .font(Theme.Typography.caption.weight(.semibold))
                                .foregroundStyle(colors.accentText)

                            Text(latest.album.title)
                                .font(.headline)
                                .foregroundStyle(colors.text)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                                .multilineTextAlignment(.leading)
                        }

                        Spacer(minLength: Theme.Spacing.xs)

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(colors.textMuted)
                            .accessibilityHidden(true)
                    }
                    .padding(Theme.Spacing.sm)
                    .openfySurface(.surface, cornerRadius: 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, Theme.Spacing.md)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Último lanzamiento: \(latest.album.title), \(latestReleaseMeta(latest))")
                .accessibilityHint("Abre el lanzamiento")
            }
        }

        // 2. Canciones populares + Ver más canciones
        if !model.songs.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                sectionHeader("Canciones populares", colors: colors)

                LazyVStack(spacing: 0) {
                    ForEach(Array(model.songs.enumerated()), id: \.element.videoId) { index, song in
                        SongRowView(
                            song: song,
                            isCurrent: playback.current?.songId == SongRecord.youtubeId(song.videoId),
                            isPlaying: playback.status == .playing || playback.status == .loading,
                            swipeActions: .none
                        ) {
                            recordRecentContext()
                            playback.play(model.songs.map(Track.init(song:)), startAt: index, context: model.title)
                        }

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
                                    .tint(colors.accent)
                            }
                            Text("Ver más canciones")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(colors.accentText)
                        }
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isLoadingMoreSongs)
                    .padding(.horizontal, Theme.Spacing.md)
                }
            }
        }

        // 3. Álbumes (separated from singles)
        if !model.albums.isEmpty {
            releaseCarouselSection(title: "Álbumes", releases: model.albums, colors: colors)
        }

        // 4. Singles y EPs (separated from albums)
        if !model.singles.isEmpty {
            releaseCarouselSection(title: "Singles y EPs", releases: model.singles, colors: colors)
        }

        // 5. Fans también escuchan
        if !model.similarArtists.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                sectionHeader("Fans también escuchan", colors: colors)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: Theme.Spacing.sm) {
                        ForEach(model.similarArtists) { artist in
                            NavigationLink(value: DetailModel.Target.artist(id: artist.id, name: artist.name)) {
                                VStack(spacing: Theme.Spacing.xs) {
                                    ArtworkView(
                                        source: artist.artwork,
                                        resolution: .sized(112),
                                        isCircular: true
                                    )
                                    .frame(width: 112, height: 112)

                                    Text(artist.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(colors.text)
                                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                                        .multilineTextAlignment(.center)
                                }
                                .frame(width: 112)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Artista: \(artist.name)")
                            .accessibilityHint("Abre el perfil del artista")
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.md)
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
            }
        }

        // 6. Acerca de {nombre} card (only when biography exists)
        if let biography = model.descriptionText {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                sectionHeader("Acerca de \(model.title)", colors: colors)

                Button {
                    showBiographySheet = true
                } label: {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text(biography)
                            .font(Theme.Typography.rowSubtitle)
                            .foregroundStyle(colors.text)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)

                        Text("Leer más")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(colors.accentText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Spacing.md)
                    .openfySurface(.surface, cornerRadius: 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, Theme.Spacing.md)
                .accessibilityLabel("Acerca de \(model.title)")
                .accessibilityHint("Abre la biografía completa")
            }
        }

        if model.songs.isEmpty && model.albums.isEmpty && model.singles.isEmpty {
            Text("Aún no hay canciones")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)
                .frame(maxWidth: .infinity)
                .padding(Theme.Spacing.xl)
        }
    }

    private func releaseCarouselSection(title: String, releases: [YouTubeAlbum], colors: OpenfyColors) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            sectionHeader(title, colors: colors)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Theme.Spacing.sm) {
                    ForEach(releases) { release in
                        NavigationLink(value: DetailModel.Target.album(id: release.id, title: release.title)) {
                            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                                ArtworkView(
                                    source: release.artwork,
                                    resolution: .sized(144),
                                    cornerRadius: 12
                                )
                                .frame(width: 144, height: 144)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(release.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(colors.text)
                                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                                        .multilineTextAlignment(.leading)

                                    if let year = release.year {
                                        Text(String(year))
                                            .font(Theme.Typography.caption)
                                            .foregroundStyle(colors.textMuted)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .frame(width: 144, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(release.year.map { "\(release.title), \($0)" } ?? release.title)
                        .accessibilityHint("Abre el lanzamiento")
                    }
                }
                .padding(.horizontal, Theme.Spacing.md)
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }

    // MARK: - Album Tracks (Numbered, No Repeated Cover Art)

    @ViewBuilder
    private func albumContentSections(colors: OpenfyColors) -> some View {
        if !model.songs.isEmpty {
            LazyVStack(spacing: 0) {
                ForEach(Array(model.songs.enumerated()), id: \.element.videoId) { index, song in
                    let number = DetailModel.trackNumber(for: song, at: index)

                    SongRowView(
                        song: song,
                        isCurrent: playback.current?.songId == SongRecord.youtubeId(song.videoId),
                        isPlaying: playback.status == .playing || playback.status == .loading,
                        leading: .number(number),
                        swipeActions: .none
                    ) {
                        recordRecentContext()
                        playback.play(model.songs.map(Track.init(song:)), startAt: index, context: model.title)
                    }

                    if index < model.songs.count - 1 {
                        OpenfyDivider(leadingInset: Theme.Spacing.md + 32 + Theme.Spacing.sm)
                    }
                }
            }
        } else {
            Text("Aún no hay canciones")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)
                .frame(maxWidth: .infinity)
                .padding(Theme.Spacing.xl)
        }
    }

    // MARK: - Helpers & Actions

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

    private func handleAlbumDownloadTap() {
        let pending = downloadableAlbumSongs
        guard !pending.isEmpty else { return }
        if pending.count > 10 {
            showDownloadConfirmation = true
        } else {
            enqueueAlbumDownloads()
        }
    }

    private func enqueueAlbumDownloads() {
        for song in downloadableAlbumSongs {
            downloads.enqueue(song)
        }
    }

    private func sectionHeader(_ title: String, colors: OpenfyColors) -> some View {
        Text(title)
            .font(Theme.Typography.sectionTitle)
            .foregroundStyle(colors.text)
            .padding(.horizontal, Theme.Spacing.md)
            .accessibilityAddTraits(.isHeader)
    }

    private func latestReleaseMeta(_ latest: ArtistLatestRelease) -> String {
        if let year = latest.album.year {
            return "\(latest.kindLabel) · \(year)"
        }
        return latest.kindLabel
    }
}

// MARK: - Full-bleed Artist Hero Image

private struct ArtistHeroImage: View {
    let source: String?
    let fallbackColor: Color

    @State private var attemptedPrimary: String?
    @State private var fallbackURLString: String?

    private var primaryURLString: String? {
        guard let source, !source.isEmpty,
              source.hasPrefix("https://") || source.hasPrefix("http://")
        else { return nil }
        return ArtworkUrls.large(source)
    }

    private var activeURLString: String? {
        if let primary = primaryURLString, attemptedPrimary == primary, let fallback = fallbackURLString {
            return fallback
        }
        return primaryURLString
    }

    var body: some View {
        ZStack {
            fallbackColor
            if let urlString = activeURLString, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case let .success(image):
                        image
                            .resizable()
                            .scaledToFill()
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

// MARK: - Biography / Album Description Sheet

private struct DetailDescriptionSheet: View {
    let title: String
    let artwork: String?
    let isCircularArtwork: Bool
    let text: String
    let attribution: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openfyColors) private var colors

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.md) {
                    if let artwork {
                        ArtworkView(
                            source: artwork,
                            resolution: .sized(128),
                            cornerRadius: isCircularArtwork ? 0 : 14,
                            isCircular: isCircularArtwork
                        )
                        .frame(width: 128, height: 128)
                        .padding(.top, Theme.Spacing.sm)
                    }

                    Text(text)
                        .font(.body)
                        .foregroundStyle(colors.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .multilineTextAlignment(.leading)

                    if let attribution {
                        Text(attribution)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(colors.textMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, Theme.Spacing.xs)
                    }
                }
                .padding(Theme.Spacing.md)
            }
            .background(OpenfyScreenBackground())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cerrar") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Chrome Helpers (iOS 26 Liquid Glass vs iOS 17–25 & Clay/Minimal)

private struct DetailNavigationBarChrome: ViewModifier {
    let colors: OpenfyColors
    let isArtist: Bool
    let isClayTinted: Bool
    let reduceTransparency: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isClayTinted {
            content
                .toolbarBackground(AnyShapeStyle(colors.bg), for: .navigationBar)
                .toolbarBackground(isArtist ? .automatic : .visible, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
        } else if #available(iOS 26.0, *), colors.usesSystemGlass {
            content
        } else if isArtist {
            content
                .toolbarBackground(.hidden, for: .navigationBar)
        } else {
            content
                .toolbarBackground(
                    colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
                    for: .navigationBar
                )
        }
    }
}

private struct DetailSecondaryCapsuleChrome: ViewModifier {
    let colors: OpenfyColors

    @ViewBuilder
    func body(content: Content) -> some View {
        if colors.usesSystemGlass {
            content.openfyGlass(Capsule(), interactive: true)
        } else {
            content.openfySurface(.control, cornerRadius: colors.style == .minimal ? 4 : 999)
        }
    }
}

private struct DetailSecondaryCircleChrome: ViewModifier {
    let colors: OpenfyColors

    @ViewBuilder
    func body(content: Content) -> some View {
        if colors.usesSystemGlass {
            content.openfyGlass(Circle(), interactive: true)
        } else {
            content.openfySurface(.control, cornerRadius: colors.style == .minimal ? 4 : 999)
        }
    }
}

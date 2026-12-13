import SwiftUI

/// Album or artist detail screen with large header, play-all action, song list, and artist albums.
struct DetailView: View {
    @StateObject private var model: DetailModel
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var artworkTintHex: String?

    @MainActor
    init(model: @autoclosure @escaping @MainActor () -> DetailModel) {
        _model = StateObject(wrappedValue: model())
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

    /// Remembers this album or artist for Home's "Escuchado recientemente" and quick access.
    private func recordRecentContext() {
        switch model.target {
        case let .album(id, _):
            recents.record(RecentContext(kind: .album, id: id, title: model.title, subtitle: model.subtitle, artwork: model.artwork))
        case let .artist(id, _):
            recents.record(RecentContext(kind: .artist, id: id, title: model.title, subtitle: "Artista", artwork: model.artwork))
        }
    }

    private var isArtist: Bool {
        if case .artist = model.target { return true }
        return false
    }

    var body: some View {
        let activeColors = effectiveColors

        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                header(colors: activeColors)

                if model.isLoading && model.songs.isEmpty && model.albums.isEmpty {
                    loadingBlock(colors: activeColors)
                } else if let error = model.errorMessage, model.songs.isEmpty && model.albums.isEmpty {
                    errorBlock(message: error, colors: activeColors)
                } else {
                    contentSections(colors: activeColors)
                }
            }
            .padding(.bottom, Theme.Spacing.lg)
        }
        .environment(\.openfyColors, activeColors)
        .background {
            if isClayTinted {
                activeColors.bg.ignoresSafeArea()
            } else {
                OpenfyScreenBackground()
            }
        }
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(
            isClayTinted
                ? AnyShapeStyle(activeColors.bg)
                : activeColors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
        .toolbarBackground(isClayTinted ? .visible : .automatic, for: .navigationBar)
        .toolbarColorScheme(isClayTinted ? .dark : nil, for: .navigationBar)
        .task {
            if model.songs.isEmpty && model.albums.isEmpty {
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

    private func header(colors: OpenfyColors) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            ArtworkView(
                source: model.artwork,
                resolution: .large,
                cornerRadius: isArtist ? 0 : colors.radii.card,
                isCircular: isArtist
            )
            .frame(maxWidth: 220)
            .padding(.top, Theme.Spacing.sm)
            .shadow(
                color: isClayTinted ? (colors.clay?.dropContact ?? .clear) : .clear,
                radius: 8,
                x: 0,
                y: 4
            )

            VStack(spacing: Theme.Spacing.xxs) {
                Text(model.title)
                    .font(Theme.Typography.screenTitle)
                    .foregroundStyle(colors.text)
                    .multilineTextAlignment(.center)

                if !model.subtitle.isEmpty {
                    Text(model.subtitle)
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(colors.textMuted)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)

            Button {
                recordRecentContext()
                playback.play(model.songs.map(Track.init(song:)), startAt: 0)
            } label: {
                Label("Reproducir", systemImage: "play.fill")
            }
            .buttonStyle(AccentPillButtonStyle())
            .disabled(model.songs.isEmpty)
            .accessibilityLabel("Reproducir")
            .accessibilityHint("Reproduce todas las canciones")
        }
        .padding(.bottom, isClayTinted ? Theme.Spacing.md : 0)
        .frame(maxWidth: .infinity)
        .background {
            if isClayTinted {
                if reduceTransparency {
                    colors.bg
                } else {
                    LinearGradient(
                        colors: [colors.surface, colors.bg],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
        }
    }

    private func loadingBlock(colors: OpenfyColors) -> some View {
        VStack(spacing: Theme.Spacing.sm) {
            ProgressView()
                .tint(colors.accent)
            Text("Cargando…")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)
        }
        .padding(.vertical, Theme.Spacing.xl)
    }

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
    }

    @ViewBuilder
    private func contentSections(colors: OpenfyColors) -> some View {
        if !model.songs.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                if isArtist {
                    sectionHeader("Canciones", colors: colors)
                }

                LazyVStack(spacing: 0) {
                    ForEach(Array(model.songs.enumerated()), id: \.element.videoId) { index, song in
                        SongRowView(
                            song: song,
                            isCurrent: playback.current?.songId == SongRecord.youtubeId(song.videoId),
                            isPlaying: playback.status == .playing || playback.status == .loading
                        ) {
                            recordRecentContext()
                            playback.play(model.songs.map(Track.init(song:)), startAt: index)
                        }

                        OpenfyDivider(leadingInset: Theme.Spacing.md + Theme.Size.rowArtwork + Theme.Spacing.sm)
                    }
                }
            }
        }

        if isArtist && !model.albums.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                sectionHeader("Álbumes", colors: colors)

                LazyVStack(spacing: 0) {
                    ForEach(model.albums) { album in
                        let metadata = albumMetadata(album)

                        NavigationLink(value: DetailModel.Target.album(id: album.id, title: album.title)) {
                            HStack(spacing: Theme.Spacing.sm) {
                                ArtworkView(
                                    source: album.artwork,
                                    resolution: .sized(Theme.Size.rowArtwork),
                                    cornerRadius: colors.radii.art
                                )
                                .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)

                                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                                    Text(album.title)
                                        .font(Theme.Typography.rowTitle)
                                        .foregroundStyle(colors.text)
                                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                        .multilineTextAlignment(.leading)

                                    if !metadata.isEmpty {
                                        Text(metadata)
                                            .font(Theme.Typography.rowSubtitle)
                                            .foregroundStyle(colors.textMuted)
                                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                            .multilineTextAlignment(.leading)
                                    }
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
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(metadata.isEmpty ? album.title : "\(album.title), \(metadata)")
                        .accessibilityHint("Abre el álbum")

                        OpenfyDivider(leadingInset: Theme.Spacing.md + Theme.Size.rowArtwork + Theme.Spacing.sm)
                    }
                }
            }
        }

        if !model.isLoading && model.songs.isEmpty && model.albums.isEmpty {
            Text("No hay canciones disponibles.")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)
                .padding(Theme.Spacing.xl)
        }
    }

    private func sectionHeader(_ title: String, colors: OpenfyColors) -> some View {
        Text(title)
            .font(Theme.Typography.sectionTitle)
            .foregroundStyle(colors.text)
            .padding(.horizontal, Theme.Spacing.md)
            .accessibilityAddTraits(.isHeader)
    }

    private func albumMetadata(_ album: YouTubeAlbum) -> String {
        [album.artistLine, album.year.map(String.init)]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

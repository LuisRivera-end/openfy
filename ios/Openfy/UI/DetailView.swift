import SwiftUI

/// Album or artist detail screen with large header, play-all action, song list, and artist albums.
struct DetailView: View {
    @StateObject private var model: DetailModel
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @MainActor
    init(model: @autoclosure @escaping @MainActor () -> DetailModel) {
        _model = StateObject(wrappedValue: model())
    }

    private var isArtist: Bool {
        if case .artist = model.target { return true }
        return false
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                header

                if model.isLoading && model.songs.isEmpty && model.albums.isEmpty {
                    loadingBlock
                } else if let error = model.errorMessage, model.songs.isEmpty && model.albums.isEmpty {
                    errorBlock(message: error)
                } else {
                    contentSections
                }
            }
            .padding(.bottom, Theme.Spacing.lg)
        }
        .background(Theme.Colors.background.ignoresSafeArea())
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.Colors.background, for: .navigationBar)
        .task {
            if model.songs.isEmpty && model.albums.isEmpty {
                await model.load()
            }
        }
    }

    private var header: some View {
        VStack(spacing: Theme.Spacing.md) {
            ArtworkView(
                source: model.artwork,
                resolution: .large,
                cornerRadius: isArtist ? 0 : Theme.Radius.lg,
                isCircular: isArtist
            )
            .frame(maxWidth: 220)
            .padding(.top, Theme.Spacing.sm)

            VStack(spacing: Theme.Spacing.xxs) {
                Text(model.title)
                    .font(Theme.Typography.screenTitle)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .multilineTextAlignment(.center)

                if !model.subtitle.isEmpty {
                    Text(model.subtitle)
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)

            Button {
                playback.play(model.songs.map(Track.init(song:)), startAt: 0)
            } label: {
                Label("Reproducir", systemImage: "play.fill")
            }
            .buttonStyle(AccentPillButtonStyle())
            .disabled(model.songs.isEmpty)
            .accessibilityLabel("Reproducir")
            .accessibilityHint("Reproduce todas las canciones")
        }
        .frame(maxWidth: .infinity)
    }

    private var loadingBlock: some View {
        VStack(spacing: Theme.Spacing.sm) {
            ProgressView()
                .tint(Theme.Colors.accent)
            Text("Cargando…")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(Theme.Colors.textSecondary)
        }
        .padding(.vertical, Theme.Spacing.xl)
    }

    private func errorBlock(message: String) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(Theme.Colors.error)
                .accessibilityHidden(true)

            Text(message)
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(Theme.Colors.textPrimary)
                .multilineTextAlignment(.center)

            Button("Reintentar") {
                Task { await model.load() }
            }
            .buttonStyle(AccentPillButtonStyle())
        }
        .padding(Theme.Spacing.xl)
    }

    @ViewBuilder
    private var contentSections: some View {
        if !model.songs.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                if isArtist {
                    sectionHeader("Canciones")
                }

                LazyVStack(spacing: 0) {
                    ForEach(Array(model.songs.enumerated()), id: \.element.videoId) { index, song in
                        SongRowView(
                            song: song,
                            isCurrent: playback.current?.songId == SongRecord.youtubeId(song.videoId),
                            isPlaying: playback.status == .playing || playback.status == .loading
                        ) {
                            playback.play(model.songs.map(Track.init(song:)), startAt: index)
                        }

                        Divider()
                            .overlay(Theme.Colors.border)
                            .padding(.leading, Theme.Spacing.md + Theme.Size.rowArtwork + Theme.Spacing.sm)
                    }
                }
            }
        }

        if isArtist && !model.albums.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                sectionHeader("Álbumes")

                LazyVStack(spacing: 0) {
                    ForEach(model.albums) { album in
                        let metadata = albumMetadata(album)

                        NavigationLink(value: DetailModel.Target.album(id: album.id, title: album.title)) {
                            HStack(spacing: Theme.Spacing.sm) {
                                ArtworkView(
                                    source: album.artwork,
                                    resolution: .sized(Theme.Size.rowArtwork),
                                    cornerRadius: Theme.Radius.sm
                                )
                                .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)

                                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                                    Text(album.title)
                                        .font(Theme.Typography.rowTitle)
                                        .foregroundStyle(Theme.Colors.textPrimary)
                                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                        .multilineTextAlignment(.leading)

                                    if !metadata.isEmpty {
                                        Text(metadata)
                                            .font(Theme.Typography.rowSubtitle)
                                            .foregroundStyle(Theme.Colors.textSecondary)
                                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                            .multilineTextAlignment(.leading)
                                    }
                                }

                                Spacer(minLength: Theme.Spacing.xs)

                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.Colors.textSecondary)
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

                        Divider()
                            .overlay(Theme.Colors.border)
                            .padding(.leading, Theme.Spacing.md + Theme.Size.rowArtwork + Theme.Spacing.sm)
                    }
                }
            }
        }

        if !model.isLoading && model.songs.isEmpty && model.albums.isEmpty {
            Text("No hay canciones disponibles.")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(Theme.Colors.textSecondary)
                .padding(Theme.Spacing.xl)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(Theme.Typography.sectionTitle)
            .foregroundStyle(Theme.Colors.textPrimary)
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

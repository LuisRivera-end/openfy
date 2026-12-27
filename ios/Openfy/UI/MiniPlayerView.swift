import SwiftUI

/// Persistent mini player docked above or beside `OpenfyTabBar` across all four themes and iOS 17-26.
/// Displays artwork, title/artist (or playback error), favorite heart, play/pause, next track,
/// and a high-contrast progress bar (>= 2 pt) using the active theme's accent and surface material.
struct MiniPlayerView: View {
    let isCompact: Bool
    let onTap: () -> Void

    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var library: LibraryRepository
    @Environment(LinkModel.self) private var link: LinkModel?
    @Environment(\.openfyColors) private var colors
    @Environment(\.displayScale) private var displayScale

    private var hairline: CGFloat {
        1.0 / max(displayScale, 1.0)
    }

    private var errorMessage: String? {
        if case let .failed(message) = playback.status {
            return message
        }
        return nil
    }

    private var progress: Double {
        guard playback.duration > 0 else { return 0 }
        return min(max(playback.position / playback.duration, 0), 1)
    }

    private var containerCornerRadius: CGFloat {
        if isCompact { return OpenfyShellMetrics.tabBarHeight / 2 }
        switch colors.style {
        case .classic, .glass:
            return colors.radii.player
        case .clay:
            return colors.radii.card
        case .minimal:
            return colors.radii.shell
        }
    }

    private var artworkCornerRadius: CGFloat {
        colors.style == .minimal ? 4 : max(colors.radii.art, 8)
    }

    var body: some View {
        let _ = MixStallTrace.shared.redraw("mini")
        if let peer = link?.target {
            RemoteMiniPlayerBody(peer: peer, isCompact: isCompact, onTap: onTap)
        } else if let track = playback.current {
            miniPlayerBody(for: track)
        }
    }

    private func miniPlayerBody(for track: Track) -> some View {
        let shape = RoundedRectangle(cornerRadius: containerCornerRadius, style: .continuous)

        let artworkSize: CGFloat = isCompact ? Theme.Size.miniArtwork : 40

        return VStack(spacing: 0) {
            HStack(spacing: Theme.Spacing.xxs) {
                Button(action: onTap) {
                    HStack(spacing: isCompact ? 10 : Theme.Spacing.sm) {
                        ArtworkView(
                            source: track.artwork,
                            resolution: .sized(Theme.Size.miniArtwork),
                            cornerRadius: artworkCornerRadius
                        )
                        .frame(width: artworkSize, height: artworkSize)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title)
                                .appFont((isCompact ? Theme.Typography.footnote : .subheadline).weight(.semibold))
                                .foregroundStyle(colors.text)
                                .lineLimit(1)

                            subtitleView(for: track)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(openPlayerLabel(for: track))
                .accessibilityHint("Abre el reproductor")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier(OpenfyShellIdentifiers.miniPlayer)

                HStack(spacing: 0) {
                    favoriteButton(for: track)
                    playPauseButton
                    nextButton
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.leading, isCompact ? 10 : Theme.Spacing.sm)
            .padding(.trailing, Theme.Spacing.xxs)
            .padding(.vertical, 5)

            progressTrack
                .padding(.horizontal, isCompact ? 30 : Theme.Spacing.md)
                .padding(.bottom, isCompact ? 3 : 4)
        }
        .frame(minHeight: isCompact ? OpenfyShellMetrics.tabBarHeight : OpenfyShellMetrics.miniPlayerHeight)
        .openfyShellChrome(shape, interactive: true)
        .modifier(MiniPlayerOpenGesture(onOpen: onTap))
    }

    // MARK: - Subviews

    @ViewBuilder
    private func subtitleView(for track: Track) -> some View {
        if let errorMessage {
            HStack(spacing: Theme.Spacing.xxs) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.caption2)
                    .accessibilityHidden(true)
                Text(errorMessage)
                    .appFont(.caption)
                    .lineLimit(1)
            }
            .foregroundStyle(colors.danger)
        } else if !track.artistLine.isEmpty {
            Text(track.artistLine)
                .appFont(.caption)
                .foregroundStyle(colors.secondaryForeground)
                .lineLimit(1)
        }
    }

    private func favoriteButton(for track: Track) -> some View {
        let isFavorite = library.favoriteIds.contains(track.songId)
        let activeColor = colors.isDark ? colors.accent : colors.accentText

        return Button {
            toggleFavorite(for: track)
        } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.body.weight(.semibold))
                .foregroundStyle(isFavorite ? activeColor : colors.text)
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            isFavorite
                ? "Quitar de favoritas: \(track.title)"
                : "Añadir a favoritas: \(track.title)"
        )
        .accessibilityAddTraits(isFavorite ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(OpenfyShellIdentifiers.miniPlayerFavorite)
    }

    private var playPauseButton: some View {
        Button {
            playback.togglePlayPause()
        } label: {
            Group {
                switch colors.style {
                case .clay:
                    playPauseIcon(foreground: colors.onAccent, font: .subheadline.weight(.bold))
                        .frame(width: 34, height: 34)
                        .openfySurface(.pebble)

                case .glass:
                    playPauseIcon(foreground: colors.onAccent, font: .subheadline.weight(.bold))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(colors.accent))

                case .minimal:
                    let shape = RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
                    playPauseIcon(foreground: colors.text, font: .subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .background(shape.fill(colors.surface))
                        .overlay(shape.strokeBorder(colors.glassBorder, lineWidth: hairline))

                case .classic:
                    playPauseIcon(foreground: colors.text, font: .title3)
                }
            }
            .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playback.isPlaying ? "Pausar" : "Reproducir")
        .accessibilityValue(playback.status == .loading ? "Cargando" : "")
        .accessibilityIdentifier(OpenfyShellIdentifiers.miniPlayerPlayPause)
    }

    @ViewBuilder
    private func playPauseIcon(foreground: Color, font: Font) -> some View {
        if playback.status == .loading {
            ProgressView()
                .controlSize(.small)
                .tint(foreground)
        } else {
            Image(systemName: playback.status == .playing ? "pause.fill" : "play.fill")
                .font(font)
                .foregroundStyle(foreground)
        }
    }

    private var nextButton: some View {
        Button {
            playback.next()
        } label: {
            Image(systemName: "forward.fill")
                .font(.body)
                .foregroundStyle(
                    playback.hasNext
                        ? colors.text
                        : colors.secondaryForeground.opacity(0.4)
                )
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!playback.hasNext)
        .accessibilityLabel("Siguiente")
        .accessibilityIdentifier(OpenfyShellIdentifiers.miniPlayerNext)
    }

    private var progressTrack: some View {
        let trackFill: Color = {
            if colors.style == .clay, let clay = colors.clay {
                return clay.well
            }
            return colors.text.opacity(colors.isDark ? 0.24 : 0.16)
        }()
        let activeFill = colors.isDark ? colors.accent : colors.accentText

        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackFill)
                Capsule()
                    .fill(activeFill)
                    .frame(width: max(0, proxy.size.width * progress))
            }
        }
        .frame(height: OpenfyShellMetrics.miniPlayerProgressHeight)
        .accessibilityHidden(true)
    }

    private func toggleFavorite(for track: Track) {
        if library.songsById[track.songId] != nil {
            try? library.toggleFavorite(id: track.songId)
        } else if track.source == "youtube", !track.videoId.isEmpty {
            let song = YouTubeSong(
                videoId: track.videoId,
                title: track.title,
                artists: track.artists,
                album: track.album,
                artwork: track.artwork,
                duration: track.duration
            )
            try? library.toggleFavorite(song)
        }
    }

    private func openPlayerLabel(for track: Track) -> String {
        if let errorMessage {
            return "\(track.title), \(errorMessage)"
        }
        return track.artistLine.isEmpty ? track.title : "\(track.title), \(track.artistLine)"
    }
}

import SwiftUI

/// Compact persistent mini player bar shown as a TabView bottom accessory on iOS 26+
/// or above the tab bar on iOS 17-25 and Clay/Minimal themes.
struct MiniPlayerView: View {
    let isSystemAccessory: Bool
    let onTap: () -> Void

    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors

    init(isSystemAccessory: Bool = false, onTap: @escaping () -> Void) {
        self.isSystemAccessory = isSystemAccessory
        self.onTap = onTap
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

    var body: some View {
        if let track = playback.current {
            if #available(iOS 26.0, *), isSystemAccessory {
                SystemAccessoryMiniPlayer { isInline in
                    accessoryBody(for: track, isInline: isInline)
                }
            } else {
                fallbackBody(for: track)
            }
        }
    }

    // MARK: - iOS 26 System Accessory Layout

    @ViewBuilder
    private func accessoryBody(for track: Track, isInline: Bool) -> some View {
        let artworkSize: CGFloat = isInline ? 32 : 38

        VStack(spacing: 0) {
            HStack(spacing: isInline ? Theme.Spacing.xs : Theme.Spacing.sm) {
                Button(action: onTap) {
                    HStack(spacing: isInline ? Theme.Spacing.xs : Theme.Spacing.sm) {
                        ArtworkView(
                            source: track.artwork,
                            resolution: .sized(artworkSize),
                            cornerRadius: isInline ? 6 : 8
                        )
                        .frame(width: artworkSize, height: artworkSize)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title)
                                .font(isInline ? .subheadline.weight(.semibold) : .subheadline.weight(.semibold))
                                .foregroundStyle(colors.text)
                                .lineLimit(1)

                            if !isInline {
                                subtitleView(for: track)
                            }
                        }

                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(openPlayerLabel(for: track))
                .accessibilityHint("Abre el reproductor")
                .accessibilityAddTraits(.isButton)

                HStack(spacing: 0) {
                    playPauseButton(compact: isInline)
                    if !isInline {
                        nextButton
                    }
                }
            }
            .padding(.leading, isInline ? Theme.Spacing.xs : Theme.Spacing.sm)
            .padding(.trailing, Theme.Spacing.xxs)

            if !isInline {
                progressTrack
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.bottom, 2)
            }
        }
    }

    // MARK: - iOS 17-25 & Clay/Minimal Layout

    private func fallbackBody(for track: Track) -> some View {
        let artworkSize: CGFloat = 38
        let cornerRadius: CGFloat = {
            if colors.usesSystemGlass { return 999 }
            return colors.style == .minimal ? 8 : colors.radii.player
        }()

        let inner = VStack(spacing: 0) {
            HStack(spacing: Theme.Spacing.xs) {
                Button(action: onTap) {
                    HStack(spacing: Theme.Spacing.sm) {
                        ArtworkView(
                            source: track.artwork,
                            resolution: .sized(artworkSize),
                            cornerRadius: colors.style == .minimal ? 4 : 8
                        )
                        .frame(width: artworkSize, height: artworkSize)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(colors.text)
                                .lineLimit(1)

                            subtitleView(for: track)
                        }

                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(openPlayerLabel(for: track))
                .accessibilityHint("Abre el reproductor")
                .accessibilityAddTraits(.isButton)

                HStack(spacing: 0) {
                    playPauseButton(compact: false)
                    nextButton
                }
            }
            .padding(.leading, Theme.Spacing.sm)
            .padding(.trailing, Theme.Spacing.xxs)
            .padding(.vertical, 4)

            progressTrack
                .padding(.horizontal, colors.usesSystemGlass ? Theme.Spacing.lg : 0)
        }

        return Group {
            if colors.usesSystemGlass {
                inner
                    .openfyGlass(Capsule(), interactive: true)
            } else {
                inner
                    .openfySurface(.raised, cornerRadius: cornerRadius)
            }
        }
        .padding(.horizontal, Theme.Spacing.sm)
        .padding(.top, Theme.Spacing.xxs)
        .padding(.bottom, Theme.Spacing.xs)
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
                    .font(Theme.Typography.caption)
                    .lineLimit(1)
            }
            .foregroundStyle(colors.danger)
        } else if !track.artistLine.isEmpty {
            Text(track.artistLine)
                .font(Theme.Typography.caption)
                .foregroundStyle(colors.secondaryForeground)
                .lineLimit(1)
        }
    }

    private func playPauseButton(compact: Bool) -> some View {
        Button {
            playback.togglePlayPause()
        } label: {
            Group {
                if colors.style == .clay {
                    Group {
                        if playback.status == .loading {
                            ProgressView()
                                .controlSize(.small)
                                .tint(colors.onAccent)
                        } else {
                            Image(systemName: playback.status == .playing ? "pause.fill" : "play.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(colors.onAccent)
                        }
                    }
                    .frame(width: 34, height: 34)
                    .openfySurface(.pebble)
                } else {
                    if playback.status == .loading {
                        ProgressView()
                            .controlSize(.small)
                            .tint(colors.text)
                    } else {
                        Image(systemName: playback.status == .playing ? "pause.fill" : "play.fill")
                            .font(compact ? .body.weight(.semibold) : .title3)
                            .foregroundStyle(colors.text)
                    }
                }
            }
            .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playback.isPlaying ? "Pausar" : "Reproducir")
        .accessibilityValue(playback.status == .loading ? "Cargando" : "")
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
    }

    private var progressTrack: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(colors.clay?.well ?? colors.line)
                Capsule()
                    .fill(colors.accent)
                    .frame(width: max(0, proxy.size.width * progress))
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }

    private func openPlayerLabel(for track: Track) -> String {
        if let errorMessage {
            return "\(track.title), \(errorMessage)"
        }
        return track.artistLine.isEmpty ? track.title : "\(track.title), \(track.artistLine)"
    }
}

@available(iOS 26.0, *)
private struct SystemAccessoryMiniPlayer<Content: View>: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    let content: (Bool) -> Content

    var body: some View {
        content(placement == .inline)
    }
}

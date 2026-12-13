import SwiftUI

/// Persistent bottom mini player bar shown above the safe area when a track is loaded.
struct MiniPlayerView: View {
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors
    let onTap: () -> Void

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
            VStack(spacing: 0) {
                HStack(spacing: Theme.Spacing.xs) {
                    Button(action: onTap) {
                        HStack(spacing: Theme.Spacing.sm) {
                            ArtworkView(
                                source: track.artwork,
                                resolution: .sized(Theme.Size.miniArtwork),
                                cornerRadius: colors.radii.art
                            )
                            .frame(width: Theme.Size.miniArtwork, height: Theme.Size.miniArtwork)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(Theme.Typography.rowTitle)
                                    .foregroundStyle(colors.text)
                                    .lineLimit(1)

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
                                        .foregroundStyle(colors.textMuted)
                                        .lineLimit(1)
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
                                    .frame(width: 36, height: 36)
                                    .openfySurface(.pebble)
                                } else {
                                    if playback.status == .loading {
                                        ProgressView()
                                            .tint(colors.text)
                                    } else {
                                        Image(systemName: playback.status == .playing ? "pause.fill" : "play.fill")
                                            .font(.title3)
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

                        Button {
                            playback.next()
                        } label: {
                            Image(systemName: "forward.fill")
                                .font(.body)
                                .foregroundStyle(
                                    playback.hasNext
                                        ? colors.text
                                        : colors.textMuted.opacity(0.4)
                                )
                                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!playback.hasNext)
                        .accessibilityLabel("Siguiente")
                    }
                }
                .padding(.leading, Theme.Spacing.sm)
                .padding(.trailing, Theme.Spacing.xxs)
                .padding(.vertical, Theme.Spacing.xs)

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        colors.clay?.well ?? colors.line
                        colors.accent
                            .frame(width: proxy.size.width * progress)
                    }
                }
                .frame(height: 2.5)
                .accessibilityHidden(true)
            }
            .openfySurface(.raised, cornerRadius: colors.style == .minimal ? 8 : colors.radii.player)
            .padding(.horizontal, Theme.Spacing.xs)
            .padding(.top, Theme.Spacing.xxs)
            .padding(.bottom, Theme.Spacing.xs)
            .background(colors.bg.opacity(0.95))
        }
    }

    private func openPlayerLabel(for track: Track) -> String {
        if let errorMessage {
            return "\(track.title), \(errorMessage)"
        }
        return track.artistLine.isEmpty ? track.title : "\(track.title), \(track.artistLine)"
    }
}

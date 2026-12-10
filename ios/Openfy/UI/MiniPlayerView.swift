import SwiftUI

/// Persistent bottom mini player bar shown above the safe area when a track is loaded.
struct MiniPlayerView: View {
    @EnvironmentObject private var playback: PlaybackController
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
                                cornerRadius: Theme.Radius.sm
                            )
                            .frame(width: Theme.Size.miniArtwork, height: Theme.Size.miniArtwork)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(Theme.Typography.rowTitle)
                                    .foregroundStyle(Theme.Colors.textPrimary)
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
                                    .foregroundStyle(Theme.Colors.error)
                                } else if !track.artistLine.isEmpty {
                                    Text(track.artistLine)
                                        .font(Theme.Typography.caption)
                                        .foregroundStyle(Theme.Colors.textSecondary)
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
                                if playback.status == .loading {
                                    ProgressView()
                                        .tint(Theme.Colors.textPrimary)
                                } else {
                                    Image(systemName: playback.status == .playing ? "pause.fill" : "play.fill")
                                        .font(.title3)
                                        .foregroundStyle(Theme.Colors.textPrimary)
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
                                        ? Theme.Colors.textPrimary
                                        : Theme.Colors.textSecondary.opacity(0.4)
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
                        Theme.Colors.border
                        Theme.Colors.accent
                            .frame(width: proxy.size.width * progress)
                    }
                }
                .frame(height: 2.5)
                .accessibilityHidden(true)
            }
            .background(Theme.Colors.elevated)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .strokeBorder(Theme.Colors.border, lineWidth: 0.75)
            )
            .padding(.horizontal, Theme.Spacing.xs)
            .padding(.top, Theme.Spacing.xxs)
            .padding(.bottom, Theme.Spacing.xs)
            .background(Theme.Colors.background.opacity(0.95))
        }
    }

    private func openPlayerLabel(for track: Track) -> String {
        if let errorMessage {
            return "\(track.title), \(errorMessage)"
        }
        return track.artistLine.isEmpty ? track.title : "\(track.title), \(track.artistLine)"
    }
}

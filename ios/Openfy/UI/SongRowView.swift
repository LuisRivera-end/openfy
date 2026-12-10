import SwiftUI

/// Shared song row used in SearchView and DetailView.
struct SongRowView: View {
    let song: YouTubeSong
    let isCurrent: Bool
    let isPlaying: Bool
    let onSelect: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var artistLine: String {
        song.artists.joined(separator: ", ")
    }

    private var accessibilityLabelText: String {
        artistLine.isEmpty ? song.title : "\(song.title), \(artistLine)"
    }

    private var accessibilityValueText: String {
        guard isCurrent else { return "" }
        return isPlaying ? "En reproducción" : "En pausa"
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: Theme.Spacing.sm) {
                ArtworkView(
                    source: song.artwork,
                    resolution: .sized(Theme.Size.rowArtwork),
                    cornerRadius: Theme.Radius.sm
                )
                .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)

                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    HStack(spacing: Theme.Spacing.xs) {
                        if isCurrent {
                            Image(systemName: isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                                .font(.caption)
                                .foregroundStyle(Theme.Colors.accent)
                                .accessibilityHidden(true)
                        }
                        Text(song.title)
                            .font(Theme.Typography.rowTitle)
                            .foregroundStyle(isCurrent ? Theme.Colors.accent : Theme.Colors.textPrimary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)
                    }

                    if !artistLine.isEmpty {
                        Text(artistLine)
                            .font(Theme.Typography.rowSubtitle)
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: Theme.Spacing.xs)

                if let duration = song.duration, duration > 0 {
                    Text(Theme.TimeFormat.mmss(duration))
                        .font(Theme.Typography.duration)
                        .foregroundStyle(isCurrent ? Theme.Colors.accent : Theme.Colors.textSecondary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.xs)
            .frame(minHeight: Theme.Size.minTouchTarget + Theme.Spacing.sm)
            .background(isCurrent ? Theme.Colors.surface : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityValue(accessibilityValueText)
        .accessibilityHint("Reproduce la canción")
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}

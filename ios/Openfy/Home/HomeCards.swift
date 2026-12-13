import SwiftUI

/// Favorites cover tile matching Openfy's themed heart emblem.
struct HomeFavoritesArtwork: View {
    let cornerRadius: CGFloat
    let iconFont: Font

    @Environment(\.openfyColors) private var colors

    init(cornerRadius: CGFloat, iconFont: Font = .title3) {
        self.cornerRadius = cornerRadius
        self.iconFont = iconFont
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let iconColor: Color = (colors.style == .classic && colors.isDark)
            ? colors.accent
            : colors.onAccent

        ZStack {
            shape
                .fill(colors.favoritesTint)
            Image(systemName: "heart.fill")
                .font(iconFont)
                .foregroundStyle(iconColor)
        }
        .overlay(
            shape
                .strokeBorder(colors.cardBorder, lineWidth: colors.style == .classic ? 0 : 0.75)
        )
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Compact quick-access tile used in the top 2-column grid (1-column at accessibility Dynamic Type).
struct HomeQuickAccessTile: View {
    let context: RecentContext
    let subtitle: String?

    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(context: RecentContext, subtitle: String? = nil) {
        self.context = context
        self.subtitle = subtitle
    }

    private var tileRadius: CGFloat {
        switch colors.style {
        case .minimal: return 8
        case .clay: return colors.radii.card
        case .classic, .glass: return 14
        }
    }

    private var tileShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
    }

    private var surfaceFill: Color {
        switch colors.style {
        case .classic:
            return colors.surface
        case .glass:
            return colors.surface
        case .clay:
            return colors.clay?.raised ?? colors.raised
        case .minimal:
            return colors.surface
        }
    }

    private var borderColor: Color {
        switch colors.style {
        case .classic:
            return colors.line
        case .glass:
            return colors.cardBorder
        case .clay:
            return colors.clay?.boundary ?? colors.cardBorder
        case .minimal:
            return colors.line
        }
    }

    private var resolvedSubtitle: String? {
        let value = (subtitle ?? context.subtitle).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            tileArtwork
                .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text(context.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(colors.text)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                if let resolvedSubtitle {
                    Text(resolvedSubtitle)
                        .font(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Theme.Spacing.xs)
        .padding(.vertical, Theme.Spacing.xs)
        .frame(minHeight: 60)
        .background(tileShape.fill(surfaceFill))
        .clipShape(tileShape)
        .overlay(
            tileShape.strokeBorder(borderColor, lineWidth: colors.style == .classic ? 0.5 : 1)
        )
        .contentShape(tileShape)
    }

    @ViewBuilder
    private var tileArtwork: some View {
        if context.kind == .favorites {
            HomeFavoritesArtwork(cornerRadius: colors.style == .minimal ? 4 : 8, iconFont: .body)
        } else {
            ArtworkView(
                source: context.artwork,
                resolution: .sized(44),
                cornerRadius: colors.style == .minimal ? 4 : 8,
                isCircular: false
            )
        }
    }
}

/// Dedicated quick-access tile opening "Más escuchadas" ("Tu resumen").
struct HomeMostPlayedTile: View {
    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var tileRadius: CGFloat {
        switch colors.style {
        case .minimal: return 8
        case .clay: return colors.radii.card
        case .classic, .glass: return 14
        }
    }

    private var tileShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
    }

    private var artworkShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: colors.style == .minimal ? 4 : 8, style: .continuous)
    }

    private var surfaceFill: Color {
        switch colors.style {
        case .classic, .glass, .minimal:
            return colors.surface
        case .clay:
            return colors.clay?.raised ?? colors.raised
        }
    }

    private var borderColor: Color {
        switch colors.style {
        case .classic, .minimal:
            return colors.line
        case .glass:
            return colors.cardBorder
        case .clay:
            return colors.clay?.boundary ?? colors.cardBorder
        }
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            ZStack {
                artworkShape
                    .fill(colors.raised)
                Image(systemName: "waveform")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(colors.accent)
            }
            .overlay(
                artworkShape.strokeBorder(colors.line, lineWidth: 0.5)
            )
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Más escuchadas")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(colors.text)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Tu resumen")
                    .font(.caption)
                    .foregroundStyle(colors.secondaryForeground)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Theme.Spacing.xs)
        .padding(.vertical, Theme.Spacing.xs)
        .frame(minHeight: 60)
        .background(tileShape.fill(surfaceFill))
        .clipShape(tileShape)
        .overlay(
            tileShape.strokeBorder(borderColor, lineWidth: colors.style == .classic ? 0.5 : 1)
        )
        .contentShape(tileShape)
    }
}

/// Large featured suggestion card (260 pt wide): full square artwork on top plus bottom metadata band.
struct HomeSuggestionCard: View {
    let song: YouTubeSong
    let isCurrent: Bool
    let onPlay: () -> Void
    let onAddToPlaylist: () -> Void
    let onError: (String) -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let cardWidth: CGFloat = 260

    private var artistLine: String {
        song.artists.joined(separator: ", ")
    }

    private var target: SongActionTarget {
        .youtube(song)
    }

    private var cardRadius: CGFloat {
        colors.radii.card
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
    }

    private var bandFill: Color {
        switch colors.style {
        case .classic:
            return colors.raised
        case .glass:
            return colors.glassSolid
        case .clay:
            return colors.clay?.raised ?? colors.raised
        case .minimal:
            return colors.surface
        }
    }

    private var accessibilityTitle: String {
        var parts = [song.title]
        if !artistLine.isEmpty {
            parts.append(artistLine)
        }
        if isCurrent {
            parts.append("Reproduciendo")
        }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button(action: onPlay) {
                cardContent
            }
            .buttonStyle(HomeCardButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityTitle)
            .accessibilityHint("Toca dos veces para reproducir")
            .accessibilityAction(named: "Reproducir") {
                onPlay()
            }

            SongMoreButton(
                target: target,
                onAddToPlaylist: onAddToPlaylist,
                onError: onError
            )
            .padding(.trailing, Theme.Spacing.xxs)
            .padding(.bottom, Theme.Spacing.xxs)
        }
        .frame(width: Self.cardWidth)
        .contextMenu {
            SongActionsMenuContent(
                target: target,
                onAddToPlaylist: onAddToPlaylist,
                onError: onError
            )
        }
    }

    @ViewBuilder
    private var cardContent: some View {
        let isMinimal = colors.style == .minimal
        let isClay = colors.style == .clay
        let artPadding: CGFloat = isClay ? 10 : 0
        let artSize = Self.cardWidth - (artPadding * 2)

        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                ArtworkView(
                    source: song.artwork,
                    resolution: .large,
                    cornerRadius: isClay ? colors.radii.art : (isMinimal ? colors.radii.art : 0),
                    isCircular: false
                )
                .frame(width: artSize, height: artSize)
                .padding(.top, artPadding)
                .padding(.horizontal, artPadding)

                if isCurrent {
                    nowPlayingBadge
                        .padding(Theme.Spacing.xs + artPadding)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isCurrent && isMinimal ? colors.accentText : colors.text)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .multilineTextAlignment(.leading)

                if !artistLine.isEmpty {
                    Text(artistLine)
                        .font(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 65, alignment: .leading)
            .padding(.leading, isMinimal ? 0 : Theme.Spacing.sm)
            .padding(.trailing, Theme.Size.minTouchTarget)
            .padding(.vertical, Theme.Spacing.xs)
            .background(isMinimal ? Color.clear : bandFill)
        }
        .background(isMinimal ? Color.clear : bandFill)
        .clipShape(cardShape)
        .overlay(
            cardShape.strokeBorder(
                isMinimal ? Color.clear : colors.cardBorder,
                lineWidth: colors.style == .classic || isMinimal ? 0 : 1
            )
        )
    }

    private var nowPlayingBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "waveform")
                .font(.caption2.weight(.bold))
        }
        .foregroundStyle(colors.onAccent)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Capsule().fill(colors.accent))
        .accessibilityHidden(true)
    }
}

/// Square/circular 156 pt card used in horizontal shelves (releases, recents, collections).
struct HomeCollectionCard: View {
    let title: String
    let subtitle: String
    let artwork: String?
    let isFavorite: Bool
    let isArtist: Bool

    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let cardWidth: CGFloat = 156

    init(
        title: String,
        subtitle: String,
        artwork: String?,
        isFavorite: Bool = false,
        isArtist: Bool = false
    ) {
        self.title = title
        self.subtitle = subtitle
        self.artwork = artwork
        self.isFavorite = isFavorite
        self.isArtist = isArtist
    }

    private var cardPadding: CGFloat {
        switch colors.style {
        case .glass, .clay:
            return 8
        case .classic, .minimal:
            return 0
        }
    }

    private var artworkSize: CGFloat {
        Self.cardWidth - (cardPadding * 2)
    }

    private var containerFill: Color {
        switch colors.style {
        case .glass:
            return colors.glass
        case .clay:
            return colors.clay?.raised ?? colors.raised
        case .classic, .minimal:
            return .clear
        }
    }

    private var containerShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            coverView
                .frame(width: artworkSize, height: artworkSize)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(colors.text)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                    .multilineTextAlignment(.leading)

                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(cardPadding)
        .frame(width: Self.cardWidth, alignment: .topLeading)
        .background(containerShape.fill(containerFill))
        .overlay(
            containerShape.strokeBorder(
                (colors.style == .glass || colors.style == .clay) ? colors.cardBorder : .clear,
                lineWidth: 1
            )
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var coverView: some View {
        if isFavorite {
            HomeFavoritesArtwork(cornerRadius: colors.radii.card, iconFont: .largeTitle)
        } else {
            ArtworkView(
                source: artwork,
                resolution: .sized(artworkSize),
                cornerRadius: isArtist ? 0 : colors.radii.card,
                isCircular: isArtist
            )
        }
    }
}

/// Subtle tactile press response that respects Reduce Motion.
struct HomeCardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.88 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

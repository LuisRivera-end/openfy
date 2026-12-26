import SwiftUI

/// Visual source rendered inside `OpenfyArtwork`, `OpenfyTile`, `OpenfyCard`, `CollectionHeader`, and `OpenfySheetMenu`.
enum OpenfyArtworkKind: Equatable, Hashable, Sendable {
    /// Single remote URL or local file path rendered via `ArtworkView`.
    case remote(String?)
    /// Themed heart artwork for "Favoritas".
    case favorites
    /// 2x2 grid of up to four artwork sources (falls back to a themed playlist emblem when empty).
    case mosaic([String])
    /// Themed symbol tile (e.g. "waveform" for "Más reproducidas").
    case symbol(String)
}

/// Shared press-feedback button style that respects Reduce Motion and Minimal's flat aesthetic.
struct OpenfyPressButtonStyle: ButtonStyle {
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let isMinimal = colors.style == .minimal
        let scale: CGFloat = {
            guard configuration.isPressed && !reduceMotion && !isMinimal else { return 1 }
            return colors.style == .clay ? 0.97 : 0.98
        }()
        let opacity: Double = configuration.isPressed ? (isMinimal ? 0.82 : 0.9) : 1

        return configuration.label
            .opacity(opacity)
            .scaleEffect(scale)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Reusable square or circular artwork renderer supporting remote covers, Favorites, 2x2 mosaics, and symbols.
struct OpenfyArtwork: View {
    let kind: OpenfyArtworkKind
    let resolutionSize: CGFloat
    let cornerRadius: CGFloat?
    let isCircular: Bool

    @Environment(\.openfyColors) private var colors
    @Environment(\.displayScale) private var displayScale

    init(
        kind: OpenfyArtworkKind,
        resolutionSize: CGFloat = 152,
        cornerRadius: CGFloat? = nil,
        isCircular: Bool = false
    ) {
        self.kind = kind
        self.resolutionSize = resolutionSize
        self.cornerRadius = cornerRadius
        self.isCircular = isCircular
    }

    private var effectiveCornerRadius: CGFloat {
        cornerRadius ?? colors.radii.art
    }

    private var hairline: CGFloat {
        1.0 / max(displayScale, 1.0)
    }

    private var borderWidth: CGFloat {
        colors.style == .minimal ? hairline : 0.5
    }

    var body: some View {
        Group {
            switch kind {
            case let .remote(source):
                ArtworkView(
                    source: source,
                    resolution: resolutionSize >= 180 ? .large : .sized(resolutionSize),
                    cornerRadius: effectiveCornerRadius,
                    isCircular: isCircular
                )

            case .favorites:
                favoritesContent
                    .aspectRatio(1, contentMode: .fit)
                    .modifier(OpenfyArtworkClipModifier(
                        cornerRadius: effectiveCornerRadius,
                        isCircular: isCircular,
                        borderColor: favoritesBorderColor,
                        borderWidth: colors.style == .minimal ? 1 : borderWidth
                    ))

            case let .mosaic(sources):
                mosaicContent(sources: sources)
                    .aspectRatio(1, contentMode: .fit)
                    .modifier(OpenfyArtworkClipModifier(
                        cornerRadius: effectiveCornerRadius,
                        isCircular: isCircular,
                        borderColor: colors.style == .minimal ? colors.glassBorder : colors.line,
                        borderWidth: colors.style == .minimal ? 1 : borderWidth
                    ))

            case let .symbol(systemName):
                symbolContent(systemName: systemName)
                    .aspectRatio(1, contentMode: .fit)
                    .modifier(OpenfyArtworkClipModifier(
                        cornerRadius: effectiveCornerRadius,
                        isCircular: isCircular,
                        borderColor: colors.style == .minimal ? colors.glassBorder : colors.line,
                        borderWidth: colors.style == .minimal ? 1 : borderWidth
                    ))
            }
        }
        .accessibilityHidden(true)
    }

    private var favoritesBorderColor: Color {
        switch colors.style {
        case .minimal:
            return colors.glassBorder
        case .classic:
            return .clear
        case .glass, .clay:
            return colors.cardBorder
        }
    }

    @ViewBuilder
    private var favoritesContent: some View {
        let iconSize = max(16, resolutionSize * 0.4)
        ZStack {
            favoritesBackground
            Image(systemName: colors.style == .minimal ? "heart" : "heart.fill")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(favoritesIconColor)
        }
    }

    @ViewBuilder
    private var favoritesBackground: some View {
        switch colors.style {
        case .minimal:
            colors.surface
        case .clay:
            colors.artworkFallback
        case .classic:
            if colors.isDark {
                colors.favoritesTint
            } else {
                colors.surface.overlay(colors.accent.opacity(0.11))
            }
        case .glass:
            if colors.isDark {
                LinearGradient(
                    colors: [colors.accentSoft, colors.accent],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            } else {
                colors.tile
            }
        }
    }

    private var favoritesIconColor: Color {
        switch colors.style {
        case .minimal:
            return colors.text
        case .clay:
            return colors.accent
        case .classic:
            return colors.accent
        case .glass:
            return colors.isDark ? colors.onAccent : colors.accent
        }
    }

    @ViewBuilder
    private func mosaicContent(sources: [String]) -> some View {
        let cleaned = Array(sources.prefix(4))
        if cleaned.isEmpty {
            symbolContent(systemName: "music.note.list")
        } else if cleaned.count == 1, let only = cleaned.first {
            ArtworkView(
                source: only,
                resolution: resolutionSize >= 180 ? .large : .sized(resolutionSize),
                cornerRadius: 0,
                isCircular: false
            )
        } else {
            let tileResolution = max(24, resolutionSize / 2)
            VStack(spacing: 1) {
                HStack(spacing: 1) {
                    mosaicCell(cleaned.indices.contains(0) ? cleaned[0] : nil, size: tileResolution)
                    mosaicCell(cleaned.indices.contains(1) ? cleaned[1] : nil, size: tileResolution)
                }
                HStack(spacing: 1) {
                    mosaicCell(cleaned.indices.contains(2) ? cleaned[2] : nil, size: tileResolution)
                    mosaicCell(cleaned.indices.contains(3) ? cleaned[3] : nil, size: tileResolution)
                }
            }
            .background(colors.bg)
        }
    }

    @ViewBuilder
    private func mosaicCell(_ source: String?, size: CGFloat) -> some View {
        if let source {
            ArtworkView(
                source: source,
                resolution: .sized(size),
                cornerRadius: 0,
                isCircular: false
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            colors.artworkFallback
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func symbolContent(systemName: String) -> some View {
        let iconSize = max(16, resolutionSize * 0.36)
        let bg: Color = colors.style == .minimal ? colors.surface : colors.artworkFallback
        let tint: Color = colors.style == .minimal ? colors.text : colors.accent
        return ZStack {
            bg
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(tint)
        }
    }
}

private struct OpenfyArtworkClipModifier: ViewModifier {
    let cornerRadius: CGFloat
    let isCircular: Bool
    let borderColor: Color
    let borderWidth: CGFloat

    func body(content: Content) -> some View {
        if isCircular {
            content
                .clipShape(Circle())
                .overlay(
                    Circle().strokeBorder(borderColor, lineWidth: borderWidth)
                )
        } else {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            content
                .clipShape(shape)
                .overlay(
                    shape.strokeBorder(borderColor, lineWidth: borderWidth)
                )
        }
    }
}

/// Compact horizontal artwork tile with a 2-line title, optional 1-line subtitle, and stable row height.
/// Intended for quick-access grids (2x2 on standard text sizes, 1-column at accessibility Dynamic Type).
struct OpenfyTile: View {
    let artwork: OpenfyArtworkKind
    let title: String
    let subtitle: String?
    let action: (() -> Void)?

    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        artwork: OpenfyArtworkKind,
        title: String,
        subtitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.artwork = artwork
        self.title = title
        self.subtitle = subtitle
        self.action = action
    }

    private var tileCornerRadius: CGFloat {
        switch colors.style {
        case .clay:
            return colors.radii.art
        case .classic, .glass, .minimal:
            return colors.radii.row
        }
    }

    private var innerArtworkRadius: CGFloat {
        switch colors.style {
        case .clay:
            return max(8, colors.radii.art - 4)
        case .classic, .glass, .minimal:
            return colors.radii.art
        }
    }

    private var resolvedSubtitle: String? {
        let trimmed = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private var combinedAccessibilityLabel: String {
        if let resolvedSubtitle {
            return "\(title), \(resolvedSubtitle)"
        }
        return title
    }

    var body: some View {
        if let action {
            Button(action: action) {
                tileBody
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(combinedAccessibilityLabel)
        } else {
            tileBody
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(combinedAccessibilityLabel)
        }
    }

    private var tileBody: some View {
        HStack(spacing: 10) {
            OpenfyArtwork(
                kind: artwork,
                resolutionSize: 48,
                cornerRadius: innerArtworkRadius,
                isCircular: false
            )
            .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .openfyFont(.titleSmall)
                    .foregroundStyle(colors.text)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2, reservesSpace: !dynamicTypeSize.isAccessibilitySize)
                    .multilineTextAlignment(.leading)

                if let resolvedSubtitle {
                    Text(resolvedSubtitle)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, minHeight: 60, maxHeight: .infinity, alignment: .leading)
        .openfySurface(.surface, cornerRadius: tileCornerRadius)
        .contentShape(RoundedRectangle(cornerRadius: tileCornerRadius, style: .continuous))
    }
}

/// Vertical artwork card with stable height, 2-line title, 1-line subtitle, and active-theme radii.
struct OpenfyCard: View {
    let artwork: OpenfyArtworkKind
    let title: String
    let subtitle: String?
    let isCircular: Bool
    let width: CGFloat?
    let action: (() -> Void)?

    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        artwork: OpenfyArtworkKind,
        title: String,
        subtitle: String? = nil,
        isCircular: Bool = false,
        width: CGFloat? = 152,
        action: (() -> Void)? = nil
    ) {
        self.artwork = artwork
        self.title = title
        self.subtitle = subtitle
        self.isCircular = isCircular
        self.width = width
        self.action = action
    }

    private var usesFramedContainer: Bool {
        #if os(macOS)
        return false
        #else
        return colors.style == .clay || colors.style == .glass
        #endif
    }

    private var innerPadding: CGFloat {
        usesFramedContainer ? 8 : 0
    }

    private var artworkRadius: CGFloat {
        if isCircular { return 0 }
        #if os(macOS)
        switch colors.style {
        case .clay: return 14
        case .minimal: return 6
        case .classic, .glass: return 11
        }
        #else
        switch colors.style {
        case .clay:
            return colors.radii.art
        case .glass:
            return colors.radii.row
        case .classic, .minimal:
            return colors.radii.card
        }
        #endif
    }

    private var resolvedSubtitle: String? {
        let trimmed = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private var textAlignment: TextAlignment {
        isCircular ? .center : .leading
    }

    private var stackAlignment: HorizontalAlignment {
        isCircular ? .center : .leading
    }

    private var combinedAccessibilityLabel: String {
        if let resolvedSubtitle {
            return "\(title), \(resolvedSubtitle)"
        }
        return title
    }

    var body: some View {
        Group {
            if let action {
                Button(action: action) {
                    cardSurface
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(combinedAccessibilityLabel)
            } else {
                cardSurface
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(combinedAccessibilityLabel)
            }
        }
    }

    @ViewBuilder
    private var cardSurface: some View {
        let content = cardLayout
            .padding(innerPadding)
            .modifier(OpenfyCardWidthModifier(width: width, centered: isCircular))

        if usesFramedContainer {
            content
                .openfySurface(.surface, cornerRadius: colors.radii.card)
                .contentShape(RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous))
        } else {
            content
                .contentShape(Rectangle())
        }
    }

    private var cardLayout: some View {
        let resolution = max(80, (width ?? 160) - (innerPadding * 2))

        return VStack(alignment: stackAlignment, spacing: 8) {
            OpenfyArtwork(
                kind: artwork,
                resolutionSize: resolution,
                cornerRadius: artworkRadius,
                isCircular: isCircular
            )
            .frame(maxWidth: .infinity)

            VStack(alignment: stackAlignment, spacing: 2) {
                Text(title)
                    .openfyFont(.titleSmall)
                    .foregroundStyle(colors.text)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2, reservesSpace: !dynamicTypeSize.isAccessibilitySize)
                    .multilineTextAlignment(textAlignment)

                if let resolvedSubtitle {
                    Text(resolvedSubtitle)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1, reservesSpace: !dynamicTypeSize.isAccessibilitySize)
                        .multilineTextAlignment(textAlignment)
                }
            }
            .frame(maxWidth: .infinity, alignment: isCircular ? .center : .leading)
        }
    }
}

private struct OpenfyCardWidthModifier: ViewModifier {
    let width: CGFloat?
    let centered: Bool

    func body(content: Content) -> some View {
        if let width {
            content.frame(width: width, alignment: centered ? .top : .topLeading)
        } else {
            content.frame(maxWidth: .infinity, alignment: centered ? .top : .topLeading)
        }
    }
}

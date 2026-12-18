import SwiftUI

/// In-memory cache of extracted dominant artwork hexes used to tint feature cards across Home and Search.
@MainActor
enum OpenfyArtworkTintCache {
    private static var cache: [String: String] = [:]

    static func cachedHex(for artwork: String?) -> String? {
        guard let key = normalizedKey(artwork) else { return nil }
        return cache[key]
    }

    static func resolveHex(for artwork: String?) async -> String? {
        guard let key = normalizedKey(artwork) else { return nil }
        if let existing = cache[key] {
            return existing
        }
        guard let extracted = await ClayTint.extractHex(fromArtwork: key) else {
            return nil
        }
        cache[key] = extracted
        return extracted
    }

    private static func normalizedKey(_ artwork: String?) -> String? {
        guard let trimmed = artwork?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

/// Favorites cover tile matching Openfy's themed heart emblem.
struct HomeFavoritesArtwork: View {
    let cornerRadius: CGFloat
    let iconFont: Font

    init(cornerRadius: CGFloat, iconFont: Font = .title3) {
        self.cornerRadius = cornerRadius
        self.iconFont = iconFont
    }

    var body: some View {
        OpenfyArtwork(
            kind: .favorites,
            resolutionSize: 156,
            cornerRadius: cornerRadius,
            isCircular: false
        )
    }
}

/// Compact quick-access tile built on `OpenfyTile` with uniform height across the 2-column grid
/// (and single-column expansion at accessibility Dynamic Type sizes).
struct HomeQuickAccessTile: View {
    let context: RecentContext
    let subtitle: String?
    let artworkKind: OpenfyArtworkKind?

    init(
        context: RecentContext,
        subtitle: String? = nil,
        artworkKind: OpenfyArtworkKind? = nil
    ) {
        self.context = context
        self.subtitle = subtitle
        self.artworkKind = artworkKind
    }

    private var resolvedArtwork: OpenfyArtworkKind {
        if let artworkKind {
            return artworkKind
        }
        if context.kind == .favorites {
            return .favorites
        }
        if context.kind == .playlist, (context.artwork ?? "").isEmpty {
            return .symbol("music.note.list")
        }
        return .remote(context.artwork)
    }

    var body: some View {
        // Keep quick-access tiles title-only visually (matching Android) so every 2x2 tile shares
        // an identical height while callers pass the subtitle into the combined VoiceOver label.
        OpenfyTile(
            artwork: resolvedArtwork,
            title: context.title,
            subtitle: nil
        )
    }
}

/// Dedicated quick-access tile for the user's most played tracks, matching `HomeQuickAccessTile` height.
struct HomeMostPlayedTile: View {
    var body: some View {
        OpenfyTile(
            artwork: .symbol("waveform"),
            title: "Más reproducidas",
            subtitle: nil
        )
    }
}

/// Large featured suggestion card (260 pt wide): full square artwork on top plus bottom metadata band.
/// Classic and Glass use a dark cover-tinted bottom band; Clay uses molded inset framing; Minimal is frameless.
struct HomeSuggestionCard: View {
    let song: YouTubeSong
    let isCurrent: Bool
    let onPlay: () -> Void
    let onAddToPlaylist: () -> Void
    let onError: (String) -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var extractedTintHex: String?

    static let cardWidth: CGFloat = 260

    private var artistLine: String {
        song.artists.joined(separator: ", ")
    }

    private var target: SongActionTarget {
        .youtube(song)
    }

    private var usesTintedBand: Bool {
        colors.style == .classic || colors.style == .glass
    }

    private var resolvedTintHex: String? {
        extractedTintHex ?? OpenfyArtworkTintCache.cachedHex(for: song.artwork)
    }

    private var tintedColors: OpenfyColors {
        colors.resolvedTintedDark(tintHex: resolvedTintHex)
    }

    private var cardRadius: CGFloat {
        usesTintedBand ? colors.radii.player : colors.radii.card
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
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
        let moreColors = usesTintedBand ? tintedColors : colors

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
            .environment(\.openfyColors, moreColors)
            .padding(.trailing, Theme.Spacing.xxs)
            .padding(.bottom, Theme.Spacing.xs)
        }
        .frame(width: Self.cardWidth)
        .contextMenu {
            SongActionsMenuContent(
                target: target,
                onAddToPlaylist: onAddToPlaylist,
                onError: onError
            )
        }
        .task(id: "\(colors.style.rawValue):\(song.artwork ?? "")") {
            extractedTintHex = nil
            guard usesTintedBand else { return }
            if let cached = OpenfyArtworkTintCache.cachedHex(for: song.artwork) {
                extractedTintHex = cached
                return
            }
            let hex = await OpenfyArtworkTintCache.resolveHex(for: song.artwork)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                extractedTintHex = hex
            } else {
                withAnimation(.easeInOut(duration: 0.24)) {
                    extractedTintHex = hex
                }
            }
        }
    }

    @ViewBuilder
    private var cardContent: some View {
        switch colors.style {
        case .minimal:
            minimalContent
        case .clay:
            clayContent
        case .classic, .glass:
            tintedBandContent
        }
    }

    private var minimalContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                OpenfyArtwork(
                    kind: .remote(song.artwork),
                    resolutionSize: Self.cardWidth,
                    cornerRadius: colors.radii.card,
                    isCircular: false
                )
                .frame(width: Self.cardWidth, height: Self.cardWidth)

                if isCurrent {
                    nowPlayingBadge(accent: colors.accent, onAccent: colors.onAccent)
                        .padding(Theme.Spacing.xs)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .openfyFont(.titleSmall)
                    .foregroundStyle(isCurrent ? colors.accentText : colors.text)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1, reservesSpace: !dynamicTypeSize.isAccessibilitySize)
                    .multilineTextAlignment(.leading)

                if !artistLine.isEmpty {
                    Text(artistLine)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1, reservesSpace: !dynamicTypeSize.isAccessibilitySize)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .padding(.trailing, OpenfyLayout.minTouchTarget)
        }
        .contentShape(Rectangle())
    }

    private var clayContent: some View {
        let insetPadding: CGFloat = 10
        let artSize = Self.cardWidth - (insetPadding * 2)

        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                OpenfyArtwork(
                    kind: .remote(song.artwork),
                    resolutionSize: artSize,
                    cornerRadius: colors.radii.art,
                    isCircular: false
                )
                .frame(width: artSize, height: artSize)

                if isCurrent {
                    nowPlayingBadge(accent: colors.accent, onAccent: colors.onAccent)
                        .padding(Theme.Spacing.xs)
                }
            }
            .padding(.top, insetPadding)
            .padding(.horizontal, insetPadding)

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .openfyFont(.titleSmall)
                    .foregroundStyle(colors.text)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1, reservesSpace: !dynamicTypeSize.isAccessibilitySize)
                    .multilineTextAlignment(.leading)

                if !artistLine.isEmpty {
                    Text(artistLine)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1, reservesSpace: !dynamicTypeSize.isAccessibilitySize)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 65, alignment: .leading)
            .padding(.leading, Theme.Spacing.sm)
            .padding(.trailing, OpenfyLayout.minTouchTarget)
            .padding(.vertical, Theme.Spacing.xs)
        }
        .openfySurface(.surface, cornerRadius: colors.radii.card)
        .contentShape(cardShape)
    }

    private var tintedBandContent: some View {
        let active = tintedColors
        let isGlass = colors.style == .glass
        let shadowColor: Color = (isGlass && !colors.isDark)
            ? colors.glassShadow.opacity(0.16)
            : .clear

        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                OpenfyArtwork(
                    kind: .remote(song.artwork),
                    resolutionSize: Self.cardWidth,
                    cornerRadius: 0,
                    isCircular: false
                )
                .frame(width: Self.cardWidth, height: Self.cardWidth)

                if isCurrent {
                    nowPlayingBadge(accent: active.accent, onAccent: active.onAccent)
                        .padding(Theme.Spacing.xs)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .openfyFont(.titleSmall)
                    .foregroundStyle(active.text)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1, reservesSpace: !dynamicTypeSize.isAccessibilitySize)
                    .multilineTextAlignment(.leading)

                if !artistLine.isEmpty {
                    Text(artistLine)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(active.textMuted)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1, reservesSpace: !dynamicTypeSize.isAccessibilitySize)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 65, alignment: .leading)
            .padding(.leading, Theme.Spacing.sm)
            .padding(.trailing, OpenfyLayout.minTouchTarget)
            .padding(.vertical, Theme.Spacing.xs)
            .background(
                LinearGradient(
                    colors: [active.surface, active.bg],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
        .background(active.bg)
        .clipShape(cardShape)
        .overlay(
            cardShape.strokeBorder(
                isGlass ? colors.cardBorder : .clear,
                lineWidth: isGlass ? 1 : 0
            )
        )
        .shadow(color: shadowColor, radius: 6, x: 0, y: 3)
        .contentShape(cardShape)
    }

    private func nowPlayingBadge(accent: Color, onAccent: Color) -> some View {
        let badgeShape = RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
        return Image(systemName: "waveform")
            .font(.caption2.weight(.bold))
            .foregroundStyle(onAccent)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(badgeShape.fill(accent))
            .accessibilityHidden(true)
    }
}

/// Square/circular 156 pt card built on `OpenfyCard` for Home horizontal shelves
/// (releases, recents, and collections).
struct HomeCollectionCard: View {
    let title: String
    let subtitle: String
    let artworkKind: OpenfyArtworkKind
    let isArtist: Bool

    static let cardWidth: CGFloat = 156

    init(
        title: String,
        subtitle: String,
        artwork: String?,
        isFavorite: Bool = false,
        isArtist: Bool = false
    ) {
        self.title = title
        self.subtitle = subtitle
        self.artworkKind = isFavorite ? .favorites : .remote(artwork)
        self.isArtist = isArtist
    }

    init(
        title: String,
        subtitle: String,
        artworkKind: OpenfyArtworkKind,
        isArtist: Bool = false
    ) {
        self.title = title
        self.subtitle = subtitle
        self.artworkKind = artworkKind
        self.isArtist = isArtist
    }

    var body: some View {
        OpenfyCard(
            artwork: artworkKind,
            title: title,
            subtitle: subtitle,
            isCircular: isArtist,
            width: Self.cardWidth
        )
    }
}

/// Subtle tactile press response aligned with `OpenfyPressButtonStyle` and Reduce Motion.
struct HomeCardButtonStyle: ButtonStyle {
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

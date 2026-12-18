import SwiftUI

/// Featured annual Recap card placed first inside "Sugerencias para ti" on Home.
/// Matches `HomeSuggestionCard` width (260 pt) and adapts radii, elevation, and borders
/// to Classic, Glass, Clay, and Minimal themes while preserving the jewel Recap stage.
struct RecapHomeCard: View {
    let summary: RecapSummary
    let seen: Bool
    let onTap: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let cardHeight: CGFloat = 325

    // Dedicated jewel-stage palette matching Android's RecapHomeCard.
    private static let cardBg = Color(openfyHex: "#0D3236")
    private static let artBg = Color(openfyHex: "#0B262E")
    private static let mosaicBg = Color(openfyHex: "#0B2429")
    private static let emeraldGlow = Color(openfyHex: "#167A69")
    private static let purpleGlow = Color(openfyHex: "#5528A3")
    private static let accent = Color(openfyHex: "#6CF5BA")
    private static let onAccent = Color(openfyHex: "#062216")
    private static let accentAlt = Color(openfyHex: "#D5C4FF")
    private static let subtitleInk = Color(openfyHex: "#C5E6DC")
    private static let seenBorder = Color(openfyHex: "#8CB2FF5C")
    private static let bandMid = Color(openfyHex: "#0A2024EB")
    private static let bandBot = Color(openfyHex: "#0A2024")

    private var covers: [String] {
        RecapStoryFormat.coverURLs(from: summary, max: 4)
    }

    private var yearLabel: String {
        RecapStoryFormat.readySubject(for: summary.periodId)
    }

    private var headline: String {
        "Tu resumen \(yearLabel)"
    }

    private var subtitle: String {
        "\(RecapStoryFormat.minutes(summary.totals.listenedMs)) min escuchados"
    }

    private var ctaLabel: String {
        seen ? "Volver a ver" : "Ver resumen"
    }

    private var cardRadius: CGFloat {
        switch colors.style {
        case .classic, .glass:
            return colors.radii.player
        case .clay, .minimal:
            return colors.radii.card
        }
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
    }

    private var borderWidth: CGFloat {
        switch colors.style {
        case .clay:
            return 0
        case .minimal:
            return seen ? 1 : 1.5
        case .classic, .glass:
            return 1.5
        }
    }

    private var borderColor: Color {
        seen ? Self.seenBorder : Self.accent
    }

    private var shadowColor: Color {
        switch colors.style {
        case .clay:
            return colors.clay?.dropAmbient ?? .clear
        case .minimal:
            return .clear
        case .classic, .glass:
            return seen ? .clear : Self.accent.opacity(0.24)
        }
    }

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .bottom) {
                upperStage
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                bottomInfoBand
            }
            .frame(width: HomeSuggestionCard.cardWidth)
            .frame(
                minHeight: Self.cardHeight,
                maxHeight: dynamicTypeSize.isAccessibilitySize ? nil : Self.cardHeight
            )
            .background(Self.cardBg)
            .clipShape(cardShape)
            .overlay {
                if borderWidth > 0 {
                    cardShape.strokeBorder(borderColor, lineWidth: borderWidth)
                } else if colors.style == .clay, let clay = colors.clay {
                    cardShape.strokeBorder(
                        LinearGradient(
                            colors: [clay.highlight, .clear, clay.shade],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.25
                    )
                }
            }
            .shadow(
                color: shadowColor,
                radius: colors.style == .minimal ? 0 : 12,
                x: 0,
                y: colors.style == .clay ? 6 : 4
            )
            .contentShape(cardShape)
        }
        .buttonStyle(HomeCardButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(headline). \(subtitle). \(ctaLabel)")
        .accessibilityHint("Abre la historia de tu resumen anual")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("openfy.home.recapCard")
    }

    private var upperStage: some View {
        let stageHeight = HomeSuggestionCard.cardWidth
        let mosaicRadius = min(18, max(colors.radii.card, 10))
        let mosaicShape = RoundedRectangle(cornerRadius: mosaicRadius, style: .continuous)
        let tileRadius = min(10, max(colors.radii.art, 6))

        return ZStack {
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size)
                let maxDim = max(size.width, size.height)
                let minDim = min(size.width, size.height)

                context.fill(
                    Path(rect),
                    with: .radialGradient(
                        Gradient(colors: [Self.emeraldGlow, .clear]),
                        center: CGPoint(x: size.width * 0.15, y: size.height * 0.15),
                        startRadius: 0,
                        endRadius: maxDim * 0.95
                    )
                )

                context.fill(
                    Path(rect),
                    with: .radialGradient(
                        Gradient(colors: [Self.purpleGlow, .clear]),
                        center: CGPoint(x: size.width * 0.88, y: size.height * 0.88),
                        startRadius: 0,
                        endRadius: maxDim * 0.85
                    )
                )

                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let innerRadius = minDim * 0.37
                let innerRect = CGRect(
                    x: center.x - innerRadius,
                    y: center.y - innerRadius,
                    width: innerRadius * 2,
                    height: innerRadius * 2
                )
                context.stroke(
                    Path(ellipseIn: innerRect),
                    with: .color(Self.accent.opacity(seen ? 0.14 : 0.24)),
                    lineWidth: 1.5
                )

                let outerRadius = minDim * 0.49
                let outerRect = CGRect(
                    x: center.x - outerRadius,
                    y: center.y - outerRadius,
                    width: outerRadius * 2,
                    height: outerRadius * 2
                )
                context.stroke(
                    Path(ellipseIn: outerRect),
                    with: .color(Self.accentAlt.opacity(seen ? 0.10 : 0.16)),
                    lineWidth: 1
                )
            }

            if !seen {
                Circle()
                    .fill(Self.accent)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(Self.artBg, lineWidth: 2))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(16)
                    .accessibilityHidden(true)
            }

            // 2x2 cover mosaic
            let mosaicSize = stageHeight * 0.72
            VStack(spacing: 7) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 7) {
                        ForEach(0..<2, id: \.self) { col in
                            let idx = row * 2 + col
                            let source = idx < covers.count ? covers[idx] : covers.first
                            mosaicTile(source: source, cornerRadius: tileRadius)
                        }
                    }
                }
            }
            .padding(7)
            .frame(width: mosaicSize, height: mosaicSize)
            .background(Self.mosaicBg)
            .clipShape(mosaicShape)
            .overlay(
                mosaicShape.strokeBorder(Self.accent.opacity(0.6), lineWidth: 1.5)
            )
            .shadow(color: Color.black.opacity(0.4), radius: 12, x: 0, y: 6)
            .padding(.bottom, 12)
        }
        .frame(width: HomeSuggestionCard.cardWidth, height: stageHeight)
        .background(Self.artBg)
    }

    @ViewBuilder
    private func mosaicTile(source: String?, cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if let source, !source.isEmpty {
            ArtworkView(
                source: source,
                resolution: .sized(96),
                cornerRadius: cornerRadius,
                isCircular: false
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(shape)
        } else {
            LinearGradient(
                colors: [Self.emeraldGlow.opacity(0.55), Self.purpleGlow.opacity(0.55)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(shape)
        }
    }

    private var bottomInfoBand: some View {
        let ctaRadius = colors.style == .minimal ? colors.radii.control : 999
        let ctaShape = RoundedRectangle(cornerRadius: ctaRadius, style: .continuous)

        return VStack(alignment: .leading, spacing: 8) {
            Text(headline)
                .font(OpenfyType.font(size: 16, weight: .bold, relativeTo: .headline))
                .foregroundStyle(Color.white)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .multilineTextAlignment(.leading)

            HStack(alignment: .center, spacing: 8) {
                Text(subtitle)
                    .font(OpenfyType.font(size: 12, weight: .semibold, relativeTo: .caption).monospacedDigit())
                    .foregroundStyle(Self.subtitleInk)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(ctaLabel)
                    .font(OpenfyType.font(size: 12, weight: .bold, relativeTo: .caption))
                    .foregroundStyle(seen ? Color.white : Self.onAccent)
                    .lineLimit(1)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .frame(minHeight: 32)
                    .background(
                        ctaShape.fill(seen ? Color.white.opacity(0.08) : Self.accent)
                    )
                    .overlay {
                        if seen {
                            ctaShape.strokeBorder(Color.white.opacity(0.38), lineWidth: 1.5)
                        }
                    }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 26)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: Self.bandMid, location: 0.36),
                    .init(color: Self.bandBot, location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}

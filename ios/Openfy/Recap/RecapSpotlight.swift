import SwiftUI

/// Visual variant for the animated 5-item spotlight reveal in Recap stories.
enum RecapSpotlightVariant: Equatable, Sendable {
    case artist
    case album
}

/// Animated 5-item spotlight reveal for Top Artist and Top Album slides, matching Android's `RecapSpotlight`:
/// - Ranks #2..#5 enter as satellites, scatter outward, and fade out while #1 grows into a centered
///   rounded-square frame (with breathing room around the frame, never edge-to-edge).
/// - Under reduced motion (or `ScreenshotFixtures.active`), renders the settled hero immediately.
struct RecapSpotlight: View {
    private static let totalDuration: TimeInterval = 1.08
    private static let tickNanoseconds: UInt64 = 16_000_000
    private static let scatterVectors: [(CGFloat, CGFloat)] = [
        (-58, -40),
        (58, -36),
        (-54, 52),
        (54, 52),
    ]

    let items: [RecapGroup]
    let variant: RecapSpotlightVariant
    let title: String
    let palette: RecapStoryPalette
    let paused: Bool
    let reducedMotion: Bool
    let onSettledChange: (Bool) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var progress: Double = 0
    @State private var revealKey = ""
    @State private var settled: Bool = false

    private var leadItem: RecapGroup? {
        items.first
    }

    private var secondaryItems: [RecapGroup] {
        Array(items.dropFirst().prefix(4))
    }

    private var animationKey: String {
        let name = leadItem?.name ?? ""
        let id = leadItem?.id ?? ""
        return "\(variant):\(name):\(id):\(reducedMotion)"
    }

    private var metaLine: String {
        guard let leadItem else { return "" }
        let mins = "\(RecapStoryFormat.minutes(leadItem.listenedMs)) min"
        let plays = "\(RecapStoryFormat.integer(leadItem.plays)) rep."
        if variant == .album && !leadItem.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(leadItem.subtitle) · \(mins) · \(plays)"
        }
        return "\(mins) · \(plays)"
    }

    var body: some View {
        if let leadItem {
            let p = reducedMotion ? 1.0 : progress
            let satEntrance = Self.segment(p, start: 0.0, end: 0.22)
            let satScatter = Self.easeOutCubic(Self.segment(p, start: 0.18, end: 0.62))
            let satFadeOut = 1.0 - Self.segment(p, start: 0.44, end: 0.72)
            let satAlpha = min(1, max(0, satEntrance * satFadeOut))
            let introHeadAlpha = min(1, max(0, 1.0 - Self.segment(p, start: 0.20, end: 0.46)))
            let heroProgress = Self.easeInOutCubic(Self.segment(p, start: 0.24, end: 0.80))
            let copyProgress = Self.easeOutCubic(Self.segment(p, start: 0.68, end: 1.0))

            ZStack(alignment: .topLeading) {
                if introHeadAlpha > 0.01 && !settled {
                    Text(title)
                        .font(OpenfyType.font(size: 28, weight: .bold, relativeTo: .title))
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 10)
                        .opacity(introHeadAlpha)
                        .offset(y: -10 * (1 - introHeadAlpha))
                        .accessibilityHidden(true)
                }

                if satAlpha > 0.01 && !settled && !secondaryItems.isEmpty {
                    satellitesLayer(
                        satEntrance: satEntrance,
                        satScatter: satScatter,
                        satAlpha: satAlpha
                    )
                }

                VStack(alignment: .leading, spacing: 16) {
                    GeometryReader { proxy in
                        let frameSize: CGFloat = {
                            if variant == .artist {
                                return min(proxy.size.width * 0.78, proxy.size.height * 0.76, 304)
                            }
                            return min(proxy.size.width * 0.74, proxy.size.height * 0.72, 272)
                        }()
                        let cornerRadius: CGFloat = variant == .artist ? 28 : 18
                        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        let startScale: Double = variant == .artist ? 0.56 : 0.46
                        let currentScale = Self.lerp(startScale, 1.0, heroProgress)
                        let startY: Double = variant == .artist ? -36 : -14
                        let currentY = Self.lerp(startY, 0, heroProgress)
                        let frameAlpha: Double = variant == .artist
                            ? max(satEntrance * 0.9, Self.lerp(0.25, 1.0, Self.segment(p, start: 0.28, end: 0.62)))
                            : 1.0

                        RecapMediaTile(
                            artwork: leadItem.artwork,
                            fallbackInitial: variant == .artist ? leadItem.name : nil,
                            palette: palette,
                            resolutionPoints: max(frameSize, 260),
                            largeMonogram: true
                        )
                        .frame(width: frameSize, height: frameSize)
                        .clipShape(shape)
                        .overlay(
                            shape.strokeBorder(Color.white.opacity(0.26), lineWidth: 1.5)
                        )
                        .shadow(color: Color.black.opacity(0.45), radius: 22, x: 0, y: 12)
                        .scaleEffect(currentScale)
                        .offset(y: currentY)
                        .opacity(frameAlpha)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(title)
                            .font(OpenfyType.font(size: 16, weight: .semibold, relativeTo: .headline))
                            .foregroundStyle(variant == .artist ? palette.accent : palette.textMuted)

                        Text(leadItem.name)
                            .font(OpenfyType.font(
                                size: variant == .artist ? 38 : 33,
                                weight: .bold,
                                relativeTo: .largeTitle
                            ))
                            .tracking(-0.8)
                            .foregroundStyle(Color.white)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                            .minimumScaleFactor(0.75)

                        Text(metaLine)
                            .font(OpenfyType.font(size: 15, weight: .semibold, relativeTo: .subheadline).monospacedDigit())
                            .foregroundStyle(variant == .artist ? palette.textMuted : palette.accent)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(copyProgress)
                    .offset(y: 16 * (1 - copyProgress))
                    .accessibilityElement(children: .combine)
                }
                .padding(.horizontal, 22)
                .padding(.top, 28)
                .padding(.bottom, 22)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: settled) { _, next in
                onSettledChange(next)
            }
            .task(id: "\(animationKey):\(paused)") {
                await runReveal()
            }
        }
    }

    private func satellitesLayer(
        satEntrance: Double,
        satScatter: Double,
        satAlpha: Double
    ) -> some View {
        GeometryReader { proxy in
            let maxW = proxy.size.width
            let maxH = proxy.size.height
            let baseOffsets: [(CGFloat, CGFloat)] = variant == .artist
                ? [
                    (4, maxH * 0.30),
                    (max(0, maxW - 112), maxH * 0.34),
                    (24, maxH * 0.62),
                    (max(0, maxW - 108), maxH * 0.72),
                ]
                : [
                    (8, maxH * 0.10),
                    (max(0, maxW - 96), maxH * 0.10),
                    (8, maxH * 0.66),
                    (max(0, maxW - 96), maxH * 0.66),
                ]
            let artistSizes: [CGFloat] = [96, 110, 102, 98]

            ZStack(alignment: .topLeading) {
                ForEach(Array(secondaryItems.enumerated()), id: \.offset) { idx, item in
                    let base = idx < baseOffsets.count ? baseOffsets[idx] : (0, 0)
                    let vec = idx < Self.scatterVectors.count ? Self.scatterVectors[idx] : (0, 48)
                    let size: CGFloat = variant == .artist
                        ? (idx < artistSizes.count ? artistSizes[idx] : 96)
                        : 88
                    let scale = Self.lerp(0.88, 1.0, satEntrance) * Self.lerp(1.0, 0.76, satScatter)

                    Group {
                        if variant == .artist {
                            RecapMediaTile(
                                artwork: item.artwork,
                                fallbackInitial: item.name,
                                palette: palette,
                                resolutionPoints: size,
                                largeMonogram: false
                            )
                            .clipShape(Circle())
                            .overlay(Circle().strokeBorder(palette.border, lineWidth: 1.5))
                        } else {
                            let satShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                            RecapMediaTile(
                                artwork: item.artwork,
                                fallbackInitial: nil,
                                palette: palette,
                                resolutionPoints: size,
                                largeMonogram: false
                            )
                            .clipShape(satShape)
                            .overlay(satShape.strokeBorder(palette.border, lineWidth: 1.5))
                        }
                    }
                    .frame(width: size, height: size)
                    .scaleEffect(scale)
                    .offset(
                        x: base.0 + vec.0 * satScatter,
                        y: base.1 + vec.1 * satScatter
                    )
                    .opacity(satAlpha)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 72)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @MainActor
    private func runReveal() async {
        if reducedMotion {
            progress = 1
            settled = true
            onSettledChange(true)
            return
        }
        if revealKey != animationKey {
            revealKey = animationKey
            progress = 0
            settled = false
            onSettledChange(false)
        }
        guard !paused, !settled else { return }
        var elapsed = progress * Self.totalDuration
        var lastTick: TimeInterval?

        while elapsed < Self.totalDuration && !Task.isCancelled {
            let now = ProcessInfo.processInfo.systemUptime
            if let lastTick {
                elapsed += max(0, now - lastTick)
            }
            lastTick = now
            progress = min(1, elapsed / Self.totalDuration)
            if progress >= 1 { break }
            try? await Task.sleep(nanoseconds: Self.tickNanoseconds)
        }

        guard !Task.isCancelled else { return }
        progress = 1
        settled = true
        onSettledChange(true)
    }

    private static func segment(_ value: Double, start: Double, end: Double) -> Double {
        guard end > start else { return 1 }
        return min(1, max(0, (value - start) / (end - start)))
    }

    private static func easeOutCubic(_ t: Double) -> Double {
        let inv = 1 - min(1, max(0, t))
        return 1 - inv * inv * inv
    }

    private static func easeInOutCubic(_ t: Double) -> Double {
        let x = min(1, max(0, t))
        if x < 0.5 {
            return 4 * x * x * x
        }
        let u = -2 * x + 2
        return 1 - (u * u * u) / 2
    }

    private static func lerp(_ start: Double, _ end: Double, _ fraction: Double) -> Double {
        start + (end - start) * fraction
    }
}

/// Artwork tile for Recap stories that renders `ArtworkView` when a source exists,
/// or a bold tonal monogram / concentric vinyl emblem fallback matching Android's `RecapMediaBox`.
struct RecapMediaTile: View {
    let artwork: String?
    let fallbackInitial: String?
    let palette: RecapStoryPalette
    let resolutionPoints: CGFloat
    let largeMonogram: Bool

    private var cleanArtwork: String? {
        guard let trimmed = artwork?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    var body: some View {
        if let source = cleanArtwork {
            ArtworkView(
                source: source,
                resolution: resolutionPoints >= 220 ? .large : .sized(resolutionPoints),
                cornerRadius: 0,
                isCircular: false
            )
            .background(palette.surfaceRaised)
        } else {
            ZStack {
                LinearGradient(
                    colors: [palette.bgTop, palette.surfaceRaised, palette.bgOrb],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if let letter = fallbackInitial?.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1).uppercased(),
                   !letter.isEmpty {
                    Text(letter)
                        .font(.system(size: largeMonogram ? 96 : 22, weight: .black, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.94))
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                } else {
                    GeometryReader { proxy in
                        let dim = min(proxy.size.width, proxy.size.height)
                        ZStack {
                            Circle()
                                .strokeBorder(palette.accent.opacity(0.4), lineWidth: 2)
                                .frame(width: dim * 0.56, height: dim * 0.56)
                            Circle()
                                .fill(palette.accent.opacity(0.4))
                                .frame(width: dim * 0.17, height: dim * 0.17)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }
}

import SwiftUI

/// Static placeholders in the style of `DetailLoadingSkeleton`. They never animate,
/// so they look the same with Reduce Motion. Each one speaks a single loading label.
private struct SkeletonBar: View {
    var width: CGFloat? = nil
    var height: CGFloat = 12

    @Environment(\.openfyColors) private var colors

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(colors.raised)
            .frame(width: width, height: height)
    }
}

private struct SkeletonArtwork: View {
    let size: CGFloat
    var isCircular = false

    @Environment(\.openfyColors) private var colors

    var body: some View {
        RoundedRectangle(cornerRadius: isCircular ? size / 2 : colors.radii.art, style: .continuous)
            .fill(colors.raised)
            .frame(width: size, height: size)
    }
}

private extension View {
    func loadingLabel(_ label: LocalizedStringKey) -> some View {
        allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
    }
}

struct SongRowsSkeleton: View {
    var count = 4
    let label: LocalizedStringKey

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                HStack(spacing: Theme.Spacing.sm) {
                    SkeletonArtwork(size: Theme.Size.rowArtwork)
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        SkeletonBar(width: index.isMultiple(of: 2) ? 190 : 150)
                        SkeletonBar(width: index.isMultiple(of: 2) ? 110 : 130, height: 10)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Theme.Spacing.md)
                .frame(minHeight: Theme.Size.minTouchTarget + Theme.Spacing.sm)
            }
        }
        .loadingLabel(label)
    }
}

/// Cards in one row, as in the "Todo" previews.
struct CardRailSkeleton: View {
    let width: CGFloat
    var isCircular = false
    let label: LocalizedStringKey

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: Theme.Spacing.sm) {
                ForEach(0..<4, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        SkeletonArtwork(size: width, isCircular: isCircular)
                        SkeletonBar(width: width * 0.8)
                        SkeletonBar(width: width * 0.5, height: 10)
                    }
                    .frame(width: width, alignment: .leading)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
        }
        .loadingLabel(label)
    }
}

/// Cards in the grid of a single search category.
struct CardGridSkeleton: View {
    let columns: [GridItem]
    let spacing: CGFloat
    var isCircular = false
    let label: LocalizedStringKey

    @Environment(\.openfyColors) private var colors

    var body: some View {
        LazyVGrid(columns: columns, spacing: spacing) {
            ForEach(0..<6, id: \.self) { _ in
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    artwork
                    SkeletonBar(width: 110)
                    SkeletonBar(width: 70, height: 10)
                }
            }
        }
        .loadingLabel(label)
    }

    @ViewBuilder
    private var artwork: some View {
        if isCircular {
            Circle().fill(colors.raised).aspectRatio(1, contentMode: .fit)
        } else {
            RoundedRectangle(cornerRadius: colors.radii.art, style: .continuous)
                .fill(colors.raised)
                .aspectRatio(1, contentMode: .fit)
        }
    }
}

struct TopResultSkeleton: View {
    @Environment(\.openfyColors) private var colors

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            SkeletonArtwork(size: 72)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                SkeletonBar(width: 170, height: 16)
                SkeletonBar(width: 110)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.md)
        .openfySurface(.surface, cornerRadius: colors.radii.card)
        .loadingLabel("Buscando coincidencias…")
    }
}

/// Featured suggestion cards on Home: a square cover with a text band below.
struct SuggestionRailSkeleton: View {
    let horizontalPadding: CGFloat

    @Environment(\.openfyColors) private var colors

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: Theme.Spacing.sm) {
                ForEach(0..<2, id: \.self) { _ in card }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 2)
        }
        .loadingLabel("Buscando sugerencias…")
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(colors.raised)
                .frame(width: HomeSuggestionCard.cardWidth, height: HomeSuggestionCard.cardWidth)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                SkeletonBar(width: 170, height: 14)
                SkeletonBar(width: 110)
            }
            .padding(Theme.Spacing.md)
        }
        .frame(width: HomeSuggestionCard.cardWidth, alignment: .leading)
        .background(colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous))
    }
}

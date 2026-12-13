import SwiftUI

extension OpenfyColors {
    /// Whether this theme adopts iOS 26+ system Liquid Glass for navigation and floating chrome.
    /// Clay and Minimal keep their solid tactile/hairline surfaces.
    var usesSystemGlass: Bool {
        style == .classic || style == .glass
    }
}

/// Applies native iOS 26 Liquid Glass for Classic and Glass themes, falling back cleanly
/// to material/solid surfaces on iOS 17-25, under Reduce Transparency, and for Clay/Minimal.
struct OpenfyGlassModifier<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if colors.usesSystemGlass {
            if #available(iOS 26.0, *), !reduceTransparency {
                content
                    .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
            } else if reduceTransparency {
                let solidFill = colors.style == .glass ? colors.glassSolid : colors.raised
                let borderColor = colors.style == .glass ? colors.glassBorder : colors.line
                content
                    .background(shape.fill(solidFill))
                    .clipShape(shape)
                    .overlay(
                        shape.strokeBorder(borderColor, lineWidth: 1)
                    )
            } else {
                let tintFill: Color = colors.style == .glass
                    ? colors.glass
                    : colors.surface.opacity(colors.isDark ? 0.42 : 0.52)
                let borderColor = colors.style == .glass ? colors.glassBorder : colors.line
                content
                    .background {
                        ZStack {
                            shape.fill(.ultraThinMaterial)
                            shape.fill(tintFill)
                        }
                    }
                    .clipShape(shape)
                    .overlay(
                        shape.strokeBorder(borderColor, lineWidth: 1)
                    )
            }
        } else {
            content
                .openfySurface(.control)
        }
    }
}

/// Groups sibling Liquid Glass controls in a `GlassEffectContainer` on iOS 26+,
/// acting as a transparent passthrough container on earlier OS versions or non-glass themes.
struct OpenfyGlassGroup<Content: View>: View {
    let spacing: CGFloat?
    private let content: Content

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    @ViewBuilder
    var body: some View {
        if #available(iOS 26.0, *), colors.usesSystemGlass, !reduceTransparency {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

extension View {
    /// Applies Liquid Glass (iOS 26+) or the theme's fallback material/solid surface clipped to `shape`.
    func openfyGlass<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        modifier(OpenfyGlassModifier(shape: shape, interactive: interactive))
    }
}

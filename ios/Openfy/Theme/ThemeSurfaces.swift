import SwiftUI

/// Surface hierarchy levels shared across all four Openfy visual styles.
enum OpenfySurfaceLevel: Equatable, Sendable {
    /// Flat page canvas and list rows (zero shadow or rim in Clay).
    case slab
    /// Standard cards, panels, banners, and grouped containers.
    case surface
    /// Elevated chrome such as the mini player, floating bars, and sheets.
    case raised
    /// Interactive controls, chips, and segmented options.
    case control
    /// Recessed carved well in Clay (selected chips/segments, tracks) or subtle inset container.
    case well
    /// Glossy accent pebble reserved strictly for play/pause buttons in Clay.
    case pebble
}

extension OpenfyColors {
    /// Default corner radius for a surface level under the active visual style.
    func cornerRadius(for level: OpenfySurfaceLevel) -> CGFloat {
        switch style {
        case .minimal:
            switch level {
            case .slab: return 0
            case .surface, .raised: return 8
            case .control, .well: return 4
            case .pebble: return 999
            }
        case .clay:
            switch level {
            case .slab: return 0
            case .surface: return radii.card
            case .raised: return radii.shell
            case .control, .well, .pebble: return radii.control
            }
        case .classic, .glass:
            switch level {
            case .slab: return 0
            case .surface: return radii.card
            case .raised: return radii.player
            case .control, .well, .pebble: return radii.control
            }
        }
    }

    /// High-contrast secondary text/icon foreground; boosts legibility in Glass to satisfy WCAG AA.
    var secondaryForeground: Color {
        switch style {
        case .glass:
            return isDark ? Color(openfyHex: "#B5C0D4") : Color(openfyHex: "#3E475C")
        case .classic, .clay, .minimal:
            return textMuted
        }
    }

    /// Inactive tab bar item foreground guaranteeing WCAG AA contrast across all themes.
    var tabInactiveForeground: Color {
        switch style {
        case .glass:
            return isDark ? Color(openfyHex: "#C6D0E4") : Color(openfyHex: "#3A4252")
        case .classic:
            return isDark ? Color(openfyHex: "#B8B8C2") : Color(openfyHex: "#3F3F46")
        case .clay, .minimal:
            return textMuted
        }
    }

    /// ShapeStyle for the bottom tab bar matching the active visual style and Reduce Transparency.
    func tabBarBackgroundStyle(reduceTransparency: Bool) -> AnyShapeStyle {
        if #available(iOS 26.0, macOS 26.0, *), usesSystemGlass, !reduceTransparency {
            return AnyShapeStyle(.clear)
        }
        switch style {
        case .glass:
            return reduceTransparency ? AnyShapeStyle(glassSolid) : AnyShapeStyle(.regularMaterial)
        case .clay:
            return AnyShapeStyle(isDark ? raised : surface)
        case .minimal:
            return AnyShapeStyle(surface)
        case .classic:
            return reduceTransparency ? AnyShapeStyle(surface) : AnyShapeStyle(.regularMaterial)
        }
    }

    /// ShapeStyle for navigation bars matching the active visual style and Reduce Transparency.
    func navBarBackgroundStyle(reduceTransparency: Bool) -> AnyShapeStyle {
        if #available(iOS 26.0, macOS 26.0, *), usesSystemGlass, !reduceTransparency {
            return AnyShapeStyle(.clear)
        }
        switch style {
        case .glass:
            return reduceTransparency ? AnyShapeStyle(bg) : AnyShapeStyle(.ultraThinMaterial)
        case .clay, .minimal, .classic:
            return AnyShapeStyle(bg)
        }
    }
}

/// Applies the active Openfy theme's surface material, relief, border, and shadows for a given level.
struct OpenfySurfaceModifier: ViewModifier {
    let level: OpenfySurfaceLevel
    let cornerRadius: CGFloat?

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.displayScale) private var displayScale

    private var hairline: CGFloat {
        1.0 / max(displayScale, 1.0)
    }

    private var resolvedRadius: CGFloat {
        cornerRadius ?? colors.cornerRadius(for: level)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        switch level {
        case .slab:
            content
        case .pebble:
            pebbleBody(content)
        case .surface, .raised, .control, .well:
            switch colors.style {
            case .classic:
                classicBody(content)
            case .glass:
                glassBody(content)
            case .clay:
                clayBody(content)
            case .minimal:
                minimalBody(content)
            }
        }
    }

    // MARK: - Classic

    private func classicBody(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)
        let fill: Color = {
            switch level {
            case .raised, .well: return colors.raised
            default: return colors.surface
            }
        }()
        let borderWidth: CGFloat = level == .control ? 1 : 0.75
        return content
            .background(shape.fill(fill))
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(colors.line, lineWidth: borderWidth)
            )
    }

    // MARK: - Glass

    private func glassBody(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)
        let useMaterial = !reduceTransparency && level != .well
        let materialStyle: AnyShapeStyle = level == .raised
            ? AnyShapeStyle(.regularMaterial)
            : AnyShapeStyle(.ultraThinMaterial)
        let solidFill: Color = level == .raised || level == .control ? colors.glassSolid : colors.surface
        let tintFill: Color = level == .surface
            ? colors.surface.opacity(colors.isDark ? 0.58 : 0.70)
            : colors.glass
        let borderColor: Color = level == .surface ? colors.cardBorder : colors.glassBorder
        let shadowRadius: CGFloat = level == .raised ? 10 : (colors.isDark ? 0 : 4)
        let shadowY: CGFloat = level == .raised ? 4 : 2

        return content
            .background {
                if useMaterial {
                    ZStack {
                        shape.fill(materialStyle)
                        shape.fill(tintFill)
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(colors.isDark ? 0.08 : 0.28),
                                    Color.white.opacity(colors.isDark ? 0.02 : 0.06),
                                    .clear
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                } else {
                    shape.fill(solidFill)
                }
            }
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(borderColor, lineWidth: 1)
            )
            .shadow(
                color: shadowRadius > 0 ? colors.glassShadow.opacity(colors.isDark ? 0.35 : 0.16) : .clear,
                radius: shadowRadius,
                x: 0,
                y: shadowY
            )
    }

    // MARK: - Clay

    @ViewBuilder
    private func clayBody(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)
        if let clay = colors.clay {
            switch level {
            case .well:
                content
                    .background(shape.fill(clay.well))
                    .clipShape(shape)
                    .overlay(
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [clay.shade, .clear, clay.highlight],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 2
                        )
                    )
                    .overlay(
                        shape.strokeBorder(clay.boundary, lineWidth: 1.5)
                    )
            default:
                let fill: Color = {
                    switch level {
                    case .raised: return colors.isDark ? colors.raised : colors.surface
                    case .control: return colors.raised
                    default: return colors.surface
                    }
                }()
                let contactRadius: CGFloat = level == .raised ? 4 : (level == .control ? 2 : 3)
                let contactY: CGFloat = level == .raised ? 3 : (level == .control ? 1.5 : 2)
                let ambientRadius: CGFloat = level == .raised ? 14 : (level == .control ? 6 : 10)
                let ambientY: CGFloat = level == .raised ? 8 : (level == .control ? 3 : 5)

                content
                    .background(shape.fill(fill))
                    .clipShape(shape)
                    .overlay(
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [clay.highlight, .clear, clay.shade],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: level == .raised ? 1.5 : 1.25
                        )
                    )
                    .shadow(color: clay.dropContact, radius: contactRadius, x: 0, y: contactY)
                    .shadow(color: clay.dropAmbient, radius: ambientRadius, x: 0, y: ambientY)
            }
        } else {
            classicBody(content)
        }
    }

    // MARK: - Minimal

    private func minimalBody(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)
        let fill: Color = level == .well ? colors.raised : colors.surface
        let borderColor: Color = (level == .raised || level == .control) ? colors.glassBorder : colors.line

        return content
            .background(shape.fill(fill))
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(borderColor, lineWidth: hairline)
            )
    }

    // MARK: - Pebble

    @ViewBuilder
    private func pebbleBody(_ content: Content) -> some View {
        if colors.style == .clay, let clay = colors.clay {
            content
                .background {
                    ZStack {
                        Circle().fill(clay.pebbleFill)
                        Circle().fill(
                            RadialGradient(
                                colors: [clay.pebbleGloss, .clear],
                                center: UnitPoint(x: 0.32, y: 0.24),
                                startRadius: 1,
                                endRadius: 34
                            )
                        )
                    }
                }
                .clipShape(Circle())
                .overlay(
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [clay.highlight, .clear, clay.shade],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.25
                    )
                )
                .shadow(color: clay.dropContact, radius: 4, x: 0, y: 3)
                .shadow(color: clay.pebbleBounce, radius: 12, x: 0, y: 6)
        } else {
            content
                .background(Circle().fill(colors.accent))
                .clipShape(Circle())
        }
    }
}

/// Crisp physical 1 px hairline divider using the active theme's `line` token.
struct OpenfyDivider: View {
    @Environment(\.openfyColors) private var colors
    @Environment(\.displayScale) private var displayScale

    var leadingInset: CGFloat = 0

    var body: some View {
        Rectangle()
            .fill(colors.line)
            .frame(height: 1.0 / max(displayScale, 1.0))
            .padding(.leading, leadingInset)
            .accessibilityHidden(true)
    }
}

/// Subtle radial atmosphere wash behind plain-page backgrounds in Glass mode.
struct OpenfyScreenBackground: View {
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            colors.bg
            if colors.style == .glass && !reduceTransparency {
                RadialGradient(
                    colors: [colors.atmosphereGlow, .clear],
                    center: UnitPoint(x: 0.25, y: 0.0),
                    startRadius: 20,
                    endRadius: 380
                )
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Applies the active Openfy visual style's surface treatment for `level`.
    func openfySurface(_ level: OpenfySurfaceLevel, cornerRadius: CGFloat? = nil) -> some View {
        modifier(OpenfySurfaceModifier(level: level, cornerRadius: cornerRadius))
    }

    /// Applies an explicit navigation bar background only when system Liquid Glass is not active.
    @ViewBuilder
    func openfyNavigationBarBackground(
        colors: OpenfyColors,
        reduceTransparency: Bool
    ) -> some View {
        #if os(macOS)
        self
        #else
        if #available(iOS 26.0, macOS 26.0, *), colors.usesSystemGlass, !reduceTransparency {
            self
        } else {
            self.toolbarBackground(
                colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
                for: .navigationBar
            )
        }
        #endif
    }

    /// Applies iOS 26's soft top scroll edge effect so scrolled section headers
    /// do not collide visually with the compact navigation bar title.
    @ViewBuilder
    func openfyTopScrollEdgeEffect() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }
}

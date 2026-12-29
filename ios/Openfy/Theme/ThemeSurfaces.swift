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

    private struct SurfaceShadow {
        let color: Color
        let radius: CGFloat
        let y: CGFloat

        static let none = SurfaceShadow(color: .clear, radius: 0, y: 0)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        switch level {
        case .slab:
            content
        case .pebble:
            pebbleBody(content)
        case .surface, .raised, .control, .well:
            styledBody(content)
        }
    }

    // MARK: - Unified Surface Container (preserves `content` identity across style changes)

    private func styledBody(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)
        let primary = primaryShadow
        let ambient = ambientShadow
        return content
            .background { surfaceBackground(shape: shape) }
            .clipShape(shape)
            .overlay { surfaceOverlay(shape: shape) }
            .shadow(color: primary.color, radius: primary.radius, x: 0, y: primary.y)
            .shadow(color: ambient.color, radius: ambient.radius, x: 0, y: ambient.y)
    }

    @ViewBuilder
    private func surfaceBackground(shape: RoundedRectangle) -> some View {
        switch colors.style {
        case .classic:
            shape.fill((level == .raised || level == .well) ? colors.raised : colors.surface)
        case .glass:
            if !reduceTransparency && level != .well {
                let materialStyle: AnyShapeStyle = level == .raised
                    ? AnyShapeStyle(.regularMaterial)
                    : AnyShapeStyle(.ultraThinMaterial)
                let tintFill: Color = level == .surface
                    ? colors.surface.opacity(colors.isDark ? 0.58 : 0.70)
                    : colors.glass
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
                let solidFill: Color = (level == .raised || level == .control) ? colors.glassSolid : colors.surface
                shape.fill(solidFill)
            }
        case .clay:
            if let clay = colors.clay {
                switch level {
                case .well:
                    shape.fill(clay.well)
                default:
                    let fill: Color = {
                        switch level {
                        case .raised: return colors.isDark ? colors.raised : colors.surface
                        case .control: return colors.raised
                        default: return colors.surface
                        }
                    }()
                    shape.fill(fill)
                }
            } else {
                shape.fill((level == .raised || level == .well) ? colors.raised : colors.surface)
            }
        case .minimal:
            shape.fill(level == .well ? colors.raised : colors.surface)
        }
    }

    @ViewBuilder
    private func surfaceOverlay(shape: RoundedRectangle) -> some View {
        switch colors.style {
        case .classic:
            shape.strokeBorder(colors.line, lineWidth: level == .control ? 1 : 0.75)
        case .glass:
            let borderColor: Color = level == .surface ? colors.cardBorder : colors.glassBorder
            shape.strokeBorder(borderColor, lineWidth: 1)
        case .clay:
            if let clay = colors.clay {
                switch level {
                case .well:
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [clay.shade, .clear, clay.highlight],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 2
                    )
                    .overlay(
                        shape.strokeBorder(clay.boundary, lineWidth: 1.5)
                    )
                default:
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [clay.highlight, .clear, clay.shade],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: level == .raised ? 1.5 : 1.25
                    )
                }
            } else {
                shape.strokeBorder(colors.line, lineWidth: level == .control ? 1 : 0.75)
            }
        case .minimal:
            let borderColor: Color = (level == .raised || level == .control) ? colors.glassBorder : colors.line
            shape.strokeBorder(borderColor, lineWidth: hairline)
        }
    }

    private var primaryShadow: SurfaceShadow {
        switch colors.style {
        case .glass:
            let shadowRadius: CGFloat = level == .raised ? 10 : (colors.isDark ? 0 : 4)
            let shadowY: CGFloat = level == .raised ? 4 : 2
            return SurfaceShadow(
                color: shadowRadius > 0 ? colors.glassShadow.opacity(colors.isDark ? 0.35 : 0.16) : .clear,
                radius: shadowRadius,
                y: shadowY
            )
        case .clay:
            guard let clay = colors.clay, level != .well else { return .none }
            let contactRadius: CGFloat = level == .raised ? 4 : (level == .control ? 2 : 3)
            let contactY: CGFloat = level == .raised ? 3 : (level == .control ? 1.5 : 2)
            return SurfaceShadow(color: clay.dropContact, radius: contactRadius, y: contactY)
        case .classic, .minimal:
            return .none
        }
    }

    private var ambientShadow: SurfaceShadow {
        guard colors.style == .clay, let clay = colors.clay, level != .well else { return .none }
        let ambientRadius: CGFloat = level == .raised ? 14 : (level == .control ? 6 : 10)
        let ambientY: CGFloat = level == .raised ? 8 : (level == .control ? 3 : 5)
        return SurfaceShadow(color: clay.dropAmbient, radius: ambientRadius, y: ambientY)
    }

    // MARK: - Pebble

    private func pebbleBody(_ content: Content) -> some View {
        let clay = colors.style == .clay ? colors.clay : nil
        return content
            .background {
                if let clay {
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
                } else {
                    Circle().fill(colors.accent)
                }
            }
            .clipShape(Circle())
            .overlay {
                if let clay {
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [clay.highlight, .clear, clay.shade],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.25
                    )
                }
            }
            .shadow(color: clay?.dropContact ?? .clear, radius: clay == nil ? 0 : 4, x: 0, y: clay == nil ? 0 : 3)
            .shadow(color: clay?.pebbleBounce ?? .clear, radius: clay == nil ? 0 : 12, x: 0, y: clay == nil ? 0 : 6)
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

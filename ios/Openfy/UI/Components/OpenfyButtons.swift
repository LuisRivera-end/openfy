import SwiftUI

/// Primary circular accent button for play/pause actions across collection headers, artists, and cards.
struct PlayCircleButton: View {
    let isPlaying: Bool
    let size: CGFloat
    let useClayPebble: Bool
    let accessibilityLabelText: String?
    let action: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.isEnabled) private var isEnabled

    init(
        isPlaying: Bool = false,
        size: CGFloat = 56,
        useClayPebble: Bool = false,
        accessibilityLabel: String? = nil,
        action: @escaping () -> Void
    ) {
        self.isPlaying = isPlaying
        self.size = size
        self.useClayPebble = useClayPebble
        self.accessibilityLabelText = accessibilityLabel
        self.action = action
    }

    private var resolvedLabel: String {
        accessibilityLabelText ?? (isPlaying ? "Pausar" : "Reproducir")
    }

    private var iconSize: CGFloat {
        max(16, size * 0.40)
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: iconSize, weight: .bold))
                // Optically center the asymmetrical play triangle inside the circle.
                .offset(x: isPlaying ? 0 : 1.5)
        }
        .buttonStyle(PlayCircleButtonStyle(size: size, useClayPebble: useClayPebble))
        .accessibilityLabel(resolvedLabel)
        .accessibilityAddTraits(.isButton)
    }
}

private struct PlayCircleButtonStyle: ButtonStyle {
    let size: CGFloat
    let useClayPebble: Bool

    @Environment(\.openfyColors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let effectiveSize = max(size, OpenfyLayout.minTouchTarget)
        let isMinimal = colors.style == .minimal
        let isClay = colors.style == .clay
        let foreground: Color = isEnabled ? colors.onAccent : colors.textMuted
        let scale: CGFloat = {
            guard isEnabled && configuration.isPressed && !reduceMotion && !isMinimal else { return 1 }
            return isClay ? 0.96 : 0.94
        }()

        return configuration.label
            .foregroundStyle(foreground)
            .frame(width: effectiveSize, height: effectiveSize)
            .background {
                circleBackground(pressed: configuration.isPressed)
            }
            .clipShape(Circle())
            .overlay {
                circleOverlay
            }
            .shadow(
                color: contactShadowColor(pressed: configuration.isPressed),
                radius: isClay ? 4 : 6,
                x: 0,
                y: isClay ? 3 : 3
            )
            .shadow(
                color: ambientShadowColor(pressed: configuration.isPressed),
                radius: isClay ? 12 : 0,
                x: 0,
                y: isClay ? 6 : 0
            )
            .contentShape(Circle())
            .scaleEffect(scale)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }

    @ViewBuilder
    private func circleBackground(pressed: Bool) -> some View {
        if !isEnabled {
            Circle().fill(colors.style == .clay ? colors.surface : colors.raised)
        } else if colors.style == .clay, let clay = colors.clay {
            ZStack {
                Circle().fill(pressed ? colors.accentPressed : (useClayPebble ? clay.pebbleFill : colors.accent))
                if useClayPebble {
                    Circle().fill(
                        RadialGradient(
                            colors: [clay.pebbleGloss, .clear],
                            center: UnitPoint(x: 0.32, y: 0.24),
                            startRadius: 1,
                            endRadius: size * 0.62
                        )
                    )
                }
            }
        } else {
            Circle().fill(pressed ? colors.accentPressed : colors.accent)
        }
    }

    @ViewBuilder
    private var circleOverlay: some View {
        if colors.style == .clay, let clay = colors.clay, isEnabled {
            Circle().strokeBorder(
                LinearGradient(
                    colors: [clay.highlight, .clear, clay.shade],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1.25
            )
        } else if colors.style == .minimal {
            Circle().strokeBorder(isEnabled ? colors.accent : colors.glassBorder, lineWidth: 1)
        }
    }

    private func contactShadowColor(pressed: Bool) -> Color {
        guard isEnabled && !pressed else { return .clear }
        switch colors.style {
        case .clay:
            return colors.clay?.dropContact ?? .clear
        case .glass:
            return colors.isDark ? .clear : colors.glassShadow.opacity(0.22)
        case .classic, .minimal:
            return .clear
        }
    }

    private func ambientShadowColor(pressed: Bool) -> Color {
        guard isEnabled && !pressed && colors.style == .clay, let clay = colors.clay else { return .clear }
        return useClayPebble ? clay.pebbleBounce : clay.dropAmbient
    }
}

/// Visual chrome variants for `IconCircleButton`.
enum IconCircleStyle: Equatable, Sendable {
    /// Standard themed circle (raised/control surface adapting to Classic, Glass, Clay, and Minimal).
    case normal
    /// Translucent Liquid Glass / frosted circle for floating overlays over artwork or tinted headers.
    case glass
    /// Borderless in Classic, themed circular control in Glass, Clay, and Minimal.
    case subtle
}

/// Circular icon button with >= 44 pt touch target, normal or glass surface, and optional active indicator dot.
struct IconCircleButton: View {
    let systemImage: String
    let accessibilityLabelText: String
    let style: IconCircleStyle
    let size: CGFloat
    let isSelected: Bool
    let badgeVisible: Bool
    let action: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.displayScale) private var displayScale

    init(
        systemImage: String,
        accessibilityLabel: String,
        style: IconCircleStyle = .normal,
        size: CGFloat = 44,
        isSelected: Bool = false,
        badgeVisible: Bool = false,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.accessibilityLabelText = accessibilityLabel
        self.style = style
        self.size = size
        self.isSelected = isSelected
        self.badgeVisible = badgeVisible
        self.action = action
    }

    private var visualDiameter: CGFloat {
        max(size, 40)
    }

    private var hitTarget: CGFloat {
        max(visualDiameter, OpenfyLayout.minTouchTarget)
    }

    private var iconSize: CGFloat {
        max(16, visualDiameter * 0.44)
    }

    private var foregroundColor: Color {
        if !isEnabled {
            return colors.textMuted.opacity(0.55)
        }
        if isSelected {
            return colors.style == .minimal ? colors.accentText : colors.accent
        }
        return colors.text
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                styledCircle
                    .frame(width: visualDiameter, height: visualDiameter)

                if badgeVisible {
                    Circle()
                        .fill(colors.accent)
                        .frame(width: 8, height: 8)
                        .overlay(
                            Circle().stroke(colors.bg, lineWidth: 1.5)
                        )
                        .offset(x: -4, y: 4)
                        .accessibilityHidden(true)
                }
            }
            .frame(minWidth: hitTarget, minHeight: hitTarget)
            .contentShape(Circle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var styledCircle: some View {
        let icon = Image(systemName: systemImage)
            .font(.system(size: iconSize, weight: .semibold))
            .foregroundStyle(foregroundColor)
            .frame(width: visualDiameter, height: visualDiameter)

        switch style {
        case .glass:
            icon
                .openfyGlass(Circle(), interactive: true)

        case .subtle:
            if colors.style == .classic {
                icon
            } else {
                normalStyledCircle(icon)
            }

        case .normal:
            normalStyledCircle(icon)
        }
    }

    @ViewBuilder
    private func normalStyledCircle<Content: View>(_ content: Content) -> some View {
        switch colors.style {
        case .classic:
            content
                .background(Circle().fill(isSelected ? colors.accentSoft : colors.raised))
                .clipShape(Circle())
                .overlay(
                    Circle().strokeBorder(isSelected ? colors.accent : colors.line, lineWidth: 0.75)
                )

        case .glass:
            content
                .openfySurface(.control, cornerRadius: visualDiameter / 2)

        case .clay:
            content
                .openfySurface(isSelected ? .well : .control, cornerRadius: visualDiameter / 2)

        case .minimal:
            let hairline = 1.0 / max(displayScale, 1.0)
            content
                .background(Circle().fill(colors.surface))
                .clipShape(Circle())
                .overlay(
                    Circle().strokeBorder(
                        isSelected ? colors.accent : colors.glassBorder,
                        lineWidth: isSelected ? 1.5 : max(1, hairline)
                    )
                )
        }
    }
}

/// Visual variants for `OpenfyPill`.
enum OpenfyPillVariant: Equatable, Sendable {
    /// Secondary action pill (e.g. "Aleatorio").
    case secondary
    /// Translucent Liquid Glass / frosted pill over tinted or artwork backdrops.
    case glass
    /// Primary accent pill (e.g. Minimal "Reproducir").
    case primary
    /// Selectable filter or period chip (e.g. "30 días", "Canciones").
    case filter(isSelected: Bool)
}

/// Pill button whose label never wraps onto two lines: when horizontal space is tight,
/// it automatically collapses to an icon-only button while preserving its accessibility label.
struct OpenfyPill: View {
    let title: String
    let systemImage: String?
    let variant: OpenfyPillVariant
    let accessibilityLabelText: String?
    let action: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.displayScale) private var displayScale

    init(
        _ title: String,
        systemImage: String? = nil,
        variant: OpenfyPillVariant = .secondary,
        accessibilityLabel: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.variant = variant
        self.accessibilityLabelText = accessibilityLabel
        self.action = action
    }

    private var cornerRadius: CGFloat {
        colors.radii.control
    }

    private var pillShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    private var isSelectedChip: Bool {
        if case let .filter(isSelected) = variant {
            return isSelected
        }
        return false
    }

    private var resolvedForeground: Color {
        if !isEnabled {
            return colors.textMuted
        }
        switch variant {
        case .primary:
            return colors.onAccent
        case .secondary, .glass:
            return colors.text
        case let .filter(isSelected):
            guard isSelected else { return colors.text }
            switch colors.style {
            case .clay:
                return colors.accentText
            case .classic, .glass, .minimal:
                return colors.onAccent
            }
        }
    }

    private var resolvedAccessibilityLabel: String {
        accessibilityLabelText ?? title
    }

    var body: some View {
        Button(action: action) {
            pillSurface
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel(resolvedAccessibilityLabel)
        .accessibilityAddTraits(isSelectedChip ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var pillSurface: some View {
        let inner = pillLabelContent
            .foregroundStyle(resolvedForeground)
            .frame(minWidth: OpenfyLayout.minTouchTarget, minHeight: OpenfyLayout.minTouchTarget)

        switch variant {
        case .primary:
            let fill: Color = isEnabled ? colors.accent : (colors.style == .clay ? colors.surface : colors.raised)
            inner
                .background(pillShape.fill(fill))
                .clipShape(pillShape)
                .overlay {
                    if colors.style == .clay, let clay = colors.clay, isEnabled {
                        pillShape.strokeBorder(
                            LinearGradient(
                                colors: [clay.highlight, .clear, clay.shade],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.25
                        )
                    }
                }
                .contentShape(pillShape)

        case .glass:
            inner
                .openfyGlass(pillShape, interactive: true)
                .contentShape(pillShape)

        case .secondary:
            secondaryStyled(inner)

        case let .filter(isSelected):
            filterStyled(inner, isSelected: isSelected)
        }
    }

    @ViewBuilder
    private func secondaryStyled<Content: View>(_ content: Content) -> some View {
        switch colors.style {
        case .classic:
            content
                .background(pillShape.fill(colors.raised))
                .clipShape(pillShape)
                .overlay(pillShape.strokeBorder(colors.line, lineWidth: 0.75))
                .contentShape(pillShape)

        case .glass, .clay:
            content
                .openfySurface(.control, cornerRadius: cornerRadius)
                .contentShape(pillShape)

        case .minimal:
            let hairline = max(1, 1.0 / max(displayScale, 1.0))
            content
                .background(pillShape.fill(colors.surface))
                .clipShape(pillShape)
                .overlay(pillShape.strokeBorder(colors.glassBorder, lineWidth: hairline))
                .contentShape(pillShape)
        }
    }

    @ViewBuilder
    private func filterStyled<Content: View>(_ content: Content, isSelected: Bool) -> some View {
        if !isSelected {
            secondaryStyled(content)
        } else if colors.style == .clay {
            content
                .openfySurface(.well, cornerRadius: cornerRadius)
                .contentShape(pillShape)
        } else {
            content
                .background(pillShape.fill(colors.accent))
                .clipShape(pillShape)
                .contentShape(pillShape)
        }
    }

    @ViewBuilder
    private var pillLabelContent: some View {
        let effectiveLeadingIcon: String? = {
            if let systemImage { return systemImage }
            if isSelectedChip && colors.style == .clay { return "checkmark" }
            return nil
        }()

        ViewThatFits(in: .horizontal) {
            // Primary branch: full single-line label that never wraps.
            HStack(spacing: 6) {
                if let icon = effectiveLeadingIcon {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(title)
                    .openfyFont(.labelLarge)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 16)

            // Fallback branch when space is constrained: icon-only if an icon exists,
            // or a gracefully truncated single-line label without ever splitting across lines.
            if let icon = effectiveLeadingIcon {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .padding(.horizontal, 12)
                    .accessibilityHidden(true)
            } else {
                Text(title)
                    .openfyFont(.labelLarge)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 12)
            }
        }
    }
}

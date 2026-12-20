import SwiftUI

/// Shared layout, typography, formatting, and fallback tokens for Openfy on iOS.
/// Views should read semantic colors and style radii from `@Environment(\.openfyColors)`.
enum Theme {
    /// Fallback Classic dark palette kept only for legacy callers; prefer `@Environment(\.openfyColors)`.
    enum Colors {
        /// Primary screen background (#09090B).
        static let background = Color("LaunchBackground")
        /// Card and placeholder surface (#151518).
        static let surface = Color(hex: 0x151518)
        /// Elevated container such as the mini player (#202024).
        static let elevated = Color(hex: 0x202024)
        /// Subtle hairline divider and border (#303034).
        static let border = Color(hex: 0x303034)
        /// High-contrast primary text (#F4F4F5).
        static let textPrimary = Color(hex: 0xF4F4F5)
        /// Secondary metadata text (#A1A1AA).
        static let textSecondary = Color(hex: 0xA1A1AA)
        /// Brand accent (#1ED760).
        static let accent = Color("AccentColor")
        /// Foreground placed on top of the accent color (#09090B).
        static let onAccent = Color(hex: 0x09090B)
        /// Focus ring highlight (#6DED9A).
        static let focus = Color(hex: 0x6DED9A)
        /// Accessible error foreground on dark surfaces (#F87171, >6.8:1 on surface).
        static let error = Color(hex: 0xF87171)
    }

    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let lg: CGFloat = 24
        static let xl: CGFloat = 32
    }

    enum Radius {
        static let sm: CGFloat = 6
        static let md: CGFloat = 10
        static let lg: CGFloat = 14
        static let xl: CGFloat = 20
    }

    enum Size {
        static let minTouchTarget: CGFloat = 44
        static let rowArtwork: CGFloat = 48
        static let miniArtwork: CGFloat = 44
    }

    /// Store metrics only. Resolve the selected face in the view's environment.
    struct Typography {
        let size: CGFloat
        let relativeTo: Font.TextStyle
        var emphasis: OpenfyFontWeight = .regular
        var digits = false

        static let largeTitle = Self(size: 34, relativeTo: .largeTitle)
        static let title = Self(size: 28, relativeTo: .title)
        static let title2 = Self(size: 22, relativeTo: .title2)
        static let title3 = Self(size: 20, relativeTo: .title3)
        static let headline = Self(size: 17, relativeTo: .headline, emphasis: .semibold)
        static let body = Self(size: 17, relativeTo: .body)
        static let subheadline = Self(size: 15, relativeTo: .subheadline)
        static let footnote = Self(size: 13, relativeTo: .footnote)
        static let caption = Self(size: 12, relativeTo: .caption)
        static let caption2 = Self(size: 11, relativeTo: .caption2)
        static let sectionTitle = title3.weight(.semibold)
        static let rowTitle = body.weight(.medium)
        static let rowSubtitle = subheadline
        static let duration = caption.monospacedDigit()
        static let buttonLabel = headline

        func weight(_ value: OpenfyFontWeight) -> Self {
            var copy = self
            copy.emphasis = value
            return copy
        }

        func monospacedDigit() -> Self {
            var copy = self
            copy.digits = true
            return copy
        }
    }

    enum TimeFormat {
        /// Formats seconds as `m:ss` (or `h:mm:ss` when >= 1 hour).
        static func mmss(_ seconds: Double) -> String {
            guard seconds.isFinite, seconds > 0 else { return "0:00" }
            let total = Int(seconds.rounded(.down))
            let hours = total / 3600
            let minutes = (total % 3600) / 60
            let secs = total % 60
            if hours > 0 {
                return String(format: "%d:%02d:%02d", hours, minutes, secs)
            }
            return String(format: "%d:%02d", minutes, secs)
        }
    }
}

/// Primary pill/action button adapting to the active Openfy theme with a minimum 44 pt touch target.
struct AccentPillButtonStyle: ButtonStyle {
    @Environment(\.openfyColors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let isMinimal = colors.style == .minimal
        let isClay = colors.style == .clay
        let cornerRadius: CGFloat = isMinimal ? 4 : 999
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let fill: Color = {
            if !isEnabled {
                return isClay ? colors.surface : colors.raised
            }
            return configuration.isPressed ? colors.accentPressed : colors.accent
        }()
        let foreground: Color = isEnabled ? colors.onAccent : colors.textMuted
        let scale: CGFloat = {
            guard configuration.isPressed && !reduceMotion && !isMinimal else { return 1 }
            return isClay ? 0.97 : 0.98
        }()

        configuration.label
            .appFont(.buttonLabel)
            .foregroundStyle(foreground)
            .padding(.horizontal, Theme.Spacing.lg)
            .frame(minHeight: Theme.Size.minTouchTarget)
            .background(shape.fill(fill))
            .clipShape(shape)
            .overlay {
                if isClay, let clay = colors.clay, isEnabled {
                    shape.strokeBorder(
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
                color: isClay && isEnabled && !configuration.isPressed ? (colors.clay?.dropContact ?? .clear) : .clear,
                radius: 3,
                x: 0,
                y: 2
            )
            .shadow(
                color: isClay && isEnabled && !configuration.isPressed ? (colors.clay?.dropAmbient ?? .clear) : .clear,
                radius: 8,
                x: 0,
                y: 4
            )
            .opacity(configuration.isPressed && !isMinimal ? 0.92 : 1)
            .scaleEffect(scale)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private extension Color {
    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

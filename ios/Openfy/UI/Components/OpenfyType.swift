import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Shared spacing and sizing constants mirrored from Android's `Theme.kt` (`Gutter`, `SectionGap`).
enum OpenfyLayout {
    static let gutter: CGFloat = 20
    static let sectionGap: CGFloat = 28
    static let itemGap: CGFloat = 16
    static let minTouchTarget: CGFloat = 44
    static let rowMinHeight: CGFloat = 52
}

/// Supported Inter weights bundled with Openfy for iOS (static 4.0 cuts copied from Android).
enum OpenfyFontWeight: String, CaseIterable, Equatable, Hashable, Sendable {
    case regular
    case medium
    case semibold
    case bold

    /// Exact PostScript name embedded in the corresponding `inter_*.ttf` file.
    var postScriptName: String {
        switch self {
        case .regular: return "Inter-Regular"
        case .medium: return "Inter-Medium"
        case .semibold: return "Inter-SemiBold"
        case .bold: return "Inter-Bold"
        }
    }

    /// Resource filename inside `ios/Openfy/Resources/Fonts/` registered in `UIAppFonts`.
    var fileName: String {
        switch self {
        case .regular: return "inter_regular.ttf"
        case .medium: return "inter_medium.ttf"
        case .semibold: return "inter_semibold.ttf"
        case .bold: return "inter_bold.ttf"
        }
    }

    var swiftUIWeight: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }

    var uiKitWeight: PlatformFont.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}

/// Semantic typography roles matching Android's `openfyTypography` in `Theme.kt`.
enum OpenfyTextRole: String, CaseIterable, Equatable, Hashable, Sendable {
    case headlineMedium
    case titleLarge
    case titleMedium
    case titleSmall
    case bodyLarge
    case bodyMedium
    case bodySmall
    case labelLarge
    case labelMedium
    case labelSmall

    var relativeTextStyle: Font.TextStyle {
        switch self {
        case .headlineMedium: return .title
        case .titleLarge: return .title2
        case .titleMedium: return .title3
        case .titleSmall: return .subheadline
        case .bodyLarge: return .body
        case .bodyMedium: return .callout
        case .bodySmall: return .caption
        case .labelLarge: return .subheadline
        case .labelMedium: return .footnote
        case .labelSmall: return .caption2
        }
    }

#if canImport(UIKit)
    var uiKitTextStyle: UIFont.TextStyle {
        switch self {
        case .headlineMedium: return .title1
        case .titleLarge: return .title2
        case .titleMedium: return .title3
        case .titleSmall: return .subheadline
        case .bodyLarge: return .body
        case .bodyMedium: return .callout
        case .bodySmall: return .caption1
        case .labelLarge: return .subheadline
        case .labelMedium: return .footnote
        case .labelSmall: return .caption2
        }
    }
#endif

    /// Base point size before Dynamic Type scaling.
    func pointSize(for style: ThemeStyle) -> CGFloat {
        let minimal = style == .minimal
        switch self {
        case .headlineMedium: return minimal ? 28 : 30
        case .titleLarge: return minimal ? 20 : 22
        case .titleMedium: return minimal ? 18 : 20
        case .titleSmall: return 15
        case .bodyLarge: return 16
        case .bodyMedium: return 14
        case .bodySmall: return 12
        case .labelLarge: return 14
        case .labelMedium: return 13
        case .labelSmall: return 11
        }
    }

    /// Base font weight for the role under `style`.
    func weight(for style: ThemeStyle) -> OpenfyFontWeight {
        let minimal = style == .minimal
        switch self {
        case .headlineMedium: return minimal ? .semibold : .bold
        case .titleLarge: return .semibold
        case .titleMedium: return .semibold
        case .titleSmall: return minimal ? .semibold : .medium
        case .bodyLarge: return .regular
        case .bodyMedium: return .regular
        case .bodySmall: return .regular
        case .labelLarge: return .semibold
        case .labelMedium: return minimal ? .regular : .medium
        case .labelSmall: return .regular
        }
    }

    /// Letter spacing in points matching Android's `Theme.kt`.
    var tracking: CGFloat {
        switch self {
        case .headlineMedium: return -0.5
        default: return 0
        }
    }
}

/// Deterministic font resolution descriptor exposed for unit testing and diagnostics.
struct OpenfyFontSpec: Equatable {
    let postScriptName: String?
    let size: CGFloat
    let weight: OpenfyFontWeight
    let textStyle: Font.TextStyle
    let tracking: CGFloat
    let usesCustomFont: Bool
}

/// Openfy typography scale built on bundled Inter fonts with Dynamic Type scaling
/// and automatic fallback to the system font when Inter is not registered.
enum OpenfyType {
    /// Filenames of the four Inter cuts expected in `UIAppFonts`.
    static let bundledFontFiles: [String] = OpenfyFontWeight.allCases.map(\.fileName)

    /// Returns `true` when the font with `postScriptName` is registered and loadable by UIKit.
    static func isFontRegistered(_ postScriptName: String) -> Bool {
        return PlatformFont(name: postScriptName, size: 12) != nil
    }

    /// Returns `true` when all four bundled Inter cuts are registered.
    static func areAllInterFontsRegistered(
        isFontAvailable: (String) -> Bool = OpenfyType.isFontRegistered
    ) -> Bool {
        OpenfyFontWeight.allCases.allSatisfy { isFontAvailable($0.postScriptName) }
    }

    /// Resolves the font specification for a semantic `OpenfyTextRole` and active `ThemeStyle`.
    static func resolveSpec(
        for role: OpenfyTextRole,
        style: ThemeStyle = .classic,
        isFontAvailable: (String) -> Bool = OpenfyType.isFontRegistered
    ) -> OpenfyFontSpec {
        resolveSpec(
            size: role.pointSize(for: style),
            weight: role.weight(for: style),
            relativeTo: role.relativeTextStyle,
            tracking: role.tracking,
            isFontAvailable: isFontAvailable
        )
    }

    /// Resolves a font specification for an explicit size, weight, and Dynamic Type reference style.
    static func resolveSpec(
        size: CGFloat,
        weight: OpenfyFontWeight,
        relativeTo textStyle: Font.TextStyle,
        tracking: CGFloat = 0,
        isFontAvailable: (String) -> Bool = OpenfyType.isFontRegistered
    ) -> OpenfyFontSpec {
        let candidate = weight.postScriptName
        if isFontAvailable(candidate) {
            return OpenfyFontSpec(
                postScriptName: candidate,
                size: size,
                weight: weight,
                textStyle: textStyle,
                tracking: tracking,
                usesCustomFont: true
            )
        }
        return OpenfyFontSpec(
            postScriptName: nil,
            size: size,
            weight: weight,
            textStyle: textStyle,
            tracking: tracking,
            usesCustomFont: false
        )
    }

    /// Builds a Dynamic Type-scaled SwiftUI `Font` for `role` under `style`.
    static func font(
        _ role: OpenfyTextRole,
        style: ThemeStyle = .classic,
        isFontAvailable: (String) -> Bool = OpenfyType.isFontRegistered
    ) -> Font {
        let spec = resolveSpec(for: role, style: style, isFontAvailable: isFontAvailable)
        return makeFont(from: spec)
    }

    /// Builds a Dynamic Type-scaled SwiftUI `Font` with an explicit point size and weight.
    static func font(
        size: CGFloat,
        weight: OpenfyFontWeight = .regular,
        relativeTo textStyle: Font.TextStyle = .body,
        isFontAvailable: (String) -> Bool = OpenfyType.isFontRegistered
    ) -> Font {
        let spec = resolveSpec(
            size: size,
            weight: weight,
            relativeTo: textStyle,
            isFontAvailable: isFontAvailable
        )
        return makeFont(from: spec)
    }

    /// Convenience variant with monospaced digits for track counts, durations, and stats.
    static func monospacedDigit(
        _ role: OpenfyTextRole,
        style: ThemeStyle = .classic,
        isFontAvailable: (String) -> Bool = OpenfyType.isFontRegistered
    ) -> Font {
        font(role, style: style, isFontAvailable: isFontAvailable).monospacedDigit()
    }

    private static func makeFont(from spec: OpenfyFontSpec) -> Font {
        if let postScriptName = spec.postScriptName, spec.usesCustomFont {
            return .custom(postScriptName, size: spec.size, relativeTo: spec.textStyle)
        }
        return .system(spec.textStyle, design: .default, weight: spec.weight.swiftUIWeight)
    }

#if os(macOS)
    static func uiFont(weight: OpenfyFontWeight, size: CGFloat, scaled: Bool = true,
                       isFontAvailable: (String) -> Bool = OpenfyType.isFontRegistered) -> PlatformFont {
        if isFontAvailable(weight.postScriptName), let face = PlatformFont(name: weight.postScriptName, size: size) {
            return face
        }
        return .systemFont(ofSize: size, weight: weight.uiKitWeight)
    }
#else
    /// Resolves a `UIFont` for `role` under `style`, scaling with `UIFontMetrics` when `scaled` is `true`.
    static func uiFont(
        for role: OpenfyTextRole,
        style: ThemeStyle = .classic,
        scaled: Bool = true,
        isFontAvailable: (String) -> Bool = OpenfyType.isFontRegistered
    ) -> UIFont {
        uiFont(
            weight: role.weight(for: style),
            size: role.pointSize(for: style),
            relativeTo: role.uiKitTextStyle,
            scaled: scaled,
            isFontAvailable: isFontAvailable
        )
    }

    /// Resolves a `UIFont` for an explicit Inter `weight` and `size`, falling back to the system font.
    static func uiFont(
        weight: OpenfyFontWeight,
        size: CGFloat,
        relativeTo textStyle: UIFont.TextStyle = .body,
        scaled: Bool = true,
        isFontAvailable: (String) -> Bool = OpenfyType.isFontRegistered
    ) -> UIFont {
        let base: UIFont
        if isFontAvailable(weight.postScriptName), let custom = UIFont(name: weight.postScriptName, size: size) {
            base = custom
        } else {
            base = UIFont.systemFont(ofSize: size, weight: weight.uiKitWeight)
        }
        guard scaled else { return base }
        return UIFontMetrics(forTextStyle: textStyle).scaledFont(for: base)
    }
#endif
}

private struct OpenfyTextRoleModifier: ViewModifier {
    let role: OpenfyTextRole
    let styleOverride: ThemeStyle?
    let monospacedDigits: Bool

    @Environment(\.openfyColors) private var colors
    func body(content: Content) -> some View {
        let style = styleOverride ?? colors.style
        content.appFont(.init(size: role.pointSize(for: style), relativeTo: role.relativeTextStyle,
                              emphasis: role.weight(for: style), digits: monospacedDigits))
            .tracking(role.tracking)
    }
}

private struct SelectedFontModifier: ViewModifier {
    @Environment(\.openfyFontChoice) private var choice
    @ScaledMetric private var size: CGFloat
    let style: Theme.Typography

    init(style: Theme.Typography) {
        self.style = style
        _size = ScaledMetric(wrappedValue: style.size, relativeTo: style.relativeTo)
    }

    func body(content: Content) -> some View {
        let font = Font(AppearancePreferences.uiFont(choice, size: size, weight: style.emphasis))
        content.font(style.digits ? font.monospacedDigit() : font)
    }
}

extension View {
    func appFont(_ style: Theme.Typography) -> some View {
        modifier(SelectedFontModifier(style: style))
    }

    /// Applies an `OpenfyType` semantic role tuned to the active `@Environment(\.openfyColors)` style.
    func openfyFont(
        _ role: OpenfyTextRole,
        style: ThemeStyle? = nil,
        monospacedDigits: Bool = false
    ) -> some View {
        modifier(OpenfyTextRoleModifier(role: role, styleOverride: style, monospacedDigits: monospacedDigits))
    }
}

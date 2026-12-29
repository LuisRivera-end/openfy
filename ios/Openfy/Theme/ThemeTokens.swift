import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Visual style of Openfy on iOS. `material` is Android-only and not part of this enum.
enum ThemeStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case classic
    case glass
    case clay
    case minimal

    var id: String { rawValue }

    /// Spanish display name matching `shared/locales/es-MX.json` (`settings.personalization.themes.*.name`).
    var displayName: String {
        switch self {
        case .classic: return "Clásico"
        case .glass: return "Glass"
        case .clay: return "Clay"
        case .minimal: return "Minimal"
        }
    }

    /// Spanish description matching `shared/locales/es-MX.json` (`settings.personalization.themes.*.philosophy`).
    var description: String {
        switch self {
        case .classic: return "Minimalista"
        case .glass: return "Cristal esmerilado, capas translúcidas y luz suave"
        case .clay: return "Arcilla opaca con relieve táctil"
        case .minimal: return "Líneas finas, superficies planas y espacio"
        }
    }

    /// Classic uses fixed zinc and green tokens; the other three styles accept a palette colour.
    var supportsColor: Bool {
        self != .classic
    }

    /// Whether the style belongs to the `liquid` surface family.
    var isLiquid: Bool {
        self == .classic || self == .glass
    }

    /// Corner radii tailored to each visual style.
    var radii: ThemeRadii {
        switch self {
        case .clay:
            let r = ThemesGenerated.clayRadius
            return ThemeRadii(
                shell: CGFloat(r.shell),
                card: CGFloat(r.card),
                art: CGFloat(r.art),
                control: CGFloat(r.control),
                row: CGFloat(r.art),
                player: CGFloat(r.shell)
            )
        case .minimal:
            return ThemeRadii(
                shell: 12,
                card: 10,
                art: 6,
                control: 8,
                row: 8,
                player: 14
            )
        case .classic, .glass:
            return ThemeRadii(
                shell: 18,
                card: 12,
                art: 6,
                control: 999,
                row: 8,
                player: 18
            )
        }
    }
}

/// Appearance mode preference.
enum ThemeMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    /// Spanish label matching `shared/locales/es-MX.json` (`settings.personalization.modes.*`).
    var displayName: String {
        switch self {
        case .system: return "Sistema"
        case .light: return "Claro"
        case .dark: return "Oscuro"
        }
    }

    /// Value suitable for SwiftUI `.preferredColorScheme(_:)`; `nil` follows the system setting.
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// Resolves whether dark mode is active given the current SwiftUI environment `ColorScheme`.
    func isDark(for colorScheme: ColorScheme) -> Bool {
        switch self {
        case .system: return colorScheme == .dark
        case .light: return false
        case .dark: return true
        }
    }

#if os(macOS)
    @MainActor
    func applyToActiveWindows() {
        let target: NSAppearance.Name?
        switch self {
        case .system: target = nil
        case .light: target = .aqua
        case .dark: target = .darkAqua
        }
        guard let app = NSApp, app.appearance?.name != target else { return }
        app.appearance = target.flatMap { NSAppearance(named: $0) }
    }
#else
    /// UIKit interface style override matching this mode (`.unspecified` restores the system setting).
    var uiUserInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// Applies `overrideUserInterfaceStyle` to every window in the active foreground scenes.
    /// SwiftUI's `.preferredColorScheme(nil)` does not reliably revert a previously forced scheme
    /// back to system, so mirroring the override at the `UIWindow` level guarantees consistency.
    @MainActor
    func applyToActiveWindows() {
        let style = uiUserInterfaceStyle
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScenes = scenes.filter { $0.activationState == .foregroundActive }
        let targetScenes = activeScenes.isEmpty ? scenes : activeScenes
        for scene in targetScenes {
            for window in scene.windows where window.overrideUserInterfaceStyle != style {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
#endif
}

/// Per-style colour choice: either one of the 12 presets or a normalised `#RRGGBB` custom seed.
enum ColorSelection: Equatable, Hashable, Sendable {
    case preset(String)
    case custom(String)

    static let defaultSelection: ColorSelection = .preset(ThemesGenerated.defaultPalettePreset)

    /// Effective `#RRGGBB` seed; unknown presets or invalid hex fall back to the default Lila seed.
    var seed: String {
        let defaultSeed = Palette.presets.first(where: { $0.id == ThemesGenerated.defaultPalettePreset })?.seed
            ?? Palette.lilacSeed
        switch self {
        case .preset(let id):
            return Palette.presets.first(where: { $0.id == id })?.seed ?? defaultSeed
        case .custom(let hex):
            return Palette.normalizeSeed(hex) ?? defaultSeed
        }
    }
}

/// Corner radii per visual style.
struct ThemeRadii: Equatable, Sendable {
    let shell: CGFloat
    let card: CGFloat
    let art: CGFloat
    let control: CGFloat
    let row: CGFloat
    let player: CGFloat
}

/// Clay relief and pebble tokens resolved for the Clay style.
struct OpenfyClayTokens: Equatable, Sendable {
    let radiusShell: CGFloat
    let radiusCard: CGFloat
    let radiusArt: CGFloat
    let radiusControl: CGFloat

    let well: Color
    let raised: Color
    let boundary: Color
    let dropContact: Color
    let dropAmbient: Color
    let highlight: Color
    let shade: Color
    let pressed: Color
    let pebbleFill: Color
    let pebbleGloss: Color
    let pebbleBounce: Color

    /// Original hex/RGBA strings for deterministic testing.
    let rawHex: [String: String]
}

/// Resolved semantic colour tokens for Openfy on iOS, mirroring Android's `OpenfyColors` + `OpenfyStyleTokens`.
/// Immutable and shared: every view reads it from the environment, and copying some forty colours each time showed up
/// while themes and pages changed.
final class OpenfyColors: Equatable, Sendable {
    // Core tokens (1:1 with Android OpenfyColors)
    let bg: Color
    let surface: Color
    let raised: Color
    let line: Color
    let text: Color
    let textMuted: Color
    let accent: Color
    /// Accent adjusted to >= 4.5:1 against `bg` for small text and text buttons.
    let accentText: Color
    let onAccent: Color
    let focus: Color
    let overlay: Color
    let scrim: Color
    let glass: Color
    let glassSolid: Color

    // Derived style tokens (1:1 with Android OpenfyStyleTokens + semantic status)
    let glassBorder: Color
    let cardBorder: Color
    let glassShadow: Color
    let tile: Color
    let accentSoft: Color
    let accentHover: Color
    let accentPressed: Color
    let artworkFallback: Color
    let frameEdge: Color
    let favoritesTint: Color
    let atmosphereGlow: Color
    let danger: Color
    let statusOffline: Color

    // Style metadata and geometry
    let style: ThemeStyle
    let isDark: Bool
    let isLiquid: Bool
    let adjusted: Bool
    let seed: String
    let radii: ThemeRadii
    let clay: OpenfyClayTokens?

    /// Original hex/RGBA strings for every core and derived token, exposed for unit tests.
    let rawHex: [String: String]

    init(
        bg: Color,
        surface: Color,
        raised: Color,
        line: Color,
        text: Color,
        textMuted: Color,
        accent: Color,
        accentText: Color,
        onAccent: Color,
        focus: Color,
        overlay: Color,
        scrim: Color,
        glass: Color,
        glassSolid: Color,
        glassBorder: Color,
        cardBorder: Color,
        glassShadow: Color,
        tile: Color,
        accentSoft: Color,
        accentHover: Color,
        accentPressed: Color,
        artworkFallback: Color,
        frameEdge: Color,
        favoritesTint: Color,
        atmosphereGlow: Color,
        danger: Color,
        statusOffline: Color,
        style: ThemeStyle,
        isDark: Bool,
        isLiquid: Bool,
        adjusted: Bool,
        seed: String,
        radii: ThemeRadii,
        clay: OpenfyClayTokens?,
        rawHex: [String: String]
    ) {
        self.bg = bg
        self.surface = surface
        self.raised = raised
        self.line = line
        self.text = text
        self.textMuted = textMuted
        self.accent = accent
        self.accentText = accentText
        self.onAccent = onAccent
        self.focus = focus
        self.overlay = overlay
        self.scrim = scrim
        self.glass = glass
        self.glassSolid = glassSolid
        self.glassBorder = glassBorder
        self.cardBorder = cardBorder
        self.glassShadow = glassShadow
        self.tile = tile
        self.accentSoft = accentSoft
        self.accentHover = accentHover
        self.accentPressed = accentPressed
        self.artworkFallback = artworkFallback
        self.frameEdge = frameEdge
        self.favoritesTint = favoritesTint
        self.atmosphereGlow = atmosphereGlow
        self.danger = danger
        self.statusOffline = statusOffline
        self.style = style
        self.isDark = isDark
        self.isLiquid = isLiquid
        self.adjusted = adjusted
        self.seed = seed
        self.radii = radii
        self.clay = clay
        self.rawHex = rawHex
    }

    static func == (lhs: OpenfyColors, rhs: OpenfyColors) -> Bool {
        if lhs === rhs { return true }
        return lhs.style == rhs.style
            && lhs.isDark == rhs.isDark
            && lhs.seed == rhs.seed
            && lhs.adjusted == rhs.adjusted
            && lhs.isLiquid == rhs.isLiquid
            && lhs.bg == rhs.bg
            && lhs.surface == rhs.surface
            && lhs.raised == rhs.raised
            && lhs.line == rhs.line
            && lhs.text == rhs.text
            && lhs.textMuted == rhs.textMuted
            && lhs.accent == rhs.accent
            && lhs.accentText == rhs.accentText
            && lhs.onAccent == rhs.onAccent
            && lhs.focus == rhs.focus
            && lhs.overlay == rhs.overlay
            && lhs.scrim == rhs.scrim
            && lhs.glass == rhs.glass
            && lhs.glassSolid == rhs.glassSolid
            && lhs.glassBorder == rhs.glassBorder
            && lhs.cardBorder == rhs.cardBorder
            && lhs.glassShadow == rhs.glassShadow
            && lhs.tile == rhs.tile
            && lhs.accentSoft == rhs.accentSoft
            && lhs.accentHover == rhs.accentHover
            && lhs.accentPressed == rhs.accentPressed
            && lhs.artworkFallback == rhs.artworkFallback
            && lhs.frameEdge == rhs.frameEdge
            && lhs.favoritesTint == rhs.favoritesTint
            && lhs.atmosphereGlow == rhs.atmosphereGlow
            && lhs.danger == rhs.danger
            && lhs.statusOffline == rhs.statusOffline
            && lhs.radii == rhs.radii
            && lhs.clay == rhs.clay
            && lhs.rawHex == rhs.rawHex
    }

    /// Default Classic dark palette (used as the `EnvironmentValues.openfyColors` default).
    static let classicDark: OpenfyColors = resolve(
        style: .classic,
        mode: .dark,
        colorScheme: .dark,
        selection: nil
    )

    private static let classicDarkFavoriteTintHex = "#1C3528"
    private static let resolveCache = OpenfyColorsCache()

    /// Resolves the complete token set for the given style, mode, system colour scheme and colour choice.
    /// Classic ignores `selection` and always uses its fixed zinc-and-green palette.
    static func resolve(
        style: ThemeStyle,
        mode: ThemeMode,
        colorScheme: ColorScheme,
        selection: ColorSelection?
    ) -> OpenfyColors {
        let dark = mode.isDark(for: colorScheme)
        let effectiveSeed = style == .classic ? Palette.lilacSeed : (selection ?? .defaultSelection).seed
        let cacheKey = OpenfyColorsCache.Key(style: style, dark: dark, seed: effectiveSeed)
        if let cached = resolveCache.value(for: cacheKey) {
            return cached
        }

        let modeKey = dark ? "dark" : "light"
        let resolved: OpenfyColors

        if style == .classic {
            let tokens = ThemesGenerated.themeTokens["classic/\(modeKey)"] ?? [:]
            resolved = buildColors(
                style: .classic,
                dark: dark,
                tokens: tokens,
                clayMap: nil,
                adjusted: false,
                seed: Palette.lilacSeed,
                glassFavoritesTintHex: nil
            )
        } else {
            let derived = Palette.derive(style: style.rawValue, mode: modeKey, seed: effectiveSeed)
            let glassFavoritesHex: String?
            if style == .glass && dark {
                let lightDerived = Palette.derive(style: ThemeStyle.glass.rawValue, mode: "light", seed: effectiveSeed)
                glassFavoritesHex = lightDerived.tokens["accentPressed"] ?? derived.tokens["accentSoft"] ?? derived.tokens["accent"]
            } else {
                glassFavoritesHex = nil
            }

            resolved = buildColors(
                style: style,
                dark: dark,
                tokens: derived.tokens,
                clayMap: style == .clay ? derived.clay : nil,
                adjusted: derived.adjusted,
                seed: effectiveSeed,
                glassFavoritesTintHex: glassFavoritesHex
            )
        }

        resolveCache.store(resolved, for: cacheKey)
        return resolved
    }

    private static func buildColors(
        style: ThemeStyle,
        dark: Bool,
        tokens: [String: String],
        clayMap: [String: String]?,
        adjusted: Bool,
        seed: String,
        glassFavoritesTintHex: String?
    ) -> OpenfyColors {
        let bgHex = tokens["bg"] ?? "#09090B"
        let surfaceHex = tokens["surface"] ?? "#151518"
        let raisedHex = tokens["raised"] ?? "#202024"
        let lineHex = tokens["line"] ?? "#FFFFFF12"
        let textHex = tokens["text"] ?? "#F4F4F5"
        let textMutedHex = tokens["textMuted"] ?? "#A1A1AA"
        let accentHex = tokens["accent"] ?? "#1ED760"
        let accentTextHex = Palette.ensureContrast(accentHex, against: bgHex, target: 4.5)
        let onAccentHex = tokens["onAccent"] ?? "#07160B"
        let focusHex = tokens["focus"] ?? "#6DED9A"
        let overlayHex = tokens["overlay"] ?? "#FFFFFF"
        let scrimHex = tokens["scrim"] ?? "#000000"
        let glassHex = tokens["glass"] ?? surfaceHex
        let glassSolidHex = tokens["glassSolid"] ?? surfaceHex

        let glassBorderHex = tokens["glassBorder"] ?? lineHex
        let frameEdgeHex = tokens["frameEdge"] ?? lineHex
        let cardBorderHex: String
        switch style {
        case .glass:
            cardBorderHex = openfyWithAlphaByte(glassBorderHex, alpha: dark ? 0x1A : 0x26)
        case .classic:
            cardBorderHex = "#00000000"
        case .clay, .minimal:
            cardBorderHex = frameEdgeHex
        }

        let glassShadowHex = openfyExtractEmbeddedHex(tokens["glassShadow"]) ?? "#000000"
        let tileHex = tokens["tile"] ?? raisedHex
        let accentSoftHex = tokens["accentSoft"] ?? accentHex
        let accentHoverHex = tokens["accentHover"] ?? accentHex
        let accentPressedHex = tokens["accentPressed"] ?? accentHex
        let artworkFallbackHex = tokens["artworkFallback"] ?? raisedHex
        let dangerHex = tokens["danger"] ?? "#D84050"
        let statusOfflineHex = tokens["statusOffline"] ?? "#777777"

        let favoritesTintHex: String
        if style == .classic && dark {
            favoritesTintHex = classicDarkFavoriteTintHex
        } else if style == .glass && dark {
            favoritesTintHex = glassFavoritesTintHex ?? accentSoftHex
        } else {
            favoritesTintHex = accentHex
        }

        let atmosphereGlowHex: String
        if style == .glass && !dark {
            atmosphereGlowHex = openfyWithAlphaByte(accentHex, alpha: 0x0F)
        } else if style == .glass && dark {
            atmosphereGlowHex = openfyWithAlphaByte(accentSoftHex, alpha: 0x29)
        } else {
            atmosphereGlowHex = "#00000000"
        }

        let clayTokens: OpenfyClayTokens?
        if let clayMap {
            let r = ThemesGenerated.clayRadius
            let wellHex = clayMap["well"] ?? bgHex
            let boundaryHex = clayMap["boundary"] ?? lineHex
            let dropContactHex = clayMap["dropContact"] ?? "#0000008C"
            let dropAmbientHex = clayMap["dropAmbient"] ?? "#00000061"
            let highlightHex = clayMap["highlight"] ?? "#FFFFFF1A"
            let shadeHex = clayMap["shade"] ?? "#00000059"
            let pressedHex = clayMap["pressed"] ?? "#0000008C"
            let pebbleFillHex = clayMap["pebble.fill"] ?? accentHex
            let pebbleGlossHex = clayMap["pebble.gloss"] ?? "#FFFFFF40"
            let pebbleBounceHex = clayMap["pebble.bounce"] ?? accentHex

            clayTokens = OpenfyClayTokens(
                radiusShell: CGFloat(r.shell),
                radiusCard: CGFloat(r.card),
                radiusArt: CGFloat(r.art),
                radiusControl: CGFloat(r.control),
                well: Color(openfyHex: wellHex),
                raised: Color(openfyHex: raisedHex),
                boundary: Color(openfyHex: boundaryHex),
                dropContact: Color(openfyHex: dropContactHex),
                dropAmbient: Color(openfyHex: dropAmbientHex),
                highlight: Color(openfyHex: highlightHex),
                shade: Color(openfyHex: shadeHex),
                pressed: Color(openfyHex: pressedHex),
                pebbleFill: Color(openfyHex: pebbleFillHex),
                pebbleGloss: Color(openfyHex: pebbleGlossHex),
                pebbleBounce: Color(openfyHex: pebbleBounceHex),
                rawHex: [
                    "well": wellHex,
                    "raised": raisedHex,
                    "boundary": boundaryHex,
                    "dropContact": dropContactHex,
                    "dropAmbient": dropAmbientHex,
                    "highlight": highlightHex,
                    "shade": shadeHex,
                    "pressed": pressedHex,
                    "pebble.fill": pebbleFillHex,
                    "pebble.gloss": pebbleGlossHex,
                    "pebble.bounce": pebbleBounceHex,
                ]
            )
        } else {
            clayTokens = nil
        }

        let rawHex: [String: String] = [
            "bg": bgHex,
            "surface": surfaceHex,
            "raised": raisedHex,
            "line": lineHex,
            "text": textHex,
            "textMuted": textMutedHex,
            "accent": accentHex,
            "accentText": accentTextHex,
            "onAccent": onAccentHex,
            "focus": focusHex,
            "overlay": overlayHex,
            "scrim": scrimHex,
            "glass": glassHex,
            "glassSolid": glassSolidHex,
            "glassBorder": glassBorderHex,
            "cardBorder": cardBorderHex,
            "glassShadow": glassShadowHex,
            "tile": tileHex,
            "accentSoft": accentSoftHex,
            "accentHover": accentHoverHex,
            "accentPressed": accentPressedHex,
            "artworkFallback": artworkFallbackHex,
            "frameEdge": frameEdgeHex,
            "favoritesTint": favoritesTintHex,
            "atmosphereGlow": atmosphereGlowHex,
            "danger": dangerHex,
            "statusOffline": statusOfflineHex,
        ]

        return OpenfyColors(
            bg: Color(openfyHex: bgHex),
            surface: Color(openfyHex: surfaceHex),
            raised: Color(openfyHex: raisedHex),
            line: Color(openfyHex: lineHex),
            text: Color(openfyHex: textHex),
            textMuted: Color(openfyHex: textMutedHex),
            accent: Color(openfyHex: accentHex),
            accentText: Color(openfyHex: accentTextHex),
            onAccent: Color(openfyHex: onAccentHex),
            focus: Color(openfyHex: focusHex),
            overlay: Color(openfyHex: overlayHex),
            scrim: Color(openfyHex: scrimHex),
            glass: Color(openfyHex: glassHex),
            glassSolid: Color(openfyHex: glassSolidHex),
            glassBorder: Color(openfyHex: glassBorderHex),
            cardBorder: Color(openfyHex: cardBorderHex),
            glassShadow: Color(openfyHex: glassShadowHex),
            tile: Color(openfyHex: tileHex),
            accentSoft: Color(openfyHex: accentSoftHex),
            accentHover: Color(openfyHex: accentHoverHex),
            accentPressed: Color(openfyHex: accentPressedHex),
            artworkFallback: Color(openfyHex: artworkFallbackHex),
            frameEdge: Color(openfyHex: frameEdgeHex),
            favoritesTint: Color(openfyHex: favoritesTintHex),
            atmosphereGlow: Color(openfyHex: atmosphereGlowHex),
            danger: Color(openfyHex: dangerHex),
            statusOffline: Color(openfyHex: statusOfflineHex),
            style: style,
            isDark: dark,
            isLiquid: style.isLiquid,
            adjusted: adjusted,
            seed: seed,
            radii: style.radii,
            clay: clayTokens,
            rawHex: rawHex
        )
    }
}

// MARK: - Bounded palette cache

private final class OpenfyColorsCache: @unchecked Sendable {
    struct Key: Hashable {
        let style: ThemeStyle
        let dark: Bool
        let seed: String
    }

    private let lock = NSLock()
    private var entries: [Key: OpenfyColors] = [:]
    private let maxEntries = 32

    func value(for key: Key) -> OpenfyColors? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key]
    }

    func store(_ value: OpenfyColors, for key: Key) {
        lock.lock()
        defer { lock.unlock() }
        if entries.count >= maxEntries {
            entries.removeAll(keepingCapacity: true)
        }
        entries[key] = value
    }
}

// MARK: - Internal hex helpers

private let shadowHexRegex: NSRegularExpression = {
    try! NSRegularExpression(pattern: "#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?\\b", options: [])
}()

private func openfyExtractEmbeddedHex(_ cssValue: String?) -> String? {
    guard let cssValue, !cssValue.isEmpty else { return nil }
    let fullRange = NSRange(cssValue.startIndex..., in: cssValue)
    guard let match = shadowHexRegex.firstMatch(in: cssValue, options: [], range: fullRange),
          let range = Range(match.range, in: cssValue) else {
        return nil
    }
    return String(cssValue[range]).uppercased()
}

private func openfyWithAlphaByte(_ hex: String, alpha: Int) -> String {
    var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if clean.hasPrefix("#") { clean.removeFirst() }
    guard clean.count >= 6 else { return "#00000000" }
    let rgb = String(clean.prefix(6)).uppercased()
    let clamped = min(255, max(0, alpha))
    return "#\(rgb)\(String(format: "%02X", clamped))"
}

extension Color {
    /// Parses a CSS hex colour (`#RRGGBB` or `#RRGGBBAA`, alpha last) into an sRGB SwiftUI `Color`.
    init(openfyHex hex: String, fallback: Color = .clear) {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") {
            clean.removeFirst()
        }
        guard clean.count == 6 || clean.count == 8,
              let rgb = UInt64(clean.prefix(6), radix: 16) else {
            self = fallback
            return
        }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        let a: Double
        if clean.count == 8, let alphaByte = UInt64(clean.suffix(2), radix: 16) {
            a = Double(alphaByte) / 255.0
        } else {
            a = 1.0
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

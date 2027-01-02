import SwiftUI

/// The colours of a profile, in the tokens the rest of the Mac already uses.
struct SocialPalette {
    let colors: OpenfyColors
    let top: Color
    let bottom: Color

    /// The same wash as the other clients: from the top colour of the profile to its background.
    var wash: LinearGradient {
        LinearGradient(stops: [.init(color: top, location: 0), .init(color: bottom, location: 0.76)],
                       startPoint: UnitPoint(x: 0.37, y: 0), endPoint: UnitPoint(x: 0.63, y: 1))
    }

    @MainActor private static var cache: [(base: OpenfyColors, theme: [String: String], panel: Bool, result: SocialPalette)] = []

    /// Views ask for it on every update. `panel` swaps the accent for the text colour, as the panel over a profile does.
    @MainActor static func make(_ theme: [String: String], base: OpenfyColors, panel: Bool = false) -> SocialPalette? {
        if let hit = cache.first(where: { $0.base === base && $0.panel == panel && $0.theme == theme }) { return hit.result }
        guard let bg = hex(theme["--of-bg"]), let top = hex(theme["--of-top"]), let surface = hex(theme["--of-surface"]),
              let lift = hex(theme["--of-lift"]), let text = hex(theme["--text"]), let muted = hex(theme["--of-muted"]),
              let hair = hex(theme["--of-hair"]), let accent = hex(theme["--of-accent"]), let ink = hex(theme["--of-ink"]) else { return nil }
        let light = theme["colorScheme"] == "light"
        let plain = OpenfyColors.resolve(style: base.style, mode: light ? .light : .dark, colorScheme: light ? .light : .dark,
                                         selection: base.style.supportsColor ? .custom(base.seed) : nil)
        let colors: OpenfyColors
        if base.style == .clay, let tint = clay(theme) {
            colors = plain.applyingClayTint(tint)
        } else {
            colors = plain.recolored(bg: bg, surface: panel ? top : surface, raised: lift, line: hair, text: text, muted: muted,
                                     accent: panel ? text : accent, ink: panel ? bg : ink)
        }
        let clayish = base.style == .clay
        let result = SocialPalette(colors: colors, top: clayish ? colors.bg : Color(openfyHex: top),
                                   bottom: clayish ? colors.bg : Color(openfyHex: bg))
        if cache.count >= 8 { cache.removeFirst() }
        cache.append((base, theme, panel, result))
        return result
    }

    /// Six or eight digits. The shared palette also writes `#fff`.
    static func hex(_ raw: String?) -> String? {
        guard let raw, raw.hasPrefix("#") else { return nil }
        let digits = raw.dropFirst()
        guard digits.allSatisfy(\.isHexDigit) else { return nil }
        switch digits.count {
        case 3: return "#" + digits.map { "\($0)\($0)" }.joined().uppercased()
        case 6, 8: return "#" + digits.uppercased()
        default: return nil
        }
    }

    private static func clay(_ theme: [String: String]) -> ClayTint? {
        func part(_ name: String) -> String { hex(theme["--of-clay-" + name]) ?? "" }
        let names = ["slab", "surface", "raised", "well", "boundary", "text", "textMuted", "accent", "onAccent", "dropContact",
                     "dropAmbient", "highlight", "shade"]
        guard names.allSatisfy({ !part($0).isEmpty }) else { return nil }
        return ClayTint(slab: part("slab"), surface: part("surface"), raised: part("raised"), well: part("well"),
                        boundary: part("boundary"), text: part("text"), textMuted: part("textMuted"), accent: part("accent"),
                        onAccent: part("onAccent"), dropContact: part("dropContact"), dropAmbient: part("dropAmbient"),
                        highlight: part("highlight"), shade: part("shade"))
    }
}

private extension OpenfyColors {
    func recolored(bg: String, surface: String, raised: String, line: String, text: String, muted: String, accent: String,
                   ink: String) -> OpenfyColors {
        let readable = Palette.ensureContrast(accent, against: bg, target: 4.5)
        var raw = rawHex
        for (key, value) in ["bg": bg, "surface": surface, "raised": raised, "line": line, "text": text, "textMuted": muted,
                             "accent": accent, "accentText": readable, "onAccent": ink] { raw[key] = value }
        func color(_ hex: String) -> Color { Color(openfyHex: hex) }
        return OpenfyColors(
            bg: color(bg), surface: color(surface), raised: color(raised), line: color(line), text: color(text),
            textMuted: color(muted), accent: color(accent), accentText: color(readable), onAccent: color(ink), focus: focus,
            overlay: overlay, scrim: scrim, glass: color(surface), glassSolid: color(surface), glassBorder: color(line),
            cardBorder: color(line), glassShadow: glassShadow, tile: color(surface), accentSoft: color(accent).opacity(0.16),
            accentHover: color(accent), accentPressed: color(accent).opacity(0.85), artworkFallback: color(raised),
            frameEdge: color(line), favoritesTint: favoritesTint, atmosphereGlow: .clear,
            danger: color(isDark ? "#FF9998" : "#9C1D29"), statusOffline: statusOffline, style: style, isDark: isDark,
            isLiquid: isLiquid, adjusted: adjusted, seed: seed, radii: radii, clay: nil, rawHex: raw
        )
    }
}

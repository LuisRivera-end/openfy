import Foundation

/// Output of the Colorful palette engine for one style and mode.
struct PaletteResult: Equatable, Sendable {
    let tokens: [String: String]
    let clay: [String: String]?
    let adjusted: Bool
}

/// Colorful palette engine: recolours a hand-tuned Lila reference palette to any seed colour.
///
/// Every Lila token is read as an OKLCH offset from the Lila seed (`#B5A6D6`) and replayed on the
/// new seed, so each style keeps its own lightness ladder, shadows, rims and glass veils. Literal
/// port of `shared/utils/palette.ts` and `android/.../ui/Palette.kt`.
enum Palette {
    static let lilacSeed = "#B5A6D6"

    static var presets: [ThemesGenerated.PalettePreset] {
        ThemesGenerated.palettePresets
    }

    static var defaultPreset: String {
        ThemesGenerated.defaultPalettePreset
    }

    private static let fixedTokens: Set<String> = ["danger", "statusOffline"]

    private struct ContrastRule {
        let foreground: String
        let backgrounds: [String]
        let target: Double
    }

    private static let contrastRules: [ContrastRule] = [
        ContrastRule(foreground: "accent", backgrounds: ["bg", "surface"], target: 3.0),
        ContrastRule(foreground: "accentHover", backgrounds: ["bg", "surface"], target: 3.0),
        ContrastRule(foreground: "accentPressed", backgrounds: ["bg", "surface"], target: 3.0),
        ContrastRule(foreground: "focus", backgrounds: ["bg", "surface"], target: 3.0),
        ContrastRule(foreground: "glassBorder", backgrounds: ["bg", "surface"], target: 3.0),
        ContrastRule(foreground: "text", backgrounds: ["bg", "surface", "raised"], target: 4.5),
        ContrastRule(foreground: "textStrong", backgrounds: ["bg", "surface", "raised"], target: 4.5),
        ContrastRule(foreground: "textSoft", backgrounds: ["bg", "surface", "raised"], target: 4.5),
        ContrastRule(foreground: "textBody", backgrounds: ["bg", "surface", "raised"], target: 4.5),
        ContrastRule(foreground: "textSecondary", backgrounds: ["bg", "surface", "raised"], target: 4.5),
        ContrastRule(foreground: "textMuted", backgrounds: ["bg", "surface", "raised"], target: 4.5),
        ContrastRule(foreground: "textSubtle", backgrounds: ["bg", "surface", "raised"], target: 4.5),
        ContrastRule(foreground: "textMeta", backgrounds: ["bg", "surface", "raised"], target: 4.5),
        ContrastRule(foreground: "textFaint", backgrounds: ["bg", "surface"], target: 4.5),
        ContrastRule(foreground: "onAccent", backgrounds: ["accent", "accentHover", "accentPressed"], target: 4.5),
        ContrastRule(foreground: "onAccentAlt", backgrounds: ["accent"], target: 4.5),
        ContrastRule(foreground: "onText", backgrounds: ["text"], target: 4.5),
        ContrastRule(foreground: "onChipSelected", backgrounds: ["chipSelected"], target: 4.5),
        ContrastRule(foreground: "frameMuted", backgrounds: ["frameBackground", "frameSurface"], target: 4.5),
        ContrastRule(foreground: "panelMuted", backgrounds: ["bg"], target: 4.5),
        ContrastRule(foreground: "avatarInk", backgrounds: ["avatarFill"], target: 4.5),
        ContrastRule(foreground: "clay.boundary", backgrounds: ["raised", "clay.well"], target: 3.0),
    ]

    private static let embeddedHexRegex: NSRegularExpression = {
        // Safe compile-time constant pattern matching `#RRGGBB` or `#RRGGBBAA` followed by a word boundary.
        try! NSRegularExpression(pattern: "#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?\\b", options: [])
    }()

    private struct ParsedHex {
        let r: Int
        let g: Int
        let b: Int
        let alpha: String
    }

    private struct Lch {
        let l: Double
        let c: Double
        let h: Double
    }

    private struct LinearRgb {
        let r: Double
        let g: Double
        let b: Double
    }

    private struct Transfer {
        let k: Double
        let h0: Double
        let h1: Double
    }

    // MARK: - Colour math

    private static func clamp01(_ v: Double) -> Double {
        if v < 0.0 { return 0.0 }
        if v > 1.0 { return 1.0 }
        return v
    }

    private static func toLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func fromLinear(_ c: Double) -> Double {
        c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1.0 / 2.4) - 0.055
    }

    private static func byte(_ v: Double) -> Int {
        Int(floor(clamp01(v) * 255.0 + 0.5))
    }

    private static func isAsciiHexDigit(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        return (v >= 48 && v <= 57) || (v >= 65 && v <= 70) || (v >= 97 && v <= 102)
    }

    private static func parse(_ hex: String) -> ParsedHex? {
        var trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("#") {
            trimmed.removeFirst()
        }
        let scalars = Array(trimmed.unicodeScalars)
        guard scalars.count == 6 || scalars.count == 8 else { return nil }
        for scalar in scalars where !isAsciiHexDigit(scalar) {
            return nil
        }
        let rgbString = String(trimmed.prefix(6))
        guard let n = Int(rgbString, radix: 16) else { return nil }
        let alpha = scalars.count == 8 ? String(trimmed.suffix(2)).uppercased() : ""
        return ParsedHex(r: (n >> 16) & 255, g: (n >> 8) & 255, b: n & 255, alpha: alpha)
    }

    private static func rgbToLch(_ r8: Int, _ g8: Int, _ b8: Int) -> Lch {
        let r = toLinear(Double(r8) / 255.0)
        let g = toLinear(Double(g8) / 255.0)
        let b = toLinear(Double(b8) / 255.0)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let bigL = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bLab = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        var h = atan2(bLab, a) * 180.0 / Double.pi
        if h < 0.0 { h += 360.0 }
        return Lch(l: bigL, c: sqrt(a * a + bLab * bLab), h: h)
    }

    private static func lchToLinear(_ lch: Lch) -> LinearRgb {
        let rad = lch.h * Double.pi / 180.0
        let a = lch.c * cos(rad)
        let b = lch.c * sin(rad)
        let l = lch.l + 0.3963377774 * a + 0.2158037573 * b
        let m = lch.l - 0.1055613458 * a - 0.0638541728 * b
        let s = lch.l - 0.0894841775 * a - 1.2914855480 * b
        let l3 = l * l * l
        let m3 = m * m * m
        let s3 = s * s * s
        return LinearRgb(
            r: 4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
            g: -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
            b: -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3
        )
    }

    private static func inGamut(_ lch: Lch) -> Bool {
        let rgb = lchToLinear(lch)
        return rgb.r >= -1e-6 && rgb.r <= 1.0 + 1e-6 &&
            rgb.g >= -1e-6 && rgb.g <= 1.0 + 1e-6 &&
            rgb.b >= -1e-6 && rgb.b <= 1.0 + 1e-6
    }

    private static func gamut(_ lch: Lch) -> Lch {
        let clampedL = clamp01(lch.l)
        let lc = Lch(l: clampedL, c: lch.c, h: lch.h)
        if inGamut(lc) { return lc }
        var lo = 0.0
        var hi = lch.c
        for _ in 0..<24 {
            let mid = (lo + hi) / 2.0
            if inGamut(Lch(l: clampedL, c: mid, h: lch.h)) {
                lo = mid
            } else {
                hi = mid
            }
        }
        return Lch(l: clampedL, c: lo, h: lch.h)
    }

    private static func formatRgb(_ r: Int, _ g: Int, _ b: Int, alpha: String = "") -> String {
        String(format: "#%02X%02X%02X", r, g, b) + alpha
    }

    private static func formatLch(_ lch: Lch, alpha: String) -> String {
        let rgb = lchToLinear(lch)
        return formatRgb(
            byte(fromLinear(clamp01(rgb.r))),
            byte(fromLinear(clamp01(rgb.g))),
            byte(fromLinear(clamp01(rgb.b))),
            alpha: alpha
        )
    }

    private static func luminance(_ r: Int, _ g: Int, _ b: Int) -> Double {
        0.2126 * toLinear(Double(r) / 255.0) +
            0.7152 * toLinear(Double(g) / 255.0) +
            0.0722 * toLinear(Double(b) / 255.0)
    }

    /// WCAG relative luminance contrast ratio between two hex colours.
    static func contrastRatio(_ a: String, _ b: String) -> Double {
        guard let pa = parse(a), let pb = parse(b) else { return 1.0 }
        let la = luminance(pa.r, pa.g, pa.b)
        let lb = luminance(pb.r, pb.g, pb.b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Steps `foreground` along OKLCH lightness (using the same 0.005 step as `transfer`)
    /// until its WCAG contrast ratio against `background` reaches `target` (default 4.5:1).
    static func ensureContrast(_ foreground: String, against background: String, target: Double = 4.5) -> String {
        guard opaque(foreground), let bg = parse(background), opaque(background) else {
            return foreground
        }
        if contrastRatio(foreground, background) >= target - 1e-9 {
            return foreground
        }
        let up = luminance(bg.r, bg.g, bg.b) < 0.2
        var color = foreground
        for _ in 0..<200 {
            if contrastRatio(color, background) >= target - 1e-9 { break }
            color = step(color, up: up)
        }
        return color
    }

    /// Normalised `#RRGGBB` for a seed, or `nil` when it is not a 6-digit hex colour.
    static func normalizeSeed(_ seed: String?) -> String? {
        guard let seed, let parsed = parse(seed), parsed.alpha.isEmpty else { return nil }
        return formatRgb(parsed.r, parsed.g, parsed.b)
    }

    // MARK: - Transfer

    private static func transferColor(_ hex: String, _ t: Transfer) -> String {
        guard let p = parse(hex) else { return hex }
        let lch = rgbToLch(p.r, p.g, p.b)
        if lch.c < 0.004 { return hex.uppercased() }
        var c = lch.c * t.k
        if lch.c < 0.03 { c = min(c, lch.c * 1.5) }
        if lch.l < 0.3 || lch.l > 0.9 { c = min(c, lch.c) }
        var d = lch.h - t.h0
        while d > 180.0 { d -= 360.0 }
        while d <= -180.0 { d += 360.0 }
        var nh = t.h1 + d
        nh = (nh.truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0)
        return formatLch(gamut(Lch(l: lch.l, c: c, h: nh)), alpha: p.alpha)
    }

    private static func recolorString(_ value: String, _ t: Transfer) -> String {
        let fullRange = NSRange(value.startIndex..., in: value)
        let matches = embeddedHexRegex.matches(in: value, options: [], range: fullRange)
        guard !matches.isEmpty else { return value }
        var output = value
        for match in matches.reversed() {
            guard let range = Range(match.range, in: output) else { continue }
            let token = String(output[range])
            output.replaceSubrange(range, with: transferColor(token, t))
        }
        return output
    }

    private static func step(_ hex: String, up: Bool) -> String {
        guard let p = parse(hex) else { return hex }
        let lch = rgbToLch(p.r, p.g, p.b)
        let nextL = lch.l + (up ? 0.005 : -0.005)
        return formatLch(gamut(Lch(l: nextL, c: lch.c, h: lch.h)), alpha: p.alpha)
    }

    private static func opaque(_ hex: String?) -> Bool {
        guard let hex, let p = parse(hex) else { return false }
        return p.alpha.isEmpty || p.alpha == "FF"
    }

    /// Recolours one reference (`style`: `"glass"|"clay"|"minimal"`, `mode`: `"dark"|"light"`) to `seed`.
    static func derive(style: String, mode: String, seed: String?) -> PaletteResult {
        let key = "\(style)/\(mode)"
        guard let reference = ThemesGenerated.paletteReferenceTokens[key] else {
            return PaletteResult(tokens: [:], clay: nil, adjusted: false)
        }
        return transfer(
            reference: reference,
            referenceClay: ThemesGenerated.paletteReferenceClay[key],
            seed: seed
        )
    }

    /// Recolours one reference palette (one style, one mode) to `seed`.
    static func transfer(
        reference: [String: String],
        referenceClay: [String: String]?,
        seed: String?
    ) -> PaletteResult {
        let target = normalizeSeed(seed) ?? lilacSeed
        if target == lilacSeed {
            return PaletteResult(tokens: reference, clay: referenceClay, adjusted: false)
        }

        guard let p0 = parse(lilacSeed), let p1 = parse(target) else {
            return PaletteResult(tokens: reference, clay: referenceClay, adjusted: false)
        }
        let lch0 = rgbToLch(p0.r, p0.g, p0.b)
        let lch1 = rgbToLch(p1.r, p1.g, p1.b)
        let h1 = lch1.c < 0.004 ? lch0.h : lch1.h
        let transferParams = Transfer(k: min(lch1.c / lch0.c, 1.25), h0: lch0.h, h1: h1)

        var tokens: [String: String] = [:]
        tokens.reserveCapacity(reference.count)
        for (name, value) in reference {
            if fixedTokens.contains(name) {
                tokens[name] = value
            } else if name == "glassShadow" {
                tokens[name] = recolorString(value, transferParams)
            } else {
                tokens[name] = transferColor(value, transferParams)
            }
        }

        var clay: [String: String]? = nil
        if let refClay = referenceClay {
            var nextClay: [String: String] = [:]
            nextClay.reserveCapacity(refClay.count)
            for (k, v) in refClay {
                nextClay[k] = transferColor(v, transferParams)
            }
            clay = nextClay
        }

        func getVal(out: Bool, name: String) -> String? {
            if name.hasPrefix("clay.") {
                let key = String(name.dropFirst(5))
                return out ? clay?[key] : referenceClay?[key]
            }
            return out ? tokens[name] : reference[name]
        }

        func setVal(name: String, value: String) {
            if name.hasPrefix("clay.") {
                let key = String(name.dropFirst(5))
                clay?[key] = value
            } else {
                tokens[name] = value
            }
        }

        var adjusted = abs(lch1.l - lch0.l) > 0.25
        for rule in contrastRules {
            guard let initial = getVal(out: true, name: rule.foreground), opaque(initial) else {
                continue
            }
            var pairs: [(bg: String, floor: Double)] = []
            for bg in rule.backgrounds {
                guard let outBg = getVal(out: true, name: bg),
                      let refBg = getVal(out: false, name: bg),
                      let refFg = getVal(out: false, name: rule.foreground),
                      opaque(outBg),
                      opaque(refBg) else {
                    continue
                }
                pairs.append((bg: outBg, floor: min(rule.target, contrastRatio(refFg, refBg))))
            }
            guard let first = pairs.first, let firstBg = parse(first.bg) else { continue }
            let up = luminance(firstBg.r, firstBg.g, firstBg.b) < 0.2
            var color = initial
            for _ in 0..<200 {
                let needsStep = pairs.contains { pair in
                    contrastRatio(color, pair.bg) < pair.floor - 1e-9
                }
                if !needsStep { break }
                color = step(color, up: up)
                adjusted = true
            }
            setVal(name: rule.foreground, value: color)
        }

        return PaletteResult(tokens: tokens, clay: clay, adjusted: adjusted)
    }
}

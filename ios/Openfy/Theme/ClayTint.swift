import Foundation
import SwiftUI

/// Deterministic tinted clay palette derived in plain sRGB from a page tint hex.
/// Literal port of `shared/utils/clay-tint.ts` and `android/.../ui/ClayTint.kt`.
struct ClayTint: Equatable, Sendable {
    let slab: String
    let surface: String
    let raised: String
    let well: String
    let boundary: String
    let text: String
    let textMuted: String
    let accent: String
    let onAccent: String
    let dropContact: String
    let dropAmbient: String
    let highlight: String
    let shade: String

    var slabColor: Color { Color(openfyHex: slab) }
    var surfaceColor: Color { Color(openfyHex: surface) }
    var raisedColor: Color { Color(openfyHex: raised) }
    var wellColor: Color { Color(openfyHex: well) }
    var boundaryColor: Color { Color(openfyHex: boundary) }
    var textColor: Color { Color(openfyHex: text) }
    var textMutedColor: Color { Color(openfyHex: textMuted) }
    var accentColor: Color { Color(openfyHex: accent) }
    var onAccentColor: Color { Color(openfyHex: onAccent) }
    var dropContactColor: Color { Color(openfyHex: dropContact) }
    var dropAmbientColor: Color { Color(openfyHex: dropAmbient) }
    var highlightColor: Color { Color(openfyHex: highlight) }
    var shadeColor: Color { Color(openfyHex: shade) }

    static func from(_ tintHex: String? = nil) -> ClayTint {
        clayTint(tintHex)
    }
}

private typealias ClayRgb = (Int, Int, Int)

private let clayBase: ClayRgb = (9, 9, 11)
private let clayWhite: ClayRgb = (255, 255, 255)
private let clayBlack: ClayRgb = (0, 0, 0)
private let clayNeutralAccent: ClayRgb = (216, 216, 216)
private let clayPastelAnchor: ClayRgb = (232, 232, 232)

private let clayMaxSlabLuminance = 0.08
private let claySurfaceWeight = 10
private let clayRaisedWeight = 16
private let clayWellWeight = 34
private let clayOnAccentWeight = 70
private let clayTextTintMaxWeight = 6
private let clayMutedStartWeight = 62
private let clayAchromaticSpread = 8
private let clayMaxAccentSat = 40
private let clayMinAccentSat = 18
private let clayAccentSpreadScale = 48

private let clayDropContact = "#0000008C"
private let clayDropAmbient = "#00000061"
private let clayHighlight = "#FFFFFF1F"
private let clayShade = "#0000008C"

private func clayRoundChannel(_ value: Double) -> Int {
    Int(floor(value + 0.5))
}

private func clayClampByte(_ value: Double) -> Int {
    min(255, max(0, clayRoundChannel(value)))
}

private func clayHex(_ rgb: ClayRgb) -> String {
    String(format: "#%02X%02X%02X", rgb.0, rgb.1, rgb.2)
}

private func clayMix(_ a: ClayRgb, _ b: ClayRgb, weight: Int) -> ClayRgb {
    let inv = 100 - weight
    return (
        clayClampByte(Double(inv * a.0 + weight * b.0) / 100.0),
        clayClampByte(Double(inv * a.1 + weight * b.1) / 100.0),
        clayClampByte(Double(inv * a.2 + weight * b.2) / 100.0)
    )
}

private func clayLinear(_ byte: Int) -> Double {
    let s = Double(byte) / 255.0
    return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
}

private func clayLuminance(_ rgb: ClayRgb) -> Double {
    0.2126 * clayLinear(rgb.0) + 0.7152 * clayLinear(rgb.1) + 0.0722 * clayLinear(rgb.2)
}

private func clayContrast(_ a: ClayRgb, _ b: ClayRgb) -> Double {
    let la = clayLuminance(a)
    let lb = clayLuminance(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
}

private func clayParseHex(_ input: String?) -> ClayRgb {
    guard let input else { return clayBase }
    var trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("#") {
        trimmed.removeFirst()
    }
    let scalars = Array(trimmed.unicodeScalars)
    guard scalars.count == 6 else { return clayBase }
    for scalar in scalars {
        let v = scalar.value
        let isHex = (v >= 48 && v <= 57) || (v >= 65 && v <= 70) || (v >= 97 && v <= 102)
        if !isHex { return clayBase }
    }
    guard let value = Int(trimmed, radix: 16) else { return clayBase }
    return ((value >> 16) & 255, (value >> 8) & 255, value & 255)
}

/// Computes the deterministic tinted Clay palette for a page tint hex (e.g. album or artist accent).
func clayTint(_ tintHex: String? = nil) -> ClayTint {
    let src = clayParseHex(tintHex)

    var slab = src
    if clayLuminance(slab) > clayMaxSlabLuminance {
        slab = clayBlack
        for weight in 1...100 {
            let candidate = clayMix(src, clayBlack, weight: weight)
            if clayLuminance(candidate) <= clayMaxSlabLuminance {
                slab = candidate
                break
            }
        }
    }

    let surface = clayMix(slab, clayWhite, weight: claySurfaceWeight)
    let raised = clayMix(slab, clayWhite, weight: clayRaisedWeight)
    let well = clayMix(slab, clayBlack, weight: clayWellWeight)
    let onAccent = clayMix(slab, clayBlack, weight: clayOnAccentWeight)

    var boundary = clayWhite
    for weight in 0...100 {
        let candidate = clayMix(slab, clayWhite, weight: weight)
        if clayContrast(candidate, well) >= 3.0 &&
            clayContrast(candidate, surface) >= 3.0 &&
            clayContrast(candidate, raised) >= 3.0 {
            boundary = candidate
            break
        }
    }

    var text = clayWhite
    for weight in stride(from: clayTextTintMaxWeight, through: 0, by: -1) {
        let candidate = clayMix(clayWhite, slab, weight: weight)
        if clayContrast(candidate, well) >= 4.5 &&
            clayContrast(candidate, slab) >= 4.5 &&
            clayContrast(candidate, surface) >= 4.5 &&
            clayContrast(candidate, raised) >= 4.5 {
            text = candidate
            break
        }
    }

    var textMuted = clayWhite
    for weight in clayMutedStartWeight...100 {
        let candidate = clayMix(slab, clayWhite, weight: weight)
        if clayContrast(candidate, well) >= 4.5 &&
            clayContrast(candidate, slab) >= 4.5 &&
            clayContrast(candidate, surface) >= 4.5 &&
            clayContrast(candidate, raised) >= 4.5 {
            textMuted = candidate
            break
        }
    }

    let maxC = max(src.0, max(src.1, src.2))
    let minC = min(src.0, min(src.1, src.2))
    let spread = maxC - minC

    let baseAccent: ClayRgb
    if spread <= clayAchromaticSpread {
        baseAccent = clayNeutralAccent
    } else {
        let spreadDouble = Double(spread)
        let vivid: ClayRgb = (
            clayClampByte(Double((src.0 - minC) * 255) / spreadDouble),
            clayClampByte(Double((src.1 - minC) * 255) / spreadDouble),
            clayClampByte(Double((src.2 - minC) * 255) / spreadDouble)
        )
        let sat = min(
            clayMaxAccentSat,
            max(clayMinAccentSat, clayRoundChannel(Double(spread * clayMaxAccentSat) / Double(clayAccentSpreadScale)))
        )
        baseAccent = clayMix(clayPastelAnchor, vivid, weight: sat)
    }

    var accent = clayWhite
    for weight in 0...100 {
        let candidate = clayMix(baseAccent, clayWhite, weight: weight)
        if clayContrast(candidate, slab) >= 4.5 &&
            clayContrast(candidate, well) >= 4.5 &&
            clayContrast(candidate, raised) >= 3.0 &&
            clayContrast(onAccent, candidate) >= 4.5 {
            accent = candidate
            break
        }
    }

    return ClayTint(
        slab: clayHex(slab),
        surface: clayHex(surface),
        raised: clayHex(raised),
        well: clayHex(well),
        boundary: clayHex(boundary),
        text: clayHex(text),
        textMuted: clayHex(textMuted),
        accent: clayHex(accent),
        onAccent: clayHex(onAccent),
        dropContact: clayDropContact,
        dropAmbient: clayDropAmbient,
        highlight: clayHighlight,
        shade: clayShade
    )
}

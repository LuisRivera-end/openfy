import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Deterministic artist page palette derived from a 16x16 artwork sample.
/// Literal port of `shared/utils/artist-theme.ts` and `android/.../ui/ArtistTheme.kt`,
/// validated against `tests/fixtures/artist-theme-contract.json`.
struct ArtistThemeColors: Equatable, Hashable, Sendable {
    let base: String
    let secondary: String
    let deep: String
    let surface: String
    let neutral: Bool

    var baseColor: Color { Color(openfyHex: base) }
    var secondaryColor: Color { Color(openfyHex: secondary) }
    var deepColor: Color { Color(openfyHex: deep) }
    var surfaceColor: Color { Color(openfyHex: surface) }
}

/// Artist theme extraction and contract computation matching `ArtistTheme.kt`.
enum ArtistTheme {
    static let sampleSize = 16
    static let pixelCount = sampleSize * sampleSize
    private static let bucketCount = 12
    private static let maxLuminance = 0.040
    private static let secondaryMaxLuminance = 0.032
    private static let surfaceMaxLuminance = 0.068

    private struct Rgb {
        let r: Double
        let g: Double
        let b: Double
    }

    private struct Hsl {
        var h: Double
        var s: Double
        var l: Double
    }

    private struct Bucket {
        var weight: Double = 0
        var r: Double = 0
        var g: Double = 0
        var b: Double = 0
    }

    static let neutral: ArtistThemeColors = makeTheme(
        base: Hsl(h: 220, s: 0.08, l: 0.12),
        secondary: Hsl(h: 225, s: 0.06, l: 0.10),
        neutral: true
    )

    /// Computes artist page colors from packed RGB (stride 3) or RGBA (stride 4) bytes of a 16x16 sample.
    static func compute(pixels: [UInt8]?, stride: Int = 3) -> ArtistThemeColors {
        guard let pixels, (stride == 3 || stride == 4), pixels.count >= pixelCount * stride else {
            return neutral
        }

        var buckets = Array(repeating: Bucket(), count: bucketCount)
        var totalChroma = 0.0

        for index in 0..<pixelCount {
            let offset = index * stride
            let r = Double(pixels[offset]) / 255.0
            let g = Double(pixels[offset + 1]) / 255.0
            let b = Double(pixels[offset + 2]) / 255.0
            let maxVal = max(r, max(g, b))
            let minVal = min(r, min(g, b))
            let chroma = maxVal - minVal
            totalChroma += chroma
            if maxVal < 0.08 || minVal > 0.92 { continue }
            let hue = toHsl(r: r, g: g, b: b).h
            let bucketIndex = min(bucketCount - 1, max(0, Int(hue / 30.0)))
            buckets[bucketIndex].weight += chroma
            buckets[bucketIndex].r += chroma * r
            buckets[bucketIndex].g += chroma * g
            buckets[bucketIndex].b += chroma * b
        }

        var dominant = 0
        for index in 1..<bucketCount where buckets[index].weight > buckets[dominant].weight {
            dominant = index
        }
        let primary = buckets[dominant]
        if totalChroma / Double(pixelCount) < 0.08 || primary.weight == 0 {
            return neutral
        }

        var alternate: Bucket?
        for index in 0..<bucketCount {
            let distance = abs(index - dominant)
            let bucket = buckets[index]
            if min(distance, bucketCount - distance) < 2 || bucket.weight < 0.15 * primary.weight {
                continue
            }
            if alternate == nil || bucket.weight > (alternate?.weight ?? 0) {
                alternate = bucket
            }
        }

        let baseHsl = bucketColor(primary)
        let secondaryHsl: Hsl
        if let alternate {
            secondaryHsl = bucketColor(alternate)
        } else {
            secondaryHsl = Hsl(h: (baseHsl.h + 20).truncatingRemainder(dividingBy: 360), s: baseHsl.s, l: baseHsl.l)
        }
        return makeTheme(base: baseHsl, secondary: secondaryHsl, neutral: false)
    }

    private static func toHsl(r: Double, g: Double, b: Double) -> Hsl {
        let maxVal = max(r, max(g, b))
        let minVal = min(r, min(g, b))
        let chroma = maxVal - minVal
        let lightness = (maxVal + minVal) / 2.0
        if chroma == 0 {
            return Hsl(h: 0, s: 0, l: lightness)
        }
        let rawHue: Double
        if maxVal == r {
            rawHue = (g - b) / chroma
        } else if maxVal == g {
            rawHue = (b - r) / chroma + 2.0
        } else {
            rawHue = (r - g) / chroma + 4.0
        }
        let hue = 60.0 * rawHue
        let normalizedHue = hue < 0 ? hue + 360.0 : hue
        let saturation = chroma / (1.0 - abs(2.0 * lightness - 1.0))
        return Hsl(h: normalizedHue, s: saturation, l: lightness)
    }

    private static func toRgb(_ color: Hsl) -> Rgb {
        let amplitude = color.s * min(color.l, 1.0 - color.l)
        func channel(_ offset: Double) -> Double {
            let k = (offset + color.h / 30.0).truncatingRemainder(dividingBy: 12.0)
            let wrapped = k < 0 ? k + 12.0 : k
            return color.l - amplitude * max(-1.0, min(wrapped - 3.0, min(9.0 - wrapped, 1.0)))
        }
        return Rgb(r: channel(0), g: channel(8), b: channel(4))
    }

    private static func luminance(_ color: Rgb) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
    }

    private static func fitContrast(_ color: Hsl, maxLuminance limit: Double) -> Hsl {
        if luminance(toRgb(color)) <= limit { return color }
        var low = 0.0
        var high = color.l
        for _ in 0..<24 {
            let mid = (low + high) / 2.0
            var candidate = color
            candidate.l = mid
            if luminance(toRgb(candidate)) <= limit {
                low = mid
            } else {
                high = mid
            }
        }
        var fitted = color
        fitted.l = low
        return fitted
    }

    private static func bucketColor(_ bucket: Bucket) -> Hsl {
        let hsl = toHsl(
            r: bucket.r / bucket.weight,
            g: bucket.g / bucket.weight,
            b: bucket.b / bucket.weight
        )
        return Hsl(
            h: hsl.h,
            s: min(0.58, max(0.28, hsl.s)),
            l: min(0.20, max(0.12, hsl.l))
        )
    }

    private static func hex(_ color: Rgb) -> String {
        func channel(_ c: Double) -> Int {
            min(255, max(0, Int(floor(c * 255.0 + 0.5))))
        }
        return String(format: "#%02x%02x%02x", channel(color.r), channel(color.g), channel(color.b))
    }

    private static func makeTheme(base: Hsl, secondary: Hsl, neutral: Bool) -> ArtistThemeColors {
        let fitted = fitContrast(base, maxLuminance: maxLuminance)
        let rgb = toRgb(fitted)
        let lighter = Rgb(
            r: rgb.r + (1.0 - rgb.r) * 0.07,
            g: rgb.g + (1.0 - rgb.g) * 0.07,
            b: rgb.b + (1.0 - rgb.b) * 0.07
        )
        let surfaceRgb: Rgb
        if luminance(lighter) <= surfaceMaxLuminance {
            surfaceRgb = lighter
        } else {
            surfaceRgb = Rgb(
                r: min(1.0, rgb.r * 1.18),
                g: min(1.0, rgb.g * 1.18),
                b: min(1.0, rgb.b * 1.18)
            )
        }
        let secondaryRgb = toRgb(fitContrast(secondary, maxLuminance: secondaryMaxLuminance))
        let deepHsl = Hsl(h: fitted.h, s: fitted.s * 0.85, l: fitted.l * 0.55)
        let deepRgb = toRgb(deepHsl)
        return ArtistThemeColors(
            base: hex(rgb),
            secondary: hex(secondaryRgb),
            deep: hex(deepRgb),
            surface: hex(surfaceRgb),
            neutral: neutral
        )
    }

#if canImport(UIKit)
    @MainActor
    private static var cache: [String: ArtistThemeColors] = [:]

    @MainActor
    static func cached(for source: String?) -> ArtistThemeColors? {
        guard let source, !source.isEmpty else { return nil }
        return cache[source]
    }

    /// Computes an artist theme from encoded image data using a 16x16 sRGB sample.
    static func compute(fromImageData data: Data) -> ArtistThemeColors {
        guard let image = UIImage(data: data), let cgImage = image.cgImage else {
            return neutral
        }
        return compute(from: cgImage)
    }

    /// Computes an artist theme from a `CGImage` using a 16x16 sRGB sample.
    static func compute(from cgImage: CGImage) -> ArtistThemeColors {
        var pixels = [UInt8](repeating: 0, count: pixelCount * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: &pixels,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return neutral
        }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

        // Unpremultiply alpha into packed RGB bytes.
        var rgb = [UInt8](repeating: 0, count: pixelCount * 3)
        for index in 0..<pixelCount {
            let src = index * 4
            let dst = index * 3
            let alpha = Int(pixels[src + 3])
            if alpha == 0 {
                rgb[dst] = 0
                rgb[dst + 1] = 0
                rgb[dst + 2] = 0
            } else if alpha < 255 {
                rgb[dst] = UInt8(min(255, Int(pixels[src]) * 255 / alpha))
                rgb[dst + 1] = UInt8(min(255, Int(pixels[src + 1]) * 255 / alpha))
                rgb[dst + 2] = UInt8(min(255, Int(pixels[src + 2]) * 255 / alpha))
            } else {
                rgb[dst] = pixels[src]
                rgb[dst + 1] = pixels[src + 1]
                rgb[dst + 2] = pixels[src + 2]
            }
        }
        return compute(pixels: rgb, stride: 3)
    }

    /// Extracts and caches an `ArtistThemeColors` from remote or local artwork.
    @MainActor
    static func extract(fromArtwork source: String?) async -> ArtistThemeColors {
        guard let source, !source.isEmpty else { return neutral }
        if let hit = cache[source] {
            return hit
        }

        if let cachedImage = ArtworkImageCache.shared.image(forKey: source)?.cgImage
            ?? ArtworkUrls.sized(source, px: 128).flatMap({ ArtworkImageCache.shared.image(forKey: $0)?.cgImage }) {
            let computed = await Task.detached(priority: .utility) {
                Self.compute(from: cachedImage)
            }.value
            remember(computed, for: source)
            return computed
        }

        guard let data = await DetailArtworkLoader.loadBytes(for: source, preferredSize: 128) else {
            return neutral
        }
        let computed = await Task.detached(priority: .utility) {
            Self.compute(fromImageData: data)
        }.value
        remember(computed, for: source)
        return computed
    }

    @MainActor
    private static func remember(_ theme: ArtistThemeColors, for key: String) {
        if cache.count >= 96, let firstKey = cache.keys.first {
            cache.removeValue(forKey: firstKey)
        }
        cache[key] = theme
    }
#endif
}

/// Deterministic dark album page palette matching `shared/utils/album-tint.ts`
/// and `android/.../ui/AlbumTint.kt`, validated against `tests/fixtures/album-tint-contract.json`.
struct AlbumTintColors: Equatable, Hashable, Sendable {
    let background: String
    let surface: String
    let muted: String
    let edge: String

    var backgroundColor: Color { Color(openfyHex: background) }
    var surfaceColor: Color { Color(openfyHex: surface) }
    var mutedColor: Color { Color(openfyHex: muted) }
    var edgeColor: Color { Color(openfyHex: edge) }
}

/// Album tint and dominant-color extractor matching `AlbumTint.kt`.
enum AlbumTint {
    private static let baseRgb = (9, 9, 11)
    private static let whiteRgb = (255, 255, 255)
    private static let blackRgb = (0, 0, 0)
    private static let sampleSize = 64
    private static let maxLightness = 0.3
    private static let maxChroma = 0.125
    private static let mutedLift = (161, 161, 166)
    private static let minMutedContrast = 4.5

    static func compute(_ input: String?) -> AlbumTintColors {
        let rgb = parseHex(input)
        let background = pageColor(rgb)
        let surface = mix(background, whiteRgb, weight: 8)
        let lifted = (
            clampByte(background.0 + mutedLift.0),
            clampByte(background.1 + mutedLift.1),
            clampByte(background.2 + mutedLift.2)
        )
        var muted = lifted
        var weight = 10
        while contrast(muted, surface) < minMutedContrast && weight <= 100 {
            muted = mix(lifted, whiteRgb, weight: weight)
            weight += 10
        }
        return AlbumTintColors(
            background: hex(background),
            surface: hex(surface),
            muted: hex(muted),
            edge: hex(mix(background, blackRgb, weight: 28))
        )
    }

    /// Finds the dominant `#RRGGBB` in a centered square crop sampled at 64x64 into 4096 4-bit buckets.
    static func dominant(pixels: [UInt8], width: Int, height: Int, channels: Int) -> String? {
        guard width >= 1, height >= 1, (channels == 3 || channels == 4),
              pixels.count >= width * height * channels else {
            return nil
        }

        let side = Double(min(width, height))
        let left = (Double(width) - side) / 2.0
        let top = (Double(height) - side) / 2.0

        var counts = [Int](repeating: 0, count: 4096)
        var sumR = [Int64](repeating: 0, count: 4096)
        var sumG = [Int64](repeating: 0, count: 4096)
        var sumB = [Int64](repeating: 0, count: 4096)

        for y in 0..<sampleSize {
            let row = Int(floor(top + (Double(y) + 0.5) * side / Double(sampleSize))) * width
            for x in 0..<sampleSize {
                let col = Int(floor(left + (Double(x) + 0.5) * side / Double(sampleSize)))
                let index = (row + col) * channels
                if channels == 4 && pixels[index + 3] < 128 {
                    continue
                }
                let r = Int(pixels[index])
                let g = Int(pixels[index + 1])
                let b = Int(pixels[index + 2])
                let bucketIndex = (r >> 4) * 256 + (g >> 4) * 16 + (b >> 4)
                counts[bucketIndex] += 1
                sumR[bucketIndex] += Int64(r)
                sumG[bucketIndex] += Int64(g)
                sumB[bucketIndex] += Int64(b)
            }
        }

        var winnerIndex = -1
        var winnerCount = 0
        for index in 0..<4096 {
            let count = counts[index]
            if count > winnerCount {
                winnerCount = count
                winnerIndex = index
            }
        }

        guard winnerIndex >= 0, winnerCount > 0 else { return nil }
        let divisor = Double(winnerCount)
        return hex((
            roundChannel(Double(sumR[winnerIndex]) / divisor),
            roundChannel(Double(sumG[winnerIndex]) / divisor),
            roundChannel(Double(sumB[winnerIndex]) / divisor)
        ))
    }

    private static func roundChannel(_ value: Double) -> Int {
        Int(floor(value + 0.5))
    }

    private static func clampByte(_ value: Int) -> Int {
        min(255, max(0, value))
    }

    private static func hex(_ rgb: (Int, Int, Int)) -> String {
        String(format: "#%02X%02X%02X", rgb.0, rgb.1, rgb.2)
    }

    private static func mix(_ a: (Int, Int, Int), _ b: (Int, Int, Int), weight: Int) -> (Int, Int, Int) {
        let inv = 100 - weight
        return (
            roundChannel(Double(inv * a.0 + weight * b.0) / 100.0),
            roundChannel(Double(inv * a.1 + weight * b.1) / 100.0),
            roundChannel(Double(inv * a.2 + weight * b.2) / 100.0)
        )
    }

    private static func linear(_ byte: Int) -> Double {
        let s = Double(byte) / 255.0
        return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
    }

    private static func encode(_ value: Double) -> Int {
        let v = min(1.0, max(0.0, value))
        let gamma = v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1.0 / 2.4) - 0.055
        return roundChannel(255.0 * gamma)
    }

    private static func luminance(_ rgb: (Int, Int, Int)) -> Double {
        0.2126 * linear(rgb.0) + 0.7152 * linear(rgb.1) + 0.0722 * linear(rgb.2)
    }

    private static func contrast(_ a: (Int, Int, Int), _ b: (Int, Int, Int)) -> Double {
        let la = luminance(a)
        let lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private static func pageColor(_ rgb: (Int, Int, Int)) -> (Int, Int, Int) {
        let r = linear(rgb.0)
        let g = linear(rgb.1)
        let b = linear(rgb.2)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let L = 0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s
        var A = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s
        var B = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s
        let chroma = hypot(A, B)
        if chroma > maxChroma {
            A *= maxChroma / chroma
            B *= maxChroma / chroma
        }
        let l2 = min(L, maxLightness)
        let lBase = l2 + 0.3963377774 * A + 0.2158037573 * B
        let mBase = l2 - 0.1055613458 * A - 0.0638541728 * B
        let sBase = l2 - 0.0894841775 * A - 1.291485548 * B
        let lCube = lBase * lBase * lBase
        let mCube = mBase * mBase * mBase
        let sCube = sBase * sBase * sBase
        return (
            encode(4.0767416621 * lCube - 3.3077115913 * mCube + 0.2309699292 * sCube),
            encode(-1.2684380046 * lCube + 2.6097574011 * mCube - 0.3413193965 * sCube),
            encode(-0.0041960863 * lCube - 0.7034186147 * mCube + 1.707614701 * sCube)
        )
    }

    private static func parseHex(_ input: String?) -> (Int, Int, Int) {
        guard let input else { return baseRgb }
        var cleaned = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix("\u{FEFF}") {
            cleaned.removeFirst()
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        let scalars = Array(cleaned.unicodeScalars)
        guard scalars.count == 6 else { return baseRgb }
        for scalar in scalars {
            let v = scalar.value
            let valid = (v >= 48 && v <= 57) || (v >= 65 && v <= 70) || (v >= 97 && v <= 102)
            if !valid { return baseRgb }
        }
        guard let value = Int(cleaned, radix: 16) else { return baseRgb }
        return ((value >> 16) & 255, (value >> 8) & 255, value & 255)
    }

#if canImport(UIKit)
    @MainActor
    private static var dominantCache: [String: String] = [:]

    @MainActor
    static func cachedDominantHex(for source: String?) -> String? {
        guard let source, !source.isEmpty else { return nil }
        return dominantCache[source]
    }

    static func dominantHex(fromImageData data: Data) -> String? {
        guard let image = UIImage(data: data), let cgImage = image.cgImage else { return nil }
        return dominantHex(from: cgImage)
    }

    static func dominantHex(from cgImage: CGImage) -> String? {
        let width = min(128, max(1, cgImage.width))
        let height = min(128, max(1, cgImage.height))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Unpremultiply so bucket averages match non-premultiplied RGBA contracts.
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Int(pixels[offset + 3])
            if alpha > 0 && alpha < 255 {
                pixels[offset] = UInt8(min(255, Int(pixels[offset]) * 255 / alpha))
                pixels[offset + 1] = UInt8(min(255, Int(pixels[offset + 1]) * 255 / alpha))
                pixels[offset + 2] = UInt8(min(255, Int(pixels[offset + 2]) * 255 / alpha))
            }
        }
        return dominant(pixels: pixels, width: width, height: height, channels: 4)
    }

    @MainActor
    static func extractDominantHex(fromArtwork source: String?) async -> String? {
        guard let source, !source.isEmpty else { return nil }
        if let hit = dominantCache[source] {
            return hit
        }

        if let cachedImage = ArtworkImageCache.shared.image(forKey: source)?.cgImage
            ?? ArtworkUrls.sized(source, px: 128).flatMap({ ArtworkImageCache.shared.image(forKey: $0)?.cgImage }) {
            let hex = await Task.detached(priority: .utility) {
                Self.dominantHex(from: cachedImage)
            }.value
            if let hex {
                remember(hex, for: source)
            }
            return hex
        }

        guard let data = await DetailArtworkLoader.loadBytes(for: source, preferredSize: 128) else {
            return nil
        }
        let hex = await Task.detached(priority: .utility) {
            Self.dominantHex(fromImageData: data)
        }.value
        if let hex {
            remember(hex, for: source)
        }
        return hex
    }

    @MainActor
    private static func remember(_ hex: String, for key: String) {
        if dominantCache.count >= 96, let firstKey = dominantCache.keys.first {
            dominantCache.removeValue(forKey: firstKey)
        }
        dominantCache[key] = hex
    }
#endif
}

// MARK: - Artwork byte loader shared by ArtistTheme and AlbumTint

private enum DetailArtworkLoader {
    static func loadBytes(for source: String, preferredSize: Int) async -> Data? {
        if source.hasPrefix("https://") || source.hasPrefix("http://") {
            let sized = ArtworkUrls.sized(source, px: preferredSize) ?? source
            guard let url = URL(string: sized) else { return nil }
            guard let (data, response) = try? await URLSession.shared.data(from: url) else {
                return nil
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return nil
            }
            return data
        }

        let fileURL: URL? = {
            if source.hasPrefix("file://"), let url = URL(string: source) {
                return url
            }
            if source.hasPrefix("/") {
                return URL(fileURLWithPath: source)
            }
            return (try? LibraryDatabase.filesRoot())?.appendingPathComponent(source)
        }()
        guard let fileURL else { return nil }
        return await Task.detached(priority: .utility) {
            try? Data(contentsOf: fileURL)
        }.value
    }
}

// MARK: - Always-dark tinted OpenfyColors resolution

extension OpenfyColors {
    /// Resolves a guaranteed-dark palette for artist pages across all four visual styles.
    /// Clay retains its molded tinted frame; Classic, Glass, and Minimal adopt `ArtistThemeColors`
    /// with WCAG AA >= 4.5:1 foreground and accent-text contrast.
    func resolvedArtistTintedDark(_ artistTheme: ArtistThemeColors) -> OpenfyColors {
        let darkBase = OpenfyColors.resolve(
            style: style,
            mode: .dark,
            colorScheme: .dark,
            selection: style.supportsColor ? .custom(seed) : nil
        )

        if style == .clay {
            return darkBase.applyingClayTint(ClayTint.from(artistTheme.base))
        }

        let textHex = "#F4F4F5"
        let baseHex = artistTheme.base.uppercased()
        let surfaceHex = artistTheme.surface.uppercased()
        let mutedRaw = "#C6C6CE"
        let mutedOnBase = Palette.ensureContrast(mutedRaw, against: baseHex, target: 4.5)
        let mutedHex = Palette.ensureContrast(mutedOnBase, against: surfaceHex, target: 4.5)
        let accentHex = darkBase.rawHex["accent"] ?? "#1ED760"
        let accentTextHex = Palette.ensureContrast(accentHex, against: baseHex, target: 4.5)
        let lineHex = "#FFFFFF24"

        var updatedRaw = darkBase.rawHex
        updatedRaw["bg"] = baseHex
        updatedRaw["surface"] = surfaceHex
        updatedRaw["raised"] = surfaceHex
        updatedRaw["line"] = lineHex
        updatedRaw["text"] = textHex
        updatedRaw["textMuted"] = mutedHex
        updatedRaw["accentText"] = accentTextHex
        updatedRaw["artworkFallback"] = surfaceHex
        updatedRaw["tile"] = surfaceHex

        return OpenfyColors(
            bg: Color(openfyHex: baseHex),
            surface: Color(openfyHex: surfaceHex),
            raised: Color(openfyHex: surfaceHex),
            line: Color(openfyHex: lineHex),
            text: Color(openfyHex: textHex),
            textMuted: Color(openfyHex: mutedHex),
            accent: darkBase.accent,
            accentText: Color(openfyHex: accentTextHex),
            onAccent: darkBase.onAccent,
            focus: darkBase.focus,
            overlay: darkBase.overlay,
            scrim: darkBase.scrim,
            glass: Color(openfyHex: surfaceHex),
            glassSolid: Color(openfyHex: surfaceHex),
            glassBorder: darkBase.glassBorder,
            cardBorder: darkBase.cardBorder,
            glassShadow: darkBase.glassShadow,
            tile: Color(openfyHex: surfaceHex),
            accentSoft: darkBase.accentSoft,
            accentHover: darkBase.accentHover,
            accentPressed: darkBase.accentPressed,
            artworkFallback: Color(openfyHex: surfaceHex),
            frameEdge: Color(openfyHex: lineHex),
            favoritesTint: darkBase.favoritesTint,
            atmosphereGlow: darkBase.atmosphereGlow,
            danger: darkBase.danger,
            statusOffline: darkBase.statusOffline,
            style: style,
            isDark: true,
            isLiquid: darkBase.isLiquid,
            adjusted: darkBase.adjusted,
            seed: darkBase.seed,
            radii: darkBase.radii,
            clay: nil,
            rawHex: updatedRaw
        )
    }

    /// Resolves a guaranteed-dark palette for album pages across all four visual styles
    /// using the shared `AlbumTint` contract (and `ClayTint` for Clay).
    func resolvedAlbumTintedDark(dominantHex: String?) -> OpenfyColors {
        let darkBase = OpenfyColors.resolve(
            style: style,
            mode: .dark,
            colorScheme: .dark,
            selection: style.supportsColor ? .custom(seed) : nil
        )

        if style == .clay {
            return darkBase.applyingClayTint(ClayTint.from(dominantHex))
        }

        let tint = AlbumTint.compute(dominantHex)
        let textHex = "#F4F4F5"
        let mutedHex = Palette.ensureContrast(tint.muted, against: tint.surface, target: 4.5)
        let accentHex = darkBase.rawHex["accent"] ?? "#1ED760"
        let accentTextHex = Palette.ensureContrast(accentHex, against: tint.background, target: 4.5)
        let lineHex = "#FFFFFF24"

        var updatedRaw = darkBase.rawHex
        updatedRaw["bg"] = tint.background
        updatedRaw["surface"] = tint.surface
        updatedRaw["raised"] = tint.surface
        updatedRaw["line"] = lineHex
        updatedRaw["text"] = textHex
        updatedRaw["textMuted"] = mutedHex
        updatedRaw["accentText"] = accentTextHex
        updatedRaw["artworkFallback"] = tint.surface
        updatedRaw["tile"] = tint.surface

        return OpenfyColors(
            bg: tint.backgroundColor,
            surface: tint.surfaceColor,
            raised: tint.surfaceColor,
            line: Color(openfyHex: lineHex),
            text: Color(openfyHex: textHex),
            textMuted: Color(openfyHex: mutedHex),
            accent: darkBase.accent,
            accentText: Color(openfyHex: accentTextHex),
            onAccent: darkBase.onAccent,
            focus: darkBase.focus,
            overlay: darkBase.overlay,
            scrim: darkBase.scrim,
            glass: tint.surfaceColor,
            glassSolid: tint.surfaceColor,
            glassBorder: darkBase.glassBorder,
            cardBorder: darkBase.cardBorder,
            glassShadow: darkBase.glassShadow,
            tile: tint.surfaceColor,
            accentSoft: darkBase.accentSoft,
            accentHover: darkBase.accentHover,
            accentPressed: darkBase.accentPressed,
            artworkFallback: tint.surfaceColor,
            frameEdge: tint.edgeColor,
            favoritesTint: darkBase.favoritesTint,
            atmosphereGlow: darkBase.atmosphereGlow,
            danger: darkBase.danger,
            statusOffline: darkBase.statusOffline,
            style: style,
            isDark: true,
            isLiquid: darkBase.isLiquid,
            adjusted: darkBase.adjusted,
            seed: darkBase.seed,
            radii: darkBase.radii,
            clay: nil,
            rawHex: updatedRaw
        )
    }

    /// Resolves the canonical dark tint hex for Favorites under the active theme style and seed.
    var favoritesDarkTintHex: String? {
        let darkBase = OpenfyColors.resolve(
            style: style,
            mode: .dark,
            colorScheme: .dark,
            selection: style.supportsColor ? .custom(seed) : nil
        )
        return darkBase.rawHex["favoritesTint"] ?? darkBase.rawHex["accent"]
    }

    /// Resolves a guaranteed-dark tinted palette for Favorites across all four visual styles.
    func resolvedFavoritesTintedDark() -> OpenfyColors {
        resolvedTintedDark(tintHex: favoritesDarkTintHex)
    }
}

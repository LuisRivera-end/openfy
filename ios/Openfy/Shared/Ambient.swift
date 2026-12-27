import Foundation

/// CPU counterpart of shared/utils/ambient.ts. RGB values use the encoded sRGB scale.
enum Ambient {
    static let textureSize = 64
    static let lumaFloor = 0.04
    static let lumaCeiling = 0.74
    static let saturation = 1.4
    static let scrimMin = 0.08
    static let scrimMax = 0.4
    static let scrimPivot = 0.38
    static let scrimSlope = 0.8
    static let lyricsScrim = 0.18
    static let motionSpeed = 2.4
    static let fadeSeconds = 1.2

    static func luma(_ rgb: SIMD3<Double>) -> Double {
        0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z
    }

    static func grade(_ rgb: SIMD3<Double>) -> SIMD3<Double> {
        let value = luma(rgb)
        let lifted = lumaFloor + (lumaCeiling - lumaFloor) * value
        func adjust(_ channel: Double) -> Double {
            min(1, max(0, lifted + (channel - value) * saturation))
        }
        return SIMD3(adjust(rgb.x), adjust(rgb.y), adjust(rgb.z))
    }

    static func scrim(_ meanLuma: Double) -> Double {
        min(scrimMax, max(scrimMin, scrimMin + (meanLuma - scrimPivot) * scrimSlope))
    }

    static func fade(_ elapsed: Double) -> Double {
        let t = min(1, max(0, elapsed / fadeSeconds))
        return t * t * (3 - 2 * t)
    }

    static func meanLuma(_ rgba: [UInt8]) -> Double {
        let count = rgba.count / 4
        guard count > 0 else { return 0 }
        var sum = 0.0
        for i in stride(from: 0, to: count * 4, by: 4) {
            sum += luma(SIMD3(Double(rgba[i]), Double(rgba[i + 1]), Double(rgba[i + 2])) / 255)
        }
        return sum / Double(count)
    }

    static func paletteTexture(_ colors: [String], size: Int = textureSize) -> [UInt8] {
        func parse(_ index: Int) -> SIMD3<Double> {
            var hex = index < colors.count ? colors[index].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if hex.first == "#" { hex.removeFirst() }
            let value = (hex.count == 6 && hex.allSatisfy(\.isHexDigit) ? UInt32(hex, radix: 16) : nil) ?? 0x28483e
            return SIMD3(Double(value >> 16), Double((value >> 8) & 255), Double(value & 255))
        }
        let a = parse(0), b = parse(1), c = parse(2)
        guard size > 0 else { return [] }
        let span = Double(max(1, size - 1))
        var pixels = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let across = a + (b - a) * (Double(x) / span)
                let rgb = across + (c - across) * (Double(y) / span)
                for channel in 0..<3 {
                    pixels[(y * size + x) * 4 + channel] = UInt8(rgb[channel].rounded())
                }
            }
        }
        return pixels
    }
}

import AppKit
import ImageIO

/// The pictures of the people on screen. Everything here runs outside the main thread.
enum SocialImages {
    static func image(_ data: Data, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary)
    }

    /// 16 × 16 RGBA, what the shared palette of the profiles expects.
    static func samples(_ image: CGImage) -> [Int]? {
        var bytes = [UInt8](repeating: 0, count: 16 * 16 * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
            return true
        }
        return drawn ? bytes.map(Int.init) : nil
    }
}

/// A profile banner. Its frames stay compressed: sixty decoded ones would take more than a hundred megabytes.
struct SocialBanner: Equatable, @unchecked Sendable {
    let owner: String
    let id: String
    let fps: Double
    let still: Bool
    let frames: [Data]
    let first: CGImage
    var moves: Bool { frames.count > 1 }

    static func == (a: SocialBanner, b: SocialBanner) -> Bool {
        a.owner == b.owner && a.id == b.id && a.still == b.still && a.frames.count == b.frames.count && a.first === b.first
    }

    static func make(owner: String, id: String, parts: [String], fps: Double, still: Bool) -> SocialBanner? {
        guard parts.reduce(0, { $0 + $1.utf8.count }) <= 1_500_000 || parts.count == 1 else { return nil }
        let frames = parts.prefix(60).compactMap { Data(base64Encoded: $0) }
        guard let data = frames.first, let first = SocialImages.image(data, pixels: 1600) else { return nil }
        return SocialBanner(owner: owner, id: id, fps: min(max(fps.isFinite ? fps : 1, 1), 10), still: still, frames: frames, first: first)
    }
}

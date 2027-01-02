import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Twin of social/client/crop.ts. The preview and every encoded frame use this same rectangle.
struct FriendsCrop: Equatable, Sendable {
    static let maxZoom = 3.0
    var x = 50.0, y = 50.0, zoom = 1.0

    func place(_ size: CGSize, in view: CGSize) -> CGRect {
        let scale = max(view.width / size.width, view.height / size.height) * min(Self.maxZoom, max(1, zoom))
        let width = size.width * scale, height = size.height * scale
        return CGRect(x: (view.width - width) * min(100, max(0, x)) / 100, y: (view.height - height) * min(100, max(0, y)) / 100,
                      width: width, height: height)
    }

    /// Keeps the point under the pointer or between two fingers in the same place.
    func move(_ size: CGSize, in view: CGSize, zoom requested: Double, from: CGPoint, to target: CGPoint? = nil) -> FriendsCrop {
        let to = target ?? from, before = place(size, in: view)
        let next = min(Self.maxZoom, max(1, requested)), ratio = next / zoom
        func position(_ space: Double, _ offset: Double) -> Double { space < 1e-6 ? 50 : min(100, max(0, -offset * 100 / space)) }
        return FriendsCrop(x: position(before.width * ratio - view.width, to.x - (from.x - before.minX) * ratio),
                           y: position(before.height * ratio - view.height, to.y - (from.y - before.minY) * ratio), zoom: next)
    }
}

/// The raw value is one of the reasons that the shared form knows how to explain.
enum FriendsMediaError: String, Error { case format, open, large, detail, hidden }

/// Opens a chosen picture, GIF or clip and encodes it with the limits of social/client/media.ts, on the iPhone and on the Mac.
final class FriendsMedia: @unchecked Sendable {
    struct Encoded: Sendable { let parts: [String], poster: String?, fps: Int }

    static let photos: [UTType] = [.jpeg, .png, .webP, .gif, .heic, .heif] + [UTType("public.avif")].compactMap { $0 }
    static let videos: [UTType] = [.mpeg4Movie, .quickTimeMovie]

    let banner: Bool, animated: Bool, size: CGSize, still: CGImage, seconds: Double
    /// When each picture of a GIF ends.
    private let ends: [Double]
    private let gif: CGImageSource?
    private let video: AVAssetImageGenerator?
    private let temporary: URL?

    private init(banner: Bool, size: CGSize, still: CGImage, seconds: Double = 1, ends: [Double] = [], gif: CGImageSource? = nil,
                 video: AVAssetImageGenerator? = nil, temporary: URL?) {
        self.banner = banner; self.size = size; self.still = still; self.seconds = seconds; self.ends = ends
        self.gif = gif; self.video = video; self.temporary = temporary
        animated = gif != nil || video != nil
    }

    deinit { if let temporary { try? FileManager.default.removeItem(at: temporary) } }

    /// `temporary` files belong to this object, which deletes them at the end.
    static func open(_ url: URL, banner: Bool, temporary: Bool = false) async throws -> FriendsMedia {
        do { return try await load(url, banner: banner, temporary: temporary ? url : nil) } catch {
            if temporary { try? FileManager.default.removeItem(at: url) }
            throw error as? FriendsMediaError ?? .open
        }
    }

    private static func load(_ url: URL, banner: Bool, temporary: URL?) async throws -> FriendsMedia {
        let values = try url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey])
        guard let type = values.contentType, let bytes = values.fileSize, bytes <= 65_000_000 else { throw FriendsMediaError.format }
        if banner, videos.contains(where: type.conforms) { return try await movie(url, temporary) }
        guard photos.contains(where: type.conforms) else { throw FriendsMediaError.format }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let wide = (info[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let tall = (info[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, wide >= 1, tall >= 1 else { throw FriendsMediaError.open }
        let count = type.conforms(to: .gif) ? CGImageSourceGetCount(source) : 1
        let pixels = wide * tall
        guard pixels <= 50e6, !type.conforms(to: .gif) || pixels <= 12e6 && count <= 300 && pixels * Double(count) <= 160e6 else {
            throw FriendsMediaError.large
        }
        // The orientation of the photo is already applied here.
        guard let still = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 4096,
        ] as CFDictionary) else { throw FriendsMediaError.open }
        let size = CGSize(width: still.width, height: still.height)
        guard count > 1 else { return FriendsMedia(banner: banner, size: size, still: still, temporary: temporary) }
        var ends: [Double] = []
        for index in 0..<count {
            let all = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let frame = all?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (frame?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue ?? 0
            ends.append((ends.last ?? 0) + (delay < 0.02 ? 0.1 : delay))
        }
        return FriendsMedia(banner: banner, size: size, still: still, seconds: min(6, ends.last ?? 1), ends: ends, gif: source, temporary: temporary)
    }

    private static func movie(_ url: URL, _ temporary: URL?) async throws -> FriendsMedia {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw FriendsMediaError.open }
        let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
        let box = CGRect(origin: .zero, size: natural).applying(transform)
        guard box.width >= 1, box.height >= 1 else { throw FriendsMediaError.open }
        guard box.width * box.height <= 50e6 else { throw FriendsMediaError.large }
        let length = try await asset.load(.duration).seconds
        guard length.isFinite, length > 0 else { throw FriendsMediaError.open }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1920, height: 1920)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let still = try await generator.image(at: .zero).image
        return FriendsMedia(banner: true, size: box.size, still: still, seconds: min(6, max(0.1, length)), video: generator, temporary: temporary)
    }

    func frame(_ at: Double) async throws -> CGImage {
        if let gif {
            let index = ends.firstIndex { at < $0 - 1e-6 } ?? ends.count - 1
            guard let image = CGImageSourceCreateImageAtIndex(gif, index, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
                throw FriendsMediaError.open
            }
            return image
        }
        guard let video, at > 0 else { return still }
        return try await video.image(at: CMTime(seconds: at, preferredTimescale: 600)).image
    }

    /// Stops with `hidden` when the app is no longer in front.
    func encode(_ crop: FriendsCrop, visible: @escaping @MainActor @Sendable () -> Bool) async throws -> Encoded {
        do {
            let moving = banner && animated, fps = moving ? 10 : 1
            let count = moving ? max(1, Int((seconds * Double(fps)).rounded(.up))) : 1
            var parts: [String] = [], poster: String?
            for index in 0..<count {
                if moving, await !visible() { throw FriendsMediaError.hidden }
                let source = moving ? try await frame(Double(index) / Double(fps)) : still
                if index == 0, banner { poster = try jpeg(source, crop, width: 600, budget: 79_000) }
                parts.append(try jpeg(source, crop, width: moving ? 480 : banner ? 1200 : 256,
                                      budget: banner ? min(160_000, 895_000 / count) : 34_000))
            }
            return Encoded(parts: parts, poster: poster, fps: fps)
        } catch { throw error as? FriendsMediaError ?? .open }
    }

    private func jpeg(_ source: CGImage, _ crop: FriendsCrop, width: Int, budget: Int) throws -> String {
        let height = banner ? Int((Double(width) / 3).rounded()) : width
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw FriendsMediaError.open }
        let box = crop.place(size, in: CGSize(width: width, height: height))
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        // Core Graphics counts from the bottom.
        context.draw(source, in: CGRect(x: box.minX, y: CGFloat(height) - box.maxY, width: box.width, height: box.height))
        guard let image = context.makeImage() else { throw FriendsMediaError.open }
        for quality in [0.86, 0.70, 0.56, 0.42, 0.32, 0.22] {
            let data = NSMutableData()
            guard let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw FriendsMediaError.open }
            CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(target) else { throw FriendsMediaError.open }
            if data.length <= budget { return (data as Data).base64EncodedString() }
        }
        throw FriendsMediaError.detail
    }
}

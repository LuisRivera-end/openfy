import SwiftUI
import ImageIO
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
typealias PlatformColor = NSColor
typealias PlatformFont = NSFont

extension NSImage {
    convenience init(cgImage image: CGImage) {
        self.init(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    var cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }

    func jpegData(compressionQuality: CGFloat) -> Data? {
        cgImage.flatMap { PlatformArtwork.jpeg($0, quality: compressionQuality) }
    }
}
#else
import UIKit
typealias PlatformImage = UIImage
typealias PlatformColor = UIColor
typealias PlatformFont = UIFont
#endif

extension Image {
    init(platformImage: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: platformImage)
        #else
        self.init(uiImage: platformImage)
        #endif
    }
}

enum PlatformArtwork {
    // Resolve relative references without creating the data directory during view updates.
    static let root = URL.applicationSupportDirectory.appendingPathComponent("Openfy", isDirectory: true)

    static func jpeg(_ image: CGImage, side: Int? = nil, quality: CGFloat) -> Data? {
        let output: CGImage
        if let side {
            guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            guard let resized = context.makeImage() else { return nil }
            output = resized
        } else {
            output = image
        }
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(writer, output, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(writer) ? data as Data : nil
    }
}

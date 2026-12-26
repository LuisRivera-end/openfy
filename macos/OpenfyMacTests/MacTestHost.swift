import AppKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers

@MainActor
enum MacTestHost {
    static func show(_ view: NSView, size: CGSize = CGSize(width: 1180, height: 760)) -> NSWindow {
        let bounds = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: bounds, styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = bounds
        window.makeKeyAndOrderFront(nil)
        view.layoutSubtreeIfNeeded()
        return window
    }

    static func close(_ window: NSWindow) {
        window.contentView = nil
        window.close()
    }

    nonisolated static func png(_ size: CGSize) -> Data {
        let data = NSMutableData()
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return Data() }
        context.setFillColor(red: 0.2, green: 0.35, blue: 0.52, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        guard let image = context.makeImage(),
              let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return Data() }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : Data()
    }
}

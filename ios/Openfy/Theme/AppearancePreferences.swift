import CoreText
import Foundation
import SwiftUI
#if os(macOS)
import AppKit
import ImageIO
import UniformTypeIdentifiers
#else
import UIKit
#endif

enum AppearancePreferences {
    enum FontChoice: String, CaseIterable, Sendable {
        case openfy, system, condensed, serif, mono, typewriter, casual, script, smallcaps
    }

    static func locale(_ value: String, system: Locale) -> Locale {
        switch value {
        case "es-MX", "en-US": return Locale(identifier: value)
        default: return system
        }
    }

    // UIKit and controls with String parameters do not resolve SwiftUI environment keys.
    private static let languageBundles: [String: Bundle] = Bundle.main.localizations.reduce(into: [:]) { found, name in
        found[name] = Bundle.main.url(forResource: name, withExtension: "lproj").flatMap { Bundle(url: $0) }
    }

    static func localized(_ key: String, locale: Locale) -> String {
        let bundle = locale.language.languageCode.flatMap { languageBundles[$0.identifier] } ?? .main
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    static func iconName(_ value: String, isClassicTheme: Bool) -> String? {
        switch value {
        case "lilac": return "OpenfyLilac"
        case "auto": return isClassicTheme ? nil : "OpenfyLilac"
        default: return nil
        }
    }

    #if os(macOS)
    static let customLogoPathKey = "openfy.logo.customPath"

    /// Resolves the macOS runtime Dock icon image for the selected logo variant (`auto`, `classic`, `lilac`, `custom`).
    /// On macOS the alternate app icon applies while Openfy is running (`NSApp.applicationIconImage`).
    @MainActor
    static func macLogoImage(
        logo: String,
        customPath: String,
        colors: OpenfyColors,
        themeStore: ThemeStore,
        colorScheme: ColorScheme
    ) -> NSImage? {
        if logo == "custom", !customPath.isEmpty,
           let data = try? Data(contentsOf: URL(fileURLWithPath: customPath)),
           let cg = roundedMacIconCGImage(from: data, pixels: 512) {
            return NSImage(cgImage: cg, size: NSSize(width: 512, height: 512))
        }
        let pair = macLogoPalette(logo: logo, colors: colors, themeStore: themeStore, colorScheme: colorScheme)
        guard let cg = renderMacDiscCGImage(background: pair.bg.cgColor, accent: pair.accent.cgColor, pixels: 512) else {
            return nil
        }
        return NSImage(cgImage: cg, size: NSSize(width: 512, height: 512))
    }

    @MainActor private static var pendingMacIconTask: Task<Void, Never>?
    @MainActor private static var lastAppliedMacDiscKey: MacDiscColorKey?

    private struct MacDiscColorKey: Equatable, Sendable {
        let bgR: CGFloat
        let bgG: CGFloat
        let bgB: CGFloat
        let bgA: CGFloat
        let acR: CGFloat
        let acG: CGFloat
        let acB: CGFloat
        let acA: CGFloat

        init(bg: NSColor, accent: NSColor) {
            let b = AppearancePreferences.srgbComponents(of: bg)
            let a = AppearancePreferences.srgbComponents(of: accent)
            self.bgR = b.0
            self.bgG = b.1
            self.bgB = b.2
            self.bgA = b.3
            self.acR = a.0
            self.acG = a.1
            self.acB = a.2
            self.acA = a.3
        }

        nonisolated var bgCGColor: CGColor {
            CGColor(srgbRed: bgR, green: bgG, blue: bgB, alpha: bgA)
        }

        nonisolated var accentCGColor: CGColor {
            CGColor(srgbRed: acR, green: acG, blue: acB, alpha: acA)
        }
    }

    private static func srgbComponents(of color: NSColor) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
        if let rgb = color.usingColorSpace(.sRGB) {
            return (rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent)
        }
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
           let cg = color.cgColor.converted(to: space, intent: .defaultIntent, options: nil),
           let comps = cg.components, comps.count >= 3 {
            return (comps[0], comps[1], comps[2], comps.count >= 4 ? comps[3] : 1)
        }
        return (0, 0, 0, 1)
    }

    @MainActor
    static func applyMacAppIcon(
        logo: String,
        customPath: String,
        colors: OpenfyColors,
        themeStore: ThemeStore,
        colorScheme: ColorScheme
    ) {
        guard !ScreenshotFixtures.active,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              NSClassFromString("XCTestCase") == nil else { return }

        if logo == "custom", !customPath.isEmpty {
            pendingMacIconTask?.cancel()
            lastAppliedMacDiscKey = nil
            let path = customPath
            pendingMacIconTask = Task { @MainActor in
                let cg = await Task.detached(priority: .utility) { () -> CGImage? in
                    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
                    return AppearancePreferences.roundedMacIconCGImage(from: data, pixels: 512)
                }.value
                guard !Task.isCancelled, let cg else { return }
                NSApp.applicationIconImage = NSImage(cgImage: cg, size: NSSize(width: 512, height: 512))
            }
            return
        }

        let pair = macLogoPalette(logo: logo, colors: colors, themeStore: themeStore, colorScheme: colorScheme)
        let key = MacDiscColorKey(bg: pair.bg, accent: pair.accent)
        // Going back to the icon on screen also discards the one being drawn.
        pendingMacIconTask?.cancel()
        guard lastAppliedMacDiscKey != key else { return }
        pendingMacIconTask = Task { @MainActor in
            let cg = await Task.detached(priority: .utility) {
                AppearancePreferences.renderMacDiscCGImage(background: key.bgCGColor, accent: key.accentCGColor, pixels: 512)
            }.value
            guard !Task.isCancelled, let cg else { return }
            lastAppliedMacDiscKey = key
            NSApp.applicationIconImage = NSImage(cgImage: cg, size: NSSize(width: 512, height: 512))
        }
    }

    @MainActor
    static func macLogoPalette(
        logo: String,
        colors: OpenfyColors,
        themeStore: ThemeStore,
        colorScheme: ColorScheme
    ) -> (bg: NSColor, accent: NSColor) {
        switch logo {
        case "classic":
            return (NSColor(OpenfyColors.classicDark.bg), NSColor(OpenfyColors.classicDark.accent))
        case "lilac", "color":
            let targetStyle: ThemeStyle = themeStore.style == .classic ? .glass : themeStore.style
            let palette = OpenfyColors.resolve(
                style: targetStyle,
                mode: themeStore.mode,
                colorScheme: colorScheme,
                selection: themeStore.selection(for: targetStyle)
            )
            return (NSColor(palette.isDark ? palette.bg : palette.tile), NSColor(palette.accent))
        default:
            if colors.style == .classic {
                return (NSColor(OpenfyColors.classicDark.bg), NSColor(OpenfyColors.classicDark.accent))
            }
            return (NSColor(colors.isDark ? colors.bg : colors.tile), NSColor(colors.accent))
        }
    }

    /// Copies a user-selected logo image to Application Support off the main thread as a bounded PNG.
    nonisolated static func importCustomLogo(from sourceURL: URL, root: URL? = nil) throws -> String {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: sourceURL)
        guard !data.isEmpty, data.count <= 20 * 1024 * 1024,
              let cg = roundedMacIconCGImage(from: data, pixels: 512),
              let png = encodePNG(cg) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let baseRoot = try root ?? LibraryDatabase.filesRoot()
        let directory = baseRoot.appendingPathComponent("branding", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appendingPathComponent("custom-logo.png")
        try png.write(to: target, options: .atomic)
        return target.path
    }

    /// Renders the official Openfy disc geometry (`public/icons/openfy.svg`) into a thread-safe CGImage squircle.
    nonisolated static func renderMacDiscCGImage(background: CGColor, accent: CGColor, pixels: Int) -> CGImage? {
        let size = CGFloat(pixels)
        guard let ctx = CGContext(
            data: nil,
            width: pixels,
            height: pixels,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let inset = size * 0.08
        let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
        let clip = CGPath(roundedRect: rect, cornerWidth: rect.width * 0.225, cornerHeight: rect.height * 0.225, transform: nil)
        ctx.addPath(clip)
        ctx.clip()

        ctx.setFillColor(background)
        ctx.fill(rect)

        let s = rect.width / 512.0
        let cx = rect.midX
        let cy = rect.midY

        let outerR = 155.0 * s
        ctx.setFillColor(accent)
        ctx.fillEllipse(in: CGRect(x: cx - outerR, y: cy - outerR, width: outerR * 2, height: outerR * 2))

        let grooveR = 91.0 * s
        ctx.setStrokeColor(background)
        ctx.setLineWidth(18.0 * s)
        ctx.strokeEllipse(in: CGRect(x: cx - grooveR, y: cy - grooveR, width: grooveR * 2, height: grooveR * 2))

        let holeR = 29.0 * s
        ctx.setFillColor(background)
        ctx.fillEllipse(in: CGRect(x: cx - holeR, y: cy - holeR, width: holeR * 2, height: holeR * 2))

        // CoreGraphics Y increases upward; invert the SVG Y axis relative to the disc center.
        let stemX = cx + (304.0 - 256.0) * s
        let stemTop = cy + (256.0 - 161.0) * s
        let stemBottom = stemTop - 111.0 * s
        ctx.setStrokeColor(accent)
        ctx.setLineWidth(33.0 * s)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: stemX, y: stemTop))
        ctx.addLine(to: CGPoint(x: stemX, y: stemBottom))
        ctx.strokePath()
        return ctx.makeImage()
    }

    private nonisolated static func roundedMacIconCGImage(from data: Data, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: pixels,
              ] as CFDictionary) else { return nil }
        let size = CGFloat(pixels)
        guard let ctx = CGContext(
            data: nil,
            width: pixels,
            height: pixels,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let inset = size * 0.08
        let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
        let clip = CGPath(roundedRect: rect, cornerWidth: rect.width * 0.225, cornerHeight: rect.height * 0.225, transform: nil)
        ctx.addPath(clip)
        ctx.clip()
        ctx.interpolationQuality = .high
        // Fill the square without stretching images that are not square.
        let scale = max(rect.width / CGFloat(thumbnail.width), rect.height / CGFloat(thumbnail.height))
        let drawn = CGSize(width: CGFloat(thumbnail.width) * scale, height: CGFloat(thumbnail.height) * scale)
        ctx.draw(thumbnail, in: CGRect(x: rect.midX - drawn.width / 2, y: rect.midY - drawn.height / 2,
                                       width: drawn.width, height: drawn.height))
        return ctx.makeImage()
    }

    private nonisolated static func encodePNG(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
    #endif

    private static let fontCache = PlatformFontCache()

    /// The caller owns scaling, so UIKit, SwiftUI and the kinetic lyrics measurer
    /// can all use the same face without scaling twice.
    static func uiFont(_ choice: FontChoice, size: CGFloat, weight: OpenfyFontWeight) -> PlatformFont {
        let key = PlatformFontCache.Key(choice: choice, size: size, weight: weight)
        if let cached = fontCache.font(for: key) {
            return cached
        }
        let resolved: PlatformFont
        #if os(macOS)
        let bold = weight == .bold || weight == .semibold
        switch choice {
        case .openfy:
            resolved = NSFont(name: weight.postScriptName, size: size)
                ?? NSFont.systemFont(ofSize: size, weight: weight.uiKitWeight)
        case .system:
            resolved = NSFont.systemFont(ofSize: size, weight: weight.uiKitWeight)
        case .mono:
            resolved = .monospacedSystemFont(ofSize: size, weight: weight.uiKitWeight)
        case .condensed:
            resolved = .systemFont(ofSize: size, weight: weight.uiKitWeight, width: .condensed)
        case .serif:
            let base = NSFont.systemFont(ofSize: size, weight: weight.uiKitWeight)
            resolved = base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        case .smallcaps:
            let base = NSFont.systemFont(ofSize: size, weight: weight.uiKitWeight)
            let features = [[kCTFontFeatureTypeIdentifierKey: kLowerCaseType,
                             kCTFontFeatureSelectorIdentifierKey: kLowerCaseSmallCapsSelector]]
            resolved = NSFont(descriptor: base.fontDescriptor.addingAttributes([.featureSettings: features]), size: size) ?? base
        case .typewriter:
            resolved = NSFont(name: bold ? "Courier-Bold" : "Courier", size: size)
                ?? NSFont.systemFont(ofSize: size, weight: weight.uiKitWeight)
        case .casual:
            resolved = NSFont(name: bold ? "Chalkboard-Bold" : "Chalkboard", size: size)
                ?? NSFont.systemFont(ofSize: size, weight: weight.uiKitWeight)
        case .script:
            resolved = NSFont(name: bold ? "SnellRoundhand-Bold" : "SnellRoundhand", size: size)
                ?? NSFont.systemFont(ofSize: size, weight: weight.uiKitWeight)
        }
        #else
        switch choice {
        case .openfy:
            resolved = OpenfyType.uiFont(weight: weight, size: size, scaled: false)
        case .system:
            resolved = UIFont.systemFont(ofSize: size, weight: weight.uiKitWeight)
        case .mono:
            resolved = .monospacedSystemFont(ofSize: size, weight: weight.uiKitWeight)
        case .condensed:
            resolved = .systemFont(ofSize: size, weight: weight.uiKitWeight, width: .condensed)
        case .serif:
            let base = UIFont.systemFont(ofSize: size, weight: weight.uiKitWeight)
            if let serif = base.fontDescriptor.withDesign(.serif) {
                resolved = UIFont(descriptor: serif, size: size)
            } else {
                resolved = base
            }
        case .smallcaps:
            let base = UIFont.systemFont(ofSize: size, weight: weight.uiKitWeight)
            let features: [[UIFontDescriptor.FeatureKey: Int]] = [
                [.type: kLowerCaseType, .selector: kLowerCaseSmallCapsSelector]
            ]
            resolved = UIFont(descriptor: base.fontDescriptor.addingAttributes([.featureSettings: features]), size: size)
        case .typewriter, .casual, .script:
            let names: [String]
            switch choice {
            case .typewriter: names = ["CourierNewPSMT", "CourierNewPS-BoldMT"]
            case .casual: names = ["ChalkboardSE-Regular", "ChalkboardSE-Bold"]
            default: names = ["SnellRoundhand", "SnellRoundhand-Bold"]
            }
            let bold = weight == .bold || weight == .semibold
            resolved = UIFont(name: names[bold ? 1 : 0], size: size)
                ?? UIFont(name: names[0], size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight.uiKitWeight)
        }
        #endif
        fontCache.store(resolved, for: key)
        return resolved
    }
}

private final class PlatformFontCache: @unchecked Sendable {
    struct Key: Hashable {
        let choice: AppearancePreferences.FontChoice
        let size: CGFloat
        let weight: OpenfyFontWeight
    }

    private let lock = NSLock()
    private var entries: [Key: PlatformFont] = [:]
    private let maxEntries = 96

    func font(for key: Key) -> PlatformFont? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key]
    }

    func store(_ font: PlatformFont, for key: Key) {
        lock.lock()
        defer { lock.unlock() }
        if entries.count >= maxEntries {
            entries.removeAll(keepingCapacity: true)
        }
        entries[key] = font
    }
}

private struct OpenfyFontChoiceKey: EnvironmentKey {
    static let defaultValue: AppearancePreferences.FontChoice = .openfy
}

extension EnvironmentValues {
    var openfyFontChoice: AppearancePreferences.FontChoice {
        get { self[OpenfyFontChoiceKey.self] }
        set { self[OpenfyFontChoiceKey.self] = newValue }
    }
}

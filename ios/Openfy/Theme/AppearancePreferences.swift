import CoreText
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
        if let image = macLogoImage(
            logo: logo,
            customPath: customPath,
            colors: colors,
            themeStore: themeStore,
            colorScheme: colorScheme
        ) {
            NSApp.applicationIconImage = image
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

    /// The caller owns scaling, so UIKit, SwiftUI and the kinetic lyrics measurer
    /// can all use the same face without scaling twice.
    static func uiFont(_ choice: FontChoice, size: CGFloat, weight: OpenfyFontWeight) -> PlatformFont {
        #if os(macOS)
        let base = NSFont.systemFont(ofSize: size, weight: weight.uiKitWeight)
        let bold = weight == .bold || weight == .semibold
        switch choice {
        case .openfy: return NSFont(name: weight.postScriptName, size: size) ?? base
        case .system: return base
        case .mono: return .monospacedSystemFont(ofSize: size, weight: weight.uiKitWeight)
        case .condensed: return .systemFont(ofSize: size, weight: weight.uiKitWeight, width: .condensed)
        case .serif:
            return base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        case .smallcaps:
            let features = [[kCTFontFeatureTypeIdentifierKey: kLowerCaseType,
                             kCTFontFeatureSelectorIdentifierKey: kLowerCaseSmallCapsSelector]]
            return NSFont(descriptor: base.fontDescriptor.addingAttributes([.featureSettings: features]), size: size) ?? base
        case .typewriter: return NSFont(name: bold ? "Courier-Bold" : "Courier", size: size) ?? base
        case .casual: return NSFont(name: bold ? "Chalkboard-Bold" : "Chalkboard", size: size) ?? base
        case .script: return NSFont(name: bold ? "SnellRoundhand-Bold" : "SnellRoundhand", size: size) ?? base
        }
        #else
        let base = UIFont.systemFont(ofSize: size, weight: weight.uiKitWeight)
        switch choice {
        case .openfy:
            return OpenfyType.uiFont(weight: weight, size: size, scaled: false)
        case .system:
            return base
        case .mono:
            return .monospacedSystemFont(ofSize: size, weight: weight.uiKitWeight)
        case .condensed:
            return .systemFont(ofSize: size, weight: weight.uiKitWeight, width: .condensed)
        case .serif:
            guard let serif = base.fontDescriptor.withDesign(.serif) else { return base }
            return UIFont(descriptor: serif, size: size)
        case .smallcaps:
            let features: [[UIFontDescriptor.FeatureKey: Int]] = [
                [.type: kLowerCaseType, .selector: kLowerCaseSmallCapsSelector]
            ]
            return UIFont(descriptor: base.fontDescriptor.addingAttributes([.featureSettings: features]), size: size)
        case .typewriter, .casual, .script:
            let names: [String]
            switch choice {
            case .typewriter: names = ["CourierNewPSMT", "CourierNewPS-BoldMT"]
            case .casual: names = ["ChalkboardSE-Regular", "ChalkboardSE-Bold"]
            default: names = ["SnellRoundhand", "SnellRoundhand-Bold"]
            }
            let bold = weight == .bold || weight == .semibold
            return UIFont(name: names[bold ? 1 : 0], size: size) ?? UIFont(name: names[0], size: size) ?? base
        }
        #endif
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

import CoreText
import SwiftUI
#if os(macOS)
import AppKit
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
    static func localized(_ key: String, locale: Locale) -> String {
        let language = locale.language.languageCode?.identifier
        let bundle = language.flatMap { Bundle.main.url(forResource: $0, withExtension: "lproj") }
            .flatMap { Bundle(url: $0) } ?? .main
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    static func iconName(_ value: String, isClassicTheme: Bool) -> String? {
        switch value {
        case "lilac": return "OpenfyLilac"
        case "auto": return isClassicTheme ? nil : "OpenfyLilac"
        default: return nil
        }
    }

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

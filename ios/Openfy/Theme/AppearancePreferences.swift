import SwiftUI
import UIKit

enum AppearancePreferences {
    enum FontChoice: String {
        case openfy, system, condensed, serif, mono, typewriter, casual, script, smallcaps
    }

    static func locale(_ value: String, system: Locale) -> Locale {
        switch value {
        case "es-MX", "en-US": return Locale(identifier: value)
        default: return system
        }
    }

    static func iconName(_ value: String, isClassicTheme: Bool) -> String? {
        switch value {
        case "lilac": return "OpenfyLilac"
        case "auto": return isClassicTheme ? nil : "OpenfyLilac"
        default: return nil
        }
    }

    static func font(_ choice: FontChoice, role: OpenfyTextRole, style: ThemeStyle) -> Font {
        let size = role.pointSize(for: style)
        let weight = role.weight(for: style)
        let textStyle = role.relativeTextStyle
        switch choice {
        case .openfy:
            return OpenfyType.font(role, style: style)
        case .system:
            return .system(textStyle, design: .default, weight: weight.swiftUIWeight)
        case .serif:
            return .system(textStyle, design: .serif, weight: weight.swiftUIWeight)
        case .mono:
            return .system(textStyle, design: .monospaced, weight: weight.swiftUIWeight)
        case .condensed:
            return .system(textStyle, design: .default, weight: weight.swiftUIWeight).width(.condensed)
        case .smallcaps:
            return Font.system(textStyle, design: .default, weight: weight.swiftUIWeight).smallCaps()
        case .typewriter, .casual, .script:
            let name: String
            switch choice {
            case .typewriter: name = "CourierNewPSMT"
            case .casual: name = "ChalkboardSE-Regular"
            default: name = "SnellRoundhand"
            }
            guard UIFont(name: name, size: size) != nil else {
                return .system(textStyle, design: .default, weight: weight.swiftUIWeight)
            }
            return .custom(name, size: size, relativeTo: textStyle).weight(weight.swiftUIWeight)
        }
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

import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import XCTest
@testable import Openfy

final class AppearancePreferencesTests: XCTestCase {
    @MainActor
    func testEveryChoiceResolvesForRowsAndKineticWordMeasurement() {
        let system = AppearancePreferences.uiFont(.system, size: 23, weight: .bold)
        for choice in AppearancePreferences.FontChoice.allCases {
            let font = AppearancePreferences.uiFont(choice, size: 23, weight: .bold)
            XCTAssertEqual(font.pointSize, 23, accuracy: 0.01)
            if choice != .system {
                XCTAssertNotEqual(font.fontDescriptor, system.fontDescriptor, choice.rawValue)
            }
            if choice != .openfy {
                let measured = ScenesTypography.uiFont(size: 23, choice: choice)
                XCTAssertEqual(measured.fontDescriptor, font.fontDescriptor, choice.rawValue)
            }
        }
    }

    @MainActor
    func testFontEnvironmentAffectsHeadersRowsAndRolesWithDynamicType() {
        func size(_ choice: AppearancePreferences.FontChoice, _ type: DynamicTypeSize) -> CGSize {
            let sample = VStack {
                Text("iiiiiiiiiiii").appFont(.largeTitle.weight(.bold))
                Text("iiiiiiiiiiii").appFont(.rowTitle)
                Text("iiiiiiiiiiii").openfyFont(.bodyLarge)
            }
            .fixedSize()
            .environment(\.openfyFontChoice, choice)
            .environment(\.dynamicTypeSize, type)
            #if os(macOS)
            return NSHostingView(rootView: sample).fittingSize
            #else
            return UIHostingController(rootView: sample).sizeThatFits(in: CGSize(width: 1024, height: 1024))
            #endif
        }
        let regular = size(.system, .large)
        let mono = size(.mono, .large)
        XCTAssertGreaterThan(mono.width, regular.width)
        #if !os(macOS)
        // macOS has no Dynamic Type; the environment value leaves the size unchanged there.
        XCTAssertGreaterThan(size(.mono, .accessibility1).height, mono.height)
        #endif
    }

    func testLanguageUsesSelectedLocaleOrSystemFallback() {
        let system = Locale(identifier: "fr-FR")
        XCTAssertEqual(AppearancePreferences.locale("system", system: system), system)
        XCTAssertEqual(AppearancePreferences.locale("unknown", system: system), system)
        XCTAssertEqual(AppearancePreferences.locale("es-MX", system: system).language.languageCode?.identifier, "es")
        XCTAssertEqual(AppearancePreferences.locale("en-US", system: system).language.languageCode?.identifier, "en")
    }

    func testIconSelection() {
        XCTAssertNil(AppearancePreferences.iconName("classic", isClassicTheme: false))
        XCTAssertNil(AppearancePreferences.iconName("auto", isClassicTheme: true))
        XCTAssertEqual(AppearancePreferences.iconName("auto", isClassicTheme: false), "OpenfyLilac")
        XCTAssertEqual(AppearancePreferences.iconName("lilac", isClassicTheme: true), "OpenfyLilac")
        XCTAssertNil(AppearancePreferences.iconName("unknown", isClassicTheme: false))
    }

    func testFontChoicesMatchPersistedValues() {
        for value in ["openfy", "system", "condensed", "serif", "mono", "typewriter", "casual", "script", "smallcaps"] {
            XCTAssertNotNil(AppearancePreferences.FontChoice(rawValue: value))
        }
        XCTAssertNil(AppearancePreferences.FontChoice(rawValue: "unknown"))
    }
}

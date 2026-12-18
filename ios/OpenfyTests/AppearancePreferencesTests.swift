import XCTest
@testable import Openfy

final class AppearancePreferencesTests: XCTestCase {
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

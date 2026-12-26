import SwiftUI
import XCTest
#if os(macOS)
import AppKit
#endif
@testable import Openfy

final class ThemeStoreTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "app.openfy.ios.tests.theme.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    func testMatchesSharedThemeMigrationContractForIOS() throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "theme-migration-contract", withExtension: "json", subdirectory: "fixtures")
        )
        let data = try Data(contentsOf: url)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any])

        // 1. Themes: iOS intentionally follows the `web` column of `theme-migration-contract.json`
        //    (the same rule Windows uses). Unlike Android, iOS only ships the 4 cross-platform
        //    styles (`classic`, `glass`, `clay`, `minimal`) and does not implement Android's
        //    `material` (Monet) theme, so `material` and `lilac-material` must migrate to `nil`
        //    and fall back to `.classic`.
        let themeCases = try XCTUnwrap(root["themes"] as? [[String: Any]])
        XCTAssertFalse(themeCases.isEmpty)
        var verifiedMaterialCases: Set<String> = []
        for item in themeCases {
            let input = item["input"] as? String
            let expectedWeb = item["web"] as? String
            let actual = ThemeStore.migrateStyleId(input)?.rawValue
            XCTAssertEqual(actual, expectedWeb, "migrateStyleId(\(String(describing: input)))")
            if let input, input == "material" || input == "lilac-material" {
                XCTAssertNil(expectedWeb, "Fixture web column should map \(input) to null")
                XCTAssertNil(actual, "iOS should map \(input) to nil like web")
                verifiedMaterialCases.insert(input)
            }
        }
        XCTAssertEqual(verifiedMaterialCases, ["material", "lilac-material"])

        // 2. Theme colors (iOS drops Android-only `material` entries)
        let colorCases = try XCTUnwrap(root["colors"] as? [[String: Any]])
        XCTAssertFalse(colorCases.isEmpty)
        for item in colorCases {
            let actual: [ThemeStyle: ColorSelection]
            if let str = item["input"] as? String {
                actual = ThemeStore.parseThemeColorsJSON(str)
            } else if let obj = item["input"] as? [String: Any] {
                actual = ThemeStore.parseThemeColorsObject(obj)
            } else {
                actual = ThemeStore.parseThemeColorsJSON(nil)
            }

            let expectedObj = try XCTUnwrap(item["expected"] as? [String: [String: String]])
            var expected: [ThemeStyle: ColorSelection] = [:]
            for (styleKey, choiceMap) in expectedObj {
                // `material` does not exist on iOS, so it is intentionally ignored.
                guard let style = ThemeStyle(rawValue: styleKey), style.supportsColor else { continue }
                if let preset = choiceMap["preset"] {
                    expected[style] = .preset(preset)
                } else if let custom = choiceMap["custom"] {
                    expected[style] = .custom(custom)
                }
            }
            XCTAssertEqual(actual, expected)
        }

        // 3. Seed resolution
        let seedCases = try XCTUnwrap(root["seeds"] as? [[String: Any]])
        XCTAssertFalse(seedCases.isEmpty)
        for item in seedCases {
            let expectedSeed = try XCTUnwrap(item["seed"] as? String)
            let selection: ColorSelection?
            if let choiceObj = item["choice"] as? [String: Any] {
                if let preset = choiceObj["preset"] as? String {
                    selection = .preset(preset)
                } else if let custom = choiceObj["custom"] as? String {
                    selection = .custom(custom)
                } else {
                    selection = nil
                }
            } else {
                selection = nil
            }
            XCTAssertEqual((selection ?? .defaultSelection).seed, expectedSeed)
        }
    }

    @MainActor
    func testDefaultsAndPersistenceAcrossInstances() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ThemeStore(defaults: defaults)
        XCTAssertEqual(store.style, .classic)
        XCTAssertEqual(store.mode, .system)
        XCTAssertTrue(store.colors.isEmpty)
        XCTAssertNil(store.preferredColorScheme)

        store.select(style: .glass)
        store.select(mode: .light)
        store.select(preset: "blue", for: .glass)
        store.select(custom: "#1a237e", for: .clay)
        // Classic does not support custom colours; invalid presets/hex are ignored.
        store.select(preset: "red", for: .classic)
        store.select(custom: "#112233", for: .classic)
        store.select(preset: "ultraviolet", for: .minimal)
        store.select(custom: "#12345", for: .minimal)

        XCTAssertEqual(store.preferredColorScheme, .light)
        XCTAssertEqual(defaults.string(forKey: ThemeStore.styleKey), "glass")
        XCTAssertEqual(defaults.string(forKey: ThemeStore.modeKey), "light")
        XCTAssertNotNil(defaults.string(forKey: ThemeStore.colorsKey))

        let reloaded = ThemeStore(defaults: defaults)
        XCTAssertEqual(reloaded.style, .glass)
        XCTAssertEqual(reloaded.mode, .light)
        XCTAssertEqual(reloaded.colors[.glass], .preset("blue"))
        XCTAssertEqual(reloaded.colors[.clay], .custom("#1A237E"))
        XCTAssertNil(reloaded.colors[.classic])
        XCTAssertNil(reloaded.colors[.minimal])
    }

    @MainActor
    func testMaterialAndUnknownValuesFallBackToClassicAndDefaults() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        for stored in ["material", "lilac-material", "brutalist", "Lilac-Glass", ""] {
            defaults.set(stored, forKey: ThemeStore.styleKey)
            defaults.set("auto", forKey: ThemeStore.modeKey)
            defaults.set("not valid json", forKey: ThemeStore.colorsKey)

            let store = ThemeStore(defaults: defaults)
            XCTAssertEqual(store.style, .classic, "Stored style '\(stored)' should fall back to .classic")
            XCTAssertEqual(store.mode, .system)
            XCTAssertTrue(store.colors.isEmpty)
        }
    }

    @MainActor
    func testLegacyIdsMigrateTolerantly() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let legacyPairs: [(String, ThemeStyle)] = [
            ("lilac-glass", .glass),
            ("lilac-clay", .clay),
            ("lilac-minimal", .minimal),
        ]
        for (legacy, expected) in legacyPairs {
            defaults.set(legacy, forKey: ThemeStore.styleKey)
            let store = ThemeStore(defaults: defaults)
            XCTAssertEqual(store.style, expected)
        }
    }

    @MainActor
    func testPaletteResolutionAndStyleMetadata() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(ThemeStyle.classic.displayName, "Clásico")
        XCTAssertEqual(ThemeStyle.glass.displayName, "Glass")
        XCTAssertEqual(ThemeStyle.clay.displayName, "Clay")
        XCTAssertEqual(ThemeStyle.minimal.displayName, "Minimal")
        XCTAssertEqual(ThemeStyle.classic.description, "Minimalista")
        XCTAssertEqual(ThemeStyle.glass.description, "Cristal esmerilado, capas translúcidas y luz suave")
        XCTAssertEqual(ThemeStyle.clay.description, "Arcilla opaca con relieve táctil")
        XCTAssertEqual(ThemeStyle.minimal.description, "Líneas finas, superficies planas y espacio")

        let store = ThemeStore(defaults: defaults)

        // Classic ignores colour selection and resolves both dark and light from classic.json.
        let classicDark = store.palette(for: .dark)
        XCTAssertEqual(classicDark.rawHex["bg"], "#09090B")
        XCTAssertEqual(classicDark.rawHex["accent"], "#1ED760")
        XCTAssertEqual(classicDark.rawHex["favoritesTint"], "#1C3528")
        XCTAssertNil(classicDark.clay)
        XCTAssertFalse(classicDark.adjusted)

        let classicLight = OpenfyColors.resolve(style: .classic, mode: .light, colorScheme: .dark, selection: .preset("blue"))
        XCTAssertEqual(classicLight.rawHex["bg"], "#F5F5F7")
        XCTAssertEqual(classicLight.rawHex["accent"], "#117A37")
        XCTAssertFalse(classicLight.isDark)

        // Glass with blue preset recolours accent and keeps liquid capability.
        store.select(style: .glass)
        store.select(mode: .dark)
        store.select(preset: "blue", for: .glass)
        let glassBlue = store.palette(for: .light)
        XCTAssertTrue(glassBlue.isDark)
        XCTAssertTrue(glassBlue.isLiquid)
        XCTAssertEqual(glassBlue.seed, "#6CBCE7")
        XCTAssertNotEqual(glassBlue.rawHex["accent"], "#C3B2EE")
        XCTAssertNil(glassBlue.clay)

        // Clay with very dark custom seed #1A237E marks adjusted and provides clay tokens + radii.
        store.select(style: .clay)
        store.select(custom: "#1A237E", for: .clay)
        let clayCustom = store.palette(for: .dark)
        XCTAssertTrue(clayCustom.adjusted)
        XCTAssertFalse(clayCustom.isLiquid)
        XCTAssertNotNil(clayCustom.clay)
        XCTAssertEqual(clayCustom.radii.shell, 28)
        XCTAssertEqual(clayCustom.radii.card, 22)
        XCTAssertEqual(clayCustom.radii.art, 14)
        XCTAssertEqual(clayCustom.radii.control, 999)

        // Minimal is non-liquid and flat.
        store.select(style: .minimal)
        store.select(mode: .light)
        let minimalLight = store.palette(for: .dark)
        XCTAssertFalse(minimalLight.isDark)
        XCTAssertFalse(minimalLight.isLiquid)
        XCTAssertEqual(minimalLight.rawHex["bg"], "#FBFAFD")
        XCTAssertEqual(minimalLight.rawHex["accent"], "#5B45A0")
        XCTAssertNil(minimalLight.clay)
    }

    func testAccentTextMeetsContrastAcrossAllThemesModesAndExtremeSeeds() throws {
        let modes: [(ThemeMode, ColorScheme)] = [(.dark, .dark), (.light, .light)]
        let selections: [(String, ColorSelection?)] = [
            ("default", nil),
            ("white", .custom("#FFFFFF")),
            ("black", .custom("#000000")),
            ("yellow", .custom("#FFFF00")),
        ]

        for style in ThemeStyle.allCases {
            for (mode, scheme) in modes {
                for (label, selection) in selections {
                    let resolved = OpenfyColors.resolve(
                        style: style,
                        mode: mode,
                        colorScheme: scheme,
                        selection: selection
                    )
                    let bgHex = try XCTUnwrap(resolved.rawHex["bg"])
                    let accentTextHex = try XCTUnwrap(resolved.rawHex["accentText"])
                    let ratio = Palette.contrastRatio(accentTextHex, bgHex)
                    XCTAssertGreaterThanOrEqual(
                        ratio,
                        4.5,
                        "\(style.rawValue)/\(mode.rawValue)/\(label): accentText \(accentTextHex) on bg \(bgHex) has contrast \(ratio)"
                    )
                }
            }
        }

        // Classic dark and Minimal dark already meet 4.5:1 on bg with the default seed.
        let classicDark = OpenfyColors.resolve(style: .classic, mode: .dark, colorScheme: .dark, selection: nil)
        XCTAssertEqual(classicDark.rawHex["accentText"], classicDark.rawHex["accent"])
        let minimalDark = OpenfyColors.resolve(style: .minimal, mode: .dark, colorScheme: .dark, selection: nil)
        XCTAssertEqual(minimalDark.rawHex["accentText"], minimalDark.rawHex["accent"])
    }

    @MainActor
    func testDebouncedCustomColorPublishesLiveAndPersistsAfterDebounce() async throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ThemeStore(defaults: defaults, colorPersistDebounceNanoseconds: 40_000_000)
        store.select(style: .glass)
        store.select(custom: "#112233", for: .glass, debouncePersist: true)
        store.select(custom: "#445566", for: .glass, debouncePersist: true)

        // Published immediately in memory, not yet written to UserDefaults.
        XCTAssertEqual(store.colors[.glass], .custom("#445566"))
        XCTAssertNil(defaults.string(forKey: ThemeStore.colorsKey))

        try await Task.sleep(nanoseconds: 100_000_000)
        let persistedAfterDelay = ThemeStore(defaults: defaults)
        XCTAssertEqual(persistedAfterDelay.colors[.glass], .custom("#445566"))

        // Flushing writes immediately without waiting for the debounce timer.
        store.select(custom: "#778899", for: .glass, debouncePersist: true)
        XCTAssertEqual(store.colors[.glass], .custom("#778899"))
        store.flushPendingPersistence()
        let persistedAfterFlush = ThemeStore(defaults: defaults)
        XCTAssertEqual(persistedAfterFlush.colors[.glass], .custom("#778899"))
    }

#if os(macOS)
    @MainActor
    func testThemeModeMapsToExpectedUIUserInterfaceStyle() {
        let previous = NSApp.appearance
        defer { NSApp.appearance = previous }
        ThemeMode.dark.applyToActiveWindows()
        XCTAssertEqual(NSApp.appearance?.name, .darkAqua)
        ThemeMode.light.applyToActiveWindows()
        XCTAssertEqual(NSApp.appearance?.name, .aqua)
        ThemeMode.system.applyToActiveWindows()
        XCTAssertNil(NSApp.appearance)
    }
#else
    func testThemeModeMapsToExpectedUIUserInterfaceStyle() {
        XCTAssertEqual(ThemeMode.system.uiUserInterfaceStyle, .unspecified)
        XCTAssertEqual(ThemeMode.light.uiUserInterfaceStyle, .light)
        XCTAssertEqual(ThemeMode.dark.uiUserInterfaceStyle, .dark)
    }
#endif
}

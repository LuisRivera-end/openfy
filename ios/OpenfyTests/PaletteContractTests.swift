import XCTest
@testable import Openfy

/// Loads `tests/fixtures/palette-contract.json`, the same fixture Vitest, xUnit and Android use.
final class PaletteContractTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Case: Decodable {
            let style: String
            let mode: String
            let name: String
            let seed: String
            let adjusted: Bool
            let values: [String: String]
        }
        let cases: [Case]
    }

    private func isHexColor(_ value: String) -> Bool {
        guard value.hasPrefix("#") else { return false }
        let digits = value.dropFirst()
        guard digits.count == 6 || digits.count == 8 else { return false }
        return digits.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 48 && v <= 57) || (v >= 65 && v <= 70) || (v >= 97 && v <= 102)
        }
    }

    private func parseChannels(_ hex: String) -> [Int] {
        let digits = Array(hex.dropFirst())
        var result: [Int] = []
        var i = 0
        while i + 1 < digits.count {
            let pair = String(digits[i...i + 1])
            result.append(Int(pair, radix: 16) ?? 0)
            i += 2
        }
        return result
    }

    func testMatchesSharedPaletteContract() throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "palette-contract", withExtension: "json", subdirectory: "fixtures")
        )
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        XCTAssertFalse(fixture.cases.isEmpty, "Expected non-empty palette contract cases")

        for entry in fixture.cases {
            let label = "\(entry.style)/\(entry.mode)/\(entry.name)(\(entry.seed))"
            let result = Palette.derive(style: entry.style, mode: entry.mode, seed: entry.seed)
            XCTAssertEqual(result.adjusted, entry.adjusted, "\(label) adjusted")

            var actualValues = result.tokens
            if let clay = result.clay {
                for (k, v) in clay {
                    actualValues["clay.\(k)"] = v
                }
            }
            XCTAssertEqual(Set(actualValues.keys), Set(entry.values.keys), "\(label) keys")

            for (key, expected) in entry.values {
                let actual = try XCTUnwrap(actualValues[key], "\(label) missing \(key)")
                if isHexColor(expected) {
                    XCTAssertTrue(isHexColor(actual), "\(label) \(key) expected hex but got \(actual)")
                    XCTAssertEqual(actual.count, expected.count, "\(label) \(key) length")
                    let expChannels = parseChannels(expected)
                    let actChannels = parseChannels(actual)
                    for index in expChannels.indices {
                        let diff = abs(expChannels[index] - actChannels[index])
                        XCTAssertLessThanOrEqual(
                            diff,
                            1,
                            "\(label) \(key) channel \(index): expected \(expected), actual \(actual) (diff=\(diff))"
                        )
                    }
                } else {
                    XCTAssertEqual(actual, expected, "\(label) \(key)")
                }
            }
        }
    }

    func testLilacAndInvalidSeedsReturnReferenceUnchanged() throws {
        for style in ["glass", "clay", "minimal"] {
            for mode in ["dark", "light"] {
                let key = "\(style)/\(mode)"
                let refTokens = try XCTUnwrap(ThemesGenerated.paletteReferenceTokens[key])
                let refClay = ThemesGenerated.paletteReferenceClay[key]

                let seeds: [String?] = [
                    Palette.lilacSeed,
                    "b5a6d6",
                    "  #b5a6d6  ",
                    nil,
                    "",
                    "#GGGGGG",
                    "#B5A6D6FF",
                ]
                for seed in seeds {
                    let result = Palette.derive(style: style, mode: mode, seed: seed)
                    XCTAssertFalse(result.adjusted, "\(key) seed=\(String(describing: seed)) should not adjust")
                    XCTAssertEqual(result.tokens, refTokens, "\(key) seed=\(String(describing: seed)) tokens")
                    XCTAssertEqual(result.clay, refClay, "\(key) seed=\(String(describing: seed)) clay")
                }
            }
        }
    }

    func testHasTwelveUniquePresetsAndNormalizesSeeds() {
        let presets = Palette.presets
        XCTAssertEqual(presets.count, 12)
        XCTAssertEqual(Set(presets.map { $0.id }).count, 12)
        XCTAssertEqual(Set(presets.map { $0.seed }).count, 12)
        XCTAssertTrue(presets.contains(where: { $0.id == ThemesGenerated.defaultPalettePreset && $0.seed == Palette.lilacSeed }))
        for preset in presets {
            XCTAssertEqual(Palette.normalizeSeed(preset.seed), preset.seed)
        }

        XCTAssertEqual(Palette.normalizeSeed("b5a6d6"), "#B5A6D6")
        XCTAssertNil(Palette.normalizeSeed("#B5A6D6FF"))
        XCTAssertNil(Palette.normalizeSeed("invalid"))
        XCTAssertNil(Palette.normalizeSeed(nil))
        XCTAssertEqual(Palette.contrastRatio("#FFFFFF", "#000000"), 21.0, accuracy: 1e-6)
    }
}

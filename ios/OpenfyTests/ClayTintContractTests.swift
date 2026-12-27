import XCTest
@testable import Openfy

/// Loads `tests/fixtures/clay-tint-contract.json`, the same fixture Vitest, xUnit and Android use.
final class ClayTintContractTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Expected: Decodable {
            let slab: String
            let surface: String
            let raised: String
            let well: String
            let boundary: String
            let text: String
            let textMuted: String
            let accent: String
            let onAccent: String
            let dropContact: String
            let dropAmbient: String
            let highlight: String
            let shade: String
        }
        struct Case: Decodable {
            let name: String
            let input: String
            let expected: Expected
        }
        let tints: [Case]
    }

    private func isHex(_ value: String, digits: Int) -> Bool {
        guard value.hasPrefix("#"), value.count == digits + 1 else { return false }
        return value.dropFirst().unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 48 && v <= 57) || (v >= 65 && v <= 70)
        }
    }

    private func linear(_ byte: Int) -> Double {
        let s = Double(byte) / 255.0
        return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
    }

    private func luminance(_ hex: String) -> Double {
        let clean = String(hex.dropFirst())
        let value = Int(clean.prefix(6), radix: 16) ?? 0
        let r = linear((value >> 16) & 255)
        let g = linear((value >> 8) & 255)
        let b = linear(value & 255)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    private func contrast(_ a: String, _ b: String) -> Double {
        let la = luminance(a)
        let lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private func assertContrastFloors(_ tint: ClayTint, label: String) {
        XCTAssertLessThanOrEqual(luminance(tint.slab), 0.08, "\(label) slab luminance <= 0.08")
        XCTAssertGreaterThanOrEqual(contrast(tint.boundary, tint.well), 3.0, "\(label) boundary on well >= 3")
        XCTAssertGreaterThanOrEqual(contrast(tint.boundary, tint.surface), 3.0, "\(label) boundary on surface >= 3")
        XCTAssertGreaterThanOrEqual(contrast(tint.boundary, tint.raised), 3.0, "\(label) boundary on raised >= 3")

        let grounds: [(String, String)] = [
            ("well", tint.well),
            ("slab", tint.slab),
            ("surface", tint.surface),
            ("raised", tint.raised),
        ]
        for (groundName, ground) in grounds {
            XCTAssertGreaterThanOrEqual(contrast(tint.text, ground), 4.5, "\(label) text on \(groundName) >= 4.5")
            XCTAssertGreaterThanOrEqual(contrast(tint.textMuted, ground), 4.5, "\(label) textMuted on \(groundName) >= 4.5")
        }
        XCTAssertGreaterThanOrEqual(contrast(tint.accent, tint.slab), 4.5, "\(label) accent on slab >= 4.5")
        XCTAssertGreaterThanOrEqual(contrast(tint.accent, tint.well), 4.5, "\(label) accent on well >= 4.5")
        XCTAssertGreaterThanOrEqual(contrast(tint.accent, tint.raised), 3.0, "\(label) accent on raised >= 3")
        XCTAssertGreaterThanOrEqual(contrast(tint.onAccent, tint.accent), 4.5, "\(label) onAccent on accent >= 4.5")
    }

    func testMatchesSharedClayTintContract() throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "clay-tint-contract", withExtension: "json", subdirectory: "fixtures")
        )
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        XCTAssertEqual(fixture.tints.count, 10)

        for example in fixture.tints {
            let actual = clayTint(example.input)
            let expected = example.expected
            XCTAssertEqual(actual.slab, expected.slab, "\(example.name).slab")
            XCTAssertEqual(actual.surface, expected.surface, "\(example.name).surface")
            XCTAssertEqual(actual.raised, expected.raised, "\(example.name).raised")
            XCTAssertEqual(actual.well, expected.well, "\(example.name).well")
            XCTAssertEqual(actual.boundary, expected.boundary, "\(example.name).boundary")
            XCTAssertEqual(actual.text, expected.text, "\(example.name).text")
            XCTAssertEqual(actual.textMuted, expected.textMuted, "\(example.name).textMuted")
            XCTAssertEqual(actual.accent, expected.accent, "\(example.name).accent")
            XCTAssertEqual(actual.onAccent, expected.onAccent, "\(example.name).onAccent")
            XCTAssertEqual(actual.dropContact, expected.dropContact, "\(example.name).dropContact")
            XCTAssertEqual(actual.dropAmbient, expected.dropAmbient, "\(example.name).dropAmbient")
            XCTAssertEqual(actual.highlight, expected.highlight, "\(example.name).highlight")
            XCTAssertEqual(actual.shade, expected.shade, "\(example.name).shade")

            for field in [
                actual.slab, actual.surface, actual.raised, actual.well, actual.boundary,
                actual.text, actual.textMuted, actual.accent, actual.onAccent,
            ] {
                XCTAssertTrue(isHex(field, digits: 6), "\(example.name) color format: \(field)")
            }
            for field in [actual.dropContact, actual.dropAmbient, actual.highlight, actual.shade] {
                XCTAssertTrue(isHex(field, digits: 8), "\(example.name) alpha color format: \(field)")
            }
            assertContrastFloors(actual, label: example.name)
        }
    }

    func testHandlesMissingUnprefixedInputsAndSrgbCubeContrast() {
        XCTAssertEqual(clayTint(), clayTint("#09090B"))
        XCTAssertEqual(clayTint(nil), clayTint("#09090B"))
        XCTAssertEqual(ClayTint.from("  f2e9d8  "), clayTint("#F2E9D8"))
        XCTAssertEqual(clayTint("#211A30").slab, "#211A30")
        XCTAssertEqual(clayTint("#003B00").slab, "#003B00")
        XCTAssertLessThanOrEqual(luminance(clayTint("#FFFFFF").slab), 0.08)

        for r in stride(from: 0, through: 255, by: 51) {
            for g in stride(from: 0, through: 255, by: 51) {
                for b in stride(from: 0, through: 255, by: 51) {
                    let hex = String(format: "#%02x%02x%02x", r, g, b)
                    assertContrastFloors(clayTint(hex), label: hex)
                }
            }
        }
    }

    func testApplyingClayTintProducesAccessibleDarkClayPalette() throws {
        let base = OpenfyColors.resolve(style: .clay, mode: .light, colorScheme: .light, selection: nil)
        for input in [nil, "#F2E9D8", "#1A237E", "#FFFFFF"] {
            let tint = ClayTint.from(input)
            let tinted = base.applyingClayTint(tint)
            XCTAssertEqual(tinted.style, .clay)
            XCTAssertTrue(tinted.isDark)
            XCTAssertFalse(tinted.isLiquid)
            XCTAssertNotNil(tinted.clay)
            XCTAssertEqual(tinted.rawHex["bg"], tint.slab)
            XCTAssertEqual(tinted.rawHex["surface"], tint.surface)
            XCTAssertEqual(tinted.rawHex["accent"], tint.accent)
            let bgHex = try XCTUnwrap(tinted.rawHex["bg"])
            let accentTextHex = try XCTUnwrap(tinted.rawHex["accentText"])
            XCTAssertGreaterThanOrEqual(Palette.contrastRatio(accentTextHex, bgHex), 4.5)
        }
    }
}

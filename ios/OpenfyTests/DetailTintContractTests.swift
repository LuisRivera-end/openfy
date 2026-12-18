import XCTest
@testable import Openfy

/// Validates `ArtistTheme` and `AlbumTint` against the shared cross-platform fixtures
/// (`tests/fixtures/artist-theme-contract.json` and `tests/fixtures/album-tint-contract.json`)
/// and verifies always-dark AA contrast across all four Openfy themes.
final class DetailTintContractTests: XCTestCase {
    private struct ArtistThemeFixtureCase: Decodable {
        struct Expected: Decodable {
            let base: String
            let secondary: String
            let deep: String
            let surface: String
            let neutral: Bool
        }
        let name: String
        let pixels: [Int]
        let expected: Expected
    }

    private struct AlbumTintFixture: Decodable {
        struct TintExpected: Decodable {
            let background: String
            let surface: String
            let muted: String
            let edge: String
        }
        struct TintCase: Decodable {
            let name: String
            let input: String
            let expected: TintExpected
        }
        struct DominantCase: Decodable {
            let name: String
            let width: Int
            let height: Int
            let channels: Int
            let pixels: [Int]
            let expected: String?
        }
        let tint: [TintCase]
        let dominant: [DominantCase]
    }

    private func parseRgb(_ hex: String) -> [Int] {
        let clean = String(hex.dropFirst())
        let value = Int(clean.prefix(6), radix: 16) ?? 0
        return [(value >> 16) & 255, (value >> 8) & 255, value & 255]
    }

    private func luminance(_ hex: String) -> Double {
        let channels = parseRgb(hex).map { byte -> Double in
            let s = Double(byte) / 255.0
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
    }

    private func contrast(_ a: String, _ b: String) -> Double {
        let la = luminance(a)
        let lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private func isLowerHex6(_ value: String) -> Bool {
        guard value.hasPrefix("#"), value.count == 7 else { return false }
        return value.dropFirst().unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 48 && v <= 57) || (v >= 97 && v <= 102)
        }
    }

    func testArtistThemeMatchesSharedContractFixture() throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(
                forResource: "artist-theme-contract",
                withExtension: "json",
                subdirectory: "fixtures"
            )
        )
        let cases = try JSONDecoder().decode([ArtistThemeFixtureCase].self, from: Data(contentsOf: url))
        XCTAssertFalse(cases.isEmpty)

        for example in cases {
            XCTAssertEqual(example.pixels.count, 16 * 16 * 3, example.name)
            let bytes = example.pixels.map { UInt8(min(255, max(0, $0))) }
            let actual = ArtistTheme.compute(pixels: bytes, stride: 3)

            XCTAssertEqual(actual.neutral, example.expected.neutral, "\(example.name).neutral")

            let pairs: [(String, String, String)] = [
                ("base", actual.base, example.expected.base),
                ("secondary", actual.secondary, example.expected.secondary),
                ("deep", actual.deep, example.expected.deep),
                ("surface", actual.surface, example.expected.surface),
            ]
            for (field, got, expected) in pairs {
                XCTAssertTrue(isLowerHex6(got), "\(example.name).\(field) format: \(got)")
                let gotRgb = parseRgb(got)
                let expRgb = parseRgb(expected)
                for channel in 0..<3 {
                    XCTAssertLessThanOrEqual(
                        abs(gotRgb[channel] - expRgb[channel]),
                        2,
                        "\(example.name).\(field): got \(got), expected \(expected)"
                    )
                }
            }

            XCTAssertLessThanOrEqual(luminance(actual.base), 0.044, "\(example.name) base luminance")
            XCTAssertLessThanOrEqual(luminance(actual.secondary), 0.036, "\(example.name) secondary luminance")
            XCTAssertLessThanOrEqual(luminance(actual.surface), 0.072, "\(example.name) surface luminance")

            for background in [actual.base, actual.secondary, actual.deep, actual.surface] {
                XCTAssertGreaterThanOrEqual(
                    contrast("#ededf0", background),
                    7.0,
                    "\(example.name) text contrast on \(background)"
                )
            }
        }
    }

    func testArtistThemeFallsBackToNeutralWithoutValidSample() {
        XCTAssertEqual(ArtistTheme.compute(pixels: nil), ArtistTheme.neutral)
        XCTAssertEqual(ArtistTheme.compute(pixels: [1, 2, 3]), ArtistTheme.neutral)
        XCTAssertTrue(ArtistTheme.neutral.neutral)
        XCTAssertLessThanOrEqual(luminance(ArtistTheme.neutral.base), 0.044)
    }

    func testAlbumTintMatchesSharedContractFixture() throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(
                forResource: "album-tint-contract",
                withExtension: "json",
                subdirectory: "fixtures"
            )
        )
        let fixture = try JSONDecoder().decode(AlbumTintFixture.self, from: Data(contentsOf: url))
        XCTAssertFalse(fixture.tint.isEmpty)
        XCTAssertFalse(fixture.dominant.isEmpty)

        for example in fixture.tint {
            let actual = AlbumTint.compute(example.input)
            XCTAssertEqual(actual.background, example.expected.background, "\(example.name).background")
            XCTAssertEqual(actual.surface, example.expected.surface, "\(example.name).surface")
            XCTAssertEqual(actual.muted, example.expected.muted, "\(example.name).muted")
            XCTAssertEqual(actual.edge, example.expected.edge, "\(example.name).edge")
            XCTAssertGreaterThanOrEqual(
                contrast(actual.muted, actual.surface),
                4.5,
                "\(example.name) muted contrast on surface"
            )
            XCTAssertGreaterThanOrEqual(
                contrast("#F4F4F5", actual.background),
                7.0,
                "\(example.name) text contrast on background"
            )
        }

        for example in fixture.dominant {
            let bytes = example.pixels.map { UInt8(min(255, max(0, $0))) }
            let actual = AlbumTint.dominant(
                pixels: bytes,
                width: example.width,
                height: example.height,
                channels: example.channels
            )
            XCTAssertEqual(actual, example.expected, example.name)
        }
    }

    func testTintedZonesRemainDarkWithAAContrastAcrossAllThemesAndModes() throws {
        let artistSample = ArtistThemeColors(
            base: "#511518",
            secondary: "#512615",
            deep: "#2a0e0f",
            surface: "#5d2628",
            neutral: false
        )

        for style in ThemeStyle.allCases {
            for mode in [ThemeMode.light, ThemeMode.dark] {
                let base = OpenfyColors.resolve(
                    style: style,
                    mode: mode,
                    colorScheme: mode == .dark ? .dark : .light,
                    selection: nil
                )

                let resolvedSets: [(String, OpenfyColors)] = [
                    ("artist", base.resolvedArtistTintedDark(artistSample)),
                    ("artistNeutral", base.resolvedArtistTintedDark(ArtistTheme.neutral)),
                    ("album", base.resolvedAlbumTintedDark(dominantHex: "#F2E9D8")),
                    ("favorites", base.resolvedFavoritesTintedDark()),
                ]

                for (label, resolved) in resolvedSets {
                    XCTAssertTrue(resolved.isDark, "\(style)/\(mode)/\(label) must stay dark")
                    XCTAssertEqual(resolved.style, style, "\(style)/\(mode)/\(label) preserves style")
                    if style == .clay {
                        XCTAssertNotNil(resolved.clay, "\(style)/\(mode)/\(label) preserves Clay frame tokens")
                    }

                    let bg = try XCTUnwrap(resolved.rawHex["bg"])
                    let surface = try XCTUnwrap(resolved.rawHex["surface"])
                    let text = try XCTUnwrap(resolved.rawHex["text"])
                    let textMuted = try XCTUnwrap(resolved.rawHex["textMuted"])
                    let accentText = try XCTUnwrap(resolved.rawHex["accentText"])

                    XCTAssertLessThanOrEqual(luminance(bg), 0.14, "\(style)/\(mode)/\(label) dark bg cap")
                    XCTAssertGreaterThanOrEqual(
                        Palette.contrastRatio(text, bg),
                        4.5,
                        "\(style)/\(mode)/\(label) text on bg >= 4.5"
                    )
                    XCTAssertGreaterThanOrEqual(
                        Palette.contrastRatio(textMuted, bg),
                        4.5,
                        "\(style)/\(mode)/\(label) textMuted on bg >= 4.5"
                    )
                    XCTAssertGreaterThanOrEqual(
                        Palette.contrastRatio(textMuted, surface),
                        4.5,
                        "\(style)/\(mode)/\(label) textMuted on surface >= 4.5"
                    )
                    XCTAssertGreaterThanOrEqual(
                        Palette.contrastRatio(accentText, bg),
                        4.5,
                        "\(style)/\(mode)/\(label) accentText on bg >= 4.5"
                    )
                }
            }
        }
    }
}

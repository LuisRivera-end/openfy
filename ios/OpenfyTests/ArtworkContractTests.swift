import XCTest
@testable import Openfy

/// Loads tests/fixtures/artwork-contract.json, the same fixture Vitest and the Android tests use.
final class ArtworkContractTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Case: Decodable {
            let input: String
            let large: String
            let identity: String
            let sized: [String: String]
        }
        let cases: [Case]
    }

    func testRenditionsAndIdentityMatchTheSharedContract() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "artwork-contract", withExtension: "json", subdirectory: "fixtures"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        XCTAssertFalse(fixture.cases.isEmpty)
        for item in fixture.cases {
            XCTAssertEqual(ArtworkUrls.large(item.input), item.large, item.input)
            XCTAssertEqual(ArtworkUrls.identity(item.input), item.identity, item.input)
            for (size, expected) in item.sized {
                XCTAssertEqual(ArtworkUrls.sized(item.input, px: Int(size)!), expected, "\(item.input) at \(size) px")
            }
        }
        XCTAssertNil(ArtworkUrls.sized(nil, px: 128))
    }

    func testFallbackOnlyAppliesToYouTubeMaxres() {
        XCTAssertEqual(ArtworkUrls.fallback("https://i.ytimg.com/vi/RGXHqQR9XrQ/maxresdefault.jpg"),
                       "https://i.ytimg.com/vi/RGXHqQR9XrQ/hqdefault.jpg")
        XCTAssertNil(ArtworkUrls.fallback("https://i.ytimg.com/vi/RGXHqQR9XrQ/hqdefault.jpg"))
        XCTAssertNil(ArtworkUrls.fallback("https://notytimg.com/vi/RGXHqQR9XrQ/maxresdefault.jpg"))
    }
}

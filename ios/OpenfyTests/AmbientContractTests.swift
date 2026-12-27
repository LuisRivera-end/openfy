import XCTest
@testable import Openfy

final class AmbientContractTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Grade: Decodable { let rgb, expected: [Double] }
        struct Scrim: Decodable { let luma, expected: Double }
        struct Fade: Decodable { let elapsed, expected: Double }
        struct Palette: Decodable {
            struct Sample: Decodable { let x, y: Int; let rgb: [UInt8] }
            let colors: [String]
            let samples: [Sample]
        }
        let parameters: [String: Double]
        let grade: [Grade]
        let scrim: [Scrim]
        let fade: [Fade]
        let palette: Palette
    }

    func testAmbientContract() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "ambient-contract", withExtension: "json", subdirectory: "fixtures"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        XCTAssertEqual(fixture.parameters, [
            "textureSize": Double(Ambient.textureSize), "lumaFloor": Ambient.lumaFloor,
            "lumaCeiling": Ambient.lumaCeiling, "saturation": Ambient.saturation,
            "scrimMin": Ambient.scrimMin, "scrimMax": Ambient.scrimMax, "scrimPivot": Ambient.scrimPivot,
            "scrimSlope": Ambient.scrimSlope, "lyricsScrim": Ambient.lyricsScrim,
            "motionSpeed": Ambient.motionSpeed, "fadeSeconds": Ambient.fadeSeconds
        ])
        for row in fixture.grade {
            let rgb = Ambient.grade(SIMD3(row.rgb[0], row.rgb[1], row.rgb[2]))
            for i in 0..<3 { XCTAssertEqual(rgb[i], row.expected[i], accuracy: 1e-6) }
        }
        for row in fixture.scrim {
            XCTAssertEqual(Ambient.scrim(row.luma), row.expected, accuracy: 1e-6)
        }
        for row in fixture.fade {
            XCTAssertEqual(Ambient.fade(row.elapsed), row.expected, accuracy: 1e-6)
        }
        let pixels = Ambient.paletteTexture(fixture.palette.colors)
        XCTAssertEqual(pixels.count, Ambient.textureSize * Ambient.textureSize * 4)
        for sample in fixture.palette.samples {
            let offset = (sample.y * Ambient.textureSize + sample.x) * 4
            XCTAssertEqual(Array(pixels[offset..<(offset + 4)]), sample.rgb + [255])
        }
    }

    func testTextureFallbackAndMeanLuma() {
        XCTAssertEqual(Ambient.paletteTexture(["invalid"], size: 1), [40, 72, 62, 255])
        XCTAssertEqual(Ambient.meanLuma([]), 0)
        XCTAssertEqual(Ambient.meanLuma([0, 0, 0, 255, 255, 255, 255, 255]), 0.5, accuracy: 1e-6)
    }
}

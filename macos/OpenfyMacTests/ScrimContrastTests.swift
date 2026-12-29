import AppKit
import SwiftUI
import XCTest
@testable import Openfy

/// The waiting screens of Recap and Scenes, and the badge of the queue, write over `scrim` in every theme.
final class ScrimContrastTests: XCTestCase {
    func testTextOverTheScrimIsReadableInEveryTheme() throws {
        for style in ThemeStyle.allCases {
            for dark in [true, false] {
                let name = "\(style.rawValue)/\(dark ? "dark" : "light")"
                guard let scrim = ThemesGenerated.themeTokens[name]?["scrim"] else { continue }
                let text = try luminance(OpenfyColors.classicDark.onScrim)
                let back = try luminance(Color(openfyHex: scrim))
                XCTAssertGreaterThanOrEqual((text + 0.05) / (back + 0.05), 4.5, name)
            }
        }
        XCTAssertNotNil(ThemesGenerated.themeTokens["glass/light"]?["scrim"])
    }

    private func luminance(_ color: Color) throws -> Double {
        let color = try XCTUnwrap(NSColor(color).usingColorSpace(.sRGB))
        func linear(_ value: CGFloat) -> Double {
            let value = Double(value)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent) + 0.0722 * linear(color.blueComponent)
    }
}

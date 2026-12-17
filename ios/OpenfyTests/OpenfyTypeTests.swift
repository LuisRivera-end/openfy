import SwiftUI
import XCTest
#if canImport(UIKit)
import UIKit
#endif
@testable import Openfy

final class OpenfyTypeTests: XCTestCase {
    func testBundledFontFileListMatchesFourInterCuts() {
        XCTAssertEqual(
            OpenfyType.bundledFontFiles,
            [
                "inter_regular.ttf",
                "inter_medium.ttf",
                "inter_semibold.ttf",
                "inter_bold.ttf",
            ]
        )
        XCTAssertEqual(
            OpenfyFontWeight.allCases.map(\.postScriptName),
            [
                "Inter-Regular",
                "Inter-Medium",
                "Inter-SemiBold",
                "Inter-Bold",
            ]
        )
    }

#if canImport(UIKit)
    func testAllFourRegisteredInterFontsResolve() {
        XCTAssertTrue(
            OpenfyType.areAllInterFontsRegistered(),
            "All four Inter cuts must be registered in UIAppFonts"
        )

        for weight in OpenfyFontWeight.allCases {
            XCTAssertTrue(
                OpenfyType.isFontRegistered(weight.postScriptName),
                "Expected registered font \(weight.postScriptName)"
            )

            let spec = OpenfyType.resolveSpec(
                size: 16,
                weight: weight,
                relativeTo: .body
            )
            XCTAssertTrue(spec.usesCustomFont)
            XCTAssertEqual(spec.postScriptName, weight.postScriptName)

            let resolved = OpenfyType.uiFont(weight: weight, size: 16, scaled: false)
            XCTAssertEqual(resolved.fontName, weight.postScriptName)
            XCTAssertEqual(resolved.pointSize, 16, accuracy: 0.01)
        }
    }

    func testFallsBackToSystemFontWhenInterIsNotRegistered() {
        XCTAssertFalse(OpenfyType.isFontRegistered("OpenfyMissingFont-Regular"))
        XCTAssertFalse(OpenfyType.areAllInterFontsRegistered(isFontAvailable: { _ in false }))

        for weight in OpenfyFontWeight.allCases {
            let spec = OpenfyType.resolveSpec(
                size: 15,
                weight: weight,
                relativeTo: .subheadline,
                isFontAvailable: { _ in false }
            )
            XCTAssertFalse(spec.usesCustomFont)
            XCTAssertNil(spec.postScriptName)
            XCTAssertEqual(spec.size, 15)
            XCTAssertEqual(spec.weight, weight)

            let fallback = OpenfyType.uiFont(
                weight: weight,
                size: 15,
                scaled: false,
                isFontAvailable: { _ in false }
            )
            XCTAssertNotEqual(fallback.fontName, weight.postScriptName)
            XCTAssertEqual(fallback.pointSize, 15, accuracy: 0.01)
        }

        for role in OpenfyTextRole.allCases {
            let spec = OpenfyType.resolveSpec(
                for: role,
                style: .classic,
                isFontAvailable: { _ in false }
            )
            XCTAssertFalse(spec.usesCustomFont)
            XCTAssertNil(spec.postScriptName)
            _ = OpenfyType.font(role, style: .classic, isFontAvailable: { _ in false })
        }
    }
#endif

    func testTypographyScaleMatchesAndroidThemeSpec() {
        let standardExpectations: [(OpenfyTextRole, CGFloat, OpenfyFontWeight, CGFloat)] = [
            (.headlineMedium, 30, .bold, -0.5),
            (.titleLarge, 22, .semibold, 0),
            (.titleMedium, 20, .semibold, 0),
            (.titleSmall, 15, .medium, 0),
            (.bodyLarge, 16, .regular, 0),
            (.bodyMedium, 14, .regular, 0),
            (.bodySmall, 12, .regular, 0),
            (.labelLarge, 14, .semibold, 0),
            (.labelMedium, 13, .medium, 0),
            (.labelSmall, 11, .regular, 0),
        ]

        for (role, size, weight, tracking) in standardExpectations {
            for style in [ThemeStyle.classic, .glass, .clay] {
                let spec = OpenfyType.resolveSpec(for: role, style: style, isFontAvailable: { _ in true })
                XCTAssertEqual(spec.size, size, "Standard size mismatch for \(role) in \(style)")
                XCTAssertEqual(spec.weight, weight, "Standard weight mismatch for \(role) in \(style)")
                XCTAssertEqual(spec.tracking, tracking, "Tracking mismatch for \(role) in \(style)")
            }
        }

        let minimalExpectations: [(OpenfyTextRole, CGFloat, OpenfyFontWeight)] = [
            (.headlineMedium, 28, .semibold),
            (.titleLarge, 20, .semibold),
            (.titleMedium, 18, .semibold),
            (.titleSmall, 15, .semibold),
            (.bodyLarge, 16, .regular),
            (.bodyMedium, 14, .regular),
            (.bodySmall, 12, .regular),
            (.labelLarge, 14, .semibold),
            (.labelMedium, 13, .regular),
            (.labelSmall, 11, .regular),
        ]

        for (role, size, weight) in minimalExpectations {
            let spec = OpenfyType.resolveSpec(for: role, style: .minimal, isFontAvailable: { _ in true })
            XCTAssertEqual(spec.size, size, "Minimal size mismatch for \(role)")
            XCTAssertEqual(spec.weight, weight, "Minimal weight mismatch for \(role)")
        }
    }

    func testCollectionDownloadStateClampingAndAccessibility() {
        XCTAssertNil(CollectionDownloadState.idle.clampedProgress)
        XCTAssertEqual(CollectionDownloadState.idle.accessibilityLabel, "Descargar")
        XCTAssertEqual(CollectionDownloadState.idle.accessibilityValue, "")

        XCTAssertNil(CollectionDownloadState.queued.clampedProgress)
        XCTAssertEqual(CollectionDownloadState.queued.accessibilityLabel, "Descarga en cola")

        XCTAssertEqual(CollectionDownloadState.downloading(progress: 0.42).clampedProgress, 0.42)
        XCTAssertEqual(CollectionDownloadState.downloading(progress: 0.42).accessibilityValue, "42 %")
        XCTAssertEqual(CollectionDownloadState.downloading(progress: -0.5).clampedProgress, 0)
        XCTAssertEqual(CollectionDownloadState.downloading(progress: 1.8).clampedProgress, 1)
        XCTAssertEqual(CollectionDownloadState.downloading(progress: .nan).clampedProgress, 0)

        XCTAssertNil(CollectionDownloadState.downloaded.clampedProgress)
        XCTAssertEqual(CollectionDownloadState.downloaded.accessibilityLabel, "Descargada")

        XCTAssertNil(CollectionDownloadState.keptDownloaded().clampedProgress)
        XCTAssertEqual(CollectionDownloadState.keptDownloaded().accessibilityLabel, "Mantener descargada, activado")
        XCTAssertEqual(CollectionDownloadState.keptDownloaded(progress: 0.75).clampedProgress, 0.75)
        XCTAssertEqual(CollectionDownloadState.keptDownloaded(progress: 0.75).accessibilityValue, "75 %")
    }

    func testTintedCollectionPaletteIsAlwaysDarkWithAccessibleContrast() throws {
        let seeds: [String?] = [nil, Palette.lilacSeed, Palette.presets.first(where: { $0.id == "blue" })?.seed]
        for style in ThemeStyle.allCases {
            for mode in [ThemeMode.light, .dark] {
                let base = OpenfyColors.resolve(
                    style: style,
                    mode: mode,
                    colorScheme: mode == .dark ? .dark : .light,
                    selection: .defaultSelection
                )
                for seed in seeds {
                    let tinted = base.resolvedTintedDark(tintHex: seed)
                    XCTAssertTrue(tinted.isDark, "\(style)/\(mode) tinted header must always stay dark")

                    let bgHex = try XCTUnwrap(tinted.rawHex["bg"])
                    let textHex = try XCTUnwrap(tinted.rawHex["text"])
                    let accentTextHex = try XCTUnwrap(tinted.rawHex["accentText"])

                    XCTAssertGreaterThanOrEqual(
                        Palette.contrastRatio(textHex, bgHex),
                        4.5,
                        "\(style)/\(mode)/\(seed ?? "nil"): text contrast below 4.5:1"
                    )
                    XCTAssertGreaterThanOrEqual(
                        Palette.contrastRatio(accentTextHex, bgHex),
                        4.5,
                        "\(style)/\(mode)/\(seed ?? "nil"): accentText contrast below 4.5:1"
                    )
                }
            }
        }
    }
}

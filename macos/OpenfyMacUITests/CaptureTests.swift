import XCTest

/// Still captures of the four styles in light and dark, attached to the result bundle.
@MainActor
final class CaptureTests: XCTestCase {
    func testCaptures() {
        continueAfterFailure = true
        for style in ["classic", "glass", "clay", "minimal"] {
            for mode in ["light", "dark"] {
                capture(style: style, mode: mode)
            }
        }
    }

    /// A loose argument is how macOS hands over a file: SwiftUI then opens no window by itself.
    func testOpensItsWindowWhenLaunchedWithAFile() {
        let app = XCUIApplication()
        app.launchArguments = ["-openfyScreenshots", "YES", "-ApplePersistenceIgnoreState", "YES", "cancion.m4a"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))
    }

    private func capture(style: String, mode: String) {
        let app = XCUIApplication()
        app.launchArguments = [
            "-openfyScreenshots", "YES", "-openfyLibrarySize", "50", "-openfyTheme", style, "-openfyMode", mode,
            "-openfyLanguage", "es", "-AppleLanguages", "(es)", "-AppleLocale", "es_MX",
            "-ApplePersistenceIgnoreState", "YES",
        ]
        app.launch()
        defer { app.terminate() }
        guard app.windows.firstMatch.waitForExistence(timeout: 30) else {
            XCTFail("\(style) \(mode): the main window did not appear")
            return
        }

        func element(_ identifier: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        }
        func shot(_ name: String) {
            Thread.sleep(forTimeInterval: 1)
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "\(style)-\(mode)-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func open(_ identifier: String, as name: String) {
            let target = element(identifier)
            guard target.waitForExistence(timeout: 8), target.isHittable else {
                XCTFail("\(style) \(mode): \(name) is not reachable")
                return
            }
            target.click()
            shot(name)
        }

        open("openfy.mac.sidebar.home", as: "inicio")
        open("openfy.mac.sidebar.library", as: "biblioteca")
        open("openfy.mac.sidebar.favorites", as: "favoritas")
        open("openfy.mac.sidebar.mostPlayed", as: "mas-reproducidas")
        open("openfy.mac.sidebar.playlist.screenshot-gym", as: "playlist")

        let expanded = app.menuBars.menuItems["Reproductor ampliado"].firstMatch
        if expanded.waitForExistence(timeout: 5), expanded.isEnabled {
            expanded.click()
            shot("ampliado")
            app.typeKey(.escape, modifierFlags: [])
        }
        app.typeKey("b", modifierFlags: [])
        shot("big-picture")
        app.typeKey(.escape, modifierFlags: [])
        Thread.sleep(forTimeInterval: 2)
        app.typeKey(",", modifierFlags: .command)
        open("openfy.mac.settings.sidebar.appearance", as: "ajustes")
    }
}

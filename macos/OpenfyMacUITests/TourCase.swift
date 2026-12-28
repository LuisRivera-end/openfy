import XCTest

/// Base of the recorded walkthroughs. The app draws the step label and writes `pasos.json`
/// (`Diagnostics/TourOverlay.swift`); the test only drives it and posts one command per step.
/// Only generated data: the app always starts with isolated fixtures.
@MainActor
class TourCase: XCTestCase {
    lazy var app = XCUIApplication()
    private var video = ""
    private var number = 0
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    /// `style:mode`, chosen by `record.sh`.
    private var theme: (style: String, mode: String) {
        let parts = (environment["OPENFY_TOUR_THEME"] ?? "").split(separator: ":").map(String.init)
        return parts.count == 2 ? (parts[0], parts[1]) : ("classic", "dark")
    }

    func launch(_ video: String, library: Int, extra: [String] = []) {
        continueAfterFailure = true
        self.video = video
        number = 0
        app.launchArguments = [
            "-openfyScreenshots", "YES", "-openfyTour", "YES", "-openfyLibrarySize", String(library),
            "-openfyTheme", theme.style, "-openfyMode", theme.mode, "-openfyLanguage", "es",
            "-AppleLanguages", "(es)", "-AppleLocale", "es_MX", "-ApplePersistenceIgnoreState", "YES",
        ] + extra
        if let output = environment["OPENFY_DIAGNOSTICS_OUT"] {
            app.launchEnvironment["OPENFY_DIAGNOSTICS_OUT"] = output
        }
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "The main window did not appear")
        rest(2)
    }

    /// Marks a step, runs it and leaves it on screen. A step that fails is marked and the walkthrough goes on.
    func step(_ action: String, expect: String, rows: String, _ body: () -> Bool = { true }) {
        number += 1
        send(["cmd": "step", "video": video, "step": number, "action": action, "expect": expect, "rows": rows])
        rest(0.3)
        if !body() {
            send(["cmd": "fail", "step": number])
            XCTFail("\(video) step \(number): \(action)")
        }
        rest(1.5)
    }

    func finish() {
        send(["cmd": "end"])
        rest(2)
        app.terminate()
    }

    func send(_ command: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: command),
              let text = String(data: data, encoding: .utf8) else { return }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("app.openfy.tour"), object: text, userInfo: nil, deliverImmediately: true)
    }

    func rest(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func exists(_ identifier: String, timeout: Double = 8) -> Bool {
        element(identifier).waitForExistence(timeout: timeout)
    }

    @discardableResult
    func click(_ identifier: String) -> Bool {
        let target = element(identifier)
        guard target.waitForExistence(timeout: 8), target.isHittable else { return false }
        target.click()
        return true
    }

    /// The title of a generated song in a table, by its number. The center of the row can fall on the artist or album
    /// button. Without a number it is the first row.
    func song(_ number: Int? = nil) -> XCUICoordinate? {
        let identifier = number.map { String(format: "fixture-local-%05d", $0 - 1) } ?? "fixture-local-"
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", identifier)).firstMatch
        guard row.waitForExistence(timeout: 8), row.isHittable else { return nil }
        return row.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
    }

    func playSong(_ number: Int) -> Bool {
        guard let target = song(number) else { return false }
        target.doubleClick()
        return true
    }

    @discardableResult
    func menu(_ title: String) -> Bool {
        let item = app.menuBars.menuItems[title].firstMatch
        guard item.waitForExistence(timeout: 5), item.isEnabled else { return false }
        item.click()
        return true
    }

    @nonobjc func key(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags = []) {
        app.typeKey(key, modifierFlags: modifiers)
    }

    @nonobjc func key(_ key: XCUIKeyboardKey, _ modifiers: XCUIElement.KeyModifierFlags = []) {
        app.typeKey(key, modifierFlags: modifiers)
    }

    func scroll(_ times: Int, by delta: CGFloat) {
        // Over the content: the center of the window's frame is not always what receives it.
        let content = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6))
        content.hover()
        for _ in 0..<times {
            content.scroll(byDeltaX: 0, deltaY: delta)
            rest(0.1)
        }
    }

    /// The transport shows «Pausar» only while the song sounds or loads.
    /// A song that stops right after a mix still shows it for an instant, so it is checked again later.
    func keepsPlaying() -> Bool {
        let pause = app.buttons["Pausar"].firstMatch
        guard pause.waitForExistence(timeout: 5) else { return false }
        rest(4)
        return pause.exists
    }

    /// Opens Settings and selects a page by its raw `SettingsPage` value.
    func settings(_ page: String) -> Bool {
        if !element("openfy.mac.settings.window").exists { key(",", .command) }
        return click("openfy.mac.settings.sidebar.\(page)")
    }
}

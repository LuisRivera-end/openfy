import XCTest

final class BackSwipeTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-openfyScreenshots", "YES", "-openfyScreenshotFavorites",
                               "-openfyTheme", "glass", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
    }

    private func swipe(from x: CGFloat = 0.008, to end: CGFloat = 0.78) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.43))
        let finish = app.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.44))
        start.press(forDuration: 0.05, thenDragTo: finish, withVelocity: .fast, thenHoldForDuration: 0.05)
    }

    func testPlayerClosesOnlyFromEdge() {
        let mini = app.buttons["openfy.shell.miniPlayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 15))
        mini.tap()
        let close = app.buttons["Cerrar reproductor"]
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        swipe(from: 0.34)
        XCTAssertTrue(close.isHittable)
        swipe()
        XCTAssertTrue(close.waitForNonExistence(timeout: 8))
        XCTAssertTrue(mini.isHittable)
    }

    func testPlayerOpensSwipingUpAndClosesDraggingTheCoverDown() {
        let mini = app.buttons["openfy.shell.miniPlayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 15))
        let handle = mini.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        handle.press(forDuration: 0.05, thenDragTo: handle.withOffset(CGVector(dx: 0, dy: -140)),
                     withVelocity: .slow, thenHoldForDuration: 0.1)
        let close = app.buttons["Cerrar reproductor"]
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        let cover = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        cover.press(forDuration: 0.05, thenDragTo: cover.withOffset(CGVector(dx: 0, dy: 220)),
                    withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(close.waitForNonExistence(timeout: 8))
        XCTAssertTrue(mini.isHittable)
    }

    func testSettingsBackOneLevelAtATime() {
        let settings = app.buttons["openfy.shell.settings.home"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        let link = app.descendants(matching: .any)["openfy.settings.personalization"]
        XCTAssertTrue(link.waitForExistence(timeout: 8))
        link.tap()
        let bar = app.navigationBars["Personalización"]
        XCTAssertTrue(bar.waitForExistence(timeout: 8))
        swipe()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 8))
        XCTAssertTrue(link.isHittable)
        swipe()
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        XCTAssertTrue(settings.isHittable)
    }
}

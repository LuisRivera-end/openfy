import XCTest

/// Exercise UIKit gesture arbitration on real song buttons, including a new touch
/// after the scroll view has come to rest. The synthetic library is disposable.
final class SongScrollTests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ fixture: String) {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-openfyScreenshots", "YES", fixture, "-openfyTheme", "glass",
                               "-openfyMode", "dark", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
    }

    private func openLibrary() {
        launch("-openfyScreenshotFavorites")
        let tab = app.buttons["openfy.shell.tab.library"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        XCTAssertTrue(app.buttons["openfy.library.favorites"].waitForExistence(timeout: 8))
    }

    private func openFavorites() {
        openLibrary()
        app.buttons["openfy.library.favorites"].tap()
        XCTAssertTrue(app.navigationBars["Tus favoritas"].waitForExistence(timeout: 8))
    }

    private func scrollFromHeader() {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.39))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }

    // Track a song by its own menu, but touch the title area, well away from the menu.
    private func visibleSong() throws -> XCUIElement {
        let menus = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Más opciones de "))
        XCTAssertTrue(menus.firstMatch.waitForExistence(timeout: 8))
        let height = app.frame.height
        let anchor = try XCTUnwrap(menus.allElementsBoundByIndex.first {
            (height * 0.36 ... height * 0.79).contains($0.frame.midY) && $0.isHittable
        })
        return app.buttons[anchor.label]
    }

    private func drag(_ song: XCUIElement, dy: CGFloat, dx: CGFloat = 0, line: UInt = #line) {
        let y = song.frame.midY
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: y / app.frame.height))
        let end = start.withOffset(CGVector(dx: dx, dy: dy))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
        let movement = song.frame.midY - y
        XCTAssertGreaterThan(dy > 0 ? movement : -movement, 35, "Song moved by \(movement) pt", line: line)
    }

    func testFavoritesResumeInBothDirectionsWithoutPlaying() throws {
        openFavorites()
        let mini = app.buttons["openfy.shell.miniPlayer"]
        let original = mini.label
        scrollFromHeader()
        let song = try visibleSong()
        drag(song, dy: 95, dx: -12)
        drag(song, dy: -90)
        XCTAssertEqual(mini.label, original)
    }

    func testAlbumResumesFromNumberedSong() throws {
        launch("-openfyScreenshotAlbum")
        XCTAssertTrue(app.staticTexts["openfy.album.loadedTitle"].waitForExistence(timeout: 15))
        scrollFromHeader()
        drag(try visibleSong(), dy: 90)
    }

    func testLibraryScrollsFromSong() throws {
        openLibrary()
        drag(try visibleSong(), dy: -100, dx: 8)
    }

    func testHorizontalSwipeStillRemovesFavorite() throws {
        openFavorites()
        let song = try visibleSong()
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: song.frame.midY / app.frame.height))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -160, dy: 3)),
                    withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(song.waitForNonExistence(timeout: 4))
    }
}

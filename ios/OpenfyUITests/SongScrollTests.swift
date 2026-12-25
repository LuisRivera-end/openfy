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

    private func selectLibrarySection(_ title: String) {
        openLibrary()
        let sections = app.descendants(matching: .any)["openfy.library.sections"]
        let chip = sections.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        if !chip.isHittable { sections.swipeLeft() }
        chip.tap()
    }

    private func scrollFromHeader() {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.39))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }

    // Track a song by its own menu, but touch the title area, well away from the menu.
    private func visibleSong(ranked: Bool = false) throws -> XCUIElement {
        let predicate = ranked
            ? NSPredicate(format: "label MATCHES %@", "^[0-9]+[.] .+")
            : NSPredicate(format: "label BEGINSWITH %@", "Más opciones de ")
        let anchors = app.buttons.matching(predicate)
        XCTAssertTrue(anchors.firstMatch.waitForExistence(timeout: 8))
        let height = app.frame.height
        let anchor = try XCTUnwrap(anchors.allElementsBoundByIndex.first {
            (height * 0.36 ... height * 0.79).contains($0.frame.midY) && $0.isHittable
        })
        return app.buttons.matching(NSPredicate(format: "label == %@", anchor.label)).firstMatch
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

    func testAlbumMoreOpensDescriptionWithoutNavigatingToArtist() {
        launch("-openfyScreenshotAlbum")
        XCTAssertTrue(app.staticTexts["openfy.album.loadedTitle"].waitForExistence(timeout: 15))
        let more = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Más información sobre ")).firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        more.tap()
        XCTAssertTrue(app.staticTexts["Acerca de este álbum"].waitForExistence(timeout: 8))
        let close = app.buttons["Cerrar"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        close.tap()
        XCTAssertTrue(app.staticTexts["openfy.album.loadedTitle"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["openfy.artist.loadedTitle"].exists)
    }

    func testLibraryScrollsFromSong() throws {
        openLibrary()
        drag(try visibleSong(), dy: -100, dx: 8)
    }

    func testPlaylistResumesFromSongWithoutRemovingIt() throws {
        selectLibrarySection("Playlists")
        let playlist = app.buttons["openfy.library.playlist.screenshot-gym"]
        XCTAssertTrue(playlist.waitForExistence(timeout: 8))
        playlist.tap()
        XCTAssertTrue(app.navigationBars["GYM"].waitForExistence(timeout: 8))
        scrollFromHeader()
        drag(try visibleSong(), dy: 90, dx: -9)
    }

    func testLocalAlbumResumesFromSong() throws {
        selectLibrarySection("Álbumes")
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", " · ", " canci")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 8))
        album.tap()
        XCTAssertTrue(app.navigationBars["Favoritas"].waitForExistence(timeout: 8))
        scrollFromHeader()
        drag(try visibleSong(), dy: 90)
    }

    func testArtistScrollsFromPopularSong() throws {
        launch("-openfyScreenshotArtist")
        XCTAssertTrue(app.staticTexts["openfy.artist.loadedTitle"].waitForExistence(timeout: 15))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.46))
        start.press(forDuration: 0.03, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -240)),
                    withVelocity: .slow, thenHoldForDuration: 0.25)
        drag(try visibleSong(), dy: -95)
    }

    func testMostPlayedResumesFromRanking() throws {
        openLibrary()
        app.buttons["openfy.library.mostPlayed"].tap()
        let ranking = app.descendants(matching: .any)["openfy.ranking.loaded.thirtyDays"]
        XCTAssertTrue(ranking.waitForExistence(timeout: 8))
        scrollFromHeader()
        drag(try visibleSong(ranked: true), dy: 90)
    }

    func testSearchScrollsFromSongPreview() throws {
        launch("-openfyScreenshotVideos")
        let tab = app.buttons["openfy.shell.tab.search"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        let recent = app.buttons["Buscar The Weeknd"]
        XCTAssertTrue(recent.waitForExistence(timeout: 8))
        recent.tap()
        drag(try visibleSong(), dy: -95)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testLibrarySwipeRevealsQueueOnTheLeft() throws {
        openLibrary()
        let song = try visibleSong()
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.23, dy: song.frame.midY / app.frame.height))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 110, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        let queue = app.buttons["Añadir a la cola"].firstMatch
        XCTAssertTrue(queue.waitForExistence(timeout: 4))
        XCTAssertLessThan(queue.frame.midX, app.frame.midX)
        capture("71-cola-glass-dark")
        queue.tap()
        XCTAssertTrue(queue.waitForNonExistence(timeout: 4))
    }

    func testHorizontalSwipeStillRemovesFavorite() throws {
        openFavorites()
        let song = try visibleSong()
        let mini = app.buttons["openfy.shell.miniPlayer"]
        let original = mini.label
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: song.frame.midY / app.frame.height))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -160, dy: 3)),
                    withVelocity: .slow, thenHoldForDuration: 0.1)
        let remove = app.buttons["Quitar de favoritas"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 4))
        XCTAssertGreaterThan(remove.frame.midX, app.frame.midX)
        XCTAssertTrue(song.exists)
        capture("72-favoritas-glass-dark")
        remove.tap()
        XCTAssertTrue(song.waitForNonExistence(timeout: 4))
        drag(try visibleSong(), dy: -90)
        XCTAssertEqual(mini.label, original)
    }
}

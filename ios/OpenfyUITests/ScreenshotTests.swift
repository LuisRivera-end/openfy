import XCTest
import UIKit

final class ScreenshotTests: XCTestCase {
    private enum ShellID {
        static let tabBar = "openfy.shell.tabBar"
        static let expandTabs = "openfy.shell.expandTabs"
        static let tabHome = "openfy.shell.tab.home"
        static let tabSearch = "openfy.shell.tab.search"
        static let tabLibrary = "openfy.shell.tab.library"
        static let tabDownloads = "openfy.shell.tab.downloads"
        static let homeSettings = "openfy.shell.settings.home"
        static let downloadsSettings = "openfy.shell.settings.downloads"
        static let mostPlayed = "openfy.library.mostPlayed"
        static let lastSong = "openfy.library.lastSong"
        static let personalization = "openfy.settings.personalization"
        static let playbackAppearance = "openfy.settings.playbackAppearance"
        static let equalizer = "openfy.settings.equalizer"
        static let backButton = "openfy.pageHeader.back"
        static let miniPlayer = "openfy.shell.miniPlayer"
    }

    func testClasicoClaro() { captureAll(theme: "classic", mode: "light") }
    func testClasicoOscuro() { captureAll(theme: "classic", mode: "dark") }
    func testGlassClaro() { captureAll(theme: "glass", mode: "light") }
    func testGlassOscuro() { captureAll(theme: "glass", mode: "dark") }
    func testClayClaro() { captureAll(theme: "clay", mode: "light") }
    func testClayOscuro() { captureAll(theme: "clay", mode: "dark") }
    func testMinimalClaro() { captureAll(theme: "minimal", mode: "light") }
    func testMinimalOscuro() { captureAll(theme: "minimal", mode: "dark") }

    func testAlbumHeaderCreditsAndBackGesture() {
        continueAfterFailure = false
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-openfyScreenshots", "YES", "-openfyScreenshotAlbum", "-openfyAlbumHeaderTest",
                               "-openfyTheme", "clay", "-openfyMode", "light",
                               "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name + "-clay-light"
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        let title = app.staticTexts["openfy.album.loadedTitle"]
        let compact = app.staticTexts["openfy.album.compactTitle"]
        let options = app.buttons["openfy.album.options"]
        let first = app.buttons["Artista: Caminantes"]
        let second = app.buttons["Artista: Valeria del Mar"]
        let long = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Artista: Los Internacionales")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        capture("71-album-creditos")
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Horizontes del Norte")
        XCTAssertTrue(title.isHittable, "The large title is visible before scrolling")
        XCTAssertTrue(first.isHittable, "First credit")
        XCTAssertTrue(second.isHittable, "Second credit")
        XCTAssertTrue(long.isHittable, "Wrapped credit")
        XCTAssertEqual(first.frame.midY, second.frame.midY, accuracy: 1)
        XCTAssertLessThan(first.frame.maxX, second.frame.minX)
        XCTAssertGreaterThanOrEqual(first.frame.height, 44)
        XCTAssertGreaterThanOrEqual(long.frame.minY, first.frame.maxY)
        XCTAssertEqual(long.frame.midX, app.frame.midX, accuracy: 2)
        first.tap()
        let artist = app.staticTexts["openfy.artist.loadedTitle"]
        XCTAssertTrue(artist.waitForExistence(timeout: 15), "Open the first credited artist")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        app.swipeUp()
        capture("72-album-barra")
        XCTAssertTrue(compact.waitForExistence(timeout: 6), "Title after scrolling")
        XCTAssertEqual(compact.label, "Horizontes del Norte")
        XCTAssertLessThan(compact.frame.maxX, options.frame.minX)
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.45))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 65, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0.6)
        XCTAssertTrue(compact.waitForExistence(timeout: 6), "Title after cancelling back")
        capture("74-album-cancelado")
        XCTAssertTrue(options.isHittable, "Options after cancelling back")
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: app.frame.width * 0.8, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        capture("73-album-regreso")
        XCTAssertTrue(app.buttons[ShellID.homeSettings].waitForExistence(timeout: 8), "Back to Home")
        XCTAssertFalse(options.exists, "No remaining album options")
    }

    func testArtistAndDownloadSpacing() {
        continueAfterFailure = false
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        let arguments = ["-openfyScreenshots", "YES", "-openfyTheme", "clay", "-openfyMode", "light",
                         "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name + "-clay-light"
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        app.launchArguments = arguments + ["-openfyScreenshotCollections"]
        app.launch()
        let downloads = app.buttons[ShellID.tabDownloads]
        XCTAssertTrue(downloads.waitForExistence(timeout: 15))
        downloads.tap()
        let pause = app.buttons["Pausar todo"]
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        capture("67-descargas-acciones")
        XCTAssertTrue(pause.isHittable)
        let play = app.buttons["Reproducir descargas"]
        XCTAssertTrue(play.exists)
        XCTAssertGreaterThanOrEqual(pause.frame.minY - play.frame.maxY, 20)
        app.terminate()

        app.launchArguments = arguments + ["-openfyScreenshotArtist"]
        app.launch()
        XCTAssertTrue(app.staticTexts["openfy.artist.loadedTitle"].waitForExistence(timeout: 15))
        capture("68-artista-lanzamiento")
        let singles = app.staticTexts["Singles y EPs"]
        let fans = app.staticTexts["Fans también escuchan"]
        let clip = app.buttons["openfy.artist.video.fixtureW001"]
        var checkedReleases = false
        for _ in 0..<10 {
            // The heading counts as visible only above the floating player, which grows when the tabs expand.
            if !checkedReleases, singles.exists, singles.isHittable, singles.frame.maxY < app.frame.height * 0.78 {
                let album = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Horizontes del Norte")).firstMatch
                if album.exists, album.isHittable {
                    capture("69-artista-discografia")
                    XCTAssertGreaterThanOrEqual(singles.frame.minY - album.frame.maxY, 26)
                    let expand = app.buttons[ShellID.expandTabs]
                    XCTAssertTrue(expand.waitForExistence(timeout: 3))
                    expand.tap()
                    let home = app.buttons[ShellID.tabHome]
                    XCTAssertTrue(home.waitForExistence(timeout: 3))
                    XCTAssertTrue(home.isSelected && home.isHittable)
                    XCTAssertTrue(singles.isHittable)
                    checkedReleases = true
                }
            }
            if fans.exists && fans.isHittable && clip.exists && clip.isHittable { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.74))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.40))
            start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        capture("70-artista-videos")
        XCTAssertTrue(checkedReleases)
        XCTAssertTrue(clip.waitForExistence(timeout: 5))
        XCTAssertTrue(fans.exists)
        XCTAssertGreaterThanOrEqual(fans.frame.minY - clip.frame.maxY, 26)
    }

    func testRecognition() {
        continueAfterFailure = false
        captureRecognition(english: false)
        captureRecognition(english: true)
    }

    private func captureRecognition(english: Bool) {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-openfyScreenshots", "YES", "-openfyTheme", "classic", "-openfyMode", "dark",
                               "-openfyRecognize", "found", "-openfy.language", english ? "en-US" : "es-MX",
                               "-AppleLanguages", english ? "(en)" : "(es)", "-AppleLocale", english ? "en_US" : "es_MX"]
        app.launch()
        let tab = app.buttons[ShellID.tabSearch]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        let mic = app.buttons["openfy.search.recognize"]
        XCTAssertTrue(mic.waitForExistence(timeout: 8))
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertEqual(tab.label, english ? "Search" : "Buscar")
        XCTAssertTrue(app.staticTexts[english ? "Recent searches" : "Búsquedas recientes"].waitForExistence(timeout: 5))
        XCTAssertEqual(mic.label, english ? "Recognize song" : "Reconocer canción")
        capture(english ? "65-search-microphone-classic-dark" : "63-buscar-microfono-classic-dark")
        mic.tap()
        let play = app.buttons["openfy.recognize.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        XCTAssertTrue(play.isHittable)
        XCTAssertEqual(play.label, english ? "Play" : "Reproducir")
        XCTAssertTrue(app.buttons[english ? "Add to playlist" : "Añadir a lista"].exists)
        capture(english ? "66-recognize-classic-dark" : "64-reconocer-classic-dark")
        app.buttons["openfy.recognize.close"].tap()
        XCTAssertTrue(play.waitForNonExistence(timeout: 5))
        XCTAssertTrue(mic.isHittable)
        app.terminate()
    }

    func testReportSettings() {
        continueAfterFailure = false
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-openfyScreenshots", "YES", "-openfyTheme", "classic", "-openfyMode", "light",
                               "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        let settings = app.buttons[ShellID.homeSettings]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        let report = app.descendants(matching: .any).matching(identifier: "openfy.settings.bugReport").firstMatch
        for _ in 0..<6 {
            if report.exists && report.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(report.exists && report.isHittable)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "62-reporte-classic-light"
        attachment.lifetime = .keepAlways
        add(attachment)
        report.tap()
        XCTAssertTrue(app.descendants(matching: .any)["openfy.contact.main"].firstMatch.waitForExistence(timeout: 5))
        let form = XCTAttachment(screenshot: app.screenshot())
        form.name = "62-reporte-formulario-classic-light"
        form.lifetime = .keepAlways
        add(form)
        app.swipeUp()
        XCTAssertTrue(app.buttons["openfy.contact.send"].waitForExistence(timeout: 5))
        let actions = XCTAttachment(screenshot: app.screenshot())
        actions.name = "62-reporte-acciones-classic-light"
        actions.lifetime = .keepAlways
        add(actions)
    }

    func testCruce() {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        let scenes = ["pair:0.5", "diagonal:0.5", "stacked:0.5", "diagonal:0.3", "diagonal:0.7"]
        for (index, scene) in scenes.enumerated() {
            app.terminate()
            app.launchArguments = ["-openfyScreenshots", "YES", "-openfyMixScene", scene,
                                   "-openfyTheme", "glass", "-openfyMode", "dark",
                                   "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
            app.launch()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), scene)
            let anchor = app.descendants(matching: .any).matching(identifier: "openfy.mix.scene").firstMatch
            XCTAssertTrue(anchor.waitForExistence(timeout: 8), scene)
            sleep(2)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            let name = scene.replacingOccurrences(of: ":0.", with: "-")
            attachment.name = "\(20 + index)-cruce-\(name)-glass-dark"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testPlayerDetailNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-openfyScreenshots", "YES", "-openfyScreenshotPlayerDetail",
                               "-openfyTheme", "clay", "-openfyMode", "light",
                               "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()

        func tap(_ button: XCUIElement, line: UInt = #line) {
            XCTAssertTrue(button.waitForExistence(timeout: 10), line: line)
            XCTAssertTrue(button.isHittable, line: line)
            button.tap()
        }
        let mini = app.buttons[ShellID.miniPlayer]
        let search = app.buttons[ShellID.tabSearch]
        let artist = app.staticTexts["openfy.artist.loadedTitle"]
        let close = app.buttons["Cerrar reproductor"]
        tap(search)
        XCTAssertTrue(mini.waitForExistence(timeout: 8))
        let originalSong = mini.label

        func checkDock(_ name: String, line: UInt = #line) {
            XCTAssertTrue(mini.waitForExistence(timeout: 8), line: line)
            XCTAssertTrue(mini.isHittable, line: line)
            XCTAssertEqual(mini.label, originalSong, line: line)
            XCTAssertTrue(app.buttons["\(ShellID.miniPlayer).playPause"].isHittable, line: line)
            // A scrolled page compacts the dock (and expands it again at either end),
            // so the active tab is reported by whichever control is on screen.
            let expand = app.buttons[ShellID.expandTabs]
            if expand.exists {
                XCTAssertTrue(expand.isHittable, line: line)
                XCTAssertEqual(expand.value as? String, "Buscar", line: line)
                XCTAssertFalse(search.exists, line: line)
            } else {
                XCTAssertTrue(search.isSelected && search.isHittable, line: line)
            }
            XCTAssertFalse(close.exists, line: line)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name + "-clay-light"
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        tap(mini)
        tap(app.buttons["Ir al artista Caminantes"])
        XCTAssertTrue(artist.waitForExistence(timeout: 10))
        checkDock("59-artista-reproductor")
        app.swipeUp()
        checkDock("60-artista-canciones")
        app.swipeUp()
        checkDock("61-artista-discografia")
        tap(mini)
        tap(close)
        // The page comes back still scrolled, with its title recycled by the list.
        let artistPage = app.descendants(matching: .any).matching(identifier: "openfy.artist.content").firstMatch
        XCTAssertTrue(artistPage.waitForExistence(timeout: 8))
        tap(app.navigationBars.buttons.firstMatch)
        XCTAssertTrue(app.searchFields["openfy.search.field"].waitForExistence(timeout: 8))
        XCTAssertFalse(artistPage.exists)
        XCTAssertTrue(search.isSelected)

        tap(mini)
        tap(app.buttons["Opciones de la canción"])
        tap(app.buttons["Ir al álbum"])
        XCTAssertTrue(app.staticTexts["openfy.album.loadedTitle"].waitForExistence(timeout: 10))
        checkDock("62-album-reproductor")

        tap(mini)
        tap(app.buttons["Big Picture"])
        tap(app.buttons["Ir al artista Caminantes, Valeria"])
        XCTAssertTrue(artist.waitForExistence(timeout: 10))
        checkDock("63-artista-big-picture")
    }

    func testPlayerRotation() {
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }

        func waitForLayout(landscape: Bool) -> Bool {
            let deadline = Date().addingTimeInterval(6)
            repeat {
                let size = app.windows.firstMatch.frame.size
                let matches = landscape ? size.width > size.height * 1.2 : size.height > size.width
                if matches { return true }
                Thread.sleep(forTimeInterval: 0.2)
            } while Date() < deadline
            return false
        }

        for layout in ["pair", "diagonal", "stacked"] {
            app.terminate()
            device.orientation = .portrait
            app.launchArguments = ["-openfyScreenshots", "YES", "-openfyMixScene", "\(layout):0.5",
                                   "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
            app.launch()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), layout)
            let close = app.buttons["Cerrar reproductor"]
            XCTAssertTrue(close.waitForExistence(timeout: 8), layout)
            device.orientation = layout == "diagonal" ? .landscapeRight : .landscapeLeft
            XCTAssertTrue(waitForLayout(landscape: true), layout)
            XCTAssertTrue(app.descendants(matching: .any)["openfy.mix.scene"].exists, layout)
            close.tap()
            XCTAssertTrue(waitForLayout(landscape: false), layout)
            XCTAssertFalse(close.exists, layout)
        }
    }

    private func captureAll(theme: String, mode: String) {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        let baseArguments = [
            "-openfyScreenshots", "YES",
            "-openfyTheme", theme,
            "-openfyMode", mode,
            "-AppleLanguages", "(es)",
            "-AppleLocale", "es_ES",
        ]

        func launch(
            extraArguments: [String] = [],
            file: StaticString = #filePath,
            line: UInt = #line
        ) {
            app.terminate()
            app.launchArguments = baseArguments + extraArguments
            app.launch()
            guard app.wait(for: .runningForeground, timeout: 10) else {
                failRequired("La app no llegó a primer plano", file: file, line: line)
                return
            }
            // Detail fixtures and the gallery launch directly into their own destinations.
            guard !extraArguments.contains("-openfyScreenshotArtist"),
                  !extraArguments.contains("-openfyScreenshotAlbum"),
                  !extraArguments.contains("-openfyComponentGallery") else { return }
            let home = app.buttons[ShellID.tabHome]
            let settings = app.buttons[ShellID.homeSettings]
            let title = pageTitle("Inicio", route: "home.root")
            guard waitUntil({
                home.exists && home.isSelected && home.isHittable
                    && title.exists && settings.exists && settings.isHittable
            }) else {
                failRequired("Inicio no tiene la pestaña seleccionada y la cabecera operativa", file: file, line: line)
                return
            }
        }

        func failRequired(_ description: String, file: StaticString = #filePath, line: UInt = #line) {
            let suffix = "\(theme)-\(mode)-\(line)"
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "fallo-\(suffix)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            let lines = app.debugDescription.components(separatedBy: .newlines)
            let videoAndArtist = lines.filter {
                $0.contains("openfy.video.") || $0.contains("openfy.search.video")
                    || $0.contains("openfy.search.categories") || $0.contains("openfy.artist.")
            }
            let shell = lines.filter {
                $0.contains("openfy.shell.") || $0.contains("openfy.pageHeader.") || $0.contains("openfy.bigPicture.")
            }
            let controls = lines.filter { $0.contains("NavigationBar") || $0.contains("Button,") }
            let summary = (videoAndArtist + shell + controls)
                .prefix(50)
                .map { String($0.prefix(240)) }
                .joined(separator: "\n")
            let diagnostic = "\(description)\n\(summary)"
            print("fallo-accesibilidad-\(suffix)\n\(diagnostic)")
            let tree = XCTAttachment(string: diagnostic)
            tree.name = "fallo-accesibilidad-\(suffix)"
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail("Captura obligatoria ausente (\(theme), \(mode)): \(description)", file: file, line: line)
        }

        func waitUntil(timeout: TimeInterval = 8, _ ready: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(timeout)
            repeat {
                if ready() { return true }
                Thread.sleep(forTimeInterval: 0.15)
            } while Date() < deadline
            return false
        }

        func element(_ label: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        }

        func pageTitle(_ title: String, route: String) -> XCUIElement {
            app.staticTexts.matching(identifier: "openfy.pageHeader.title.\(route)")
                .matching(NSPredicate(format: "label == %@", title)).firstMatch
        }

        func tappable(_ label: String) -> XCUIElement {
            let button = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
            if button.waitForExistence(timeout: 3) { return button }
            return element(label)
        }

        func containing(_ text: String) -> XCUIElement {
            let predicate = NSPredicate(format: "label CONTAINS %@", text)
            let button = app.buttons.matching(predicate).firstMatch
            if button.waitForExistence(timeout: 3) { return button }
            return app.descendants(matching: .any).matching(predicate).firstMatch
        }

        func byIdentifier(_ id: String) -> XCUIElement {
            let button = app.buttons[id]
            if button.waitForExistence(timeout: 4) { return button }
            return app.descendants(matching: .any).matching(identifier: id).firstMatch
        }

        @discardableResult
        func tap(
            _ candidate: XCUIElement,
            named name: String,
            file: StaticString = #filePath,
            line: UInt = #line
        ) -> Bool {
            guard waitUntil({ candidate.exists && candidate.isHittable }) else {
                failRequired("No se pudo tocar \(name)", file: file, line: line)
                return false
            }
            candidate.tap()
            return true
        }

        @discardableResult
        func tapLabel(_ label: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
            tap(tappable(label), named: label, file: file, line: line)
        }

        @discardableResult
        func tapTab(_ identifier: String, named name: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
            let button = app.buttons[identifier]
            let destination: XCUIElement
            switch identifier {
            case ShellID.tabLibrary: destination = app.buttons["openfy.library.favorites"]
            case ShellID.tabSearch: destination = app.buttons["Buscar Junior H"]
            case ShellID.tabDownloads: destination = app.buttons[ShellID.downloadsSettings]
            case ShellID.tabHome: destination = app.buttons[ShellID.homeSettings]
            default:
                failRequired("Pestaña desconocida: \(identifier)", file: file, line: line)
                return false
            }

            // Hidden navigation stacks can expose their controls. Verify the selected tab
            // and a hittable destination together before relying on any screen contents.
            guard tap(button, named: "pestaña \(name) (\(identifier))", file: file, line: line) else { return false }
            if !waitUntil(timeout: 4, { button.exists && button.isSelected }) {
                guard waitUntil({ button.exists && button.isHittable }) else {
                    failRequired("La pestaña \(name) dejó de estar disponible", file: file, line: line)
                    return false
                }
                if !button.isSelected {
                    print("Reintento único de la pestaña \(name) tras no quedar seleccionada")
                    button.tap()
                }
            }
            guard waitUntil({
                button.exists && button.isSelected && destination.exists && destination.isHittable
            }) else {
                failRequired("La pestaña \(name) no quedó seleccionada con su destino operativo", file: file, line: line)
                return false
            }
            return true
        }

        func selectLibrarySection(_ title: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
            // At larger type sizes the final chips may be outside the horizontal viewport.
            let sections = app.descendants(matching: .any).matching(identifier: "openfy.library.sections").firstMatch
            let chip = sections.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
            for _ in 0..<3 {
                if chip.exists && chip.isHittable { break }
                guard sections.exists else { break }
                sections.swipeLeft()
            }
            guard tap(chip, named: title, file: file, line: line) else { return false }
            guard waitUntil({ chip.exists && chip.isSelected && chip.isHittable }) else {
                failRequired("No quedó seleccionado el filtro \(title)", file: file, line: line)
                return false
            }
            return true
        }

        func requireMiniPlayer(context: String, file: StaticString = #filePath, line: UInt = #line) {
            let mini = app.buttons[ShellID.miniPlayer]
            if !mini.waitForExistence(timeout: 6) {
                failRequired("Mini reproductor visible en \(context)", file: file, line: line)
            }
        }

        func shot(
            _ name: String,
            anchor: XCUIElement,
            file: StaticString = #filePath,
            line: UInt = #line
        ) {
            guard anchor.waitForExistence(timeout: 8) else {
                failRequired(name, file: file, line: line)
                return
            }
            Thread.sleep(forTimeInterval: 1.2)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "\(name)-\(theme)-\(mode)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        func requireWithinWidth(
            _ element: XCUIElement, named name: String,
            file: StaticString = #filePath, line: UInt = #line
        ) {
            let window = app.windows.firstMatch
            guard window.exists, element.exists else {
                failRequired("No se pudo medir \(name)", file: file, line: line)
                return
            }
            let bounds = window.frame
            let frame = element.frame
            guard !frame.isEmpty, !bounds.isEmpty,
                  frame.minX >= bounds.minX - 1, frame.maxX <= bounds.maxX + 1 else {
                failRequired("\(name) fuera del ancho visible: \(frame), ventana: \(bounds)", file: file, line: line)
                return
            }
        }

        func landscapeShot(_ name: String) -> Bool {
            let window = app.windows.firstMatch
            Thread.sleep(forTimeInterval: 1.2)
            let screenshot = XCUIScreen.main.screenshot()
            let source = screenshot.image
            let sourceSize = source.size
            guard sourceSize.width > 0, sourceSize.height > 0 else {
                failRequired("La captura de pantalla de \(name) está vacía")
                return false
            }
            let rotated = sourceSize.height > sourceSize.width
            let outputSize = rotated
                ? CGSize(width: sourceSize.height, height: sourceSize.width)
                : sourceSize
            let format = UIGraphicsImageRendererFormat()
            format.scale = source.scale
            let image = UIGraphicsImageRenderer(size: outputSize, format: format).image { context in
                if rotated {
                    context.cgContext.translateBy(x: 0, y: outputSize.height)
                    context.cgContext.rotate(by: -.pi / 2)
                }
                source.draw(in: CGRect(origin: .zero, size: sourceSize))
            }
            guard let pixels = image.cgImage,
                  pixels.width > pixels.height,
                  abs(CGFloat(pixels.width) / CGFloat(pixels.height)
                      - window.frame.width / window.frame.height) < 0.08 else {
                failRequired("Dimensiones inesperadas en \(name): \(outputSize), ventana: \(window.frame)")
                return false
            }
            guard let png = image.pngData() else {
                failRequired("No se pudo codificar la captura de \(name)")
                return false
            }
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = "\(name)-\(theme)-\(mode)"
            attachment.lifetime = .keepAlways
            add(attachment)
            return true
        }

        func captureBigPicture() {
            guard tapLabel("Big Picture") else { return }
            let device = XCUIDevice.shared
            defer { device.orientation = .portrait }
            let classic = app.descendants(matching: .any).matching(identifier: "openfy.bigPicture.classic.lyrics").firstMatch
            let scenes = app.descendants(matching: .any).matching(identifier: "openfy.bigPicture.scenes.lyrics").firstMatch
            let style = app.buttons["openfy.bigPicture.style"]

            func capture(_ name: String, lyrics: XCUIElement, landscape: Bool) -> Bool {
                device.orientation = landscape ? .landscapeLeft : .portrait
                let window = app.windows.firstMatch
                guard waitUntil({
                    guard window.exists, lyrics.exists else { return false }
                    let bounds = window.frame
                    let correctOrientation = landscape ? bounds.width > bounds.height : bounds.height > bounds.width
                    return correctOrientation && !lyrics.frame.isEmpty && bounds.intersects(lyrics.frame)
                }) else {
                    failRequired("Falta la letra sincronizada o la orientación de \(name)")
                    return false
                }
                if landscape {
                    return landscapeShot(name)
                } else {
                    shot(name, anchor: lyrics)
                }
                return true
            }

            guard capture("34-big-picture-clasico-vertical", lyrics: classic, landscape: false),
                  capture("35-big-picture-clasico-horizontal", lyrics: classic, landscape: true) else { return }
            // The controls disappear after inactivity. Wake them without touching the transport.
            if !style.exists || !style.isHittable {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
            }
            guard tap(style, named: "Estilo de Big Picture") else { return }
            if !scenes.waitForExistence(timeout: 2) && app.buttons["Escenas"].exists {
                guard tapLabel("Escenas") else { return }
            }
            guard capture("37-big-picture-escenas-horizontal", lyrics: scenes, landscape: true) else { return }
            _ = capture("36-big-picture-escenas-vertical", lyrics: scenes, landscape: false)
        }

        // 1. Home + scrolled Home (tab bar compaction) + Search + Search keyboard
        launch()
        requireMiniPlayer(context: "Inicio")
        shot("01-inicio", anchor: pageTitle("Inicio", route: "home.root"))
        let bar = app.descendants(matching: .any).matching(identifier: ShellID.tabBar).firstMatch
        let expand = app.buttons[ShellID.expandTabs]
        let openMini = app.buttons[ShellID.miniPlayer]
        let searchTab = app.buttons[ShellID.tabSearch]
        if theme == "minimal" {
            app.swipeUp()
            XCTAssertTrue(searchTab.isHittable)
            XCTAssertFalse(expand.exists)
            XCTAssertLessThan(openMini.frame.maxY, bar.frame.minY)
            shot("02-inicio-desplazado", anchor: bar)
        } else {
            for _ in 0..<3 {
                app.swipeUp()
                if expand.waitForExistence(timeout: 3) { break }
            }
            guard waitUntil({
                expand.exists && expand.isHittable && openMini.exists && openMini.isHittable
                    && !searchTab.exists && abs(expand.frame.midY - openMini.frame.midY) < 8
                    && expand.frame.maxX < openMini.frame.minX
            }) else {
                failRequired("La pestaña activa y el mini reproductor no comparten una fila en Inicio")
                return
            }
            XCTAssertEqual(expand.frame.width, expand.frame.height, accuracy: 1)
            XCTAssertEqual(expand.frame.height, 62, accuracy: 1)
            XCTAssertEqual(expand.value as? String, "Inicio")
            for id in ["favorite", "playPause", "next"] {
                let control = app.buttons["\(ShellID.miniPlayer).\(id)"]
                XCTAssertTrue(control.isHittable, id)
                XCTAssertGreaterThanOrEqual(control.frame.width, 44, id)
                XCTAssertLessThanOrEqual(control.frame.maxX, app.frame.maxX, id)
            }
            shot("02-inicio-desplazado", anchor: expand)
            guard tap(expand, named: "Mostrar pestañas"), waitUntil({
                searchTab.exists && searchTab.isHittable && app.buttons[ShellID.tabHome].isSelected
                    && openMini.frame.maxY < bar.frame.minY
            }) else {
                failRequired("No se recuperaron las pestañas y el mini reproductor sobre la barra")
                return
            }
        }
        if !pageTitle("Inicio", route: "home.root").waitForExistence(timeout: 8) {
            failRequired("Falta la cabecera de Inicio tras desplazar")
        }
        if tapTab(ShellID.tabSearch, named: "Buscar") {
            guard pageTitle("Buscar", route: "search.root").waitForExistence(timeout: 8) else { failRequired("Falta la cabecera de Buscar"); return }
            shot("03-buscar-recientes", anchor: containing("Junior H"))
            let field = app.searchFields["openfy.search.field"]
            if tap(field, named: "campo de búsqueda") {
                let focusedField = app.searchFields["openfy.search.field.editing"]
                guard focusedField.waitForExistence(timeout: 8) else { failRequired("El campo de búsqueda no recibió foco"); return }
                focusedField.typeText("Junior")
                shot("04-buscar-teclado", anchor: focusedField)
            }
        }

        // 2. Library + Filters + scrolled Library end
        launch()
        if tapTab(ShellID.tabLibrary, named: "Biblioteca") {
            requireMiniPlayer(context: "Biblioteca")
            guard pageTitle("Tu biblioteca", route: "library.root").waitForExistence(timeout: 8) else { failRequired("Falta la cabecera de Biblioteca"); return }
            shot("05-biblioteca", anchor: pageTitle("Tu biblioteca", route: "library.root"))
            requireWithinWidth(byIdentifier("openfy.library.favorites"), named: "Tus favoritas en Biblioteca")
            if tapLabel("Filtros y orden") {
                shot("06-filtros", anchor: app.navigationBars["Filtros y orden"])
                _ = tapLabel("Aplicar")
            }
            let list: XCUIElement = {
                let collection = app.collectionViews.firstMatch
                if collection.waitForExistence(timeout: 4) { return collection }
                let table = app.tables.firstMatch
                if table.waitForExistence(timeout: 2) { return table }
                return app.scrollViews.firstMatch
            }()
            if list.waitForExistence(timeout: 6) {
                for _ in 0..<12 { list.swipeUp() }
                let last = app.descendants(matching: .any).matching(identifier: ShellID.lastSong).firstMatch
                let dock = app.buttons[ShellID.miniPlayer]
                if waitUntil({
                    guard last.exists, dock.exists, dock.isHittable else { return false }
                    let row = last.frame
                    let control = last.buttons.firstMatch
                    return !row.isEmpty && row.minY >= list.frame.minY && row.maxY <= dock.frame.minY
                        && (last.isHittable || (control.exists && control.isHittable))
                }) {
                    shot("18-biblioteca-final", anchor: last)
                    let menu = last.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Más opciones de ")).firstMatch
                    if tap(menu, named: "Más opciones de la última canción") {
                        shot("31-menu-cancion", anchor: app.buttons["Reproducir a continuación"])
                    }
                } else {
                    failRequired("Última canción fuera de la zona visible. Fila: \(last.exists ? last.frame : .zero), mini: \(dock.exists ? dock.frame : .zero)")
                }
            } else {
                failRequired("18-biblioteca-final")
            }
        }

        // 3. Playlist detail ("GYM")
        launch()
        if tapTab(ShellID.tabLibrary, named: "Biblioteca"),
           selectLibrarySection("Playlists"),
           tap(byIdentifier("openfy.library.playlist.screenshot-gym"), named: "GYM en Playlists") {
            shot("07-lista", anchor: app.navigationBars["GYM"])
            requireWithinWidth(app.navigationBars["GYM"], named: "Cabecera de GYM")
        }

        // 4. The same isolated launch covers rankings and the complete annual story.
        launch(extraArguments: ["-openfyScreenshotRecap"])
        if tapTab(ShellID.tabLibrary, named: "Biblioteca"),
           tap(byIdentifier(ShellID.mostPlayed), named: "Más reproducidas en Biblioteca") {
            shot("08-mas-reproducidas", anchor: app.navigationBars["Más reproducidas"])
            requireWithinWidth(app.navigationBars["Más reproducidas"], named: "Cabecera de Más reproducidas")
            for (period, capture) in [
                ("sevenDays", "41-ranking-7-dias"), ("thirtyDays", "42-ranking-30-dias"),
                ("thisYear", "43-ranking-este-ano"), ("all", "44-ranking-todo")
            ] {
                let chip = app.buttons["openfy.ranking.period.\(period)"]
                guard tap(chip, named: "Periodo \(period)") else { break }
                guard waitUntil({ chip.exists && chip.isSelected }) else {
                    failRequired("El periodo \(period) no quedó seleccionado")
                    break
                }
                let loaded = app.descendants(matching: .any)
                    .matching(identifier: "openfy.ranking.loaded.\(period)").firstMatch
                shot(capture, anchor: loaded)
            }
            if tap(app.buttons["openfy.recap.open"], named: "Abrir Recap anual") {
                let cards = [
                    "intro", "minutes", "topTrack", "topTracks", "topArtist", "topArtists",
                    "topAlbum", "topAlbums", "topGenres", "hour", "weekday", "streak", "discoveries", "summary"
                ]
                for (index, card) in cards.enumerated() {
                    if index > 0 && !tap(app.buttons["openfy.recap.next"], named: "Avanzar a \(card)") { break }
                    let stage = app.descendants(matching: .any).matching(identifier: "openfy.recap.slide.\(card)").firstMatch
                    // WebKit can render a slide before XCUITest receives the new accessibility tree.
                    guard waitUntil(timeout: 45, {
                        guard stage.exists else { return false }
                        let frame = stage.frame
                        return !frame.isEmpty && frame.intersects(app.frame)
                    }) else {
                        failRequired("No se ve la tarjeta \(card) del Recap")
                        break
                    }
                    shot("\(45 + index)-recap-\(card.lowercased())", anchor: stage)
                }
            }
        }

        // 5. Both grids and populated downloads share one isolated launch.
        launch(extraArguments: ["-openfyScreenshotCollections"])
        if tapTab(ShellID.tabLibrary, named: "Biblioteca") {
            for (section, subtitle, name) in [
                ("Álbumes", " · ", "32-biblioteca-albumes"),
                ("Artistas", "Artista · ", "33-biblioteca-artistas"),
            ] {
                guard selectLibrarySection(section) else { continue }
                let cards = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", subtitle, " canci"))
                guard waitUntil({ cards.count >= 2 && cards.firstMatch.isHittable }) else {
                    failRequired("Faltan tarjetas en la rejilla de \(section)")
                    continue
                }
                shot(name, anchor: cards.firstMatch)
            }
        }
        if tapTab(ShellID.tabDownloads, named: "Descargas") {
            let rowMenu = app.buttons["Más opciones de Blinding Lights"]
            let progress = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", "Descargando 42 %")).firstMatch
            if !waitUntil({ rowMenu.exists && rowMenu.isHittable && progress.exists }) {
                failRequired("Faltan la descarga en curso, su progreso o su menú")
            }
            let playDownloads = app.buttons["Reproducir descargas"]
            if waitUntil({ playDownloads.exists && playDownloads.isHittable }) {
                let frame = playDownloads.frame
                let window = app.windows.firstMatch
                if !window.exists || frame.isEmpty || frame.height < 44 || frame.height > 72
                    || frame.width <= 95 || !window.frame.contains(frame) {
                    failRequired("Marco no válido para Reproducir descargas: \(frame)")
                }
            } else {
                failRequired("El botón Reproducir descargas no está visible")
            }
            shot("09-descargas", anchor: pageTitle("Descargas", route: "downloads.root"))
            if tap(byIdentifier(ShellID.downloadsSettings), named: "Ajustes desde Descargas") {
                shot("10-ajustes", anchor: pageTitle("Ajustes", route: "downloads.settings"))
                if tap(byIdentifier(ShellID.playbackAppearance), named: "Reproducción y apariencia") {
                    let navigation = app.navigationBars["Reproducción y apariencia"]
                    shot("30-reproduccion-apariencia", anchor: navigation)
                    _ = tap(navigation.buttons.firstMatch, named: "Volver a Ajustes")
                }
                if tap(byIdentifier(ShellID.equalizer), named: "Ecualizador") {
                    shot("11-ecualizador", anchor: app.navigationBars["Ecualizador"])
                }
            }
        }

        // 6. Personalization with mini player visible (top + scrolled bottom)
        launch()
        if tap(byIdentifier(ShellID.homeSettings), named: "Ajustes desde Inicio") {
            if !pageTitle("Ajustes", route: "home.settings").waitForExistence(timeout: 8) {
                failRequired("Falta la cabecera de Ajustes desde Inicio")
            }
            if tap(byIdentifier(ShellID.personalization), named: "Tema y colores") {
                requireMiniPlayer(context: "Personalización")
                shot("12-personalizacion", anchor: app.navigationBars["Personalización"])
                app.swipeUp()
                app.swipeUp()
                requireMiniPlayer(context: "Personalización al final")
                shot("26-personalizacion-final", anchor: byIdentifier(ShellID.miniPlayer))
            }
        }

        // 7. Mini player + Expanded player (cover, lyrics, queue, song options)
        launch()
        let mini = app.buttons[ShellID.miniPlayer]
        shot("13-minireproductor", anchor: mini)
        if tap(mini, named: "mini reproductor") {
            shot("14-reproductor-portada", anchor: element("Cerrar reproductor"))
            let videoSwitch = byIdentifier("openfy.video.toggle")
            let lyricsButton = app.buttons["Letras"]
            if videoSwitch.waitForExistence(timeout: 5), lyricsButton.exists {
                XCTAssertLessThan(videoSwitch.frame.midX, lyricsButton.frame.midX)
                XCTAssertEqual(videoSwitch.frame.midY, lyricsButton.frame.midY, accuracy: 6)
                XCTAssertGreaterThan(videoSwitch.frame.midY, app.windows.firstMatch.frame.midY)
            } else {
                failRequired("Falta el cambio a vídeo junto a Letras")
            }
            let cover = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            cover.press(
                forDuration: 0.1, thenDragTo: cover.withOffset(CGVector(dx: 0, dy: 35)),
                withVelocity: .slow, thenHoldForDuration: 0.3
            )
            XCTAssertTrue(waitUntil({ element("Cerrar reproductor").isHittable }), "Un arrastre corto cerró el reproductor")
            if tapLabel("Letras") {
                if waitUntil({ app.buttons["Letras"].isSelected }) {
                    shot("15-reproductor-letras", anchor: app.descendants(matching: .any)["openfy.player.lyrics"])
                } else {
                    failRequired("Letras no quedó seleccionada")
                }
            }
            if tapLabel("Cola") {
                if waitUntil({ app.buttons["Cola"].isSelected }) {
                    shot("16-reproductor-cola", anchor: app.descendants(matching: .any)["openfy.player.queue"])
                } else {
                    failRequired("Cola no quedó seleccionada")
                }
            }
            if tapLabel("Opciones de la canción") {
                shot("17-reproductor-menu", anchor: element("Abrir ecualizador"))
            }
        }

        // 8. Expanded player with long title
        launch(extraArguments: ["-openfyScreenshotLongTitle"])
        let longMini = app.buttons[ShellID.miniPlayer]
        if tap(longMini, named: "mini reproductor con título largo") {
            shot(
                "19-reproductor-titulo-largo",
                anchor: element("Flower In A Hurricane [From GTAVI: Original Score]")
            )
            captureBigPicture()
        }

        // 9. Isolated artist walkthrough with wide banner photo and long title
        launch(extraArguments: ["-openfyScreenshotArtist"])
        shot("25-artista-ancho", anchor: app.staticTexts["openfy.artist.loadedTitle"])
        let artistContent = app.descendants(matching: .any).matching(identifier: "openfy.artist.content").firstMatch
        requireWithinWidth(artistContent, named: "Contenido del artista con foto panorámica")
        requireWithinWidth(app.staticTexts["openfy.artist.loadedTitle"], named: "Nombre del artista")
        for action in ["Reproducir", "Aleatorio"] {
            requireWithinWidth(app.buttons[action].firstMatch, named: "\(action) en artista")
        }
        let artistClip = app.buttons["openfy.artist.video.fixtureW001"]
        let viewport = app.windows.firstMatch.frame
        func visibleArtistClip() -> Bool {
            guard artistClip.exists, artistClip.isHittable else { return false }
            let frame = artistClip.frame
            return !frame.isEmpty && frame.minY > viewport.minY + 60 && frame.maxY < viewport.maxY - 140
        }
        // Vary the starting point to avoid repeating a drag on the same swipeable song row.
        let starts: [CGFloat] = [0.80, 0.41, 0.72, 0.53, 0.76, 0.36]
        let artistMini = app.buttons[ShellID.miniPlayer]
        for attempt in 0..<12 {
            if visibleArtistClip() { break }
            // Dragging up from the mini player opens the full player, and it sits higher
            // when the dock does not compact (Minimal). Start every drag above it.
            let ceiling = artistMini.exists ? (artistMini.frame.minY - 40) / viewport.height : 1
            let fromY = min(starts[attempt % starts.count], ceiling)
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: fromY))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: max(0.16, fromY - 0.48)))
            start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0.1)
        }
        if visibleArtistClip() {
            XCTAssertTrue(artistClip.label.contains("2,4 M de vistas"))
            XCTAssertTrue(artistClip.label.contains("4:08"))
            shot("39-artista-videos", anchor: artistClip)
        } else {
            failRequired("El carrusel de vídeos no quedó visible en la página de artista")
        }

        launch(extraArguments: ["-openfyComponentGallery"])
        shot("27-componentes", anchor: app.staticTexts["Galería de componentes"])

        // 10. Remote album with multiple artist credits and locally seeded favorites.
        launch(extraArguments: ["-openfyScreenshotAlbum"])
        let albumTitle = app.staticTexts["openfy.album.loadedTitle"]
        shot("28-album", anchor: albumTitle)
        requireWithinWidth(albumTitle, named: "Título del álbum")
        XCTAssertEqual(albumTitle.label, "Horizontes del Norte")

        launch(extraArguments: ["-openfyScreenshotFavorites"])
        if tapTab(ShellID.tabLibrary, named: "Biblioteca"),
           tap(byIdentifier("openfy.library.favorites"), named: "Tus favoritas en Biblioteca") {
            shot("29-favoritas", anchor: app.navigationBars["Tus favoritas"])
            requireWithinWidth(app.navigationBars["Tus favoritas"], named: "Cabecera de Tus favoritas")
        }

        // 11. Exercise the real search-to-player route, using the bundled simulator clip.
        launch(extraArguments: ["-openfyScreenshotVideos"])
        if tapTab(ShellID.tabSearch, named: "Buscar") {
            let videos = app.buttons["openfy.search.videos"]
            let categories = app.descendants(matching: .any).matching(identifier: "openfy.search.categories").firstMatch
            let videosVisible: Bool = {
                guard categories.waitForExistence(timeout: 8) else { return false }
                let window = app.windows.firstMatch
                func isVisible() -> Bool {
                    guard window.exists, categories.exists, videos.exists else { return false }
                    let frame = videos.frame
                    let windowFrame = window.frame
                    let categoriesFrame = categories.frame
                    guard !frame.isEmpty, !windowFrame.isEmpty, !categoriesFrame.isEmpty else { return false }
                    let center = CGPoint(x: frame.midX, y: frame.midY)
                    return frame.minX >= windowFrame.minX && frame.maxX <= windowFrame.maxX
                        && windowFrame.contains(center) && categoriesFrame.contains(center)
                }
                for _ in 0..<12 {
                    if waitUntil(timeout: 1, { isVisible() }) { return true }
                    guard window.exists, categories.exists, videos.exists else { continue }
                    let windowFrame = window.frame
                    let frame = videos.frame
                    guard !windowFrame.isEmpty, !frame.isEmpty else { continue }
                    let y = (frame.midY - windowFrame.minY) / windowFrame.height
                    guard y >= 0, y <= 1 else { continue }
                    let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: y))
                    let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: y))
                    start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.12)
                }
                return waitUntil(timeout: 1, { isVisible() })
            }()
            if !videosVisible {
                failRequired("El botón Vídeos no quedó visible en el carrusel de categorías")
            } else if tap(videos, named: "Vídeos en Buscar"),
               tapLabel("Buscar The Weeknd") {
                let clip = app.buttons["openfy.search.video.4NRXx6U8ABQ"]
                if waitUntil({ videos.exists && videos.isSelected && clip.exists && clip.isHittable }) {
                    XCTAssertTrue(clip.label.contains("The Weeknd · 12 M de vistas"))
                    XCTAssertTrue(clip.label.contains("3:30"))
                    shot("38-buscar-videos", anchor: clip)
                    if tap(clip, named: "Blinding Lights en Vídeos") {
                        let frame = app.descendants(matching: .any).matching(identifier: "openfy.video.playing").firstMatch
                        if waitUntil(timeout: 20, { frame.exists && !frame.frame.isEmpty }) {
                            shot("40-reproductor-video", anchor: frame)
                            requireWithinWidth(frame, named: "Fotograma del vídeo")
                            XCTAssertEqual(frame.frame.width, app.windows.firstMatch.frame.width, accuracy: 2)
                            XCTAssertEqual(frame.frame.height, frame.frame.width * 9 / 16, accuracy: 2)
                            if theme == "glass", mode == "dark" {
                                defer { XCUIDevice.shared.orientation = .portrait }
                                let captions = app.buttons["Subtítulos"]
                                XCTAssertTrue(tap(captions, named: "Activar subtítulos del vídeo"))
                                XCTAssertTrue(app.staticTexts["Baila la ciudad"].waitForExistence(timeout: 5))
                                XCUIDevice.shared.orientation = .landscapeLeft
                                XCTAssertTrue(waitUntil(timeout: 20) {
                                    let bounds = app.windows.firstMatch.frame
                                    return bounds.width > bounds.height && frame.exists
                                        && frame.frame.width >= bounds.width - 2 && frame.frame.height >= bounds.height - 2
                                })
                                XCTAssertTrue(landscapeShot("64-video-horizontal"))
                                XCTAssertTrue(app.buttons["openfy.video.toggle"].isHittable)
                                XCTAssertTrue(app.buttons["openfy.bigPicture.queue"].isHittable)
                                let closeQueue = app.buttons["openfy.video.queue.close"]
                                XCTAssertTrue(tap(app.buttons["openfy.bigPicture.queue"], named: "Mostrar la cola horizontal"))
                                XCTAssertTrue(waitUntil { closeQueue.exists && closeQueue.isHittable })
                                XCTAssertTrue(landscapeShot("68-video-cola-horizontal"))
                                XCTAssertTrue(tap(closeQueue, named: "Ocultar la cola horizontal"))
                                XCTAssertTrue(tap(app.buttons["openfy.video.exitFullscreen"], named: "Salir de pantalla completa"))
                                XCTAssertTrue(waitUntil { frame.exists && app.windows.firstMatch.frame.width < app.windows.firstMatch.frame.height })
                                XCTAssertTrue(tap(app.buttons["openfy.video.queue"], named: "Mostrar la cola vertical"))
                                XCTAssertTrue(waitUntil { closeQueue.exists && closeQueue.isHittable })
                                shot("69-video-cola", anchor: closeQueue)
                                XCTAssertTrue(tap(closeQueue, named: "Ocultar la cola vertical"))
                                XCTAssertTrue(tap(app.buttons["openfy.video.toggle"], named: "Volver a canción"))
                                XCTAssertTrue(waitUntil { !frame.exists })
                                shot("70-cancion-regreso", anchor: app.buttons["openfy.video.toggle"])
                                XCTAssertTrue(tap(app.buttons["openfy.video.toggle"], named: "Volver a vídeo"))
                                XCTAssertTrue(waitUntil(timeout: 20) { frame.exists })
                                shot("67-video-regreso", anchor: frame)
                            }
                        } else {
                            failRequired("El vídeo elegido no mostró su primer fotograma")
                        }
                    }
                } else {
                    failRequired("Faltan la categoría Vídeos seleccionada o su primer resultado")
                }
            }
        }
    }
}

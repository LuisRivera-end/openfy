import XCTest

final class ScreenshotTests: XCTestCase {
    private enum ShellID {
        static let tabBar = "openfy.shell.tabBar"
        static let tabHome = "openfy.shell.tab.home"
        static let tabSearch = "openfy.shell.tab.search"
        static let tabLibrary = "openfy.shell.tab.library"
        static let tabDownloads = "openfy.shell.tab.downloads"
        static let settingsButton = "openfy.shell.settings"
        static let pageHeaderTitle = "openfy.pageHeader.title"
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

        func launch(extraArguments: [String] = []) {
            app.terminate()
            app.launchArguments = baseArguments + extraArguments
            app.launch()
        }

        func failRequired(_ description: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTFail("Captura obligatoria ausente (\(theme), \(mode)): \(description)", file: file, line: line)
        }

        func element(_ label: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        }

        func pageTitle(_ title: String) -> XCUIElement {
            app.staticTexts.matching(identifier: ShellID.pageHeaderTitle)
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
            guard candidate.waitForExistence(timeout: 8), candidate.isHittable else {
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
            tap(byIdentifier(identifier), named: "pestaña \(name) (\(identifier))", file: file, line: line)
        }

        @discardableResult
        func openSettings(file: StaticString = #filePath, line: UInt = #line) -> Bool {
            tap(byIdentifier(ShellID.settingsButton), named: "Ajustes (\(ShellID.settingsButton))", file: file, line: line)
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

        // 1. Home + scrolled Home (tab bar compaction) + Search + Search keyboard
        launch()
        requireMiniPlayer(context: "Inicio")
        shot("01-inicio", anchor: pageTitle("Inicio"))
        app.swipeUp()
        XCTAssertTrue(pageTitle("Inicio").waitForExistence(timeout: 8))
        shot("02-inicio-desplazado", anchor: byIdentifier(ShellID.tabBar))
        if tapTab(ShellID.tabSearch, named: "Buscar") {
            shot("03-buscar-recientes", anchor: containing("Junior H"))
            let field = app.searchFields.firstMatch
            if tap(field, named: "campo de búsqueda") {
                field.typeText("Junior")
                shot("04-buscar-teclado", anchor: field)
            }
        }

        // 2. Library + Filters + scrolled Library end
        launch()
        if tapTab(ShellID.tabLibrary, named: "Biblioteca") {
            requireMiniPlayer(context: "Biblioteca")
            shot("05-biblioteca", anchor: app.navigationBars["Biblioteca"])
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
                shot("18-biblioteca-final", anchor: list)
            } else {
                failRequired("18-biblioteca-final")
            }
        }

        // 3. Playlist detail ("GYM")
        launch()
        if tapTab(ShellID.tabLibrary, named: "Biblioteca"),
           tapLabel("Listas"),
           tap(containing("GYM"), named: "GYM") {
            shot("07-lista", anchor: element("GYM"))
        }

        // 4. Most played ("Más reproducidas" — Phase 1 integrates before Phase 2)
        launch()
        if tapTab(ShellID.tabLibrary, named: "Biblioteca"),
           tap(containing("Más reproducidas"), named: "Más reproducidas") {
            shot("08-mas-reproducidas", anchor: app.navigationBars["Más reproducidas"])
        }

        // 5. Downloads + Settings (via shell gear) + Equalizer
        launch()
        if tapTab(ShellID.tabDownloads, named: "Descargas") {
            shot("09-descargas", anchor: pageTitle("Descargas"))
            if openSettings() {
                shot("10-ajustes", anchor: pageTitle("Ajustes"))
                if tap(containing("Ecualizador,"), named: "Ecualizador") {
                    shot("11-ecualizador", anchor: app.navigationBars["Ecualizador"])
                }
            }
        }

        // 6. Personalization with mini player visible (top + scrolled bottom)
        launch()
        if openSettings(),
           tap(containing("Tema y colores"), named: "Tema y colores") {
            requireMiniPlayer(context: "Personalización")
            shot("12-personalizacion", anchor: app.navigationBars["Personalización"])
            app.swipeUp()
            app.swipeUp()
            requireMiniPlayer(context: "Personalización al final")
            shot("26-personalizacion-final", anchor: byIdentifier(ShellID.miniPlayer))
        }

        // 7. Mini player + Expanded player (cover, lyrics, queue, song options)
        launch()
        let mini = app.buttons[ShellID.miniPlayer]
        shot("13-minireproductor", anchor: mini)
        if tap(mini, named: "mini reproductor") {
            shot("14-reproductor-portada", anchor: element("Cerrar reproductor"))
            if tapLabel("Letras") { shot("15-reproductor-letras", anchor: element("Letras")) }
            if tapLabel("Cola") { shot("16-reproductor-cola", anchor: element("Cola")) }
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
        }

        // 9. Isolated artist walkthrough with wide banner photo and long title
        launch(extraArguments: ["-openfyScreenshotArtist"])
        shot("25-artista-ancho", anchor: app.staticTexts["openfy.artist.loadedTitle"])

        launch(extraArguments: ["-openfyComponentGallery"])
        shot("27-componentes", anchor: app.staticTexts["Galería de componentes"])
    }
}

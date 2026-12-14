import XCTest

final class ScreenshotTests: XCTestCase {
    func testGlassClaro() { captureAll(theme: "glass", mode: "light") }
    func testClasicoClaro() { captureAll(theme: "classic", mode: "light") }
    func testGlassOscuro() { captureAll(theme: "glass", mode: "dark") }
    func testClayClaro() { captureAll(theme: "clay", mode: "light") }
    func testMinimalClaro() { captureAll(theme: "minimal", mode: "light") }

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
        let arguments = ["-openfyScreenshots", "YES", "-openfyTheme", theme, "-openfyMode", mode, "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        func launch(longTitle: Bool = false) {
            app.terminate()
            app.launchArguments = arguments + (longTitle ? ["-openfyScreenshotLongTitle"] : [])
            app.launch()
        }
        func missing(_ description: String) {
            print("Captura omitida (\(theme), \(mode)): \(description)")
            XCTContext.runActivity(named: "Captura omitida: \(description)") { activity in
                let attachment = XCTAttachment(string: "No se encontró o no estaba accesible: \(description)")
                attachment.name = "ausente-\(theme)-\(mode)"
                attachment.lifetime = .keepAlways
                activity.add(attachment)
            }
        }
        func element(_ label: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        func containing(_ text: String) -> XCUIElement {
            let predicate = NSPredicate(format: "label CONTAINS %@", text)
            let button = app.buttons.matching(predicate).firstMatch
            if button.waitForExistence(timeout: 3) { return button }
            return app.descendants(matching: .any).matching(predicate).firstMatch
        }
        @discardableResult func tap(_ candidate: XCUIElement, named name: String) -> Bool {
            guard candidate.waitForExistence(timeout: 6), candidate.isHittable else {
                missing(name)
                return false
            }
            candidate.tap()
            return true
        }
        @discardableResult func tapLabel(_ label: String) -> Bool {
            tap(element(label), named: label)
        }
        func shot(_ name: String, anchor: XCUIElement) {
            guard anchor.waitForExistence(timeout: 6) else {
                missing(name)
                return
            }
            sleep(2)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "\(name)-\(theme)-\(mode)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func tab(_ label: String) -> Bool {
            let item = app.tabBars.buttons[label]
            if item.waitForExistence(timeout: 5), item.isHittable { item.tap(); return true }
            return tapLabel(label)
        }

        launch()
        shot("01-inicio", anchor: element("Inicio"))
        app.swipeUp()
        shot("02-inicio-desplazado", anchor: element("Inicio"))
        if tab("Buscar") {
            shot("03-buscar-recientes", anchor: element("Junior H"))
            let field = app.searchFields.firstMatch
            if tap(field, named: "campo de búsqueda") {
                field.typeText("Junior")
                shot("04-buscar-teclado", anchor: field)
            }
        }

        launch()
        if tab("Biblioteca") {
            shot("05-biblioteca", anchor: element("Biblioteca"))
            if tapLabel("Filtros y orden") {
                shot("06-filtros", anchor: element("Filtros y orden"))
                _ = tapLabel("Aplicar")
            }
            let list = app.tables.firstMatch
            if list.waitForExistence(timeout: 6) {
                for _ in 0..<15 { list.swipeUp() }
                shot("18-biblioteca-final", anchor: list)
            } else {
                missing("Biblioteca al final")
            }
        }
        launch()
        if tab("Biblioteca"), tapLabel("Listas"), tapLabel("GYM") {
            shot("07-lista", anchor: element("GYM"))
        }
        launch()
        if tab("Biblioteca"), tap(containing("Más reproducidas"), named: "Más reproducidas") {
            shot("08-mas-escuchadas", anchor: app.navigationBars["Más escuchadas"])
        }
        launch()
        if tab("Descargas") { shot("09-descargas", anchor: element("Descargas")) }
        if tab("Ajustes") {
            shot("10-ajustes", anchor: element("Ajustes"))
            if tap(containing("Ecualizador,"), named: "Ecualizador") {
                shot("11-ecualizador", anchor: app.navigationBars["Ecualizador"])
            }
        }
        launch()
        if tab("Ajustes"), tap(containing("Tema y colores"), named: "Tema y colores") {
            shot("12-personalizacion", anchor: app.navigationBars["Personalización"])
        }
        launch()
        let mini = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Blinding Lights,")).firstMatch
        shot("13-minireproductor", anchor: mini)
        if tap(mini, named: "mini reproductor") {
            shot("14-reproductor-portada", anchor: element("Cerrar reproductor"))
            if tapLabel("Letras") { shot("15-reproductor-letras", anchor: element("Letras")) }
            if tapLabel("Cola") { shot("16-reproductor-cola", anchor: element("Cola")) }
            if tapLabel("Opciones de la canción") {
                shot("17-reproductor-menu", anchor: element("Abrir ecualizador"))
            }
        }
        launch(longTitle: true)
        let longMini = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Flower In A Hurricane")).firstMatch
        if tap(longMini, named: "mini reproductor con título largo") {
            shot("19-reproductor-titulo-largo", anchor: element("Flower In A Hurricane [From GTAVI: Original Score]"))
        }
    }
}

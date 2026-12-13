import XCTest

final class ScreenshotTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    func testGlassClaro() { captureAll(theme: "glass", mode: "light") }
    func testClasicoClaro() { captureAll(theme: "classic", mode: "light") }
    func testGlassOscuro() { captureAll(theme: "glass", mode: "dark") }
    func testClayClaro() { captureAll(theme: "clay", mode: "light") }

    private func captureAll(theme: String, mode: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-openfyScreenshots", "YES", "-openfyTheme", theme, "-openfyMode", mode, "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        func launch() { app.terminate(); app.launch() }
        func element(_ label: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        @discardableResult func tap(_ label: String) -> Bool {
            let candidate = element(label)
            guard candidate.waitForExistence(timeout: 8), candidate.isHittable else {
                XCTFail("No se encontr? el control accesible: \(label)")
                return false
            }
            candidate.tap()
            return true
        }
        func shot(_ name: String, anchor: XCUIElement) {
            guard anchor.waitForExistence(timeout: 8) else {
                XCTFail("No se encontr? la vista para \(name)")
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
            return tap(label)
        }

        launch()
        shot("01-inicio", anchor: element("Inicio"))
        app.swipeUp()
        shot("02-inicio-desplazado", anchor: element("Inicio"))
        if tab("Buscar") {
            shot("03-buscar-recientes", anchor: element("Junior H"))
            let field = app.searchFields.firstMatch
            if field.waitForExistence(timeout: 8) {
                field.tap(); field.typeText("Junior")
                shot("04-buscar-teclado", anchor: field)
            } else { XCTFail("No se encontr? el campo de b?squeda") }
        }

        launch()
        if tab("Biblioteca") {
            shot("05-biblioteca", anchor: element("Biblioteca"))
            if tap("Filtros y orden") {
                shot("06-filtros", anchor: element("Filtros y orden"))
                _ = tap("Aplicar")
            }
            if tap("Listas"), tap("GYM") { shot("07-lista", anchor: element("GYM")) }
        }
        launch()
        if tap("M?s escuchadas, Tu resumen") { shot("08-mas-escuchadas", anchor: element("M?s escuchadas")) }
        launch()
        if tab("Descargas") { shot("09-descargas", anchor: element("Descargas")) }
        if tab("Ajustes") {
            shot("10-ajustes", anchor: element("Ajustes"))
            let eq = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ecualizador,")).firstMatch
            if eq.waitForExistence(timeout: 5), eq.isHittable {
                eq.tap(); shot("11-ecualizador", anchor: element("Ecualizador"))
            } else { XCTFail("No se encontr? Ecualizador") }
        }
        launch()
        if tab("Ajustes") {
            let appearance = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tema y colores,")).firstMatch
            if appearance.waitForExistence(timeout: 5), appearance.isHittable {
                appearance.tap(); shot("12-personalizacion", anchor: element("Personalizaci?n"))
            } else { XCTFail("No se encontr? Tema y colores") }
        }
        launch()
        let mini = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Blinding Lights,")).firstMatch
        shot("13-minireproductor", anchor: mini)
        if mini.exists && mini.isHittable {
            mini.tap()
            shot("14-reproductor-portada", anchor: element("Cerrar reproductor"))
            if tap("Letras") { shot("15-reproductor-letras", anchor: element("Letras")) }
            if tap("Cola") { shot("16-reproductor-cola", anchor: element("Cola")) }
            if tap("Opciones de la canci?n") { shot("17-reproductor-menu", anchor: element("Opciones de la canci?n")) }
        } else { XCTFail("No se encontr? el mini reproductor") }
    }
}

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
            XCTAssertTrue(search.isSelected && search.isHittable, line: line)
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
        XCTAssertTrue(artist.waitForExistence(timeout: 8))
        tap(app.navigationBars.buttons.firstMatch)
        XCTAssertTrue(app.searchFields["openfy.search.field"].waitForExistence(timeout: 8))
        XCTAssertFalse(artist.exists)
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

    }
}

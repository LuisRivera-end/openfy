import XCTest

/// The walkthroughs of `videos.md` that run on the Mac alone and without the network, one video each.
/// V07 needs a real stream; V15 and V16 need a second device.
final class TourTests: TourCase {
    func testV01() {
        launch("V01", library: 0)
        step("Primer arranque", expect: "Ventana principal con la biblioteca vacía", rows: "F001") {
            exists("openfy.mac.window")
        }
        step("Biblioteca vacía", expect: "Estado vacío con importar", rows: "F020") {
            click("openfy.mac.sidebar.library") && exists("openfy.mac.toolbar.import")
        }
        step("Favoritas vacías", expect: "Estado vacío", rows: "F030") { click("openfy.mac.sidebar.favorites") }
        step("Descargas vacías", expect: "Estado vacío", rows: "F035") { click("openfy.mac.sidebar.downloads") }
        step("Dispositivos", expect: "Opciones para vincular", rows: "F110") {
            settings("devices") && exists("openfy.mac.settings.devices")
        }
        finish()
    }

    func testV02() {
        launch("V02", library: 50)
        step("Inicio", expect: "Secciones de inicio", rows: "F010") {
            !element("openfy.mac.toolbar.search.dropdown").exists && click("openfy.mac.sidebar.home")
        }
        step("Buscar escribiendo", expect: "Sugerencias y recientes", rows: "F015") {
            guard click("openfy.mac.toolbar.search") else { return false }
            element("openfy.mac.toolbar.search").typeText("marea")
            return exists("openfy.mac.toolbar.search.dropdown")
                && app.descendants(matching: .any)["Buscar marea alta en vivo"].firstMatch.waitForExistence(timeout: 5)
        }
        step("Confirmar la búsqueda", expect: "Resultados o aviso sin red", rows: "F016") {
            key(.return)
            return true
        }
        step("Reproducir desde la biblioteca", expect: "Suena la primera canción", rows: "F040") {
            click("openfy.mac.sidebar.library") && playSong(1)
                && exists("openfy.mac.player.floating")
        }
        finish()
    }

    func testV03() {
        launch("V03", library: 5_000)
        step("Abrir la biblioteca de 5000", expect: "Lista completa sin esperas", rows: "F020") {
            click("openfy.mac.sidebar.library") && exists("openfy.library.sections")
        }
        step("Desplazar rápido", expect: "Sin tirones ni huecos", rows: "F021") {
            scroll(15, by: -900)
            scroll(15, by: 900)
            return true
        }
        step("Seleccionar varias", expect: "Selección múltiple visible", rows: "F022") {
            guard let first = song(1) else { return false }
            first.click()
            guard let third = song(3) else { return false }
            XCUIElement.perform(withKeyModifiers: .shift) { third.click() }
            return true
        }
        step("Más reproducidas", expect: "Ranking con datos", rows: "F033") {
            key(.escape)
            return click("openfy.mac.sidebar.mostPlayed")
        }
        finish()
    }

    func testV04() {
        launch("V04", library: 50)
        step("Abrir la playlist GYM", expect: "Canciones de la playlist", rows: "F025") {
            click("openfy.mac.sidebar.playlist.screenshot-gym")
        }
        step("Desplazar la playlist", expect: "Encabezado que se compacta", rows: "F026") {
            scroll(8, by: -200)
            scroll(8, by: 200)
            return true
        }
        step("Abrir la otra playlist", expect: "Cambia sin parpadeos", rows: "F025") {
            click("openfy.mac.sidebar.playlist.screenshot-manejar")
        }
        step("Menú contextual", expect: "Menú de la canción", rows: "F027") {
            guard let row = song() else { return false }
            row.rightClick()
            rest(1)
            key(.escape)
            return true
        }
        step("Atrás y adelante", expect: "Historial, Biblioteca y otra vez Historial", rows: "F005") {
            guard click("openfy.mac.sidebar.history") else { return false }
            rest(1.5)
            key("[", .command)
            guard exists("openfy.library.sections") else { return false }
            rest(1.5)
            key("]", .command)
            return element("openfy.library.sections").waitForNonExistence(timeout: 5)
        }
        finish()
    }

    func testV05() {
        launch("V05", library: 50)
        step("Reproducir", expect: "Miniatura flotante sonando", rows: "F040") {
            click("openfy.mac.sidebar.library") && playSong(1)
                && exists("openfy.mac.player.floating")
        }
        step("Ampliar", expect: "Reproductor ampliado", rows: "F050") {
            menu("Reproductor ampliado") && exists("openfy.expandedPlayer")
        }
        step("Letra por palabra", expect: "La palabra activa avanza", rows: "F055") {
            exists("openfy.player.lyrics", timeout: 5)
        }
        step("Cola", expect: "Cola visible", rows: "F060") {
            click("openfy.expandedPlayer.queue") && exists("openfy.player.queue")
        }
        step("Volumen y silencio", expect: "El control sigue al atajo", rows: "F045") {
            key(.downArrow, .command)
            key(.downArrow, .command)
            key("m")
            rest(1)
            key("m")
            key(.upArrow, .command)
            return true
        }
        step("Avanzar y cambiar de canción", expect: "Progreso, portada y título cambian", rows: "F041") {
            key(.rightArrow, .shift)
            rest(1)
            key(.rightArrow, .command)
            return keepsPlaying()
        }
        step("Cerrar el ampliado", expect: "Vuelve a la biblioteca", rows: "F050") {
            click("openfy.expandedPlayer.close") && exists("openfy.mac.player.floating")
                && element("openfy.expandedPlayer").waitForNonExistence(timeout: 5)
        }
        finish()
    }

    func testV06() {
        launch("V06", library: 50, extra: ["-openfyTrackSeconds", "20",
                                           "-openfy.mix.transitionMode.v1", "crossfade"])
        step("Reproducir con crossfade", expect: "Miniatura sonando", rows: "F064") {
            click("openfy.mac.sidebar.library") && playSong(1)
                && menu("Reproductor ampliado")
                // As on iPhone, the scene belongs to the cover: the lyrics panel hides it.
                && click("openfy.expandedPlayer.lyrics")
                && element("openfy.player.lyrics").waitForNonExistence(timeout: 5)
        }
        for (name, layout) in [("en pareja", "pair"), ("en diagonal", "diagonal"), ("apilado", "stacked")] {
            step("Cruce \(name)", expect: "Escena de cruce y relevo de portadas", rows: "F065") {
                send(["cmd": "layout", "value": layout])
                // Longer than one 20 s track, so each layout shows a whole transition.
                rest(21)
                return keepsPlaying()
            }
        }
        step("Cruce en ventana mínima", expect: "Disposición compacta", rows: "F065") {
            send(["cmd": "resize", "value": "860x600"])
            rest(21)
            return keepsPlaying()
        }
        finish()
    }

    func testV08() {
        launch("V08", library: 50)
        step("Reproducir", expect: "Miniatura sonando", rows: "F040") {
            click("openfy.mac.sidebar.library") && playSong(1)
        }
        step("Abrir Big Picture", expect: "Vista clásica a pantalla completa", rows: "F070") {
            key("b")
            return exists("openfy.bigPicture.window")
        }
        step("Letra", expect: "Letra por palabra", rows: "F071") {
            exists("openfy.bigPicture.classic.lyrics", timeout: 5)
        }
        step("Reposo", expect: "Controles ocultos", rows: "F072") {
            rest(8)
            return true
        }
        step("Salir", expect: "Vuelve a la ventana principal", rows: "F070") {
            // The first one leaves full screen and the second closes the window.
            key(.escape)
            rest(3)
            key(.escape)
            return element("openfy.bigPicture.window").waitForNonExistence(timeout: 8)
                && exists("openfy.mac.window", timeout: 10)
        }
        finish()
    }

    func testV09() {
        launch("V09", library: 50)
        step("Reproducir y abrir Big Picture", expect: "Pantalla completa", rows: "F073") {
            guard click("openfy.mac.sidebar.library"), playSong(1) else { return false }
            key("b")
            return exists("openfy.bigPicture.window")
        }
        let scenes = ["aurora", "relief", "contours", "nebula", "prism", "horizon", "caustics", "orbit", "velvet",
                      "polar-crown", "sky-lanterns", "dune-sea", "ink-valley", "silver-minimal", "pulse-tunnel",
                      "tidal-map", "spiral-galaxy", "pulsar", "rose-window", "glass-city", "liquid-neon",
                      "solar-highway", "midnight-beacon", "cosmic-eclipse", "jellyfish", "lotus-pond",
                      "crystal-ocean", "binary-suns", "space-station", "silk-rose", "cinema-noir"]
        for depth in ["2d", "3d"] {
            for scene in scenes {
                step("Escena \(scene) \(depth)", expect: "La escena dibuja", rows: "F074") {
                    send(["cmd": "scene", "value": "\(scene):\(depth)"])
                    // The first one also loads the page.
                    rest(scene == scenes[0] && depth == "2d" ? 6 : 1.5)
                    // WebGL is black in the recording: WebKit's snapshot is what gets reviewed.
                    send(["cmd": "snapshot", "value": "\(scene)-\(depth)"])
                    return exists("openfy.bigPicture.scenes", timeout: 5)
                }
            }
        }
        step("Editor de Escenas", expect: "Pestañas Escenas, Color y Estilo", rows: "F076") {
            key(.escape)
            guard settings("scenes") else { return false }
            // The editor is a web page: the recording has to reach its tabs.
            rest(8)
            return true
        }
        finish()
    }

    func testV10() {
        launch("V10", library: 50)
        step("Más reproducidas", expect: "Tarjeta de Recap", rows: "F080") {
            click("openfy.mac.sidebar.mostPlayed")
        }
        step("Abrir el Recap", expect: "Historia en su ventana", rows: "F081") {
            let open = app.buttons.matching(identifier: "openfy.recap.open").firstMatch
            guard open.waitForExistence(timeout: 10), open.isHittable else { return false }
            open.click()
            return exists("openfy.recap.story", timeout: 15)
        }
        step("Recorrer el Recap", expect: "Las diapositivas avanzan", rows: "F082") {
            for _ in 0..<8 {
                key(.rightArrow)
                rest(2.5)
            }
            return true
        }
        step("Retroceder dos tarjetas", expect: "Pasa por la anterior y se queda en la de antes", rows: "F082") {
            key(.leftArrow)
            rest(2)
            key(.leftArrow)
            return true
        }
        step("Salir", expect: "Se cierra la ventana", rows: "F081") {
            key(.escape)
            return element("openfy.recap.story").waitForNonExistence(timeout: 8)
        }
        finish()
    }

    func testV11() {
        launch("V11", library: 50)
        // The song keeps playing, so the table, the sidebar and the player change with their active states on screen.
        step("Cambiar de tema en Biblioteca", expect: "Todo cambia a la vez, sin restos del anterior", rows: "F080") {
            guard click("openfy.mac.sidebar.library"), playSong(1) else { return false }
            rest(1)
            for style in ["classic", "glass", "clay", "minimal"] {
                for mode in ["light", "dark"] {
                    send(["cmd": "theme", "value": "\(style) \(mode) -"])
                    rest(1.2)
                }
            }
            return true
        }
        step("Cambiar de color", expect: "Acentos, texto y fondos con el color nuevo", rows: "F080") {
            for theme in ["glass light coral", "glass dark teal", "clay light coral", "minimal dark teal"] {
                send(["cmd": "theme", "value": theme])
                rest(1.2)
            }
            return true
        }
        step("Cambiar de tema en Inicio", expect: "Tarjetas y portadas cambian a la vez", rows: "F080") {
            guard click("openfy.mac.sidebar.home") else { return false }
            for style in ["classic", "glass", "clay", "minimal"] {
                send(["cmd": "theme", "value": "\(style) light -"])
                rest(1.2)
                send(["cmd": "theme", "value": "\(style) dark -"])
                rest(1.2)
            }
            // The pages that follow use the theme of this video, with its first color.
            for style in ["glass", "clay", "minimal"] { send(["cmd": "theme", "value": "\(style) - lilac"]) }
            send(["cmd": "theme", "value": "\(theme.style) \(theme.mode) -"])
            rest(1.2)
            return true
        }
        for page in ["appearance", "playback", "equalizer", "lyrics", "library", "downloads", "devices",
                     "scenes", "mac", "shortcuts", "updates", "contact", "about"] {
            step("Ajustes: \(page)", expect: "La página completa, sin textos cortados", rows: "F090") {
                guard settings(page) else { return false }
                guard page == "scenes" else { return true }
                // A virtual machine without a GPU needs several seconds for the editor.
                let loaded = app.descendants(matching: .any)["Cargando estudio de escenas"].firstMatch
                    .waitForNonExistence(timeout: 30)
                rest(2)
                return loaded
            }
        }
        finish()
    }

    func testV12() {
        launch("V12", library: 50)
        step("Contacto", expect: "Formulario con vista previa", rows: "F095") {
            guard settings("contact") else { return false }
            rest(1.5)
            scroll(6, by: -300)
            let preview = app.buttons["Ver qué se envía"].firstMatch
            guard preview.waitForExistence(timeout: 5), preview.isHittable else { return false }
            preview.click()
            rest(3)
            key(.escape)
            return true
        }
        step("Acerca de", expect: "Versión, novedades y registros", rows: "F096") { settings("about") }
        finish()
    }

    func testV13() {
        launch("V13", library: 50)
        for (name, identifier) in [("Inicio", "home"), ("Biblioteca", "library"), ("Favoritas", "favorites"),
                                   ("Descargas", "downloads"), ("Más reproducidas", "mostPlayed")] {
            step("Redimensionar \(name)", expect: "Nada se corta ni se superpone", rows: "F006") {
                guard click("openfy.mac.sidebar.\(identifier)") else { return false }
                for size in ["860x600", "1100x700", "1920x1080", "1440x900"] {
                    send(["cmd": "resize", "value": size])
                    rest(1)
                }
                return true
            }
        }
        step("Pantalla completa y volver", expect: "La composición se adapta", rows: "F006") {
            send(["cmd": "fullscreen"])
            rest(3)
            send(["cmd": "fullscreen"])
            rest(3)
            return true
        }
        finish()
    }

    func testV14() {
        launch("V14", library: 50)
        step("Atajo de buscar", expect: "Foco en la búsqueda", rows: "F007") {
            key("k", .command)
            return exists("openfy.mac.toolbar.search")
        }
        step("Lista de atajos", expect: "Página de atajos", rows: "F007") {
            key(.escape)
            return settings("shortcuts") && exists("openfy.mac.settings.shortcuts")
        }
        step("Minirreproductor", expect: "Aparece y se cierra", rows: "F100") {
            key("w", .command)
            guard click("openfy.mac.sidebar.library"), playSong(1) else { return false }
            key("m", [.command, .option])
            rest(3)
            key("m", [.command, .option])
            return true
        }
        step("Icono de la barra de menús", expect: "Reproductor en la barra", rows: "F101") {
            let item = app.statusItems.firstMatch
            guard item.waitForExistence(timeout: 5), item.isHittable else { return false }
            item.click()
            rest(3)
            item.click()
            return true
        }
        step("Menú de reproducción", expect: "La canción se pausa", rows: "F102") { menu("Pausar") }
        finish()
    }
}

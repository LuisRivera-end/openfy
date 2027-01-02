import SwiftUI
import XCTest
@testable import Openfy

final class MacSocialTests: XCTestCase {
    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("social-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: - Protected records

    func testStoreSealsEachRecord() throws {
        let root = folder()
        let store = SocialStore(root: root)
        XCTAssertNil(try store.access("read", name: "auth"))
        _ = try store.access("write", name: "auth", value: ["token": "secreto-de-prueba"])
        _ = try store.access("write", name: "media:a", value: "imagen")
        XCTAssertEqual((try store.access("read", name: "auth") as? [String: String])?["token"], "secreto-de-prueba")
        // Another start of the app opens the same records.
        XCTAssertEqual(try SocialStore(root: root).access("read", name: "media:a") as? String, "imagen")
        let files = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("social"), includingPropertiesForKeys: nil)
        for file in files {
            XCTAssertNil(try Data(contentsOf: file).range(of: Data("secreto-de-prueba".utf8)))
            XCTAssertFalse(file.lastPathComponent.contains("auth"))
        }
        let key = root.appendingPathComponent("social/key")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: key.path)[.posixPermissions] as? Int, 0o600)
        _ = try store.access("purge", name: "media:")
        XCTAssertNil(try store.access("read", name: "media:a"))
        XCTAssertNotNil(try store.access("read", name: "auth"))
        _ = try store.access("delete", name: "auth")
        XCTAssertNil(try store.access("read", name: "auth"))
        XCTAssertThrowsError(try store.access("purge", name: "auth"))
        XCTAssertThrowsError(try store.access("list", name: "auth"))
    }

    func testDamagedRecordReadsAsMissing() throws {
        let root = folder()
        let store = SocialStore(root: root)
        _ = try store.access("write", name: "auth", value: "dato")
        let files = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("social"), includingPropertiesForKeys: nil)
        let record = try XCTUnwrap(files.first { $0.lastPathComponent.hasPrefix("record-") })
        var bytes = try Data(contentsOf: record)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: record)
        XCTAssertNil(try store.access("read", name: "auth"))
    }

    func testStoreKeepsSeventyPictures() throws {
        let root = folder()
        let store = SocialStore(root: root)
        for index in 0..<(SocialStore.mediaLimit + 6) { _ = try store.access("write", name: "media:\(index)", value: index) }
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("social").path)
        XCTAssertEqual(files.filter { $0.hasPrefix("image-") }.count, SocialStore.mediaLimit)
    }

    func testCipherRejectsAnotherContext() throws {
        let key = Data(repeating: 7, count: 32), iv = Data(repeating: 9, count: 12)
        let sealed = try SocialRuntime.cipher(encrypt: true, key: key, iv: iv, context: Data("a".utf8), data: Data("catálogo".utf8))
        XCTAssertEqual(try SocialRuntime.cipher(encrypt: false, key: key, iv: iv, context: Data("a".utf8), data: sealed), Data("catálogo".utf8))
        XCTAssertThrowsError(try SocialRuntime.cipher(encrypt: false, key: key, iv: iv, context: Data("b".utf8), data: sealed))
    }

    func testOnlySecureAddresses() {
        XCTAssertNotNil(SocialNetwork.address("https://openfy.example/v1/sync", allowsLocal: false))
        for raw in ["http://openfy.example/v1/sync", "http://127.0.0.1:4188/v1/sync", "file:///etc/hosts", "https://a:b@openfy.example/"] {
            XCTAssertNil(SocialNetwork.address(raw, allowsLocal: false), raw)
        }
        XCTAssertNotNil(SocialNetwork.address("http://127.0.0.1:4188/v1/sync", allowsLocal: true))
        XCTAssertNil(SocialNetwork.address("http://openfy.example/v1/sync", allowsLocal: true))
    }

    // MARK: - Privacy in Discord, same cases as SocialTests.cs

    func testPrivateSelectionStaysHidden() {
        var selection = SocialSelection()
        selection.select("a", entry: "1")
        XCTAssertFalse(selection.withheld)
        selection.privacy(true, epoch: 1)
        XCTAssertTrue(selection.withheld)
        selection.privacy(false, epoch: 1)
        XCTAssertTrue(selection.withheld)
        selection.select("a", entry: "1")
        XCTAssertTrue(selection.withheld)
        selection.select("b", entry: "2")
        XCTAssertFalse(selection.withheld)
        // A private session that began and ended in another device.
        selection.privacy(false, epoch: 2)
        XCTAssertTrue(selection.withheld)
    }

    func testDiscordPermission() {
        func allowed(_ preference: Bool, _ signed: Bool, _ hidden: Bool, _ enabled: Bool, _ expires: Double, _ source: String) -> Bool {
            SocialSelection.discordAllowed(preference: preference, status: SocialStatus(signed: signed, hidden: hidden, enabled: enabled,
                                                                                         expires: expires), now: 2, source: source)
        }
        XCTAssertTrue(allowed(true, false, false, false, 0, "youtube"))
        XCTAssertFalse(allowed(true, true, false, false, 0, "youtube"))
        XCTAssertFalse(allowed(true, true, true, true, 4, "youtube"))
        XCTAssertFalse(allowed(true, true, false, true, 2, "youtube"))
        XCTAssertFalse(allowed(false, true, false, true, 4, "youtube"))
        XCTAssertFalse(allowed(true, true, false, true, 4, "local"))
        XCTAssertTrue(allowed(true, true, false, true, 4, "youtube"))
    }

    // MARK: - Views

    private func view(_ fields: [String: Any]) throws -> SocialView {
        var body: [String: Any] = ["route": "friends", "visit": 1]
        body.merge(fields) { $1 }
        return try JSONDecoder().decode(SocialView.self, from: JSONSerialization.data(withJSONObject: body))
    }

    func testPanelKeepsThePageBehind() throws {
        XCTAssertNil(try view([:]).page)
        XCTAssertTrue(try view(["route": "search", "base": "profile"]).showsProfile)
        XCTAssertTrue(try view(["route": "search", "base": "profile"]).showsPanel)
        XCTAssertEqual(try view(["route": "share"]).page, "mine")
        XCTAssertFalse(try view(["route": "edit"]).showsPanel)
        XCTAssertFalse(try view(["route": "edit"]).showsProfile)
    }

    @MainActor func testProfileColoursInEveryStyle() throws {
        let dark = ["--of-bg": "#1A2530", "--of-top": "#24506B", "--of-surface": "#22303D", "--of-lift": "#2D3E4E", "--text": "#FFFFFF",
                    "--of-muted": "#C1C4CA", "--of-hair": "#FFFFFF20", "--of-accent": "#39DF83", "--of-ink": "#081712", "colorScheme": "dark"]
        let light = ["--of-bg": "#F4ECD8", "--of-top": "#F8ECB6", "--of-surface": "#FFFFFF", "--of-lift": "#E6DDC8", "--text": "#000000",
                     "--of-muted": "#494E55", "--of-hair": "#00000022", "--of-accent": "#07683B", "--of-ink": "#fff", "colorScheme": "light"]
        for style in [ThemeStyle.classic, .glass, .minimal, .clay] {
            for theme in [dark, light] {
                let base = OpenfyColors.resolve(style: style, mode: .dark, colorScheme: .dark, selection: nil)
                let palette = try XCTUnwrap(SocialPalette.make(theme, base: base))
                XCTAssertEqual(palette.colors.style, style)
                if style != .clay {
                    XCTAssertEqual(palette.colors.isDark, theme["colorScheme"] == "dark")
                    XCTAssertEqual(SocialModel.hex(palette.colors.bg).uppercased(), theme["--of-bg"])
                    let panel = try XCTUnwrap(SocialPalette.make(theme, base: base, panel: true))
                    XCTAssertEqual(SocialModel.hex(panel.colors.accent).uppercased(), theme["--text"])
                    XCTAssertEqual(SocialModel.hex(panel.colors.onAccent).uppercased(), theme["--of-bg"])
                }
            }
        }
        XCTAssertNil(SocialPalette.make(["--of-bg": "red"], base: .resolve(style: .glass, mode: .dark, colorScheme: .dark, selection: nil)))
        XCTAssertEqual(SocialPalette.hex("#fff"), "#FFFFFF")
        XCTAssertNil(SocialPalette.hex("#12"))
    }

    func testOnlyTheSessionIsBundled() throws {
        let script = try XCTUnwrap(SocialModel.script)
        XCTAssertFalse(FileManager.default.fileExists(atPath: script.deletingLastPathComponent().appendingPathComponent("index.html").path))
    }

    /// The reader takes the same drawing that the form shows.
    @MainActor func testScannerReadsAPictureOfTheCode() throws {
        let value = SocialWire.prefix + String(repeating: "0a", count: 16)
        let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(value.utf8), "inputCorrectionLevel": "M"]))
        let code = try XCTUnwrap(filter.outputImage), side = Int(code.extent.width)
        var pixels = [UInt8](repeating: 255, count: side * side)
        CIContext().render(code, toBitmap: &pixels, rowBytes: side, bounds: code.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        // The generator adds one module of margin, which the form draws by itself.
        let size = side - 2
        let bits = (0..<size).flatMap { y in (0..<size).map { x in pixels[(y + 1) * side + x + 1] < 128 ? "1" : "0" } }.joined()
        let node = try XCTUnwrap(FormNode(["kind": "qr", "key": "qr", "label": "QR", "size": size, "bits": bits]))
        let renderer = ImageRenderer(content: FormQr(node: node).frame(width: 232))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("qr-" + UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: file)
        XCTAssertEqual(SocialScanner.code(in: file), value)
    }

    func testEveryTextIsTranslated() throws {
        let english = Locale(identifier: "en")
        for key in ["Amigos", "Encuentra a tu gente", "¿Cerrar sesión?", "La música\nde tu gente", "Última escucha · %@"] {
            XCTAssertNotEqual(AppearancePreferences.localized(key, locale: english), key)
        }
    }

    // MARK: - The whole path, with invented accounts on this machine

    @MainActor private func capture(_ window: NSWindow, _ name: String) async throws {
        try await Task.sleep(for: .milliseconds(450))
        typealias Shot = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
              let image = unsafeBitCast(symbol, to: Shot.self)(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/capturas-amigos")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png.write(to: folder.appendingPathComponent(name + ".png"))
    }

    @MainActor func testAccountProfileAndForms() async throws {
        // XCTest blames the last error thrown anywhere in the process, so the real one is reported here.
        do { try await walkAmigos() } catch { XCTFail(String(describing: error)) }
    }

    @MainActor private func walkAmigos() async throws {
        let mac = MacServices(services: .shared)
        let social = mac.social
        defer {
            social.stop()
            AppServices.shared.preferencesDefaults.removeObject(forKey: SocialModel.signedKey)
        }
        let size = CGSize(width: 1280, height: 820)
        let window = MacTestHost.show(NSHostingView(rootView: ThemeHostView(themeStore: AppServices.shared.themeStore) {
            MainWindow(mac: mac)
        }.scopedWindowPhase()), size: size)
        defer { MacTestHost.close(window) }
        let rehearsal = SocialRehearsal(model: social)
        defer { print("AMIGOS \(social.view?.route ?? "-") ventana visible: \(window.occlusionState.contains(.visible))") }
        mac.navigation.select(.library)
        social.open()
        try await rehearsal.route("friends")
        XCTAssertTrue(social.showsPanel)
        XCTAssertFalse(social.showsPage)
        XCTAssertFalse(social.signed)
        try await capture(window, "1-bienvenida")
        social.close()

        social.open()
        try await rehearsal.route("friends")
        social.command("auth")
        try await rehearsal.node("auth", "password")
        let secret = "Solo-para-pruebas-visible"
        social.input("auth", "password", secret, 1)
        social.input("auth", "email", "nadie@example.test", 1)
        try await rehearsal.wait("No se recogió el correo") { rehearsal.find("auth", "email")?.written == "nadie@example.test" }
        XCTAssertNil(rehearsal.find("auth", "password")?.written)
        XCTAssertFalse(String(describing: social.forms).contains(secret), "La contraseña no puede volver en el estado publicado")
        social.close()

        try await rehearsal.signUp(handle: "mac_\(Int.random(in: 1000...9_999_999))", name: "Aurora Ríos")
        XCTAssertTrue(social.signed)
        XCTAssertTrue(social.showsPage)
        try await capture(window, "2-perfil")
        do { try await rehearsal.addBanner() } catch {
            try await capture(window, "fallo-banner")
            throw error
        }
        // With reduced motion the animation only arrives when it is asked for.
        if let banner = social.banner, banner.still {
            XCTAssertEqual(banner.frames.count, 1)
            social.requestPicture("banner", owner: banner.owner, id: banner.id, moving: true)
        }
        try await rehearsal.wait("No llegó la animación") { social.banner?.moves == true }
        try await capture(window, "3-banner")

        // The panel keeps the profile behind it and a click outside gives it back.
        social.command("friends")
        try await rehearsal.route("friends")
        XCTAssertTrue(social.showsPage)
        try await capture(window, "4-panel-sobre-perfil")
        social.dismissPanel()
        try await rehearsal.route("mine")
        XCTAssertTrue(mac.navigation.canGoForward)
        mac.navigation.forward()
        try await rehearsal.route("friends")
        XCTAssertTrue(mac.navigation.handleEscape())
        try await rehearsal.route("mine")

        social.command("edit")
        try await rehearsal.node("edit", "bio")
        social.input("edit", "bio", "Borrador local", 1)
        try await rehearsal.wait("No se recogió la biografía") { rehearsal.find("edit", "bio")?.written == "Borrador local" }
        try await capture(window, "5-editar")
        social.command("friends")
        try await rehearsal.route("friends")
        social.dismissPanel()
        try await rehearsal.route("edit")
        XCTAssertEqual(rehearsal.find("edit", "bio")?.written, "Borrador local", "El panel no debe cerrar lo que se está escribiendo")
        mac.navigation.back()
        try await rehearsal.route("mine")

        social.command("privacy")
        try await rehearsal.node("privacy", "submit")
        try await capture(window, "5-privacidad")
        social.input("privacy", "audience.last", "selected", nil)
        try await rehearsal.node("privacy", "audience.last.query")
        social.input("privacy", "audience.last", "friends", nil)
        social.input("privacy", "discover", false, nil)
        try await rehearsal.wait("No se recogió la privacidad") { rehearsal.find("privacy", "audience.last")?.written == "friends" && rehearsal.find("privacy", "discover")?.on == false }
        social.input("privacy", "submit", nil, nil)
        try await rehearsal.route("mine")
        social.command("privacy")
        try await rehearsal.wait("No se guardó la privacidad") { rehearsal.find("privacy", "audience.last")?.written == "friends" }
        social.command("back")
        try await rehearsal.route("mine")

        for (route, ready) in [("account", "signout"), ("backup", "submit"), ("moderation", "")] {
            social.command(route)
            try await rehearsal.wait("No se abrió \(route)") {
                social.view?.route == route && social.forms[route]?.busy == false && (ready.isEmpty || rehearsal.find(route, ready) != nil)
            }
            try await capture(window, "6-" + route)
            if route == "account" {
                social.input(route, "signout", nil, nil)
                try await rehearsal.wait("No se preguntó al salir") { social.forms[route]?.sheet?.key == "leave" }
                try await capture(window, "6-cerrar-sesion")
                social.input(route, "@dismiss", nil, nil)
                try await rehearsal.wait("No se cerró la pregunta") { social.forms[route]?.sheet == nil }
            }
            if route == "backup" {
                social.input(route, "protect", nil, nil)
                try await rehearsal.wait("No se generó el código") { (rehearsal.find(route, "generated")?.text.count ?? 0) > 60 }
                try await capture(window, "6-codigo")
                social.input(route, "cancel", nil, nil)
                try await rehearsal.wait("No se descartó el código") { rehearsal.find(route, "generated") == nil }
            }
            social.back()
            try await rehearsal.route("mine")
        }

        let library = mac.services.library
        let list = try library.createPlaylist(name: "Ruta de la costa")
        defer { try? library.deletePlaylist(id: list.id) }
        for i in 1...3 {
            try library.addToPlaylist(id: list.id, song: YouTubeSong(videoId: "qaSong0000\(i)", title: "Marea \(i)", artists: ["Aurora Ríos"], duration: 180))
        }
        func local() -> FormNode? { social.forms["share"]?.nodes.first { $0.key.hasPrefix("local.") && $0.label == "Ruta de la costa" } }
        social.command("share")
        try await rehearsal.wait("No se abrió la hoja") { social.showsSheet && local() != nil }
        try await capture(window, "7-compartir")
        XCTAssertTrue(mac.navigation.handleEscape())
        try await rehearsal.route("mine")
        social.command("share")
        try await rehearsal.wait("No volvió la hoja") { local() != nil }
        social.input("share", try XCTUnwrap(local()).key, nil, nil)
        try await rehearsal.node("share", "audience")
        social.input("share", "audience", "friends", nil)
        try await rehearsal.wait("No se aceptaron los permisos") { rehearsal.find("share", "submit")?.disabled == false }
        try await capture(window, "7-permisos")
        social.input("share", "submit", nil, nil)
        try await rehearsal.wait("No se publicó la lista") { rehearsal.find("share", "copyLink") != nil && rehearsal.find("share", "track.2") != nil }
        try await capture(window, "7-publicada")
        social.back()
        try await rehearsal.node("share", "tab")
        social.back()
        try await rehearsal.wait("La lista no llegó al perfil") { social.view?.route == "mine" && social.view?.profile?.lists.isEmpty == false }
        social.command("playlist", try XCTUnwrap(social.view?.profile?.lists.first).id)
        try await rehearsal.node("playlist", "track.2")
        try await capture(window, "7-playlist")
        social.input("playlist", "withdraw", nil, nil)
        try await rehearsal.wait("No se pidió confirmar") { social.forms["playlist"]?.sheet?.key == "confirm" }
        social.input("playlist", "confirmRun", nil, nil)
        try await rehearsal.route("mine")

        social.command("near")
        try await rehearsal.node("near", "invite")
        social.input("near", "invite", nil, nil)
        try await rehearsal.wait("No se dibujó la invitación") { (rehearsal.find("near", "qr")?.bits.count ?? 0) > 400 }
        try await capture(window, "8-cerca")
        social.found("scan", try XCTUnwrap(rehearsal.find("near", "code")).text)
        try await rehearsal.node("near", "keep")
        social.input("near", "revoke", nil, nil)
        try await rehearsal.wait("No se canceló la invitación") { rehearsal.find("near", "qr") == nil }
        social.command("friends")
        try await rehearsal.route("friends")
        social.command("private")
        try await rehearsal.wait("No se activó la sesión privada") { social.isPrivate && social.status.hidden }

        // Going to a section leaves Amigos, and the identity stays in the sidebar.
        mac.navigation.select(.home)
        XCTAssertFalse(social.isOpen)
        XCTAssertNil(social.view)
        XCTAssertNotNil(social.identity)
        social.open(shortcut: "account")
        try await rehearsal.node("account", "signout")
        social.signOut()
        try await rehearsal.wait("No se cerró la sesión") { !social.signed && social.identity == nil }
    }
}

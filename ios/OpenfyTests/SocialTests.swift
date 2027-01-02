import XCTest
import WebKit
import SwiftUI
@testable import Openfy

final class SocialTests: XCTestCase {
    @MainActor
    func testInstallationKeyIsStableAndRefusesCorruptData() throws {
        let vault = LinkTestTokens()
        let first = try SocialInstallationKey.readOrCreate(vault)
        XCTAssertEqual(Data(base64Encoded: first)?.count, 32)
        XCTAssertTrue(try SocialInstallationKey.readOrCreate(vault) == first)
        try vault.save("invalid")
        XCTAssertThrowsError(try SocialInstallationKey.readOrCreate(vault))
        XCTAssertEqual(try vault.load(), "invalid")
    }

    func testInvitationsCatalogAndNearbyWire() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "social-contract", withExtension: "json", subdirectory: "fixtures"))
        let data = try Data(contentsOf: url)
        let contract = try XCTUnwrap(try SocialWire.object(data) as? [String: Any])
        let qr = try XCTUnwrap(contract["invite"] as? String)
        XCTAssertTrue(SocialWire.invitation(qr))
        let sharing = try XCTUnwrap(contract["sharing"] as? [String: Any])
        let origin = try XCTUnwrap(sharing["origin"] as? String)
        for item in try XCTUnwrap(sharing["examples"] as? [[String: String]]) {
            let reference = try XCTUnwrap(item["reference"])
            let native = try XCTUnwrap(item["native"])
            XCTAssertTrue(SocialWire.socialLink(native))
            XCTAssertEqual(reference, native.replacingOccurrences(of: "openfy-social://", with: "openfy-").replacingOccurrences(of: "/", with: ":v1:"))
            XCTAssertFalse(SocialWire.socialLink(origin + "/open#" + reference))
        }
        for link in try XCTUnwrap(contract["links"] as? [String]) { XCTAssertTrue(SocialWire.socialLink(link)) }
        for link in try XCTUnwrap(contract["invalidLinks"] as? [String]) { XCTAssertFalse(SocialWire.socialLink(link)) }
        for bad in try XCTUnwrap(contract["reject"] as? [String]) { XCTAssertFalse(SocialWire.invitation(bad)) }
        let ble = try XCTUnwrap(contract["bluetooth"] as? [String: Any])
        XCTAssertEqual(ble["service"] as? String, SocialWire.service)
        XCTAssertEqual(ble["value"] as? String, SocialWire.characteristic)
        XCTAssertEqual(SocialWire.token(String(qr.dropFirst(SocialWire.prefix.count)))?.count, ble["bytes"] as? Int)
        XCTAssertTrue(SocialWire.oauthURL(try XCTUnwrap(URL(string: "https://accounts.google.com/o/oauth2/v2/auth?state=test"))))
        XCTAssertFalse(SocialWire.oauthURL(try XCTUnwrap(URL(string: "https://accounts.google.com.example.org/o/oauth2/v2/auth?state=test"))))
        let contents = try SocialWire.catalog(data)
        let lists = try XCTUnwrap(contents["playlists"] as? [[String: Any]])
        XCTAssertEqual(lists.count, 1)
        XCTAssertEqual(lists.first?["trackIds"] as? [String], contract["expectedTrackIds"] as? [String])
        let cache = try XCTUnwrap(contract["playlistCache"] as? [String: Any])
        let order = try XCTUnwrap(cache["order"] as? [String])
        XCTAssertEqual(lists.first?["trackIds"] as? [String], order.map { "youtube:" + $0 })
        XCTAssertEqual(cache["accessCheckMs"] as? Int, 0)
        let panel = try XCTUnwrap(contract["friendsPanel"] as? [String: Any])
        XCTAssertEqual(panel["styles"] as? [String], ThemeStyle.allCases.map { $0.rawValue })
        XCTAssertEqual(panel["profilePalette"] as? Bool, true)
        let contrast = try XCTUnwrap(panel["contrast"] as? [String: Any])
        XCTAssertEqual(contrast["text"] as? Double, 4.5)
        XCTAssertEqual(contrast["boundary"] as? Int, 3)
        XCTAssertEqual(contrast["lightInk"] as? String, "#000000")
        XCTAssertEqual(contrast["darkInk"] as? String, "#FFFFFF")
        XCTAssertEqual(panel["keepsPage"] as? Bool, true)
        XCTAssertEqual(panel["width"] as? Int, SocialWire.drawerWidth)
        let anthem = try XCTUnwrap(contract["profileSong"] as? [String: Any])
        XCTAssertEqual(anthem["autoplay"] as? Bool, false)
        XCTAssertEqual(anthem["resumeOnRelease"] as? Bool, true)
        XCTAssertEqual(anthem["progressMs"] as? Int, SocialWire.progressMs)
        XCTAssertEqual(anthem["clipSeconds"] as? Int, SocialWire.clipSeconds)
        let maxCue = try XCTUnwrap(anthem["maxCue"] as? Int)
        XCTAssertTrue(SocialWire.validCue(maxCue))
        XCTAssertFalse(SocialWire.validCue(maxCue + 1))
        XCTAssertFalse(SocialWire.validCue(-1))
        let candidate = Track(videoId: try XCTUnwrap(anthem["videoId"] as? String), title: "Río",
                              artists: ["Eva"], album: nil, artwork: anthem["cover"] as? String, duration: 194, source: "youtube")
        XCTAssertEqual(SocialWire.song(candidate)?.videoId, "cat11111111")
        let events = try XCTUnwrap(contract["events"] as? [String: Any])
        XCTAssertEqual(events["protocol"] as? Int, 1)
        XCTAssertEqual(events["maxTrackMs"] as? Int, 3600000)
        let local = Track(videoId: "cat11111111", title: "PERSONAL", artists: [], album: nil, artwork: nil,
                          duration: 8, source: "local", localPath: "PERSONAL")
        XCTAssertNil(SocialWire.song(local))
    }

    #if os(iOS)
    @MainActor
    private func waitFor(_ expression: String, in web: WKWebView, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<160 {
            if (try? await web.evaluateJavaScript("!!(" + expression + ")")) as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(125))
        }
        let status = try? await web.evaluateJavaScript("""
            JSON.stringify({screen:document.querySelector('.of-social h2')?.innerText,
              alert: document.querySelector('[role=alert]')?.innerText,
              invalid: [...document.querySelectorAll('.of-social input:invalid')].map(e => e.type),
              buttons:[...document.querySelectorAll('.of-social button')].map(b => b.getAttribute('aria-label') || b.textContent.trim()),
              event:window.lastSocialTestError})
            """)
        let message = expression + " " + (status as? String ?? "No se recibió el estado de WebKit")
        XCTFail(message, file: file, line: line)
        throw NSError(domain: "OpenfySocial", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    @MainActor
    private func capture(_ web: WKWebView, name: String) async throws {
        // WebKit can confirm a DOM update before its first frame reaches the window server.
        // Reject an empty, black or solid-color attachment instead of silently accepting it.
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(250))
            let config = WKSnapshotConfiguration()
            config.afterScreenUpdates = true
            let snapshot = try await web.takeSnapshot(configuration: config)
            guard let image = snapshot.cgImage,
                  let context = CGContext(data: nil, width: 96, height: 160, bitsPerComponent: 8,
                                          bytesPerRow: 96, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { continue }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 96, height: 160))
            guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { continue }
            let bytes = UnsafeBufferPointer(start: pixels, count: 96 * 160)
            guard bytes.filter({ $0 > 80 }).count > 80, bytes.filter({ $0 < 45 }).count > 80 else { continue }
            let attachment = XCTAttachment(image: snapshot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
            return
        }
        XCTFail("La captura de Amigos no contiene un fotograma visible.")
    }

    @MainActor
    func testBundledFriendsUsesLocalPageAndProtectedStorage() async throws {
        executionTimeAllowance = 120
        let index = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "social"))
        let suite = "openfy.social.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = LibraryRepository(database: try LibraryDatabase.inMemory(), filesRoot: FileManager.default.temporaryDirectory,
                                        defaults: defaults)
        try library.toggleFavorite(YouTubeSong(videoId: "cat11111111", title: "Río", artists: ["Eva"], duration: 194))
        let loader = YouTubeResourceLoader(catalog: Catalog(runtime: ProviderRuntime()))
        let playback = PlaybackController(loader: loader, store: PlaybackSessionStore(defaults: defaults))
        defer { playback.close() }
        let session = SocialSession()
        session.startupTimeout = .seconds(75)
        session.bind(library, playback, .classicDark, active: true)
        session.open()
        let web = try XCTUnwrap(session.web)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let previous = scene?.keyWindow
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 720))
        let host = UIHostingController(rootView: SocialPanel(session: session))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        defer {
            session.presented = false
            web.stopLoading()
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
        }
        var ready = false
        for _ in 0..<625 {
            try await Task.sleep(for: .milliseconds(120))
            if session.loaded, (try? await web.evaluateJavaScript("!!document.querySelector('.of-welcome')")) as? Bool == true {
                ready = true; break
            }
        }
        XCTAssertTrue(ready)
        guard ready else { return }
        let supported: Bool = try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript("""
                const key = await crypto.subtle.generateKey({name:'AES-GCM', length:256}, false, ['encrypt','decrypt']);
                return !key.extractable && !!window.indexedDB && !!document.querySelector('.of-social');
                """, arguments: [:], in: nil, in: .page) { result in
                switch result {
                case .success(let value): continuation.resume(returning: value as? Bool == true)
                case .failure(let error): continuation.resume(throwing: error)
                }
            }
        }
        XCTAssertTrue(supported)
        XCTAssertEqual(web.url?.resolvingSymlinksInPath(), index.resolvingSymlinksInPath())
        try await waitFor("document.querySelector('.of-welcome')?.getBoundingClientRect().width > 240 && !document.hidden", in: web)
        try await waitFor("document.querySelector('.of-drawer') && !document.querySelector('[aria-label=\"Tu música\"]')", in: web)
        XCTAssertTrue(session.drawer)
        try await capture(web, name: "Amigos-iOS")
        #if OPENFY_SOCIAL_LOOPBACK
        _ = try await web.evaluateJavaScript("""
            window.addEventListener('error', event => { window.lastSocialTestError = event.message; });
            window.addEventListener('unhandledrejection', event => { window.lastSocialTestError = event.reason?.message; });
            window.field = (selector,value) => {
                const input = document.querySelector(selector);
                input.value = value;
                input.dispatchEvent(new Event('input',{bubbles:true}));
                input.dispatchEvent(new Event('change',{bubbles:true}));
            };
            window.button = label => [...document.querySelectorAll('.of-social button')]
                .find(b => (b.getAttribute('aria-label') || b.textContent.trim()) === label);
            localStorage.setItem('openfy-social-origin', 'http://127.0.0.1:4188');
            button('Iniciar sesión').click(); true
            """)
        try await waitFor("!document.querySelector('input[type=url]') && !document.body.innerText.includes('127.0.0.1')", in: web)
        try await waitFor("button('Crear cuenta de Openfy') && document.body.innerText.includes('Entorno local de pruebas')", in: web)
        _ = try await web.evaluateJavaScript("button('Crear cuenta de Openfy').click();true")
        try await waitFor("document.querySelector('input[autocomplete=username]')", in: web)
        _ = try await web.evaluateJavaScript("""
            const handle = 'ios_' + Math.random().toString(36).slice(2,10);
            field('input[type=email]', handle + '@example.test');
            field('input[type=password]', 'Solo-para-pruebas');
            field('input[autocomplete=username]',handle);
            document.querySelector('.of-login input[type=checkbox]').click(); true
            """)
        try await waitFor("button('Crear perfil') && !button('Crear perfil').disabled && document.querySelector('.of-login form').checkValidity()", in: web)
        _ = try await web.evaluateJavaScript("button('Crear perfil').click();true")
        try await waitFor("button('Editar perfil') && !document.querySelector('[role=alert]')", in: web)
        try await capture(web, name: "Amigos-iOS-perfil")
        XCTAssertFalse(session.drawer)
        _ = try await web.evaluateJavaScript("window.savedHero=document.querySelector('.of-hero');button('Buscar personas').click();true")
        try await waitFor("document.querySelector('.of-drawer .of-search') && window.savedHero.isConnected", in: web)
        XCTAssertFalse(session.drawer)
        try await waitFor("""
            getComputedStyle(document.querySelector('.of-drawer')).getPropertyValue('--of-drawer-end') ===
            getComputedStyle(document.querySelector('.of-profile')).getPropertyValue('--of-bg')
            """, in: web)
        for style in [ThemeStyle.glass, .clay, .minimal, .classic] {
            session.update(.resolve(style: style, mode: .dark, colorScheme: .dark, selection: nil), active: true)
            try await waitFor("document.documentElement.dataset.theme === '\(style.rawValue)' && window.savedHero.isConnected", in: web)
        }
        _ = try await web.evaluateJavaScript("button('Cerrar Amigos').click();true")
        try await waitFor("!document.querySelector('.of-drawer') && window.savedHero === document.querySelector('.of-hero')", in: web)
        _ = try await web.evaluateJavaScript("button('Compartir playlist').click();true")
        try await waitFor("document.querySelector('.of-profile .of-sheet-collection .of-tabs')", in: web)
        try await capture(web, name: "Amigos-iOS-compartir-playlist")
        _ = try await web.evaluateJavaScript("button('Cerrar selector de playlists').click();true")
        try await waitFor("!document.querySelector('.of-dialog') && document.querySelector('.of-profile')", in: web)
        _ = try await web.evaluateJavaScript("button('Compartir perfil').click();true")
        try await waitFor("document.querySelector('.of-dialog input')?.value.startsWith('openfy-profile:v1:') && !document.querySelector('.of-progress')", in: web)
        try await capture(web, name: "Amigos-iOS-enlace")
        _ = try await web.evaluateJavaScript("button('Cerrar').click();true")
        try await waitFor("!document.querySelector('.of-dialog')", in: web)
        _ = try await web.evaluateJavaScript("button('Editar perfil').click();true")
        try await waitFor("button('Cambiar banner') && !button('Elegir banner')", in: web)
        _ = try await web.evaluateJavaScript("document.querySelector('.of-anthem-picker .of-row').click();true")
        try await waitFor("document.querySelector('.of-sheet-song .of-loved') && button('Cerrar')", in: web)
        _ = try await web.evaluateJavaScript("document.querySelector('.of-loved').closest('button').click();true")
        try await waitFor("document.querySelector('.of-song-list .of-row')?.innerText.includes('Río')", in: web)
        _ = try await web.evaluateJavaScript("document.querySelector('.of-song-list .of-row').click();true")
        try await waitFor("document.querySelector('.of-timeline input')", in: web)
        _ = try await web.evaluateJavaScript("field('.of-timeline input','42');true")
        try await waitFor("document.querySelector('.of-times strong')?.innerText.includes('0:42 – 1:12') && button('Escuchar fragmento')", in: web)
        try await capture(web, name: "Amigos-iOS-fragmento")
        _ = try await web.evaluateJavaScript("button('Usar fragmento').click();true")
        try await waitFor("!document.querySelector('.of-dialog') && document.querySelector('.of-anthem-picker')?.innerText.includes('0:42 – 1:12')", in: web)
        _ = try await web.evaluateJavaScript("button('Quitar canción de perfil').click();true")
        try await waitFor("button('Elegir canción')", in: web)
        _ = try await web.evaluateJavaScript("button('Cambiar banner').click();true")
        try await waitFor("button('Elegir banner') && button('Ver banner').disabled && button('Quitar banner').disabled", in: web)
        try await capture(web, name: "Amigos-iOS-editor")
        _ = try await web.evaluateJavaScript("button('Cerrar').click();true")
        try await waitFor("!document.querySelector('.of-dialog')", in: web)
        _ = try await web.evaluateJavaScript("button('Amigos').click();true")
        try await waitFor("button('Sesión privada')", in: web)
        _ = try await web.evaluateJavaScript("button('Sesión privada').click();true")
        try await waitFor("document.body.innerText.includes('Tu actividad está oculta')", in: web)
        // Reload the packaged page to exercise storage across two distinct JavaScript realms.
        _ = try await web.evaluateJavaScript("window.previousSocialDocument = true;true")
        session.reload()
        try await waitFor("!window.previousSocialDocument && document.querySelector('.of-social') && document.body.innerText.includes('Tu actividad está oculta')", in: web)
        _ = try await web.evaluateJavaScript("""
            window.button = label => [...document.querySelectorAll('.of-social button')]
                .find(b => (b.getAttribute('aria-label') || b.textContent.trim()) === label);
            true
            """)
        _ = try await web.evaluateJavaScript("button('Mi perfil').click();true")
        try await waitFor("button('Cuenta')", in: web)
        _ = try await web.evaluateJavaScript("button('Cuenta').click();true")
        try await waitFor("button('Cerrar sesión')", in: web)
        _ = try await web.evaluateJavaScript("button('Cerrar sesión').click();true")
        try await waitFor("document.querySelector('.of-dialog .of-signout')", in: web)
        _ = try await web.evaluateJavaScript("button('Cancelar').click();true")
        try await waitFor("!document.querySelector('.of-dialog') && button('Cerrar sesión')", in: web)
        _ = try await web.evaluateJavaScript("button('Cerrar sesión').click();true")
        try await waitFor("document.querySelector('.of-dialog .of-signout')", in: web)
        _ = try await web.evaluateJavaScript("document.querySelector('.of-dialog .of-signout').click();true")
        try await waitFor("button('Iniciar sesión')", in: web)
        _ = try await web.evaluateJavaScript("localStorage.removeItem('openfy-social-origin');true")
        #endif
        _ = try await web.evaluateJavaScript("document.querySelector('[aria-label=\"Cerrar Amigos\"]').click(); true")
        for _ in 0..<30 where session.presented { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(session.presented)
    }
    #endif
}

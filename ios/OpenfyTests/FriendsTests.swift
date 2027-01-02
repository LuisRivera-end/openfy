#if os(iOS)
import SwiftUI
import WebKit
import XCTest
@testable import Openfy

/// Native Friends: model, protected records, engine, migration and the complete flow against the local test service.
/// Only fictitious people. Nothing here reaches the public service.
final class FriendsTests: XCTestCase {
    private static let key = Data(repeating: 7, count: 32).base64EncodedString()
    /// Answers `init` like the real session, without a network or an account.
    private static let quiet = """
        globalThis.__wake = () => { for (let m; m = __next();) { if (JSON.parse(m).message?.action === 'init') __send('{"action":"ready"}') } }
        """

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("friends-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func makeStore(_ folder: URL, created: Bool = false) -> FriendsStore {
        FriendsStore(folder: folder, source: { (FriendsTests.key, created) })
    }
    private func files(_ folder: URL, _ prefix: String) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasPrefix(prefix) }
    }

    // MARK: - Model

    func testCropMatchesTheSharedContract() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "social-crop-contract", withExtension: "json", subdirectory: "fixtures"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        func point(_ value: Any?) throws -> CGPoint {
            let pair = try XCTUnwrap(value as? [String: Double])
            return CGPoint(x: try XCTUnwrap(pair["x"]), y: try XCTUnwrap(pair["y"]))
        }
        func same(_ expected: Any?, _ actual: [Double]) throws {
            for (a, b) in zip(try XCTUnwrap(expected as? [Double]), actual) { XCTAssertEqual(a, b, accuracy: 1e-4) }
        }
        for item in try XCTUnwrap(root["cases"] as? [[String: Any]]) {
            let size = try XCTUnwrap(item["size"] as? [Double]), view = try XCTUnwrap(item["view"] as? [Double])
            let given = try XCTUnwrap(item["crop"] as? [String: Double]), move = try XCTUnwrap(item["move"] as? [String: Any])
            let media = CGSize(width: size[0], height: size[1]), area = CGSize(width: view[0], height: view[1])
            let crop = FriendsCrop(x: given["x"] ?? 0, y: given["y"] ?? 0, zoom: given["zoom"] ?? 0)
            let box = crop.place(media, in: area)
            try same(item["rect"], [box.minX, box.minY, box.width, box.height])
            let next = crop.move(media, in: area, zoom: try XCTUnwrap(move["zoom"] as? Double), from: try point(move["from"]), to: try point(move["to"]))
            try same(move["result"], [next.x, next.y, next.zoom])
        }
    }

    func testViewKeepsThePageUnderThePanel() throws {
        let person: Fields = ["id": "a", "name": " eva", "handle": "eva", "visibility": "private", "online": true,
                              "rel": ["self": false, "requested": true], "last": ["videoId": "cat11111111", "title": "Río", "artists": ["Eva"]]]
        let view = try XCTUnwrap(FriendsView(["route": "search", "base": "profile", "visit": 3, "rows": [person], "signed": true]))
        XCTAssertTrue(view.drawer)
        XCTAssertEqual(view.page, "profile")
        XCTAssertTrue(view.profilePage)
        let row = try XCTUnwrap(view.rows.first)
        XCTAssertEqual(row.status, "Última escucha · Río")
        XCTAssertEqual(row.followLabel, "Cancelar solicitud")
        XCTAssertEqual(row.followCommand, "unfollow")
        XCTAssertEqual(row.initial, "E")
        XCTAssertEqual(FriendsView(["route": "friends", "visit": 1])?.page, "")
        XCTAssertEqual(FriendsView(["route": "share", "visit": 1])?.page, "mine")
        XCTAssertNil(FriendsView(["route": "friends"]))
    }

    func testProfileSongNeverPassesThirtySeconds() throws {
        func clip(_ duration: Double?) throws -> String {
            var song: Fields = ["videoId": "cat11111111", "title": "Río"]
            song["duration"] = duration
            return try XCTUnwrap(Tune(song)).clip
        }
        XCTAssertEqual(try clip(194), "30")
        XCTAssertEqual(try clip(nil), "30")
        XCTAssertEqual(try clip(12), "12")
    }

    func testPicturesAreBounded() throws {
        let part = Data("photo".utf8).base64EncodedString()
        XCTAssertEqual(FriendsImage(["parts": Array(repeating: part, count: 80), "fps": 40])?.parts.count, 60)
        XCTAssertEqual(FriendsImage(["parts": [part], "fps": 40])?.fps, 10)
        XCTAssertNil(FriendsImage(["parts": [String(repeating: "A", count: 1_500_004)]]))
        XCTAssertNil(FriendsImage(["parts": [String]()]))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        }
        let pixels = friendsPixels(image)
        XCTAssertEqual(pixels.count, 1024)
        XCTAssertGreaterThan(pixels[0], 200)
        XCTAssertEqual(pixels[3], 255)
    }

    func testDrawerBorrowsTheProfileColours() throws {
        var theme = Dictionary(uniqueKeysWithValues: ["--of-bg", "--of-top", "--of-surface", "--of-lift", "--text", "--of-muted", "--of-hair", "--of-accent", "--of-ink"]
            .enumerated().map { ($1, String(format: "#%02x0000", $0 + 1)) })
        theme["colorScheme"] = "light"
        let colors = try XCTUnwrap(FriendsColors(theme: theme))
        XCTAssertTrue(colors.light)
        XCTAssertEqual(colors.drawer.surface, colors.top)
        XCTAssertEqual(colors.drawer.accent, colors.text)
        theme["--of-top"] = nil
        XCTAssertNil(FriendsColors(theme: theme))
    }

    // MARK: - Protected records

    func testRecordsAreEncryptedAndBoundToTheirName() throws {
        let folder = try makeFolder(), store = makeStore(folder)
        try store.access("write", name: "active-session", value: ["secret": "PRIVADO"])
        XCTAssertEqual((try store.access("read", name: "active-session") as? [String: String])?["secret"], "PRIVADO")
        XCTAssertNil(try store.access("read", name: "account:otra"))
        let first = try XCTUnwrap(files(folder, "record-").first)
        XCTAssertFalse(String(decoding: try Data(contentsOf: first), as: UTF8.self).contains("PRIVADO"))
        try store.access("write", name: "library-owner", value: "eva")
        XCTAssertEqual(try store.access("read", name: "library-owner") as? String, "eva")
        // A record copied over another one must not open.
        let second = try XCTUnwrap(files(folder, "record-").first { $0 != first })
        try Data(contentsOf: first).write(to: second)
        XCTAssertThrowsError(try store.access("read", name: "library-owner"))
        try store.access("delete", name: "active-session")
        XCTAssertNil(try store.access("read", name: "active-session"))
        XCTAssertThrowsError(try store.access("purge", name: "account:"))
        XCTAssertThrowsError(try store.access("read", name: ""))
    }

    func testImagesAreLimitedAndPurged() throws {
        let folder = try makeFolder(), store = makeStore(folder)
        for index in 0..<74 { try store.access("write", name: "media:\(index)", value: index) }
        XCTAssertEqual(files(folder, "image-").count, FriendsStore.maxImages)
        XCTAssertEqual(try store.access("read", name: "media:73") as? Int, 73)
        try store.access("write", name: "library-owner", value: "eva")
        try store.access("purge", name: "media:")
        XCTAssertEqual(files(folder, "image-").count, 0)
        XCTAssertEqual(try store.access("read", name: "library-owner") as? String, "eva")
    }

    func testANewKeyStartsOverInsteadOfFailing() throws {
        let folder = try makeFolder()
        try makeStore(folder).access("write", name: "active-session", value: "x")
        XCTAssertFalse(try makeStore(folder).isImported())
        let restored = makeStore(folder, created: true)
        XCTAssertTrue(try restored.isImported())
        XCTAssertNil(try restored.access("read", name: "active-session"))
        XCTAssertTrue(FriendsStore.canImport("account:x"))
        XCTAssertFalse(FriendsStore.canImport("media:x"))
        let locked = FriendsStore(folder: folder, source: { throw KeychainTokenStoreError.invalidData })
        XCTAssertThrowsError(try locked.isImported())
    }

    // MARK: - Engine

    func testHostFunctionsMatchTheSharedPlatform() async throws {
        let done = expectation(description: "done")
        let script = """
            const bytes = text => __encode(text), same = (a, b) => a.length === b.length && a.every((v, i) => v === b[i])
            globalThis.__wake = () => {
              for (let m; m = __next();) {
                if (JSON.parse(m).message?.action !== 'init') continue
                const key = __random(32), iv = __random(12), aad = bytes('name'), plain = bytes('Río ♪')
                const box = __cipher(true, key, iv, aad, plain)
                const hash = [...__digest(bytes('abc'))].map(v => v.toString(16).padStart(2, '0')).join('')
                globalThis.result = { action: 'result', size: box.length - plain.length, owned: box.buffer.byteLength === box.length,
                  opened: __decode(__cipher(false, key, iv, aad, box)), wrong: __cipher(false, key, iv, bytes('other'), box) === null,
                  random: !same(__random(16), __random(16)), empty: __encode('').length, hash,
                  base: __base64(__base64('\\u00ffA', true), false) === '\\u00ffA' }
                globalThis.due = true
                __timer(30)
                return
              }
              if (globalThis.due) { globalThis.due = false; __send(JSON.stringify(globalThis.result)) }
            }
            """
        let runtime = SocialRuntime(script: { script }, allowLocal: false, receive: { message in
            XCTAssertEqual(message["size"] as? Int, 16)
            XCTAssertTrue(message.flag("owned"))
            XCTAssertEqual(message.text("opened"), "Río ♪")
            XCTAssertTrue(message.flag("wrong"))
            XCTAssertTrue(message.flag("random"))
            XCTAssertTrue(message.flag("base"))
            XCTAssertEqual(message["empty"] as? Int, 0)
            XCTAssertEqual(message.text("hash"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
            done.fulfill()
        }, failed: { XCTFail("El motor no arrancó.") })
        runtime.send("init")
        await fulfillment(of: [done], timeout: 10)
        runtime.close()
    }

    func testAddressesStayInsideHTTPS() {
        func allowed(_ value: String, socket: Bool = false, local: Bool = false) -> Bool {
            SocialRuntime.address(value, socket: socket, allowLocal: local) != nil
        }
        XCTAssertTrue(allowed("https://example.test/v1"))
        XCTAssertTrue(allowed("wss://example.test/v1", socket: true))
        XCTAssertFalse(allowed("http://example.test/v1", local: true))
        XCTAssertFalse(allowed("http://127.0.0.1:4188/v1"))
        XCTAssertTrue(allowed("http://127.0.0.1:4188/v1", local: true))
        XCTAssertFalse(allowed("https://eva:x@example.test/v1"))
        XCTAssertFalse(allowed("file:///etc/hosts", local: true))
    }

    func testABrokenScriptReportsOneFailure() async {
        let failed = expectation(description: "failed")
        let runtime = SocialRuntime(script: { "throw new Error('x')" }, allowLocal: false, receive: { _ in }, failed: { failed.fulfill() })
        runtime.send("init")
        runtime.send("visibility")
        await fulfillment(of: [failed], timeout: 10)
        runtime.close()
    }

    /// Detects a change of the shared bundle that needs something JavaScriptCore or this host does not supply.
    func testBundledSessionStartsWithoutAnAccount() async throws {
        let ready = expectation(description: "ready"), welcome = expectation(description: "view")
        welcome.assertForOverFulfill = false
        let box = Box()
        let runtime = SocialRuntime(allowLocal: false, receive: { message in
            switch message.action {
            case "record": box.runtime?.send("reply", ["id": message.text("id")])
            case "ready":
                ready.fulfill()
                box.runtime?.send("visibility", ["visible": true, "visit": 1, "foreground": false, "value": "", "reduced": false])
            case "view":
                if let view = FriendsView(message.body), view.visit == 1, view.route == "friends", !view.signed { welcome.fulfill() }
            default: break
            }
        }, failed: { XCTFail("La sesión no arrancó.") })
        box.runtime = runtime
        runtime.send("init", ["process": "0123456789abcdef0123456789abcdef", "foreground": false, "reduced": false])
        await fulfillment(of: [ready, welcome], timeout: 20, enforceOrder: false)
        runtime.close()
    }
    private final class Lock: @unchecked Sendable {
        private let guardian = NSLock()
        private var value = true
        var closed: Bool {
            get { guardian.withLock { value } }
            set { guardian.withLock { value = newValue } }
        }
    }
    private final class Box: @unchecked Sendable { weak var runtime: SocialRuntime? }

    // MARK: - Session

    @MainActor
    private func makeSession(_ store: FriendsStore, signed: Bool = false, origin: String? = nil,
                         script: (@Sendable () throws -> String)? = nil) throws -> (SocialSession, UserDefaults, PlaybackController) {
        let suite = "openfy.social.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        if signed { defaults.set(true, forKey: SocialSession.flag) }
        let library = LibraryRepository(database: try LibraryDatabase.inMemory(), filesRoot: FileManager.default.temporaryDirectory, defaults: defaults)
        try library.toggleFavorite(YouTubeSong(videoId: "cat11111111", title: "Río", artists: ["Eva"], duration: 194))
        let playback = PlaybackController(loader: YouTubeResourceLoader(catalog: Catalog(runtime: ProviderRuntime())),
                                          store: PlaybackSessionStore(defaults: defaults))
        let session = if let script { SocialSession(library: library, playback: playback, defaults: defaults, store: store, origin: origin, script: script) }
            else { SocialSession(library: library, playback: playback, defaults: defaults, store: store, origin: origin) }
        session.startupTimeout = .seconds(60)
        kept = library
        return (session, defaults, playback)
    }
    private var kept: LibraryRepository?

    @MainActor
    private func wait(_ what: String, seconds: Double = 25, file: StaticString = #filePath, line: UInt = #line, until done: () -> Bool) async throws {
        for _ in 0..<Int(seconds * 10) {
            if done() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail(what, file: file, line: line)
        throw NSError(domain: "OpenfySocial", code: 1, userInfo: [NSLocalizedDescriptionKey: what])
    }

    @MainActor
    func testClosingWithoutAnAccountEndsTheEngine() async throws {
        let (session, _, playback) = try makeSession(makeStore(try makeFolder()), script: { FriendsTests.quiet })
        defer { playback.close() }
        session.setScreen(active: true, reduced: false)
        XCTAssertFalse(session.ready)
        session.open()
        try await wait("ready") { session.ready }
        let visit = session.visit
        session.open()
        XCTAssertEqual(session.visit, visit + 1)
        session.close()
        XCTAssertFalse(session.ready)
        XCTAssertFalse(session.showing)
    }

    @MainActor
    func testAStorageFailureCanBeRetried() async throws {
        let lock = Lock()
        let store = FriendsStore(folder: try makeFolder(), source: {
            if lock.closed { throw KeychainTokenStoreError.invalidData }
            return (FriendsTests.key, false)
        })
        let (session, _, playback) = try makeSession(store, script: { FriendsTests.quiet })
        defer { playback.close() }
        session.setScreen(active: true, reduced: false)
        session.open()
        try await wait("failed") { session.failed }
        lock.closed = false
        session.retry()
        try await wait("ready") { session.ready }
        XCTAssertFalse(session.failed)
    }

    /// Writes records the way the former page did and moves them with the temporary page.
    @MainActor
    func testFormerSessionMovesOnce() async throws {
        let index = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "social"))
        let web = WKWebView(frame: .zero)
        web.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
        try await wait("page", seconds: 60) { !web.isLoading && web.url != nil }
        let seed = """
            const key = await crypto.subtle.importKey('raw', Uint8Array.from(atob(secret), c => c.charCodeAt(0)), 'AES-GCM', false, ['encrypt'])
            const text = bytes => btoa(String.fromCharCode(...bytes))
            const db = await new Promise((done, fail) => {
              const open = indexedDB.open('openfy-social-v1', 1)
              open.onupgradeneeded = () => open.result.createObjectStore('items')
              open.onsuccess = () => done(open.result); open.onerror = () => fail(open.error)
            })
            const rows = {}
            for (const [name, value] of Object.entries(records)) {
              const iv = crypto.getRandomValues(new Uint8Array(12))
              const data = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: new TextEncoder().encode(name) }, key,
                new TextEncoder().encode(JSON.stringify(value)))
              rows[name] = { iv: text(iv), data: text(new Uint8Array(data)) }
            }
            await new Promise((done, fail) => {
              const tx = db.transaction('items', 'readwrite')
              tx.objectStore('items').clear()
              for (const [name, row] of Object.entries(rows)) tx.objectStore('items').put(row, name)
              tx.oncomplete = done; tx.onerror = () => fail(tx.error)
            })
            db.close()
            return true
            """
        let records: Fields = ["active-session": ["origin": "https://social.example.test", "login": ["owner": "0123456789abcdef0123456789abcdef"]], "library-owner": "0123456789abcdef0123456789abcdef"]
        _ = try await web.callAsyncJavaScript(seed, arguments: ["secret": Self.key, "records": records], in: nil, contentWorld: .page)
        let store = makeStore(try makeFolder())
        let (session, _, playback) = try makeSession(store, signed: true, script: { FriendsTests.quiet })
        defer { playback.close() }
        session.setScreen(active: true, reduced: false)
        try await wait("migration", seconds: 40) { session.ready || session.failed }
        XCTAssertFalse(session.failed)
        XCTAssertTrue(try store.queue.sync { try store.isImported() })
        XCTAssertEqual(try store.queue.sync { try store.access("read", name: "library-owner") as? String }, "0123456789abcdef0123456789abcdef")
        let moved = try store.queue.sync { try store.access("read", name: "active-session") as? Fields }
        XCTAssertEqual(moved?.object("login")?.text("owner"), "0123456789abcdef0123456789abcdef")
        let left = try await web.callAsyncJavaScript("""
            const db = await new Promise(done => { const open = indexedDB.open('openfy-social-v1', 1); open.onsuccess = () => done(open.result) })
            const count = await new Promise(done => { const q = db.transaction('items').objectStore('items').count(); q.onsuccess = () => done(q.result) })
            db.close()
            return count
            """, arguments: [:], in: nil, contentWorld: .page) as? Int
        XCTAssertEqual(left, 0)
    }

    #if OPENFY_SOCIAL_LOOPBACK
    @MainActor
    private func capture(_ window: UIWindow, name: String) async throws {
        try await Task.sleep(for: .milliseconds(900))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func browsers(_ view: UIView) -> Int { (view is WKWebView ? 1 : 0) + view.subviews.reduce(0) { $0 + browsers($1) } }

    @MainActor
    func testNativeFriendsAgainstTheLocalService() async throws {
        executionTimeAllowance = 600
        let folder = try makeFolder()
        let (session, defaults, playback) = try makeSession(makeStore(folder), origin: "http://127.0.0.1:4188")
        defer { playback.close() }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let previous = scene?.keyWindow
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let host = UIHostingController(rootView: AnyView(SocialPanel(session: session)))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { session.close(); window.isHidden = true; window.rootViewController = nil; previous?.makeKey() }
        session.setScreen(active: true, reduced: false)
        session.open()
        try await wait("welcome", seconds: 60) { session.view?.route == "friends" }
        XCTAssertEqual(Set(SocialSession.nativeForms).count, 10)
        try await capture(window, name: "Amigos-iOS")

        session.command("auth")
        func node(_ key: String) -> FormNode? { session.forms["auth"]?.nodes.first { $0.key == key } }
        try await wait("access") { node("switch") != nil }
        XCTAssertNil(node("google"), "El servicio local no ofrece Google.")
        try await capture(window, name: "Amigos-iOS-acceso")
        session.input("auth", "switch", nil, nil)
        try await wait("registration") { node("terms") != nil }
        let handle = "ios_" + UUID().uuidString.prefix(8).lowercased()
        // The local service gives moderation to this address, so its pictures do not wait for a review.
        for (key, value) in [("email", "moderador@example.test"), ("password", "Solo-para-pruebas"), ("handle", handle)] {
            session.input("auth", key, value, 1)
        }
        session.input("auth", "submit", nil, nil)
        try await wait("rules") { session.view?.error == "Lee y acepta las normas para crear tu perfil." }
        session.input("auth", "terms", true, nil)
        try await wait("accepted") { node("terms")?.on == true && node("handle")?.written == handle }
        try await capture(window, name: "Amigos-iOS-registro")
        session.input("auth", "submit", nil, nil)
        try await wait("profile", seconds: 150) { session.view?.route == "mine" && session.view?.profile?.rel.me == true }
        XCTAssertTrue(defaults.bool(forKey: SocialSession.flag))
        XCTAssertNotNil(session.view?.me)
        XCTAssertNotNil(FriendsColors(theme: session.view?.profile?.theme))
        try await capture(window, name: "Amigos-iOS-perfil")

        // The profile stays under the side panel.
        session.command("search")
        try await wait("search") { session.view?.route == "search" }
        XCTAssertEqual(session.view?.page, "mine")
        XCTAssertNotNil(session.view?.profile)
        for style in ThemeStyle.allCases {
            let colors = OpenfyColors.resolve(style: style, mode: .dark, colorScheme: .dark, selection: nil)
            host.rootView = AnyView(SocialPanel(session: session).environment(\.openfyColors, colors))
            try await capture(window, name: "Panel-iOS-" + style.rawValue)
        }
        session.dismiss()
        try await wait("back to the profile") { session.view?.route == "mine" }

        session.command("edit")
        func portrait() -> FormNode? { session.forms["edit"]?.nodes.first { $0.key == "portrait" } }
        try await wait("native editor") { portrait() != nil }
        try await capture(window, name: "Amigos-iOS-editar")
        session.input("edit", "portrait", "banner", nil)
        try await wait("banner menu") { session.forms["edit"]?.sheet?.key == "menu" }
        session.input("edit", "@dismiss", nil, nil)
        try await wait("menu closed") { session.forms["edit"]?.sheet == nil }
        let gif = try XCTUnwrap(Data(base64Encoded: "R0lGODlhDAAEAPAAAPjstvbYsyH/C05FVFNDQVBFMi4wAwEAAAAh+QQAKAAAACwAAAAADAAEAAAIDgABCBxIsKDBgwgTDgwIACH5BAAoAAAALAAAAAAMAAQAgPjstvbYswgOAAMIHEiwoMGDCBMODAgAOw=="))
        let file = folder.appendingPathComponent("banner.gif")
        try gif.write(to: file)
        await session.openPicked("edit", file, banner: true)
        try await wait("crop") { session.forms["edit"]?.sheet?.key == "crop" && session.picked?.animated == true }
        session.savePicked("edit", FriendsCrop())
        try await wait("uploaded banner", seconds: 60) { session.forms["edit"]?.sheet == nil && portrait()?.banner != nil }
        XCTAssertEqual(session.view?.error, "")
        try await capture(window, name: "Amigos-iOS-banner")
        session.command("mine")
        try await wait("editor closed") { session.view?.route == "mine" }

        func privacy(_ key: String) -> FormNode? { session.forms["privacy"]?.nodes.first { $0.key == key } }
        session.command("privacy")
        try await wait("native privacy") { privacy("submit") != nil }
        try await capture(window, name: "Amigos-iOS-privacidad")
        session.input("privacy", "audience.last", "selected", nil)
        try await wait("people") { privacy("audience.last.query") != nil }
        session.input("privacy", "audience.last", "friends", nil)
        session.input("privacy", "discover", false, nil)
        try await wait("choices") { privacy("audience.last")?.written == "friends" && privacy("discover")?.on == false }
        session.input("privacy", "submit", nil, nil)
        try await wait("saved privacy") { session.view?.route == "mine" }
        session.command("privacy")
        try await wait("stored choices") { privacy("audience.last")?.written == "friends" && privacy("discover")?.on == false }
        session.command("back")
        try await wait("privacy closed") { session.view?.route == "mine" }

        func find(_ route: String, _ key: String) -> FormNode? {
            guard let form = session.forms[route] else { return nil }
            return (form.nodes + (form.sheet?.nodes ?? [])).first { $0.key == key || $0.items.contains { $0.key == key } }
        }
        for (route, ready) in [("account", "signout"), ("backup", "submit"), ("moderation", "")] {
            session.command(route)
            try await wait("native " + route) { session.view?.route == route && session.forms[route]?.busy == false && (ready.isEmpty || find(route, ready) != nil) }
            try await capture(window, name: "Amigos-iOS-" + route)
            if route == "account" {
                session.input(route, "signout", nil, nil)
                try await wait("leave") { session.forms[route]?.sheet?.key == "leave" }
                try await capture(window, name: "Amigos-iOS-cerrar-sesion")
                session.input(route, "@dismiss", nil, nil)
                try await wait("stay") { session.forms[route]?.sheet == nil }
            }
            if route == "backup" {
                session.input(route, "protect", nil, nil)
                try await wait("recovery code") { (find(route, "generated")?.text.count ?? 0) > 60 }
                try await capture(window, name: "Amigos-iOS-codigo")
                session.input(route, "cancel", nil, nil)
                try await wait("automatic") { find(route, "generated") == nil }
            }
            session.back()
            try await wait("profile after " + route) { session.view?.route == "mine" }
        }

        let library = try XCTUnwrap(kept)
        let list = try library.createPlaylist(name: "Ruta de la costa")
        for i in 1...3 {
            try library.addToPlaylist(id: list.id, song: YouTubeSong(videoId: "qaSong0000\(i)", title: "Marea \(i)", artists: ["Aurora Ríos"], duration: 180))
        }
        session.command("share")
        func local() -> FormNode? { session.forms["share"]?.nodes.first { $0.key.hasPrefix("local.") && $0.label == "Ruta de la costa" } }
        try await wait("local playlist", seconds: 60) { local() != nil }
        XCTAssertEqual(session.view?.page, "mine")
        try await capture(window, name: "Amigos-iOS-compartir")
        session.input("share", try XCTUnwrap(local()).key, nil, nil)
        try await wait("permissions") { find("share", "audience") != nil }
        session.input("share", "audience", "friends", nil)
        try await wait("valid permissions") { find("share", "submit")?.disabled == false }
        try await capture(window, name: "Amigos-iOS-permisos")
        session.input("share", "submit", nil, nil)
        try await wait("published", seconds: 60) { find("share", "copyLink") != nil && find("share", "track.2") != nil }
        session.input("share", "copyLink", nil, nil)
        try await wait("copied link") { find("share", "copyLink")?.items.contains { $0.label == "Copiado" } == true }
        try await capture(window, name: "Amigos-iOS-publicada")
        session.back()
        try await wait("library") { find("share", "tab") != nil }
        session.back()
        try await wait("list in the profile") { session.view?.route == "mine" && session.view?.profile?.lists.count == 1 }
        session.command("playlist", try XCTUnwrap(session.view?.profile?.lists.first).id)
        try await wait("native playlist") { find("playlist", "filter") != nil && find("playlist", "track.2") != nil }
        try await capture(window, name: "Amigos-iOS-playlist")
        session.input("playlist", "withdraw", nil, nil)
        try await wait("withdraw confirmation") { session.forms["playlist"]?.sheet?.key == "confirm" }
        session.input("playlist", "confirmRun", nil, nil)
        try await wait("withdrawn") { session.view?.route == "mine" && session.view?.profile?.lists.isEmpty ?? true }

        session.command("near")
        try await wait("native near") { find("near", "invite") != nil }
        session.input("near", "invite", nil, nil)
        try await wait("invitation") { (find("near", "qr")?.bits.count ?? 0) > 400 }
        try await capture(window, name: "Amigos-iOS-cerca")
        let invitation = try XCTUnwrap(find("near", "code")).text
        session.scanning = true
        session.scanResult(invitation)
        XCTAssertFalse(session.scanning)
        try await wait("own invitation") { find("near", "keep") != nil }
        session.input("near", "revoke", nil, nil)
        try await wait("cancelled invitation") { find("near", "qr") == nil }
        XCTAssertEqual(browsers(window), 0, "Ningún formulario debe abrir un navegador.")

        session.command("friends")
        try await wait("friends") { session.view?.route == "friends" }
        session.command("private")
        try await wait("Tu actividad está oculta") { (session.view?.minutes ?? 0) > 0 && session.view?.pending == false }

        // A new session over the same protected records keeps the account.
        session.retry()
        session.open()
        try await wait("restored", seconds: 60) { session.view?.me != nil && (session.view?.minutes ?? 0) > 0 }
        session.signOut()
        try await wait("signed out") { !session.signed && session.view?.signed == false }
    }
    #endif
}
#endif

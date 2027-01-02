#if os(iOS)
import Combine
import ImageIO
import Observation
import UIKit

/// Owner of the only Friends session. It belongs to the app, not to a view, so events, privacy and the Home summary
/// keep working with Friends closed and without a browser. Twin of SocialState.kt.
@MainActor
@Observable
final class SocialSession: FormHost {
    static let flag = "openfy-social-signed"
    private static let process = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    nonisolated private static let libraryError = "No se pudo leer o guardar la biblioteca en este iPhone."
    nonisolated private static let storageError = "No se puede abrir el almacenamiento protegido de este dispositivo."

    /// Home summary of up to four rows.
    private(set) var summary: [String] = []
    private(set) var showing = false
    private(set) var source = ""
    private(set) var failed = false
    private(set) var ready = false
    private(set) var foreground = false
    private(set) var signed: Bool
    private(set) var view: FriendsView?
    private(set) var visit = 0
    /// List of the page under the side panel. It is not part of the view while the panel is open.
    private(set) var under = ""
    /// Owner of the profile song that is playing.
    private(set) var singing: String?
    /// The profile song could not be heard.
    var clipFailed = false
    private(set) var faces: [String: UIImage] = [:]
    private(set) var banner: FriendsArt<FriendsImage>?
    private(set) var palette: FriendsArt<[String: String]>?
    private(set) var forms: [String: FriendsFormView] = [:]
    /// Forms that SwiftUI draws.
    nonisolated static let nativeForms = ["auth", "edit", "privacy"]
    private(set) var formPictures: [String: FormPicture] = [:]
    private(set) var picked: FriendsMedia?
    /// What the open form wants from the photo library: `avatar` or `banner`.
    var pick: String?
    var scanning = false { didSet { if scanning != oldValue { screenChanged() } } }
    var exporting = false { didSet { if !exporting, oldValue { exportClosed() } } }
    private(set) var document: LibraryDocument?

    @ObservationIgnored var startupTimeout: Duration = .seconds(12)
    @ObservationIgnored private let library: LibraryRepository
    @ObservationIgnored private let playback: PlaybackController
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let store: FriendsStore
    @ObservationIgnored private let origin: String?
    @ObservationIgnored private let script: @Sendable () throws -> String
    @ObservationIgnored private let clip: ProfileClip
    @ObservationIgnored private lazy var nearby = SocialBluetooth()
    @ObservationIgnored private var subscriptions = Set<AnyCancellable>()
    @ObservationIgnored private var engine: SocialRuntime?
    /// Changes with every engine and migration. Late messages of an older one are dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var started: Bool
    @ObservationIgnored private var opening = false
    @ObservationIgnored private var migration: FriendsPage?
    @ObservationIgnored private var deadline: Task<Void, Never>?
    @ObservationIgnored private(set) var pages: [FriendsPage] = []
    @ObservationIgnored private var wanted = Set<String>()
    @ObservationIgnored private var active = false
    @ObservationIgnored private var reduced = false
    @ObservationIgnored private var lastManual: UInt64
    @ObservationIgnored private var lastPlay = ""
    @ObservationIgnored private var export: (page: FriendsPage, id: String)?

    /// `origin` only takes the local test service, and only in the builds that run its tests.
    init(library: LibraryRepository, playback: PlaybackController, defaults: UserDefaults = .standard, store: FriendsStore = FriendsStore(),
         origin: String? = nil, script: @escaping @Sendable () throws -> String = { try SocialRuntime.bundled() }) {
        self.library = library
        self.playback = playback
        self.defaults = defaults
        self.store = store
        self.script = script
        self.origin = Self.allowsLocal && origin?.hasPrefix("http://127.0.0.1:") == true ? origin : nil
        clip = ProfileClip(playback: playback)
        let account = defaults.bool(forKey: Self.flag)
        started = account
        signed = account
        lastManual = playback.socialManual
        Publishers.Merge(playback.queueChanges.eraseToAnyPublisher(), playback.socialChanges.eraseToAnyPublisher())
            .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] in self?.sendPlayback() }.store(in: &subscriptions)
        library.localChanges.debounce(for: .milliseconds(450), scheduler: RunLoop.main)
            .sink { [weak self] in self?.post("changed") }.store(in: &subscriptions)
        library.playlistEdits.sink { [weak self] id in self?.post("changed", ["edited": id]) }.store(in: &subscriptions)
    }

    private static var allowsLocal: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    // MARK: - Screen

    func open(source: String = "") {
        visit += 1
        clearView()
        self.source = source
        started = true
        showing = true
        failed = false
        start()
        sendVisibility()
    }

    func close() {
        guard showing else { return }
        showing = false
        source = ""
        scanning = false
        clearView()
        sendVisibility()
        // Without an account there is nothing to keep up to date.
        if !signed, migration == nil { stop(); started = false }
    }

    func setScreen(active: Bool, reduced: Bool) {
        if active, failed, !showing { failed = false }
        self.active = active
        let changed = self.reduced != reduced
        self.reduced = reduced
        screenChanged(force: changed)
        start()
        if active { sendPlayback() }
    }

    private func screenChanged(force: Bool = false) {
        let next = active && !scanning
        guard next != foreground || force else { return }
        foreground = next
        if !next { stopClip(); nearby.stop() }
        sendVisibility()
    }

    func retry() {
        failed = false
        stop()
        start()
    }

    /// The gesture and the escape action of VoiceOver. A form first closes its own dialog.
    func back() {
        if let view, view.form, !view.native, let page = pages.last(where: { $0.route == view.route && $0.ready }) { page.send("back") }
        else if view.map({ $0.base.isEmpty && $0.route == "friends" }) ?? true { close() }
        else { command("back") }
    }

    /// Dismisses only the side panel when a page is under it.
    func dismiss() {
        if view?.base.isEmpty ?? true { close() } else { command("dismissDrawer") }
    }

    private func clearView() {
        stopClip()
        clipFailed = false
        nearby.stop()
        view = nil
        under = ""
        faces = [:]
        forms = [:]
        endForms()
        wanted.removeAll()
        banner = nil
        palette = nil
    }

    // MARK: - Engine

    private func stop() {
        generation += 1
        deadline?.cancel()
        opening = false
        engine?.close()
        engine = nil
        ready = false
        lastPlay = ""
        migration?.close()
        migration = nil
    }

    private func fail() {
        stop()
        clearView()
        summary = []
        failed = true
    }

    private func expire(after limit: Duration) {
        let current = generation
        deadline?.cancel()
        deadline = Task { [weak self] in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled, let self, self.generation == current, !self.ready else { return }
            self.fail()
        }
    }

    private func start() {
        guard started, engine == nil, migration == nil, !opening, !failed else { return }
        opening = true
        let current = generation
        let former = defaults.object(forKey: Self.flag) != nil && origin == nil
        store.queue.async { [weak self, store] in
            let result = Result { () -> Bool in
                if try store.isImported() { return false }
                if former { return true }
                try store.markImported()
                return false
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == current else { return }
                    self.opening = false
                    switch result {
                    case .success(true): self.migrate()
                    case .success(false): self.launch()
                    case .failure: self.fail()
                    }
                }
            }
        }
    }

    private func launch() {
        guard engine == nil else { return }
        generation += 1
        let current = generation
        let store = self.store
        let reply = SocialReply()
        let next = SocialRuntime(script: script, allowLocal: Self.allowsLocal, receive: { [weak self] packet in
            // Still on the engine thread. Decoding here keeps large messages away from the interface.
            if packet.action == "record" {
                store.queue.async {
                    var answer: Fields = ["id": packet.text("id")]
                    do { answer["data"] = try store.access(packet.text("op"), name: packet.text("name"), value: packet["value"]) }
                    catch { answer["error"] = Self.storageError }
                    reply.engine?.send("reply", answer)
                }
                return
            }
            guard let event = SocialEvent(packet) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == current else { return }
                    self.receive(event)
                }
            }
        }, failed: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == current else { return }
                    self.fail()
                }
            }
        })
        reply.engine = next
        engine = next
        var fields: Fields = ["process": Self.process, "foreground": foreground, "reduced": reduced, "forms": Self.nativeForms]
        fields["origin"] = origin
        next.send("init", fields)
        expire(after: startupTimeout)
    }

    /// Runs once. The former panel kept its records in the browser storage of the same local page.
    private func migrate() {
        generation += 1
        let current = generation
        migration = FriendsPage(receive: { [weak self] page, message in
            guard let self, self.generation == current else { return }
            switch message.text("action") {
            case "ready": page.send("migrate")
            case "installationKey":
                self.onStore({ try $0.installationKey() }) { page, result in
                    switch result {
                    case .success(let key): page.reply(message.text("id"), key)
                    case .failure: page.reply(message.text("id"), error: "No se pudo abrir el llavero. Desbloquea el iPhone e inténtalo de nuevo.")
                    }
                }
            case "import":
                let name = message.text("name")
                let packet = SocialPacket(body: message)
                self.onStore({ store in
                    guard FriendsStore.canImport(name), let value = packet["value"] else { throw CocoaError(.fileWriteInvalidFileName) }
                    try store.access("write", name: name, value: value)
                }) { [weak self] page, result in
                    if case .success = result { page.reply(message.text("id")) } else { self?.fail() }
                }
            case "imported":
                self.onStore({ try $0.markImported() }) { [weak self] _, result in
                    guard let self, case .success = result else { self?.fail(); return }
                    self.stop()
                    self.start()
                }
            // The old records stay in place, so a retry begins again from the same data.
            case "migrationError": self.fail()
            default: break
            }
        }, fail: { [weak self] in
            if let self, self.generation == current { self.fail() }
        })
        expire(after: .seconds(30))
    }

    private func onStore<Value: Sendable>(_ work: @escaping @Sendable (FriendsStore) throws -> Value,
                                          then: @escaping @MainActor (FriendsPage, Result<Value, Error>) -> Void) {
        let current = generation
        store.queue.async { [weak self, store] in
            let result = Result { try work(store) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == current, let page = self.migration else { return }
                    then(page, result)
                }
            }
        }
    }

    private func post(_ action: String, _ fields: Fields = [:]) { if ready { engine?.send(action, fields) } }

    private func sendVisibility() {
        post("visibility", ["visible": showing, "visit": visit, "foreground": foreground, "value": source, "reduced": reduced])
    }

    // MARK: - Requests from the views

    func command(_ target: String, _ value: String = "", kind: String? = nil, data: String? = nil) {
        var fields: Fields = ["target": target, "value": value, "visit": visit]
        fields["kind"] = kind
        fields["data"] = data
        post("command", fields)
    }

    func input(_ route: String, _ key: String, _ value: Any?, _ seq: Int?) {
        var fields: Fields = ["target": route, "key": key, "visit": visit]
        fields["data"] = value
        fields["seq"] = seq
        post("input", fields)
    }

    private func endForms() {
        if !formPictures.isEmpty { formPictures = [:] }
        if picked != nil { picked = nil }
        if pick != nil { pick = nil }
    }

    func wantFormPicture(_ kind: String, _ owner: String, _ id: String) { wantMedia(owner, id, kind, play: kind == "banner") }

    func openPicked(_ route: String, _ url: URL?, banner: Bool) async {
        let current = visit
        do {
            guard let url else { throw FriendsMediaError.open }
            let media = try await FriendsMedia.open(url, banner: banner, temporary: true)
            guard current == visit, forms[route] != nil else { return }
            picked = media
            input(route, "@picked", ["animated": media.animated], nil)
        } catch {
            guard current == visit, forms[route] != nil else { return }
            input(route, "@picked", ["error": (error as? FriendsMediaError ?? .open).rawValue], nil)
        }
    }

    func savePicked(_ route: String, _ crop: FriendsCrop) {
        guard let picked else { return }
        input(route, "@encoding", nil, nil)
        let current = visit
        Task { [weak self] in
            var answer: Fields
            do {
                let result = try await picked.encode(crop) { [weak self] in self?.foreground == true }
                answer = ["parts": result.parts, "fps": result.fps]
                answer["poster"] = result.poster
            } catch { answer = ["error": (error as? FriendsMediaError ?? .open).rawValue] }
            if let self, self.visit == current { self.input(route, "@encoded", answer, nil) }
        }
    }

    func signOut() { post("signout", ["owner": view?.me?.id ?? view?.owner ?? ""]) }

    static func faceKey(_ owner: String, _ id: String, large: Bool) -> String { owner + "/" + id + (large ? "/large" : "") }

    func wantFace(_ owner: String, _ id: String, large: Bool) {
        let key = Self.faceKey(owner, id, large: large)
        guard faces[key] == nil else { return }
        wanted.insert(key)
        wantMedia(owner, id, "avatar")
    }

    func wantMedia(_ owner: String, _ id: String, _ kind: String, play: Bool = false) {
        post("media", ["owner": owner, "id": id, "kind": kind, "visit": visit, "expanded": play])
    }

    func wantPalette(_ owner: String, _ id: String, pixels: [Int]) {
        post("palette", ["owner": owner, "id": id, "visit": visit, "pixels": pixels])
    }

    func toggleAnthem(_ person: Person) { if singing != nil { stopClip() } else { command("anthem", person.id) } }

    func stopClip() {
        clip.stop()
        if singing != nil { singing = nil }
    }

    private func sendPlayback() {
        if playback.status == .playing { clip.stop(restore: false) }
        // CarPlay can play before the phone shows its window.
        if started, engine == nil { start() }
        guard ready else { return }
        let manual = playback.socialManual != lastManual
        lastManual = playback.socialManual
        let song = SocialWire.song(playback.current)
        let entry = playback.queueEntryKeys.indices.contains(playback.index) ? playback.queueEntryKeys[playback.index] : String(playback.index)
        let key = (song?.videoId ?? "") + ":" + entry + ":" + String(playback.status == .playing)
        if !manual, key == lastPlay { return }
        lastPlay = key
        var body: Fields = ["playing": playback.status == .playing, "manual": manual, "position": playback.position, "event": entry]
        if let song, let data = try? JSONEncoder().encode(song) { body["song"] = try? SocialWire.object(data) }
        post("playback", body)
    }

    // MARK: - Messages of the session

    private func receive(_ event: SocialEvent) {
        switch event {
        case .view(let next): if showing, next.visit == visit { show(next) }
        case .face(let owner, let id, let at, let small, let large, let art):
            guard showing, at == visit else { return }
            keep(art, "avatar", owner, id)
            for (image, isLarge) in [(small, false), (large, true)] {
                let key = Self.faceKey(owner, id, large: isLarge)
                if wanted.remove(key) != nil { faces[key] = image }
            }
        case .form(let form): if showing, form.visit == visit { forms[form.route] = form }
        case .banner(let owner, let id, let at, let image):
            if showing, at == visit { keep(image, "banner", owner, id) }
            guard showing, at == visit, view?.profile?.id == owner, view?.profile?.banner == id else { return }
            banner = FriendsArt(key: owner + "/" + id, value: image)
        case .other(let packet): handle(packet.action, packet.body)
        }
    }

    private func keep(_ image: FriendsImage, _ kind: String, _ owner: String, _ id: String) {
        guard !forms.isEmpty else { return }
        formPictures[FormPicture.key(kind, owner, id)] = FormPicture(parts: image.parts, fps: image.fps, still: image.still)
    }

    private func show(_ next: FriendsView) {
        let profile = next.profile
        if singing != nil, profile?.id != singing { stopClip() }
        if clipFailed, profile?.id != view?.profile?.id { clipFailed = false }
        if next.base.isEmpty { under = next.form && next.route != "share" ? next.list : "" }
        if view != next { view = next }
        for name in forms.keys where !next.nativeForm(name) { forms[name] = nil }
        if forms.isEmpty, !next.native, !next.nativeBase { endForms() }
        // A withdrawn person or picture must not stay in memory waiting to be drawn again.
        var visible = Set(next.rows.compactMap { row in row.avatar.map { row.id + "/" + $0 } })
        if let me = next.me, let avatar = me.avatar { visible.insert(me.id + "/" + avatar) }
        if let profile, let avatar = profile.avatar { visible.insert(profile.id + "/" + avatar) }
        let kept = faces.filter { visible.contains($0.key.replacingOccurrences(of: "/large", with: "")) }
        if kept.count != faces.count { faces = kept }
        let art = profile.flatMap { person in person.banner.map { person.id + "/" + $0 } }
        if banner != nil, banner?.key != art { banner = nil }
        if palette != nil, palette?.key != art { palette = nil }
    }

    private func isCurrent(_ message: Fields) -> Bool { showing && message["visit"] as? Int == visit }

    private func handle(_ action: String, _ message: Fields) {
        switch action {
        case "ready":
            ready = true
            deadline?.cancel()
            sendVisibility()
            sendPlayback()
        case "failed": fail()
        case "status":
            signed = message.flag("signed")
            defaults.set(signed, forKey: Self.flag)
            let rows = signed ? (message["summary"] as? [String] ?? []).prefix(4).map { String($0.prefix(520)) } : []
            if summary != rows { summary = rows }
            if !signed { nearby.stop() }
        case "answer", "formState":
            guard isCurrent(message) else { return }
            for page in pages where page.visit == visit {
                if action == "answer" || page.route == message.text("route") && page.list == message.text("list") { page.send(action, message) }
            }
        case "palette":
            guard isCurrent(message), let theme = message["theme"] as? [String: String], let profile = view?.profile,
                  profile.id == message.text("owner"), profile.banner == message.text("id") else { return }
            palette = FriendsArt(key: message.text("owner") + "/" + message.text("id"), value: theme)
        case "anthem":
            let owner = message.text("owner")
            guard isCurrent(message), foreground, view?.profile?.id == owner else { return }
            let token = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
            do {
                try clip.play(token, video: message.text("videoId"), start: message["start"] as? Int ?? -1) { [weak self] failed in
                    guard let self, self.singing == owner else { return }
                    self.singing = nil
                    self.clipFailed = failed
                }
                singing = owner
                clipFailed = false
            } catch { singing = nil; clipFailed = true }
        case "pick": if isCurrent(message) { pick = message.text("kind") == "banner" ? "banner" : "avatar" }
        case "scrubPreview": if foreground { clip.scrub(message.text("token"), message["start"] as? Int) }
        case "stopPreview": clip.stop(message.text("token"))
        case "searchSongs", "preview":
            let id = message.text("id")
            let target = engine
            let reply: Reply = { [weak target] data, error in
                var answer: Fields = ["id": id]
                answer["data"] = data
                answer["error"] = error
                target?.send("reply", answer)
            }
            do {
                try listen(action, id, message, reply: reply) { [weak target] in target?.send("previewProgress", $0) }
            } catch { reply(nil, Self.libraryError) }
        case "external":
            if isCurrent(message), let url = URL(string: message.text("url")), SocialWire.oauthURL(url) { UIApplication.shared.open(url) }
        case "play": if isCurrent(message) { try? play(message) }
        case "catalog", "save":
            var answer: Fields = ["id": message.text("id")]
            do { answer["data"] = try exchange(action, message) } catch { answer["error"] = Self.libraryError }
            engine?.send("reply", answer)
        default: break
        }
    }

    private func exchange(_ action: String, _ message: Fields) throws -> Fields? {
        if action == "catalog" { return try SocialWire.catalog(library.exportLibrary()) }
        try library.importLibrary(backup(message))
        return nil
    }

    private func backup(_ message: Fields) throws -> Data {
        guard let value = message.object("library") else { throw CocoaError(.fileReadCorruptFile) }
        let filtered = try SocialWire.catalog(JSONSerialization.data(withJSONObject: value))
        return try JSONSerialization.data(withJSONObject: ["version": 1, "library": filtered] as Fields)
    }

    private func play(_ message: Fields) throws {
        let rows = message.objects("songs")
        guard rows.count <= 5000, let index = message["start"] as? Int, rows.indices.contains(index) else { throw CocoaError(.fileReadCorruptFile) }
        let songs = try JSONDecoder().decode([YouTubeSong].self, from: JSONSerialization.data(withJSONObject: rows))
        guard songs.allSatisfy({ SocialWire.video($0.videoId) }) else { throw CocoaError(.fileReadCorruptFile) }
        clip.stop(restore: false)
        singing = nil
        playback.play(songs.map { Track(song: $0) }, startAt: index)
    }

    // MARK: - Temporary forms

    /// Opens the page of one form. The view that shows it must call `closePage`.
    func openPage(_ route: String) -> FriendsPage {
        let page = FriendsPage(route: route, list: view?.route == route ? view?.list ?? "" : "", visit: visit,
                               receive: { [weak self] in self?.receiveForm($0, $1) }, fail: { [weak self] in self?.fail() })
        pages.append(page)
        return page
    }

    func closePage(_ page: FriendsPage) {
        pages.removeAll { $0 === page }
        if export?.page === page { export = nil; document = nil; exporting = false }
        if pages.isEmpty { stopClip(); nearby.stop() }
        page.close()
    }

    /// Brings a form that waited under the side panel up to date.
    func refreshPage(_ page: FriendsPage) { post("formReady", ["target": page.route, "visit": visit]) }

    private func receiveForm(_ page: FriendsPage, _ message: Fields) {
        let action = message.text("action"), id = message.text("id")
        guard action != "ready", isCurrent(message), message.text("target") == view?.route, page.route == view?.route else { return }
        switch action {
        case "call", "formReady", "watch": post(action, message)
        case "navigate": command(message.text("command"), message.text("value"))
        case "close": dismiss()
        case "near":
            guard foreground else { nearby.stop(); return }
            nearby.receive = { [weak self] value in
                guard let self, self.foreground else { return }
                for page in self.pages { page.send("near", ["value": value]) }
            }
            nearby.start(message.text("token"))
        case "scan": if foreground { scanning = true }
        case "external": if let url = URL(string: message.text("url")), SocialWire.oauthURL(url) { UIApplication.shared.open(url) }
        case "scrubPreview": if foreground { clip.scrub(message.text("token"), message["start"] as? Int) }
        case "stopPreview": clip.stop(message.text("token"))
        case "play": do { try play(message) } catch {}
        case "catalog", "save", "export", "searchSongs", "preview":
            guard SocialWire.token(id) != nil else { return }
            do { try answer(action, page, id, message) } catch { page.reply(id, error: Self.libraryError) }
        default: break
        }
    }

    private func answer(_ action: String, _ page: FriendsPage, _ id: String, _ message: Fields) throws {
        switch action {
        case "export":
            guard export == nil else { throw CocoaError(.fileWriteUnknown) }
            document = LibraryDocument(data: try backup(message))
            export = (page, id)
            exporting = true
        case "searchSongs", "preview":
            try listen(action, id, message, reply: { [weak page] data, error in page?.reply(id, data, error: error) }) { [weak page] in
                page?.send("previewProgress", $0)
            }
        default: page.reply(id, try exchange(action, message))
        }
    }

    private typealias Reply = @MainActor (_ data: Any?, _ error: String?) -> Void

    /// Songs and fragments, for the forms of SwiftUI and for the temporary pages.
    private func listen(_ action: String, _ id: String, _ message: Fields, reply: @escaping Reply,
                        progress: @escaping @MainActor (Fields) -> Void) throws {
        if action == "searchSongs" {
            let query = message.text("query"), cursor = message["cursor"] as? String
            guard (2...120).contains(query.utf16.count), (cursor?.utf16.count ?? 0) <= 8192 else { throw CocoaError(.fileReadCorruptFile) }
            let catalog = clip.catalog
            Task {
                do {
                    let result = try await catalog.searchSongs(query, cursor: cursor)
                    reply(try SocialWire.object(JSONEncoder().encode(result)), nil)
                } catch { reply(nil, "No se pudo consultar el catálogo.") }
            }
        } else {
            guard foreground else { throw CocoaError(.fileReadUnknown) }
            let token = message.text("token")
            singing = nil
            try clip.play(token, video: message.text("videoId"), start: message["start"] as? Int ?? -1, progress: { start, elapsed in
                progress(["id": id, "token": token, "start": start, "elapsed": elapsed])
            }) { failed in reply(nil, failed ? "No se pudo escuchar el fragmento." : nil) }
        }
    }

    /// The system sheet does not report a cancellation.
    private func exportClosed() {
        guard let id = export?.id else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            if let self, self.export?.id == id { self.finishExport(.failure(CancellationError())) }
        }
    }

    func finishExport(_ result: Result<URL, Error>) {
        guard let (page, id) = export else { return }
        export = nil
        document = nil
        if case .success = result { page.reply(id) } else { page.reply(id, error: "No se guardó la copia. Tu cuenta se conserva.") }
    }

    func scanResult(_ value: String) {
        guard showing, scanning, SocialWire.invitation(value) else { return }
        scanning = false
        for page in pages { page.send("scan", ["value": value]) }
    }
}

/// The storage answers to the engine that asked, even if another one has started since then.
private final class SocialReply: @unchecked Sendable {
    // Set before the first message is sent.
    weak var engine: SocialRuntime?
}

/// Decoded on the engine thread.
enum SocialEvent: @unchecked Sendable {
    case view(FriendsView)
    case form(FriendsFormView)
    case face(owner: String, id: String, visit: Int, small: UIImage?, large: UIImage?, FriendsImage)
    case banner(owner: String, id: String, visit: Int, FriendsImage)
    case other(SocialPacket)

    init?(_ packet: SocialPacket) {
        switch packet.action {
        case "view":
            guard let view = FriendsView(packet.body) else { return nil }
            self = .view(view)
        case "form":
            guard let form = FriendsFormView(packet.body) else { return nil }
            self = .form(form)
        case "media":
            guard let image = FriendsImage(packet.body), let visit = packet["visit"] as? Int else { return nil }
            let owner = packet.text("owner"), id = packet.text("id")
            if packet.text("kind") == "avatar" {
                // Rows show 44 points and a profile up to 130.
                self = .face(owner: owner, id: id, visit: visit, small: friendsPicture(image.parts[0], pixels: 132),
                             large: friendsPicture(image.parts[0], pixels: 390), image)
            } else { self = .banner(owner: owner, id: id, visit: visit, image) }
        default: self = .other(packet)
        }
    }
}

/// Decodes at the size that is drawn, ready to show.
func friendsPicture(_ data: Data, pixels: Int) -> UIImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
}
#endif

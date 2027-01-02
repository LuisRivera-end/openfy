import AppKit
import Combine
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Amigos on the Mac. The session is the one Windows and Android share; here live the native state of the views, the
/// forms and everything the session asks from the player and the library.
@MainActor
@Observable
final class SocialModel: FormHost {
    enum Phase: Equatable { case idle, starting, ready, failed }

    static let signedKey = "openfy.social.signed"

    private(set) var phase = Phase.idle
    private(set) var isOpen = false
    private(set) var view: SocialView?
    private(set) var signed: Bool
    private(set) var identity: SocialIdentity?
    private(set) var summary: [String] = []
    private(set) var pageForm: SocialForm?
    private(set) var panelForm: SocialForm?
    /// What the session describes for the forms that SwiftUI draws.
    private(set) var forms: [String: FriendsFormView] = [:]
    private(set) var formPictures: [String: FormPicture] = [:]
    private(set) var picked: FriendsMedia?
    private(set) var avatars: [String: NSImage] = [:]
    private(set) var banner: SocialBanner?
    private(set) var palettes: [String: [String: String]] = [:]
    private(set) var ownAvatar: NSImage?
    private(set) var ownBanner: NSImage?
    private(set) var cardTheme: [String: String]?
    /// Pictures are asked for again when it changes.
    private(set) var mediaRound = 0
    /// How many steps back can be undone.
    private(set) var forwardSteps = 0
    private(set) var foreground = false
    /// The colours of the window, without the tint of any page.
    private(set) var baseColors: OpenfyColors?
    let preview: SocialPreview

    @ObservationIgnored private(set) var status = SocialStatus()
    /// Called when the privacy of what plays may have changed.
    @ObservationIgnored var statusChanged: (() -> Void)?
    /// Nil means the public service.
    @ObservationIgnored private let origin: String?
    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private let store: SocialStore
    @ObservationIgnored private let process = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    @ObservationIgnored private var runtime: SocialRuntime?
    @ObservationIgnored private var visit = 0
    @ObservationIgnored private var source = ""
    @ObservationIgnored private var shortcut: String?
    @ObservationIgnored private var subscriptions = Set<AnyCancellable>()
    @ObservationIgnored private var lastPlayback = ""
    @ObservationIgnored private var lastManual: UInt64 = 0
    @ObservationIgnored private var requested = Set<String>()
    @ObservationIgnored private var startup: Task<Void, Never>?
    @ObservationIgnored private var leaving: Task<Void, Never>?
    @ObservationIgnored private var exporting = false
    @ObservationIgnored private var choosing = false
    @ObservationIgnored private var cardOpen = false
    @ObservationIgnored private lazy var nearby: SocialBluetooth = {
        let radio = SocialBluetooth()
        radio.receive = { [weak self] value in
            guard let self, self.isOpen, self.foreground else { return }
            self.panelForm?.send(["action": "near", "value": value])
        }
        return radio
    }()
    @ObservationIgnored private lazy var songCatalog = Catalog(runtime: ProviderRuntime())
    @ObservationIgnored private var nearbyStarted = false

    init(services: AppServices) {
        self.services = services
        let isolated = SocialRehearsal.isolated
        origin = isolated ? SocialRehearsal.origin : nil
        store = SocialStore(root: isolated ? FileManager.default.temporaryDirectory.appendingPathComponent("openfy-social-" + UUID().uuidString)
                            : services.filesRoot)
        signed = services.preferencesDefaults.bool(forKey: Self.signedKey)
        preview = SocialPreview(playback: services.playback)
        status.signed = signed
    }

    // MARK: - Layout

    /// The panel on the right is on screen.
    var showsPanel: Bool { isOpen && (view?.showsPanel ?? opensInPanel) }
    /// Amigos covers the page of the section.
    var showsPage: Bool { isOpen && (view.map { $0.page != nil } ?? !opensInPanel) }
    var showsSheet: Bool { isOpen && view?.route == "share" }
    private var opensInPanel: Bool { source.isEmpty && (shortcut == nil || !signed) }
    var isPrivate: Bool { view.map { $0.pending || $0.minutes > 0 } ?? false }

    /// The theme of the profile behind what is on screen.
    var profileTheme: [String: String]? {
        guard isOpen, let view, view.showsProfile, let person = view.profile else { return nil }
        if let banner = person.banner, let theme = palettes[person.id + "/" + banner] { return theme }
        return person.theme
    }

    // MARK: - Life of the session

    func start() {
        if signed { prepare() }
    }

    func stop() {
        close()
        nearby.stop()
        startup?.cancel()
        leaving?.cancel()
        subscriptions.removeAll()
        runtime?.stop()
        runtime = nil
        phase = .idle
    }

    private func prepare() {
        guard runtime == nil else { return }
        guard let script = SocialSchemeHandler.folder?.appendingPathComponent("session.js") else { phase = .failed; return }
        phase = .starting
        let runtime = SocialRuntime(script: script, store: store, allowsLocal: origin != nil) { [weak self] in self?.receive($0) }
        self.runtime = runtime
        var message: [String: Any] = ["action": "init", "process": process, "foreground": foreground, "reduced": reducedMotion,
                                      "forms": SocialView.nativeForms]
        if let origin { message["origin"] = origin }
        runtime.send(SocialPacket(body: message))
        startup = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, let self, self.phase == .starting else { return }
            self.fail()
        }
        guard subscriptions.isEmpty else { return }
        let playback = services.playback, library = services.library
        lastManual = playback.socialManual
        Publishers.Merge(playback.queueChanges.eraseToAnyPublisher(), playback.socialChanges.eraseToAnyPublisher())
            .debounce(for: .milliseconds(130), scheduler: RunLoop.main)
            .sink { [weak self] in self?.sendPlayback() }.store(in: &subscriptions)
        library.localChanges.debounce(for: .milliseconds(450), scheduler: RunLoop.main)
            .sink { [weak self] in self?.send("changed") }.store(in: &subscriptions)
        library.playlistEdits.receive(on: RunLoop.main)
            .sink { [weak self] in self?.send("changed", ["edited": $0]) }.store(in: &subscriptions)
    }

    private func fail() {
        runtime?.stop()
        runtime = nil
        startup?.cancel()
        phase = .failed
        reset()
        summary = []
        // Without a session nobody can confirm that sharing is allowed.
        if signed { apply(SocialStatus(signed: true, hidden: true)) }
    }

    func retry() {
        phase = .idle
        visit += 1
        prepare()
    }

    private var reducedMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func send(_ action: String, _ fields: [String: Any] = [:]) {
        guard phase == .ready else { return }
        var body = fields
        body["action"] = action
        runtime?.send(SocialPacket(body: body))
    }

    // MARK: - Opening and closing

    /// `source` is a link, or the identifier of the playlist to share. `shortcut` opens one's own pages from the sidebar.
    func open(source: String = "", shortcut: String? = nil) {
        reset()
        visit += 1
        self.source = source
        self.shortcut = shortcut
        isOpen = true
        if phase == .failed { phase = .idle }
        prepare()
        sendVisibility()
    }

    func close() {
        guard isOpen else { return }
        if preview.key != "card" { preview.end() }
        isOpen = false
        source = ""
        shortcut = nil
        reset()
        sendVisibility()
    }

    /// The button of the toolbar: opens the panel, closes it or brings it over the page.
    func toggle() {
        if !isOpen { open() } else if showsPanel { dismissPanel() } else { command("friends") }
    }

    func dismissPanel() {
        if let view, view.showsPanel, view.page != nil { command("dismissDrawer") } else { close() }
    }

    /// Back, Escape and the side button of the mouse.
    func back() {
        guard let view, view.route != "friends" else { return dismissPanel() }
        // A form closes its own dialog first, and otherwise asks to go back.
        let form = [panelForm, pageForm].compactMap { $0 }.first { $0.loaded && !$0.suspended }
        if let form { form.send(["action": "back"]) } else { command("back") }
    }

    func forward() {
        if forwardSteps > 0 { command("forward") }
    }

    private func reset() {
        if nearbyStarted { nearby.stop(); nearbyStarted = false }
        pageForm?.close()
        panelForm?.close()
        pageForm = nil
        panelForm = nil
        forms = [:]
        endForms()
        view = nil
        avatars = [:]
        banner = nil
        palettes = [:]
        requested = []
        forwardSteps = 0
    }

    private func sendVisibility() {
        var fields: [String: Any] = ["visible": isOpen, "visit": visit, "value": source, "foreground": foreground,
                                     "reduced": reducedMotion]
        if let shortcut { fields["target"] = shortcut }
        send("visibility", fields)
    }

    func command(_ target: String, _ value: String = "", kind: String? = nil, data: String? = nil) {
        switch target {
        case "back", "dismissDrawer": forwardSteps = min(50, forwardSteps + 1)
        case "forward": forwardSteps = max(0, forwardSteps - 1)
        case "now", "last", "anthem", "accept", "reject", "follow", "unfollow", "remove", "report", "query", "clear", "private",
             "retry", "dismiss": break
        default: forwardSteps = 0
        }
        var fields: [String: Any] = ["target": target, "value": value, "visit": visit]
        fields["kind"] = kind
        fields["data"] = data
        send("command", fields)
    }

    func input(_ route: String, _ key: String, _ value: Any?, _ seq: Int?) {
        var fields: [String: Any] = ["target": route, "key": key, "visit": visit]
        fields["data"] = value
        fields["seq"] = seq
        send("input", fields)
    }

    private func endForms() {
        if !formPictures.isEmpty { formPictures = [:] }
        if picked != nil { picked = nil }
    }

    func wantFormPicture(_ kind: String, _ owner: String, _ id: String) {
        send("media", ["kind": kind, "owner": owner, "id": id, "visit": visit, "expanded": kind == "banner"])
    }

    private func pick(banner: Bool) {
        guard let route = forms.keys.first(where: { $0 == view?.route }), !choosing else { return }
        choosing = true
        let panel = NSOpenPanel()
        panel.allowedContentTypes = FriendsMedia.photos + (banner ? FriendsMedia.videos : [])
        panel.allowsMultipleSelection = false
        let current = visit
        Task { [weak self] in
            let answer = await panel.begin()
            guard let self else { return }
            self.choosing = false
            guard answer == .OK, let url = panel.url, self.visit == current else { return }
            await self.openPicked(route, url, banner: banner)
        }
    }

    func openPicked(_ route: String, _ url: URL, banner: Bool) async {
        let current = visit
        guard forms[route] != nil else { return }
        var result: [String: Any]
        var media: FriendsMedia?
        do {
            let opened = try await FriendsMedia.open(url, banner: banner)
            media = opened
            result = ["animated": opened.animated]
        } catch { result = ["error": (error as? FriendsMediaError ?? .open).rawValue] }
        guard visit == current, forms[route] != nil else { return }
        if let media { picked = media }
        input(route, "@picked", result, nil)
    }

    func savePicked(_ route: String, _ crop: FriendsCrop) {
        guard let picked else { return }
        input(route, "@encoding", nil, nil)
        let current = visit
        Task { [weak self] in
            var answer: [String: Any]
            do {
                let result = try await picked.encode(crop) { [weak self] in self?.foreground == true }
                answer = ["parts": result.parts, "fps": result.fps]
                answer["poster"] = result.poster
            } catch { answer = ["error": (error as? FriendsMediaError ?? .open).rawValue] }
            if let self, self.visit == current { self.input(route, "@encoded", answer, nil) }
        }
    }

    func signOut() {
        guard let owner = identity?.owner ?? view?.owner else { return }
        send("signout", ["owner": owner])
    }

    /// The main window can be seen. Being covered for a moment does not count as leaving.
    func setForeground(_ value: Bool) {
        leaving?.cancel()
        leaving = nil
        guard value != foreground else { return }
        if value { applyForeground(true); return }
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.applyForeground(false)
        }
    }

    private func applyForeground(_ value: Bool) {
        foreground = value
        if value {
            requested = []
            mediaRound += 1
        } else {
            preview.end()
            if nearbyStarted { nearby.stop(); nearbyStarted = false }
        }
        sendVisibility()
        for form in [pageForm, panelForm].compactMap({ $0 }) where !form.suspended { sendAppearance(form) }
    }

    // MARK: - Session messages

    private func receive(_ packet: SocialPacket) {
        guard runtime != nil else { return }
        if let next = packet.view { show(next); return }
        let body = packet.body
        switch packet.action {
        case "ready":
            startup?.cancel()
            phase = .ready
            lastPlayback = ""
            sendVisibility()
            sendPlayback()
            send("card", ["expanded": cardOpen])
        case "failed": fail()
        case "status":
            let value = SocialStatus(signed: body["signed"] as? Bool ?? false, hidden: body["private"] as? Bool ?? false,
                                     enabled: body["enabled"] as? Bool ?? false, expires: body["expires"] as? Double ?? 0,
                                     epoch: body["epoch"] as? Int ?? 0)
            apply(value)
            let rows = value.signed ? (body["summary"] as? [String] ?? []).prefix(4).filter { (1...520).contains($0.count) } : []
            if summary != rows { summary = rows }
        case "identity": showIdentity(body)
        case "portrait": showPortrait(body)
        case "cardPalette":
            if let identity, body["owner"] as? String == identity.owner, body["id"] as? String == identity.banner {
                cardTheme = body["theme"] as? [String: String]
            }
        case "form": if current(body), let form = FriendsFormView(body) { forms[form.route] = form }
        case "pick": if current(body) { pick(banner: body["kind"] as? String == "banner") }
        case "searchSongs": if current(body) { searchSongs(body, nil) }
        case "preview":
            if current(body) {
                fragment(body, form: nil) { [weak self] in self?.send("previewProgress", $0) }
            }
        case "scrubPreview": scrub(body)
        case "stopPreview": if let token = body["token"] as? String { preview.end(token) }
        case "external":
            if current(body), let url = (body["url"] as? String).flatMap(URL.init(string:)), SocialWire.oauthURL(url) { NSWorkspace.shared.open(url) }
        case "media": if current(body) { showMedia(body) }
        case "palette":
            if current(body), let owner = body["owner"] as? String, let id = body["id"] as? String,
               let theme = body["theme"] as? [String: String] {
                palettes[owner + "/" + id] = theme
                appearanceChanged()
            }
        case "anthem":
            if current(body), foreground, let video = body["videoId"] as? String {
                listen("page", video: video, start: body["start"] as? Int ?? 0)
            }
        case "formState":
            if current(body), let route = body["route"] as? String {
                for form in [pageForm, panelForm] where form?.target == route { form?.send(body) }
            }
        case "answer": if current(body) { pageForm?.send(body); panelForm?.send(body) }
        case "play": if isOpen, current(body) { play(body) }
        case "catalog", "save": library(body, action: packet.action, form: nil)
        default: break
        }
    }

    private func current(_ body: [String: Any]) -> Bool { isOpen && body["visit"] as? Int == visit }

    private func apply(_ next: SocialStatus) {
        var value = next
        // The permission never lasts longer than one renewal, whatever the clock of the service says.
        value.expires = min(value.expires, Date().timeIntervalSince1970 * 1000 + 65_000)
        if signed != value.signed {
            signed = value.signed
            services.preferencesDefaults.set(value.signed, forKey: Self.signedKey)
        }
        if !value.signed { clearIdentity() }
        guard status != value else { return }
        status = value
        statusChanged?()
    }

    private func show(_ next: SocialView) {
        guard isOpen, next.visit == visit else { return }
        let before = view
        guard before != next else { return }
        view = next
        if before?.page != next.page || before?.profile?.id != next.profile?.id {
            if preview.key == "page" { preview.end() }
            if next.profile?.id != banner?.owner { banner = nil }
        }
        // What the session hid needs its permission again.
        if before?.lost != next.lost || before?.rows.isEmpty != next.rows.isEmpty || before?.profile?.id != next.profile?.id {
            requested = []
            mediaRound += 1
        }
        arrangeForms(next)
        appearanceChanged()
    }

    private func arrangeForms(_ view: SocialView) {
        for name in forms.keys where name != view.route && name != view.page { forms[name] = nil }
        if forms.isEmpty, !view.drawsForm(view.route), !(view.page.map(view.drawsForm) ?? false) { endForms() }
        let overlay = ["auth", "near", "share"].contains(view.route) && !view.drawsForm(view.route) ? view.route : nil
        if panelForm?.target != overlay || overlay == "auth" && panelForm?.list != view.list {
            panelForm?.close()
            panelForm = overlay.map { SocialForm(target: $0, list: view.list, model: self) }
        }
        if overlay != "near", nearbyStarted { nearby.stop(); nearbyStarted = false }
        let page = view.page.flatMap { SocialView.forms.contains($0) && !view.drawsForm($0) ? $0 : nil }
        // Behind the panel the session no longer says which list the page shows: it is still the same one.
        let same = pageForm?.target == page && (view.showsPanel || pageForm?.list == view.list)
        if !same {
            pageForm?.close()
            pageForm = page.map { SocialForm(target: $0, list: view.list, model: self) }
        }
        pageForm?.suspended = view.showsPanel
    }

    // MARK: - Forms

    func formLoaded(_ form: SocialForm) { sendAppearance(form) }

    func resume(_ form: SocialForm) {
        sendAppearance(form)
        send("formReady", ["target": form.target, "visit": visit])
    }

    func updateAppearance(_ colors: OpenfyColors) {
        guard baseColors !== colors else { return }
        baseColors = colors
        appearanceChanged()
    }

    private func appearanceChanged() {
        for form in [pageForm, panelForm].compactMap({ $0 }) { sendAppearance(form) }
    }

    /// Tallest sheet that fits in the window.
    @ObservationIgnored var sheetLimit: CGFloat = 740 {
        didSet {
            guard sheetLimit != oldValue else { return }
            panelForm?.send(["action": "sheetLimit", "height": Double(sheetLimit)])
        }
    }

    private func sendAppearance(_ form: SocialForm) {
        guard let colors = baseColors else { return }
        var message: [String: Any] = [
            "action": "visibility", "target": form.target, "height": Double(sheetLimit), "visible": isOpen,
            "foreground": foreground, "source": source, "visit": visit, "process": process,
            "theme": colors.style.rawValue, "light": !colors.isDark,
            "palette": ["bg": colors.bg, "text": colors.text, "surface": colors.surface, "raised": colors.raised,
                        "accent": colors.accent, "text-muted": colors.textMuted, "on-accent": colors.onAccent].mapValues(Self.hex),
        ]
        message["shortcut"] = shortcut
        if form === panelForm, var theme = profileTheme {
            message["light"] = theme["colorScheme"] == "light"
            theme["colorScheme"] = nil
            if form.target != "share" {
                theme["--of-surface"] = theme["--of-top"]
                theme["--of-drawer-end"] = theme["--of-bg"]
                theme["--of-accent"] = theme["--text"]
                theme["--of-ink"] = theme["--of-bg"]
            }
            message["profile"] = theme
        }
        form.send(message)
    }

    static func hex(_ color: Color) -> String {
        guard let value = NSColor(color).usingColorSpace(.sRGB) else { return "#000000" }
        func byte(_ part: CGFloat) -> Int { Int((min(max(part, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(value.redComponent), byte(value.greenComponent), byte(value.blueComponent))
    }

    func receive(_ packet: [String: Any], action: String, from form: SocialForm) {
        guard isOpen, packet["visit"] as? Int == visit, packet["target"] as? String == form.target,
              form === pageForm || form === panelForm else { return }
        switch action {
        case "call", "formReady", "watch": if phase == .ready { runtime?.send(SocialPacket(body: packet)) }
        case "navigate": if let target = packet["command"] as? String { command(target, packet["value"] as? String ?? "") }
        case "close": dismissPanel()
        case "near":
            let token = packet["token"] as? String ?? ""
            if foreground, form.target == "near", SocialWire.token(token) != nil {
                nearbyStarted = true
                nearby.start(token)
            } else if nearbyStarted {
                nearby.stop()
                nearbyStarted = false
            }
        case "catalog", "save", "export": library(packet, action: action, form: form)
        case "searchSongs": searchSongs(packet, form)
        case "preview":
            fragment(packet, form: form) { [weak form] progress in
                var body = progress
                body["action"] = "previewProgress"
                form?.send(body)
            }
        case "scrubPreview": scrub(packet)
        case "stopPreview": if let token = packet["token"] as? String { preview.end(token) }
        case "play": play(packet)
        case "external":
            if let url = (packet["url"] as? String).flatMap(URL.init(string:)), SocialWire.oauthURL(url) { NSWorkspace.shared.open(url) }
        case "shortcut":
            guard form.target != "share", let key = packet["key"] as? String, key.count <= 16 else { return }
            let flags: NSEvent.ModifierFlags = packet["shift"] as? Bool == true ? [.shift] : []
            if let action = ShortcutRouter.command(key, flags: flags) { ShortcutRouter.shared.perform(action) }
        default: break
        }
    }

    /// Without a form, the answer goes to the session.
    private func fragment(_ packet: [String: Any], form: SocialForm?, progress: @escaping @MainActor ([String: Any]) -> Void) {
        let id = packet["id"] as? String ?? "", token = packet["token"] as? String ?? ""
        guard SocialWire.token(id) != nil else { return }
        guard SocialWire.token(token) != nil else { return reply(id, error: SocialRules.genericError, form: form) }
        let page = form != nil
        listen(token, video: packet["videoId"] as? String ?? "", start: packet["start"] as? Int ?? -1,
               progress: { progress(["token": token, "id": id, "start": $0, "elapsed": $1]) },
               finished: { [weak self, weak form] failed in
            guard !page || form != nil else { return }
            self?.reply(id, error: failed ? "No se pudo escuchar el fragmento." : nil, form: form)
        })
    }

    private func scrub(_ packet: [String: Any]) {
        guard let token = packet["token"] as? String, token == preview.key else { return }
        let cue = packet["start"] as? Int
        if cue.map(SocialWire.validCue) ?? true { preview.move(cue) }
    }

    private func reply(_ id: String, data: Any? = nil, error: String? = nil, form: SocialForm?) {
        var body: [String: Any] = ["action": "reply", "id": id]
        body["data"] = data
        body["error"] = error
        if let form { form.send(body) } else { runtime?.send(SocialPacket(body: body)) }
    }

    // MARK: - Library and catalog

    /// Filtering a large library parses several megabytes: only reading and writing the database stay on the main thread.
    private func library(_ packet: [String: Any], action: String, form: SocialForm?) {
        guard let id = packet["id"] as? String, SocialWire.token(id) != nil else { return }
        if action == "export" {
            guard !exporting else { return reply(id, error: SocialRules.genericError, form: form) }
            exporting = true
        }
        let input = SocialPacket(body: packet["library"] as? [String: Any] ?? [:])
        let library = services.library
        Task { [weak self] in
            defer { if action == "export" { self?.exporting = false } }
            do {
                if action == "catalog" {
                    let saved = try library.exportLibrary()
                    let result = try await Task.detached(priority: .utility) { SocialPacket(body: try SocialWire.catalog(saved)) }.value
                    self?.reply(id, data: result.body, form: form)
                    return
                }
                let bytes = try await Task.detached(priority: .utility) {
                    let filtered = try SocialWire.catalog(JSONSerialization.data(withJSONObject: input.body))
                    return try JSONSerialization.data(withJSONObject: ["version": 1, "library": filtered])
                }.value
                if action == "save" {
                    try library.importLibrary(bytes)
                } else if try await !Self.save(bytes) {
                    self?.reply(id, error: "Se canceló la exportación. Tu cuenta se conserva.", form: form)
                    return
                }
                self?.reply(id, form: form)
            } catch { self?.reply(id, error: SocialRules.genericError, form: form) }
        }
    }

    private static func save(_ data: Data) async throws -> Bool {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Openfy-biblioteca.json"
        panel.allowedContentTypes = [.json]
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow, await panel.beginSheetModal(for: window) == .OK,
              let url = panel.url else { return false }
        try data.write(to: url, options: .atomic)
        return true
    }

    private func searchSongs(_ packet: [String: Any], _ form: SocialForm?) {
        guard let id = packet["id"] as? String, SocialWire.token(id) != nil else { return }
        let query = (packet["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cursor = packet["cursor"] as? String
        guard (2...120).contains(query.utf16.count), (cursor?.utf8.count ?? 0) <= 8192 else {
            return reply(id, error: SocialRules.genericError, form: form)
        }
        let page = form != nil
        Task { [weak self, weak form] in
            guard let self, !page || form != nil else { return }
            do {
                let page = try await self.songCatalog.searchSongs(query, cursor: cursor)
                self.reply(id, data: try SocialWire.object(JSONEncoder().encode(page)), form: form)
            } catch { self.reply(id, error: "No se pudo consultar el catálogo.", form: form) }
        }
    }

    // MARK: - Playback

    private func play(_ packet: [String: Any]) {
        preview.end(restore: false)
        guard let raw = packet["songs"] as? [[String: Any]], raw.count <= 5000, let start = packet["start"] as? Int,
              raw.indices.contains(start), let data = try? JSONSerialization.data(withJSONObject: raw),
              let songs = try? JSONDecoder().decode([YouTubeSong].self, from: data), songs.allSatisfy(SocialRules.valid) else { return }
        services.playback.play(songs.map { Track(song: $0) }, startAt: start)
    }

    private func sendPlayback() {
        let playback = services.playback
        let playing = playback.status == .playing
        if playing { preview.end(restore: false) }
        guard phase == .ready else { return }
        let manual = playback.socialManual != lastManual
        let song = SocialWire.song(playback.current).flatMap { SocialRules.valid($0) ? $0 : nil }
        let entry = playback.queueEntryKeys.indices.contains(playback.index) ? playback.queueEntryKeys[playback.index] : ""
        let key = [song?.videoId ?? "", entry, String(playing)].joined(separator: ":")
        guard manual || key != lastPlayback else { return }
        lastManual = playback.socialManual
        lastPlayback = key
        let position = playback.songPosition
        var body: [String: Any] = ["playing": playing, "manual": manual, "position": position.isFinite ? position : 0, "event": entry]
        if let song, let data = try? JSONEncoder().encode(song) { body["song"] = try? SocialWire.object(data) }
        send("playback", body)
    }

    private func listen(_ key: String, video: String, start: Int, progress: ((Int, Double) -> Void)? = nil,
                        finished: ((Bool) -> Void)? = nil) {
        do {
            guard foreground else { throw CocoaError(.userCancelled) }
            try preview.listen(key: key, video: video, start: start, progress: progress, finished: finished)
        } catch { finished?(true) }
    }

    func toggleAnthem() {
        if preview.key == "page" { preview.end() } else if let id = view?.profile?.id { command("anthem", id) }
    }

    func toggleCardAnthem() {
        if preview.key == "card" { preview.end(); return }
        guard let identity, let song = identity.anthem else { return }
        listen("card", video: song.videoId, start: identity.anthemStart ?? 0)
    }

    // MARK: - Pictures

    func avatar(_ person: SocialPerson) -> NSImage? { person.avatar.flatMap { avatars[person.id + "/" + $0] } }

    func requestPicture(_ kind: String, owner: String, id: String?, moving: Bool = false) {
        guard let id, isOpen, foreground, phase == .ready, view?.lost == false else { return }
        if kind == "avatar", avatars[owner + "/" + id] != nil { return }
        if kind == "banner", !moving, banner?.owner == owner, banner?.id == id { return }
        guard requested.insert([kind, owner, id, String(moving)].joined(separator: "/")).inserted else { return }
        send("media", ["kind": kind, "owner": owner, "id": id, "visit": visit, "expanded": moving])
    }

    private func showMedia(_ body: [String: Any]) {
        guard let owner = body["owner"] as? String, let id = body["id"] as? String, let parts = body["parts"] as? [String],
              !parts.isEmpty else { return }
        let visit = visit
        let fps = body["fps"] as? Double ?? 1, still = body["still"] as? Bool ?? false
        if !forms.isEmpty {
            let data = parts.prefix(60).compactMap { Data(base64Encoded: $0) }
            if !data.isEmpty {
                formPictures[FormPicture.key(body["kind"] as? String ?? "", owner, id)] = FormPicture(parts: data, fps: min(10, max(1, fps)), still: still)
            }
        }
        if body["kind"] as? String == "avatar" {
            Task {
                let image = await Task.detached(priority: .userInitiated) {
                    Data(base64Encoded: parts[0]).flatMap { SocialImages.image($0, pixels: 320) }
                }.value
                guard let image, isOpen, self.visit == visit else { return }
                avatars[owner + "/" + id] = NSImage(cgImage: image, size: .zero)
            }
            return
        }
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (SocialBanner, [Int]?)? in
                guard let banner = SocialBanner.make(owner: owner, id: id, parts: parts, fps: fps, still: still) else { return nil }
                return (banner, SocialImages.samples(banner.first))
            }.value
            guard let (banner, pixels) = result, self.visit == visit, view?.profile?.id == owner, view?.profile?.banner == id else { return }
            self.banner = banner
            if let pixels, palettes[owner + "/" + id] == nil {
                send("palette", ["owner": owner, "id": id, "visit": visit, "pixels": pixels])
            }
        }
    }

    // MARK: - Sidebar

    private func clearIdentity() {
        guard identity != nil || ownAvatar != nil else { return }
        if preview.key == "card" { preview.end() }
        identity = nil
        ownAvatar = nil
        ownBanner = nil
        cardTheme = nil
    }

    private func showIdentity(_ body: [String: Any]) {
        guard body["owner"] is String, let data = try? JSONSerialization.data(withJSONObject: body),
              let next = try? JSONDecoder().decode(SocialIdentity.self, from: data) else { return clearIdentity() }
        guard next != identity else { return }
        if next.owner != identity?.owner || next.avatar != identity?.avatar { ownAvatar = nil }
        if next.owner != identity?.owner || next.banner != identity?.banner { ownBanner = nil; cardTheme = nil }
        if next.anthem?.videoId != identity?.anthem?.videoId, preview.key == "card" { preview.end() }
        identity = next
    }

    private func showPortrait(_ body: [String: Any]) {
        guard let owner = body["owner"] as? String, let id = body["id"] as? String, let text = body["jpeg"] as? String else { return }
        let isBanner = body["kind"] as? String == "banner"
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (CGImage, [Int]?)? in
                guard let data = Data(base64Encoded: text),
                      let image = SocialImages.image(data, pixels: isBanner ? 640 : 160) else { return nil }
                return (image, isBanner ? SocialImages.samples(image) : nil)
            }.value
            guard let (image, pixels) = result, let identity, identity.owner == owner,
                  (isBanner ? identity.banner : identity.avatar) == id else { return }
            let picture = NSImage(cgImage: image, size: .zero)
            if isBanner {
                ownBanner = picture
                if let pixels { send("cardPalette", ["owner": owner, "id": id, "pixels": pixels]) }
            } else { ownAvatar = picture }
        }
    }

    func setCard(_ open: Bool) {
        guard cardOpen != open else { return }
        cardOpen = open
        send("card", ["expanded": open])
        if !open, preview.key == "card" { preview.end() }
    }
}

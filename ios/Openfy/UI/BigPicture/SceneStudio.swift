import SwiftUI
import WebKit

enum SceneStudioContract {
    #if os(macOS)
    static let clockHz = 60
    static let suffix = "-mac"
    #else
    static let clockHz = 30
    static let suffix = ""
    #endif
    static let preferences = "openfy.sceneStudio.v1"
    static let shared = ["ready", "painted", "failed", "preferences"]
    #if os(macOS)
    static let stage = shared + ["activity", "menu", "escape", "toggle", "favorite", "seek"]
    #else
    static let stage = shared + ["tap", "activity", "menu", "escape", "toggle", "favorite", "seek"]
    #endif

    static func validPreferences(_ text: String) -> Bool {
        guard text.utf8.count <= 65536,
              let values = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) else { return false }
        return values.keys.allSatisfy {
            $0.hasPrefix("openfy-scenes-") || $0.hasPrefix("openfy-big-picture-scene") || $0 == "openfy-big-picture-single-scene"
        }
    }

    static func index() -> URL? {
        Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "scenes-player")
    }

    /// Whether an address is the bundled document, whatever its fragment.
    static func isPage(_ url: URL?) -> Bool {
        #if os(macOS)
        return SceneSchemeHandler.isPage(url)
        #else
        return url?.isFileURL == true && url?.standardizedFileURL.path == index()?.standardizedFileURL.path
        #endif
    }
}

/// Only the scene and editor live in WebKit. The audio session, library and transport stay native.
struct SceneStudio: PlatformViewRepresentable {
    #if os(macOS)
    typealias NSViewType = WKWebView
    @Environment(\.openfyColors) private var colors
    @AppStorage(SceneStudioContract.preferences) private var preferences = "{}"
    var mac: MacServices? = nil
    var session: PictureSession? = nil
    #else
    typealias UIViewType = WKWebView
    #endif

    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @AppStorage("openfy.ambientMotion") private var effects = true
    @AppStorage("openfy.interfaceAnimations") private var motion = true
    @AppStorage("openfy.language") private var language = "system"

    var settings = false
    var lines: [LyricsLine]? = nil
    var favorite = false
    var idle = false
    var editing = false
    var insets = EdgeInsets()
    var startupTimeout: Duration = .seconds(15)
    var onMenu: (Bool) -> Void = { _ in }
    var onActivity: () -> Void = {}
    var onTap: () -> Void = {}
    var onFavorite: () -> Void = {}
    var onReady: () -> Void = {}
    #if os(macOS)
    /// The page has drawn a song, with or without lyrics. Until then it still shows the previous one.
    var onShown: (_ hasLyrics: Bool) -> Void = { _ in }
    /// The app is drawing the cover over the page.
    var covered = false
    /// The page has drawn itself without the song of its capsule, after the app covered it.
    var onCleared: () -> Void = {}
    #endif
    var onFailure: () -> Void

    #if os(macOS)
    /// Kept while the app runs: WebKit asks the system for the installed fonts, blocking the main thread, and
    /// remembers them only as long as its pool lives.
    private static let sharedPool = WKWebViewConfiguration()
    /// Only the stability runs set it.
    static var probe: WKUserScript?
    #endif

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makePlatformView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(WeakScriptHandler(context.coordinator), name: "scenes")
        #if os(macOS)
        config.processPool = Self.sharedPool.processPool
        if let probe = Self.probe { config.userContentController.addUserScript(probe) }
        config.setURLSchemeHandler(SceneSchemeHandler(), forURLScheme: SceneSchemeHandler.scheme)
        #endif
        let web = WKWebView(frame: .zero, configuration: config)
        #if os(macOS)
        web.setAccessibilityIdentifier(settings ? "openfy.settings.sceneStudio" : "openfy.bigPicture.scenes.lyrics")
        #else
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.bounces = false
        web.isOpaque = false
        web.backgroundColor = .clear
        web.accessibilityIdentifier = settings ? "openfy.settings.sceneStudio" : "openfy.bigPicture.scenes.lyrics"
        #endif
        #if os(macOS)
        if session != nil {
            // The desktop dock already provides the scene chooser and style switch.
            let source = """
            const style = document.createElement('style');
            style.textContent = '#app .native-stage:not(.editing-scenes) .native-picker {display:none} ' +
              '#app .native-stage:not(.is-idle) .native-hud {top:72px}';
            document.head.append(style);
            """
            web.configuration.userContentController.addUserScript(WKUserScript(
                source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
            ))
        }
        session?.studio = context.coordinator
        #endif
        context.coordinator.start(web)
        return web
    }

    func updatePlatformView(_ web: WKWebView, context: Context) {
        context.coordinator.host = self
        #if os(macOS)
        context.coordinator.preferencesChanged()
        #endif
        context.coordinator.sync()
    }

    static func dismantlePlatformView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        #if os(macOS)
        web.configuration.userContentController.removeAllUserScripts()
        #else
        web.configuration.userContentController.removeScriptMessageHandler(forName: "scenes")
        web.navigationDelegate = nil
        web.stopLoading()
        #endif
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var host: SceneStudio
        weak var web: WKWebView?
        private var loaded = false
        private var presented = false
        private var menu = false
        private var failed = false
        private var timeout: Task<Void, Never>?
        private var cover: Task<Void, Never>?
        private var lyrics: Task<Void, Never>?
        private var clock: Task<Void, Never>?
        #if os(macOS)
        private var outbox = SceneOutbox()
        private var revision = 0
        private var applied: String?
        private var mirroring = false
        private var lastTheme: [String: String]?
        private static weak var analyzer: Coordinator?

        private func analyze(_ enabled: Bool) {
            if enabled {
                Self.analyzer = self
            } else {
                guard Self.analyzer === self else { return }
                Self.analyzer = nil
            }
            AudioEffects.shared.setSceneAnalysis(enabled)
        }

        // A choice made in the dock, by the phone or in the other window. The page applies it in place, so the
        // lyrics and the song stay on screen. The editor that is writing a slider never receives its own value.
        func preferencesChanged() {
            guard loaded, !failed, applied != nil, applied != host.preferences else { return }
            applied = host.preferences
            guard SceneStudioContract.validPreferences(host.preferences) else { return }
            mirroring = true
            post(["type": "preferences", "preferences": host.preferences])
        }
        #else
        private var sendingClock = false
        #endif
        private var lastClock: [String: AnyHashable]?
        private var lastOptions: [String: AnyHashable]?
        private var lastTrack: Song?
        private var artwork: String?

        struct Song: Equatable {
            let track: Track?
            let lines: [LyricsLine]?
            let favorite: Bool
        }

        init(_ host: SceneStudio) { self.host = host }

        func start(_ web: WKWebView) {
            self.web = web
            web.navigationDelegate = self
            #if os(macOS)
            let page = SceneStudioContract.index() == nil ? nil : SceneSchemeHandler.page
            #else
            let page = SceneStudioContract.index()
            #endif
            guard let page, var address = URLComponents(url: page, resolvingAgainstBaseURL: false) else {
                #if os(macOS)
                timeout = Task { @MainActor [weak self] in
                    if !Task.isCancelled { self?.fail() }
                }
                #else
                Task { @MainActor [weak self] in self?.fail() }
                #endif
                return
            }
            address.fragment = (host.settings ? "settings" : "stage") + SceneStudioContract.suffix
            guard let url = address.url else { fail(); return }
            #if os(macOS)
            web.load(URLRequest(url: url))
            #else
            web.loadFileURL(url, allowingReadAccessTo: page.deletingLastPathComponent())
            #endif
            let deadline = host.startupTimeout
            timeout = Task { @MainActor [weak self] in
                try? await Task.sleep(for: deadline)
                if !Task.isCancelled { self?.fail() }
            }
        }

        func stop() {
            #if os(macOS)
            let view = web
            revision &+= 1
            mirroring = false
            outbox = SceneOutbox()
            analyze(false)
            view?.navigationDelegate = nil
            view?.configuration.userContentController.removeScriptMessageHandler(forName: "scenes")
            view?.stopLoading()
            if loaded && !failed {
                view?.evaluateJavaScript("window.receiveScene?.({type:'dispose'})", completionHandler: nil)
            }
            #endif
            loaded = false
            timeout?.cancel()
            clock?.cancel()
            cover?.cancel()
            lyrics?.cancel()
            #if !os(macOS)
            if !host.settings { AudioEffects.shared.setSceneAnalysis(false) }
            #else
            clock = nil
            #endif
            web = nil
        }

        private func fail() {
            guard !failed, web != nil else { return }
            failed = true
            #if os(macOS)
            stop()
            #else
            timeout?.cancel()
            clock?.cancel()
            cover?.cancel()
            lyrics?.cancel()
            if !host.settings { AudioEffects.shared.setSceneAnalysis(false) }
            #endif
            host.onFailure()
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let valid = action.targetFrame?.isMainFrame == true && SceneStudioContract.isPage(action.request.url)
            decisionHandler(valid && !loaded ? .allow : .cancel)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            fail()
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail()
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !failed, message.frameInfo.isMainFrame, message.webView === web,
                  SceneStudioContract.isPage(message.frameInfo.request.url),
                  let data = message.body as? [String: Any], let type = data["type"] as? String,
                  (host.settings ? SceneStudioContract.shared : SceneStudioContract.stage).contains(type) else { return }
            #if os(macOS)
            guard web != nil, loaded || type == "ready" || type == "failed" else { return }
            if !host.settings && !SceneStudioContract.shared.contains(type) {
                guard host.phase == .active, host.session?.closed != true else { return }
            }
            #endif
            let player = host.playback
            switch type {
            case "ready" where !loaded:
                loaded = true
                #if os(macOS)
                applied = host.preferences
                let value = SceneStudioContract.validPreferences(host.preferences) ? host.preferences : "{}"
                post(["type": "setup", "preferences": value])
                #else
                post(["type": "setup", "preferences": UserDefaults.standard.string(forKey: SceneStudioContract.preferences) ?? "{}"])
                #endif
                sync()
            case "painted" where loaded && !presented:
                timeout?.cancel()
                presented = true
                host.onReady()
            case "failed": fail()
            case "preferences":
                if let value = data["value"] as? String, SceneStudioContract.validPreferences(value) {
                    #if os(macOS)
                    // An edit sent before the page received a newer choice must not replace it.
                    guard !mirroring, applied == host.preferences else { return }
                    applied = value
                    host.preferences = value
                    #else
                    UserDefaults.standard.set(value, forKey: SceneStudioContract.preferences)
                    #endif
                }
            case "menu":
                menu = data["open"] as? Bool ?? false
                host.onMenu(menu)
            case "activity": host.onActivity()
            case "tap": host.onTap()
            #if os(macOS)
            case "escape": host.session?.escape()
            case "toggle": host.mac?.intent.perform(.toggle)
            case "favorite", "seek":
                guard let mac = host.mac, let id = data["id"] as? String,
                      id == mac.intent.state.track?.id, id == lastTrack?.track?.songId else { return }
                if type == "favorite" { host.onFavorite() }
                else if let seconds = data["seconds"] as? Double, seconds.isFinite,
                        seconds >= 0, seconds <= mac.intent.state.duration {
                    mac.intent.perform(.seek(seconds))
                }
            #else
            case "escape": host.onMenu(false)
            case "toggle": player.togglePlayPause()
            case "favorite", "seek":
                guard let id = data["id"] as? String, id == player.current?.songId else { return }
                if type == "favorite" { host.onFavorite() }
                else if let seconds = data["seconds"] as? Double, seconds.isFinite, seconds >= 0, seconds <= player.duration {
                    player.seek(to: seconds)
                }
            #endif
            default: break
            }
        }

        #if os(macOS)
        private func deliver(_ batch: [[String: Any]], to web: WKWebView) {
            let token = revision
            web.callAsyncJavaScript("for (const item of batch) window.receiveScene(item)",
                                    arguments: ["batch": batch], in: nil, in: .page) { [weak self, weak web] result in
                guard let self, let web, self.web === web, self.revision == token else { return }
                if case .failure = result { self.fail(); return }
                let next = self.outbox.complete()
                if batch.contains(where: { $0["type"] as? String == "preferences" }) {
                    self.mirroring = next?.contains { $0["type"] as? String == "preferences" } == true
                }
                if let song = batch.last(where: { $0["type"] as? String == "track" })?["track"] as? [String: Any] {
                    self.waitUntilDrawn(song, in: web)
                }
                if batch.contains(where: { $0["type"] as? String == "options" && $0["covered"] as? Bool == true }) {
                    self.afterDrawing(in: web) { [weak self] in
                        guard let self, self.host.covered else { return }
                        self.host.onCleared()
                    }
                }
                if let next { self.deliver(next, to: web) }
            }
        }

        private func waitUntilDrawn(_ song: [String: Any], in web: WKWebView) {
            let id = song["id"] as? String
            let hasLyrics = song["lines"] != nil && !(song["lines"] is NSNull)
            afterDrawing(in: web) { [weak self] in
                guard let self, self.lastTrack?.track?.songId == id else { return }
                self.host.onShown(hasLyrics)
            }
        }

        private func afterDrawing(in web: WKWebView, _ action: @escaping @MainActor () -> Void) {
            guard !host.settings else { return }
            let token = revision
            // An occluded page receives no animation frames.
            web.callAsyncJavaScript(
                "await new Promise(done => { requestAnimationFrame(() => setTimeout(done)); setTimeout(done, 250) })",
                in: nil, in: .page
            ) { [weak self, weak web] _ in
                let shown: @MainActor () -> Void = { [weak self, weak web] in
                    guard let self, let web, self.web === web, self.revision == token else { return }
                    action()
                }
                // The page draws in another process: its frame reaches the window some frames later. A snapshot, here
                // of one point, waits for that. It may never answer for an occluded window; reporting twice is harmless.
                let point = WKSnapshotConfiguration()
                point.rect = CGRect(x: 0, y: 0, width: 1, height: 1)
                web?.takeSnapshot(with: point) { _, _ in shown() }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    shown()
                }
            }
        }
        #endif

        private func post(_ message: [String: Any], tick: Bool = false) {
            guard let web, loaded, !failed else { return }
            #if os(macOS)
            if let batch = outbox.offer(message) { deliver(batch, to: web) }
            #else
            if tick { sendingClock = true }
            web.callAsyncJavaScript("window.receiveScene(data)", arguments: ["data": message],
                                    in: nil, in: .page) { [weak self] result in
                if tick { self?.sendingClock = false }
                if case .failure = result { self?.fail() }
            }
            #endif
        }

        func sync() {
            guard loaded, !failed else { return }
            let locale = AppearancePreferences.locale(host.language, system: .autoupdatingCurrent)
            let effects = host.effects && !host.reduced
            #if os(macOS)
            let expanded = host.phase == .active
            let covered = host.covered
            #else
            let expanded = host.phase != .active
            let covered = false
            #endif
            let options: [String: AnyHashable] = [
                "type": "options", "locale": locale.language.languageCode?.identifier == "en" ? "en-US" : "es-MX",
                "idle": host.idle, "effects": effects, "motion": host.motion && !host.reduced,
                "transparency": host.opaque ? "off" : "default", "expanded": expanded, "covered": covered, "force24": false,
                "insets": [Double(host.insets.top), Double(host.insets.trailing), Double(host.insets.bottom), Double(host.insets.leading)]
            ]
            #if os(macOS)
            let theme = host.colors.rawHex.filter { ["surface", "overlay", "text", "textMuted", "bg", "accent"].contains($0.key) }
            if lastTheme != theme { lastTheme = theme; lastOptions = nil }
            #endif
            if options != lastOptions {
                lastOptions = options
                var payload: [String: Any] = options
                #if os(macOS)
                payload["theme"] = theme
                #else
                payload["theme"] = ["surface": "#121318", "overlay": "#ffffff", "text": "#f7f7fa"]
                #endif
                post(payload)
            }
            let player = host.playback
            #if os(macOS)
            let song = Song(track: host.mac.map { SceneSelection.track($0) } ?? player.current,
                            lines: host.lines, favorite: host.favorite)
            #else
            let song = Song(track: player.current, lines: host.lines, favorite: host.favorite)
            #endif
            if lastTrack != song { sendSong(song) }
            guard !host.settings else { return }
            if host.editing != menu {
                menu = host.editing
                post(["type": menu ? "open" : "dismiss"])
            }
            let active = host.phase == .active
            #if os(macOS)
            let playing = host.mac.map { $0.intent.state.status == .playing } ?? (player.status == .playing)
            let activity = SceneActivity(visible: active, playing: playing, effects: effects, local: host.mac?.link.target == nil)
            let running = activity.clock
            analyze(activity.analysis)
            #else
            AudioEffects.shared.setSceneAnalysis(active && effects)
            let running = active && player.isPlaying
            #endif
            if running {
                if clock == nil {
                    clock = Task { @MainActor [weak self] in
                        while !Task.isCancelled {
                            self?.tick()
                            try? await Task.sleep(for: .nanoseconds(1_000_000_000 / SceneStudioContract.clockHz))
                        }
                    }
                }
            } else {
                clock?.cancel()
                clock = nil
            }
            tick(force: true)
        }

        private func tick(force: Bool = false) {
            #if os(macOS)
            guard loaded, !failed, host.phase == .active else { return }
            let now = SceneSelection.clock(host.mac, player: host.playback)
            let duration = host.mac?.intent.state.duration ?? host.playback.duration
            #else
            guard !sendingClock || force else { return }
            let player = host.playback
            let now = player.sceneClock()
            let duration = player.duration
            #endif
            let running = now.playing && host.phase == .active
            let bands = running ? now.bands : WordPulse.zero
            let stamp: [String: AnyHashable] = [
                "type": "clock", "position": now.position, "duration": max(0, duration),
                "playing": running, "bass": bands.bass, "mid": bands.mid, "high": bands.high
            ]
            guard lastClock != stamp else { return }
            lastClock = stamp
            post(stamp, tick: true)
        }

        private nonisolated static func encode(_ lines: [LyricsLine]) async -> Any? {
            guard !Task.isCancelled, let data = try? JSONEncoder().encode(lines), !Task.isCancelled else { return nil }
            return try? JSONSerialization.jsonObject(with: data)
        }

        private func sendSong(_ song: Song) {
            let track = song.track
            let changed = lastTrack?.track?.songId != track?.songId || lastTrack?.track?.artwork != track?.artwork
            lastTrack = song
            if changed { cover?.cancel(); artwork = nil }
            let id = track?.songId ?? ""
            let info: [String: Any] = ["id": id, "title": track?.title ?? "", "artist": track?.artistLine ?? "",
                "favorite": song.favorite, "artwork": artwork as Any? ?? NSNull(), "palette": [String](), "lines": NSNull()]
            lyrics?.cancel()
            if let lines = song.lines, !lines.isEmpty {
                lyrics = Task { @MainActor [weak self] in
                    let encoded = await Self.encode(lines)
                    guard let self, !Task.isCancelled, self.lastTrack == song else { return }
                    var payload = info
                    if let encoded { payload["lines"] = encoded }
                    payload["artwork"] = self.artwork as Any? ?? NSNull()
                    self.post(["type": "track", "track": payload])
                }
            } else {
                post(["type": "track", "track": info])
            }
            guard changed, let source = track?.artwork else { return }
            cover = Task { @MainActor [weak self] in
                guard let image = await ScenesTintCache.shared.image(source: source), !Task.isCancelled else { return }
                guard let bytes = await Task.detached(priority: .utility, operation: {
                    PlatformArtwork.jpeg(image, side: 128, quality: 0.88)
                }).value else { return }
                guard let self, !Task.isCancelled, self.lastTrack?.track?.songId == id else { return }
                let artwork = "data:image/jpeg;base64," + bytes.base64EncodedString()
                self.artwork = artwork
                self.post(["type": "cover", "id": id, "artwork": artwork])
            }
        }
    }
}

struct SceneStudioSettings: View {
    #if os(macOS)
    @Environment(\.openfyColors) private var colors
    #endif
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false
    @State private var ready = false

    var body: some View {
        NavigationStack {
            ZStack {
                #if os(macOS)
                colors.surface.ignoresSafeArea()
                #else
                Color(red: 0.07, green: 0.075, blue: 0.095).ignoresSafeArea()
                #endif
                if failed {
                    Button("Reintentar") { ready = false; failed = false }
                } else {
                    SceneStudio(settings: true, onReady: { ready = true }, onFailure: { failed = true })
                    if !ready { ProgressView().tint(.white) }
                }
            }
            .navigationTitle("Escenas")
            .platformTitleMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }
}

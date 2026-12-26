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
}

/// Only the scene and editor live in WebKit. The audio session, library and transport stay native.
struct SceneStudio: PlatformViewRepresentable {
    #if os(macOS)
    typealias NSViewType = WKWebView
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
    var onFailure: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makePlatformView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(WeakScriptHandler(context.coordinator), name: "scenes")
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
        context.coordinator.start(web)
        return web
    }

    func updatePlatformView(_ web: WKWebView, context: Context) {
        context.coordinator.host = self
        context.coordinator.sync()
    }

    static func dismantlePlatformView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "scenes")
        web.navigationDelegate = nil
        web.stopLoading()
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
        private var sendingClock = false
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
            guard let index = SceneStudioContract.index(),
                  var address = URLComponents(url: index, resolvingAgainstBaseURL: false) else {
                Task { @MainActor [weak self] in self?.fail() }
                return
            }
            address.fragment = (host.settings ? "settings" : "stage") + SceneStudioContract.suffix
            guard let url = address.url else { fail(); return }
            web.loadFileURL(url, allowingReadAccessTo: index.deletingLastPathComponent())
            let deadline = host.startupTimeout
            timeout = Task { @MainActor [weak self] in
                try? await Task.sleep(for: deadline)
                if !Task.isCancelled { self?.fail() }
            }
        }

        func stop() {
            loaded = false
            timeout?.cancel()
            clock?.cancel()
            cover?.cancel()
            lyrics?.cancel()
            if !host.settings { AudioEffects.shared.setSceneAnalysis(false) }
            web = nil
        }

        private func fail() {
            guard !failed, web != nil else { return }
            failed = true
            timeout?.cancel()
            clock?.cancel()
            cover?.cancel()
            lyrics?.cancel()
            if !host.settings { AudioEffects.shared.setSceneAnalysis(false) }
            host.onFailure()
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url
            let valid = action.targetFrame?.isMainFrame == true && url?.isFileURL == true
                && url?.standardizedFileURL.path == SceneStudioContract.index()?.standardizedFileURL.path
            decisionHandler(valid && !loaded ? .allow : .cancel)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail() }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !failed, message.frameInfo.isMainFrame, message.webView === web,
                  message.frameInfo.request.url?.standardizedFileURL.path == SceneStudioContract.index()?.standardizedFileURL.path,
                  let data = message.body as? [String: Any], let type = data["type"] as? String,
                  (host.settings ? SceneStudioContract.shared : SceneStudioContract.stage).contains(type) else { return }
            let player = host.playback
            switch type {
            case "ready" where !loaded:
                loaded = true
                post(["type": "setup", "preferences": UserDefaults.standard.string(forKey: SceneStudioContract.preferences) ?? "{}"])
                sync()
            case "painted" where loaded && !presented:
                timeout?.cancel()
                presented = true
                host.onReady()
            case "failed": fail()
            case "preferences":
                if let value = data["value"] as? String, SceneStudioContract.validPreferences(value) {
                    UserDefaults.standard.set(value, forKey: SceneStudioContract.preferences)
                }
            case "menu":
                menu = data["open"] as? Bool ?? false
                host.onMenu(menu)
            case "activity": host.onActivity()
            case "tap": host.onTap()
            case "escape": host.onMenu(false)
            case "toggle": player.togglePlayPause()
            case "favorite", "seek":
                guard let id = data["id"] as? String, id == player.current?.songId else { return }
                if type == "favorite" { host.onFavorite() }
                else if let seconds = data["seconds"] as? Double, seconds.isFinite, seconds >= 0, seconds <= player.duration {
                    player.seek(to: seconds)
                }
            default: break
            }
        }

        private func post(_ message: [String: Any], tick: Bool = false) {
            guard let web, loaded, !failed else { return }
            if tick { sendingClock = true }
            web.callAsyncJavaScript("window.receiveScene(data)", arguments: ["data": message],
                                    in: nil, in: .page) { [weak self] result in
                if tick { self?.sendingClock = false }
                if case .failure = result { self?.fail() }
            }
        }

        func sync() {
            guard loaded, !failed else { return }
            let locale = AppearancePreferences.locale(host.language, system: .autoupdatingCurrent)
            let effects = host.effects && !host.reduced
            #if os(macOS)
            let expanded = host.phase == .active
            #else
            let expanded = host.phase != .active
            #endif
            let options: [String: AnyHashable] = [
                "type": "options", "locale": locale.language.languageCode?.identifier == "en" ? "en-US" : "es-MX",
                "idle": host.idle, "effects": effects, "motion": host.motion && !host.reduced,
                "transparency": host.opaque ? "off" : "default", "expanded": expanded, "force24": false,
                "insets": [Double(host.insets.top), Double(host.insets.trailing), Double(host.insets.bottom), Double(host.insets.leading)]
            ]
            if options != lastOptions {
                lastOptions = options
                var payload: [String: Any] = options
                payload["theme"] = ["surface": "#121318", "overlay": "#ffffff", "text": "#f7f7fa"]
                post(payload)
            }
            let player = host.playback
            let song = Song(track: player.current, lines: host.lines, favorite: host.favorite)
            if lastTrack != song { sendSong(song) }
            guard !host.settings else { return }
            if host.editing != menu {
                menu = host.editing
                post(["type": menu ? "open" : "dismiss"])
            }
            let active = host.phase == .active
            AudioEffects.shared.setSceneAnalysis(active && effects)
            if active && player.isPlaying {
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
            guard !sendingClock || force else { return }
            let player = host.playback
            let now = player.sceneClock()
            let running = now.playing && host.phase == .active
            let bands = running ? now.bands : WordPulse.zero
            let stamp: [String: AnyHashable] = [
                "type": "clock", "position": now.position, "duration": max(0, player.duration),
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
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false
    @State private var ready = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.07, green: 0.075, blue: 0.095).ignoresSafeArea()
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

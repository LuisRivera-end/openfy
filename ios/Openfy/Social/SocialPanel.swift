#if os(iOS)
import Combine
import SwiftUI
import UniformTypeIdentifiers
import WebKit

@MainActor
private final class SocialScriptReceiver: NSObject, WKScriptMessageHandler {
    weak var owner: SocialSession?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.receive(message)
    }
}

@MainActor
final class SocialSession: NSObject, ObservableObject, WKNavigationDelegate {
    private static let flag = "openfy-social-signed"
    private static let process = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    private static let index = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "social")
    private let nearby = SocialBluetooth()
    private var subscriptions = Set<AnyCancellable>()
    private var lastManual: UInt64 = 0
    private var initialized = false
    private var foreground = true
    private var colors: OpenfyColors?
    private weak var library: LibraryRepository?
    private weak var playback: PlaybackController?
    private var exportID: String?
    private var lastPlay = ""
    private var failureTimer: Task<Void, Never>?
    var startupTimeout: Duration = .seconds(15)
    private(set) var web: WKWebView?
    @Published var profileBackground: Color?
    @Published var presented = false { didSet { if !presented { profileBackground = nil }; visibility() } }
    @Published var scanning = false { didSet { visibility() } }
    @Published var exporting = false
    @Published var document: LibraryDocument?
    @Published var summary: [String] = []
    @Published var failed = false
    @Published var loaded = false
    var source: String = ""

    func bind(_ library: LibraryRepository, _ playback: PlaybackController, _ colors: OpenfyColors, active: Bool) {
        self.library = library
        self.playback = playback
        self.colors = colors
        self.foreground = active
        if UserDefaults.standard.bool(forKey: Self.flag) { prepare() }
    }

    func open(source: String = "") {
        self.source = source
        prepare()
        presented = true
    }

    func update(_ colors: OpenfyColors, active: Bool) {
        self.colors = colors
        foreground = active
        visibility()
        if active { sendPlayback() }
    }

    private func prepare() {
        guard web == nil, let library, let playback else { return }
        let config = WKWebViewConfiguration()
        let receiver = SocialScriptReceiver()
        receiver.owner = self
        config.userContentController.add(receiver, name: "social")
        config.allowsInlineMediaPlayback = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.allowsLinkPreview = false
        web = view
        nearby.receive = { [weak self] value in
            guard let self, self.canFind else { return }
            self.send("near", ["value": value])
        }
        lastManual = playback.socialManual
        Publishers.Merge(playback.queueChanges.eraseToAnyPublisher(), playback.socialChanges.eraseToAnyPublisher())
            .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] in self?.sendPlayback() }.store(in: &subscriptions)
        library.localChanges.debounce(for: .milliseconds(450), scheduler: RunLoop.main)
            .sink { [weak self] in self?.send("changed") }.store(in: &subscriptions)
        library.playlistEdits.sink { [weak self] id in
            self?.send("changed", ["edited": id])
        }.store(in: &subscriptions)
        reload()
    }

    func reload() {
        initialized = false
        failed = false
        loaded = false
        nearby.stop()
        summary = []
        guard let index = Self.index, let web else { failed = true; return }
        web.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
        failureTimer?.cancel()
        let timeout = startupTimeout
        failureTimer = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, let self, !self.initialized else { return }
            self.failed = true
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === web else { return }
        reload()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let local = action.targetFrame?.isMainFrame == true && action.request.url?.standardizedFileURL == Self.index?.standardizedFileURL
        decisionHandler(local ? .allow : .cancel)
    }

    private func send(_ action: String, _ attributes: [String: Any] = [:]) {
        guard initialized, let web else { return }
        var message = attributes
        message["action"] = action
        message["v"] = 1
        // Use argument serialization rather than interpolating user data in JavaScript.
        web.callAsyncJavaScript("window.openfyReceiveSocial(packet)", arguments: ["packet": message],
                                in: nil, in: .page, completionHandler: nil)
    }

    private var canFind: Bool { presented && foreground && !scanning && initialized }

    private func visibility() {
        if !canFind { nearby.stop() }
        guard let colors else { return }
        let tokens: [String: Color] = ["bg": colors.bg, "text": colors.text, "surface": colors.surface,
            "raised": colors.raised, "text-muted": colors.textMuted, "on-accent": colors.onAccent, "accent": colors.accent]
        let palette = tokens.compactMapValues { color -> String? in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
            return String(format: "#%02x%02x%02x", Int(255 * r), Int(255 * g), Int(255 * b))
        }
        send("visibility", ["visible": presented, "foreground": foreground && !scanning,
                            "light": !colors.isDark, "palette": palette, "source": source, "process": Self.process])
    }

    private func sendPlayback() {
        guard initialized, let playback else { return }
        let manual = playback.socialManual != lastManual
        lastManual = playback.socialManual
        let song = SocialWire.song(playback.current)
        let entry = playback.queueEntryKeys.indices.contains(playback.index) ? playback.queueEntryKeys[playback.index] : String(playback.index)
        let key = (song?.videoId ?? "") + ":" + entry + ":" + String(playback.status == .playing)
        if !manual, key == lastPlay { return }
        lastPlay = key
        var body: [String: Any] = ["playing": playback.status == .playing, "manual": manual, "position": playback.position, "event": entry]
        if let song, let data = try? JSONEncoder().encode(song) { body["song"] = try? SocialWire.object(data) }
        send("playback", body)
    }

    private func reply(_ id: String, error: String? = nil, value: Any? = nil) {
        var response: [String: Any] = ["id": id]
        response["error"] = error
        response["data"] = value
        send("reply", response)
    }

    func finishExport(_ result: Result<URL, Error>) {
        guard let id = exportID else { return }
        exportID = nil
        document = nil
        switch result {
        case .success: reply(id)
        case .failure: reply(id, error: "No se guardó la copia. Tu cuenta se conserva.")
        }
    }

    func scanResult(_ value: String) {
        guard presented, scanning, SocialWire.invitation(value) else { return }
        scanning = false
        send("scan", ["value": value])
    }

    fileprivate func receive(_ message: WKScriptMessage) {
        guard message.name == "social", message.webView === web, message.frameInfo.isMainFrame,
              message.frameInfo.request.url?.standardizedFileURL == Self.index?.standardizedFileURL,
              let text = message.body as? String, text.utf8.count <= 8_388_608,
              let input = try? SocialWire.object(Data(text.utf8)) as? [String: Any], input["v"] as? Int == 1,
              let action = input["action"] as? String else { return }
        let id = input["id"] as? String ?? ""
        if ["catalog", "save", "export", "installationKey"].contains(action), SocialWire.token(id) == nil { return }
        if !presented && !["ready", "catalog", "status", "near", "installationKey"].contains(action) { return }
        do {
            switch action {
            case "ready":
                initialized = true
                loaded = true
                failed = false
                lastPlay = ""
                failureTimer?.cancel()
                visibility()
                sendPlayback()
            case "status":
                let signed = input["signed"] as? Bool == true
                UserDefaults.standard.set(signed, forKey: Self.flag)
                let rows = Array((input["summary"] as? [String] ?? []).prefix(4))
                if summary != rows { summary = signed ? rows : [] }
                if !signed { nearby.stop() }
            case "profileTheme":
                let hex = input["background"] as? String ?? ""
                if hex.count == 7, hex.first == "#", let rgb = UInt32(hex.dropFirst(), radix: 16) {
                    profileBackground = Color(red: Double(rgb >> 16) / 255,
                                              green: Double((rgb >> 8) & 255) / 255,
                                              blue: Double(rgb & 255) / 255)
                } else { profileBackground = nil }
            case "close": presented = false
            case "installationKey":
                guard initialized, web?.url?.standardizedFileURL == Self.index?.standardizedFileURL else { return }
                do { reply(id, value: try SocialInstallationKey.load()) }
                catch { reply(id, error: "No se pudo abrir el llavero. Desbloquea el iPhone e inténtalo de nuevo.") }
            case "catalog":
                guard let library else { throw CocoaError(.fileReadUnknown) }
                reply(id, value: try SocialWire.catalog(library.exportLibrary()))
            case "save", "export":
                guard let library, let value = input["library"] as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
                let filtered = try SocialWire.catalog(JSONSerialization.data(withJSONObject: value))
                let bytes = try JSONSerialization.data(withJSONObject: ["version": 1, "library": filtered])
                if action == "save" { try library.importLibrary(bytes); reply(id) }
                else {
                    guard exportID == nil else { throw CocoaError(.fileWriteUnknown) }
                    exportID = id
                    document = LibraryDocument(data: bytes)
                    exporting = true
                }
            case "play":
                guard let json = input["songs"] as? [[String: Any]], json.count <= 5000,
                      let index = input["start"] as? Int, json.indices.contains(index) else { return }
                let songs = try JSONDecoder().decode([YouTubeSong].self, from: JSONSerialization.data(withJSONObject: json))
                guard songs.allSatisfy({ SocialWire.video($0.videoId) }) else { return }
                playback?.play(songs.map { Track(song: $0) }, startAt: index)
            case "external":
                if let raw = input["url"] as? String, let url = URL(string: raw), SocialWire.oauthURL(url) {
                    UIApplication.shared.open(url)
                }
            case "near":
                if canFind { nearby.start(input["token"] as? String ?? "") } else { nearby.stop() }
            case "scan": if canFind { scanning = true }
            default: break
            }
        } catch {
            if !id.isEmpty { reply(id, error: "No se pudo leer o guardar la biblioteca en este iPhone.") }
        }
    }
}

private struct SocialWebView: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct SocialPanel: View {
    @ObservedObject var session: SocialSession
    @Environment(\.openfyColors) private var colors

    var body: some View {
        ZStack {
            (session.failed ? colors.bg : session.profileBackground ?? colors.bg).ignoresSafeArea()
            if let web = session.web, !session.failed {
                SocialWebView(web: web)
                if !session.loaded { ProgressView("Abriendo Amigos…") }
            } else {
                ContentUnavailableView {
                    Label("No se pudo abrir Amigos", systemImage: "person.2")
                } description: {
                    Text("Vuelve a cargar esta sección. Tu biblioteca sigue disponible.")
                } actions: {
                    Button("Reintentar") { session.reload() }
                    Button("Cerrar") { session.presented = false }
                }
            }
        }
        .fullScreenCover(isPresented: $session.scanning) {
            QRScannerView(invitation: session.scanResult)
        }
        .fileExporter(isPresented: $session.exporting, document: session.document,
                      contentType: .json, defaultFilename: "Openfy-biblioteca", onCompletion: session.finishExport)
    }
}
#endif

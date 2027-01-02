import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Serves the bundled forms from `openfy-friends://app/`, for the same reason as the scenes: file URLs make WebKit ask
/// the system for a read permission on the main thread.
@MainActor
final class SocialSchemeHandler: NSObject, WKURLSchemeHandler {
    nonisolated static let scheme = "openfy-friends"
    nonisolated static let page = URL(string: "openfy-friends://app/index.html")!
    nonisolated static var folder: URL? {
        Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "social")?.deletingLastPathComponent()
    }
    private nonisolated static let types = [
        "html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8",
        "webp": "image/webp", "png": "image/png", "svg": "image/svg+xml", "woff": "font/woff", "woff2": "font/woff2",
        "wasm": "application/wasm",
    ]
    /// WebKit forbids answering a stopped request.
    private var active: [ObjectIdentifier: any WKURLSchemeTask] = [:]

    nonisolated static func isPage(_ url: URL?) -> Bool {
        url?.scheme == scheme && url?.host == page.host && url?.path == page.path
    }

    nonisolated static func file(for url: URL, root: URL) -> (url: URL, type: String)? {
        guard url.scheme == scheme, url.host == page.host, let type = types[url.pathExtension.lowercased()] else { return nil }
        let base = root.standardizedFileURL.path + "/"
        let file = root.appendingPathComponent(url.path).standardizedFileURL
        // The session script belongs to the engine, not to the page.
        return file.path.hasPrefix(base) && file.lastPathComponent != "session.js" ? (file, type) : nil
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let root = Self.folder, let file = Self.file(for: url, root: root) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let key = ObjectIdentifier(task)
        active[key] = task
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: file.url) }.value
            guard active.removeValue(forKey: key) === task else { return }
            guard let data, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                "Content-Type": file.type, "Content-Length": String(data.count),
            ]) else {
                task.didFailWithError(URLError(.cannotOpenFile))
                return
            }
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { active[ObjectIdentifier(task)] = nil }
}

@MainActor
private final class SocialFormReceiver: NSObject, WKScriptMessageHandler {
    weak var form: SocialForm?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        form?.receive(message)
    }
}

/// The first click in the form already acts, like in the native views beside it.
final class SocialWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// True if the keyboard is writing in a form of Amigos.
    static func owns(_ responder: NSResponder?) -> Bool {
        var view = responder as? NSView
        while let current = view {
            if current is SocialWebView { return true }
            view = current.superview
        }
        return false
    }
}

/// One open form: editing the profile, signing in, sharing a playlist… The page exists only while it is on screen.
@MainActor
@Observable
final class SocialForm: NSObject, WKNavigationDelegate, WKUIDelegate {
    let target: String
    let list: String
    private(set) var loaded = false
    private(set) var failed = false
    /// The sheet waits for the page to say how tall it is.
    private(set) var height: CGFloat?
    /// A form that stays behind the panel keeps what was typed but stops acting.
    var suspended = false {
        didSet {
            guard suspended != oldValue else { return }
            if suspended { send(["action": "suspendPage"]) } else { model?.resume(self) }
        }
    }
    @ObservationIgnored private(set) var web: SocialWebView?
    @ObservationIgnored private weak var model: SocialModel?
    @ObservationIgnored private var timeout: Task<Void, Never>?

    init(target: String, list: String, model: SocialModel) {
        self.target = target
        self.list = list
        self.model = model
        super.init()
        load()
    }

    func load() {
        close()
        failed = false
        loaded = false
        height = nil
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(SocialSchemeHandler(), forURLScheme: SocialSchemeHandler.scheme)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let receiver = SocialFormReceiver()
        receiver.form = self
        configuration.userContentController.add(receiver, name: "social")
        let view = SocialWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsLinkPreview = false
        view.allowsBackForwardNavigationGestures = false
        view.underPageBackgroundColor = .clear
        // The page paints its own background. Until then the native one shows through.
        view.setValue(false, forKey: "drawsBackground")
        view.setAccessibilityLabel(String(localized: "Amigos"))
        web = view
        view.load(URLRequest(url: SocialSchemeHandler.page))
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, !self.loaded else { return }
            self.fail()
        }
    }

    func close() {
        timeout?.cancel()
        timeout = nil
        guard let web else { return }
        self.web = nil
        web.navigationDelegate = nil
        web.uiDelegate = nil
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        web.stopLoading()
        web.removeFromSuperview()
    }

    private func fail() {
        close()
        failed = true
    }

    func send(_ message: [String: Any]) {
        guard loaded, let web else { return }
        var packet = message
        packet["v"] = 1
        // Argument serialization, never user data inside JavaScript.
        web.callAsyncJavaScript("window.openfyReceiveSocial(packet)", arguments: ["packet": packet], in: nil, in: .page,
                                completionHandler: nil)
    }

    fileprivate func receive(_ message: WKScriptMessage) {
        guard message.webView === web, message.frameInfo.isMainFrame, SocialSchemeHandler.isPage(message.frameInfo.request.url),
              let text = message.body as? String, text.utf8.count <= 48 << 20,
              let packet = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              packet["v"] as? Int == 1, let action = packet["action"] as? String else { return }
        if action == "ready" {
            guard !loaded else { return }
            loaded = true
            timeout?.cancel()
            model?.formLoaded(self)
        } else if action == "sheetHeight" {
            guard target == "share", let value = packet["height"] as? Double, value.isFinite else { return }
            height = min(max(CGFloat(value), 140), 740)
        } else {
            model?.receive(packet, action: action, from: self)
        }
    }

    // MARK: - WebKit

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let local = action.targetFrame?.isMainFrame == true && !loaded && SocialSchemeHandler.isPage(action.request.url)
        decisionHandler(local ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        if webView === web { fail() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { if webView === web { fail() } }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = target == "edit" ? [.image, .movie] : [.image]
        guard let window = webView.window else { return completionHandler(nil) }
        panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        guard type == .camera, target == "near", frame.isMainFrame, let window = webView.window else { return decisionHandler(.deny) }
        let alert = NSAlert()
        alert.messageText = DesktopText.localized("Permitir la cámara para esta invitación")
        alert.informativeText = DesktopText.localized("Openfy leerá el QR en este equipo. La cámara se detendrá al cerrar el lector.")
        alert.addButton(withTitle: DesktopText.localized("Permitir esta vez"))
        alert.addButton(withTitle: DesktopText.localized("Cancelar"))
        alert.beginSheetModal(for: window) { [weak self] answer in
            decisionHandler(answer == .alertFirstButtonReturn && self?.web === webView ? .grant : .deny)
        }
    }
}

struct SocialFormView: View {
    let form: SocialForm
    @Environment(\.openfyColors) private var colors

    var body: some View {
        ZStack {
            if form.failed {
                SocialFailure(retry: { form.load() }, close: { MacServices.shared.social.close() })
            } else if let web = form.web {
                SocialWebHost(web: web)
                    .opacity(form.loaded ? 1 : 0)
                if !form.loaded { ProgressView().controlSize(.small) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("social.form.\(form.target)")
    }
}

private struct SocialWebHost: NSViewRepresentable {
    let web: SocialWebView

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        guard web.superview !== view else { return }
        view.subviews.forEach { $0.removeFromSuperview() }
        web.frame = view.bounds
        web.autoresizingMask = [.width, .height]
        view.addSubview(web)
        DispatchQueue.main.async { [weak web] in
            guard let web, let window = web.window, window.isKeyWindow else { return }
            window.makeFirstResponder(web)
        }
    }

    static func dismantleNSView(_ view: NSView, coordinator: ()) { view.subviews.forEach { $0.removeFromSuperview() } }
}

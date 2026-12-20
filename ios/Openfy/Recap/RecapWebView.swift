import SwiftUI
import UIKit
import WebKit

/// Imperative bridge handle for sending host-to-player messages to the hosted `WKWebView`
/// without recreating the view when state updates occur.
@MainActor
final class RecapWebController: ObservableObject {
    private weak var webView: WKWebView?
    private var isPlayerReady = false
    private var pendingMessages: [RecapHostToPlayerMessage] = []

    fileprivate func attach(_ webView: WKWebView) {
        self.webView = webView
    }

    fileprivate func detach(_ webView: WKWebView) {
        if self.webView === webView {
            self.webView = nil
        }
        isPlayerReady = false
        pendingMessages.removeAll()
    }

    fileprivate func markReady() {
        isPlayerReady = true
        flushPending()
    }

    func send(_ message: RecapHostToPlayerMessage) {
        guard isPlayerReady, webView != nil else {
            pendingMessages.append(message)
            return
        }
        evaluateHostMessage(message)
    }

    func sendCommand(_ command: RecapCommand) {
        send(.command(command))
    }

    func updateSafeArea(_ insets: RecapSafeAreaInsets) {
        guard isPlayerReady, let webView else { return }
        guard let json = try? RecapBridge.encodeForJavaScript(insets) else { return }
        let script = """
        (function(s){var r=document.querySelector('.recap-cinema-root');if(!r)return;r.style.setProperty('--safe-top',Math.max(0,Math.round(s.top))+'px');r.style.setProperty('--safe-bottom',Math.max(0,Math.round(s.bottom))+'px');r.style.setProperty('--safe-left',Math.max(0,Math.round(s.left))+'px');r.style.setProperty('--safe-right',Math.max(0,Math.round(s.right))+'px');})(\(json));
        """
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func flushPending() {
        guard webView != nil, !pendingMessages.isEmpty else { return }
        let queued = pendingMessages
        pendingMessages.removeAll()
        for message in queued {
            evaluateHostMessage(message)
        }
    }

    private func evaluateHostMessage(_ message: RecapHostToPlayerMessage) {
        guard let webView,
              let json = try? RecapBridge.encodeForJavaScript(message) else {
            return
        }
        let script = """
        try{window.traceInit=String(window.__OPENFY_RECAP__?.receive(\(json)))}catch(e){window.traceError=String(e)}
        """
        webView.evaluateJavaScript(script, completionHandler: nil)
    }
}

/// Weak proxy breaking the retain cycle between `WKUserContentController` and the SwiftUI coordinator.
@MainActor
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: (any WKScriptMessageHandler)?

    init(delegate: any WKScriptMessageHandler) {
        self.delegate = delegate
        super.init()
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

/// Hosts the bundled `recap-player` web engine inside a locked-down `WKWebView`.
struct RecapWebView: UIViewRepresentable {
    let controller: RecapWebController
    let safeAreaInsets: RecapSafeAreaInsets
    let isPaused: Bool
    let checkMode: Bool
    let allowFixtureArtwork: Bool
    let exportAudio: @MainActor (String, Int, Int) async throws -> Data
    let onMessage: (RecapPlayerToHostMessage) -> Void
    let onFailure: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            controller: controller,
            onMessage: onMessage,
            onFailure: onFailure
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let coordinator = context.coordinator
        let userContentController = WKUserContentController()
        let diagnostic = """
        window.traceError='';
        addEventListener('error', e=>window.traceError+=String(e.message||e.target?.tagName));
        addEventListener('unhandledrejection', e=>window.traceError+=String(e.reason));
        """
        userContentController.addUserScript(WKUserScript(source: diagnostic, injectionTime:.atDocumentStart, forMainFrameOnly:true))
        let weakHandler = WeakScriptMessageHandler(delegate: coordinator)
        userContentController.add(weakHandler, name: RecapBridgeConstants.messageHandlerName)

        // The custom scheme may finish navigating before WebKit executes its external script.
        // Use the same bundled player at document end only if the normal bootstrap was missed.
        if let url = Bundle.main.url(forResource: "recap-player", withExtension: "js", subdirectory: "recap-player"),
           let source = try? String(contentsOf: url, encoding: .utf8) {
            let bootstrap = """
            if (!window.__OPENFY_RECAP__ && document.getElementById('recap-root')) {
                \(source)
            }
            """
            userContentController.addUserScript(WKUserScript(source: bootstrap, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }

        let schemeHandler = RecapSchemeHandler(allowFixtureHost: allowFixtureArtwork)
        schemeHandler.exportAudio = exportAudio
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = userContentController
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: RecapBridgeConstants.scheme)
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        let background = UIColor(red: 9.0 / 255.0, green: 9.0 / 255.0, blue: 11.0 / 255.0, alpha: 1.0)
        webView.navigationDelegate = coordinator
        webView.isOpaque = false
        webView.backgroundColor = background
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.automaticallyAdjustsScrollIndicatorInsets = false
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.alwaysBounceVertical = false
        webView.scrollView.alwaysBounceHorizontal = false
        webView.scrollView.showsVerticalScrollIndicator = false
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.scrollView.backgroundColor = background
        #if DEBUG
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }
        #endif

        coordinator.lastSafeAreaInsets = safeAreaInsets
        coordinator.lastPaused = isPaused
        coordinator.lastCheckMode = checkMode
        controller.attach(webView)
        coordinator.loadPlayer(in: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onMessage = onMessage
        coordinator.onFailure = onFailure

        if coordinator.lastSafeAreaInsets != safeAreaInsets {
            coordinator.lastSafeAreaInsets = safeAreaInsets
            controller.updateSafeArea(safeAreaInsets)
        }

        if coordinator.lastPaused != isPaused {
            coordinator.lastPaused = isPaused
            if coordinator.hasReceivedReady {
                controller.send(.setPaused(paused: isPaused, reason: .background))
            }
        }

        if coordinator.lastCheckMode != checkMode {
            coordinator.lastCheckMode = checkMode
            if coordinator.hasReceivedReady && checkMode {
                controller.send(.setPaused(paused: true, reason: .host))
                controller.sendCommand(
                    .seekSlide(index: coordinator.currentSlideIndex, settled: true, animateEntrance: false)
                )
            }
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.startup?.cancel()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: RecapBridgeConstants.messageHandlerName
        )
        coordinator.controller.detach(webView)
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let controller: RecapWebController
        var onMessage: (RecapPlayerToHostMessage) -> Void
        var onFailure: (String) -> Void
        var lastSafeAreaInsets: RecapSafeAreaInsets?
        var lastPaused: Bool?
        var lastCheckMode: Bool?
        var hasReceivedReady = false
        var currentSlideIndex = 0
        var startup: Task<Void, Never>?
        private var retried = false

        func loadPlayer(in webView: WKWebView) {
            startup?.cancel()
            webView.load(URLRequest(url: RecapBridgeConstants.entryURL, cachePolicy: .reloadIgnoringLocalCacheData))
            startup = Task { @MainActor [weak self, weak webView] in
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard !Task.isCancelled, let self, let webView else { return }
                if self.retried {
                    let diag = """
                    JSON.stringify([location.href,document.readyState,!!window.__OPENFY_RECAP__,window.traceInit,document.body.innerText.slice(0,60),document.querySelector('canvas')?.dataset.slide,document.getElementById('fail')?.textContent,document.fonts.status,window.traceError?.slice(0,190)])
                    """
                    let detail = try? await webView.evaluateJavaScript(diag)
                    self.onFailure("Ready=\(self.hasReceivedReady) \(detail as? String ?? "nothing")")
                    return
                }
                self.retried = true
                self.hasReceivedReady = false
                self.controller.detach(webView)
                self.controller.attach(webView)
                self.loadPlayer(in: webView)
            }
        }

        init(
            controller: RecapWebController,
            onMessage: @escaping (RecapPlayerToHostMessage) -> Void,
            onFailure: @escaping (String) -> Void
        ) {
            self.controller = controller
            self.onMessage = onMessage
            self.onFailure = onFailure
            super.init()
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard message.name == RecapBridgeConstants.messageHandlerName,
                  let parsed = RecapBridge.decodePlayerMessage(from: message.body) else {
                return
            }
            if case .ready = parsed {
                hasReceivedReady = true
                controller.markReady()
            } else if case let .slideChanged(index, _, _, _, _, _, _, _) = parsed {
                startup?.cancel()
                startup = nil
                currentSlideIndex = index
            }
            onMessage(parsed)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url,
                  url.scheme?.lowercased() == RecapBridgeConstants.scheme,
                  url.host?.lowercased() == RecapBridgeConstants.host else {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            didFail navigation: WKNavigation!,
            withError error: any Error
        ) {
            let nsError = error as NSError
            guard nsError.code != NSURLErrorCancelled else { return }
            onFailure("No se pudo cargar tu resumen.")
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: any Error
        ) {
            let nsError = error as NSError
            guard nsError.code != NSURLErrorCancelled else { return }
            onFailure("No se pudo cargar tu resumen.")
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            onFailure("Se interrumpió la visualización de tu resumen.")
        }
    }
}

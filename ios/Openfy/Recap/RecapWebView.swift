import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import WebKit

/// Imperative bridge handle for sending host-to-player messages to the hosted `WKWebView`
/// without recreating the view when state updates occur.
@MainActor
final class RecapWebController: ObservableObject {
    let soundtrack = RecapSoundtrack()
    private weak var webView: WKWebView?
    private var isPlayerReady = false
    private var pendingMessages: [RecapHostToPlayerMessage] = []

    private var delivery: Task<Void, Never>?

    #if os(macOS)
    private weak var coordinator: RecapWebView.Coordinator?
    fileprivate func bind(_ next: RecapWebView.Coordinator) { coordinator = next }

    func close() {
        if let webView, let coordinator {
            RecapWebView.dismantlePlatformView(webView, coordinator: coordinator)
        }
        coordinator = nil
    }
    #endif

    fileprivate func attach(_ webView: WKWebView) {
        if let previous = self.webView, previous !== webView { detach(previous) }
        self.webView = webView
    }

    fileprivate func detach(_ webView: WKWebView) {
        guard self.webView === webView else { return }
        delivery?.cancel()
        delivery = nil
        self.webView = nil
        soundtrack.reset()
        isPlayerReady = false
        pendingMessages.removeAll()
    }

    fileprivate func markReady() {
        isPlayerReady = true
        flushPending()
    }

    func send(_ message: RecapHostToPlayerMessage) {
        if pendingMessages.count >= 64 { pendingMessages.removeFirst() }
        pendingMessages.append(message)
        flushPending()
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
        guard isPlayerReady, let webView, delivery == nil, !pendingMessages.isEmpty else { return }
        let message = pendingMessages.removeFirst()
        delivery = Task { @MainActor [weak self, weak webView] in
            let script = await Self.script(for: message)
            guard !Task.isCancelled, let self, let webView, self.webView === webView else { return }
            if let script { _ = try? await webView.evaluateJavaScript(script) }
            guard !Task.isCancelled, self.webView === webView else { return }
            self.delivery = nil
            self.flushPending()
        }
    }

    private nonisolated static func script(for message: RecapHostToPlayerMessage) async -> String? {
        guard let json = try? RecapBridge.encodeForJavaScript(message) else { return nil }
        return "window.__OPENFY_RECAP__ && window.__OPENFY_RECAP__.receive(\(json));"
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
struct RecapWebView: PlatformViewRepresentable {
    #if os(macOS)
    typealias NSViewType = WKWebView
    #else
    typealias UIViewType = WKWebView
    #endif

    #if os(macOS)
    @Environment(\.scenePhase) private var phase
    #endif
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

    func makePlatformView(context: Context) -> WKWebView {
        let coordinator = context.coordinator
        let userContentController = WKUserContentController()
        let weakHandler = WeakScriptMessageHandler(delegate: coordinator)
        userContentController.add(weakHandler, name: RecapBridgeConstants.messageHandlerName)

        let schemeHandler = RecapSchemeHandler(allowFixtureHost: allowFixtureArtwork)
        coordinator.schemeHandler = schemeHandler
        schemeHandler.exportAudio = exportAudio
        schemeHandler.soundtrack = controller.soundtrack
        let configuration = WKWebViewConfiguration()
        #if os(macOS)
        configuration.websiteDataStore = .nonPersistent()
        controller.bind(coordinator)
        #endif
        configuration.userContentController = userContentController
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: RecapBridgeConstants.scheme)
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        #endif
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = coordinator
        webView.allowsBackForwardNavigationGestures = false
        #if os(iOS)
        let background = UIColor(red: 9.0 / 255.0, green: 9.0 / 255.0, blue: 11.0 / 255.0, alpha: 1.0)
        webView.isOpaque = false
        webView.backgroundColor = background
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
        #endif
        #if DEBUG
        if #available(iOS 16.4, macOS 13.3, *) {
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

    func updatePlatformView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        #if os(macOS)
        guard !coordinator.stopped else { return }
        webView.isHidden = phase != .active
        #endif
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

    static func dismantlePlatformView(_ webView: WKWebView, coordinator: Coordinator) {
        #if os(macOS)
        guard !coordinator.stopped else { return }
        coordinator.stopped = true
        coordinator.onMessage = { _ in }
        coordinator.onFailure = { _ in }
        webView.evaluateJavaScript("window.dispatchEvent(new Event('pagehide'))", completionHandler: nil)
        #endif
        coordinator.startup?.cancel()
        coordinator.schemeHandler?.close()
        coordinator.schemeHandler = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: RecapBridgeConstants.messageHandlerName
        )
        coordinator.controller.detach(webView)
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        #if os(macOS)
        var stopped = false
        #endif
        let controller: RecapWebController
        var onMessage: (RecapPlayerToHostMessage) -> Void
        var onFailure: (String) -> Void
        var lastSafeAreaInsets: RecapSafeAreaInsets?
        var lastPaused: Bool?
        var lastCheckMode: Bool?
        var hasReceivedReady = false
        var currentSlideIndex = 0
        var startup: Task<Void, Never>?
        weak var schemeHandler: RecapSchemeHandler?

        func loadPlayer(in webView: WKWebView) {
            startup?.cancel()
            webView.load(URLRequest(url: RecapBridgeConstants.entryURL, cachePolicy: .reloadIgnoringLocalCacheData))
            // A cold WebContent process can pause before delivering the first script message.
            // Keep the original navigation alive so a late first frame can still recover.
            startup = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 40_000_000_000)
                guard !Task.isCancelled, let self else { return }
                self.onFailure("No se pudo iniciar el reproductor de tu resumen.")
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
            #if os(macOS)
            guard !stopped, message.frameInfo.isMainFrame, let web = message.webView,
                  web.navigationDelegate === self, web.url == RecapBridgeConstants.entryURL,
                  message.name == RecapBridgeConstants.messageHandlerName else { return }
            // Do not reserialize the entire file chunk on the UI thread.
            if let body = message.body as? [String: Any], body["type"] as? String == "shareChunk" {
                guard body["protocol"] as? Int == 1, let id = body["requestId"] as? String,
                      let name = body["filename"] as? String, let offset = body["offset"] as? Int, offset >= 0,
                      let last = body["last"] as? Bool, let data = body["base64"] as? String,
                      data.utf8.count <= RecapBridgeConstants.maxChunkBase64 else { return }
                onMessage(.shareChunk(requestId: id, filename: name, offset: offset, last: last, base64: data))
                return
            }
            #endif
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
            #if os(macOS)
            guard !stopped, navigationAction.targetFrame?.isMainFrame == true,
                  navigationAction.request.url == RecapBridgeConstants.entryURL else {
                decisionHandler(.cancel)
                return
            }
            #endif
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

#if os(iOS)
import Observation
import UIKit
import WebKit

/// A short-lived local page for the Friends forms. It owns no session and sends every operation through `receive`
/// to the single native session. Twin of FriendsPage.kt.
@MainActor
@Observable
final class FriendsPage: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private static let index = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "social")
    // A clip being uploaded carries up to 60 frames in base64.
    private static let maxMessage = 8_388_608

    let route: String
    let list: String
    let visit: Int
    private(set) var ready = false
    @ObservationIgnored private(set) var web: WKWebView?
    private let receive: (FriendsPage, Fields) -> Void
    private let fail: () -> Void

    init(route: String = "", list: String = "", visit: Int = 0, receive: @escaping (FriendsPage, Fields) -> Void, fail: @escaping () -> Void) {
        self.route = route
        self.list = list
        self.visit = visit
        self.receive = receive
        self.fail = fail
        super.init()
        let config = WKWebViewConfiguration()
        config.userContentController.add(WeakScriptHandler(self), name: "social")
        config.allowsInlineMediaPlayback = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.allowsLinkPreview = false
        web = view
        // The migration reads the storage of the former page, so origin and data store must stay the same.
        if let index = Self.index { view.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent()) }
        else { DispatchQueue.main.async { fail() } }
    }

    /// Ends the page. WebKit ends its process with the last one.
    func close() {
        guard let web else { return }
        self.web = nil
        ready = false
        web.configuration.userContentController.removeScriptMessageHandler(forName: "social")
        web.navigationDelegate = nil
        web.stopLoading()
        web.removeFromSuperview()
    }

    func send(_ action: String, _ fields: Fields = [:]) {
        var message = fields
        message["action"] = action
        message["v"] = 1
        // Serialized as an argument. Data of a person is never interpolated into JavaScript.
        web?.callAsyncJavaScript("window.openfyReceiveSocial(packet)", arguments: ["packet": message],
                                 in: nil, in: .page, completionHandler: nil)
    }

    func reply(_ id: String, _ data: Any? = nil, error: String? = nil) {
        var fields: Fields = ["id": id]
        fields["data"] = data
        fields["error"] = error
        send("reply", fields)
    }

    private func isLocal(_ url: URL?) -> Bool { url != nil && url?.standardizedFileURL == Self.index?.standardizedFileURL }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let web, message.webView === web, message.frameInfo.isMainFrame, isLocal(message.frameInfo.request.url),
              let text = message.body as? String, text.utf8.count <= Self.maxMessage,
              let input = (try? SocialWire.object(Data(text.utf8))) as? Fields, input["v"] as? Int == 1 else { return }
        if input.text("action") == "ready" { ready = true }
        receive(self, input)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.targetFrame?.isMainFrame == true && isLocal(action.request.url) ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { if web != nil { fail() } }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if web != nil { fail() }
    }
}
#endif

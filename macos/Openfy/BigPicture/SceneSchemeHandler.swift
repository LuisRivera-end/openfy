import Foundation
import WebKit

/// Serves the bundled scenes from `openfy-scenes://app/`. With file URLs, WebKit asks the system for a read permission
/// on the main thread every time a page opens, and that answer can take five seconds.
@MainActor
final class SceneSchemeHandler: NSObject, WKURLSchemeHandler {
    nonisolated static let scheme = "openfy-scenes"
    nonisolated static let page = URL(string: "openfy-scenes://app/index.html")!

    private nonisolated static let types = [
        "html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8",
        "webp": "image/webp", "png": "image/png", "svg": "image/svg+xml",
        "woff": "font/woff", "woff2": "font/woff2", "ttf": "font/ttf",
    ]

    /// WebKit forbids answering a stopped request.
    private var active: [ObjectIdentifier: any WKURLSchemeTask] = [:]

    nonisolated static func isPage(_ url: URL?) -> Bool {
        url?.scheme == scheme && url?.host == page.host && url?.path == page.path
    }

    /// The bundled file of a request, or nil if it is outside the scenes folder or of an unknown type.
    nonisolated static func file(for url: URL, root: URL) -> (url: URL, type: String)? {
        guard url.scheme == scheme, url.host == page.host, let type = types[url.pathExtension.lowercased()] else { return nil }
        let base = root.standardizedFileURL.path + "/"
        let file = root.appendingPathComponent(url.path).standardizedFileURL
        return file.path.hasPrefix(base) ? (file, type) : nil
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let root = SceneStudioContract.index()?.deletingLastPathComponent(),
              let file = Self.file(for: url, root: root) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let key = ObjectIdentifier(task)
        active[key] = task
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: file.url) }.value
            // Keeping the task until here means no other one can have its address, which is the key.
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

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        active[ObjectIdentifier(task)] = nil
    }
}

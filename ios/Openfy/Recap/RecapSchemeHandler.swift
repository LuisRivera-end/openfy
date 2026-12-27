import Foundation
import WebKit

/// Custom URL scheme handler serving the bundled `recap-player` assets and proxied artwork
/// on a single origin (`openfy-recap://app/...`) so WebKit never encounters tainted canvases.
final class RecapSchemeHandler: NSObject, WKURLSchemeHandler, @unchecked Sendable {
    /// `URLSession` retains its delegate until it is invalidated, so the delegate cannot be the handler:
    /// the handler would never be released, or would be retained again while it is being deallocated.
    final class ArtworkRedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
        private let allowFixtureHost: Bool

        init(allowFixtureHost: Bool) {
            self.allowFixtureHost = allowFixtureHost
            super.init()
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            let allowed = request.url.map {
                RecapSchemeHandler.isAllowedArtworkURL($0, allowFixtureHost: allowFixtureHost)
            } ?? false
            completionHandler(allowed ? request : nil)
        }
    }

    /// One request from the page. Work in flight keeps this object, not the address of WebKit's task,
    /// because WebKit can reuse that address for the next request once the first one is stopped.
    private final class ActiveTask: @unchecked Sendable {
        var stopped = false
        var dataTask: URLSessionDataTask?
        var audio: Task<Void, Never>?
        var task: (any WKURLSchemeTask)?

        init(task: any WKURLSchemeTask) {
            self.task = task
        }
    }

    private static let allowedArtworkDomains = [
        "ytimg.com",
        "googleusercontent.com",
        "ggpht.com",
    ]
    private static let allowedExactArtworkHosts: Set<String> = [
        "img.youtube.com",
    ]
    private static let fixtureArtworkHost = "openfy-fixture.invalid"
    private static let maxRemoteArtworkBytes = 12 * 1024 * 1024

    private static let localImageMimeByExt: [String: String] = [
        "jpg": "image/jpeg",
        "jpeg": "image/jpeg",
        "png": "image/png",
        "webp": "image/webp",
        "gif": "image/gif",
        "avif": "image/avif",
    ]

    private static let fontMimeByExt: [String: String] = [
        "ttf": "font/ttf",
        "woff2": "font/woff2",
    ]

    weak var soundtrack: RecapSoundtrack?
    var exportAudio: (@MainActor (String, Int, Int) async throws -> Data)?
    private let bundle: Bundle
    private let artworkRootProvider: () -> URL?
    private let allowFixtureHost: Bool
    private let lock = NSLock()
    private var activeTasks: [ObjectIdentifier: ActiveTask] = [:]
    private let fileQueue = DispatchQueue(label: "app.openfy.recap-scheme.files", qos: .userInitiated)
    private let artworkSession: URLSession

    init(
        bundle: Bundle = .main,
        artworkRoot: URL? = nil,
        allowFixtureHost: Bool = false,
        artworkConfiguration: URLSessionConfiguration = RecapSchemeHandler.cachedArtworkConfiguration()
    ) {
        self.bundle = bundle
        self.allowFixtureHost = allowFixtureHost
        self.artworkSession = URLSession(
            configuration: artworkConfiguration,
            delegate: ArtworkRedirectGuard(allowFixtureHost: allowFixtureHost),
            delegateQueue: nil
        )
        if let artworkRoot {
            self.artworkRootProvider = { artworkRoot }
        } else {
            self.artworkRootProvider = {
                try? LibraryDatabase.filesRoot().appendingPathComponent("artwork", isDirectory: true)
            }
        }
        super.init()
    }

    deinit {
        artworkSession.invalidateAndCancel()
    }

    func close() {
        lock.lock()
        let tasks = Array(activeTasks.values)
        activeTasks.removeAll()
        for state in tasks {
            state.stopped = true
            state.task = nil
        }
        lock.unlock()
        for state in tasks { state.audio?.cancel() }
        exportAudio = nil
        soundtrack = nil
        artworkSession.invalidateAndCancel()
    }

    static func cachedArtworkConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        let cacheDir = URL.cachesDirectory.appendingPathComponent("openfy-recap-artwork", isDirectory: true)
        config.urlCache = URLCache(
            memoryCapacity: 32 * 1024 * 1024,
            diskCapacity: 128 * 1024 * 1024,
            directory: cacheDir
        )
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        return config
    }

    // MARK: - WKURLSchemeHandler

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let state = ActiveTask(task: urlSchemeTask)
        lock.lock()
        activeTasks[ObjectIdentifier(urlSchemeTask)] = state
        lock.unlock()

        guard let requestURL = urlSchemeTask.request.url else {
            finish(state: state, status: 400, mimeType: "text/plain; charset=utf-8", data: Data("Bad Request".utf8), requestURL: nil)
            return
        }

        let scheme = requestURL.scheme?.lowercased()
        let host = requestURL.host?.lowercased()
        guard scheme == RecapBridgeConstants.scheme, host == RecapBridgeConstants.host else {
            finish(state: state, status: 403, mimeType: "text/plain; charset=utf-8", data: Data("Forbidden".utf8), requestURL: requestURL)
            return
        }

        let method = (urlSchemeTask.request.httpMethod ?? "GET").uppercased()
        guard method == "GET" || method == "HEAD" else {
            finish(state: state, status: 403, mimeType: "text/plain; charset=utf-8", data: Data("Forbidden".utf8), requestURL: requestURL)
            return
        }
        let headOnly = (method == "HEAD")
        let path = requestURL.path

        if path == "/favicon.ico" {
            finish(state: state, status: 204, mimeType: "image/x-icon", data: Data(), requestURL: requestURL, headOnly: true)
            return
        }

        if path == "/audio" {
            let query = URLComponents(url: requestURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func field(_ name: String) -> String { query.first { $0.name == name }?.value ?? "" }
            guard let exportAudio, let cue = Int(field("cue")), (0...950).contains(cue),
                  let ms = Int(field("ms")), (1...12000).contains(ms) else {
                finish(state: state, status: 400, mimeType: "text/plain", data: Data(), requestURL: requestURL)
                return
            }
            let songKey = field("key")
            let id = field("exportId")
            let index = Int(field("index"))
            let count = Int(field("count"))
            state.audio = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled else { return }
                do {
                    if id.isEmpty {
                        let bytes = try await exportAudio(songKey, cue, ms)
                        finish(state: state, status: 200, mimeType: "audio/mp4", data: bytes, requestURL: requestURL)
                    } else {
                        guard let soundtrack, let index, let count, !headOnly else { throw URLError(.badURL) }
                        try await soundtrack.stage(id: id, index: index, count: count, ms: ms) {
                            try await exportAudio(songKey, cue, ms)
                        }
                        finish(state: state, status: 200, mimeType: "text/plain", data: Data("OK".utf8), requestURL: requestURL)
                    }
                } catch {
                    finish(state: state, status: 404, mimeType: "text/plain", data: Data(), requestURL: requestURL)
                }
            }
            return
        }
        if path == "/artwork" {
            handleArtwork(state: state, requestURL: requestURL, headOnly: headOnly)
            return
        }

        handleStaticAsset(state: state, requestURL: requestURL, path: path, headOnly: headOnly)
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let key = ObjectIdentifier(urlSchemeTask)
        lock.lock()
        let state = activeTasks.removeValue(forKey: key)
        state?.stopped = true
        let dataTask = state?.dataTask
        state?.dataTask = nil
        state?.task = nil
        lock.unlock()
        state?.audio?.cancel()
        dataTask?.cancel()
    }

    // MARK: - Static bundle assets

    private func handleStaticAsset(
        state: ActiveTask,
        requestURL: URL,
        path: String,
        headOnly: Bool
    ) {
        let asset: (resource: URL?, mime: String, cacheControl: String)?
        switch path {
        case "", "/", "/index.html":
            asset = (
                bundle.url(forResource: "index", withExtension: "html", subdirectory: "recap-player"),
                "text/html; charset=utf-8",
                "no-store"
            )
        case "/recap-player.js":
            asset = (
                bundle.url(forResource: "recap-player", withExtension: "js", subdirectory: "recap-player"),
                "application/javascript; charset=utf-8",
                "public, max-age=86400"
            )
        case "/recap-player.css":
            asset = (
                bundle.url(forResource: "recap-player", withExtension: "css", subdirectory: "recap-player"),
                "text/css; charset=utf-8",
                "public, max-age=86400"
            )
        default:
            if path.hasPrefix("/fonts/") {
                let rawName = String(path.dropFirst("/fonts/".count))
                guard Self.isSafeFlatFilename(rawName) else {
                    finish(state: state, status: 403, mimeType: "text/plain; charset=utf-8", data: Data("Forbidden".utf8), requestURL: requestURL, headOnly: headOnly)
                    return
                }
                let ext = (rawName as NSString).pathExtension.lowercased()
                let baseName = (rawName as NSString).deletingPathExtension
                guard !baseName.isEmpty, let mime = Self.fontMimeByExt[ext] else {
                    finish(state: state, status: 404, mimeType: "text/plain; charset=utf-8", data: Data("Not Found".utf8), requestURL: requestURL, headOnly: headOnly)
                    return
                }
                asset = (
                    bundle.url(forResource: baseName, withExtension: ext, subdirectory: "recap-player/fonts"),
                    mime,
                    "public, max-age=86400"
                )
            } else {
                asset = nil
            }
        }

        guard let asset, let fileURL = asset.resource else {
            finish(state: state, status: 404, mimeType: "text/plain; charset=utf-8", data: Data("Not Found".utf8), requestURL: requestURL, headOnly: headOnly)
            return
        }

        fileQueue.async { [weak self] in
            guard let self else { return }
            do {
                let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
                self.finish(
                    state: state,
                    status: 200,
                    mimeType: asset.mime,
                    data: data,
                    requestURL: requestURL,
                    cacheControl: asset.cacheControl,
                    headOnly: headOnly
                )
            } catch {
                self.finish(
                    state: state,
                    status: 404,
                    mimeType: "text/plain; charset=utf-8",
                    data: Data("Not Found".utf8),
                    requestURL: requestURL,
                    headOnly: headOnly
                )
            }
        }
    }

    // MARK: - Artwork proxy (local files + allowlisted HTTPS)

    private func handleArtwork(
        state: ActiveTask,
        requestURL: URL,
        headOnly: Bool
    ) {
        let components = URLComponents(url: requestURL, resolvingAgainstBaseURL: false)
        let rawSrc = components?.queryItems?.first(where: { $0.name == "src" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !rawSrc.isEmpty, !rawSrc.contains("\0") else {
            finish(state: state, status: 400, mimeType: "text/plain; charset=utf-8", data: Data("Bad Request".utf8), requestURL: requestURL, headOnly: headOnly)
            return
        }

        let requestedSize = Self.normalizedArtworkSize(
            components?.queryItems?.first(where: { $0.name == "size" })?.value
        )

        if rawSrc.lowercased().hasPrefix("https://") {
            guard let remoteURL = URL(string: rawSrc),
                  Self.isAllowedArtworkURL(remoteURL, allowFixtureHost: allowFixtureHost) else {
                finish(state: state, status: 403, mimeType: "text/plain; charset=utf-8", data: Data("Forbidden".utf8), requestURL: requestURL, headOnly: headOnly)
                return
            }
            let sizedString = ArtworkUrls.sized(rawSrc, px: requestedSize) ?? rawSrc
            let targetURL: URL
            if let candidate = URL(string: sizedString),
               Self.isAllowedArtworkURL(candidate, allowFixtureHost: allowFixtureHost) {
                targetURL = candidate
            } else {
                targetURL = remoteURL
            }
            fetchRemoteArtwork(
                state: state,
                originalRequestURL: requestURL,
                remoteURL: targetURL,
                headOnly: headOnly,
                allowFallback: true
            )
            return
        }

        if rawSrc.contains("://") || rawSrc.lowercased().hasPrefix("data:") || rawSrc.lowercased().hasPrefix("javascript:") {
            finish(state: state, status: 403, mimeType: "text/plain; charset=utf-8", data: Data("Forbidden".utf8), requestURL: requestURL, headOnly: headOnly)
            return
        }

        guard let artworkRoot = artworkRootProvider() else {
            finish(state: state, status: 404, mimeType: "text/plain; charset=utf-8", data: Data("Not Found".utf8), requestURL: requestURL, headOnly: headOnly)
            return
        }

        guard let localURL = Self.resolveLocalArtworkURL(src: rawSrc, artworkRoot: artworkRoot) else {
            finish(state: state, status: 403, mimeType: "text/plain; charset=utf-8", data: Data("Forbidden".utf8), requestURL: requestURL, headOnly: headOnly)
            return
        }

        let ext = localURL.pathExtension.lowercased()
        guard let mime = Self.localImageMimeByExt[ext] else {
            finish(state: state, status: 403, mimeType: "text/plain; charset=utf-8", data: Data("Forbidden".utf8), requestURL: requestURL, headOnly: headOnly)
            return
        }

        fileQueue.async { [weak self] in
            guard let self else { return }
            guard FileManager.default.fileExists(atPath: localURL.path),
                  let data = try? Data(contentsOf: localURL, options: [.mappedIfSafe]) else {
                self.finish(state: state, status: 404, mimeType: "text/plain; charset=utf-8", data: Data("Not Found".utf8), requestURL: requestURL, headOnly: headOnly)
                return
            }
            self.finish(
                state: state,
                status: 200,
                mimeType: mime,
                data: data,
                requestURL: requestURL,
                cacheControl: "public, max-age=86400",
                headOnly: headOnly
            )
        }
    }

    private func fetchRemoteArtwork(
        state: ActiveTask,
        originalRequestURL: URL,
        remoteURL: URL,
        headOnly: Bool,
        allowFallback: Bool
    ) {
        let isFixture = allowFixtureHost && remoteURL.host?.lowercased() == Self.fixtureArtworkHost
        // URLProtocol subclasses registered via URLProtocol.registerClass are consulted by URLSession.shared.
        let session = isFixture ? URLSession.shared : artworkSession
        var request = URLRequest(url: remoteURL)
        request.cachePolicy = .returnCacheDataElseLoad
        request.httpMethod = "GET"

        let dataTask = session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            if let urlError = error as? URLError, urlError.code == .cancelled {
                return
            }
            if error != nil {
                if allowFallback, let fallback = Self.fallbackURL(for: remoteURL, allowFixtureHost: self.allowFixtureHost) {
                    self.fetchRemoteArtwork(
                        state: state,
                        originalRequestURL: originalRequestURL,
                        remoteURL: fallback,
                        headOnly: headOnly,
                        allowFallback: false
                    )
                    return
                }
                self.finish(state: state, status: 502, mimeType: "text/plain; charset=utf-8", data: Data("Bad Gateway".utf8), requestURL: originalRequestURL, headOnly: headOnly)
                return
            }

            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let data,
                  !data.isEmpty,
                  data.count <= Self.maxRemoteArtworkBytes else {
                if allowFallback, let fallback = Self.fallbackURL(for: remoteURL, allowFixtureHost: self.allowFixtureHost) {
                    self.fetchRemoteArtwork(
                        state: state,
                        originalRequestURL: originalRequestURL,
                        remoteURL: fallback,
                        headOnly: headOnly,
                        allowFallback: false
                    )
                    return
                }
                let status = (response as? HTTPURLResponse)?.statusCode == 404 ? 404 : 502
                self.finish(state: state, status: status, mimeType: "text/plain; charset=utf-8", data: Data("Artwork unavailable".utf8), requestURL: originalRequestURL, headOnly: headOnly)
                return
            }

            let rawMime = http.mimeType?.lowercased()
            let inferredMime = Self.localImageMimeByExt[remoteURL.pathExtension.lowercased()]
            let contentType: String
            if let rawMime, rawMime.hasPrefix("image/") {
                contentType = rawMime
            } else if let inferredMime {
                contentType = inferredMime
            } else {
                self.finish(state: state, status: 502, mimeType: "text/plain; charset=utf-8", data: Data("Invalid image content type".utf8), requestURL: originalRequestURL, headOnly: headOnly)
                return
            }

            self.finish(
                state: state,
                status: 200,
                mimeType: contentType,
                data: data,
                requestURL: originalRequestURL,
                cacheControl: "public, max-age=86400",
                headOnly: headOnly
            )
        }

        lock.lock()
        guard !state.stopped else {
            lock.unlock()
            return
        }
        state.dataTask = dataTask
        lock.unlock()

        dataTask.resume()
    }

    // MARK: - Thread-safe WebKit completion

    private func finish(
        state: ActiveTask,
        status: Int,
        mimeType: String,
        data: Data,
        requestURL: URL?,
        cacheControl: String = "no-store",
        headOnly: Bool = false
    ) {
        let deliver = { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard !state.stopped, let urlSchemeTask = state.task else {
                self.lock.unlock()
                return
            }
            self.activeTasks.removeValue(forKey: ObjectIdentifier(urlSchemeTask))
            state.stopped = true
            state.dataTask = nil
            state.task = nil
            self.lock.unlock()

            let responseURL = requestURL ?? RecapBridgeConstants.entryURL
            let headers = [
                "Content-Type": mimeType,
                "Access-Control-Allow-Origin": RecapBridgeConstants.baseOrigin,
                "Content-Length": "\(data.count)",
                "Cache-Control": cacheControl,
                "X-Content-Type-Options": "nosniff",
            ]
            if let response = HTTPURLResponse(
                url: responseURL,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            ) {
                urlSchemeTask.didReceive(response)
                if !headOnly && !data.isEmpty {
                    urlSchemeTask.didReceive(data)
                }
                urlSchemeTask.didFinish()
            } else {
                urlSchemeTask.didFailWithError(URLError(.badServerResponse))
            }
        }

        if Thread.isMainThread {
            deliver()
        } else {
            DispatchQueue.main.async(execute: deliver)
        }
    }

    // MARK: - Validation helpers

    static func isAllowedArtworkURL(_ url: URL, allowFixtureHost: Bool) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              let host = components.host?.lowercased(),
              !host.isEmpty else {
            return false
        }
        if let port = components.port, port != 443 {
            return false
        }
        if allowFixtureHost && host == fixtureArtworkHost {
            return true
        }
        if allowedExactArtworkHosts.contains(host) {
            return true
        }
        return allowedArtworkDomains.contains { domain in
            host == domain || host.hasSuffix("." + domain)
        }
    }

    static func resolveLocalArtworkURL(src: String, artworkRoot: URL) -> URL? {
        let trimmed = src.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("\0"),
              !trimmed.contains("\\"),
              !trimmed.contains("://") else {
            return nil
        }

        let lower = trimmed.lowercased()
        let relative: String
        if lower.hasPrefix("/api/artwork/") {
            relative = String(trimmed.dropFirst("/api/artwork/".count))
        } else if lower.hasPrefix("api/artwork/") {
            relative = String(trimmed.dropFirst("api/artwork/".count))
        } else if lower.hasPrefix("/artwork/") {
            relative = String(trimmed.dropFirst("/artwork/".count))
        } else if lower.hasPrefix("artwork/") {
            relative = String(trimmed.dropFirst("artwork/".count))
        } else if trimmed.hasPrefix("/") {
            return nil
        } else {
            relative = trimmed
        }

        guard isSafeFlatFilename(relative) else { return nil }
        let ext = (relative as NSString).pathExtension.lowercased()
        guard localImageMimeByExt[ext] != nil else { return nil }

        let resolvedRoot = artworkRoot.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = resolvedRoot.appendingPathComponent(relative, isDirectory: false)
            .standardizedFileURL
            .resolvingSymlinksInPath()
        let rootPath = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"
        guard candidate.path.hasPrefix(rootPath) else {
            return nil
        }
        return candidate
    }

    private static func isSafeFlatFilename(_ name: String) -> Bool {
        guard !name.isEmpty,
              !name.hasPrefix("."),
              !name.contains("/"),
              !name.contains("\\"),
              !name.contains(".."),
              !name.contains("\0") else {
            return false
        }
        return true
    }

    private static func normalizedArtworkSize(_ raw: String?) -> Int {
        guard let raw, let parsed = Int(raw) else { return 512 }
        if parsed <= 128 { return 128 }
        if parsed <= 512 { return 512 }
        return 1024
    }

    private static func fallbackURL(for url: URL, allowFixtureHost: Bool) -> URL? {
        guard let next = ArtworkUrls.fallback(url.absoluteString),
              let fallback = URL(string: next),
              isAllowedArtworkURL(fallback, allowFixtureHost: allowFixtureHost) else {
            return nil
        }
        return fallback
    }
}

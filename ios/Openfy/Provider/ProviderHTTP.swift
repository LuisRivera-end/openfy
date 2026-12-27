import Foundation

enum ProviderHTTPError: LocalizedError, Equatable {
    case hostRejected
    case tooLarge
    case invalidRequest

    var errorDescription: String? {
        switch self {
        case .hostRejected: "Provider host rejected"
        case .tooLarge: "Provider response exceeds metadata limit"
        case .invalidRequest: "Invalid provider request"
        }
    }
}

/// `__http` host, twin of YouTubeRuntime.kt#request: HTTPS only, default port, no credentials,
/// YouTube hosts only (redirects included), 15 s per request / 30 s in total, 16 MiB at most.
final class ProviderHTTP: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let allowedDomains = ["youtube.com", "youtubei.googleapis.com", "googlevideo.com", "ytimg.com", "ggpht.com", "googleusercontent.com"]
    static let responseLimit = 16 * 1024 * 1024
    static let shared = ProviderHTTP()

    static func isAllowed(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased(), !host.isEmpty
        else { return false }
        return allowedDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private struct Payload: Decodable {
        let url: String
        let method: String?
        let headers: [String: String]?
        let body: Body?

        enum Body: Decodable {
            case text(String)
            case base64(String)

            private enum Keys: String, CodingKey { case base64 }

            init(from decoder: Decoder) throws {
                if let text = try? decoder.singleValueContainer().decode(String.self) {
                    self = .text(text)
                } else {
                    let container = try decoder.container(keyedBy: Keys.self)
                    self = .base64(try container.decode(String.self, forKey: .base64))
                }
            }
        }
    }

    /// Accumulates a response body and fails once it exceeds `limit` bytes.
    struct BoundedBuffer {
        let limit: Int
        private(set) var data = Data()

        init(limit: Int) { self.limit = limit }

        mutating func append(_ chunk: Data) throws {
            guard data.count + chunk.count <= limit else { throw ProviderHTTPError.tooLarge }
            data.append(chunk)
        }
    }

    private final class Transfer {
        var buffer = BoundedBuffer(limit: ProviderHTTP.responseLimit)
        var response: HTTPURLResponse?
        var failure: Error?
        var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
    }

    private let lock = NSLock()
    private var transfers: [Int: Transfer] = [:]
    private var session: URLSession!

    override init() {
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    /// Performs the serialized request from polyfills.js#fetch and returns the serialized response
    /// `{ status, statusText, url, headers, base64 }`.
    func perform(_ serialized: String, measure: (@Sendable (ProviderStage, Int) -> Void)? = nil) async throws -> String {
        guard let data = serialized.data(using: .utf8),
              let payload = try? JSONDecoder().decode(Payload.self, from: data)
        else { throw ProviderHTTPError.invalidRequest }
        guard let url = URL(string: payload.url), Self.isAllowed(url) else { throw ProviderHTTPError.hostRejected }
        let method = (payload.method ?? "GET").uppercased()
        var request = URLRequest(url: url)
        request.httpMethod = method
        for (key, value) in payload.headers ?? [:] { request.setValue(value, forHTTPHeaderField: key) }
        if method != "GET" && method != "HEAD" {
            switch payload.body {
            case let .text(text): request.httpBody = Data(text.utf8)
            case let .base64(encoded):
                guard let bytes = Data(base64Encoded: encoded) else { throw ProviderHTTPError.invalidRequest }
                request.httpBody = bytes
            case nil: request.httpBody = Data()
            }
        }
        let started = measure == nil ? 0 : ProcessInfo.processInfo.systemUptime
        defer {
            if let measure {
                measure(ProviderStage(path: url.path), Int((ProcessInfo.processInfo.systemUptime - started) * 1000))
            }
        }
        let (body, response) = try await load(request)
        var headers: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            headers[String(describing: key)] = String(describing: value)
        }
        let result: [String: Any] = [
            "status": response.statusCode,
            "statusText": HTTPURLResponse.localizedString(forStatusCode: response.statusCode),
            "url": response.url?.absoluteString ?? url.absoluteString,
            "headers": headers,
            "base64": body.base64EncodedString(),
        ]
        let encoded = try JSONSerialization.data(withJSONObject: result, options: [.withoutEscapingSlashes])
        return String(decoding: encoded, as: UTF8.self)
    }

    private func load(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let task = session.dataTask(with: request)
        let transfer = Transfer()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                transfer.continuation = continuation
                lock.withLock { transfers[task.taskIdentifier] = transfer }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func transfer(for task: URLSessionTask) -> Transfer? {
        lock.withLock { transfers[task.taskIdentifier] }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        transfer(for: dataTask)?.response = response as? HTTPURLResponse
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let transfer = transfer(for: dataTask) else { return }
        do {
            try transfer.buffer.append(data)
        } catch {
            transfer.failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        if Self.isAllowed(request.url) {
            completionHandler(request)
        } else {
            transfer(for: task)?.failure = ProviderHTTPError.hostRejected
            completionHandler(nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let transfer = lock.withLock({ transfers.removeValue(forKey: task.taskIdentifier) }) else { return }
        let continuation = transfer.continuation
        transfer.continuation = nil
        if let failure = transfer.failure {
            continuation?.resume(throwing: failure)
        } else if let error {
            continuation?.resume(throwing: error)
        } else if let response = transfer.response ?? task.response as? HTTPURLResponse {
            continuation?.resume(returning: (transfer.buffer.data, response))
        } else {
            continuation?.resume(throwing: URLError(.badServerResponse))
        }
    }
}

import Foundation
import Security

/// Details of a rejected TLS certificate pin during a pinned handshake.
struct PinMismatch: Equatable, Sendable {
    let expectedPin: String
    let actualPin: String
}

/// URLSession delegate enforcing SPKI certificate pinning (or TOFU during code/manual pairing),
/// ignoring hostnames, requiring TLS >= 1.2, and blocking HTTP redirects.
final class PinnedSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let expectedPin: String?
    private let pinExtractor: @Sendable (SecTrust) -> String?
    private var _observedPin: String?
    private var _mismatch: PinMismatch?

    /// - Parameters:
    ///   - expectedPin: Known 44-character SPKI pin (QR or saved link), or `nil` for TOFU mode.
    ///   - pinExtractor: Extracts the leaf SPKI pin from a server trust; defaults to `SpkiPin.compute(serverTrust:)`.
    init(
        expectedPin: String?,
        pinExtractor: @escaping @Sendable (SecTrust) -> String? = { SpkiPin.compute(serverTrust: $0) }
    ) {
        self.expectedPin = expectedPin
        self.pinExtractor = pinExtractor
        super.init()
    }

    var observedPin: String? {
        lock.withLock { _observedPin }
    }

    var mismatch: PinMismatch? {
        lock.withLock { _mismatch }
    }

    var didDetectPinMismatch: Bool {
        lock.withLock { _mismatch != nil }
    }

    func resetVerificationState() {
        lock.withLock {
            _mismatch = nil
            if expectedPin == nil {
                _observedPin = nil
            }
        }
    }

    /// Evaluates a server-presented pin against the delegate's policy. Exposed internally for unit tests.
    func evaluatePin(_ actualPin: String?) -> Bool {
        guard let actualPin, LanSyncValidation.isValidSpkiPin(actualPin) else {
            if let expectedPin {
                lock.withLock {
                    _mismatch = PinMismatch(expectedPin: expectedPin, actualPin: actualPin ?? "")
                }
            }
            return false
        }

        return lock.withLock {
            if let expectedPin {
                if LinkPairing.equal(Data(actualPin.utf8), Data(expectedPin.utf8)) {
                    _observedPin = actualPin
                    return true
                }
                _mismatch = PinMismatch(expectedPin: expectedPin, actualPin: actualPin)
                return false
            }

            // TOFU mode: trust the first valid pin and require subsequent handshakes to match it.
            if let firstPin = _observedPin {
                if LinkPairing.equal(Data(actualPin.utf8), Data(firstPin.utf8)) {
                    return true
                }
                _mismatch = PinMismatch(expectedPin: firstPin, actualPin: actualPin)
                return false
            }
            _observedPin = actualPin
            return true
        }
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        verify(challenge, completionHandler)
    }

    /// `URLSession.bytes(for:)` delivers the server trust here and not to the session. Without this method the
    /// system judges the self-signed certificate itself and rejects it with -1202.
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        verify(challenge, completionHandler)
    }

    private func verify(
        _ challenge: URLAuthenticationChallenge,
        _ completionHandler: (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let serverTrust = challenge.protectionSpace.serverTrust
        else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        let actualPin = pinExtractor(serverTrust)
        if evaluatePin(actualPin) {
            // Hostname is intentionally not verified: identity is bound to the SPKI pin.
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // LAN sync endpoints never redirect; block all redirects.
        completionHandler(nil)
    }
}

/// Owns a single ephemeral `URLSession` bound to a `PinnedSessionDelegate`.
final class PinnedSession: @unchecked Sendable {
    let session: URLSession
    let delegate: PinnedSessionDelegate

    init(
        expectedPin: String?,
        requestTimeout: TimeInterval = 15,
        resourceTimeout: TimeInterval = 30,
        protocolClasses: [AnyClass]? = nil,
        pinExtractor: @escaping @Sendable (SecTrust) -> String? = { SpkiPin.compute(serverTrust: $0) }
    ) {
        let delegate = PinnedSessionDelegate(expectedPin: expectedPin, pinExtractor: pinExtractor)
        let configuration = Self.makeConfiguration(
            requestTimeout: requestTimeout,
            resourceTimeout: resourceTimeout,
            protocolClasses: protocolClasses
        )
        self.delegate = delegate
        self.session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    static func makeConfiguration(
        requestTimeout: TimeInterval = 15,
        resourceTimeout: TimeInterval = 30,
        protocolClasses: [AnyClass]? = nil
    ) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        if let protocolClasses {
            configuration.protocolClasses = protocolClasses
        }
        return configuration
    }

    /// Bound even a chunked or compressed response before handing it to a decoder.
    func read(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse,
              request.httpMethod == "HEAD" || response.expectedContentLength <= Int64(limit)
        else { throw URLError(.dataLengthExceedsMaximum) }
        var headerBytes = 0
        for (key, value) in http.allHeaderFields {
            headerBytes += String(describing: key).utf8.count + String(describing: value).utf8.count + 4
            guard headerBytes <= LinkLimits.headers else { throw URLError(.dataLengthExceedsMaximum) }
        }
        var data = Data()
        if request.httpMethod != "HEAD" {
            for try await byte in bytes {
                guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
                if data.count % 16384 == 0 { try Task.checkCancellation() }
                data.append(byte)
            }
        }
        return (data, http)
    }

    func invalidate() {
        session.invalidateAndCancel()
    }
}

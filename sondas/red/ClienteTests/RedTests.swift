import XCTest
import Network
import CryptoKit

final class RedTests: XCTestCase {
    private let queue = DispatchQueue(label: "client")
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    private func pinned(_ trust: SecTrust) -> Bool {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first,
              let key = SecCertificateCopyKey(leaf), let raw = SecKeyCopyExternalRepresentation(key, nil) else { return false }
        return Data(SHA256.hash(data: raw as Data)).base64EncodedString() == environment["SONDA_PIN"]
    }

    private func parameters(pin: Bool?) -> NWParameters {
        guard let pin else { return .tcp }
        let options = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(options.securityProtocolOptions, { _, trust, done in
            done(!pin || self.pinned(sec_trust_copy_ref(trust).takeRetainedValue()))
        }, queue)
        return NWParameters(tls: options)
    }

    /// Connects, optionally sends a request, and returns the first bytes or the last state.
    private func exchange(_ endpoint: NWEndpoint, _ parameters: NWParameters, request: String? = nil) async -> String {
        parameters.includePeerToPeer = true
        let connection = NWConnection(to: endpoint, using: parameters)
        return await withCheckedContinuation { continuation in
            var done = false
            var last = "no state"
            func finish(_ text: String) {
                guard !done else { return }
                done = true
                connection.cancel()
                continuation.resume(returning: text)
            }
            connection.stateUpdateHandler = { state in
                last = "\(state)"
                if case .failed = state { finish("FAIL \(state)") }
                guard case .ready = state else { return }
                if let request { connection.send(content: Data(request.utf8), completion: .contentProcessed { _ in }) }
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, error in
                    let text = data.map { String(decoding: $0, as: UTF8.self) } ?? "\(String(describing: error))"
                    finish("OK " + text.replacingOccurrences(of: "\r\n", with: " "))
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 8) { finish("FAIL timeout, last \(last)") }
        }
    }

    private func browse() async -> [NWBrowser.Result] {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_openfy._tcp", domain: nil), using: .tcp)
        var found: [NWBrowser.Result] = []
        browser.stateUpdateHandler = { print("SONDA RED browser \($0)") }
        browser.browseResultsChangedHandler = { results, _ in found = Array(results) }
        browser.start(queue: queue)
        try? await Task.sleep(nanoseconds: 8_000_000_000)
        browser.cancel()
        return queue.sync { found }
    }

    private final class Delegate: NSObject, URLSessionDelegate {
        let check: (SecTrust) -> Bool
        init(_ check: @escaping (SecTrust) -> Bool) { self.check = check }
        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            guard let trust = challenge.protectionSpace.serverTrust, check(trust) else {
                return completionHandler(.cancelAuthenticationChallenge, nil)
            }
            completionHandler(.useCredential, URLCredential(trust: trust))
        }
    }

    func testReach() async {
        let session = URLSession(configuration: .ephemeral, delegate: Delegate { self.pinned($0) }, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        for host in ["127.0.0.1", environment["SONDA_IP"] ?? "127.0.0.1"] {
            let kind = host == "127.0.0.1" ? "loopback" : "lan"
            func endpoint(_ port: UInt16) -> NWEndpoint { .hostPort(host: .init(host), port: .init(rawValue: port)!) }
            print("SONDA RED \(kind) tcp: \(await exchange(endpoint(47001), parameters(pin: nil)))")
            print("SONDA RED \(kind) network-tls: \(await exchange(endpoint(47002), parameters(pin: false)))")
            print("SONDA RED \(kind) nio-tls-pin: \(await exchange(endpoint(47003), parameters(pin: true), request: "GET / HTTP/1.1\r\nHost: probe\r\n\r\n"))")
            do {
                var request = URLRequest(url: URL(string: "https://\(host):47003/")!)
                request.timeoutInterval = 8
                let (data, _) = try await session.data(for: request)
                print("SONDA RED \(kind) urlsession-pin: OK \(String(decoding: data, as: UTF8.self))")
            } catch {
                print("SONDA RED \(kind) urlsession-pin: FAIL \(error.localizedDescription)")
            }
        }
        let results = await browse()
        print("SONDA RED bonjour results=\(results.map { "\($0.endpoint) \($0.metadata)" })")
        for result in results {
            print("SONDA RED bonjour connect: \(await exchange(result.endpoint, parameters(pin: nil)))")
        }
    }
}

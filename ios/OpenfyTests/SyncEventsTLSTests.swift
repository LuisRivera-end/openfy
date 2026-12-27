import Foundation
import Network
import Security
import XCTest
@testable import Openfy

/// A local server with its own certificate, like the one on the PC. Public hosts would hide a missing pin check.
private final class SelfSignedEventServer: @unchecked Sendable {
    // Generated for this test only; it protects nothing.
    private static let identityBase64 = """
        MIIDogIBAzCCA2gGCSqGSIb3DQEHAaCCA1kEggNVMIIDUTCCAkcGCSqGSIb3DQEHBqCCAjgwggI0AgEAMIICLQYJKoZIhvcNAQcB
        MBwGCiqGSIb3DQEMAQMwDgQImupMLVHspesCAggAgIICAABWEfHOy+yeZRftfaYnLGnN8aRv8b/h/nhnz5HSzcQBfTkwO/o+AQ7m
        RwBShZ+n2SGobEYXlbRa7wbKxxqkEUYH3uNTkHUB2TGVuL/PsXyia/vdWszEynzLMYQJzmvTe6p7EY/cRmj6Chdg2LmCgHlgyfao
        eY3JgqUz1OyEWCdlF5AUcHCtKGigDU3ytX5vzGULSjUrxev9iQDzpJMryTrSmzfxg92qUEscj62wUsoWajYKpoPjHNN7QwYWKaR+
        g2Q9ycMjZkfvLzT+0OZpwMqbu/nuRQ42DkhMH56qJ6WuBTzb2DTO2Pm43mNljehHdRxoJZoScIf3slShLL+TgKVOeoPiw+22eHGl
        C5E6uiVSwlj5k/eQT+QFFDjE/yUscFB/S1/44OLi2HpVjRb2TvkH80rhglDXTVfzPTC2PgauV3udzB9fXQndiYPU4DdL0SSfHNws
        m7Ibjb1XIkrelhNglIDXr5HL2IJrwVwq+ApVkf1nulUN73G0I1AAnxJPGDYXh779tCFrtLgwpLQoEEZl6VGB+JHETTeP31DQT9Nu
        A9DE3rkmno6m3EheHC0DdUgXu4t4eSQOw5K8a4YJOuiBsKCXlehcDqU23KYZYlnczaV/wt3e40OTwA6xrEgBy7+iqIwqyo7MxNAj
        BM7fXCpitKLDnioBpNO9JCXXjlvpMIIBAgYJKoZIhvcNAQcBoIH0BIHxMIHuMIHrBgsqhkiG9w0BDAoBAqCBtDCBsTAcBgoqhkiG
        9w0BDAEDMA4ECKT6+FfnENCtAgIIAASBkDlZKyfWdMkDQk38u0J1TvRuipZ6cJiWvFBOe7xkdrgEzr2Snta6Qp3gsG4Lvtcuc9nL
        pXSr/nkEXZkXpAQ/3hvR0FN7pkCO+DNdOBBQnFrWQxtCS3C5AZ7YAayoQWXTCQoAgxmSKAESJn483umYPGsoKdzsUhOW9dfPQjfi
        rOHdqsKBJnHsvfXG+0id+EGg2zElMCMGCSqGSIb3DQEJFTEWBBTXtJ20FgbDVeCOSoD6c9oZdCvmlDAxMCEwCQYFKw4DAhoFAAQU
        1QCF/c+qTfM6TPPvE+ObDPoUh4EECPNasMClfAVCAgIIAA==
        """

    let pin: String
    private let listener: NWListener
    private let queue = DispatchQueue(label: "app.openfy.tests.tls")
    private var connections: [NWConnection] = []
    private var received = 0

    /// Requests whose bytes, token included, reached the server.
    var requestCount: Int { queue.sync { received } }

    init() throws {
        let data = try XCTUnwrap(Data(base64Encoded: Self.identityBase64, options: .ignoreUnknownCharacters))
        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, [kSecImportExportPassphrase: "openfy-test"] as CFDictionary, &items)
        XCTAssertEqual(status, errSecSuccess)
        let entry = try XCTUnwrap((items as? [[String: Any]])?.first)
        let identity = try XCTUnwrap(entry[kSecImportItemIdentity as String]) as! SecIdentity
        var certificate: SecCertificate?
        XCTAssertEqual(SecIdentityCopyCertificate(identity, &certificate), errSecSuccess)
        pin = try XCTUnwrap(SpkiPin.compute(certificate: XCTUnwrap(certificate)))
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, try XCTUnwrap(sec_identity_create(identity)))
        listener = try NWListener(using: NWParameters(tls: tls))
    }

    func start() async throws -> Int {
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        let ready = AsyncStream<Bool> { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: continuation.yield(true); continuation.finish()
                case .failed, .cancelled: continuation.finish()
                default: break
                }
            }
        }
        listener.start(queue: queue)
        for await _ in ready { break }
        return Int(try XCTUnwrap(listener.port).rawValue)
    }

    func stop() {
        queue.sync {
            connections.forEach { $0.cancel() }
            connections = []
        }
        listener.cancel()
    }

    private func accept(_ connection: NWConnection) {
        connections.append(connection)
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self, let data, !data.isEmpty else { return }
            received += 1
            let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\n"
                + "Cache-Control: no-cache, no-store\r\nConnection: keep-alive\r\n\r\n"
                + ": ping\n\nevent: syncAvailable\ndata: {\"type\":\"syncAvailable\",\"revision\":7}\n\n"
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in })
        }
    }
}

final class SyncEventsTLSTests: XCTestCase {
    private func events(pin: String, port: Int, until last: SyncEvent) async -> [SyncEvent] {
        // Ending the task ends the stream, which stops its producer.
        let reader = Task { () -> [SyncEvent] in
            var seen: [SyncEvent] = []
            for await event in SyncEvents().stream(host: "127.0.0.1", port: port, pin: pin, token: "token") {
                seen.append(event)
                if event == last { break }
            }
            return seen
        }
        let limit = Task {
            try? await Task.sleep(for: .seconds(10))
            reader.cancel()
        }
        defer { limit.cancel() }
        return await reader.value
    }

    func testReceivesLiveNoticesFromSelfSignedServer() async throws {
        let server = try SelfSignedEventServer()
        defer { server.stop() }
        let port = try await server.start()
        let seen = await events(pin: server.pin, port: port, until: .syncAvailable(revision: 7))
        XCTAssertEqual(seen, [.connected(true), .syncAvailable(revision: 7)])
    }

    func testAnotherCertificateIsRejectedBeforeSendingTheToken() async throws {
        let server = try SelfSignedEventServer()
        defer { server.stop() }
        let port = try await server.start()
        let other = SpkiPin.compute(spkiDer: Data([1]))
        let seen = await events(pin: other, port: port, until: .pinMismatch)
        XCTAssertEqual(seen, [.connected(false), .pinMismatch])
        XCTAssertEqual(server.requestCount, 0)
    }
}

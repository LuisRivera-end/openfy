import CryptoKit
import Foundation

/// Parsing never makes a connection. Both the scanner and onOpenURL present the result for confirmation.
struct PairURL: Equatable, Sendable {
    let payload: PairingPayload
    let kind: SyncPeerKind
    let expiresAt: Date

    static func isPrivate(_ ip: String) -> Bool {
        guard LanSyncValidation.isValidIPv4(ip) else { return false }
        let parts = ip.split(separator: ".")
        guard let second = Int(parts[1]) else { return false }
        return parts[0] == "10" || (parts[0] == "172" && (16...31).contains(second))
            || (parts[0] == "192" && second == 168)
    }

    static func parse(_ url: URL, now: Date = Date()) -> Self? {
        guard url.absoluteString.utf8.count <= LinkLimits.headers,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "openfy", components.host?.lowercased() == "pair",
              components.path.isEmpty, components.user == nil, components.password == nil,
              components.port == nil, components.fragment == nil,
              let items = components.queryItems, items.count == 1, let item = items.first,
              item.name == "d", let value = item.value, !value.isEmpty,
              value.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0)
                  || (48...57).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        let padded = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            + String(repeating: "=", count: (4 - value.utf8.count % 4) % 4)
        guard let data = Data(base64Encoded: padded), data.base64EncodedString() == padded else { return nil }
        return decode(data, kind: .mac, now: now)
    }

    static func scan(_ text: String, now: Date = Date()) -> Self? {
        guard text.utf8.count <= LinkLimits.headers else { return nil }
        if let url = URL(string: text), url.scheme != nil { return parse(url, now: now) }
        return decode(Data(text.utf8), kind: .pc, now: now)
    }

    private struct Header: Decodable {
        let v: Int
        let port: Int
        let expiresAt: Int64?
        let expiresAtMs: Int64?
        let os: String?
    }

    private static func decode(_ data: Data, kind: SyncPeerKind, now: Date) -> Self? {
        guard let header = try? JSONDecoder().decode(Header.self, from: data), header.v == 1,
              LanSyncValidation.isValidPort(header.port),
              let text = String(data: data, encoding: .utf8), let payload = PairingPayload.parse(text),
              payload.name.utf16.count <= 100, payload.ips.allSatisfy(isPrivate) else { return nil }
        // Legacy v1 JSON has no expiry. Its one-use code is also checked by the server.
        let end = (header.expiresAtMs ?? header.expiresAt).map { Date(timeIntervalSince1970: Double($0) / 1000) }
            ?? now.addingTimeInterval(300)
        guard end > now else { return nil }
        return Self(payload: payload, kind: header.os == "mac" ? .mac : kind,
                    expiresAt: min(end, now.addingTimeInterval(300)))
    }

    @MainActor @discardableResult
    static func open(_ url: URL, with driver: PhoneLinkDriver) -> Bool {
        guard let invitation = parse(url) else { return false }
        driver.confirm(invitation)
        return true
    }
}

struct PhonePairing: Sendable {
    let service: DiscoveredPC
    let deviceId: String
    let requestId: UUID
    let pin: String
    let code: String
    let deadline: ContinuousClock.Instant

    private struct Confirmation: Codable { let requestId: UUID; let accepted: Bool }
    private struct Revealed: Decodable { let ok: Bool }

    static func begin(_ service: DiscoveredPC, name: String) async throws -> Self {
        guard service.kind == .mac, service.supportsLink, PairURL.isPrivate(service.host),
              LanSyncValidation.isValidPort(service.port), LanSyncValidation.isValidUuid(service.serviceId)
        else { throw LinkFailure.invalid }
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        let device = UUID().uuidString.lowercased()
        let nonce = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let start = LinkPairingGate.Start(deviceId: device, name: name, commit: LinkPairing.commitment(nonce))
        let (data, pin) = try await post(service, path: "start", value: start, pin: nil)
        let challenge = try JSONDecoder().decode(LinkPairingGate.Challenge.self, from: data)
        let code = try LinkPairing.code(nonceA: nonce, nonceB: challenge.nonceB, pin: pin, deviceId: device)
        let reveal = LinkPairingGate.Reveal(requestId: challenge.requestId, nonceA: nonce)
        let (reply, _) = try await post(service, path: "reveal", value: reveal, pin: pin)
        guard try JSONDecoder().decode(Revealed.self, from: reply).ok else { throw LinkFailure.rejected }
        return Self(service: service, deviceId: device, requestId: challenge.requestId,
                    pin: pin, code: code, deadline: deadline)
    }

    func finish(_ accepted: Bool) async throws -> SyncPairResponse {
        guard ContinuousClock.now < deadline else { throw LinkFailure.rejected }
        let body = Confirmation(requestId: requestId, accepted: accepted)
        let (reply, _) = try await Self.post(service, path: "finish", value: body, pin: pin)
        guard accepted else { throw LinkFailure.rejected }
        return try JSONDecoder().decode(SyncPairResponse.self, from: reply)
    }

    private static func post<T: Encodable>(_ service: DiscoveredPC, path: String, value: T,
                                            pin: String?) async throws -> (Data, String) {
        try Task.checkCancellation()
        guard let url = URL(string: "https://\(service.host):\(service.port)/api/link/v1/pair/\(path)") else {
            throw LinkFailure.invalid
        }
        let timeout: TimeInterval = path == "finish" ? 60 : 15
        let client = PinnedSession(expectedPin: pin, requestTimeout: timeout, resourceTimeout: timeout)
        defer { client.invalidate() }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(value)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(String(request.httpBody?.count ?? 0), forHTTPHeaderField: "Content-Length")
        let (data, http) = try await client.read(request, limit: LinkLimits.headers)
        guard (200..<300).contains(http.statusCode), let observed = client.delegate.observedPin else {
            throw LinkFailure.rejected
        }
        return (data, observed)
    }
}

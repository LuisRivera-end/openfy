import Foundation
import CryptoKit

actor PairingService {
    struct Finish: Codable, Sendable {
        var requestId: UUID
        var accepted: Bool
    }

    private let store: any SyncHubStore
    private let notify: @Sendable (PairingState) async -> Void
    private var gate = LinkPairingGate()
    private var attempt: (id: UUID, name: String, deadline: Int64)?
    private var approved = false
    private var finishing: UUID?
    private var expiry: Task<Void, Never>?
    private var visible = false
    private var issuing = false
    private var codes: [(digest: Data, end: Int64)] = []
    private var attempts = 0
    private var window: Int64?
    private var identity: LinkIdentity?
    private var name = ""

    init(store: any SyncHubStore, notify: @escaping @Sendable (PairingState) async -> Void) {
        self.store = store
        self.notify = notify
    }

    var busy: Bool { attempt != nil || issuing }

    func configure(_ identity: LinkIdentity, name: String) {
        self.identity = identity
        self.name = name
    }

    func offer(ips: [String], port: Int, now: Int64 = LinkTime.uptime) throws -> LinkPairingOffer {
        visible = true
        guard let identity, !ips.isEmpty, ips.allSatisfy(BonjourAdvertiser.isPrivate),
              LanSyncValidation.isValidPort(port) else { throw LinkFailure.unavailable }
        let alphabet = Array(PairingCode.alphabet)
        let code = String((0..<PairingCode.length).compactMap { _ in alphabet.randomElement() })
        let payload = PairingPayload(v: 1, id: identity.serviceId, name: name, ips: ips, port: port,
                                     pin: identity.pin, code: code)
        guard let wire = LinkPairingOffer.make(from: payload, expiresAt: Date().addingTimeInterval(300),
                                              serviceName: "Openfy " + name) else { throw LinkFailure.invalid }
        codes.removeAll { $0.end <= now }
        if codes.count >= 10 { codes.removeFirst() }
        codes.append((Self.hash(code), now + 300_000))
        return .init(code: code, expiresAt: wire.expiresAt, iphoneURI: wire.iphoneURI,
                     androidJSON: wire.androidJSON, serviceName: wire.serviceName)
    }

    func hide() {
        visible = false
        codes.removeAll()
    }

    func cancel() {
        if let attempt { gate.cancel(requestId: attempt.id) }
        expiry?.cancel()
        expiry = nil
        attempt = nil
        finishing = nil
        approved = false
    }

    func stop() {
        hide()
        cancel()
        identity = nil
    }

    private static func bytes() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    static func hash(_ value: String) -> Data { Data(SHA256.hash(data: Data(value.utf8))) }

    func pair(_ request: SyncPairRequest, now: Int64 = LinkTime.uptime) async throws -> SyncPairResponse {
        guard request.code.utf16.count <= 40, UUID(uuidString: request.deviceId) != nil,
              SyncValidation.text(request.name, max: 100) else { throw LinkFailure.invalid }
        if window == nil || now - (window ?? now) > 60_000 { attempts = 0; window = now }
        guard attempts < 20 else { throw RouteError.tooMany }
        attempts += 1
        let normalized = PairingCode.normalize(request.code)
        let digest = Self.hash(normalized)
        guard visible, PairingCode.isValid(normalized),
              let index = codes.firstIndex(where: { $0.end > now && LinkPairing.equal($0.digest, digest) })
        else { throw RouteError.badCode }
        guard !busy else { throw LinkFailure.limit }
        let held = codes.remove(at: index)
        do { return try await issue(id: request.deviceId, deviceName: request.name) }
        catch {
            if visible, codes.count < 10 { codes.append(held) }
            if !visible { await notify(.failed(.rejected)) }
            throw error
        }
    }

    func start(_ body: LinkPairingGate.Start, now: Int64 = LinkTime.uptime) async throws -> LinkPairingGate.Challenge {
        guard (visible || identity != nil), !issuing else { throw LinkFailure.unavailable }
        let challenge = try gate.start(body, nonceB: Self.bytes(), nowMs: now)
        expiry?.cancel()
        approved = false
        finishing = nil
        attempt = (challenge.requestId, body.name, now + LinkPairing.lifetimeMs)
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(LinkPairing.lifetimeMs)) } catch { return }
            await self?.expire(challenge.requestId)
        }
        await notify(.waiting)
        return challenge
    }

    private func expire(_ id: UUID) async {
        guard attempt?.id == id else { return }
        cancel()
        await notify(.failed(.rejected))
    }

    func reveal(_ body: LinkPairingGate.Reveal, now: Int64 = LinkTime.uptime) async throws {
        guard let attempt, let identity, body.requestId == attempt.id else { throw LinkFailure.invalid }
        do {
            let code = try gate.reveal(body, pin: identity.pin, nowMs: now)
            await notify(.compare(code: code, name: attempt.name))
        } catch {
            if error as? LinkFailure == .rejected { await expire(body.requestId) }
            throw error
        }
    }

    func answer(_ accepted: Bool, now: Int64 = LinkTime.uptime) async {
        guard let attempt else { return }
        do {
            _ = try gate.answer(requestId: attempt.id, local: true, accepted: accepted, nowMs: now)
            approved = true
        } catch { await expire(attempt.id) }
    }

    func finish(_ body: Finish) async throws -> SyncPairResponse {
        guard let current = attempt, current.id == body.requestId, finishing == nil else { throw LinkFailure.rejected }
        if body.accepted == false {
            await answer(false)
            throw LinkFailure.rejected
        }
        finishing = current.id
        defer { if finishing == current.id { finishing = nil } }
        while !approved && attempt?.id == current.id && LinkTime.uptime < current.deadline {
            try await Task.sleep(for: .milliseconds(80))
        }
        try Task.checkCancellation()
        guard attempt?.id == current.id, approved,
              let request = try gate.answer(requestId: current.id, local: false, accepted: true, nowMs: LinkTime.uptime)
        else { throw LinkFailure.rejected }
        cancel()
        do { return try await issue(id: request.deviceId, deviceName: request.name) }
        catch { await notify(.failed(.rejected)); throw error }
    }

    private func issue(id: String, deviceName: String) async throws -> SyncPairResponse {
        guard let identity, !issuing, identity.serviceId.lowercased() != id.lowercased() else { throw LinkFailure.invalid }
        issuing = true
        let token = Self.bytes().base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        do {
            try await store.pair(deviceId: id, name: deviceName.trimmingCharacters(in: .whitespacesAndNewlines),
                                 tokenHash: Self.hash(token), now: LinkTime.now)
        } catch { issuing = false; throw error }
        issuing = false
        await notify(.done)
        return .init(token: token, deviceId: id, protocolVersion: 1, serviceId: identity.serviceId, name: name)
    }
}

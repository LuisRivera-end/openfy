import Foundation
import Security

// MARK: - Store Protocol & Link State

/// Storage abstraction implemented later over SQLite + Keychain.
protocol SyncStore: Sendable {
    func link() async -> SyncLink?
    func saveLink(_ link: SyncLink?) async
    func commitExchangeLink(
        expectedDeviceId: String,
        cursor: Int64,
        telemetryCursor: Int64,
        incomingPreferences: SyncPreferences?
    ) async -> SyncLink?
    func updateLinkEndpoint(
        expectedDeviceId: String,
        host: String?,
        port: Int?,
        name: String?
    ) async -> SyncLink?
    func pendingOperations(limit: Int) async -> [SyncOperation]
    func acknowledge(_ acks: [SyncAcknowledgement], sentOperations: [SyncOperation]) async
    func apply(_ changes: [SyncChange]) async
    func telemetryEnabled() async -> Bool
    func pendingSessions(limit: Int) async -> [ListeningSessionWire]
    func applyRemoteSessions(_ sessions: [ListeningSessionWire]) async
    // Optional hooks: declared here (not only in the extension) so a conformer's implementation
    // is called through `any SyncStore` instead of the extension's empty default.
    func acknowledgeSessions(_ accepted: [SyncTelemetryAccepted]) async
    func listeningDeviceId() async -> String?
    func purgeRemoteSessions() async
    func resetSentSessions() async
    func clearPendingOperations() async
    func resetAndSeedLibrary() async
    func savedAlbumsCursor() async -> Int64
    func pendingSavedAlbums(limit: Int) async -> [SavedAlbumWire]
    /// Returns whether another exchange is needed.
    func applySavedAlbums(_ exchange: SyncSavedAlbumsExchange) async -> Bool
}

extension SyncStore {
    func commitExchangeLink(
        expectedDeviceId: String,
        cursor: Int64,
        telemetryCursor: Int64,
        incomingPreferences: SyncPreferences?
    ) async -> SyncLink? {
        guard var current = await link(), current.deviceId == expectedDeviceId else {
            return nil
        }
        let mergedPrefs: SyncPreferences
        if let incomingPreferences {
            mergedPrefs = SyncPreferences.merge(stored: current.preferences, incoming: incomingPreferences)
        } else {
            mergedPrefs = current.preferences
        }
        current.cursor = mergedPrefs.syncLibrary ? (current.syncLibrary ? cursor : 0) : current.cursor
        current.telemetryCursor = (mergedPrefs.syncTelemetry && current.syncTelemetry == mergedPrefs.syncTelemetry) ? telemetryCursor : 0
        current.syncLibrary = mergedPrefs.syncLibrary
        current.syncTelemetry = mergedPrefs.syncTelemetry
        current.telemetryConfirmedAt = mergedPrefs.telemetryConfirmedAt
        current.preferencesUpdatedAt = mergedPrefs.preferencesUpdatedAt
        await saveLink(current)
        return current
    }

    func updateLinkEndpoint(
        expectedDeviceId: String,
        host: String?,
        port: Int?,
        name: String?
    ) async -> SyncLink? {
        guard var current = await link(), current.deviceId == expectedDeviceId else {
            return nil
        }
        if let host { current.host = host }
        if let port { current.port = port }
        if let name { current.name = name }
        await saveLink(current)
        return current
    }

    func acknowledgeSessions(_ accepted: [SyncTelemetryAccepted]) async {}
    func listeningDeviceId() async -> String? { nil }
    func purgeRemoteSessions() async {}
    func resetSentSessions() async {}
    func clearPendingOperations() async {}
    func resetAndSeedLibrary() async {}
    func savedAlbumsCursor() async -> Int64 { 0 }
    func pendingSavedAlbums(limit: Int) async -> [SavedAlbumWire] { [] }
    func applySavedAlbums(_ exchange: SyncSavedAlbumsExchange) async -> Bool { false }
}

/// Persisted state of the active LAN link with Openfy on Windows.
struct SyncLink: Codable, Equatable, Hashable, Sendable {
    var serviceId: String
    var pin: String
    var host: String
    var port: Int
    var name: String
    var deviceId: String
    var token: String
    var cursor: Int64
    var telemetryCursor: Int64
    var syncLibrary: Bool
    var syncTelemetry: Bool
    var telemetryConfirmedAt: Int64
    var preferencesUpdatedAt: Int64

    private enum CodingKeys: String, CodingKey {
        case serviceId
        case pin
        case host
        case port
        case name
        case deviceId
        // `token` is intentionally excluded so it is never serialized outside the Keychain.
        case cursor
        case telemetryCursor
        case syncLibrary
        case syncTelemetry
        case telemetryConfirmedAt
        case preferencesUpdatedAt
    }

    init(
        serviceId: String,
        pin: String,
        host: String,
        port: Int,
        name: String,
        deviceId: String,
        token: String,
        cursor: Int64 = 0,
        telemetryCursor: Int64 = 0,
        syncLibrary: Bool = true,
        syncTelemetry: Bool = false,
        telemetryConfirmedAt: Int64 = 0,
        preferencesUpdatedAt: Int64 = 0
    ) {
        self.serviceId = serviceId
        self.pin = pin
        self.host = host
        self.port = port
        self.name = name
        self.deviceId = deviceId
        self.token = token
        self.cursor = cursor
        self.telemetryCursor = telemetryCursor
        self.syncLibrary = syncLibrary
        self.syncTelemetry = syncTelemetry
        self.telemetryConfirmedAt = telemetryConfirmedAt
        self.preferencesUpdatedAt = preferencesUpdatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        serviceId = try container.decode(String.self, forKey: .serviceId)
        pin = try container.decode(String.self, forKey: .pin)
        host = try container.decode(String.self, forKey: .host)
        port = try container.decode(Int.self, forKey: .port)
        name = try container.decode(String.self, forKey: .name)
        deviceId = try container.decode(String.self, forKey: .deviceId)
        token = ""
        cursor = try container.decode(Int64.self, forKey: .cursor)
        telemetryCursor = try container.decode(Int64.self, forKey: .telemetryCursor)
        syncLibrary = try container.decode(Bool.self, forKey: .syncLibrary)
        syncTelemetry = try container.decode(Bool.self, forKey: .syncTelemetry)
        telemetryConfirmedAt = try container.decodeIfPresent(Int64.self, forKey: .telemetryConfirmedAt) ?? 0
        preferencesUpdatedAt = try container.decode(Int64.self, forKey: .preferencesUpdatedAt)
    }

    var preferences: SyncPreferences {
        SyncPreferences(
            syncLibrary: syncLibrary,
            syncTelemetry: syncTelemetry,
            telemetryConfirmedAt: telemetryConfirmedAt,
            preferencesUpdatedAt: preferencesUpdatedAt
        )
    }
}

struct SyncResult: Equatable, Sendable {
    let link: SyncLink
    let acknowledgedOperations: Int
    let appliedChanges: Int
    let acknowledgedSessions: Int
    let appliedRemoteSessions: Int
    let rounds: Int
}

// MARK: - Errors

enum SyncClientError: LocalizedError, Equatable, Sendable {
    case unreachable
    case codeInvalid
    case pinMismatch
    case qrInvalid
    case unauthorized
    case notLinked
    case conflict
    case serverError(statusCode: Int, message: String?)

    var errorDescription: String? {
        switch self {
        case .unreachable:
            return "No se pudo conectar con tu PC. Comprueba que estén en la misma red Wi-Fi."
        case .codeInvalid:
            return "El código no es válido o ya caducó."
        case .pinMismatch:
            return "La identidad del PC cambió; vuelve a vincularlo."
        case .qrInvalid:
            return "Ese código QR no es de Openfy."
        case .unauthorized:
            return "Vuelve a vincular el dispositivo desde Windows."
        case .notLinked:
            return "No hay ningún PC vinculado."
        case .conflict:
            return "Hay cambios pendientes que necesitan volver a sincronizarse."
        case .serverError:
            return "No se pudo conectar con tu PC. Comprueba que estén en la misma red Wi-Fi."
        }
    }
}

// MARK: - Sync Client

actor SyncClient {
    typealias SessionFactory = @Sendable (_ expectedPin: String?, _ requestTimeout: TimeInterval, _ resourceTimeout: TimeInterval) -> PinnedSession

    private let store: SyncStore
    private let deviceName: String
    private let sessionFactory: SessionFactory
    private var flights: [String: Task<SyncResult, Error>] = [:]
    private var replacing = Set<String>()
    private var localServiceId: String?

    func excludeLocalService(_ id: String) { localServiceId = id.lowercased() }

    init(store: SyncStore, deviceName: String) {
        self.init(store: store, deviceName: deviceName, sessionFactory: nil)
    }

    init(store: SyncStore, deviceName: String, sessionFactory: SessionFactory?) {
        self.store = store
        let trimmed = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.deviceName = String((trimmed.isEmpty ? "iPhone" : trimmed).prefix(100))
        self.sessionFactory = sessionFactory ?? { expectedPin, requestTimeout, resourceTimeout in
            PinnedSession(
                expectedPin: expectedPin,
                requestTimeout: requestTimeout,
                resourceTimeout: resourceTimeout
            )
        }
    }

    /// Validate the same JSON object passed to the legacy parser, including duplicate keys.
    nonisolated static func validatedPayload(_ text: String) -> PairingPayload? {
        guard text.utf8.count <= LinkLimits.headers,
              let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let version = object["v"] as? NSNumber, version.doubleValue == 1,
              let port = object["port"] as? NSNumber, (1.0...65535.0).contains(port.doubleValue),
              let canonical = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return PairingPayload.parse(String(decoding: canonical, as: UTF8.self))
    }

    /// Pairs from raw scanned QR JSON text.
    func pair(qrText: String) async throws -> SyncLink {
        guard let payload = Self.validatedPayload(qrText) else {
            throw SyncClientError.qrInvalid
        }
        return try await pair(payload: payload)
    }

    /// Pairs via parsed QR payload: pin is known beforehand, tries every advertised IPv4 address.
    func pair(payload: PairingPayload, kind: SyncPeerKind = .pc) async throws -> SyncLink {
        guard payload.v == SyncProtocol.version, LanSyncValidation.isValidUuid(payload.id),
              PairingCode.isValid(payload.code), LanSyncValidation.isValidSpkiPin(payload.pin),
              kind != .mac || payload.ips.allSatisfy(DiscoveredPC.privateIPv4),
              LanSyncValidation.isValidPort(payload.port),
              !payload.ips.isEmpty
        else {
            throw SyncClientError.qrInvalid
        }

        let deviceId = UUID().uuidString.lowercased()
        let requestBody = SyncPairRequest(
            code: payload.code,
            deviceId: deviceId,
            name: deviceName
        )

        let pinned = sessionFactory(payload.pin, 5, 15)
        defer { pinned.invalidate() }

        var sawPinMismatch = false
        var lastClientError: SyncClientError?
        var pairedHost: String?
        var pairResponse: SyncPairResponse?

        for ip in payload.ips {
            try Task.checkCancellation()
            guard LanSyncValidation.isValidIPv4(ip) else { continue }
            pinned.delegate.resetVerificationState()
            do {
                let response: SyncPairResponse = try await post(
                    pinned: pinned,
                    host: ip,
                    port: payload.port,
                    path: SyncProtocol.pairPath,
                    body: requestBody,
                    bearer: nil
                )
                pairedHost = ip
                pairResponse = response
                break
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as SyncClientError {
                if error == .codeInvalid { throw error }
                if error == .pinMismatch {
                    sawPinMismatch = true
                } else if error != .unreachable {
                    lastClientError = error
                }
            } catch {
                if pinned.delegate.didDetectPinMismatch { sawPinMismatch = true }
            }
        }

        guard let host = pairedHost, let response = pairResponse else {
            if let lastClientError {
                throw lastClientError
            }
            throw sawPinMismatch ? SyncClientError.pinMismatch : SyncClientError.unreachable
        }

        let serviceId: String
        if let serverId = response.serviceId, LanSyncValidation.isValidUuid(serverId) {
            serviceId = serverId
        } else {
            serviceId = payload.id
        }

        let pcName: String
        if let serverName = response.name?.trimmingCharacters(in: .whitespacesAndNewlines), !serverName.isEmpty {
            pcName = serverName
        } else {
            pcName = payload.name
        }

        return try await completePairing(
            kind: kind, response: response, expected: payload.id,
            deviceId: deviceId,
            serviceId: serviceId,
            pin: payload.pin,
            host: host,
            port: payload.port,
            name: pcName,
            token: response.token
        )
    }

    /// Pairs via Bonjour-discovered PC or manual IPv4 + port + code using Trust-On-First-Use (TOFU).
    func pair(host: String, port: Int, code: String) async throws -> SyncLink {
        try await pair(host: host, port: port, code: code, expectedServiceId: nil, expectedName: nil)
    }

    /// Pairs via Bonjour-discovered PC with known fallback serviceId and display name (TOFU).
    func pair(
        host: String,
        port: Int,
        code: String,
        expectedServiceId: String?,
        expectedName: String?,
        kind: SyncPeerKind = .pc
    ) async throws -> SyncLink {
        guard LanSyncValidation.isValidIPv4(host), LanSyncValidation.isValidPort(port),
              kind != .mac || DiscoveredPC.privateIPv4(host) else {
            throw SyncClientError.unreachable
        }
        let normalizedCode = PairingCode.normalize(code)
        guard PairingCode.isValid(normalizedCode) else {
            throw SyncClientError.codeInvalid
        }

        let deviceId = UUID().uuidString.lowercased()
        let requestBody = SyncPairRequest(
            code: normalizedCode,
            deviceId: deviceId,
            name: deviceName
        )

        let pinned = sessionFactory(nil, 10, 15)
        defer { pinned.invalidate() }

        let response: SyncPairResponse = try await post(
            pinned: pinned,
            host: host,
            port: port,
            path: SyncProtocol.pairPath,
            body: requestBody,
            bearer: nil
        )

        guard let observedPin = pinned.delegate.observedPin,
              LanSyncValidation.isValidSpkiPin(observedPin)
        else {
            throw SyncClientError.pinMismatch
        }

        let serviceId: String
        if let serverId = response.serviceId, LanSyncValidation.isValidUuid(serverId) {
            serviceId = serverId
        } else if let fallbackId = expectedServiceId, LanSyncValidation.isValidUuid(fallbackId) {
            serviceId = fallbackId
        } else {
            serviceId = ""
        }

        let pcName: String
        if let serverName = response.name?.trimmingCharacters(in: .whitespacesAndNewlines), !serverName.isEmpty {
            pcName = serverName
        } else {
            pcName = expectedName ?? ""
        }

        return try await completePairing(
            kind: kind, response: response, expected: expectedServiceId,
            deviceId: deviceId,
            serviceId: serviceId,
            pin: observedPin,
            host: host,
            port: port,
            name: pcName,
            token: response.token
        )
    }

    /// Pairs via manual `IPv4[:port]` address string + short code (TOFU).
    func pairManual(address: String, code: String) async throws -> SyncLink {
        guard let parsed = ManualSyncAddress.parse(address) else {
            throw SyncClientError.unreachable
        }
        return try await pair(host: parsed.host, port: parsed.port, code: code)
    }

    /// Updates the linked PC's IP/port from Bonjour discovery only if the new endpoint presents the saved pin.
    func updateEndpointIfPinned(_ discovered: DiscoveredPC) async -> Bool {
        guard let current = await store.links().first(where: { $0.serviceId.lowercased() == discovered.serviceId.lowercased() }),
              current.kind == discovered.kind, !Task.isCancelled,
              current.kind != .mac || DiscoveredPC.privateIPv4(discovered.host),
              !current.serviceId.isEmpty,
              current.serviceId.caseInsensitiveCompare(discovered.serviceId) == .orderedSame
        else {
            return false
        }

        let endpointChanged = current.host != discovered.host || current.port != discovered.port
        let nameChanged = !discovered.name.isEmpty && current.name != discovered.name

        var acceptEndpoint = false
        if endpointChanged || nameChanged {
            guard LanSyncValidation.isValidIPv4(discovered.host),
                  LanSyncValidation.isValidPort(discovered.port),
                  LanSyncValidation.isValidSpkiPin(current.pin)
            else {
                return false
            }
            acceptEndpoint = await verifyPinnedEndpoint(
                host: discovered.host,
                port: discovered.port,
                pin: current.pin
            )
        }

        guard !Task.isCancelled, acceptEndpoint else {
            return false
        }
        let updated = await store.updateLinkEndpoint(
            expectedDeviceId: current.deviceId,
            host: acceptEndpoint ? discovered.host : nil,
            port: acceptEndpoint ? discovered.port : nil,
            name: nameChanged ? discovered.name : nil, for: current.serviceId
        )
        return updated != nil
    }

    /// Loops `POST /api/sync/v1/exchange` while `hasMore` (or pending batches remain).
    func syncNow() async throws -> SyncResult {
        guard let current = await store.link() else { throw SyncClientError.notLinked }
        return try await syncNow(for: current.serviceId)
    }

    func syncNow(for service: String) async throws -> SyncResult {
        try Task.checkCancellation()
        guard !replacing.contains(service) else { throw SyncClientError.notLinked }
        if let flight = flights[service] { return try await flight.value }
        let flight = Task { [self] () throws -> SyncResult in
            defer { self.flights[service] = nil }
            return try await self.exchange(service)
        }
        flights[service] = flight
        return try await flight.value
    }

    func stopExchanges() async {
        let tasks = Array(flights.values)
        for task in tasks { task.cancel() }
        for task in tasks { _ = await task.result }
    }

    func cancelExchange(for service: String) async {
        let flight = flights[service]
        flight?.cancel()
        _ = await flight?.result
    }

    private func exchange(_ service: String) async throws -> SyncResult {
        guard var link = await store.link(service) else { throw SyncClientError.notLinked }
        guard LanSyncValidation.isValidIPv4(link.host), link.kind != .mac || DiscoveredPC.privateIPv4(link.host),
              LanSyncValidation.isValidPort(link.port),
              LanSyncValidation.isValidSpkiPin(link.pin)
        else {
            throw SyncClientError.unreachable
        }

        let linkDeviceId = link.deviceId
        let pinned = sessionFactory(link.pin, 15, 30)
        defer { pinned.invalidate() }

        var totalAckedOps = 0
        var totalAppliedChanges = 0
        var totalAckedSessions = 0
        var totalAppliedRemoteSessions = 0
        var rounds = 0
        var hasMore = false

        repeat {
            try Task.checkCancellation()
            guard !replacing.contains(service) else { throw CancellationError() }
            guard rounds < 4096 else { throw SyncClientError.conflict }
            rounds += 1

            let currentPrefs = link.preferences
            if !currentPrefs.syncLibrary {
                guard !Task.isCancelled else { break }
                await store.clearPendingOperations(for: service)
            }

            let pendingOps = currentPrefs.syncLibrary
                ? await store.pendingOperations(for: service, limit: SyncProtocol.maxOperationsPerExchange)
                : []
            let storeTelemetryOn = await store.telemetryEnabled(for: service)
            let sendTelemetry = currentPrefs.syncTelemetry && storeTelemetryOn
            let pendingSessions: [ListeningSessionWire] = sendTelemetry
                ? Array((await store.pendingSessions(limit: SyncProtocol.maxSessionsPerExchange, for: service)).prefix(SyncProtocol.maxSessionsPerExchange))
                : []
            let listeningDeviceId = await store.listeningDeviceId(for: service)
            let savedAlbums = currentPrefs.syncLibrary ? await store.pendingSavedAlbums(limit: SavedAlbums.batch, for: service) : nil
            let savedAlbumsCursor = currentPrefs.syncLibrary ? await store.savedAlbumsCursor(for: service) : nil

            try Task.checkCancellation()
            guard !replacing.contains(service) else { throw CancellationError() }

            let request = SyncExchangeRequest(
                deviceId: link.deviceId,
                cursor: link.cursor,
                operations: pendingOps,
                listeningDeviceId: listeningDeviceId,
                preferences: currentPrefs,
                telemetryCursor: link.telemetryCursor,
                sessions: sendTelemetry ? pendingSessions : nil,
                savedAlbums: savedAlbums,
                savedAlbumsCursor: savedAlbumsCursor
            )

            pinned.delegate.resetVerificationState()
            let response: SyncExchangeResponse = try await post(
                pinned: pinned,
                host: link.host,
                port: link.port,
                path: SyncProtocol.exchangePath,
                body: request,
                bearer: link.token
            )

            try Task.checkCancellation()
            guard !replacing.contains(service) else { throw CancellationError() }

            guard SyncValidation.timestamp.contains(response.preferences?.preferencesUpdatedAt ?? 0),
                  SyncValidation.timestamp.contains(response.preferences?.telemetryConfirmedAt ?? 0),
                  SyncValidation.safe.contains(response.cursor), SyncValidation.safe.contains(response.telemetry?.cursor ?? 0),
                  SyncValidation.safe.contains(response.savedAlbums?.cursor ?? 0),
                  !response.hasMore || response.cursor > request.cursor,
                  response.telemetry?.hasMore != true || (response.telemetry?.cursor ?? 0) > request.telemetryCursor,
                  response.savedAlbums?.hasMore != true || (response.savedAlbums?.cursor ?? 0) > (savedAlbumsCursor ?? 0)
            else { throw SyncClientError.conflict }
            guard response.acknowledgements.count <= pendingOps.count,
                  response.changes.allSatisfy({ SyncValidation.safe.contains($0.cursor) && SyncValidation.safe.contains($0.revision) }),
                  response.acknowledgements.allSatisfy({ ack in
                guard SyncValidation.safe.contains(ack.revision) else { return false }
                return pendingOps.contains { $0.operationId == ack.operationId && $0.entityId == ack.entityId }
            }), (response.telemetry?.accepted.count ?? 0) <= pendingSessions.count,
                response.telemetry?.accepted.allSatisfy({ ack in
                pendingSessions.contains { $0.id == ack.id && ack.sequence >= $0.sequence }
            }) != false else { throw SyncClientError.conflict }
            // Guard against the link being removed or replaced while the request was in flight.
            guard let latestLink = await store.link(service),
                  !Task.isCancelled,
                  latestLink.deviceId == linkDeviceId
            else {
                break
            }
            link = latestLink

            let prevPrefs = link.preferences
            let mergedPrefs: SyncPreferences
            if let serverPrefs = response.preferences {
                mergedPrefs = SyncPreferences.merge(stored: prevPrefs, incoming: serverPrefs)
            } else {
                mergedPrefs = prevPrefs
            }

            var nextTelemetryCursor = link.telemetryCursor
            var telemetryActivatedNow = false
            if prevPrefs.syncTelemetry && !mergedPrefs.syncTelemetry {
                guard !Task.isCancelled else { break }
                await store.purgeRemoteSessions(for: service)
                nextTelemetryCursor = 0
            } else if !prevPrefs.syncTelemetry && mergedPrefs.syncTelemetry {
                guard !Task.isCancelled else { break }
                await store.resetSentSessions(for: service)
                nextTelemetryCursor = 0
                telemetryActivatedNow = true
            }

            let libraryReenabled = !prevPrefs.syncLibrary && mergedPrefs.syncLibrary
            var nextCursor = link.cursor
            var moreSavedAlbums = false
            if !mergedPrefs.syncLibrary {
                guard !Task.isCancelled else { break }
                await store.clearPendingOperations(for: service)
            } else if libraryReenabled {
                guard !Task.isCancelled else { break }
                await store.resetAndSeedLibrary(for: service)
                nextCursor = 0
            } else {
                if !response.acknowledgements.isEmpty {
                    guard !Task.isCancelled else { break }
                    await store.acknowledge(response.acknowledgements, sent: pendingOps, for: service)
                    totalAckedOps += response.acknowledgements.count
                }
                if !response.changes.isEmpty {
                    guard !Task.isCancelled else { break }
                    await store.apply(response.changes, from: service)
                    totalAppliedChanges += response.changes.count
                }
                if let exchange = response.savedAlbums {
                    guard !Task.isCancelled else { break }
                    moreSavedAlbums = await store.applySavedAlbums(exchange, for: service)
                }
                nextCursor = response.cursor
            }

            var acceptedSessionCount = 0
            if mergedPrefs.syncTelemetry, let telemetry = response.telemetry {
                if !telemetry.accepted.isEmpty {
                    guard !Task.isCancelled else { break }
                    await store.acknowledgeSessions(telemetry.accepted, for: service)
                    acceptedSessionCount = telemetry.accepted.count
                    totalAckedSessions += acceptedSessionCount
                }
                if !telemetry.sessions.isEmpty {
                    guard !Task.isCancelled else { break }
                    await store.applyRemoteSessions(telemetry.sessions, for: service)
                    totalAppliedRemoteSessions += telemetry.sessions.count
                }
                nextTelemetryCursor = telemetry.cursor
            }

            guard !Task.isCancelled else { break }
            guard let committedLink = await store.commitExchangeLink(
                expectedDeviceId: linkDeviceId,
                cursor: nextCursor,
                telemetryCursor: nextTelemetryCursor,
                incomingPreferences: response.preferences, for: service
            ) else { throw SyncClientError.conflict }
            link = committedLink

            let committedPrefs = committedLink.preferences
            let libHasMore = response.hasMore
            let telHasMore = committedPrefs.syncTelemetry && (response.telemetry?.hasMore == true)
            let moreLibPending: Bool
            if committedPrefs.syncLibrary && !response.acknowledgements.isEmpty {
                moreLibPending = !(await store.pendingOperations(for: service, limit: SyncProtocol.maxOperationsPerExchange)).isEmpty
            } else {
                moreLibPending = false
            }
            let moreTelPending: Bool
            let telemetryOn = await store.telemetryEnabled(for: service)
            if committedPrefs.syncTelemetry && telemetryOn {
                let drainedFullBatch = pendingSessions.count >= SyncProtocol.maxSessionsPerExchange && acceptedSessionCount > 0
                if telemetryActivatedNow || drainedFullBatch {
                    moreTelPending = !(await store.pendingSessions(limit: 1, for: service)).isEmpty
                } else {
                    moreTelPending = false
                }
            } else {
                moreTelPending = false
            }

            hasMore = libHasMore || moreSavedAlbums || telHasMore || moreLibPending || moreTelPending || libraryReenabled
        } while hasMore

        return SyncResult(
            link: link,
            acknowledgedOperations: totalAckedOps,
            appliedChanges: totalAppliedChanges,
            acknowledgedSessions: totalAckedSessions,
            appliedRemoteSessions: totalAppliedRemoteSessions,
            rounds: rounds
        )
    }

    func unlink() async {
        if let link = await store.link() { await unlink(link.serviceId) }
    }

    func unlink(_ service: String) async {
        guard replacing.insert(service).inserted else { return }
        defer { replacing.remove(service) }
        await cancelExchange(for: service)
        if !(store is any LinkedSyncStore) { await store.purgeRemoteSessions(for: service) }
        await store.removeLink(service)
    }

    func saveMac(_ response: SyncPairResponse, deviceId: String, service: DiscoveredPC, pin: String) async throws -> SyncLink {
        try await completePairing(kind: .mac, response: response, expected: service.serviceId,
            deviceId: deviceId, serviceId: service.serviceId, pin: pin, host: service.host,
            port: service.port, name: response.name ?? service.name, token: response.token)
    }

    private func completePairing(
        kind: SyncPeerKind, response: SyncPairResponse, expected: String?,
        deviceId: String, serviceId: String, pin: String, host: String, port: Int, name: String, token: String
    ) async throws -> SyncLink {
        try Task.checkCancellation()
        guard response.protocolVersion == 1, response.deviceId == deviceId, name.utf16.count <= 100,
              kind != .mac || (DiscoveredPC.privateIPv4(host) && LanSyncValidation.isValidUuid(serviceId)),
              token.utf8.count == 43, token.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil,
              response.serviceId.map({ $0.lowercased() == serviceId.lowercased() }) ?? true,
              expected.map({ $0.lowercased() == serviceId.lowercased() }) ?? true,
              serviceId.lowercased() != localServiceId, LanSyncValidation.isValidSpkiPin(pin)
        else { throw SyncClientError.qrInvalid }
        #if os(macOS)
        guard kind == .pc else { throw SyncClientError.qrInvalid }
        #endif
        guard replacing.insert(serviceId).inserted else { throw SyncClientError.conflict }
        defer { replacing.remove(serviceId) }
        await cancelExchange(for: serviceId)
        try Task.checkCancellation()
        let link = SyncLink(
            serviceId: serviceId, kind: kind,
            pin: pin,
            host: host,
            port: port,
            name: name,
            deviceId: deviceId,
            token: token,
            cursor: 0,
            telemetryCursor: 0,
            syncLibrary: kind != .mac,
            syncTelemetry: false,
            telemetryConfirmedAt: 0,
            preferencesUpdatedAt: kind == .mac ? Int64(Date().timeIntervalSince1970 * 1000) : 0
        )
        await store.saveLink(link)
        guard await store.link(serviceId) == link else { throw SyncClientError.unreachable }
        return link
    }

    private func verifyPinnedEndpoint(host: String, port: Int, pin: String) async -> Bool {
        guard let url = URL(string: "https://\(host):\(port)/") else { return false }
        let pinned = sessionFactory(pin, 3, 3)
        defer { pinned.invalidate() }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        do {
            _ = try await pinned.read(request, limit: LinkLimits.headers)
            return pinned.delegate.observedPin == pin && !pinned.delegate.didDetectPinMismatch
        } catch {
            return false
        }
    }

    private func post<Req: Encodable, Res: Decodable>(
        pinned: PinnedSession,
        host: String,
        port: Int,
        path: String,
        body: Req,
        bearer: String?
    ) async throws -> Res {
        guard let url = URL(string: "https://\(host):\(port)\(path)") else {
            throw SyncClientError.unreachable
        }
        let encodedBody = try JSONEncoder().encode(body)
        let limit = path == SyncProtocol.pairPath ? LinkLimits.headers : LinkLimits.body
        guard encodedBody.count <= limit else { throw SyncClientError.serverError(statusCode: 413, message: nil) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = encodedBody
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(String(encodedBody.count), forHTTPHeaderField: "Content-Length")
        if let bearer {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await pinned.read(request, limit: path == SyncProtocol.pairPath ? limit : LinkLimits.answer)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if pinned.delegate.didDetectPinMismatch {
                throw SyncClientError.pinMismatch
            }
            throw SyncClientError.unreachable
        }

        guard let http = response as? HTTPURLResponse else {
            throw SyncClientError.unreachable
        }

        if !(200..<300).contains(http.statusCode) {
            let serverMessage = parseErrorMessage(from: data)
            switch http.statusCode {
            case 400:
                if path == SyncProtocol.pairPath {
                    throw SyncClientError.codeInvalid
                }
                throw SyncClientError.serverError(statusCode: 400, message: serverMessage)
            case 401:
                throw SyncClientError.unauthorized
            case 409:
                throw SyncClientError.conflict
            case 429:
                throw SyncClientError.serverError(
                    statusCode: 429,
                    message: serverMessage ?? "Demasiados intentos. Espera un minuto antes de volver a intentarlo."
                )
            default:
                throw SyncClientError.serverError(statusCode: http.statusCode, message: serverMessage)
            }
        }

        do {
            return try JSONDecoder().decode(Res.self, from: data)
        } catch {
            throw SyncClientError.serverError(statusCode: http.statusCode, message: nil)
        }
    }

    private func parseErrorMessage(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            return nil
        }
        if let message = object["message"] as? String, !message.isEmpty { return message }
        if let error = object["error"] as? String, !error.isEmpty { return error }
        return nil
    }
}

// MARK: - Keychain Token Store

/// Minimal abstraction for persisting the sync bearer token outside SQLite (Keychain in production, fake in tests).
protocol SyncTokenStore: Sendable {
    func save(_ token: String) throws
    func load() throws -> String?
    func delete() throws
}

enum KeychainTokenStoreError: Error, Equatable, Sendable {
    case unexpectedStatus(OSStatus)
    case invalidData
}

/// Persists the sync bearer token in the iOS Keychain under `app.openfy.ios.sync`.
struct KeychainTokenStore: SyncTokenStore, Sendable {
    static let defaultService = "app.openfy.ios.sync"
    static let defaultAccount = "sync-token"

    let service: String
    let account: String

    init(service: String = Self.defaultService, account: String = Self.defaultAccount) {
        self.service = service
        self.account = account
    }

    func save(_ token: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainTokenStoreError.unexpectedStatus(updateStatus)
        }
        var addQuery = query
        addQuery[kSecValueData as String] = Data(token.utf8)
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainTokenStoreError.unexpectedStatus(addStatus)
        }
    }

    func load() throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainTokenStoreError.unexpectedStatus(status)
        }
        guard let data = result as? Data, let token = String(data: data, encoding: .utf8) else {
            throw KeychainTokenStoreError.invalidData
        }
        return token
    }

    func delete() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainTokenStoreError.unexpectedStatus(status)
        }
    }
}

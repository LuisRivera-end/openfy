import Foundation
import NIOHTTP1
import NIOCore

struct RouteError: Error, Sendable, Equatable {
    let status: Int
    let message: String

    init(_ status: Int, _ message: String) { self.status = status; self.message = message }
    static let missing = Self(404, "Ruta no disponible.")
    static let length = Self(411, "Se requiere Content-Length.")
    static let oversized = Self(413, "El cuerpo excede el límite permitido.")
    static let invalid = Self(400, "Solicitud inválida.")
    static let unauthorized = Self(401, "El dispositivo no está vinculado o su acceso fue revocado.")
    static let bearer = Self(401, "Vincula este dispositivo desde Ajustes.")
    static let badCode = Self(400, "El código no es válido o ya caducó.")
    static let tooMany = Self(429, "Espera un minuto antes de volver a intentar vincular.")
    static let unavailable = Self(503, "El servidor de Openfy no está disponible.")
    static let range = Self(416, "Rango no válido.")
    static let disk = Self(507, "No hay espacio suficiente para recibir el archivo.")

    static func map(_ error: Error, pairing: Bool = false) -> Self {
        if let known = error as? Self { return known }
        if let hub = error as? SyncHubError {
            switch hub {
            case .invalidRequest: return .invalid
            case .unauthorized: return .unauthorized
            case .notFound: return .missing
            case .identity: return .init(409, "La identidad de escucha del dispositivo no coincide.")
            case .sequence: return .init(409, "La secuencia de sincronización no es válida.")
            case .repeatedOperation: return .init(409, "Una operación repetida contiene datos diferentes.")
            case .conflict: return .init(409, pairing ? "Genera una vinculación nueva para este dispositivo." : "La lista es local.")
            }
        }
        switch error {
        case LinkFailure.limit: return .tooMany
        case LinkFailure.rejected: return .init(403, "Vinculación rechazada.")
        case LinkFailure.invalid, is DecodingError: return .invalid
        default: return .unavailable
        }
    }
}

enum LinkRoute: Equatable, Sendable {
    case pair, exchange, events, start, reveal, finish, channel, head(String), get(String), put(String)

    init(method: String, path: String) throws {
        let file = "/api/link/v1/files/"
        switch (method, path) {
        case ("POST", SyncProtocol.pairPath): self = .pair
        case ("POST", SyncProtocol.exchangePath): self = .exchange
        case ("GET", SyncProtocol.eventsPath): self = .events
        case ("POST", "/api/link/v1/pair/start"): self = .start
        case ("POST", "/api/link/v1/pair/reveal"): self = .reveal
        case ("POST", "/api/link/v1/pair/finish"): self = .finish
        case ("GET", "/api/link/v1/channel"): self = .channel
        default:
            let hash = String(path.dropFirst(file.count))
            guard path.hasPrefix(file), LinkLimits.hash(hash) else { throw RouteError.missing }
            switch method {
            case "GET": self = .get(hash)
            case "HEAD": self = .head(hash)
            case "PUT": self = .put(hash)
            default: throw RouteError.missing
            }
        }
    }

    var pairing: Bool {
        switch self { case .pair, .start, .reveal, .finish: return true; default: return false }
    }

    func length(_ headers: HTTPHeaders) throws -> Int {
        guard headers["transfer-encoding"].isEmpty else { throw RouteError.length }
        let limit: Int
        switch self {
        case .put: limit = LinkLimits.chunk
        case .exchange: limit = LinkLimits.body
        case .events, .channel, .get, .head: limit = 0
        default: limit = LinkLimits.headers
        }
        let lengths = headers["content-length"]
        if limit == 0 && lengths.isEmpty { return 0 }
        guard lengths.count == 1, let value = lengths.first, !value.isEmpty,
              value.utf8.allSatisfy({ (48...57).contains($0) }) else { throw RouteError.length }
        guard let bytes = Int(value), bytes <= limit else { throw RouteError.oversized }
        return bytes
    }
}

struct SyncRoutes: Sendable {
    let store: any SyncHubStore
    let pairing: PairingService
    let files: LinkFileRoutes
    let events: LinkConnections
    let update: @Sendable () async -> Void
    let connected: @Sendable (LinkChannelServer) async -> Void
    let received: @Sendable (LinkChannelServer, LinkEnvelope, LinkSnapshot?) async -> Void
    let disconnected: @Sendable (LinkChannelServer) async -> Void

    func authenticate(_ headers: HTTPHeaders) async throws -> SyncDevice {
        let values = headers["authorization"]
        guard values.count == 1, let authorization = values.first, authorization.hasPrefix("Bearer "),
              authorization.utf8.count == 50 else { throw RouteError.bearer }
        let token = String(authorization.dropFirst(7))
        guard token.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
            (48...57).contains($0) || $0 == 45 || $0 == 95 }) else { throw RouteError.bearer }
        guard let device = try await store.device(tokenHash: PairingService.hash(token)) else { throw RouteError.unauthorized }
        return device
    }

    func json(_ route: LinkRoute, data: Data, device: SyncDevice?) async throws -> Data {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        switch route {
        case .pair:
            let request = try decoder.decode(SyncPairRequest.self, from: data)
            return try await encoder.encode(pairing.pair(request))
        case .start:
            let request = try decoder.decode(LinkPairingGate.Start.self, from: data)
            return try await encoder.encode(pairing.start(request))
        case .reveal:
            try await pairing.reveal(decoder.decode(LinkPairingGate.Reveal.self, from: data))
            return try encoder.encode(["ok": true])
        case .finish:
            let request = try decoder.decode(PairingService.Finish.self, from: data)
            return try await encoder.encode(pairing.finish(request))
        case .exchange:
            guard let device else { throw RouteError.unauthorized }
            let request = try decoder.decode(SyncExchangeRequest.self, from: data)
            guard UUID(uuidString: request.deviceId) != nil else { throw RouteError.invalid }
            guard device.id == request.deviceId else { throw RouteError.unauthorized }
            if request.sessionCount > 0 {
                guard let id = request.listeningDeviceId ?? device.listeningDeviceId else {
                    throw RouteError(400, "Falta listeningDeviceId para sincronizar sesiones.")
                }
                guard (request.sessions ?? []).allSatisfy({ $0.deviceId == id }),
                      request.invalidSessions.allSatisfy({ $0.deviceId == nil || $0.deviceId == id })
                else { throw RouteError(400, "Todas las sesiones deben corresponder al mismo dispositivo.") }
            }
            for op in request.operations {
                guard UUID(uuidString: op.operationId) != nil, op.sequence > 0,
                      SyncValidation.safe.contains(op.sequence), SyncValidation.safe.contains(op.baseRevision)
                else { throw RouteError.invalid }
                switch op.payload {
                case .favorite(let value):
                    guard SyncValidation.song(value.song) else { throw RouteError.invalid }
                    guard op.entityId == SongRecord.youtubeId(value.song.videoId) else {
                        throw RouteError(400, "La identidad de la canción no coincide.")
                    }
                case .playlist(let value):
                    guard UUID(uuidString: op.entityId) != nil, SyncValidation.text(value.name, max: 100),
                          value.trackIds.count <= 20_000, value.songs.count <= 20_000,
                          value.trackIds.allSatisfy({ !CollectionRules.portable([$0]).isEmpty }),
                          value.songs.allSatisfy(SyncValidation.song) else { throw RouteError.invalid }
                case .deletePlaylist:
                    guard UUID(uuidString: op.entityId) != nil else { throw RouteError.invalid }
                }
            }
            let result: SyncExchangeResponse
            do { result = try await store.exchange(request, from: device.id, now: LinkTime.now) }
            catch { await update(); throw error }
            await update()
            // Only writes originating here or in the incoming batch wake other clients. Never echo a poll.
            let newOperations = request.operations.contains { $0.sequence > device.lastSequence }
            if (result.preferences?.syncLibrary == true && (newOperations || request.albumCount > 0))
                || (result.preferences?.syncTelemetry == true && request.sessionCount > 0) {
                events.changed(except: device.id)
            }
            return try encoder.encode(result)
        default: throw RouteError.missing
        }
    }

    static func event(_ revision: UInt64) -> String {
        "event: syncAvailable\ndata: {\"type\":\"syncAvailable\",\"revision\":\(revision)}\n\n"
    }
}

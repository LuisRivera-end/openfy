import Foundation
import CryptoKit
import GRDB

enum SyncHubError: Error, Equatable {
    case invalidRequest, unauthorized, notFound, conflict, repeatedOperation, sequence, identity

    var statusCode: Int {
        switch self {
        case .invalidRequest: return 400
        case .unauthorized: return 401
        case .notFound: return 404
        default: return 409
        }
    }
}

struct SyncDevice: FetchableRecord, Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let createdAt: Int64
    let lastSeen: Int64
    let lastSequence: Int64
    let syncLibrary: Bool
    let syncTelemetry: Bool
    let telemetryConfirmedAt: Int64
    let preferencesUpdatedAt: Int64
    let telemetryCursor: Int64
    let listeningDeviceId: String?

    var preferences: SyncPreferences {
        .init(syncLibrary: syncLibrary, syncTelemetry: syncTelemetry, telemetryConfirmedAt: telemetryConfirmedAt,
              preferencesUpdatedAt: preferencesUpdatedAt)
    }
}

protocol SyncHubStore: Sendable {
    func exchange(_ request: SyncExchangeRequest, from deviceId: String, now: Int64) async throws -> SyncExchangeResponse
    func pair(deviceId: String, name: String, tokenHash: Data, now: Int64) async throws
    /// Both throw when the database does not answer: an empty result would unlink every device.
    func device(tokenHash: Data) async throws -> SyncDevice?
    func devices() async throws -> [SyncDevice]
    func update(_ id: String, syncLibrary: Bool?, syncTelemetry: Bool?) async throws
    func revoke(_ id: String) async
}

actor SQLiteSyncHubStore: SyncHubStore {
    private let database: LibraryDatabase
    private let root: URL

    init(database: LibraryDatabase, library: LibraryRepository) {
        self.database = database
        root = library.filesRoot
    }

    func pair(deviceId: String, name: String, tokenHash: Data, now: Int64) async throws {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: deviceId) != nil, tokenHash.count == 32, SyncValidation.text(clean, max: 100) else {
            throw SyncHubError.invalidRequest
        }
        try await database.writer.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO sync_devices(id,name,tokenHash,createdAt) VALUES(?,?,?,?)",
                           arguments: [deviceId,clean,tokenHash,now])
            guard db.changesCount == 1 else { throw SyncHubError.conflict }
        }
    }

    func device(tokenHash: Data) async throws -> SyncDevice? {
        guard tokenHash.count == 32 else { return nil }
        return try await database.writer.read { db -> SyncDevice? in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM sync_devices WHERE revoked=0 AND tokenHash=?",
                                             arguments: [tokenHash]) else { return nil }
            let stored: Data = row["tokenHash"]
            guard LinkPairing.equal(stored, tokenHash) else { return nil }
            return try SyncDevice(row: row)
        }
    }

    func devices() async throws -> [SyncDevice] {
        try await database.writer.read {
            try SyncDevice.fetchAll($0, sql: "SELECT * FROM sync_devices WHERE revoked=0 ORDER BY createdAt DESC")
        }
    }

    func revoke(_ id: String) async {
        try? await database.writer.write { db in
            try db.execute(sql: "UPDATE sync_devices SET revoked=1 WHERE id=?", arguments: [id])
            try LinkedPlaylist.forget(db, peer: id)
        }
    }

    private static func active(_ db: Database, id: String) throws -> SyncDevice {
        guard let device = try SyncDevice.fetchOne(db, sql: "SELECT * FROM sync_devices WHERE id=? AND revoked=0", arguments: [id])
        else { throw SyncHubError.unauthorized }
        return device
    }

    private static func preferences(_ db: Database, _ next: SyncPreferences, device: SyncDevice, listening: String?) throws {
        guard next != device.preferences else { return }
        let changed = next.syncTelemetry != device.syncTelemetry
        try db.execute(sql: """
            UPDATE sync_devices SET syncLibrary=?,syncTelemetry=?,telemetryConfirmedAt=?,preferencesUpdatedAt=?,
                telemetryCursor=CASE WHEN ? THEN 0 ELSE telemetryCursor END WHERE id=?
            """, arguments: [next.syncLibrary,next.syncTelemetry,next.telemetryConfirmedAt,next.preferencesUpdatedAt,changed,device.id])
        if changed, !next.syncTelemetry, let listening {
            try SyncHistory.purge(db, origin: "device:" + listening)
        }
    }

    func update(_ id: String, syncLibrary: Bool?, syncTelemetry: Bool?) async throws {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        try await database.writer.write { db in
            guard let device = try? Self.active(db, id: id) else { throw SyncHubError.notFound }
            var next = device.preferences
            if let syncLibrary { next.syncLibrary = syncLibrary }
            if let syncTelemetry {
                if next.syncTelemetry != syncTelemetry || next.telemetryConfirmedAt == 0 { next.telemetryConfirmedAt = now }
                next.syncTelemetry = syncTelemetry
            }
            if syncLibrary != nil || syncTelemetry != nil {
                next.preferencesUpdatedAt = max(now, next.preferencesUpdatedAt + 1)
            }
            try Self.preferences(db, next, device: device, listening: device.listeningDeviceId)
        }
    }

    private static func bind(_ db: Database, device: SyncDevice, requested: String?) throws -> String? {
        guard let id = requested else { return device.listeningDeviceId }
        guard UUID(uuidString: id) != nil else { throw SyncHubError.invalidRequest }
        if let prior = device.listeningDeviceId {
            guard id == prior else { throw SyncHubError.identity }
            return prior
        }
        let holders = try Row.fetchAll(db, sql: "SELECT createdAt,revoked FROM sync_devices WHERE listeningDeviceId=? AND id<>?",
                                       arguments: [id,device.id])
        guard !holders.contains(where: { !($0["revoked"] as Bool) && ($0["createdAt"] as Int64) >= device.createdAt })
        else { throw SyncHubError.invalidRequest }
        if holders.isEmpty {
            // A session known only through a PC link does not reserve the phone's identity.
            let occupied = try Int.fetchOne(db, sql: """
                SELECT 1 FROM listening_sessions s WHERE deviceId=? AND (remote=0 OR NOT EXISTS
                  (SELECT 1 FROM listening_sources o WHERE o.sessionId=s.id AND o.origin LIKE 'link:%')
                  OR EXISTS (SELECT 1 FROM listening_sources o WHERE o.sessionId=s.id AND o.origin LIKE 'device:%')) LIMIT 1
                """, arguments: [id])
            let own = try String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key='listeningDeviceId'")
            guard occupied == nil, own?.lowercased() != id.lowercased() else { throw SyncHubError.invalidRequest }
        }
        try db.execute(sql: "UPDATE sync_devices SET revoked=1,listeningDeviceId=NULL WHERE listeningDeviceId=? AND id<>?",
                       arguments: [id,device.id])
        try db.execute(sql: "UPDATE sync_devices SET listeningDeviceId=? WHERE id=?", arguments: [id,device.id])
        return id
    }

    private static func accept(_ db: Database, operation op: SyncOperation, device: SyncDevice, root: URL, now: Int64) throws -> SyncAcknowledgement {
        guard UUID(uuidString: op.operationId) != nil, op.sequence > 0, SyncValidation.safe.contains(op.sequence),
              SyncValidation.safe.contains(op.baseRevision), op.stamp?.valid != false else { throw SyncHubError.invalidRequest }
        let digest = Data(SHA256.hash(data: Data(try SyncJournal.encode(op).utf8)))
        if let row = try Row.fetchOne(db, sql: "SELECT * FROM sync_operations WHERE deviceId=? AND operationId=?",
                                      arguments: [device.id,op.operationId]) {
            guard (row["fingerprint"] as Data) == digest else { throw SyncHubError.repeatedOperation }
            return try JSONDecoder().decode(SyncAcknowledgement.self, from: Data((row["acknowledgement"] as String).utf8))
        }
        guard op.sequence > device.lastSequence else { throw SyncHubError.sequence }
        let ack = try SyncJournal.resolve(db, op: op, origin: "device:" + device.id, author: device.id, label: device.name, root: root, now: now)
        try db.execute(sql: "INSERT INTO sync_operations VALUES(?,?,?,?,?)",
                       arguments: [device.id,op.operationId,op.sequence,digest,try SyncJournal.encode(ack)])
        // A device repeats at most its last batch of 100.
        try db.execute(sql: "DELETE FROM sync_operations WHERE deviceId=? AND sequence<?", arguments: [device.id,op.sequence - 1000])
        try db.execute(sql: "UPDATE sync_devices SET lastSequence=?,lastSeen=? WHERE id=?", arguments: [op.sequence,now,device.id])
        return ack
    }

    func exchange(_ request: SyncExchangeRequest, from deviceId: String, now: Int64) async throws -> SyncExchangeResponse {
        guard request.deviceId == deviceId else { throw SyncHubError.unauthorized }
        guard request.operations.count <= 100, request.sessionCount <= 100, request.albumCount <= 50,
              SyncValidation.safe.contains(request.cursor), SyncValidation.safe.contains(request.telemetryCursor),
              SyncValidation.safe.contains(request.savedAlbumsCursor ?? 0),
              SyncValidation.timestamp.contains(request.preferences?.preferencesUpdatedAt ?? 0),
              SyncValidation.timestamp.contains(request.preferences?.telemetryConfirmedAt ?? 0) else { throw SyncHubError.invalidRequest }
        let root = self.root
        // As on Node, an invalid library batch must not roll back a privacy preference.
        try await database.writer.write { db in
            let device = try Self.active(db, id: deviceId)
            let listening = try Self.bind(db, device: device, requested: request.listeningDeviceId)
            if request.sessionCount > 0 {
                guard let listening, (request.sessions ?? []).allSatisfy({ $0.deviceId == listening }),
                      request.invalidSessions.allSatisfy({ $0.deviceId == nil || $0.deviceId == listening }) else {
                    throw SyncHubError.invalidRequest
                }
            }
            let prefs = request.preferences.map { SyncPreferences.merge(stored: device.preferences, incoming: $0) } ?? device.preferences
            try Self.preferences(db, prefs, device: device, listening: listening)
            try db.execute(sql: "UPDATE sync_devices SET lastSeen=? WHERE id=?", arguments: [now,deviceId])
        }
        return try await database.writer.write { db in
            let device = try Self.active(db, id: deviceId)
            var changes: [SyncChange] = [], acks: [SyncAcknowledgement] = []
            var more = false
            var albums: SyncSavedAlbumsExchange?
            if device.syncLibrary {
                for op in request.operations {
                    let live = try Self.active(db, id: deviceId)
                    acks.append(try Self.accept(db, operation: op, device: live, root: root, now: now))
                }
                let rows = try Row.fetchAll(db, sql: "SELECT * FROM sync_journal WHERE cursor>? ORDER BY cursor LIMIT 501",
                                            arguments: [request.cursor])
                let page = SyncJournal.page(rows.prefix(500))
                changes = try page.map(SyncJournal.change)
                more = rows.count > page.count
                if let cursor = request.savedAlbumsCursor {
                    albums = try Self.albums(db, request: request, cursor: cursor)
                }
            }
            let telemetry = try Self.telemetry(db, request: request, device: device, now: now)
            return SyncExchangeResponse(acknowledgements: acks, changes: changes, cursor: changes.last?.cursor ?? request.cursor,
                                        hasMore: more, preferences: device.preferences, telemetry: telemetry, savedAlbums: albums)
        }
    }

    private static func albums(_ db: Database, request: SyncExchangeRequest, cursor: Int64) throws -> SyncSavedAlbumsExchange {
        var accepted: [SyncSavedAlbumsExchange.Accepted] = []
        for incoming in request.savedAlbums ?? [] {
            if (1...300).contains(incoming.id.utf16.count), SyncValidation.timestamp.contains(incoming.updatedAt) {
                accepted.append(.init(id: incoming.id, updatedAt: incoming.updatedAt))
            }
            guard SyncValidation.album(incoming),
                  try SavedAlbums.accepts(stored: SavedAlbums.stored(db, id: incoming.id)?.updatedAt, incoming: incoming.updatedAt)
            else { continue }
            try incoming.record.save(db)
        }
        for invalid in request.invalidAlbums {
            if let ack = invalid.ack { accepted.insert(ack, at: min(accepted.count, invalid.index)) }
        }
        let rows = try Row.fetchAll(db, sql: """
            SELECT a.*,j.cursor FROM album_journal j JOIN saved_albums a ON a.id=j.albumId WHERE j.cursor>? ORDER BY j.cursor LIMIT 21
            """, arguments: [cursor])
        let page = rows.prefix(20)
        let outgoing = try page.map { SavedAlbumWire(try SavedAlbumRecord(row: $0)) }
        return .init(accepted: accepted, changes: outgoing, cursor: page.last?["cursor"] ?? cursor, hasMore: rows.count > 20)
    }

    private static func telemetry(_ db: Database, request: SyncExchangeRequest, device: SyncDevice, now: Int64) throws -> SyncTelemetryExchange {
        let cursor = request.telemetryCursor
        guard device.syncTelemetry else { return .init(accepted: [], sessions: [], cursor: cursor, hasMore: false) }
        let listening = device.listeningDeviceId
        var accepted = try SyncHistory.ingest(db, sessions: request.sessions ?? [], origin: "device:" + (listening ?? ""), now: now)
        for invalid in request.invalidSessions {
            if let ack = invalid.ack { accepted.insert(ack, at: min(accepted.count, invalid.index)) }
        }
        let rows = try Row.fetchAll(db, sql: """
            SELECT s.*,j.cursor FROM listening_journal j JOIN listening_sessions s ON s.id=j.sessionId
            WHERE j.cursor>? AND j.deviceId IS NOT ? ORDER BY j.cursor LIMIT 201
            """, arguments: [cursor,listening])
        let page = rows.prefix(200)
        var sessions: [ListeningSessionWire] = []
        let locals = Set(try String.fetchAll(db, sql: "SELECT id FROM playlists WHERE localOnly=1"))
        for row in page {
            guard var item = SyncHistory.toWireSession(try ListeningSessionRecord(row: row), localOnlyPlaylistIds: locals) else { continue }
            switch item.context {
            case .playlist(let id):
                if try Int.fetchOne(db, sql: "SELECT 1 FROM sync_entities WHERE kind='playlist' AND entityId=?", arguments: [id]) == nil {
                    item.context = nil
                }
            case .album(let id, _, _, _), .artist(let id, _, _, _):
                if !id.hasPrefix("youtube:") { item.context = nil }
            default: break
            }
            sessions.append(item)
        }
        let next: Int64 = page.last?["cursor"] ?? cursor
        try db.execute(sql: "UPDATE sync_devices SET telemetryCursor=? WHERE id=?", arguments: [next,device.id])
        return .init(accepted: accepted, sessions: sessions, cursor: next, hasMore: rows.count > 200)
    }
}

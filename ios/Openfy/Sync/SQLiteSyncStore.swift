import Foundation
import GRDB

/// Each public operation is serialized by the database writer. Never hold a selected link across a suspension.
actor SQLiteSyncStore: LinkedSyncStore {
    private let database: LibraryDatabase
    private let library: LibraryRepository
    private let tokens: SyncTokens
    private var checkedLegacyAccount = false
    private var failedBatches: Set<String> = []

    init(database: LibraryDatabase, library: LibraryRepository, tokenStore: (any SyncTokenStore)? = nil,
         tokenFactory: (@Sendable (String) -> any SyncTokenStore)? = nil) {
        self.database = database
        self.library = library
        self.tokens = SyncTokens(root: library.filesRoot, legacy: tokenStore, factory: tokenFactory)
    }

    private static func readLink(_ row: Row, token: String) -> SyncLink {
        var link = SyncLink(serviceId: row["serviceId"], pin: row["pin"], host: row["host"], port: row["port"],
                            name: row["name"], deviceId: row["deviceId"], token: token, cursor: row["cursor"],
                            telemetryCursor: row["telemetryCursor"], syncLibrary: row["syncLibrary"], syncTelemetry: row["syncTelemetry"],
                            telemetryConfirmedAt: row["telemetryConfirmedAt"], preferencesUpdatedAt: row["preferencesUpdatedAt"])
        link.kind = SyncPeerKind(rawValue: row["kind"]) ?? .pc
        return link
    }

    private func load(_ service: String?) async -> [SyncLink] {
        let tokens = self.tokens
        // Copy before deleting. After interruption either account suffices while legacyToken is set.
        let result = try? await database.writer.write { db -> [SyncLink] in
            let rows = try Row.fetchAll(db, sql: """
                SELECT * FROM sync_links WHERE ? IS NULL OR serviceId=? ORDER BY kind DESC,serviceId
                """, arguments: [service,service])
            var values: [SyncLink] = []
            for row in rows {
                let id: String = row["serviceId"]
                let account = tokens.account(id)
                let legacy: Int = row["legacyToken"]
                var token = try? account.load()
                if legacy == 1, let old = try tokens.oldAccount?.load() {
                    try account.save(old)
                    token = try account.load()
                    guard token == old else { throw KeychainTokenStoreError.invalidData }
                }
                guard let token, !token.isEmpty else { continue }
                if legacy == 1 {
                    try db.execute(sql: "UPDATE sync_links SET legacyToken=2 WHERE serviceId=?", arguments: [id])
                }
                values.append(Self.readLink(row, token: token))
            }
            return values
        }
        if result != nil && !checkedLegacyAccount {
            // Reinstall can leave an orphaned v1 key. Only clean it after the SQL commit and
            // once every legacy binding has been copied and verified, including on a scoped read.
            let cleaned = try? await database.writer.write { db -> Bool in
                guard try Int.fetchOne(db, sql: "SELECT 1 FROM sync_links WHERE legacyToken=1 LIMIT 1") == nil else { return false }
                try tokens.oldAccount?.delete()
                try db.execute(sql: "UPDATE sync_links SET legacyToken=0 WHERE legacyToken=2")
                return true
            }
            checkedLegacyAccount = cleaned == true
        }
        return result ?? []
    }

    func links() async -> [SyncLink] { await load(nil) }
    func link(_ serviceId: String) async -> SyncLink? { await load(serviceId).first }
    func link() async -> SyncLink? {
        let all = await links()
        return all.count == 1 ? all.first : nil
    }

    func saveLink(_ link: SyncLink) async {
        guard !link.token.isEmpty else { return }
        let tokens = self.tokens
        try? await database.writer.write { db in
            let service = link.serviceId
            let previous = try Row.fetchOne(db, sql: "SELECT * FROM sync_links WHERE serviceId=?", arguments: [service])
            if let previous, (previous["deviceId"] as String) != link.deviceId {
                try Self.remove(db, service)
            } else if let previous {
                try Self.transition(db, from: Self.readLink(previous, token: ""), to: link)
            }
            try SyncJournal.save(db, link, kind: link.kind)
            let account = tokens.account(service)
            if try account.load() != link.token { try account.save(link.token) }
        }
    }

    func saveLink(_ link: SyncLink?) async {
        if let link { await saveLink(link) }
        else if let current = await self.link() { await removeLink(current.serviceId) }
    }

    private static func remove(_ db: Database, _ service: String) throws {
        if let device = try String.fetchOne(db, sql: "SELECT deviceId FROM sync_links WHERE serviceId=?", arguments: [service]) {
            SyncLink.forgetKind(serviceId: service, deviceId: device)
        }
        try SyncHistory.purge(db, origin: "link:" + service)
        try SyncJournal.reset(db, service: service)
        try db.execute(sql: "DELETE FROM listening_sent WHERE serviceId=?", arguments: [service])
        try db.execute(sql: "DELETE FROM sync_links WHERE serviceId=?", arguments: [service])
    }

    func removeLink(_ serviceId: String) async {
        failedBatches.remove(serviceId)
        let tokens = self.tokens
        try? await database.writer.write { db in
            let legacy = try Bool.fetchOne(db, sql: "SELECT legacyToken FROM sync_links WHERE serviceId=?", arguments: [serviceId])
            try Self.remove(db, serviceId)
            try tokens.account(serviceId).delete()
            if legacy == true { try tokens.oldAccount?.delete() }
        }
    }

    private static func transition(_ db: Database, from old: SyncLink, to next: SyncLink) throws {
        if old.syncTelemetry != next.syncTelemetry {
            try db.execute(sql: "DELETE FROM listening_sent WHERE serviceId=?", arguments: [old.serviceId])
            if !next.syncTelemetry { try SyncHistory.purge(db, origin: "link:" + old.serviceId) }
        }
        if old.syncLibrary != next.syncLibrary { try SyncJournal.reset(db, service: old.serviceId) }
    }

    private func modify(_ service: String, expected: String? = nil,
                        change: @escaping @Sendable (inout SyncLink) -> Void) async -> SyncLink? {
        let tokens = self.tokens
        return try? await database.writer.write { db -> SyncLink? in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM sync_links WHERE serviceId=?", arguments: [service]),
                  expected == nil || (row["deviceId"] as String) == expected,
                  let token = try tokens.account(service).load() else { return nil }
            let prior = Self.readLink(row, token: token)
            var next = prior
            change(&next)
            try Self.transition(db, from: prior, to: next)
            try SyncJournal.save(db, next, kind: prior.kind)
            return next
        }
    }

    func commitExchangeLink(expectedDeviceId: String, cursor: Int64, telemetryCursor: Int64,
                            incomingPreferences: SyncPreferences?, for serviceId: String) async -> SyncLink? {
        guard failedBatches.remove(serviceId) == nil else { return nil }
        return await modify(serviceId, expected: expectedDeviceId) { current in
            let prefs = incomingPreferences.map { SyncPreferences.merge(stored: current.preferences, incoming: $0) } ?? current.preferences
            if prefs.syncLibrary { current.cursor = current.syncLibrary ? max(cursor,current.cursor) : 0 }
            let stale = current.telemetryCursor == 0 && (incomingPreferences?.preferencesUpdatedAt ?? Int64.max) < current.preferencesUpdatedAt
            current.telemetryCursor = prefs.syncTelemetry && current.syncTelemetry && !stale ? max(current.telemetryCursor,telemetryCursor) : 0
            current.syncLibrary = prefs.syncLibrary
            current.syncTelemetry = prefs.syncTelemetry
            current.telemetryConfirmedAt = prefs.telemetryConfirmedAt
            current.preferencesUpdatedAt = prefs.preferencesUpdatedAt
        }
    }

    func updateLinkEndpoint(expectedDeviceId: String, host: String?, port: Int?, name: String?, for serviceId: String) async -> SyncLink? {
        await modify(serviceId, expected: expectedDeviceId) { current in
            if let host { current.host = host }
            if let port { current.port = port }
            if let name { current.name = name }
        }
    }

    func telemetryEnabled(for serviceId: String) async -> Bool { await link(serviceId)?.syncTelemetry == true }

    @discardableResult
    func setTelemetryEnabled(_ enabled: Bool, for serviceId: String) async -> SyncLink? {
        await modify(serviceId) { current in
            current.preferencesUpdatedAt = SyncPreferences.nextTimestamp(now: Self.now, storedPreferencesUpdatedAt: current.preferencesUpdatedAt)
            current.telemetryConfirmedAt = current.preferencesUpdatedAt
            if enabled != current.syncTelemetry { current.telemetryCursor = 0 }
            current.syncTelemetry = enabled
        }
    }

    @discardableResult
    func setLibrarySyncEnabled(_ enabled: Bool, for serviceId: String) async -> SyncLink? {
        await modify(serviceId) { current in
            current.preferencesUpdatedAt = SyncPreferences.nextTimestamp(now: Self.now, storedPreferencesUpdatedAt: current.preferencesUpdatedAt)
            if enabled && !current.syncLibrary { current.cursor = 0 }
            current.syncLibrary = enabled
        }
    }

    private static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    func pendingOperations(for serviceId: String, limit: Int) async -> [SyncOperation] {
        (try? await database.writer.write { try SyncJournal.pending($0, service: serviceId, limit: limit) }) ?? []
    }

    func acknowledge(_ acks: [SyncAcknowledgement], sent: [SyncOperation], for serviceId: String) async {
        try? await database.writer.write { try SyncJournal.acknowledge($0, service: serviceId, acks: acks, sent: sent) }
    }

    func apply(_ changes: [SyncChange], from serviceId: String) async {
        let root = library.filesRoot
        do {
            try await database.writer.write { db in
                guard try Bool.fetchOne(db, sql: "SELECT syncLibrary FROM sync_links WHERE serviceId=?", arguments: [serviceId]) == true else { return }
                try SyncJournal.apply(db, changes: changes, service: serviceId, root: root)
            }
        } catch { failedBatches.insert(serviceId) }
    }

    func clearPendingOperations(for serviceId: String) async {
        try? await database.writer.write { try SyncJournal.reset($0, service: serviceId) }
    }

    func resetAndSeedLibrary(for serviceId: String) async { await clearPendingOperations(for: serviceId) }

    func savedAlbumsCursor(for serviceId: String) async -> Int64 {
        (try? await database.writer.read {
            try Int64.fetchOne($0, sql: "SELECT savedAlbumsCursor FROM sync_links WHERE serviceId=?", arguments: [serviceId])
        }) ?? 0
    }

    private static func albums(_ db: Database, service: String, limit: Int) throws -> [SavedAlbumWire] {
        try SavedAlbumRecord.fetchAll(db, sql: """
            SELECT a.* FROM saved_albums a JOIN sync_links l ON l.serviceId=? AND l.syncLibrary=1
            LEFT JOIN album_sent s ON s.albumId=a.id AND s.serviceId=l.serviceId
            WHERE a.updatedAt>COALESCE(s.updatedAt,-1) ORDER BY a.updatedAt,a.id LIMIT ?
            """, arguments: [service,min(50,max(1,limit))]).map(SavedAlbumWire.init)
    }

    func pendingSavedAlbums(limit: Int, for serviceId: String) async -> [SavedAlbumWire] {
        (try? await database.writer.read { try Self.albums($0, service: serviceId, limit: limit) }) ?? []
    }

    func applySavedAlbums(_ exchange: SyncSavedAlbumsExchange, for serviceId: String) async -> Bool {
        (try? await database.writer.write { db -> Bool in
            try db.execute(sql: "UPDATE sync_links SET savedAlbumsCursor=MAX(savedAlbumsCursor,?) WHERE serviceId=? AND syncLibrary=1",
                           arguments: [exchange.cursor,serviceId])
            guard db.changesCount == 1 else { return false }
            for album in exchange.changes where SyncValidation.album(album) {
                if try SavedAlbums.accepts(stored: SavedAlbums.stored(db, id: album.id)?.updatedAt, incoming: album.updatedAt) {
                    try album.record.save(db)
                }
            }
            for ack in exchange.accepted + exchange.changes.map({ .init(id: $0.id, updatedAt: $0.updatedAt) }) {
                try db.execute(sql: """
                    INSERT OR REPLACE INTO album_sent SELECT ?,id,updatedAt FROM saved_albums WHERE id=? AND updatedAt=?
                    """, arguments: [serviceId,ack.id,ack.updatedAt])
            }
            if exchange.hasMore { return true }
            return try !exchange.accepted.isEmpty && !Self.albums(db, service: serviceId, limit: 1).isEmpty
        }) ?? false
    }

    func listeningDeviceId(for serviceId: String) async -> String? {
        try? await database.writer.write { db -> String? in
            guard try Int.fetchOne(db, sql: "SELECT 1 FROM sync_links WHERE serviceId=?", arguments: [serviceId]) != nil else { return nil }
            return try SyncHistory.ensureListeningDeviceId(db, key: "listeningDeviceId")
        }
    }

    func pendingSessions(limit: Int, for serviceId: String) async -> [ListeningSessionWire] {
        (try? await database.writer.read { db in
            let rows = try ListeningSessionRecord.fetchAll(db, sql: """
                SELECT s.* FROM listening_sessions s JOIN sync_links l ON l.serviceId=? AND l.syncTelemetry=1
                LEFT JOIN listening_sent a ON a.sessionId=s.id AND a.serviceId=l.serviceId
                WHERE s.remote=0 AND s.sequence>COALESCE(a.sequence,0)
                ORDER BY s.updatedAt,s.id LIMIT ?
                """, arguments: [serviceId,min(100,max(1,limit))])
            let local = Set(try String.fetchAll(db, sql: "SELECT id FROM playlists WHERE localOnly=1"))
            return rows.compactMap { SyncHistory.toWireSession($0, localOnlyPlaylistIds: local) }
        }) ?? []
    }

    func acknowledgeSessions(_ accepted: [SyncTelemetryAccepted], for serviceId: String) async {
        try? await database.writer.write { db in
            for ack in accepted where ack.sequence > 0 {
                try db.execute(sql: """
                    INSERT INTO listening_sent SELECT l.serviceId,s.id,? FROM listening_sessions s
                    JOIN sync_links l ON l.serviceId=? AND l.syncTelemetry=1 WHERE s.id=? AND s.remote=0 AND s.sequence>=?
                    ON CONFLICT(serviceId,sessionId) DO UPDATE SET sequence=MAX(sequence,excluded.sequence)
                    """, arguments: [ack.sequence,serviceId,ack.id,ack.sequence])
            }
        }
    }

    func applyRemoteSessions(_ sessions: [ListeningSessionWire], for serviceId: String) async {
        do {
            try await database.writer.write { db in
                guard try Bool.fetchOne(db, sql: "SELECT syncTelemetry FROM sync_links WHERE serviceId=?", arguments: [serviceId]) == true else { return }
                try SyncHistory.ingest(db, sessions: sessions, origin: "link:" + serviceId, now: Self.now)
            }
        } catch { failedBatches.insert(serviceId) }
    }

    func purgeRemoteSessions(for serviceId: String) async {
        try? await database.writer.write { try SyncHistory.purge($0, origin: "link:" + serviceId) }
    }

    func resetSentSessions(for serviceId: String) async {
        try? await database.writer.write { db in
            try db.execute(sql: "DELETE FROM listening_sent WHERE serviceId=?", arguments: [serviceId])
        }
    }

    // v1 client entry points. Never choose between two active pairings for an unscoped mutation.
    private func single() async -> String? {
        let all = await links()
        return all.count == 1 ? all.first?.serviceId : nil
    }

    func commitExchangeLink(expectedDeviceId: String, cursor: Int64, telemetryCursor: Int64,
                            incomingPreferences: SyncPreferences?) async -> SyncLink? {
        guard let id = await single() else { return nil }
        return await commitExchangeLink(expectedDeviceId: expectedDeviceId, cursor: cursor, telemetryCursor: telemetryCursor,
                                        incomingPreferences: incomingPreferences, for: id)
    }
    func updateLinkEndpoint(expectedDeviceId: String, host: String?, port: Int?, name: String?) async -> SyncLink? {
        guard let id = await single() else { return nil }
        return await updateLinkEndpoint(expectedDeviceId: expectedDeviceId, host: host, port: port, name: name, for: id)
    }
    func pendingOperations(limit: Int) async -> [SyncOperation] {
        let all = await links()
        guard all.count <= 1 else { return [] }
        guard let id = all.first?.serviceId else { return (try? library.pendingOperations(limit: limit)) ?? [] }
        return await pendingOperations(for: id, limit: limit)
    }
    func acknowledge(_ acks: [SyncAcknowledgement], sentOperations: [SyncOperation]) async {
        if let id = await single() { await acknowledge(acks, sent: sentOperations, for: id) }
    }
    func apply(_ changes: [SyncChange]) async {
        if let id = await single() { await apply(changes, from: id) }
    }
    func telemetryEnabled() async -> Bool { await link()?.syncTelemetry == true }
    func setTelemetryEnabled(_ enabled: Bool) async -> SyncLink? {
        guard let id = await single() else { return nil }
        return await setTelemetryEnabled(enabled, for: id)
    }
    func setLibrarySyncEnabled(_ enabled: Bool) async -> SyncLink? {
        guard let id = await single() else { return nil }
        return await setLibrarySyncEnabled(enabled, for: id)
    }
    func pendingSessions(limit: Int) async -> [ListeningSessionWire] {
        guard let id = await single() else { return [] }
        return await pendingSessions(limit: limit, for: id)
    }
    func applyRemoteSessions(_ sessions: [ListeningSessionWire]) async {
        if let id = await single() { await applyRemoteSessions(sessions, for: id) }
    }
    func acknowledgeSessions(_ accepted: [SyncTelemetryAccepted]) async {
        if let id = await single() { await acknowledgeSessions(accepted, for: id) }
    }
    func listeningDeviceId() async -> String? {
        guard let id = await single() else { return nil }
        return await listeningDeviceId(for: id)
    }
    func purgeRemoteSessions() async {
        if let id = await single() { await purgeRemoteSessions(for: id) }
    }
    func resetSentSessions() async {
        if let id = await single() { await resetSentSessions(for: id) }
    }
    func clearPendingOperations() async {
        if let id = await single() { await clearPendingOperations(for: id) }
    }
    func resetAndSeedLibrary() async {
        if let id = await single() { await resetAndSeedLibrary(for: id) }
    }
    func savedAlbumsCursor() async -> Int64 {
        guard let id = await single() else { return 0 }
        return await savedAlbumsCursor(for: id)
    }
    func pendingSavedAlbums(limit: Int) async -> [SavedAlbumWire] {
        guard let id = await single() else { return [] }
        return await pendingSavedAlbums(limit: limit, for: id)
    }
    func applySavedAlbums(_ exchange: SyncSavedAlbumsExchange) async -> Bool {
        guard let id = await single() else { return false }
        return await applySavedAlbums(exchange, for: id)
    }
}

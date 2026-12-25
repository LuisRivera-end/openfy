import Foundation
import GRDB

/// SQLite + Keychain implementation of `SyncStore`.
///
/// Link metadata lives in `sync_meta` (`sync:link`) **without** the bearer token;
/// the token is stored exclusively in `SyncTokenStore` (`KeychainTokenStore` in production).
actor SQLiteSyncStore: SyncStore {
    static let linkMetaKey = "sync:link"
    static let listeningDeviceIdKey = "listeningDeviceId"

    private let database: LibraryDatabase
    private let library: LibraryRepository
    private let tokenStore: any SyncTokenStore

    init(
        database: LibraryDatabase,
        library: LibraryRepository,
        tokenStore: any SyncTokenStore = KeychainTokenStore()
    ) {
        self.database = database
        self.library = library
        self.tokenStore = tokenStore

        // Clean up an orphaned Keychain token left over after app reinstall when sync_meta has no link.
        let hasLinkMeta = (try? database.writer.read { db in
            try String.fetchOne(
                db,
                sql: "SELECT value FROM sync_meta WHERE key = ?",
                arguments: [Self.linkMetaKey]
            )
        }) != nil
        if !hasLinkMeta {
            try? tokenStore.delete()
        }
    }

    // MARK: - Link & Preferences

    func link() async -> SyncLink? {
        let rawJson: String? = try? await database.writer.read { db in
            try String.fetchOne(
                db,
                sql: "SELECT value FROM sync_meta WHERE key = ?",
                arguments: [Self.linkMetaKey]
            )
        }
        guard let rawJson,
              let data = rawJson.data(using: .utf8),
              let stored = try? JSONDecoder().decode(StoredSyncLink.self, from: data),
              let token = try? tokenStore.load(),
              !token.isEmpty
        else {
            return nil
        }

        return stored.toSyncLink(token: token)
    }

    func saveLink(_ link: SyncLink?) async {
        guard let link else {
            try? tokenStore.delete()
            try? await database.writer.write { db in
                try db.execute(
                    sql: "DELETE FROM sync_meta WHERE key = ? OR key IN ('cursor', 'savedAlbumsCursor') OR key LIKE 'revision:%'",
                    arguments: [Self.linkMetaKey]
                )
            }
            return
        }

        let stored = StoredSyncLink(from: link)
        guard let data = try? JSONEncoder().encode(stored),
              let json = String(data: data, encoding: .utf8)
        else {
            return
        }

        try? await database.writer.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO sync_meta (key, value) VALUES (?, ?)",
                arguments: [Self.linkMetaKey, json]
            )
        }
        // Only write to Keychain when pairing or when the bearer token actually changed.
        if (try? tokenStore.load()) != link.token {
            try? tokenStore.save(link.token)
        }
    }

    /// Atomically updates cursors and merges preferences for an existing link matching `expectedDeviceId`.
    /// Returns `nil` without writing if the link was removed or replaced while the exchange was in flight.
    func commitExchangeLink(
        expectedDeviceId: String,
        cursor: Int64,
        telemetryCursor: Int64,
        incomingPreferences: SyncPreferences?
    ) async -> SyncLink? {
        let key = Self.linkMetaKey
        let updatedStored: StoredSyncLink? = try? await database.writer.write { db in
            guard let rawJson = try String.fetchOne(
                db,
                sql: "SELECT value FROM sync_meta WHERE key = ?",
                arguments: [key]
            ),
            let data = rawJson.data(using: .utf8),
            var stored = try? JSONDecoder().decode(StoredSyncLink.self, from: data),
            stored.deviceId == expectedDeviceId
            else {
                return nil
            }

            let mergedPrefs: SyncPreferences
            if let incomingPreferences {
                mergedPrefs = SyncPreferences.merge(stored: stored.preferences, incoming: incomingPreferences)
            } else {
                mergedPrefs = stored.preferences
            }

            let nextCursor: Int64
            if !mergedPrefs.syncLibrary {
                nextCursor = stored.cursor
            } else if !stored.syncLibrary {
                nextCursor = 0
            } else {
                nextCursor = cursor
            }

            let nextTelemetryCursor: Int64
            if !mergedPrefs.syncTelemetry || stored.syncTelemetry != mergedPrefs.syncTelemetry {
                nextTelemetryCursor = 0
            } else if stored.telemetryCursor == 0,
                      let incomingPreferences,
                      stored.preferencesUpdatedAt > incomingPreferences.preferencesUpdatedAt {
                // Local preference toggle reset telemetryCursor while this round was in flight.
                nextTelemetryCursor = 0
            } else {
                nextTelemetryCursor = telemetryCursor
            }

            stored.cursor = nextCursor
            stored.telemetryCursor = nextTelemetryCursor
            stored.syncLibrary = mergedPrefs.syncLibrary
            stored.syncTelemetry = mergedPrefs.syncTelemetry
            stored.telemetryConfirmedAt = mergedPrefs.telemetryConfirmedAt
            stored.preferencesUpdatedAt = mergedPrefs.preferencesUpdatedAt

            let encoded = try JSONEncoder().encode(stored)
            guard let json = String(data: encoded, encoding: .utf8) else { return nil }
            try db.execute(
                sql: "INSERT OR REPLACE INTO sync_meta (key, value) VALUES (?, ?)",
                arguments: [key, json]
            )
            return stored
        }

        guard let updatedStored,
              let token = try? tokenStore.load(),
              !token.isEmpty
        else {
            return nil
        }
        return updatedStored.toSyncLink(token: token)
    }

    /// Conditionally updates host/port/name for the active link matching `expectedDeviceId` without touching Keychain.
    func updateLinkEndpoint(
        expectedDeviceId: String,
        host: String?,
        port: Int?,
        name: String?
    ) async -> SyncLink? {
        let key = Self.linkMetaKey
        let updatedStored: StoredSyncLink? = try? await database.writer.write { db in
            guard let rawJson = try String.fetchOne(
                db,
                sql: "SELECT value FROM sync_meta WHERE key = ?",
                arguments: [key]
            ),
            let data = rawJson.data(using: .utf8),
            var stored = try? JSONDecoder().decode(StoredSyncLink.self, from: data),
            stored.deviceId == expectedDeviceId
            else {
                return nil
            }

            if let host { stored.host = host }
            if let port { stored.port = port }
            if let name { stored.name = name }

            let encoded = try JSONEncoder().encode(stored)
            guard let json = String(data: encoded, encoding: .utf8) else { return nil }
            try db.execute(
                sql: "INSERT OR REPLACE INTO sync_meta (key, value) VALUES (?, ?)",
                arguments: [key, json]
            )
            return stored
        }

        guard let updatedStored,
              let token = try? tokenStore.load(),
              !token.isEmpty
        else {
            return nil
        }
        return updatedStored.toSyncLink(token: token)
    }

    func telemetryEnabled() async -> Bool {
        guard let current = await link() else { return false }
        return current.syncTelemetry
    }

    /// Toggles optional listening telemetry sharing, updates preference timestamps atomically, and purges/resets sessions.
    @discardableResult
    func setTelemetryEnabled(_ enabled: Bool) async -> SyncLink? {
        await updatePreferences(syncLibrary: nil, syncTelemetry: enabled)
    }

    /// Toggles library synchronization, updates preference timestamps atomically, and clears or reseeds the outbox.
    @discardableResult
    func setLibrarySyncEnabled(_ enabled: Bool) async -> SyncLink? {
        await updatePreferences(syncLibrary: enabled, syncTelemetry: nil)
    }

    private func updatePreferences(syncLibrary: Bool?, syncTelemetry: Bool?) async -> SyncLink? {
        let key = Self.linkMetaKey
        let nowMs = Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
        let outcome: (previous: StoredSyncLink, updated: StoredSyncLink)? = try? await database.writer.write { db in
            guard let rawJson = try String.fetchOne(
                db,
                sql: "SELECT value FROM sync_meta WHERE key = ?",
                arguments: [key]
            ),
            let data = rawJson.data(using: .utf8),
            let previous = try? JSONDecoder().decode(StoredSyncLink.self, from: data)
            else {
                return nil
            }

            var updated = previous
            let nextTimestamp = SyncPreferences.nextTimestamp(
                now: nowMs,
                storedPreferencesUpdatedAt: previous.preferencesUpdatedAt
            )
            updated.preferencesUpdatedAt = nextTimestamp

            if let syncTelemetry {
                updated.syncTelemetry = syncTelemetry
                updated.telemetryConfirmedAt = nextTimestamp
                if previous.syncTelemetry != syncTelemetry {
                    updated.telemetryCursor = 0
                }
            }
            if let syncLibrary {
                updated.syncLibrary = syncLibrary
                if !previous.syncLibrary && syncLibrary {
                    updated.cursor = 0
                }
            }

            let encoded = try JSONEncoder().encode(updated)
            guard let json = String(data: encoded, encoding: .utf8) else { return nil }
            try db.execute(
                sql: "INSERT OR REPLACE INTO sync_meta (key, value) VALUES (?, ?)",
                arguments: [key, json]
            )
            return (previous, updated)
        }

        guard let outcome else { return nil }

        if let syncTelemetry {
            if outcome.previous.syncTelemetry && !syncTelemetry {
                await purgeRemoteSessions()
            } else if !outcome.previous.syncTelemetry && syncTelemetry {
                await resetSentSessions()
            }
        }
        if let syncLibrary, outcome.previous.syncLibrary != syncLibrary {
            if !syncLibrary {
                await clearPendingOperations()
            } else {
                await resetAndSeedLibrary()
            }
        }

        guard let token = try? tokenStore.load(), !token.isEmpty else {
            return nil
        }
        return outcome.updated.toSyncLink(token: token)
    }

    // MARK: - Library Operations & Changes

    func pendingOperations(limit: Int) async -> [SyncOperation] {
        (try? library.pendingOperations(limit: limit)) ?? []
    }

    func acknowledge(_ acks: [SyncAcknowledgement], sentOperations: [SyncOperation]) async {
        try? library.acknowledge(acks, sentOperations: sentOperations)
    }

    func apply(_ changes: [SyncChange]) async {
        try? library.applyRemote(changes)
    }

    func savedAlbumsCursor() async -> Int64 {
        library.savedAlbumsCursor()
    }

    func pendingSavedAlbums(limit: Int) async -> [SavedAlbumWire] {
        library.pendingSavedAlbums(limit: limit)
    }

    func applySavedAlbums(_ exchange: SyncSavedAlbumsExchange) async -> Bool {
        library.applySavedAlbums(exchange)
    }

    func clearPendingOperations() async {
        try? library.clearPendingOperations()
    }

    func resetAndSeedLibrary() async {
        try? library.resetAndSeedLibrary()
    }

    // MARK: - Listening Telemetry

    func listeningDeviceId() async -> String? {
        let key = Self.listeningDeviceIdKey
        return try? await database.writer.write { db -> String in
            try Self.ensureListeningDeviceId(db, key: key)
        }
    }

    func pendingSessions(limit: Int) async -> [ListeningSessionWire] {
        let safeLimit = max(1, limit)
        let fetched: (rows: [ListeningSessionRecord], localOnlyIds: Set<String>)? = try? await database.writer.read { db in
            let rows = try ListeningSessionRecord.fetchAll(
                db,
                sql: """
                SELECT * FROM listening_sessions
                WHERE remote = 0 AND sequence > syncedSequence
                ORDER BY updatedAt ASC, id ASC
                LIMIT ?
                """,
                arguments: [safeLimit]
            )
            let localIds = try String.fetchAll(
                db,
                sql: "SELECT id FROM playlists WHERE localOnly = 1"
            )
            return (rows, Set(localIds))
        }
        guard let fetched else { return [] }
        return fetched.rows.compactMap { row in
            Self.toWireSession(row, localOnlyPlaylistIds: fetched.localOnlyIds)
        }
    }

    func acknowledgeSessions(_ accepted: [SyncTelemetryAccepted]) async {
        guard !accepted.isEmpty else { return }
        try? await database.writer.write { db in
            for item in accepted where item.sequence >= 1 {
                try db.execute(
                    sql: """
                    UPDATE listening_sessions
                    SET syncedSequence = ?
                    WHERE id = ? AND remote = 0 AND syncedSequence < ? AND sequence >= ?
                    """,
                    arguments: [item.sequence, item.id, item.sequence, item.sequence]
                )
            }
        }
    }

    func applyRemoteSessions(_ sessions: [ListeningSessionWire]) async {
        guard !sessions.isEmpty else { return }
        let key = Self.listeningDeviceIdKey
        try? await database.writer.write { db in
            let ownDeviceId = try Self.ensureListeningDeviceId(db, key: key)
            var hashSongCache: [String: String?] = [:]

            func targetSongId(for trackKey: String) throws -> String {
                guard trackKey.hasPrefix("portable:") else { return trackKey }
                let hash = String(trackKey.dropFirst("portable:".count))
                if let cached = hashSongCache[hash] {
                    return cached ?? trackKey
                }
                let matched = try String.fetchOne(
                    db,
                    sql: "SELECT id FROM songs WHERE hash = ?",
                    arguments: [hash]
                )
                hashSongCache[hash] = matched
                return matched ?? trackKey
            }

            for session in sessions {
                guard UUID(uuidString: session.id) != nil,
                      UUID(uuidString: session.deviceId) != nil,
                      session.deviceId.caseInsensitiveCompare(ownDeviceId) != .orderedSame,
                      session.sequence >= 1,
                      session.updatedAt >= session.startedAt
                else {
                    continue
                }

                let previous = try ListeningSessionRecord.fetchOne(
                    db,
                    sql: "SELECT * FROM listening_sessions WHERE id = ?",
                    arguments: [session.id]
                )
                if let previous, !previous.remote { continue }
                if let previous, previous.sequence >= Int64(session.sequence) { continue }

                let sanitizedDays = session.days.filter { $0.value >= 0 }
                let priorDays = previous.map { Self.decodeDays($0.daysJson) } ?? [:]
                let priorPlayDay = previous?.qualifiedAt.map(Self.listeningDay(epochMs:))
                let playDay = session.qualifiedAt.map(Self.listeningDay(epochMs:))
                let targetId = try targetSongId(for: session.trackKey)

                var allDays = Set(priorDays.keys)
                allDays.formUnion(sanitizedDays.keys)
                if let priorPlayDay { allDays.insert(priorPlayDay) }
                if let playDay { allDays.insert(playDay) }

                for day in allDays {
                    let deltaMs = (sanitizedDays[day] ?? 0) - (priorDays[day] ?? 0)
                    let deltaPlays = (day == playDay ? 1 : 0) - (day == priorPlayDay ? 1 : 0)
                    if deltaMs == 0 && deltaPlays == 0 { continue }

                    let listeningKey = "\(day):\(targetId)"
                    let existing = try ListeningRecord.fetchOne(
                        db,
                        sql: "SELECT * FROM listening WHERE id = ?",
                        arguments: [listeningKey]
                    )
                    let current = existing ?? ListeningRecord(id: listeningKey, songId: targetId, day: day)
                    let nextMs = max(Int64(0), current.listenedMs + deltaMs)
                    let nextPlays = max(0, current.plays + deltaPlays)

                    if nextMs <= 0 && nextPlays <= 0 {
                        if existing != nil {
                            try db.execute(
                                sql: "DELETE FROM listening WHERE id = ?",
                                arguments: [listeningKey]
                            )
                        }
                    } else {
                        let updated = ListeningRecord(
                            id: listeningKey,
                            songId: targetId,
                            day: day,
                            listenedMs: nextMs,
                            plays: nextPlays,
                            lastPlayedAt: max(current.lastPlayedAt, session.updatedAt)
                        )
                        try updated.save(db)
                    }
                }

                guard let entryData = try? JSONEncoder().encode(session.entry),
                      let entryJson = String(data: entryData, encoding: .utf8)
                else {
                    continue
                }
                let sanitizedContext = Self.sanitizeContext(session.context, localOnlyPlaylistIds: [])
                let contextJson: String? = sanitizedContext.flatMap { ctx in
                    guard let data = try? JSONEncoder().encode(ctx) else { return nil }
                    return String(data: data, encoding: .utf8)
                }

                let row = ListeningSessionRecord(
                    id: session.id,
                    deviceId: session.deviceId,
                    sequence: Int64(session.sequence),
                    trackKey: session.trackKey,
                    entryJson: entryJson,
                    startedAt: session.startedAt,
                    updatedAt: session.updatedAt,
                    durationMs: ListeningSessionRecord.sanitizedDurationMs(session.durationMs),
                    listenedMs: session.listenedMs,
                    daysJson: Self.encodeDays(sanitizedDays),
                    qualifiedAt: session.qualifiedAt,
                    contextJson: contextJson,
                    synthetic: false,
                    remote: true,
                    syncedSequence: Int64(session.sequence)
                )
                try row.save(db)
            }
        }
    }

    func purgeRemoteSessions() async {
        try? await database.writer.write { db in
            let remotes = try ListeningSessionRecord.fetchAll(
                db,
                sql: "SELECT * FROM listening_sessions WHERE remote = 1"
            )
            guard !remotes.isEmpty else { return }

            var hashSongCache: [String: String?] = [:]
            func localSongId(forHash hash: String) throws -> String? {
                if let cached = hashSongCache[hash] {
                    return cached
                }
                let matched = try String.fetchOne(
                    db,
                    sql: "SELECT id FROM songs WHERE hash = ?",
                    arguments: [hash]
                )
                hashSongCache[hash] = matched
                return matched
            }

            let ownSessions = try ListeningSessionRecord.fetchAll(
                db,
                sql: "SELECT * FROM listening_sessions WHERE remote = 0"
            )
            var ownLastPlayed: [String: Int64] = [:]
            for own in ownSessions {
                let resolvedId: String
                if own.trackKey.hasPrefix("portable:") {
                    let hash = String(own.trackKey.dropFirst("portable:".count))
                    resolvedId = (try localSongId(forHash: hash)) ?? own.trackKey
                } else {
                    resolvedId = own.trackKey
                }
                let days = Self.decodeDays(own.daysJson)
                for day in days.keys {
                    let k = "\(day):\(resolvedId)"
                    ownLastPlayed[k] = max(ownLastPlayed[k] ?? 0, own.updatedAt)
                    if resolvedId != own.trackKey {
                        let rawKey = "\(day):\(own.trackKey)"
                        ownLastPlayed[rawKey] = max(ownLastPlayed[rawKey] ?? 0, own.updatedAt)
                    }
                }
            }

            for remote in remotes {
                let days = Self.decodeDays(remote.daysJson)
                let playDay = remote.qualifiedAt.map(Self.listeningDay(epochMs:))
                var candidates: [String] = []
                if remote.trackKey.hasPrefix("portable:") {
                    let hash = String(remote.trackKey.dropFirst("portable:".count))
                    if let matched = try localSongId(forHash: hash) {
                        candidates.append(matched)
                    }
                    if !candidates.contains(remote.trackKey) {
                        candidates.append(remote.trackKey)
                    }
                } else {
                    candidates.append(remote.trackKey)
                }

                var allDays = Set(days.keys)
                if let playDay { allDays.insert(playDay) }

                for day in allDays {
                    var remMs = days[day] ?? 0
                    var remPlays = (day == playDay) ? 1 : 0
                    if remMs == 0 && remPlays == 0 { continue }

                    for candidateId in candidates {
                        let listeningKey = "\(day):\(candidateId)"
                        guard let row = try ListeningRecord.fetchOne(
                            db,
                            sql: "SELECT * FROM listening WHERE id = ?",
                            arguments: [listeningKey]
                        ) else {
                            continue
                        }
                        let subMs = min(remMs, row.listenedMs)
                        let subPlays = min(remPlays, row.plays)
                        if subMs == 0 && subPlays == 0 { continue }

                        let nextMs = row.listenedMs - subMs
                        let nextPlays = row.plays - subPlays
                        remMs -= subMs
                        remPlays -= subPlays

                        if nextMs <= 0 && nextPlays <= 0 {
                            try db.execute(
                                sql: "DELETE FROM listening WHERE id = ?",
                                arguments: [listeningKey]
                            )
                        } else {
                            let ownUpdated = ownLastPlayed[listeningKey]
                                ?? ownLastPlayed["\(day):\(remote.trackKey)"]
                            let updated = ListeningRecord(
                                id: listeningKey,
                                songId: row.songId,
                                day: row.day,
                                listenedMs: nextMs,
                                plays: nextPlays,
                                lastPlayedAt: ownUpdated ?? row.lastPlayedAt
                            )
                            try updated.save(db)
                        }
                        if remMs == 0 && remPlays == 0 { break }
                    }
                }
            }

            try db.execute(sql: "DELETE FROM listening_sessions WHERE remote = 1")
        }
    }

    func resetSentSessions() async {
        try? await database.writer.write { db in
            try db.execute(sql: "UPDATE listening_sessions SET syncedSequence = 0 WHERE remote = 0")
        }
    }

    // MARK: - Private Helpers

    /// Persisted link shape stored in `sync_meta` — intentionally omits `token`.
    private struct StoredSyncLink: Codable, Sendable {
        var serviceId: String
        var pin: String
        var host: String
        var port: Int
        var name: String
        var deviceId: String
        var cursor: Int64
        var telemetryCursor: Int64
        var syncLibrary: Bool
        var syncTelemetry: Bool
        var telemetryConfirmedAt: Int64
        var preferencesUpdatedAt: Int64

        init(from link: SyncLink) {
            self.serviceId = link.serviceId
            self.pin = link.pin
            self.host = link.host
            self.port = link.port
            self.name = link.name
            self.deviceId = link.deviceId
            self.cursor = link.cursor
            self.telemetryCursor = link.telemetryCursor
            self.syncLibrary = link.syncLibrary
            self.syncTelemetry = link.syncTelemetry
            self.telemetryConfirmedAt = link.telemetryConfirmedAt
            self.preferencesUpdatedAt = link.preferencesUpdatedAt
        }

        var preferences: SyncPreferences {
            SyncPreferences(
                syncLibrary: syncLibrary,
                syncTelemetry: syncTelemetry,
                telemetryConfirmedAt: telemetryConfirmedAt,
                preferencesUpdatedAt: preferencesUpdatedAt
            )
        }

        func toSyncLink(token: String) -> SyncLink {
            SyncLink(
                serviceId: serviceId,
                pin: pin,
                host: host,
                port: port,
                name: name,
                deviceId: deviceId,
                token: token,
                cursor: cursor,
                telemetryCursor: telemetryCursor,
                syncLibrary: syncLibrary,
                syncTelemetry: syncTelemetry,
                telemetryConfirmedAt: telemetryConfirmedAt,
                preferencesUpdatedAt: preferencesUpdatedAt
            )
        }
    }

    private static func ensureListeningDeviceId(_ db: Database, key: String) throws -> String {
        if let existing = try String.fetchOne(
            db,
            sql: "SELECT value FROM sync_meta WHERE key = ?",
            arguments: [key]
        ), UUID(uuidString: existing) != nil {
            return existing
        }
        let created = UUID().uuidString.lowercased()
        try db.execute(
            sql: "INSERT OR REPLACE INTO sync_meta (key, value) VALUES (?, ?)",
            arguments: [key, created]
        )
        return created
    }

    private static func listeningDay(epochMs: Int64) -> String {
        ListeningClock.dayString(for: Date(timeIntervalSince1970: Double(epochMs) / 1000.0))
    }

    private static func decodeDays(_ json: String) -> [String: Int64] {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: Int64].self, from: data)
        else {
            return [:]
        }
        return decoded.filter { $0.value >= 0 }
    }

    private static func encodeDays(_ days: [String: Int64]) -> String {
        let cleaned = days.mapValues { max(Int64(0), $0) }
        guard let data = try? JSONEncoder().encode(cleaned),
              let json = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return json
    }

    private static func sanitizeContext(
        _ context: ListeningContextWire?,
        localOnlyPlaylistIds: Set<String>
    ) -> ListeningContextWire? {
        guard let context else { return nil }
        switch context {
        case .song, .favorites:
            return context
        case .playlist(let id):
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !trimmed.hasPrefix("local:"),
                  !localOnlyPlaylistIds.contains(trimmed)
            else {
                return nil
            }
            return .playlist(id: String(trimmed.prefix(512)))
        case .album(let id, let title, let subtitle, let artwork):
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("local:") else { return nil }
            let safeArtwork = artwork.flatMap { $0.hasPrefix("https://") && $0.count <= 2048 ? $0 : nil }
            return .album(
                id: String(trimmed.prefix(512)),
                title: String(title.prefix(500)),
                subtitle: String(subtitle.prefix(500)),
                artwork: safeArtwork
            )
        case .artist(let id, let title, let subtitle, let artwork):
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("local:") else { return nil }
            let safeArtwork = artwork.flatMap { $0.hasPrefix("https://") && $0.count <= 2048 ? $0 : nil }
            return .artist(
                id: String(trimmed.prefix(512)),
                title: String(title.prefix(500)),
                subtitle: String(subtitle.prefix(500)),
                artwork: safeArtwork
            )
        }
    }

    private static func toWireSession(
        _ row: ListeningSessionRecord,
        localOnlyPlaylistIds: Set<String>
    ) -> ListeningSessionWire? {
        guard let entryData = row.entryJson.data(using: .utf8),
              let entry = try? JSONDecoder().decode(ListeningEntryWire.self, from: entryData)
        else {
            return nil
        }
        let decodedContext: ListeningContextWire? = row.contextJson
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode(ListeningContextWire.self, from: $0) }
        let context = sanitizeContext(decodedContext, localOnlyPlaylistIds: localOnlyPlaylistIds)

        return ListeningSessionWire(
            id: row.id,
            deviceId: row.deviceId,
            sequence: Int(row.sequence),
            entry: entry,
            startedAt: row.startedAt,
            updatedAt: row.updatedAt,
            durationMs: ListeningSessionRecord.sanitizedDurationMs(row.durationMs),
            listenedMs: row.listenedMs,
            days: decodeDays(row.daysJson),
            qualifiedAt: row.qualifiedAt,
            context: context
        )
    }
}

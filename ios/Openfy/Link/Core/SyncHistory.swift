import Foundation
import GRDB

enum SyncHistory {
    private static func remember(_ db: Database, _ id: String, _ origin: String) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO listening_sources VALUES(?,?)", arguments: [id,origin])
    }

    @discardableResult
    static func ingest(_ db: Database, sessions: [ListeningSessionWire], origin: String, now: Int64) throws -> [SyncTelemetryAccepted] {
        let ownDeviceId = try Self.ensureListeningDeviceId(db, key: "listeningDeviceId")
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

        var result: [SyncTelemetryAccepted] = []
        for session in sessions {
            guard UUID(uuidString: session.id) != nil, (1...9_007_199_254_740_991).contains(session.sequence) else { continue }
            var sequence = session.sequence
            defer { result.append(SyncTelemetryAccepted(id: session.id, sequence: sequence)) }
            guard SyncValidation.session(session, now: now) else { continue }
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
            if let previous {
                guard previous.deviceId == session.deviceId, previous.trackKey == session.trackKey,
                      previous.startedAt == session.startedAt else { continue }
                if previous.sequence >= Int64(session.sequence) {
                    sequence = Int(previous.sequence)
                    try remember(db, session.id, origin)
                    continue
                }
                guard session.listenedMs >= previous.listenedMs, session.updatedAt >= previous.updatedAt,
                      decodeDays(previous.daysJson).allSatisfy({ session.days[$0.key, default: 0] >= $0.value })
                else { continue }
            }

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
            try remember(db, session.id, origin)
        }
        return result
    }

    static func purge(_ db: Database, origin: String) throws {
        let remotes = try ListeningSessionRecord.fetchAll(
            db,
            sql: """
                SELECT s.* FROM listening_sessions s JOIN listening_sources o ON s.id=o.sessionId
                WHERE s.remote=1 AND o.origin=? AND NOT EXISTS
                  (SELECT 1 FROM listening_sources p WHERE p.sessionId=s.id AND p.origin<>?)
                """, arguments: [origin,origin]
        )
        try db.execute(sql: "DELETE FROM listening_sources WHERE origin=?", arguments: [origin])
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
            sql: """
                SELECT * FROM listening_sessions s WHERE remote=0 OR EXISTS
                  (SELECT 1 FROM listening_sources p WHERE p.sessionId=s.id)
                """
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

        for session in remotes {
            try db.execute(sql: "DELETE FROM listening_sessions WHERE id=? AND remote=1", arguments: [session.id])
        }
    }

    static func ensureListeningDeviceId(_ db: Database, key: String) throws -> String {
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

    static func listeningDay(epochMs: Int64) -> String {
        ListeningClock.dayString(for: Date(timeIntervalSince1970: Double(epochMs) / 1000.0))
    }

    static func decodeDays(_ json: String) -> [String: Int64] {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: Int64].self, from: data)
        else {
            return [:]
        }
        return decoded.filter { $0.value >= 0 }
    }

    static func encodeDays(_ days: [String: Int64]) -> String {
        let cleaned = days.mapValues { max(Int64(0), $0) }
        guard let data = try? JSONEncoder().encode(cleaned),
              let json = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return json
    }

    static func sanitizeContext(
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

    static func toWireSession(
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
        let duration = ListeningSessionRecord.sanitizedDurationMs(row.durationMs)
        // A play finished after a handoff may reach 90 % only with the time heard on the other device. Every peer,
        // Openfy 1.0.0 on Windows included, rejects the whole exchange for such a session: send its minutes alone.
        let reached = duration.map { Double(row.listenedMs) >= Double($0) * 0.9 } ?? false

        return ListeningSessionWire(
            id: row.id,
            deviceId: row.deviceId,
            sequence: Int(row.sequence),
            entry: entry,
            startedAt: row.startedAt,
            updatedAt: row.updatedAt,
            durationMs: duration,
            listenedMs: row.listenedMs,
            days: decodeDays(row.daysJson),
            qualifiedAt: reached ? row.qualifiedAt : nil,
            context: context
        )
    }
}

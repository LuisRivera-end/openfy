import Foundation
import GRDB

extension SyncJournal {
    /// Both incoming client operations and changes pulled from another hub use the same resolver.
    static func resolve(_ db: Database, op: SyncOperation, origin: String, author: String, label: String,
                        root: URL, now: Int64, pulled: Bool = false, adoptingClock: Bool = false) throws -> SyncAcknowledgement {
        let id = op.entityId
        let old = try Row.fetchOne(db, sql: "SELECT * FROM sync_entities WHERE entityId=?", arguments: [id]).map(change)
        let revision = old?.revision ?? 0
        let existing = try PlaylistRecord.fetchOne(db, key: id)
        if existing?.localOnly == true { throw SyncHubError.conflict }
        func ack(_ value: Int64, conflict: String? = nil) -> SyncAcknowledgement {
            SyncAcknowledgement(operationId: op.operationId, entityId: id, revision: value, conflictId: conflict)
        }
        var stamp = op.stamp
        var concurrent = false
        var incomingWins = true
        if !adoptingClock, let incoming = stamp, let stored = old?.stamp {
            switch incoming.compare(stored) {
            case .older, .equal: return ack(revision)
            case .newer: break
            case .concurrent:
                concurrent = true
                incomingWins = incoming.wins(stored)
                stamp = try incoming.merged(stored, revoked: revoked(db))
            }
        }
        // A concurrent pull produces new local versions, including any conflict copy.
        // The sender still needs the merged clock. Its equal replay stops above.
        let journalOrigin: String? = pulled && concurrent ? nil : origin
        func record(_ key: String, _ payload: SyncChangePayload?) throws -> Int64 {
            let prior = key == id ? old : try Row.fetchOne(db, sql: "SELECT * FROM sync_entities WHERE entityId=?", arguments: [key]).map(change)
            if let prior, prior.payload == payload, stamp == nil || prior.stamp == stamp { return prior.revision }
            let kind: SyncOperationKind
            let json: String
            switch payload {
            case .favorite(let value): kind = .favorite; json = try encode(value)
            case .playlist(let value): kind = .playlist; json = try encode(value)
            case nil: kind = .deletePlaylist; json = "{}"
            }
            try append(db, kind: kind, id: key, payload: json, now: now, origin: journalOrigin, stamp: stamp, author: author)
            return (prior?.revision ?? 0) + 1
        }
        func saveSong(_ song: YouTubeSong, favorite: Bool? = nil) throws -> SongRecord {
            guard SyncValidation.song(song) else { throw SyncHubError.invalidRequest }
            return try LibraryRepository.upsertRemoteSong(song, in: db, filesRoot: root,
                                                         forceSaved: favorite ?? true, favoriteOverride: favorite)
        }
        if case .favorite(let value) = op.payload {
            guard id == SongRecord.youtubeId(value.song.videoId) else { throw SyncHubError.invalidRequest }
            if !incomingWins { return try ack(record(id, old?.payload)) }
            let song = try saveSong(value.song, favorite: value.favorite)
            if !value.favorite && old == nil && stamp == nil && !pulled { return ack(0) }
            let normalized = SyncFavoritePayload(song: LibraryRepository.youtubeSong(from: song) ?? value.song, favorite: value.favorite)
            return try ack(record(id, .favorite(normalized)))
        }

        guard UUID(uuidString: id) != nil else { throw SyncHubError.invalidRequest }
        let incoming: SyncPlaylistPayload?
        if case .playlist(let value) = op.payload {
            let name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...100).contains(name.utf16.count), value.trackIds.count <= 20_000, value.songs.count <= 20_000,
                  value.trackIds.allSatisfy({ !CollectionRules.portable([$0]).isEmpty }) else { throw SyncHubError.invalidRequest }
            incoming = SyncPlaylistPayload(name: name, trackIds: CollectionRules.portable(value.trackIds), songs: value.songs)
        } else { incoming = nil }

        func put(_ key: String, _ list: SyncPlaylistPayload, previous: PlaylistRecord?, preserveAll: Bool = false) throws -> Int64 {
            for song in list.songs { _ = try saveSong(song) }
            let prior = previous?.entryIds ?? []
            let entries = CollectionRules.applyPortable(existing: prior, incoming: list.trackIds)
            let row = PlaylistRecord(id: key, name: list.name, entries: CollectionRules.encode(entries),
                                     revision: preserveAll ? 1 : (previous?.revision ?? 0) + 1,
                                     syncRevision: pulled ? op.baseRevision : previous?.syncRevision ?? 0,
                                     keepDownloaded: !preserveAll && (previous?.keepDownloaded ?? false),
                                     createdAt: preserveAll ? now : previous?.createdAt ?? now, updatedAt: now)
            let portable = try LibraryRepository.playlistPayload(db: db, playlist: row)
            guard portable.songs.count == list.trackIds.count else { throw SyncHubError.invalidRequest }
            try row.save(db)
            return try record(key, .playlist(portable))
        }

        var prior: SyncPlaylistPayload?
        if case .playlist(let value) = old?.payload { prior = value }
        let differs = prior?.name != incoming?.name || prior?.trackIds != incoming?.trackIds
        let legacyConflict = !pulled && stamp == nil && op.baseRevision != revision && prior != incoming
        var conflict: String?
        if old != nil && ((concurrent && differs) || legacyConflict) {
            let copy: String
            if concurrent, let stored = old?.stamp, let received = op.stamp {
                copy = try stored.conflictID(entity: id, other: received)
            } else { copy = UUID().uuidString.lowercased() }
            conflict = copy
            let keepIncoming = incoming == nil || (concurrent && prior != nil && incomingWins)
            guard let loser = keepIncoming ? prior : incoming else { throw SyncHubError.invalidRequest }
            let name: String
            if incoming == nil && !concurrent {
                name = LibraryRepository.clampedName(loser.name, maxUTF16: 75) + " (conflicto Windows)"
            } else {
                let by = (keepIncoming ? old?.stamp?.by : op.stamp?.by) ?? label
                let device = LibraryRepository.clampedName(concurrent ? by : label, maxUTF16: 40)
                let suffix = " (conflicto \(device.isEmpty ? "Android" : device))"
                let base = LibraryRepository.clampedName(loser.name, maxUTF16: 100 - suffix.utf16.count)
                name = base.isEmpty ? String(suffix.dropFirst()) : base + suffix
            }
            if try Int.fetchOne(db, sql: "SELECT 1 FROM sync_entities WHERE entityId=?", arguments: [copy]) == nil {
                let list = SyncPlaylistPayload(name: name, trackIds: loser.trackIds, songs: loser.songs)
                _ = try put(copy, list, previous: incoming == nil ? existing : nil, preserveAll: true)
            }
            if !keepIncoming {
                let applied = concurrent ? try record(id, old?.payload) : revision
                return ack(applied, conflict: copy)
            }
        }
        if let incoming { return try ack(put(id, incoming, previous: existing), conflict: conflict) }
        if let existing, conflict == nil {
            let locals = existing.entryIds.filter { !$0.hasPrefix("youtube:") }
            if !locals.isEmpty {
                let copy = PlaylistRecord(id: UUID().uuidString.lowercased(),
                                          name: LibraryRepository.clampedName(existing.name, maxUTF16: 92) + " (local)",
                                          entries: CollectionRules.encode(locals), revision: 1, localOnly: true,
                                          createdAt: now, updatedAt: now)
                try copy.save(db)
            }
        }
        try db.execute(sql: "DELETE FROM playlists WHERE id=?", arguments: [id])
        return try ack(record(id, nil), conflict: conflict)
    }

    static func apply(_ db: Database, changes: [SyncChange], service: String, root: URL) throws {
        for item in changes {
            let known = try Row.fetchOne(db, sql: "SELECT revision,needsClock FROM sync_revisions WHERE serviceId=? AND entityId=?",
                                         arguments: [service,item.entityId])
            let revision: Int64 = known?["revision"] ?? 0
            guard item.revision >= revision else { continue }
            // A v8 revision has no causal relationship to the PC's independently backfilled v14 stamp.
            // Adopt its first authoritative clock only after the last local legacy edit has been acknowledged.
            let adopting: Bool = known?["needsClock"] ?? false
            if item.stamp == nil || adopting {
                let pending = try Int.fetchOne(db, sql: """
                    SELECT 1 FROM sync_entities e JOIN sync_journal j ON j.cursor=e.cursor
                    JOIN sync_links l ON l.serviceId=? LEFT JOIN sync_sent s ON s.cursor=e.cursor AND s.serviceId=l.serviceId
                    WHERE e.entityId=? AND j.origin IS NOT ? AND (s.cursor IS NOT NULL OR e.cursor>l.sentCursor)
                    """, arguments: [service,item.entityId,"link:" + service])
                if pending != nil { continue }
            }
            let op = try operation(item, id: UUID().uuidString.lowercased(), sequence: item.cursor, base: item.revision)
            _ = try resolve(db, op: op, origin: "link:" + service, author: service, label: "Windows",
                            root: root, now: Int64(Date().timeIntervalSince1970 * 1000), pulled: true, adoptingClock: adopting)
            try remember(db, service: service, id: item.entityId, revision: item.revision, needsClock: item.stamp == nil)
        }
    }
}

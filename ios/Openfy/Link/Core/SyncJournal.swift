import Foundation
import GRDB

/// One writer transaction owns the materialized entity, immutable journal and local projection.
enum SyncJournal {
    static func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    static func migrate(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE sync_links(
              serviceId TEXT PRIMARY KEY, kind TEXT NOT NULL, deviceId TEXT NOT NULL, pin TEXT NOT NULL,
              host TEXT NOT NULL, port INTEGER NOT NULL, name TEXT NOT NULL, cursor INTEGER NOT NULL,
              telemetryCursor INTEGER NOT NULL, syncLibrary INTEGER NOT NULL, syncTelemetry INTEGER NOT NULL,
              telemetryConfirmedAt INTEGER NOT NULL, preferencesUpdatedAt INTEGER NOT NULL,
              savedAlbumsCursor INTEGER NOT NULL DEFAULT 0, sentCursor INTEGER NOT NULL DEFAULT 0,
              lastSequence INTEGER NOT NULL DEFAULT 0, legacyToken INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE sync_devices(
              id TEXT PRIMARY KEY, name TEXT NOT NULL, tokenHash BLOB UNIQUE NOT NULL, createdAt INTEGER NOT NULL,
              lastSeen INTEGER NOT NULL DEFAULT 0, lastSequence INTEGER NOT NULL DEFAULT 0, revoked INTEGER NOT NULL DEFAULT 0,
              syncLibrary INTEGER NOT NULL DEFAULT 1, syncTelemetry INTEGER NOT NULL DEFAULT 0,
              telemetryConfirmedAt INTEGER NOT NULL DEFAULT 0, preferencesUpdatedAt INTEGER NOT NULL DEFAULT 0,
              telemetryCursor INTEGER NOT NULL DEFAULT 0, listeningDeviceId TEXT);
            CREATE TABLE sync_journal(
              cursor INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, entityId TEXT NOT NULL,
              revision INTEGER NOT NULL, deleted INTEGER NOT NULL, payload TEXT, stamp TEXT NOT NULL, origin TEXT,
              operationId TEXT NOT NULL UNIQUE);
            CREATE INDEX sync_journal_entity ON sync_journal(entityId,cursor);
            CREATE TABLE sync_entities(
              kind TEXT NOT NULL, entityId TEXT NOT NULL, revision INTEGER NOT NULL, deleted INTEGER NOT NULL,
              payload TEXT, stamp TEXT NOT NULL, cursor INTEGER NOT NULL UNIQUE, PRIMARY KEY(kind,entityId));
            CREATE TABLE sync_sent(
              serviceId TEXT NOT NULL, cursor INTEGER NOT NULL, operationId TEXT NOT NULL, sequence INTEGER NOT NULL,
              baseRevision INTEGER NOT NULL, legacy INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY(serviceId,cursor), UNIQUE(serviceId,operationId), UNIQUE(serviceId,sequence));
            CREATE TABLE sync_revisions(serviceId TEXT NOT NULL, entityId TEXT NOT NULL,
              revision INTEGER NOT NULL, needsClock INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(serviceId,entityId));
            CREATE TABLE sync_operations(deviceId TEXT NOT NULL, operationId TEXT NOT NULL, sequence INTEGER NOT NULL,
              fingerprint BLOB NOT NULL, acknowledgement TEXT NOT NULL,
              PRIMARY KEY(deviceId,operationId), UNIQUE(deviceId,sequence));
            CREATE TABLE listening_journal(cursor INTEGER PRIMARY KEY AUTOINCREMENT, sessionId TEXT NOT NULL UNIQUE
              REFERENCES listening_sessions(id) ON DELETE CASCADE, deviceId TEXT NOT NULL, sequence INTEGER NOT NULL);
            CREATE INDEX listening_journal_device ON listening_journal(deviceId,cursor);
            INSERT INTO listening_journal(sessionId,deviceId,sequence)
              SELECT id,deviceId,sequence FROM listening_sessions ORDER BY updatedAt,id;
            CREATE TRIGGER listening_insert AFTER INSERT ON listening_sessions BEGIN
              INSERT INTO listening_journal(sessionId,deviceId,sequence) VALUES(NEW.id,NEW.deviceId,NEW.sequence);
            END;
            CREATE TRIGGER listening_advance AFTER UPDATE OF sequence ON listening_sessions
              WHEN NEW.sequence > OLD.sequence BEGIN
              DELETE FROM listening_journal WHERE sessionId=NEW.id;
              INSERT INTO listening_journal(sessionId,deviceId,sequence) VALUES(NEW.id,NEW.deviceId,NEW.sequence);
            END;
            CREATE TABLE listening_sources(sessionId TEXT NOT NULL REFERENCES listening_sessions(id) ON DELETE CASCADE,
              origin TEXT NOT NULL, PRIMARY KEY(sessionId,origin));
            CREATE TABLE listening_sent(serviceId TEXT NOT NULL, sessionId TEXT NOT NULL REFERENCES listening_sessions(id)
              ON DELETE CASCADE, sequence INTEGER NOT NULL, PRIMARY KEY(serviceId,sessionId));
            CREATE TABLE album_sent(serviceId TEXT NOT NULL, albumId TEXT NOT NULL, updatedAt INTEGER NOT NULL,
              PRIMARY KEY(serviceId,albumId));
            CREATE TABLE album_journal(cursor INTEGER PRIMARY KEY AUTOINCREMENT, albumId TEXT NOT NULL UNIQUE
              REFERENCES saved_albums(id) ON DELETE CASCADE);
            INSERT INTO album_journal(albumId) SELECT id FROM saved_albums ORDER BY updatedAt,id;
            CREATE TRIGGER album_insert AFTER INSERT ON saved_albums BEGIN
              INSERT INTO album_journal(albumId) VALUES(NEW.id);
            END;
            CREATE TRIGGER album_advance AFTER UPDATE OF updatedAt ON saved_albums
              WHEN NEW.updatedAt > OLD.updatedAt BEGIN
              DELETE FROM album_journal WHERE albumId=NEW.id;
              INSERT INTO album_journal(albumId) VALUES(NEW.id);
            END;
            """)
        func meta(_ key: String) throws -> String? {
            try String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key=?", arguments: [key])
        }
        let link = try meta("sync:link").map { try JSONDecoder().decode(SyncLink.self, from: Data($0.utf8)) }
        let author = link?.deviceId ?? UUID().uuidString.lowercased()
        try db.execute(sql: "INSERT INTO sync_meta(key,value) VALUES('journalAuthor',?)", arguments: [author])
        if let link {
            try save(db, link, kind: .pc)
            try db.execute(sql: "UPDATE sync_links SET legacyToken=1,savedAlbumsCursor=?,lastSequence=?",
                           arguments: [try meta("savedAlbumsCursor").flatMap(Int64.init) ?? 0, try meta("sequence").flatMap(Int64.init) ?? 0])
            try db.execute(sql: """
                INSERT INTO sync_revisions SELECT ?,substr(key,10),CAST(value AS INTEGER),1
                  FROM sync_meta WHERE key LIKE 'revision:%';
                INSERT OR IGNORE INTO sync_revisions SELECT ?,id,syncRevision,1 FROM playlists WHERE syncRevision>0;
                INSERT INTO listening_sent SELECT ?,id,syncedSequence FROM listening_sessions WHERE remote=0 AND syncedSequence>0;
                INSERT INTO listening_sources SELECT id,? FROM listening_sessions WHERE remote=1;
                INSERT INTO album_sent SELECT ?,id,updatedAt FROM saved_albums WHERE dirty=0;
                """, arguments: [link.serviceId, link.serviceId, link.serviceId, "link:" + link.serviceId, link.serviceId])
        }
        // Already synchronized rows seed the hub, but do not re-enter the old PC's outbox.
        let pending = try OutboxRecord.fetchAll(db, sql: "SELECT * FROM outbox ORDER BY sequence")
        func migratePending() throws {
            for op in pending {
                guard let kind = SyncOperationKind(rawValue: op.kind) else { throw SyncHubError.invalidRequest }
                let cursor = try append(db, kind: kind, id: op.entityId, payload: op.payload, now: 0, operationId: op.operationId)
                try db.execute(sql: "INSERT INTO sync_sent VALUES(?,?,?,?,?,1)",
                               arguments: [link?.serviceId ?? "@unpaired", cursor, op.operationId, op.sequence, op.baseRevision])
                try db.execute(sql: "UPDATE sync_links SET lastSequence=MAX(lastSequence,?)", arguments: [op.sequence])
            }
        }
        // Without a previous server the first new pairing must also send the seeded rows.
        if link == nil { try migratePending() }
        let ids = Set(pending.map(\.entityId))
        for song in try SongRecord.fetchAll(db, sql: "SELECT * FROM songs WHERE favorite=1 AND source='youtube' ORDER BY id")
        where !ids.contains(song.id) {
            if let value = LibraryRepository.youtubeSong(from: song) {
                try append(db, kind: .favorite, id: song.id, payload: encode(SyncFavoritePayload(song: value, favorite: true)), now: 0)
            }
        }
        for list in try PlaylistRecord.fetchAll(db, sql: "SELECT * FROM playlists WHERE localOnly=0 ORDER BY id")
        where !ids.contains(list.id) {
            try append(db, kind: .playlist, id: list.id, payload: encode(LibraryRepository.playlistPayload(db: db, playlist: list)), now: 0)
        }
        try db.execute(sql: "UPDATE sync_links SET sentCursor=COALESCE((SELECT MAX(cursor) FROM sync_journal),0)")
        if link != nil { try migratePending() }
        try db.execute(sql: """
            DELETE FROM sync_meta WHERE key IN ('sync:link','sequence','cursor','savedAlbumsCursor') OR key LIKE 'revision:%';
            DROP TABLE outbox;
            """)
    }

    static func save(_ db: Database, _ link: SyncLink, kind: SyncPeerKind) throws {
        try db.execute(sql: """
            INSERT INTO sync_links(serviceId,kind,deviceId,pin,host,port,name,cursor,telemetryCursor,syncLibrary,
              syncTelemetry,telemetryConfirmedAt,preferencesUpdatedAt) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(serviceId) DO UPDATE SET kind=excluded.kind,deviceId=excluded.deviceId,pin=excluded.pin,
              host=excluded.host,port=excluded.port,name=excluded.name,cursor=excluded.cursor,
              telemetryCursor=excluded.telemetryCursor,syncLibrary=excluded.syncLibrary,syncTelemetry=excluded.syncTelemetry,
              telemetryConfirmedAt=excluded.telemetryConfirmedAt,preferencesUpdatedAt=excluded.preferencesUpdatedAt
            """, arguments: [link.serviceId, kind.rawValue, link.deviceId, link.pin, link.host, link.port, link.name,
                              link.cursor, link.telemetryCursor, link.syncLibrary, link.syncTelemetry,
                              link.telemetryConfirmedAt, link.preferencesUpdatedAt])
        try db.execute(sql: "UPDATE sync_sent SET serviceId=? WHERE serviceId='@unpaired'", arguments: [link.serviceId])
        if db.changesCount > 0 {
            try db.execute(sql: """
                UPDATE sync_links SET lastSequence=MAX(lastSequence,(SELECT MAX(sequence) FROM sync_sent WHERE serviceId=?))
                WHERE serviceId=?
                """, arguments: [link.serviceId,link.serviceId])
        }
    }

    static func revoked(_ db: Database) throws -> Set<String> {
        Set(try String.fetchAll(db, sql: "SELECT id FROM sync_devices WHERE revoked=1"))
    }

    @discardableResult
    static func append(_ db: Database, kind: SyncOperationKind, id: String, payload: String, now: Int64,
                       operationId: String = UUID().uuidString.lowercased(), origin: String? = nil,
                       stamp: SyncStamp? = nil, author: String? = nil) throws -> Int64 {
        let type = kind == .favorite ? "favorite" : "playlist"
        let deleted = kind == .deletePlaylist
        let old = try Row.fetchOne(db, sql: "SELECT revision,stamp FROM sync_entities WHERE kind=? AND entityId=?", arguments: [type,id])
        let revision: Int64 = (old?["revision"] ?? 0) + 1
        let next: SyncStamp
        if let stamp { next = stamp }
        else {
            let previous = try (old?["stamp"] as String?).map { try JSONDecoder().decode(SyncStamp.self, from: Data($0.utf8)) }
            guard let writer = try author ?? String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key='journalAuthor'") else {
                throw SyncHubError.invalidRequest
            }
            let base = previous ?? SyncStamp(clock: [:], editedAt: 0, by: writer)
            next = try base.advanced(by: writer, now: now, revoked: base.clock.count >= 32 ? revoked(db) : [])
        }
        try db.execute(sql: """
            INSERT INTO sync_journal(kind,entityId,revision,deleted,payload,stamp,origin,operationId) VALUES(?,?,?,?,?,?,?,?)
            """, arguments: [type,id,revision,deleted,deleted ? nil : payload,try encode(next),origin,operationId])
        let cursor = db.lastInsertedRowID
        try db.execute(sql: """
            INSERT OR REPLACE INTO sync_entities(kind,entityId,revision,deleted,payload,stamp,cursor)
            SELECT kind,entityId,revision,deleted,payload,stamp,cursor FROM sync_journal WHERE cursor=?
            """, arguments: [cursor])
        // Only the last state of each entity travels. A row already on its way keeps its content until it is answered.
        try db.execute(sql: """
            DELETE FROM sync_journal WHERE entityId=? AND kind=? AND cursor<?
              AND NOT EXISTS(SELECT 1 FROM sync_sent s WHERE s.cursor=sync_journal.cursor)
            """, arguments: [id,type,cursor])
        return cursor
    }

    /// As many rows as fit in one message, and always the first one.
    static func page(_ rows: some Sequence<Row>) -> [Row] {
        var bytes = 0
        var page: [Row] = []
        for row in rows {
            bytes += ((row["payload"] as String?)?.utf8.count ?? 0) + (row["stamp"] as String).utf8.count + 512
            guard page.isEmpty || bytes <= LinkLimits.page else { break }
            page.append(row)
        }
        return page
    }

    static func change(_ row: Row) throws -> SyncChange {
        let raw: String = row["kind"]
        guard let kind = SyncChangeKind(rawValue: raw) else { throw SyncHubError.invalidRequest }
        let decoder = JSONDecoder()
        let stamp = try decoder.decode(SyncStamp.self, from: Data((row["stamp"] as String).utf8))
        let payload: SyncChangePayload?
        if let json: String = row["payload"] {
            let data = Data(json.utf8)
            switch kind {
            case .favorite: payload = .favorite(try decoder.decode(SyncFavoritePayload.self, from: data))
            case .playlist: payload = .playlist(try decoder.decode(SyncPlaylistPayload.self, from: data))
            }
        } else { payload = nil }
        return SyncChange(cursor: row["cursor"], kind: kind, entityId: row["entityId"], revision: row["revision"],
                          deleted: row["deleted"], payload: payload, stamp: stamp)
    }

    static func operation(_ change: SyncChange, id: String, sequence: Int64, base: Int64, legacy: Bool = false) throws -> SyncOperation {
        let payload: SyncOperationPayload
        let kind: SyncOperationKind
        switch change.payload {
        case .favorite(let value): payload = .favorite(value); kind = .favorite
        case .playlist(let value): payload = .playlist(value); kind = .playlist
        case nil:
            guard change.deleted, change.kind == .playlist else { throw SyncHubError.invalidRequest }
            payload = .deletePlaylist
            kind = .deletePlaylist
        }
        return SyncOperation(operationId: id, sequence: sequence, kind: kind, entityId: change.entityId,
                             baseRevision: base, payload: payload, stamp: legacy ? nil : change.stamp)
    }

    static func pending(_ db: Database, service: String, limit: Int) throws -> [SyncOperation] {
        guard let link = try Row.fetchOne(db, sql: "SELECT * FROM sync_links WHERE serviceId=? AND syncLibrary=1", arguments: [service])
        else { return [] }
        let count = min(100, max(1, limit))
        // Freeze the base revision and identity before the first send. Finish this batch before assigning another.
        if try Int.fetchOne(db, sql: "SELECT 1 FROM sync_sent WHERE serviceId=? LIMIT 1", arguments: [service]) == nil {
            let rows = try Row.fetchAll(db, sql: """
                SELECT j.cursor,COALESCE(r.revision,0) AS base,COALESCE(r.needsClock,0) AS legacy FROM sync_entities e
                JOIN sync_journal j ON j.cursor=e.cursor
                LEFT JOIN sync_revisions r ON r.serviceId=? AND r.entityId=j.entityId
                WHERE j.cursor>? AND j.origin IS NOT ? ORDER BY j.cursor LIMIT ?
                """, arguments: [service,link["sentCursor"] as Int64,"link:" + service,count])
            var sequence: Int64 = link["lastSequence"]
            for row in rows {
                guard sequence < 9_007_199_254_740_991 else { throw SyncHubError.conflict }
                sequence += 1
                try db.execute(sql: "INSERT INTO sync_sent VALUES(?,?,?,?,?,?)",
                               arguments: [service,row["cursor"] as Int64,UUID().uuidString.lowercased(),sequence,row["base"] as Int64,row["legacy"] as Bool])
            }
            if let last = rows.last {
                try db.execute(sql: "UPDATE sync_links SET lastSequence=?,sentCursor=? WHERE serviceId=?",
                               arguments: [sequence,last["cursor"] as Int64,service])
            }
        }
        return try page(Row.fetchAll(db, sql: """
            SELECT j.*,s.operationId AS sentId,s.sequence,s.baseRevision,s.legacy FROM sync_sent s
            JOIN sync_journal j ON j.cursor=s.cursor WHERE s.serviceId=? ORDER BY s.sequence LIMIT ?
            """, arguments: [service,count])).map { row in
                try operation(change(row), id: row["sentId"], sequence: row["sequence"], base: row["baseRevision"], legacy: row["legacy"])
            }
    }

    static func remember(_ db: Database, service: String, id: String, revision: Int64, needsClock: Bool = false) throws {
        try db.execute(sql: """
            INSERT INTO sync_revisions VALUES(?,?,?,?) ON CONFLICT(serviceId,entityId)
            DO UPDATE SET revision=excluded.revision,needsClock=excluded.needsClock WHERE excluded.revision>=revision
            """, arguments: [service,id,revision,needsClock])
    }

    static func acknowledge(_ db: Database, service: String, acks: [SyncAcknowledgement], sent: [SyncOperation]) throws {
        for ack in acks {
            guard let op = sent.first(where: { $0.operationId == ack.operationId && $0.entityId == ack.entityId }),
                  let cursor = try Int64.fetchOne(db, sql: """
                    SELECT cursor FROM sync_sent WHERE serviceId=? AND operationId=? AND sequence=?
                    """, arguments: [service,op.operationId,op.sequence]) else { continue }
            try db.execute(sql: "DELETE FROM sync_sent WHERE serviceId=? AND cursor=?", arguments: [service,cursor])
            try db.execute(sql: "UPDATE sync_links SET sentCursor=MAX(sentCursor,?) WHERE serviceId=?", arguments: [cursor,service])
            try remember(db, service: service, id: op.entityId, revision: ack.revision, needsClock: op.stamp == nil)
        }
    }

    static func reset(_ db: Database, service: String) throws {
        try LinkedPlaylist.forget(db, peer: service)
        for table in ["sync_sent","sync_revisions","album_sent"] {
            try db.execute(sql: "DELETE FROM \(table) WHERE serviceId=?", arguments: [service])
        }
        try db.execute(sql: "UPDATE sync_links SET sentCursor=0,savedAlbumsCursor=0 WHERE serviceId=?", arguments: [service])
    }
}

import Foundation
import GRDB

/// SQLite storage for the iOS library, mirroring Android's Room schema with GRDB.
final class LibraryDatabase: @unchecked Sendable {
    let writer: any DatabaseWriter

    private init(writer: any DatabaseWriter) {
        self.writer = writer
    }

    /// Returns `Application Support/Openfy`, creating it and excluding it from iCloud backups.
    static func filesRoot() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        var root = base.appendingPathComponent("Openfy", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        return root
    }

    /// Opens the persistent WAL database at `Application Support/Openfy/library.sqlite`.
    static func onDisk() throws -> LibraryDatabase {
        let root = try filesRoot()
        let path = root.appendingPathComponent("library.sqlite", isDirectory: false).path
        let pool = try DatabasePool(path: path)
        try migrator.migrate(pool)
        return LibraryDatabase(writer: pool)
    }

    /// Opens an ephemeral in-memory database for unit tests.
    static func inMemory() throws -> LibraryDatabase {
        let queue = try DatabaseQueue()
        try migrator.migrate(queue)
        return LibraryDatabase(writer: queue)
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1-library") { db in
            try db.create(table: "songs") { t in
                t.primaryKey("id", .text)
                t.column("title", .text).notNull()
                t.column("artist", .text).notNull().defaults(to: "")
                t.column("album", .text)
                t.column("duration", .integer).notNull().defaults(to: 0)
                t.column("artwork", .text)
                t.column("source", .text).notNull().defaults(to: "youtube")
                t.column("path", .text)
                t.column("hash", .text).unique()
                t.column("metadata", .text).notNull().defaults(to: "{}")
                t.column("favorite", .integer).notNull().defaults(to: 0)
                t.column("saved", .integer).notNull().defaults(to: 0)
                t.column("offlineReady", .integer).notNull().defaults(to: 0)
                t.column("artistId", .text)
                t.column("albumId", .text)
                t.column("addedAt", .integer).notNull().defaults(to: 0)
            }

            try db.create(table: "playlists") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("entries", .text).notNull().defaults(to: "[]")
                t.column("revision", .integer).notNull().defaults(to: 0)
                t.column("syncRevision", .integer).notNull().defaults(to: 0)
                t.column("keepDownloaded", .integer).notNull().defaults(to: 0)
                t.column("localOnly", .integer).notNull().defaults(to: 0)
                t.column("createdAt", .integer).notNull().defaults(to: 0)
                t.column("updatedAt", .integer).notNull().defaults(to: 0)
            }

            try db.create(table: "downloads") { t in
                t.primaryKey("id", .text)
                t.column("state", .text).notNull().defaults(to: "queued")
                t.column("bytes", .integer).notNull().defaults(to: 0)
                t.column("total", .integer).notNull().defaults(to: 0)
                t.column("hash", .text)
                t.column("error", .text)
                t.column("updatedAt", .integer).notNull().defaults(to: 0)
            }

            try db.create(table: "listening") { t in
                t.primaryKey("id", .text)
                t.column("songId", .text).notNull().indexed()
                t.column("day", .text).notNull()
                t.column("listenedMs", .integer).notNull().defaults(to: 0)
                t.column("plays", .integer).notNull().defaults(to: 0)
                t.column("lastPlayedAt", .integer).notNull().defaults(to: 0)
            }

            try db.create(table: "listening_sessions") { t in
                t.primaryKey("id", .text)
                t.column("deviceId", .text).notNull()
                t.column("sequence", .integer).notNull().defaults(to: 0)
                t.column("trackKey", .text).notNull().indexed()
                t.column("entryJson", .text).notNull()
                t.column("startedAt", .integer).notNull()
                t.column("updatedAt", .integer).notNull()
                t.column("durationMs", .integer)
                t.column("listenedMs", .integer).notNull().defaults(to: 0)
                t.column("daysJson", .text).notNull().defaults(to: "{}")
                t.column("qualifiedAt", .integer)
                t.column("contextJson", .text)
                t.column("synthetic", .integer).notNull().defaults(to: 0)
                t.column("remote", .integer).notNull().defaults(to: 0).indexed()
                t.column("syncedSequence", .integer).notNull().defaults(to: 0)
            }

            try db.create(table: "sync_meta") { t in
                t.primaryKey("key", .text)
                t.column("value", .text).notNull()
            }
        }
        migrator.registerMigration("v2-lyrics") { db in
            try db.create(table: "lyrics") { t in
                t.primaryKey("id", .text)
                t.column("status", .text).notNull()
                t.column("plainText", .text).notNull().defaults(to: "")
                t.column("lines", .text).notNull().defaults(to: "[]")
                t.column("source", .text).notNull().defaults(to: "")
                t.column("fetchedAt", .integer).notNull().defaults(to: 0)
                t.column("expiresAt", .integer).notNull().defaults(to: 0)
                t.column("format", .integer).notNull().defaults(to: 2)
            }
        }
        // Phase 5: pending LAN sync operations, same columns as Android's OutboxRow.
        migrator.registerMigration("v3-sync") { db in
            try db.create(table: "outbox") { t in
                t.primaryKey("operationId", .text)
                t.column("sequence", .integer).notNull().indexed()
                t.column("kind", .text).notNull()
                t.column("entityId", .text).notNull()
                t.column("baseRevision", .integer).notNull().defaults(to: 0)
                t.column("payload", .text).notNull()
            }
        }
        // Phase 5: Mixup analysis per song, same columns and meaning as Android's Song entity.
        // loudnessScanned / mixScanned: 0 = not scanned, 1 = measured, 2 = unsupported, failed or silent.
        migrator.registerMigration("v4-mix") { db in
            try db.alter(table: "songs") { t in
                t.add(column: "loudnessLufs", .double)
                t.add(column: "truePeakDb", .double)
                t.add(column: "loudnessScanned", .integer).notNull().defaults(to: 0)
                t.add(column: "bpm", .double)
                t.add(column: "beatOffsetMs", .integer)
                t.add(column: "camelot", .text)
                t.add(column: "introEndMs", .integer)
                t.add(column: "outroStartMs", .integer)
                t.add(column: "introPeakMs", .integer)
                t.add(column: "outroFadeStartMs", .integer)
                t.add(column: "mixAnalyzedAt", .integer)
                t.add(column: "mixScanned", .integer).notNull().defaults(to: 0)
            }
        }
        migrator.registerMigration("v5-listening-index") { db in
            try db.execute(
                sql: "CREATE INDEX IF NOT EXISTS idx_listening_day ON listening(day)"
            )
        }
        migrator.registerMigration("v6-mix-confidence") { db in
            // Earlier builds added some or all of these columns on first access.
            let names = Set(try db.columns(in: "songs").map(\.name))
            guard !Set(["mixAnalyzerVersion", "bpmConfidence", "keyConfidence"]).isSubset(of: names) else { return }
            try db.alter(table: "songs") { t in
                if !names.contains("mixAnalyzerVersion") { t.add(column: "mixAnalyzerVersion", .integer) }
                if !names.contains("bpmConfidence") { t.add(column: "bpmConfidence", .double) }
                if !names.contains("keyConfidence") { t.add(column: "keyConfidence", .double) }
            }
        }
        migrator.registerMigration("v7-saved-albums") { db in
            try db.create(table: "saved_albums") { t in
                t.primaryKey("id", .text)
                t.column("title", .text).notNull()
                t.column("artists", .text).notNull()
                t.column("artwork", .text)
                t.column("year", .integer)
                t.column("songs", .text).notNull()
                t.column("savedAt", .integer).notNull()
                t.column("updatedAt", .integer).notNull()
                t.column("deleted", .integer).notNull().defaults(to: 0)
                t.column("dirty", .integer).notNull().defaults(to: 0)
            }
        }
        // Beat grids of both ends and the audible end. `mixAnalyzerVersion` re-queues the songs measured before.
        migrator.registerMigration("v8-mix-grids") { db in
            try db.alter(table: "songs") { t in
                t.add(column: "introBpm", .double)
                t.add(column: "introDownbeatMs", .integer)
                t.add(column: "introGridConfidence", .double)
                t.add(column: "outroBpm", .double)
                t.add(column: "outroDownbeatMs", .integer)
                t.add(column: "outroGridConfidence", .double)
                t.add(column: "audibleEndMs", .integer)
            }
        }
        migrator.registerMigration("v9-sync-links") { db in
            try SyncJournal.migrate(db)
        }
        return migrator
    }
}

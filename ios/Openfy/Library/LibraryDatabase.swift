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

    private static var migrator: DatabaseMigrator {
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
        return migrator
    }
}

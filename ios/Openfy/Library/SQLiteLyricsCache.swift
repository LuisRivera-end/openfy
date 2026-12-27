import Foundation
import GRDB

private struct LyricsCacheRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "lyrics"

    var id: String
    var status: String
    var plainText: String
    var lines: String
    var source: String
    var fetchedAt: Int64
    var expiresAt: Int64
    var format: Int
}

/// SQLite-backed `LyricsCache` persisting lyrics results in the `lyrics` table of `LibraryDatabase`.
struct SQLiteLyricsCache: LyricsCache {
    private let database: LibraryDatabase

    init(database: LibraryDatabase) {
        self.database = database
    }

    func load(_ songId: String) async -> LyricsResult? {
        guard !songId.isEmpty else { return nil }
        let record: LyricsCacheRecord? = try? await database.writer.read { db in
            try LyricsCacheRecord.fetchOne(
                db,
                sql: "SELECT * FROM lyrics WHERE id = ?",
                arguments: [songId]
            )
        }
        guard let record, let status = LyricsStatus(rawValue: record.status) else {
            return nil
        }
        let source = LyricsSource(rawValue: record.source) ?? .none
        let lines = Self.decodeLines(record.lines)
        return LyricsResult(
            status: status,
            source: source,
            plainText: record.plainText,
            lines: lines,
            fetchedAt: record.fetchedAt,
            expiresAt: record.expiresAt,
            format: record.format
        )
    }

    func save(_ songId: String, _ result: LyricsResult) async {
        guard !songId.isEmpty else { return }
        let linesJSON = Self.encodeLines(result.lines)
        let record = LyricsCacheRecord(
            id: songId,
            status: result.status.rawValue,
            plainText: result.plainText,
            lines: linesJSON,
            source: result.source.rawValue,
            fetchedAt: result.fetchedAt,
            expiresAt: result.expiresAt,
            format: result.format
        )
        try? await database.writer.write { db in
            try record.save(db)
        }
    }

    private static func encodeLines(_ lines: [LyricsLine]) -> String {
        guard !lines.isEmpty else { return "[]" }
        guard let data = try? JSONEncoder().encode(lines),
              let text = String(data: data, encoding: .utf8)
        else { return "[]" }
        return text
    }

    private static func decodeLines(_ raw: String) -> [LyricsLine] {
        guard let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([LyricsLine].self, from: data)
        else { return [] }
        return decoded
    }

    internal static func lyricsTableExists(in database: LibraryDatabase) async throws -> Bool {
        try await database.writer.read { db in
            try db.tableExists("lyrics")
        }
    }

    internal static func lyricsTableColumns(in database: LibraryDatabase) async throws -> [String] {
        try await database.writer.read { db in
            try db.columns(in: "lyrics").map(\.name)
        }
    }
}

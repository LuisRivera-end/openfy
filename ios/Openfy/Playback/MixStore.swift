import Foundation
import GRDB

/// Scan status persisted in `songs.mixScanned`, matching Android's Room schema.
enum MixScanState: Int, Codable, Equatable, Sendable {
    case notScanned = 0
    case scanned = 1
    case failed = 2
}

/// Snapshot of the `v4-mix` columns for a single song row.
struct StoredMixRecord: Equatable, Sendable {
    let songId: String
    let state: MixScanState
    let analysis: MixAnalysisResult?
}

private struct MixRow: Codable, FetchableRecord, Sendable {
    let id: String
    let bpm: Double?
    let beatOffsetMs: Int?
    let camelot: String?
    let introEndMs: Int?
    let outroStartMs: Int?
    let introPeakMs: Int?
    let outroFadeStartMs: Int?
    let mixAnalyzedAt: Int64?
    let mixScanned: Int
    let mixAnalyzerVersion: Int?
    let bpmConfidence: Double?
    let keyConfidence: Double?

    func toStoredRecord() -> StoredMixRecord {
        let state = MixScanState(rawValue: mixScanned) ?? .notScanned
        if state == .scanned && mixAnalyzerVersion != MixStore.analyzerVersion {
            return StoredMixRecord(songId: id, state: .notScanned, analysis: nil)
        }
        let analysis: MixAnalysisResult?
        if state == .scanned,
           let bpm,
           bpm.isFinite,
           bpm > 0,
           let beatOffsetMs,
           let camelot,
           !camelot.isEmpty {
            analysis = MixAnalysisResult(
                bpm: bpm,
                beatOffsetMs: beatOffsetMs,
                camelot: camelot,
                bpmConfidence: bpmConfidence,
                keyConfidence: keyConfidence,
                introEndMs: introEndMs,
                outroStartMs: outroStartMs,
                introPeakMs: introPeakMs,
                outroFadeStartMs: outroFadeStartMs,
                mixAnalyzedAt: mixAnalyzedAt ?? 0
            )
        } else {
            analysis = nil
        }
        return StoredMixRecord(songId: id, state: state, analysis: analysis)
    }
}

/// Reads and writes the `v4-mix` columns of `songs` using targeted SQL so `SongRecord` and
/// other columns remain untouched, and keeps an in-memory cache by `songId` / `videoId`
/// for streaming tracks not yet in the user's library.
final class MixStore: @unchecked Sendable {
    private let database: LibraryDatabase?
    private let lock = NSLock()
    private var analysisBySongId: [String: MixAnalysisResult] = [:]
    private var analysisByVideoId: [String: MixAnalysisResult] = [:]
    private var failedKeys: Set<String> = []

    init(database: LibraryDatabase? = nil) {
        self.database = database
    }

    // MARK: - Synchronous in-memory cache

    func cachedAnalysis(songId: String, videoId: String? = nil) -> MixAnalysisResult? {
        lock.withLock {
            if !songId.isEmpty, let bySong = analysisBySongId[songId] {
                return bySong
            }
            if let videoId, !videoId.isEmpty, let byVideo = analysisByVideoId[videoId] {
                return byVideo
            }
            return nil
        }
    }

    func isMarkedFailedInMemory(songId: String, videoId: String? = nil) -> Bool {
        lock.withLock {
            if !songId.isEmpty, failedKeys.contains(songId) { return true }
            if let videoId, !videoId.isEmpty, failedKeys.contains("yt:\(videoId)") { return true }
            return false
        }
    }

    func cacheInMemory(songId: String, videoId: String? = nil, analysis: MixAnalysisResult) {
        lock.withLock {
            if !songId.isEmpty {
                analysisBySongId[songId] = analysis
                failedKeys.remove(songId)
            }
            if let videoId, !videoId.isEmpty {
                analysisByVideoId[videoId] = analysis
                failedKeys.remove("yt:\(videoId)")
            }
        }
    }

    // MARK: - SQLite persistence

    static let analyzerVersion = 3
    private var schemaReady = false

    // Serialize the check and ALTERs in the same GRDB write transaction across store instances.
    private func prepareSchema(_ database: LibraryDatabase) async throws {
        if lock.withLock({ schemaReady }) { return }
        try await database.writer.write { db in
            let names = Set(try db.columns(in: "songs").map(\.name))
            if !names.contains("mixAnalyzerVersion") {
                try db.execute(sql: "ALTER TABLE songs ADD COLUMN mixAnalyzerVersion INTEGER")
            }
            if !names.contains("bpmConfidence") {
                try db.execute(sql: "ALTER TABLE songs ADD COLUMN bpmConfidence REAL")
            }
            if !names.contains("keyConfidence") {
                try db.execute(sql: "ALTER TABLE songs ADD COLUMN keyConfidence REAL")
            }
        }
        lock.withLock { schemaReady = true }
    }

    /// Reads the `v4-mix` columns for a single song from `songs`.
    func load(songId: String) async throws -> StoredMixRecord? {
        guard let database, !songId.isEmpty else { return nil }
        try await prepareSchema(database)
        let row: MixRow? = try await database.writer.read { db in
            try MixRow.fetchOne(
                db,
                sql: """
                    SELECT id, bpm, beatOffsetMs, camelot, bpmConfidence, keyConfidence, mixAnalyzerVersion, introEndMs, outroStartMs,
                           introPeakMs, outroFadeStartMs, mixAnalyzedAt, mixScanned
                    FROM songs
                    WHERE id = ?
                    """,
                arguments: [songId]
            )
        }
        guard let record = row?.toStoredRecord() else { return nil }
        if let analysis = record.analysis {
            cacheInMemory(songId: songId, videoId: Self.extractVideoId(from: songId), analysis: analysis)
        } else if record.state == .failed {
            lock.withLock {
                failedKeys.insert(songId)
            }
        }
        return record
    }

    /// Loads an analysis from memory first, then SQLite if present.
    func loadAnalysis(songId: String, videoId: String? = nil) async -> MixAnalysisResult? {
        if let cached = cachedAnalysis(songId: songId, videoId: videoId) {
            return cached
        }
        guard let record = try? await load(songId: songId) else {
            return nil
        }
        if let analysis = record.analysis {
            cacheInMemory(songId: songId, videoId: videoId, analysis: analysis)
            return analysis
        }
        return nil
    }

    /// Batch loads analyses for a list of song IDs (chunked by 500 to stay well under SQLite variable limits).
    func loadAnalyses(songIds: [String], videoIdsBySongId: [String: String] = [:]) async -> [String: MixAnalysisResult] {
        var result: [String: MixAnalysisResult] = [:]
        var missing: [String] = []
        let uniqueIds = Array(Set(songIds.filter { !$0.isEmpty }))

        for id in uniqueIds {
            if let cached = cachedAnalysis(songId: id, videoId: videoIdsBySongId[id]) {
                result[id] = cached
            } else {
                missing.append(id)
            }
        }

        guard let database, !missing.isEmpty else {
            return result
        }

        do { try await prepareSchema(database) } catch { return result }
        let chunkSize = 500
        var start = 0
        while start < missing.count {
            let end = min(start + chunkSize, missing.count)
            let chunk = Array(missing[start..<end])
            start = end

            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
            let sql = """
                SELECT id, bpm, beatOffsetMs, camelot, bpmConfidence, keyConfidence, mixAnalyzerVersion, introEndMs, outroStartMs,
                       introPeakMs, outroFadeStartMs, mixAnalyzedAt, mixScanned
                FROM songs
                WHERE id IN (\(placeholders)) AND mixScanned = 1
                """
            let rows: [MixRow] = (try? await database.writer.read { db in
                try MixRow.fetchAll(db, sql: sql, arguments: StatementArguments(chunk))
            }) ?? []

            for row in rows {
                let record = row.toStoredRecord()
                if let analysis = record.analysis {
                    result[record.songId] = analysis
                    cacheInMemory(
                        songId: record.songId,
                        videoId: videoIdsBySongId[record.songId] ?? Self.extractVideoId(from: record.songId),
                        analysis: analysis
                    )
                }
            }
        }

        return result
    }

    /// Saves `analysis` to the in-memory cache and updates only the mix columns of `songs`
    /// when a row with `songId` exists. Returns `true` if a database row was updated.
    @discardableResult
    func save(songId: String, videoId: String? = nil, analysis: MixAnalysisResult) async throws -> Bool {
        cacheInMemory(songId: songId, videoId: videoId, analysis: analysis)
        guard let database, !songId.isEmpty else { return false }
        try await prepareSchema(database)
        let updatedRows: Int = try await database.writer.write { db in
            try db.execute(
                sql: """
                    UPDATE songs
                    SET bpm = ?,
                        beatOffsetMs = ?,
                        camelot = ?,
                        introEndMs = ?,
                        outroStartMs = ?,
                        introPeakMs = ?,
                        outroFadeStartMs = ?,
                        mixAnalyzedAt = ?,
                        bpmConfidence = ?, keyConfidence = ?, mixAnalyzerVersion = ?,
                        mixScanned = 1
                    WHERE id = ?
                    """,
                arguments: [
                    analysis.bpm,
                    analysis.beatOffsetMs,
                    analysis.camelot,
                    analysis.introEndMs,
                    analysis.outroStartMs,
                    analysis.introPeakMs,
                    analysis.outroFadeStartMs,
                    analysis.mixAnalyzedAt,
                    analysis.bpmConfidence, analysis.keyConfidence, Self.analyzerVersion,
                    songId,
                ]
            )
            return db.changesCount
        }
        return updatedRows > 0
    }

    /// Marks a song as failed/unsupported/silent (`mixScanned = 2`) without overwriting other columns.
    /// Returns `true` if a database row was updated.
    @discardableResult
    func markFailed(songId: String, videoId: String? = nil) async throws -> Bool {
        lock.withLock {
            if !songId.isEmpty { failedKeys.insert(songId) }
            if let videoId, !videoId.isEmpty { failedKeys.insert("yt:\(videoId)") }
        }
        guard let database, !songId.isEmpty else { return false }
        let updatedRows: Int = try await database.writer.write { db in
            try db.execute(
                sql: "UPDATE songs SET mixScanned = 2 WHERE id = ?",
                arguments: [songId]
            )
            return db.changesCount
        }
        return updatedRows > 0
    }

    private static func extractVideoId(from songId: String) -> String? {
        guard songId.hasPrefix("youtube:") else { return nil }
        let id = String(songId.dropFirst("youtube:".count))
        return id.isEmpty ? nil : id
    }
}

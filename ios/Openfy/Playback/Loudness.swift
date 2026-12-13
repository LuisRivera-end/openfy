import Foundation
import GRDB

struct Loudness: Decodable, FetchableRecord, Sendable {
    let loudnessLufs: Double?
    let truePeakDb: Double?
    static let ceiling = -1.0
    static let rampSeconds = 0.05

    func gain(target: Double = -16) -> Double {
        guard let loudnessLufs, loudnessLufs.isFinite, target.isFinite else { return 0 }
        var headroom = 0.0
        if let truePeakDb, truePeakDb.isFinite {
            headroom = max(0, Self.ceiling - truePeakDb)
        }
        let db = min(target - loudnessLufs, headroom, 6)
        return floor(db * 100 + 0.5) / 100
    }

    static func youtube(_ db: Double) -> Loudness {
        Loudness(loudnessLufs: -14 + db, truePeakDb: nil)
    }

    static func local(songId: String, database: LibraryDatabase) async throws -> Loudness? {
        try await database.writer.read { db in
            try Loudness.fetchOne(db, sql: "SELECT loudnessLufs, truePeakDb FROM songs WHERE id = ?",
                                  arguments: [songId])
        }
    }
}

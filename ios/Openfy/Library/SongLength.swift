import Foundation
import GRDB

/// Apple's media stack can report about twice the real length of YouTube's fragmented MP4, and Safari saved that number
/// in shared libraries. The same recording never doubles its length (`shared/utils/song-length.ts`).
enum SongLength {
    static let toleranceSec = 3.0

    static func isDoubled(_ seconds: Double?, known: Double?) -> Bool {
        guard let seconds, let known, seconds.isFinite, known.isFinite, known > toleranceSec * 2 else { return false }
        return abs(seconds - known * 2) <= toleranceSec
    }

    /// Returns true when the stored length was doubled and has been replaced.
    static func correct(songId: String, seconds: Double, in db: Database) throws -> Bool {
        guard let stored = try Int64.fetchOne(db, sql: "SELECT duration FROM songs WHERE id = ?", arguments: [songId]),
              isDoubled(Double(stored) / 1000.0, known: seconds) else { return false }
        try db.execute(sql: """
            UPDATE songs SET duration = ?,
                metadata = CASE WHEN source = 'youtube' AND json_valid(metadata)
                    THEN json_set(metadata, '$.duration', ?) ELSE metadata END
            WHERE id = ?
            """, arguments: [Int64((seconds * 1000.0).rounded()), seconds, songId])
        return true
    }
}

extension YouTubeSong {
    func withRealLength(known: Double?) -> YouTubeSong {
        guard let known, SongLength.isDoubled(duration, known: known) else { return self }
        return YouTubeSong(videoId: videoId, title: title, artists: artists, album: album, artwork: artwork,
                           duration: known, artistRefs: artistRefs, albumId: albumId, videoType: videoType,
                           trackNumber: trackNumber, views: views)
    }
}

import Foundation
import GRDB

/// A selection is frozen against the current journal in one writer transaction. Subsequent
/// local edits have newer cursors and are sent normally, even for initially skipped parts.
struct PhoneImport: Sendable {
    let parts: Set<ImportPart>
    let files: [PhoneFile]
    let totalBytes: Int64
    var index = 0
    var bytes: Int64 = 0
    var offset: Int64 = 0
    var settingsSent = false
    var current: PhoneFile? { files.indices.contains(index) ? files[index] : nil }

    init(parts: Set<ImportPart>, files: [PhoneFile]) throws {
        guard files.count <= 1_000_000 else { throw LinkFailure.limit }
        self.parts = parts
        self.files = files
        var size: Int64 = 0
        for file in files {
            guard file.size > 0, Int64.max - size >= file.size else { throw LinkFailure.limit }
            size += file.size
        }
        totalBytes = size
    }

    func progress(paused: Bool) -> TransferProgress {
        let part = current?.part ?? files.last?.part ?? ImportPart.allCases.first(where: parts.contains) ?? .favorites
        return .init(part: part, completed: files.isEmpty ? 1 : index, total: max(1, files.count),
                     bytes: bytes + min(current?.size ?? 0, max(0, offset)), totalBytes: totalBytes, paused: paused)
    }

    func songCount(database: LibraryDatabase) async throws -> Int {
        try await database.writer.read { db in
            var ids = Set(files.map { $0.track.songId })
            if parts.contains(.favorites) {
                ids.formUnion(try String.fetchAll(db, sql: "SELECT id FROM songs WHERE favorite=1 AND source='youtube'"))
            }
            if parts.contains(.playlists) {
                for list in try PlaylistRecord.fetchAll(db, sql: "SELECT * FROM playlists WHERE localOnly=0") {
                    try Task.checkCancellation()
                    ids.formUnion(CollectionRules.portable(list.entryIds))
                }
            }
            if parts.contains(.albums) {
                for album in try SavedAlbumRecord.fetchAll(db, sql: "SELECT * FROM saved_albums WHERE deleted=0") {
                    try Task.checkCancellation()
                    ids.formUnion(album.songs.map { SongRecord.youtubeId($0.videoId) })
                }
            }
            if parts.contains(.history) {
                ids.formUnion(try String.fetchAll(db, sql: "SELECT DISTINCT trackKey FROM listening_sessions WHERE remote=0"))
            }
            return ids.count
        }
    }

    static func select(_ parts: Set<ImportPart>, link: SyncLink, database: LibraryDatabase) async throws {
        try await database.writer.write { db in
            try Task.checkCancellation()
            let id = link.serviceId
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM sync_links WHERE serviceId=? AND deviceId=? AND kind='mac'",
                                             arguments: [id, link.deviceId]) else { throw LinkFailure.unavailable }
            // A later copy only adds the parts that were missing. What already travelled keeps its place in the outbox.
            let started = (row["cursor"] as Int64) != 0 || (row["sentCursor"] as Int64) != 0
            let library = !parts.isDisjoint(with: [.favorites, .playlists, .albums])
            let stamp = SyncPreferences.nextTimestamp(now: PhoneTime.now,
                                                       storedPreferencesUpdatedAt: row["preferencesUpdatedAt"])
            try db.execute(sql: """
                UPDATE sync_links SET syncLibrary=?,syncTelemetry=?,telemetryConfirmedAt=?,preferencesUpdatedAt=?
                WHERE serviceId=?
                """, arguments: [library || row["syncLibrary"], parts.contains(.history) || row["syncTelemetry"], stamp, stamp, id])
            guard library else { return }
            if parts.contains(.albums) {
                if started { try db.execute(sql: "DELETE FROM album_sent WHERE serviceId=?", arguments: [id]) }
            } else if !(row["syncLibrary"] as Bool) {
                try db.execute(sql: """
                    INSERT OR REPLACE INTO album_sent(serviceId,albumId,updatedAt)
                    SELECT ?,id,updatedAt FROM saved_albums
                    """, arguments: [id])
            }
            // The unpaired migration may have preassigned operations for a previous PC.
            if !started { try db.execute(sql: "DELETE FROM sync_sent WHERE serviceId=?", arguments: [id]) }
            var sequence: Int64 = row["lastSequence"]
            let cursors = try Int64.fetchAll(db, sql: """
                SELECT j.cursor FROM sync_entities e JOIN sync_journal j ON j.cursor=e.cursor
                WHERE j.origin IS NOT ? AND ((j.kind='favorite' AND ?) OR (j.kind='playlist' AND ?))
                AND NOT EXISTS(SELECT 1 FROM sync_sent s WHERE s.serviceId=? AND s.cursor=j.cursor)
                AND (? OR NOT EXISTS(SELECT 1 FROM sync_revisions r WHERE r.serviceId=? AND r.entityId=j.entityId))
                AND (? OR j.cursor<=?)
                ORDER BY j.cursor
                """, arguments: ["link:" + id, parts.contains(.favorites), parts.contains(.playlists), id, !started, id,
                                 !started, row["sentCursor"] as Int64])
            for cursor in cursors {
                try Task.checkCancellation()
                guard sequence < SyncValidation.safe.upperBound else { throw LinkFailure.limit }
                sequence += 1
                try db.execute(sql: "INSERT INTO sync_sent VALUES(?,?,?,?,0,0)",
                               arguments: [id, cursor, UUID().uuidString.lowercased(), sequence])
            }
            try db.execute(sql: "UPDATE sync_links SET lastSequence=? WHERE serviceId=?", arguments: [sequence, id])
            guard !started else { return }
            try db.execute(sql: """
                UPDATE sync_links SET sentCursor=COALESCE((SELECT MAX(cursor) FROM sync_journal),0) WHERE serviceId=?
                """, arguments: [id])
        }
    }
}

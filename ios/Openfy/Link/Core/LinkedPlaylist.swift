import Foundation
import GRDB

/// Merges the imported files of a shared playlist, which never travel in the journal. What both devices last had
/// tells a file removed here or there from one the other device never knew.
enum LinkedPlaylist {
    enum Outcome: Equatable, Sendable { case waiting, same, changed }

    static func merge(mine: [String], theirs: [String], shared: Set<String>) -> [String] {
        let own = Set(mine)
        var known = Set<String>()
        var result = [String]()
        for id in theirs where isVideo(id) || own.contains(id) || !shared.contains(id) {
            if known.insert(id).inserted { result.append(id) }
        }
        for id in mine where !isVideo(id) && !shared.contains(id) && known.insert(id).inserted { result.append(id) }
        return result
    }

    static func apply(_ db: Database, id: String, keys: [String], peer: String) throws -> Outcome {
        guard var playlist = try PlaylistRecord.fetchOne(db, key: id), !playlist.localOnly else { return .waiting }
        let original = playlist.entryIds
        guard CollectionRules.portable(original) == CollectionRules.portable(keys) else { return .waiting }
        let rows = try Row.fetchAll(db, sql: "SELECT id,hash FROM songs WHERE source='local' AND hash IS NOT NULL")
        var lookup: [String: String] = [:]
        for row in rows { lookup["portable:" + (row["hash"] as String).lowercased()] = row["id"] }
        var theirs = [String]()
        for key in keys {
            guard let local = key.hasPrefix("portable:") ? lookup[key] : key else { return .waiting }
            theirs.append(local)
        }
        let before = try shared(db, id: id, peer: peer)
        let now = Set(theirs.filter { !isVideo($0) })
        if now != before {
            try db.execute(sql: "INSERT OR REPLACE INTO sync_meta(key,value) VALUES(?,?)",
                           arguments: [prefix(peer) + id, CollectionRules.encode(now.sorted())])
        }
        let result = merge(mine: original, theirs: theirs, shared: before)
        guard result != original else { return .same }
        guard playlist.revision < Int64.max else { throw LinkFailure.limit }
        playlist.entries = CollectionRules.encode(result)
        playlist.revision += 1
        try playlist.update(db)
        return .changed
    }

    /// Lists whose files this peer knows. They are still sent once their last file is removed.
    static func known(_ db: Database, peer: String) throws -> Set<String> {
        let start = prefix(peer)
        let rows = try Row.fetchAll(db, sql: "SELECT key FROM sync_meta WHERE substr(key,1,?)=? AND value<>'[]'",
                                    arguments: [start.count, start])
        return Set(rows.map { String(($0["key"] as String).dropFirst(start.count)) })
    }

    static func forget(_ db: Database, peer: String) throws {
        let start = prefix(peer)
        try db.execute(sql: "DELETE FROM sync_meta WHERE substr(key,1,?)=?", arguments: [start.count, start])
    }

    private static func shared(_ db: Database, id: String, peer: String) throws -> Set<String> {
        let value = try String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key=?", arguments: [prefix(peer) + id])
        return Set(value.map(CollectionRules.entries) ?? [])
    }

    private static func prefix(_ peer: String) -> String { "files:" + peer + ":" }
    private static func isVideo(_ id: String) -> Bool { id.hasPrefix("youtube:") }
}

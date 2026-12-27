import Foundation
import GRDB

/// An album kept whole in the library. A removed one stays as a tombstone until every device knows.
struct SavedAlbumRecord: Codable, FetchableRecord, PersistableRecord, Hashable, Identifiable, Sendable {
    static let databaseTableName = "saved_albums"

    var id: String
    var title: String
    var artists: [YouTubeArtistRef]
    var artwork: String?
    var year: Int?
    var songs: [YouTubeSong]
    var savedAt: Int64
    var updatedAt: Int64
    var deleted: Bool = false
    var dirty: Bool = false

    var artistNames: String { artists.map(\.name).joined(separator: ", ") }

    var detail: YouTubeAlbumDetail {
        YouTubeAlbumDetail(id: id, title: title, artists: artists, artwork: artwork, year: year, songs: songs, description: nil)
    }
}

/// Rules shared with the other clients via tests/fixtures/saved-albums-contract.json.
enum SavedAlbums {
    /// Each entry carries its whole track list and the PC limits the request body.
    static let batch = 10

    /// Always newer than the stored change, so a phone with a slow clock can still edit it.
    static func nextStamp(now: Int64, stored: Int64?) -> Int64 {
        stored.map { max(now, $0 + 1) } ?? now
    }

    /// The last change wins; a tie keeps what is stored.
    static func accepts(stored: Int64?, incoming: Int64) -> Bool {
        stored.map { incoming > $0 } ?? true
    }

    /// A library group is the same album when every one of its songs belongs to the saved one.
    static func coversGroup(albumId: String, songIds: Set<String>, group: [SongRecord]) -> Bool {
        !group.isEmpty && group.allSatisfy { $0.source == "youtube" && ($0.albumId == albumId || songIds.contains($0.id)) }
    }

    static func newestFirst(_ albums: [SavedAlbumRecord]) -> [SavedAlbumRecord] {
        albums.sorted { $0.savedAt == $1.savedAt ? $0.id < $1.id : $0.savedAt > $1.savedAt }
    }

    /// Stored tracks always carry the album they belong to, whatever the provider omitted.
    static func snapshot(_ album: YouTubeAlbumDetail) -> [YouTubeSong] {
        func present(_ value: String?) -> String? { value.flatMap { $0.isEmpty ? nil : $0 } }
        var seen = Set<String>()
        return album.songs.filter { seen.insert($0.videoId).inserted }.map { song in
            YouTubeSong(videoId: song.videoId, title: song.title, artists: song.artists,
                        album: present(song.album) ?? album.title, artwork: present(song.artwork) ?? album.artwork,
                        duration: song.duration, artistRefs: song.artistRefs, albumId: present(song.albumId) ?? album.id,
                        videoType: song.videoType, trackNumber: song.trackNumber, views: song.views)
        }
    }

    /// Library rows for the album's tracks: the user's own row when it exists, otherwise a plain one.
    static func items(_ album: SavedAlbumRecord, library: [String: SongRecord]) -> [SongRecord] {
        album.songs.map { song in
            let id = SongRecord.youtubeId(song.videoId)
            return library[id] ?? SongRecord(
                id: id, title: song.title, artist: song.artists.joined(separator: ", "), album: song.album,
                duration: Int64((song.duration ?? 0) * 1000), artwork: song.artwork, albumId: song.albumId, addedAt: album.savedAt)
        }
    }
}

// MARK: - Wire

/// Album as it travels in `/api/sync/v1/exchange`, separate from the operation journal.
struct SavedAlbumWire: Codable, Equatable, Sendable {
    var id: String
    var title: String
    var artists: [YouTubeArtistRef]
    var artwork: String?
    var year: Int?
    var songs: [YouTubeSong]
    var savedAt: Int64
    var updatedAt: Int64
    var deleted: Bool

    init(_ record: SavedAlbumRecord) {
        id = record.id
        title = record.title
        artists = record.artists
        artwork = record.artwork
        year = record.year
        songs = record.deleted ? [] : record.songs
        savedAt = record.savedAt
        updatedAt = record.updatedAt
        deleted = record.deleted
    }

    var record: SavedAlbumRecord {
        SavedAlbumRecord(id: id, title: title, artists: artists, artwork: artwork, year: year,
                         songs: deleted ? [] : songs, savedAt: savedAt, updatedAt: updatedAt, deleted: deleted)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(artists, forKey: .artists)
        try container.encode(artwork, forKey: .artwork)
        try container.encode(year, forKey: .year)
        try container.encode(songs.map(PortableSong.init), forKey: .songs)
        try container.encode(savedAt, forKey: .savedAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(deleted, forKey: .deleted)
    }
}

/// The server requires these keys even when their value is unknown.
struct PortableSong: Codable, Sendable {
    let song: YouTubeSong

    private enum CodingKeys: String, CodingKey { case album, artwork, duration }

    init(_ song: YouTubeSong) { self.song = song }

    init(from decoder: Decoder) throws { song = try YouTubeSong(from: decoder) }

    func encode(to encoder: Encoder) throws {
        try song.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        if song.album == nil { try container.encodeNil(forKey: .album) }
        if song.artwork == nil { try container.encodeNil(forKey: .artwork) }
        if song.duration == nil { try container.encodeNil(forKey: .duration) }
    }
}

struct SyncSavedAlbumsExchange: Codable, Equatable, Sendable {
    struct Accepted: Codable, Equatable, Sendable {
        let id: String
        let updatedAt: Int64
    }

    let accepted: [Accepted]
    let changes: [SavedAlbumWire]
    let cursor: Int64
    let hasMore: Bool

    init(accepted: [Accepted], changes: [SavedAlbumWire], cursor: Int64, hasMore: Bool) {
        self.accepted = accepted
        self.changes = changes
        self.cursor = cursor
        self.hasMore = hasMore
    }

    private struct Lossy: Decodable {
        let value: SavedAlbumWire?
        init(from decoder: Decoder) throws { value = try? SavedAlbumWire(from: decoder) }
    }

    /// One malformed album must not stop favorites, playlists or the rest.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accepted = try container.decode([Accepted].self, forKey: .accepted)
        changes = try container.decode([Lossy].self, forKey: .changes).compactMap(\.value)
        cursor = try container.decode(Int64.self, forKey: .cursor)
        hasMore = try container.decode(Bool.self, forKey: .hasMore)
    }
}

// MARK: - Database

extension SavedAlbums {
    static let cursorKey = "savedAlbumsCursor"

    static func stored(_ db: Database, id: String) throws -> SavedAlbumRecord? {
        try SavedAlbumRecord.fetchOne(db, sql: "SELECT * FROM saved_albums WHERE id = ?", arguments: [id])
    }

    static func live(_ db: Database) throws -> [SavedAlbumRecord] {
        newestFirst(try SavedAlbumRecord.fetchAll(db, sql: "SELECT * FROM saved_albums WHERE deleted = 0"))
    }

    static func pending(_ db: Database, limit: Int) throws -> [SavedAlbumRecord] {
        try SavedAlbumRecord.fetchAll(db, sql: "SELECT * FROM saved_albums WHERE dirty = 1 ORDER BY updatedAt, id LIMIT ?", arguments: [limit])
    }

    static func save(_ db: Database, album: YouTubeAlbumDetail, savedAt: Int64? = nil, now: Int64) throws {
        let previous = try stored(db, id: album.id)
        let kept = previous.flatMap { $0.deleted ? nil : $0.savedAt }
        try SavedAlbumRecord(
            id: album.id, title: album.title, artists: album.artists, artwork: album.artwork, year: album.year,
            songs: snapshot(album), savedAt: kept ?? savedAt ?? now,
            updatedAt: nextStamp(now: now, stored: previous?.updatedAt), dirty: true
        ).save(db)
    }

    static func remove(_ db: Database, id: String, now: Int64) throws {
        guard var row = try stored(db, id: id), !row.deleted else { return }
        row.songs = []
        row.updatedAt = nextStamp(now: now, stored: row.updatedAt)
        row.deleted = true
        row.dirty = true
        try row.save(db)
    }

    /// Applies the PC's answer. Returns whether another round is needed.
    static func apply(_ db: Database, exchange: SyncSavedAlbumsExchange) throws -> Bool {
        for ack in exchange.accepted {
            try db.execute(sql: "UPDATE saved_albums SET dirty = 0 WHERE id = ? AND updatedAt = ?", arguments: [ack.id, ack.updatedAt])
        }
        for change in exchange.changes where change.deleted || !change.songs.isEmpty {
            if accepts(stored: try stored(db, id: change.id)?.updatedAt, incoming: change.updatedAt) {
                try change.record.save(db)
            }
        }
        try db.execute(sql: "INSERT OR REPLACE INTO sync_meta (key, value) VALUES (?, ?)",
                       arguments: [cursorKey, String(exchange.cursor)])
        if exchange.hasMore { return true }
        return try !exchange.accepted.isEmpty && !pending(db, limit: 1).isEmpty
    }

    /// A new link starts over: everything saved here is offered again.
    static func reset(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM sync_meta WHERE key = ?", arguments: [cursorKey])
        try db.execute(sql: "DELETE FROM saved_albums WHERE deleted = 1")
        try db.execute(sql: "UPDATE saved_albums SET dirty = 1")
    }
}

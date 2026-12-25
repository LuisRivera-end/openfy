import AVFoundation
import Combine
import CryptoKit
import Foundation
import GRDB
import Observation

/// Download changes have their own observation scope. A transfer must not wake
/// every view and Combine subscriber interested in songs or playlists.
@MainActor
@Observable
private final class DownloadIndex {
    @ObservationIgnored private var storage: [String: DownloadRecord] = [:]
    var revision: UInt64 = 0

    var records: [String: DownloadRecord] {
        _ = revision
        return storage
    }

    // A row reads a single key. Collection headers and filters read the revision.
    subscript(id: String) -> DownloadRecord? {
        get {
            access(keyPath: \.[id])
            return storage[id]
        }
        set {
            withMutation(keyPath: \.[id]) { storage[id] = newValue }
        }
    }

    func update(_ rows: [DownloadRecord], removing ids: [String] = []) {
        for id in ids { self[id] = nil }
        for row in rows { self[row.id] = row }
        revision &+= 1
    }
}

private struct LibrarySnapshot: Equatable, Sendable {
    let songs: [SongRecord]
    let songsById: [String: SongRecord]
    let playlists: [PlaylistRecord]
}

@MainActor
@Observable
private final class ListeningChanges {
    var revision = 0
}

private struct ListeningFingerprint: Equatable, Sendable {
    let count: Int
    let plays: Int
    let listenedMs: Int64
}

/// Main-actor observable facade over the SQLite library, playlists, downloads metadata,
/// listening history and local audio file imports.
@MainActor
final class LibraryRepository: ObservableObject {
    @Published private(set) var songs: [SongRecord] = []
    @Published private(set) var songsById: [String: SongRecord] = [:]
    @Published private(set) var favorites: [SongRecord] = []
    @Published private(set) var playlists: [PlaylistRecord] = []
    /// Albums kept whole, newest first. Observed apart: their track lists must not be decoded on every song change.
    @Published private(set) var savedAlbums: [SavedAlbumRecord] = []
    private(set) var savedAlbumRevision: UInt64 = 0
    private var savedAlbumsCancellable: (any DatabaseCancellable)?
    private let downloadIndex = DownloadIndex()
    var downloads: [String: DownloadRecord] { downloadIndex.records }
    func downloadRow(_ id: String) -> DownloadRecord? { downloadIndex[id] }
    var downloadRevision: UInt64 { downloadIndex.revision }
    private(set) var songRevision: UInt64 = 0
    @Published private(set) var favoriteIds: Set<String> = []
    /// Increments only when aggregate rows in the `listening` table actually change.
    private let listeningChanges = ListeningChanges()
    var listeningRevision: Int { listeningChanges.revision }

    /// Emits whenever a local library outbox operation (favorites or shared playlists) is committed.
    let localChanges = PassthroughSubject<Void, Never>()
    /// One notification after a coherent update, excluding offline changes
    /// for tracks already present in the user's collection.
    let homeChanges = PassthroughSubject<Void, Never>()
    /// Emits whenever a local listening session is saved, observed only while telemetry sync is enabled.
    let sessionChanges = PassthroughSubject<Void, Never>()
    /// Optional hook wired to `DownloadManager` so maintained collections auto-enqueue new YouTube tracks.
    var keepDownloadedEnqueuer: (([String]) -> Void)?

    @Published private(set) var keepFavoritesDownloaded: Bool
    private let defaults: UserDefaults
    private static let keepFavoritesKey = "openfy.keepFavoritesDownloaded"
    let database: LibraryDatabase
    private let filesRoot: URL
    private var observationCancellable: (any DatabaseCancellable)?
    private var listeningObservationCancellable: (any DatabaseCancellable)?
    private var lastSnapshot: LibrarySnapshot?
    private var lastListeningFingerprint: ListeningFingerprint?
    private var cachedListeningDeviceId: String?

    private static let supportedExtensions: Set<String> = ["mp3", "m4a", "aac", "flac"]
    nonisolated private static let listeningDeviceIdKey = "listeningDeviceId"

    init(database: LibraryDatabase, filesRoot: URL, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.keepFavoritesDownloaded = defaults.bool(forKey: Self.keepFavoritesKey)
        self.database = database
        self.filesRoot = filesRoot

        // This repository owns all download writes. Seed once, then merge only
        // committed rows. Keep downloads outside the songs observation region.
        if let rows = try? database.writer.read({ try DownloadRecord.fetchAll($0) }) {
            downloadIndex.update(rows)
        }
        let observation = ValueObservation.tracking { db -> LibrarySnapshot in
            try Self.fetchSnapshot(db)
        }
        observationCancellable = observation.start(
            in: database.writer,
            scheduling: .immediate,
            onError: { _ in },
            onChange: { [weak self] snapshot in
                MainActor.assumeIsolated {
                    self?.apply(snapshot)
                }
            }
        )

        savedAlbumsCancellable = ValueObservation.tracking { try SavedAlbums.live($0) }.start(
            in: database.writer,
            scheduling: .immediate,
            onError: { _ in },
            onChange: { [weak self] albums in
                MainActor.assumeIsolated { self?.applySavedAlbumRows(albums) }
            }
        )

        let listeningObservation = ValueObservation.tracking { db -> ListeningFingerprint in
            try Self.fetchListeningFingerprint(db)
        }
        listeningObservationCancellable = listeningObservation.start(
            in: database.writer,
            scheduling: .immediate,
            onError: { _ in },
            onChange: { [weak self] fingerprint in
                MainActor.assumeIsolated {
                    self?.applyListeningFingerprint(fingerprint)
                }
            }
        )
    }

    // MARK: - Portable library

    private struct Backup: Codable, Sendable {
        struct ListData: Codable, Sendable {
            let id: String
            let name: String
            let trackIds: [String]
        }
        struct Contents: Codable, Sendable {
            let favorites: [String]
            let playlists: [ListData]
            let songs: [YouTubeSong]
            var savedAlbums: [AlbumData]? = nil
        }
        struct AlbumData: Codable, Sendable {
            let id: String
            let title: String
            let artists: [YouTubeArtistRef]
            let artwork: String?
            let year: Int?
            let songs: [PortableSong]
            let savedAt: Int64
        }
        let version: Int
        let library: Contents
    }

    func exportLibrary() throws -> Data {
        let lists = playlists.map { Backup.ListData(id: $0.id, name: $0.name, trackIds: $0.entryIds) }
        let ids = favoriteIds.union(lists.flatMap(\.trackIds))
        let remote = ids.sorted().compactMap { id -> YouTubeSong? in
            guard let record = songsById[id], record.source == "youtube" else { return nil }
            return Self.youtubeSong(from: record)
        }
        return try JSONEncoder().encode(Backup(version: 1, library: .init(
            favorites: favoriteIds.sorted(), playlists: lists, songs: remote,
            savedAlbums: savedAlbums.isEmpty ? nil : savedAlbums.map {
                .init(id: $0.id, title: $0.title, artists: $0.artists, artwork: $0.artwork, year: $0.year,
                      songs: $0.songs.map(PortableSong.init), savedAt: $0.savedAt)
            }
        )))
    }

    func importLibrary(_ data: Data) throws {
        let backup = try JSONDecoder().decode(Backup.self, from: data).library
        let favorites = Set(backup.favorites)
        let ids = favorites.union(backup.playlists.flatMap(\.trackIds))
        let root = filesRoot
        try database.writer.write { db in
            var available = Set(try SongRecord.fetchAll(db).map(\.id))
            for song in backup.songs {
                let id = SongRecord.youtubeId(song.videoId)
                guard ids.contains(id), !available.contains(id) else { continue }
                guard song.videoId.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil,
                      (0...86400).contains(song.duration ?? 0) else { throw LibraryError.invalidName }
                _ = try Self.upsertRemoteSong(song, in: db, filesRoot: root, forceSaved: true)
                available.insert(id)
            }
            for id in ids {
                guard var row = try SongRecord.fetchOne(db, sql: "SELECT * FROM songs WHERE id = ?", arguments: [id]) else {
                    if id.hasPrefix("youtube:") { throw LibraryError.notFound }
                    continue
                }
                let addFavorite = favorites.contains(id) && !row.favorite
                if !row.saved || addFavorite {
                    row.saved = true
                    if addFavorite { row.favorite = true }
                    try row.save(db)
                }
                if addFavorite, row.source == "youtube", let song = Self.youtubeSong(from: row) {
                    try Self.enqueueOperation(db: db, kind: .favorite, entityId: id, baseRevision: 0,
                                              payload: SyncFavoritePayload(song: song, favorite: true))
                }
            }
            for list in backup.playlists {
                guard UUID(uuidString: list.id) != nil else { throw LibraryError.invalidName }
                let name = try Self.validatedPlaylistName(list.name)
                let existing = try PlaylistRecord.fetchOne(db, sql: "SELECT * FROM playlists WHERE id = ?", arguments: [list.id])
                let now = Self.nowMs()
                var row = existing ?? PlaylistRecord(id: list.id, name: name, createdAt: now, updatedAt: now)
                var entries = row.entryIds
                var seen = Set(entries)
                for id in list.trackIds where available.contains(id) && seen.insert(id).inserted { entries.append(id) }
                if existing != nil && entries == row.entryIds { continue }
                row.entries = CollectionRules.encode(entries)
                row.updatedAt = now
                row.revision = (existing?.revision ?? 0) + 1
                try row.save(db)
                if !row.localOnly {
                    try Self.enqueueOperation(db: db, kind: .playlist, entityId: row.id, baseRevision: row.syncRevision,
                                              payload: Self.playlistPayload(db: db, playlist: row))
                }
            }
            for album in backup.savedAlbums ?? [] where !album.songs.isEmpty {
                if let existing = try SavedAlbums.stored(db, id: album.id), !existing.deleted { continue }
                try SavedAlbums.save(db, album: YouTubeAlbumDetail(
                    id: album.id, title: album.title, artists: album.artists, artwork: album.artwork, year: album.year,
                    songs: album.songs.map(\.song), description: nil
                ), savedAt: album.savedAt, now: Self.nowMs())
            }
        }
        reloadSnapshot()
        reloadSavedAlbums()
        localChanges.send(())
    }

    // MARK: - Saved albums

    func savedAlbum(id: String) -> SavedAlbumRecord? {
        savedAlbums.first { $0.id == id }
    }

    /// Keeps the whole album in the library, or removes it; it neither downloads audio nor adds loose songs.
    func toggleSavedAlbum(_ album: YouTubeAlbumDetail) throws {
        try database.writer.write { db in
            if let stored = try SavedAlbums.stored(db, id: album.id), !stored.deleted {
                try SavedAlbums.remove(db, id: album.id, now: Self.nowMs())
            } else {
                guard !album.songs.isEmpty else { throw LibraryError.notFound }
                try SavedAlbums.save(db, album: album, now: Self.nowMs())
            }
        }
        reloadSavedAlbums()
        localChanges.send(())
    }

    nonisolated func pendingSavedAlbums(limit: Int) -> [SavedAlbumWire] {
        ((try? database.writer.read { try SavedAlbums.pending($0, limit: limit) }) ?? []).map(SavedAlbumWire.init)
    }

    nonisolated func savedAlbumsCursor() -> Int64 {
        let value = try? database.writer.read { db in
            try String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key = ?", arguments: [SavedAlbums.cursorKey])
        }
        return value.flatMap { Int64($0) } ?? 0
    }

    /// Returns whether another exchange is needed.
    nonisolated func applySavedAlbums(_ exchange: SyncSavedAlbumsExchange) -> Bool {
        (try? database.writer.write { try SavedAlbums.apply($0, exchange: exchange) }) ?? false
    }

    private func reloadSavedAlbums() {
        if let albums = try? database.writer.read({ try SavedAlbums.live($0) }) { applySavedAlbumRows(albums) }
    }

    private func applySavedAlbumRows(_ albums: [SavedAlbumRecord]) {
        guard albums != savedAlbums else { return }
        savedAlbumRevision &+= 1
        savedAlbums = albums
    }

    // MARK: - Songs & favorites

    func saveMissingRemoteSongs(_ songs: [YouTubeSong]) throws {
        var seen = Set<String>()
        let missing = songs.filter {
            songsById[SongRecord.youtubeId($0.videoId)] == nil && seen.insert($0.videoId).inserted
        }
        guard !missing.isEmpty else { return }
        let root = filesRoot
        try database.writer.write { db in
            for song in missing {
                _ = try Self.upsertRemoteSong(song, in: db, filesRoot: root)
            }
        }
        reloadSnapshot()
    }

    func saveRemote(_ song: YouTubeSong) throws -> SongRecord {
        let root = filesRoot
        let record = try database.writer.write { db -> SongRecord in
            try Self.upsertRemoteSong(song, in: db, filesRoot: root)
        }
        reloadSnapshot()
        return record
    }

    func toggleFavorite(_ song: YouTubeSong) throws {
        let saved = try saveRemote(song)
        try toggleFavorite(id: saved.id)
    }

    func toggleFavorite(id: String) throws {
        let enqueued = try database.writer.write { db -> Bool in
            guard var current = try SongRecord.fetchOne(
                db,
                sql: "SELECT * FROM songs WHERE id = ?",
                arguments: [id]
            ) else {
                throw LibraryError.notFound
            }
            current.favorite.toggle()
            if current.favorite {
                current.saved = true
            }
            try current.save(db)

            if current.source == "youtube", let ytSong = Self.youtubeSong(from: current) {
                let payload = SyncFavoritePayload(song: ytSong, favorite: current.favorite)
                try Self.enqueueOperation(
                    db: db,
                    kind: .favorite,
                    entityId: current.id,
                    baseRevision: 0,
                    payload: payload
                )
                return true
            }
            return false
        }
        reloadSnapshot()
        if enqueued {
            localChanges.send(())
        }
    }

    func isFavorite(_ id: String) -> Bool {
        favoriteIds.contains(id)
    }

    func song(id: String) -> SongRecord? {
        try? database.writer.read { db in
            try SongRecord.fetchOne(
                db,
                sql: "SELECT * FROM songs WHERE id = ?",
                arguments: [id]
            )
        }
    }

    func localFileURL(for song: SongRecord) -> URL? {
        guard let path = song.path, !path.isEmpty else { return nil }
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path)
        }
        return filesRoot.appendingPathComponent(path, isDirectory: false)
    }

    @discardableResult
    func deleteLocalSong(id: String) throws -> Bool {
        let now = Self.nowMs()
        let result = try database.writer.write { db -> (deleted: Bool, song: SongRecord?, removeArtwork: Bool) in
            guard let song = try SongRecord.fetchOne(
                db,
                sql: "SELECT * FROM songs WHERE id = ?",
                arguments: [id]
            ), song.source == "local" else {
                return (false, nil, false)
            }
            try db.execute(sql: "DELETE FROM songs WHERE id = ?", arguments: [id])
            let playlists = try PlaylistRecord.fetchAll(db, sql: "SELECT * FROM playlists")
            for var playlist in playlists {
                let entries = CollectionRules.entries(playlist.entries)
                guard entries.contains(id) else { continue }
                playlist.entries = CollectionRules.encode(entries.filter { $0 != id })
                playlist.revision += 1
                playlist.updatedAt = now
                try playlist.save(db)
            }
            var removeArtwork = false
            if let artwork = song.artwork, !artwork.isEmpty {
                let remaining = try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM songs WHERE artwork = ?",
                    arguments: [artwork]
                ) ?? 0
                removeArtwork = remaining == 0
            }
            return (true, song, removeArtwork)
        }
        guard result.deleted, let song = result.song else { return false }

        let rootPath = filesRoot.standardizedFileURL.path
        func removeOwnedFile(_ url: URL?) {
            guard let url else { return }
            let standardized = url.standardizedFileURL
            guard standardized.path.hasPrefix(rootPath + "/") else { return }
            try? FileManager.default.removeItem(at: standardized)
        }
        removeOwnedFile(localFileURL(for: song))
        if result.removeArtwork, let artwork = song.artwork, !artwork.isEmpty {
            let artURL = artwork.hasPrefix("/")
                ? URL(fileURLWithPath: artwork)
                : filesRoot.appendingPathComponent(artwork, isDirectory: false)
            removeOwnedFile(artURL)
        }
        reloadSnapshot()
        return true
    }

    // MARK: - Playlists

    func createPlaylist(name: String, localOnly: Bool = false) throws -> PlaylistRecord {
        let trimmed = try Self.validatedPlaylistName(name)
        let now = Self.nowMs()
        let record = PlaylistRecord(
            id: UUID().uuidString.lowercased(),
            name: trimmed,
            entries: "[]",
            revision: 1,
            syncRevision: 0,
            keepDownloaded: false,
            localOnly: localOnly,
            createdAt: now,
            updatedAt: now
        )
        try database.writer.write { db in
            try record.save(db)
            if !record.localOnly {
                let payload = try Self.playlistPayload(db: db, playlist: record)
                try Self.enqueueOperation(
                    db: db,
                    kind: .playlist,
                    entityId: record.id,
                    baseRevision: record.syncRevision,
                    payload: payload
                )
            }
        }
        reloadSnapshot()
        if !record.localOnly {
            localChanges.send(())
        }
        return record
    }

    /// Idempotent bulk playlist creation for importers (e.g. Spotify): if a playlist with `id` already exists
    /// it is returned untouched. Otherwise inserts the playlist with all `songIds` (songs must already be saved)
    /// and enqueues a single outbox operation in one write transaction, reloading the snapshot once.
    @discardableResult
    func createPlaylist(id: String, name: String, songIds: [String]) throws -> PlaylistRecord {
        let clamped = Self.clampedName(name)
        let now = Self.nowMs()
        var seen: Set<String> = []
        var uniqueIds: [String] = []
        uniqueIds.reserveCapacity(songIds.count)
        for songId in songIds where seen.insert(songId).inserted {
            uniqueIds.append(songId)
        }

        let (record, created) = try database.writer.write { db -> (PlaylistRecord, Bool) in
            if let existing = try PlaylistRecord.fetchOne(
                db,
                sql: "SELECT * FROM playlists WHERE id = ?",
                arguments: [id]
            ) {
                return (existing, false)
            }
            guard !clamped.isEmpty else {
                throw LibraryError.invalidName
            }
            for songId in uniqueIds {
                try db.execute(
                    sql: "UPDATE songs SET saved = 1 WHERE id = ?",
                    arguments: [songId]
                )
            }
            let playlist = PlaylistRecord(
                id: id,
                name: clamped,
                entries: CollectionRules.encode(uniqueIds),
                revision: 1,
                syncRevision: 0,
                keepDownloaded: false,
                localOnly: false,
                createdAt: now,
                updatedAt: now
            )
            try playlist.save(db)
            let payload = try Self.playlistPayload(db: db, playlist: playlist)
            try Self.enqueueOperation(
                db: db,
                kind: .playlist,
                entityId: playlist.id,
                baseRevision: playlist.syncRevision,
                payload: payload
            )
            return (playlist, true)
        }
        if created {
            reloadSnapshot()
            localChanges.send(())
        }
        return record
    }

    func renamePlaylist(id: String, name: String) throws {
        let trimmed = try Self.validatedPlaylistName(name)
        let now = Self.nowMs()
        let enqueued = try database.writer.write { db -> Bool in
            guard var playlist = try PlaylistRecord.fetchOne(
                db,
                sql: "SELECT * FROM playlists WHERE id = ?",
                arguments: [id]
            ) else {
                throw LibraryError.notFound
            }
            playlist.name = trimmed
            playlist.revision += 1
            playlist.updatedAt = now
            try playlist.save(db)
            if !playlist.localOnly {
                let payload = try Self.playlistPayload(db: db, playlist: playlist)
                try Self.enqueueOperation(
                    db: db,
                    kind: .playlist,
                    entityId: playlist.id,
                    baseRevision: playlist.syncRevision,
                    payload: payload
                )
                return true
            }
            return false
        }
        reloadSnapshot()
        if enqueued {
            localChanges.send(())
        }
    }

    func addToPlaylist(id: String, song: YouTubeSong) throws {
        let saved = try saveRemote(song)
        try addToPlaylist(id: id, songId: saved.id)
    }

    func addToPlaylist(id: String, songId: String) throws {
        let now = Self.nowMs()
        let enqueued = try database.writer.write { db -> Bool in
            guard var playlist = try PlaylistRecord.fetchOne(
                db,
                sql: "SELECT * FROM playlists WHERE id = ?",
                arguments: [id]
            ) else {
                throw LibraryError.notFound
            }
            try db.execute(
                sql: "UPDATE songs SET saved = 1 WHERE id = ?",
                arguments: [songId]
            )
            var entries = CollectionRules.entries(playlist.entries)
            if !entries.contains(songId) {
                entries.append(songId)
                playlist.entries = CollectionRules.encode(entries)
                playlist.revision += 1
                playlist.updatedAt = now
                try playlist.save(db)
                if !playlist.localOnly {
                    let payload = try Self.playlistPayload(db: db, playlist: playlist)
                    try Self.enqueueOperation(
                        db: db,
                        kind: .playlist,
                        entityId: playlist.id,
                        baseRevision: playlist.syncRevision,
                        payload: payload
                    )
                    return true
                }
            }
            return false
        }
        reloadSnapshot()
        if enqueued {
            localChanges.send(())
        }
    }

    func removeFromPlaylist(id: String, at index: Int) throws {
        let now = Self.nowMs()
        let enqueued = try database.writer.write { db -> Bool in
            guard var playlist = try PlaylistRecord.fetchOne(
                db,
                sql: "SELECT * FROM playlists WHERE id = ?",
                arguments: [id]
            ) else {
                throw LibraryError.notFound
            }
            var entries = CollectionRules.entries(playlist.entries)
            guard entries.indices.contains(index) else { return false }
            entries.remove(at: index)
            playlist.entries = CollectionRules.encode(entries)
            playlist.revision += 1
            playlist.updatedAt = now
            try playlist.save(db)
            if !playlist.localOnly {
                let payload = try Self.playlistPayload(db: db, playlist: playlist)
                try Self.enqueueOperation(
                    db: db,
                    kind: .playlist,
                    entityId: playlist.id,
                    baseRevision: playlist.syncRevision,
                    payload: payload
                )
                return true
            }
            return false
        }
        reloadSnapshot()
        if enqueued {
            localChanges.send(())
        }
    }

    func movePlaylistEntry(id: String, from: Int, to: Int) throws {
        let now = Self.nowMs()
        let enqueued = try database.writer.write { db -> Bool in
            guard var playlist = try PlaylistRecord.fetchOne(
                db,
                sql: "SELECT * FROM playlists WHERE id = ?",
                arguments: [id]
            ) else {
                throw LibraryError.notFound
            }
            var entries = CollectionRules.entries(playlist.entries)
            guard entries.indices.contains(from), from != to else { return false }
            let moved = entries.remove(at: from)
            let target = max(0, min(to, entries.count))
            entries.insert(moved, at: target)
            playlist.entries = CollectionRules.encode(entries)
            playlist.revision += 1
            playlist.updatedAt = now
            try playlist.save(db)
            if !playlist.localOnly {
                let payload = try Self.playlistPayload(db: db, playlist: playlist)
                try Self.enqueueOperation(
                    db: db,
                    kind: .playlist,
                    entityId: playlist.id,
                    baseRevision: playlist.syncRevision,
                    payload: payload
                )
                return true
            }
            return false
        }
        reloadSnapshot()
        if enqueued {
            localChanges.send(())
        }
    }

    func deletePlaylist(id: String) throws {
        let now = Self.nowMs()
        let enqueued = try database.writer.write { db -> Bool in
            let existing = try PlaylistRecord.fetchOne(
                db,
                sql: "SELECT * FROM playlists WHERE id = ?",
                arguments: [id]
            )
            if let existing {
                let locals = CollectionRules.entries(existing.entries).filter { !$0.hasPrefix("youtube:") }
                if !locals.isEmpty {
                    let preserved = PlaylistRecord(
                        id: UUID().uuidString.lowercased(),
                        name: "\(existing.name) (local)",
                        entries: CollectionRules.encode(locals),
                        revision: 1,
                        syncRevision: 0,
                        keepDownloaded: false,
                        localOnly: true,
                        createdAt: now,
                        updatedAt: now
                    )
                    try preserved.save(db)
                }
            }
            try db.execute(
                sql: "DELETE FROM playlists WHERE id = ?",
                arguments: [id]
            )
            if let existing, !existing.localOnly {
                try Self.enqueueOperation(
                    db: db,
                    kind: .deletePlaylist,
                    entityId: existing.id,
                    baseRevision: existing.syncRevision,
                    payload: SyncEmptyPayload()
                )
                return true
            }
            return false
        }
        reloadSnapshot()
        if enqueued {
            localChanges.send(())
        }
    }

    func playlistEntries(id: String) -> [PlaylistEntry] {
        let result: [PlaylistEntry]? = try? database.writer.read { db in
            guard let playlist = try PlaylistRecord.fetchOne(
                db,
                sql: "SELECT * FROM playlists WHERE id = ?",
                arguments: [id]
            ) else {
                return []
            }
            let ids = CollectionRules.entries(playlist.entries)
            guard !ids.isEmpty else { return [] }
            let rows = try SongRecord.fetchAll(db, keys: ids)
            var byId: [String: SongRecord] = [:]
            byId.reserveCapacity(rows.count)
            for row in rows {
                byId[row.id] = row
            }
            return ids.enumerated().compactMap { index, songId in
                guard let song = byId[songId] else { return nil }
                return PlaylistEntry(index: index, song: song)
            }
        }
        return result ?? []
    }

    func playlistSongs(id: String) -> [SongRecord] {
        playlistEntries(id: id).map(\.song)
    }

    /// Toggles the device-local `keepDownloaded` flag on a playlist without enqueuing a remote sync op.
    func setPlaylistKeepDownloaded(id: String, keepDownloaded: Bool) throws {
        let now = Self.nowMs()
        try database.writer.write { db in
            guard var playlist = try PlaylistRecord.fetchOne(
                db,
                sql: "SELECT * FROM playlists WHERE id = ?",
                arguments: [id]
            ) else {
                throw LibraryError.notFound
            }
            guard playlist.keepDownloaded != keepDownloaded else { return }
            playlist.keepDownloaded = keepDownloaded
            playlist.updatedAt = now
            try playlist.save(db)
        }
        reloadSnapshot()
    }

    func setKeepFavoritesDownloaded(_ enabled: Bool) {
        guard enabled != keepFavoritesDownloaded else { return }
        defaults.set(enabled, forKey: Self.keepFavoritesKey)
        keepFavoritesDownloaded = enabled
        if enabled {
            let ids = CollectionRules.downloadableSongs(favorites, downloads: downloads).map(\.id)
            if !ids.isEmpty { keepDownloadedEnqueuer?(ids) }
        }
    }

    /// Returns YouTube song IDs belonging to maintained collections with `keepDownloaded == true` that are not yet
    /// `offlineReady` and have no existing download record, matching Android's `Downloads.syncCollections()`.
    func pendingKeepDownloadedSongIds(playlistId: String? = nil) -> [String] {
        let targets: [PlaylistRecord]
        if let playlistId {
            targets = playlists.filter { $0.id == playlistId && $0.keepDownloaded }
        } else {
            targets = playlists.filter(\.keepDownloaded)
        }
        let entries = targets.flatMap(\.entryIds).compactMap { songsById[$0] }
        let songs = playlistId == nil && keepFavoritesDownloaded ? entries + favorites : entries
        return CollectionRules.downloadableSongs(songs, downloads: downloads, automatic: true).map(\.id)
    }

    // MARK: - Real length

    /// Corrects a stored length that is twice the one measured in the file.
    func correctLength(songId: String, seconds: Double) {
        guard let stored = songsById[songId]?.duration,
              SongLength.isDoubled(Double(stored) / 1000.0, known: seconds) else { return }
        let changed = (try? database.writer.write { db in
            try SongLength.correct(songId: songId, seconds: seconds, in: db)
        }) ?? false
        if changed { reloadSnapshot() }
    }

    // MARK: - Local file import

    func importFiles(_ urls: [URL]) async -> ImportSummary {
        let database = self.database
        let filesRoot = self.filesRoot
        let summary = await Task.detached(priority: .utility) {
            await Self.performImport(urls: urls, database: database, filesRoot: filesRoot)
        }.value
        reloadSnapshot()
        return summary
    }

    // MARK: - Downloads persistence

    func setDownload(_ record: DownloadRecord) throws {
        try setDownloads([record])
    }

    func setDownloads(_ records: [DownloadRecord]) throws {
        guard !records.isEmpty else { return }
        let changed = try database.writer.write { db in
            try Self.persistDownloads(records, in: db)
        }
        downloadIndex.update(records)
        if changed { reloadSnapshot() }
    }

    /// GRDB serializes writes with pause/remove. Check the transfer token inside
    /// the transaction too, in case a newer command reached the writer first.
    func persistTransfer(_ record: DownloadRecord, isValid: @escaping @Sendable () -> Bool) async throws {
        try await database.writer.write { db in
            guard isValid() else { throw CancellationError() }
            _ = try Self.persistDownloads([record], in: db)
        }
        guard isValid() else { throw CancellationError() }
        downloadIndex.update([record])
        // Only actual offlineReady changes trigger the existing song observation.
    }

    nonisolated private static func persistDownloads(_ records: [DownloadRecord], in db: Database) throws -> Bool {
        let save = try db.cachedStatement(sql: """
            INSERT INTO downloads (id, state, bytes, total, hash, error, updatedAt)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET state=excluded.state, bytes=excluded.bytes,
                total=excluded.total, hash=excluded.hash, error=excluded.error, updatedAt=excluded.updatedAt
            """)
        let offline = try db.cachedStatement(sql: "UPDATE songs SET offlineReady = ? WHERE id = ? AND offlineReady <> ?")
        var changed = false
        for row in records {
            try save.execute(arguments: [row.id, row.state, row.bytes, row.total, row.hash, row.error, row.updatedAt])
            let ready = row.downloadState == .ready ? 1 : 0
            try offline.execute(arguments: [ready, row.id, ready])
            if db.changesCount > 0 { changed = true }
        }
        return changed
    }

    func removeDownload(id: String) throws {
        try removeDownloads(ids: [id])
    }

    func removeDownloads(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        let changed = try database.writer.write { db in
            let remove = try db.cachedStatement(sql: "DELETE FROM downloads WHERE id = ?")
            let reset = try db.cachedStatement(sql: "UPDATE songs SET offlineReady = 0 WHERE id = ? AND offlineReady <> 0")
            var changed = false
            for id in ids {
                try remove.execute(arguments: [id])
                try reset.execute(arguments: [id])
                if db.changesCount > 0 { changed = true }
            }
            return changed
        }
        downloadIndex.update([], removing: ids)
        if changed { reloadSnapshot() }
    }

    func download(id: String) -> DownloadRecord? {
        try? database.writer.read { db in
            try DownloadRecord.fetchOne(
                db,
                sql: "SELECT * FROM downloads WHERE id = ?",
                arguments: [id]
            )
        }
    }

    // MARK: - Listening history

    func recordListening(songId: String, day: String, deltaMs: Int64, counted: Bool, at: Date) throws {
        try database.writer.write { db in
            try Self.writeListening(db, songId: songId, day: day, deltaMs: deltaMs, counted: counted, at: at)
        }
        reloadListeningFingerprint()
    }

    nonisolated private static func writeListening(_ db: Database, songId: String, day: String,
                                                   deltaMs: Int64, counted: Bool, at: Date) throws {
        let id = "\(day):\(songId)"
        let atMs = Int64((at.timeIntervalSince1970 * 1000.0).rounded())
        let safeDelta = max(Int64(0), deltaMs)
        let existing = try ListeningRecord.fetchOne(
            db,
            sql: "SELECT * FROM listening WHERE id = ?",
            arguments: [id]
        )
        let next = ListeningRecord(
            id: id,
            songId: songId,
            day: day,
            listenedMs: (existing?.listenedMs ?? 0) + safeDelta,
            plays: (existing?.plays ?? 0) + (counted ? 1 : 0),
            lastPlayedAt: max(existing?.lastPlayedAt ?? 0, atMs)
        )
        try next.save(db)
    }

    /// Enqueue immediately on GRDB’s serial writer. One commit exposes consistent totals
    /// and session data even when a pause is followed immediately by a skip or resume.
    func enqueueListening(songId: String, deltas: [String: Int64], countedDay: String?,
                          at: Date, session: ListeningSessionRecord?) {
        guard !deltas.isEmpty || countedDay != nil || session != nil else { return }
        let cachedID = cachedListeningDeviceId
        database.writer.asyncWrite({ db -> String? in
            var totals = deltas
            if let countedDay, totals[countedDay] == nil { totals[countedDay] = 0 }
            for (day, delta) in totals {
                try Self.writeListening(db, songId: songId, day: day, deltaMs: delta,
                                        counted: day == countedDay, at: at)
            }
            guard var record = session else { return nil }
            record.deviceId = try cachedID ?? Self.resolveListeningDeviceId(db)
            record.durationMs = ListeningSessionRecord.sanitizedDurationMs(record.durationMs)
            try record.save(db)
            return record.deviceId
        }, completion: { [weak self] _, result in
            guard case let .success(deviceID?) = result else { return }
            Task { @MainActor [weak self] in
                self?.cachedListeningDeviceId = deviceID
                self?.sessionChanges.send(())
            }
        })
    }

    func upsertSession(_ session: ListeningSessionRecord) throws {
        var normalized = session
        normalized.durationMs = ListeningSessionRecord.sanitizedDurationMs(session.durationMs)
        let record = normalized
        try database.writer.write { db in
            try record.save(db)
        }
        if !record.remote {
            sessionChanges.send(())
        }
    }

    func listeningDeviceId() -> String {
        if let cached = cachedListeningDeviceId {
            return cached
        }
        let resolved = (try? database.writer.write { try Self.resolveListeningDeviceId($0) })
            ?? UUID().uuidString.lowercased()
        cachedListeningDeviceId = resolved
        return resolved
    }

    nonisolated private static func resolveListeningDeviceId(_ db: Database) throws -> String {
        let key = Self.listeningDeviceIdKey
        if let existing = try String.fetchOne(
            db,
            sql: "SELECT value FROM sync_meta WHERE key = ?",
            arguments: [key]
        ), UUID(uuidString: existing) != nil {
            return existing
        }
        let created = UUID().uuidString.lowercased()
        try db.execute(
            sql: "INSERT OR REPLACE INTO sync_meta (key, value) VALUES (?, ?)",
            arguments: [key, created]
        )
        return created
    }

    func recentSongs(limit: Int = 12) -> [SongRecord] {
        guard limit > 0 else { return [] }
        let rows: [SongRecord]? = try? database.writer.read { db in
            try SongRecord.fetchAll(
                db,
                sql: """
                SELECT s.*
                FROM songs s
                INNER JOIN (
                    SELECT songId, MAX(lastPlayedAt) AS latestPlayedAt
                    FROM listening
                    GROUP BY songId
                ) l ON l.songId = s.id
                ORDER BY l.latestPlayedAt DESC, s.id ASC
                LIMIT ?
                """,
                arguments: [limit]
            )
        }
        return rows ?? []
    }

    /// Returns the most played songs since `day` (inclusive `YYYY-MM-DD`, or all time when `nil`),
    /// ordered by total plays descending and broken by total listened milliseconds descending.
    func mostPlayed(since day: String?, limit: Int = 50) -> [MostPlayedSong] {
        guard limit > 0 else { return [] }
        return (try? database.writer.read { db in
            try Self.readMostPlayed(db: db, since: day, limit: limit)
        }) ?? []
    }

    /// Returns aggregate plays and listened milliseconds since `day` (inclusive `YYYY-MM-DD`, or all time when `nil`).
    func listeningTotals(since day: String?) -> ListeningTotals {
        (try? database.writer.read { db in
            try Self.readListeningTotals(db: db, since: day)
        }) ?? .zero
    }

    /// Aggregates listening history by primary artist since `day` (inclusive `YYYY-MM-DD`, or all time when `nil`).
    func topArtists(since day: String?, limit: Int = 10) -> [MostPlayedArtist] {
        guard limit > 0 else { return [] }
        return (try? database.writer.read { db in
            try Self.readTopArtists(db: db, since: day, limit: limit)
        }) ?? []
    }

    /// Loads totals, ranked songs, and top artists in one off-main-thread SQLite read transaction.
    func mostPlayedSnapshot(
        since day: String?,
        songLimit: Int = 50,
        artistLimit: Int = 10
    ) async -> MostPlayedSnapshot {
        let database = self.database
        return await Task.detached(priority: .userInitiated) {
            (try? database.writer.read { db in
                let totals = try Self.readListeningTotals(db: db, since: day)
                let songs = try Self.readMostPlayed(db: db, since: day, limit: songLimit)
                let artists = try Self.readTopArtists(db: db, since: day, limit: artistLimit)
                return MostPlayedSnapshot(totals: totals, songs: songs, artists: artists)
            }) ?? .empty
        }.value
    }

    /// Returns all-time plays and listened milliseconds keyed by `songId` for library sorting.
    func listeningStatsBySong() -> [String: SongListeningStats] {
        (try? database.writer.read { db in
            try Self.readListeningStatsBySong(db: db)
        }) ?? [:]
    }

    /// Loads all-time per-song listening stats off the main thread for library sorting.
    func fetchListeningStatsBySong() async -> [String: SongListeningStats] {
        let database = self.database
        return await Task.detached(priority: .userInitiated) {
            (try? database.writer.read { db in
                try Self.readListeningStatsBySong(db: db)
            }) ?? [:]
        }.value
    }

    nonisolated private static func readMostPlayed(
        db: Database,
        since day: String?,
        limit: Int
    ) throws -> [MostPlayedSong] {
        guard limit > 0 else { return [] }
        let sql: String
        let arguments: StatementArguments
        if let day {
            sql = """
            SELECT s.*, l.totalPlays, l.totalListenedMs
            FROM songs s
            INNER JOIN (
                SELECT songId,
                       SUM(plays) AS totalPlays,
                       SUM(listenedMs) AS totalListenedMs,
                       MAX(lastPlayedAt) AS latestPlayedAt
                FROM listening
                WHERE day >= ?
                GROUP BY songId
                HAVING SUM(plays) > 0 OR SUM(listenedMs) > 0
            ) l ON l.songId = s.id
            ORDER BY l.totalPlays DESC, l.totalListenedMs DESC, l.latestPlayedAt DESC, s.id ASC
            LIMIT ?
            """
            arguments = [day, limit]
        } else {
            sql = """
            SELECT s.*, l.totalPlays, l.totalListenedMs
            FROM songs s
            INNER JOIN (
                SELECT songId,
                       SUM(plays) AS totalPlays,
                       SUM(listenedMs) AS totalListenedMs,
                       MAX(lastPlayedAt) AS latestPlayedAt
                FROM listening
                GROUP BY songId
                HAVING SUM(plays) > 0 OR SUM(listenedMs) > 0
            ) l ON l.songId = s.id
            ORDER BY l.totalPlays DESC, l.totalListenedMs DESC, l.latestPlayedAt DESC, s.id ASC
            LIMIT ?
            """
            arguments = [limit]
        }

        let rows = try Row.fetchAll(db, sql: sql, arguments: arguments)
        return try rows.map { row in
            let song = try SongRecord(row: row)
            let plays = (row["totalPlays"] as Int?) ?? 0
            let listenedMs = (row["totalListenedMs"] as Int64?) ?? 0
            return MostPlayedSong(song: song, plays: plays, listenedMs: listenedMs)
        }
    }

    nonisolated private static func readListeningTotals(
        db: Database,
        since day: String?
    ) throws -> ListeningTotals {
        let row: Row?
        if let day {
            row = try Row.fetchOne(
                db,
                sql: """
                SELECT COALESCE(SUM(plays), 0) AS totalPlays,
                       COALESCE(SUM(listenedMs), 0) AS totalListenedMs
                FROM listening
                WHERE day >= ?
                """,
                arguments: [day]
            )
        } else {
            row = try Row.fetchOne(
                db,
                sql: """
                SELECT COALESCE(SUM(plays), 0) AS totalPlays,
                       COALESCE(SUM(listenedMs), 0) AS totalListenedMs
                FROM listening
                """
            )
        }
        guard let row else { return .zero }
        let plays = (row["totalPlays"] as Int?) ?? 0
        let listenedMs = (row["totalListenedMs"] as Int64?) ?? 0
        return ListeningTotals(plays: plays, listenedMs: listenedMs)
    }

    nonisolated private static func readTopArtists(
        db: Database,
        since day: String?,
        limit: Int
    ) throws -> [MostPlayedArtist] {
        guard limit > 0 else { return [] }
        let sql: String
        let arguments: StatementArguments
        if let day {
            sql = """
            SELECT s.artist, s.artistId, s.artwork, s.metadata, l.totalPlays, l.totalListenedMs
            FROM songs s
            INNER JOIN (
                SELECT songId,
                       SUM(plays) AS totalPlays,
                       SUM(listenedMs) AS totalListenedMs
                FROM listening
                WHERE day >= ?
                GROUP BY songId
                HAVING SUM(plays) > 0 OR SUM(listenedMs) > 0
            ) l ON l.songId = s.id
            """
            arguments = [day]
        } else {
            sql = """
            SELECT s.artist, s.artistId, s.artwork, s.metadata, l.totalPlays, l.totalListenedMs
            FROM songs s
            INNER JOIN (
                SELECT songId,
                       SUM(plays) AS totalPlays,
                       SUM(listenedMs) AS totalListenedMs
                FROM listening
                GROUP BY songId
                HAVING SUM(plays) > 0 OR SUM(listenedMs) > 0
            ) l ON l.songId = s.id
            """
            arguments = StatementArguments()
        }

        struct ArtistMetadata: Decodable {
            let artists: [String]?
        }

        struct Accumulator {
            var name: String
            var artistId: String?
            var artwork: String?
            var plays: Int
            var listenedMs: Int64
        }

        let rows = try Row.fetchAll(db, sql: sql, arguments: arguments)
        guard !rows.isEmpty else { return [] }

        let decoder = JSONDecoder()
        var byKey: [String: Accumulator] = [:]
        for row in rows {
            let rawArtist: String = row["artist"] ?? ""
            let metadata: String = row["metadata"] ?? "{}"
            var primary = ""
            if metadata.contains("\"artists\""),
               let data = metadata.data(using: .utf8),
               let decoded = try? decoder.decode(ArtistMetadata.self, from: data),
               let first = decoded.artists?.first {
                primary = first.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let fallback = rawArtist.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = primary.isEmpty ? fallback : primary
            guard !displayName.isEmpty else { continue }

            let plays = (row["totalPlays"] as Int?) ?? 0
            let listenedMs = (row["totalListenedMs"] as Int64?) ?? 0
            let rawArtwork: String? = row["artwork"]
            let rawArtistId: String? = row["artistId"]
            let candidateArtwork = (rawArtwork?.isEmpty == false) ? rawArtwork : nil
            let candidateArtistId = (rawArtistId?.isEmpty == false) ? rawArtistId : nil
            let key = displayName.lowercased()

            if var existing = byKey[key] {
                existing.plays += plays
                existing.listenedMs += listenedMs
                if existing.artistId == nil { existing.artistId = candidateArtistId }
                if existing.artwork == nil { existing.artwork = candidateArtwork }
                byKey[key] = existing
            } else {
                byKey[key] = Accumulator(
                    name: displayName,
                    artistId: candidateArtistId,
                    artwork: candidateArtwork,
                    plays: plays,
                    listenedMs: listenedMs
                )
            }
        }

        return byKey.values
            .sorted { lhs, rhs in
                if lhs.plays != rhs.plays { return lhs.plays > rhs.plays }
                if lhs.listenedMs != rhs.listenedMs { return lhs.listenedMs > rhs.listenedMs }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            .prefix(limit)
            .map {
                MostPlayedArtist(
                    name: $0.name,
                    artistId: $0.artistId,
                    artwork: $0.artwork,
                    plays: $0.plays,
                    listenedMs: $0.listenedMs
                )
            }
    }

    nonisolated private static func readListeningStatsBySong(
        db: Database
    ) throws -> [String: SongListeningStats] {
        let rows = try Row.fetchAll(
            db,
            sql: """
            SELECT songId,
                   COALESCE(SUM(plays), 0) AS totalPlays,
                   COALESCE(SUM(listenedMs), 0) AS totalListenedMs
            FROM listening
            GROUP BY songId
            """
        )
        var result: [String: SongListeningStats] = [:]
        result.reserveCapacity(rows.count)
        for row in rows {
            guard let songId: String = row["songId"] else { continue }
            let plays = (row["totalPlays"] as Int?) ?? 0
            let listenedMs = (row["totalListenedMs"] as Int64?) ?? 0
            result[songId] = SongListeningStats(plays: plays, listenedMs: listenedMs)
        }
        return result
    }

    // MARK: - Sync outbox & remote changes

    nonisolated func pendingOperations(limit: Int = SyncProtocol.maxOperationsPerExchange) throws -> [SyncOperation] {
        let safeLimit = max(1, limit)
        let rows: [OutboxRecord] = try database.writer.read { db in
            try OutboxRecord.fetchAll(
                db,
                sql: "SELECT * FROM outbox ORDER BY sequence ASC LIMIT ?",
                arguments: [safeLimit]
            )
        }
        return rows.compactMap(Self.decodeSyncOperation(from:))
    }

    nonisolated func acknowledge(_ acks: [SyncAcknowledgement], sentOperations: [SyncOperation]) throws {
        guard !acks.isEmpty, !sentOperations.isEmpty else { return }
        var sentById: [String: SyncOperation] = [:]
        sentById.reserveCapacity(sentOperations.count)
        for op in sentOperations {
            sentById[op.operationId] = op
        }
        try database.writer.write { db in
            for ack in acks {
                guard let sentOp = sentById[ack.operationId] else { continue }
                try db.execute(
                    sql: "DELETE FROM outbox WHERE operationId = ?",
                    arguments: [ack.operationId]
                )
                try db.execute(
                    sql: "INSERT OR REPLACE INTO sync_meta (key, value) VALUES (?, ?)",
                    arguments: ["revision:\(sentOp.entityId)", String(ack.revision)]
                )
                try db.execute(
                    sql: "UPDATE outbox SET baseRevision = ? WHERE entityId = ? AND sequence > ?",
                    arguments: [ack.revision, sentOp.entityId, sentOp.sequence]
                )
                try db.execute(
                    sql: "UPDATE playlists SET syncRevision = ? WHERE id = ?",
                    arguments: [ack.revision, sentOp.entityId]
                )
            }
        }
    }

    /// Applies remote changes from Windows without enqueuing any outbox operations.
    nonisolated func applyRemote(_ changes: [SyncChange]) throws {
        guard !changes.isEmpty else { return }
        let root = filesRoot
        let now = Self.nowMs()
        try database.writer.write { db in
            for change in changes {
                let pendingCount = try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM outbox WHERE entityId = ?",
                    arguments: [change.entityId]
                ) ?? 0
                if pendingCount > 0 { continue }

                let metaRev = (try String.fetchOne(
                    db,
                    sql: "SELECT value FROM sync_meta WHERE key = ?",
                    arguments: ["revision:\(change.entityId)"]
                )).flatMap(Int64.init) ?? 0
                let existingPlaylist = try PlaylistRecord.fetchOne(
                    db,
                    sql: "SELECT * FROM playlists WHERE id = ?",
                    arguments: [change.entityId]
                )
                let known = max(metaRev, existingPlaylist?.syncRevision ?? 0)
                if change.revision < known { continue }

                try db.execute(
                    sql: "INSERT OR REPLACE INTO sync_meta (key, value) VALUES (?, ?)",
                    arguments: ["revision:\(change.entityId)", String(change.revision)]
                )

                switch change.kind {
                case .favorite:
                    guard case .favorite(let favPayload) = change.payload else { continue }
                    _ = try Self.upsertRemoteSong(
                        favPayload.song,
                        in: db,
                        filesRoot: root,
                        forceSaved: favPayload.favorite,
                        favoriteOverride: favPayload.favorite
                    )

                case .playlist:
                    if change.deleted {
                        if let existingPlaylist {
                            let locals = CollectionRules.entries(existingPlaylist.entries).filter { !$0.hasPrefix("youtube:") }
                            if !locals.isEmpty {
                                let preserved = PlaylistRecord(
                                    id: UUID().uuidString.lowercased(),
                                    name: "\(existingPlaylist.name) (local)",
                                    entries: CollectionRules.encode(locals),
                                    revision: 1,
                                    syncRevision: 0,
                                    keepDownloaded: false,
                                    localOnly: true,
                                    createdAt: now,
                                    updatedAt: now
                                )
                                try preserved.save(db)
                            }
                        }
                        try db.execute(
                            sql: "DELETE FROM playlists WHERE id = ?",
                            arguments: [change.entityId]
                        )
                    } else {
                        guard case .playlist(let plPayload) = change.payload else { continue }
                        for song in plPayload.songs {
                            _ = try Self.upsertRemoteSong(
                                song,
                                in: db,
                                filesRoot: root,
                                forceSaved: true
                            )
                        }
                        let existingEntries = existingPlaylist.map { CollectionRules.entries($0.entries) } ?? []
                        let combined = CollectionRules.applyPortable(
                            existing: existingEntries,
                            incoming: plPayload.trackIds
                        )
                        let updated = PlaylistRecord(
                            id: change.entityId,
                            name: plPayload.name,
                            entries: CollectionRules.encode(combined),
                            revision: existingPlaylist?.revision ?? 1,
                            syncRevision: change.revision,
                            keepDownloaded: existingPlaylist?.keepDownloaded ?? false,
                            localOnly: existingPlaylist?.localOnly ?? false,
                            createdAt: existingPlaylist?.createdAt ?? now,
                            updatedAt: now
                        )
                        try updated.save(db)
                    }
                }
            }
        }
    }

    nonisolated func clearPendingOperations() throws {
        try database.writer.write { db in
            try db.execute(sql: "DELETE FROM outbox")
        }
    }

    nonisolated func resetAndSeedLibrary() throws {
        try database.writer.write { db in
            try db.execute(sql: "DELETE FROM sync_meta WHERE key LIKE 'revision:%'")
            try SavedAlbums.reset(db)
            var sequence = (try String.fetchOne(
                db,
                sql: "SELECT value FROM sync_meta WHERE key = 'sequence'"
            )).flatMap(Int64.init) ?? 0

            let favoriteSongs = try SongRecord.fetchAll(
                db,
                sql: "SELECT * FROM songs WHERE source = 'youtube' AND favorite = 1"
            )
            for song in favoriteSongs {
                let pendingCount = try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM outbox WHERE entityId = ?",
                    arguments: [song.id]
                ) ?? 0
                if pendingCount == 0, let ytSong = Self.youtubeSong(from: song) {
                    sequence += 1
                    let payload = SyncFavoritePayload(song: ytSong, favorite: true)
                    let payloadJson = try Self.encodeJSONString(payload)
                    let row = OutboxRecord(
                        operationId: UUID().uuidString.lowercased(),
                        sequence: sequence,
                        kind: SyncOperationKind.favorite.rawValue,
                        entityId: song.id,
                        baseRevision: 0,
                        payload: payloadJson
                    )
                    try row.save(db)
                }
            }

            let sharedPlaylists = try PlaylistRecord.fetchAll(
                db,
                sql: "SELECT * FROM playlists WHERE localOnly = 0"
            )
            for playlist in sharedPlaylists {
                try db.execute(
                    sql: "UPDATE playlists SET syncRevision = 0 WHERE id = ?",
                    arguments: [playlist.id]
                )
                try db.execute(
                    sql: "UPDATE outbox SET baseRevision = 0 WHERE entityId = ? AND sequence > 0",
                    arguments: [playlist.id]
                )
                let pendingCount = try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM outbox WHERE entityId = ?",
                    arguments: [playlist.id]
                ) ?? 0
                if pendingCount == 0 {
                    sequence += 1
                    let payload = try Self.playlistPayload(db: db, playlist: playlist)
                    let payloadJson = try Self.encodeJSONString(payload)
                    let row = OutboxRecord(
                        operationId: UUID().uuidString.lowercased(),
                        sequence: sequence,
                        kind: SyncOperationKind.playlist.rawValue,
                        entityId: playlist.id,
                        baseRevision: 0,
                        payload: payloadJson
                    )
                    try row.save(db)
                }
            }

            try db.execute(
                sql: "INSERT OR REPLACE INTO sync_meta (key, value) VALUES ('sequence', ?)",
                arguments: [String(sequence)]
            )
        }
    }

    // MARK: - Helpers

    nonisolated private static func upsertRemoteSong(
        _ song: YouTubeSong,
        in db: Database,
        filesRoot: URL,
        forceSaved: Bool = false,
        favoriteOverride: Bool? = nil
    ) throws -> SongRecord {
        let id = SongRecord.youtubeId(song.videoId)
        // A synced song can bring twice the length already known (see `SongLength`).
        let saved = try Int64.fetchOne(db, sql: "SELECT duration FROM songs WHERE id = ?", arguments: [id])
        let song = song.withRealLength(known: saved.map { Double($0) / 1000.0 })
        let metadataData = try JSONEncoder().encode(song)
        let metadata = String(data: metadataData, encoding: .utf8) ?? "{}"
        let durationMs: Int64
        if let duration = song.duration, duration.isFinite, duration > 0 {
            durationMs = Int64((duration * 1000.0).rounded())
        } else {
            durationMs = 0
        }
        let now = nowMs()
        let previous = try SongRecord.fetchOne(
            db,
            sql: "SELECT * FROM songs WHERE id = ?",
            arguments: [id]
        )
        let resolvedArtwork: String?
        if let existingArtwork = previous?.artwork,
           !existingArtwork.hasPrefix("http://"),
           !existingArtwork.hasPrefix("https://"),
           localArtworkExists(existingArtwork, filesRoot: filesRoot) {
            resolvedArtwork = existingArtwork
        } else {
            resolvedArtwork = song.artwork ?? previous?.artwork
        }

        let next = SongRecord(
            id: id,
            title: song.title,
            artist: song.artists.joined(separator: ", "),
            album: song.album,
            duration: durationMs,
            artwork: resolvedArtwork,
            source: "youtube",
            path: previous?.path,
            hash: previous?.hash,
            metadata: metadata,
            favorite: favoriteOverride ?? (previous?.favorite ?? false),
            saved: forceSaved ? true : (previous?.saved ?? false),
            offlineReady: previous?.offlineReady ?? false,
            artistId: song.artistRefs?.first?.id ?? previous?.artistId,
            albumId: song.albumId ?? previous?.albumId,
            addedAt: previous?.addedAt ?? now
        )
        try next.save(db)
        return next
    }

    nonisolated private static func enqueueOperation<P: Encodable>(
        db: Database,
        kind: SyncOperationKind,
        entityId: String,
        baseRevision: Int64,
        payload: P
    ) throws {
        let currentSequence = (try String.fetchOne(
            db,
            sql: "SELECT value FROM sync_meta WHERE key = 'sequence'"
        )).flatMap(Int64.init) ?? 0
        let nextSequence = currentSequence + 1
        try db.execute(
            sql: "INSERT OR REPLACE INTO sync_meta (key, value) VALUES ('sequence', ?)",
            arguments: [String(nextSequence)]
        )
        try db.execute(
            sql: "DELETE FROM outbox WHERE entityId = ?",
            arguments: [entityId]
        )
        let payloadJson = try encodeJSONString(payload)
        let row = OutboxRecord(
            operationId: UUID().uuidString.lowercased(),
            sequence: nextSequence,
            kind: kind.rawValue,
            entityId: entityId,
            baseRevision: baseRevision,
            payload: payloadJson
        )
        try row.save(db)
    }

    nonisolated private static func playlistPayload(db: Database, playlist: PlaylistRecord) throws -> SyncPlaylistPayload {
        let portableIds = CollectionRules.portable(CollectionRules.entries(playlist.entries))
        let rows = portableIds.isEmpty ? [] : try SongRecord.fetchAll(db, keys: portableIds)
        var byId: [String: SongRecord] = [:]
        byId.reserveCapacity(rows.count)
        for row in rows {
            byId[row.id] = row
        }
        let songs: [YouTubeSong] = portableIds.compactMap { songId in
            guard let row = byId[songId] else { return nil }
            return youtubeSong(from: row)
        }
        return SyncPlaylistPayload(
            name: playlist.name,
            trackIds: portableIds,
            songs: songs
        )
    }

    nonisolated private static func youtubeSong(from record: SongRecord) -> YouTubeSong? {
        if let data = record.metadata.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(YouTubeSong.self, from: data),
           !decoded.videoId.isEmpty {
            return decoded
        }
        guard let videoId = record.videoId, !videoId.isEmpty else { return nil }
        return YouTubeSong(
            videoId: videoId,
            title: record.title,
            artists: record.artists,
            album: record.album,
            artwork: record.artwork,
            duration: record.duration > 0 ? Double(record.duration) / 1000.0 : nil,
            artistRefs: nil,
            albumId: record.albumId
        )
    }

    nonisolated private static func decodeSyncOperation(from row: OutboxRecord) -> SyncOperation? {
        guard let kind = SyncOperationKind(rawValue: row.kind),
              let data = row.payload.data(using: .utf8)
        else {
            return nil
        }
        let payload: SyncOperationPayload
        switch kind {
        case .favorite:
            guard let decoded = try? JSONDecoder().decode(SyncFavoritePayload.self, from: data) else { return nil }
            payload = .favorite(decoded)
        case .playlist:
            guard let decoded = try? JSONDecoder().decode(SyncPlaylistPayload.self, from: data) else { return nil }
            payload = .playlist(decoded)
        case .deletePlaylist:
            payload = .deletePlaylist
        }
        return SyncOperation(
            operationId: row.operationId,
            sequence: row.sequence,
            kind: kind,
            entityId: row.entityId,
            baseRevision: row.baseRevision,
            payload: payload
        )
    }

    nonisolated private static func encodeJSONString<T: Encodable>(_ value: T) throws -> String {
        let data = try JSONEncoder().encode(value)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private func apply(_ snapshot: LibrarySnapshot) {
        guard snapshot != lastSnapshot else { return }
        let homeChanged = playlists != snapshot.playlists
            || songsById.count != snapshot.songsById.count
            || snapshot.songsById.contains { id, song in
                guard var old = songsById[id] else { return true }
                if song.saved || song.favorite || song.isLocal { old.offlineReady = song.offlineReady }
                return old != song
            }
        let previousFavorites = favoriteIds
        let previousPlaylists = lastSnapshot?.playlists
        lastSnapshot = snapshot
        if songsById != snapshot.songsById {
            songRevision &+= 1
            songsById = snapshot.songsById
        }
        if songs != snapshot.songs { songs = snapshot.songs }
        let favs = snapshot.songs.filter { $0.favorite }
        if favorites != favs { favorites = favs }
        let ids = Set(favs.map(\.id))
        if favoriteIds != ids { favoriteIds = ids }
        if playlists != snapshot.playlists { playlists = snapshot.playlists }
        if homeChanged { homeChanges.send(()) }

        if let previousPlaylists,
           previousPlaylists != snapshot.playlists || (keepFavoritesDownloaded && previousFavorites != favoriteIds),
           let enqueuer = keepDownloadedEnqueuer {
            let previousKeepEntries: [String: Set<String>] = Dictionary(
                uniqueKeysWithValues: previousPlaylists
                    .filter(\.keepDownloaded)
                    .map { ($0.id, Set($0.entryIds)) }
            )
            var candidates = keepFavoritesDownloaded ? favs.filter { !previousFavorites.contains($0.id) } : []
            for playlist in snapshot.playlists where playlist.keepDownloaded {
                guard let priorEntries = previousKeepEntries[playlist.id] else { continue }
                for songId in playlist.entryIds where !priorEntries.contains(songId) {
                    if let song = snapshot.songsById[songId] { candidates.append(song) }
                }
            }
            let newlyPending = CollectionRules.downloadableSongs(
                candidates, downloads: downloads, automatic: true
            ).map(\.id)
            if !newlyPending.isEmpty {
                enqueuer(newlyPending)
            }
        }
    }

    private func reloadSnapshot() {
        if let snapshot = try? database.writer.read({ db in
            try Self.fetchSnapshot(db)
        }) {
            apply(snapshot)
        }
    }

    private func applyListeningFingerprint(_ fingerprint: ListeningFingerprint) {
        guard fingerprint != lastListeningFingerprint else { return }
        let hadPrevious = lastListeningFingerprint != nil
        lastListeningFingerprint = fingerprint
        if hadPrevious {
            listeningChanges.revision += 1
        }
    }

    private func reloadListeningFingerprint() {
        if let fingerprint = try? database.writer.read({ db in
            try Self.fetchListeningFingerprint(db)
        }) {
            applyListeningFingerprint(fingerprint)
        }
    }

    nonisolated private static func fetchListeningFingerprint(_ db: Database) throws -> ListeningFingerprint {
        let row = try Row.fetchOne(
            db,
            sql: """
            SELECT COUNT(*) AS rowCount,
                   COALESCE(SUM(plays), 0) AS totalPlays,
                   COALESCE(SUM(listenedMs), 0) AS totalListenedMs
            FROM listening
            """
        )
        return ListeningFingerprint(
            count: (row?["rowCount"] as Int?) ?? 0,
            plays: (row?["totalPlays"] as Int?) ?? 0,
            listenedMs: (row?["totalListenedMs"] as Int64?) ?? 0
        )
    }

    nonisolated private static func fetchSnapshot(_ db: Database) throws -> LibrarySnapshot {
        let allSongs = try SongRecord.fetchAll(
            db,
            sql: """
                SELECT id, title, artist, album, duration, artwork, source, path, hash, metadata,
                       favorite, saved, offlineReady, artistId, albumId, addedAt
                FROM songs ORDER BY addedAt DESC, id ASC
                """
        )
        var songsById: [String: SongRecord] = [:]
        songsById.reserveCapacity(allSongs.count)
        var songs: [SongRecord] = []
        songs.reserveCapacity(allSongs.count)
        for song in allSongs {
            songsById[song.id] = song
            if song.saved || song.favorite || song.source == "local" || song.offlineReady {
                songs.append(song)
            }
        }
        let playlists = try PlaylistRecord.fetchAll(
            db,
            sql: "SELECT * FROM playlists ORDER BY updatedAt DESC, id ASC"
        )
        return LibrarySnapshot(
            songs: songs,
            songsById: songsById,
            playlists: playlists
        )
    }

    /// Trims and clamps a playlist name to `maxUTF16` UTF-16 code units (server limit: 100),
    /// cutting only on whole `Character` boundaries so emojis and grapheme clusters are never split.
    nonisolated static func clampedName(_ name: String, maxUTF16: Int = 100) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard maxUTF16 > 0, !trimmed.isEmpty else { return "" }
        if trimmed.utf16.count <= maxUTF16 {
            return trimmed
        }
        var result = ""
        var usedUnits = 0
        for character in trimmed {
            let units = character.utf16.count
            if usedUnits + units > maxUTF16 {
                break
            }
            result.append(character)
            usedUnits += units
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func validatedPlaylistName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf16.count <= 100 else {
            throw LibraryError.invalidName
        }
        return trimmed
    }

    nonisolated private static func nowMs() -> Int64 {
        Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
    }

    nonisolated private static func localArtworkExists(_ path: String, filesRoot: URL) -> Bool {
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : filesRoot.appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: url.path)
    }

    nonisolated private static func performImport(
        urls: [URL],
        database: LibraryDatabase,
        filesRoot: URL
    ) async -> ImportSummary {
        var summary = ImportSummary()
        let originalsDir = filesRoot.appendingPathComponent("originals", isDirectory: true)
        let artworkDir = filesRoot.appendingPathComponent("artwork", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: originalsDir, withIntermediateDirectories: true)
        } catch {
            for url in urls {
                summary.failed.append(url.lastPathComponent)
            }
            return summary
        }

        for url in urls {
            let fileName = url.lastPathComponent
            let ext = url.pathExtension.lowercased()
            guard supportedExtensions.contains(ext) else {
                summary.failed.append(fileName)
                continue
            }

            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            let id = UUID().uuidString.lowercased()
            let partialURL = originalsDir.appendingPathComponent("\(id).partial", isDirectory: false)
            let finalURL = originalsDir.appendingPathComponent("\(id).\(ext)", isDirectory: false)
            var movedToFinal = false

            defer {
                if FileManager.default.fileExists(atPath: partialURL.path) {
                    try? FileManager.default.removeItem(at: partialURL)
                }
            }

            do {
                let (hash, byteCount) = try copyAndHash(from: url, to: partialURL)
                guard byteCount > 0 else {
                    summary.failed.append(fileName)
                    continue
                }

                let existingId: String? = try await database.writer.read { db in
                    try String.fetchOne(
                        db,
                        sql: "SELECT id FROM songs WHERE hash = ?",
                        arguments: [hash]
                    )
                }
                if existingId != nil {
                    summary.duplicates += 1
                    continue
                }

                try FileManager.default.moveItem(at: partialURL, to: finalURL)
                movedToFinal = true

                let metadata = try await readAudioMetadata(at: finalURL, fallbackTitle: url.deletingPathExtension().lastPathComponent)

                var artworkRelativePath: String? = nil
                if let artworkData = metadata.artworkData, !artworkData.isEmpty {
                    try FileManager.default.createDirectory(at: artworkDir, withIntermediateDirectories: true)
                    let artworkRel = "artwork/\(hash).jpg"
                    let artworkURL = filesRoot.appendingPathComponent(artworkRel, isDirectory: false)
                    try artworkData.write(to: artworkURL, options: .atomic)
                    artworkRelativePath = artworkRel
                }

                let record = SongRecord(
                    id: id,
                    title: metadata.title,
                    artist: metadata.artist,
                    album: metadata.album,
                    duration: metadata.durationMs,
                    artwork: artworkRelativePath,
                    source: "local",
                    path: "originals/\(id).\(ext)",
                    hash: hash,
                    metadata: "{}",
                    favorite: false,
                    saved: true,
                    offlineReady: true,
                    artistId: nil,
                    albumId: nil,
                    addedAt: nowMs()
                )

                try await database.writer.write { db in
                    try record.save(db)
                }
                summary.imported += 1
            } catch {
                if movedToFinal {
                    try? FileManager.default.removeItem(at: finalURL)
                }
                summary.failed.append(fileName)
            }
        }

        return summary
    }

    nonisolated private static func copyAndHash(from sourceURL: URL, to destinationURL: URL) throws -> (String, Int64) {
        let inputHandle = try FileHandle(forReadingFrom: sourceURL)
        defer { try? inputHandle.close() }

        guard FileManager.default.createFile(atPath: destinationURL.path, contents: nil) else {
            throw LibraryError.io("No se pudo crear el archivo temporal.")
        }
        let outputHandle = try FileHandle(forWritingTo: destinationURL)
        defer { try? outputHandle.close() }

        var hasher = SHA256()
        var totalBytes: Int64 = 0
        let chunkSize = 1_048_576 // 1 MiB

        while let chunk = try inputHandle.read(upToCount: chunkSize), !chunk.isEmpty {
            try outputHandle.write(contentsOf: chunk)
            hasher.update(data: chunk)
            totalBytes += Int64(chunk.count)
        }

        let digest = hasher.finalize()
        let hash = digest.map { String(format: "%02x", $0) }.joined()
        return (hash, totalBytes)
    }

    private struct ImportedAudioMetadata: Sendable {
        let title: String
        let artist: String
        let album: String?
        let durationMs: Int64
        let artworkData: Data?
    }

    nonisolated private static func readAudioMetadata(
        at url: URL,
        fallbackTitle: String
    ) async throws -> ImportedAudioMetadata {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.load(.tracks)
        guard tracks.contains(where: { $0.mediaType == .audio }) else {
            throw LibraryError.unsupportedFile(url.lastPathComponent)
        }

        let durationTime = try await asset.load(.duration)
        // A fragmented MP4 taken from YouTube can report about twice its length.
        let durationSeconds = MixAnalysisScheduler.indexedDurationSec(of: url) ?? CMTimeGetSeconds(durationTime)
        let durationMs: Int64
        if durationSeconds.isFinite && durationSeconds > 0 {
            durationMs = Int64((durationSeconds * 1000.0).rounded())
        } else {
            durationMs = 0
        }

        let commonItems = try await asset.load(.commonMetadata)
        var title: String?
        var artist: String?
        var album: String?
        var artworkData: Data?

        for item in commonItems {
            guard let key = item.commonKey else { continue }
            switch key {
            case .commonKeyTitle:
                if title == nil, let value = try? await item.load(.stringValue) {
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { title = trimmed }
                }
            case .commonKeyArtist:
                if artist == nil, let value = try? await item.load(.stringValue) {
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { artist = trimmed }
                }
            case .commonKeyAlbumName:
                if album == nil, let value = try? await item.load(.stringValue) {
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { album = trimmed }
                }
            case .commonKeyArtwork:
                if artworkData == nil {
                    artworkData = try? await item.load(.dataValue)
                }
            default:
                break
            }
        }

        let resolvedTitle = title ?? (fallbackTitle.isEmpty ? "Canción" : fallbackTitle)
        return ImportedAudioMetadata(
            title: resolvedTitle,
            artist: artist ?? "",
            album: album,
            durationMs: durationMs,
            artworkData: artworkData
        )
    }
}

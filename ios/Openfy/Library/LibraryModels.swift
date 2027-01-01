import Foundation
import GRDB

enum DownloadState: String, Codable, Sendable {
    case queued
    case downloading
    case paused
    case verifying
    case ready
    case error
    case removing
    case removed
}

struct DownloadRecord: Codable, FetchableRecord, PersistableRecord, Hashable, Sendable {
    static let databaseTableName = "downloads"

    var id: String
    var state: String
    var bytes: Int64
    var total: Int64
    var hash: String?
    var error: String?
    var updatedAt: Int64

    var downloadState: DownloadState {
        DownloadState(rawValue: state) ?? .error
    }

    init(
        id: String,
        state: String = DownloadState.queued.rawValue,
        bytes: Int64 = 0,
        total: Int64 = 0,
        hash: String? = nil,
        error: String? = nil,
        updatedAt: Int64 = 0
    ) {
        self.id = id
        self.state = state
        self.bytes = bytes
        self.total = total
        self.hash = hash
        self.error = error
        self.updatedAt = updatedAt
    }
}

struct SongRecord: Codable, FetchableRecord, PersistableRecord, Hashable, Identifiable, Sendable {
    static let databaseTableName = "songs"

    var id: String
    var title: String
    var artist: String
    var album: String?
    var duration: Int64
    var artwork: String?
    var source: String
    var path: String?
    var hash: String?
    var metadata: String
    var favorite: Bool
    var saved: Bool
    var offlineReady: Bool
    var artistId: String?
    var albumId: String?
    var addedAt: Int64

    var videoId: String? {
        guard id.hasPrefix("youtube:") else { return nil }
        return String(id.dropFirst("youtube:".count))
    }

    var artists: [String] {
        struct MetadataArtists: Decodable {
            let artists: [String]?
        }
        if let data = metadata.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(MetadataArtists.self, from: data),
           let parsed = decoded.artists?.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).filter({ !$0.isEmpty }),
           !parsed.isEmpty {
            return parsed
        }
        let split = artist
            .components(separatedBy: ", ")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return split
    }

    var isLocal: Bool {
        source == "local"
    }

    static func youtubeId(_ videoId: String) -> String {
        "youtube:\(videoId)"
    }

    init(
        id: String,
        title: String,
        artist: String = "",
        album: String? = nil,
        duration: Int64 = 0,
        artwork: String? = nil,
        source: String = "youtube",
        path: String? = nil,
        hash: String? = nil,
        metadata: String = "{}",
        favorite: Bool = false,
        saved: Bool = false,
        offlineReady: Bool = false,
        artistId: String? = nil,
        albumId: String? = nil,
        addedAt: Int64 = 0
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.artwork = artwork
        self.source = source
        self.path = path
        self.hash = hash
        self.metadata = metadata
        self.favorite = favorite
        self.saved = saved
        self.offlineReady = offlineReady
        self.artistId = artistId
        self.albumId = albumId
        self.addedAt = addedAt
    }
}

struct PlaylistRecord: Codable, FetchableRecord, PersistableRecord, Hashable, Identifiable, Sendable {
    static let databaseTableName = "playlists"

    var id: String
    var name: String
    var entries: String
    var revision: Int64
    var syncRevision: Int64
    var keepDownloaded: Bool
    var localOnly: Bool
    var createdAt: Int64
    var updatedAt: Int64

    var entryIds: [String] {
        CollectionRules.entries(entries)
    }

    init(
        id: String,
        name: String,
        entries: String = "[]",
        revision: Int64 = 0,
        syncRevision: Int64 = 0,
        keepDownloaded: Bool = false,
        localOnly: Bool = false,
        createdAt: Int64 = 0,
        updatedAt: Int64 = 0
    ) {
        self.id = id
        self.name = name
        self.entries = entries
        self.revision = revision
        self.syncRevision = syncRevision
        self.keepDownloaded = keepDownloaded
        self.localOnly = localOnly
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

struct PlaylistEntry: Identifiable, Hashable, Sendable {
    let index: Int
    let song: SongRecord
    var id: String { "\(index):\(song.id)" }
}

struct ListeningRecord: Codable, FetchableRecord, PersistableRecord, Hashable, Sendable {
    static let databaseTableName = "listening"

    var id: String
    var songId: String
    var day: String
    var listenedMs: Int64
    var plays: Int
    var lastPlayedAt: Int64

    init(
        id: String,
        songId: String,
        day: String,
        listenedMs: Int64 = 0,
        plays: Int = 0,
        lastPlayedAt: Int64 = 0
    ) {
        self.id = id
        self.songId = songId
        self.day = day
        self.listenedMs = listenedMs
        self.plays = plays
        self.lastPlayedAt = lastPlayedAt
    }
}

struct ListeningSessionRecord: Codable, FetchableRecord, PersistableRecord, Hashable, Sendable {
    static let databaseTableName = "listening_sessions"

    var id: String
    var deviceId: String
    var sequence: Int64
    var trackKey: String
    var entryJson: String
    var startedAt: Int64
    var updatedAt: Int64
    var durationMs: Int64?
    var listenedMs: Int64
    var daysJson: String
    var qualifiedAt: Int64?
    var contextJson: String?
    var synthetic: Bool
    var remote: Bool
    var syncedSequence: Int64

    init(
        id: String,
        deviceId: String,
        sequence: Int64 = 0,
        trackKey: String,
        entryJson: String,
        startedAt: Int64,
        updatedAt: Int64,
        durationMs: Int64? = nil,
        listenedMs: Int64 = 0,
        daysJson: String = "{}",
        qualifiedAt: Int64? = nil,
        contextJson: String? = nil,
        synthetic: Bool = false,
        remote: Bool = false,
        syncedSequence: Int64 = 0
    ) {
        self.id = id
        self.deviceId = deviceId
        self.sequence = sequence
        self.trackKey = trackKey
        self.entryJson = entryJson
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.durationMs = Self.sanitizedDurationMs(durationMs)
        self.listenedMs = listenedMs
        self.daysJson = daysJson
        self.qualifiedAt = qualifiedAt
        self.contextJson = contextJson
        self.synthetic = synthetic
        self.remote = remote
        self.syncedSequence = syncedSequence
    }

    static func sanitizedDurationMs(_ value: Int64?) -> Int64? {
        guard let value, (1...86_400_000).contains(value) else { return nil }
        return value
    }
}

/// Read only during the v8 to v9 migration.
struct OutboxRecord: Codable, FetchableRecord, PersistableRecord, Hashable, Sendable {
    static let databaseTableName = "outbox"

    var operationId: String
    var sequence: Int64
    var kind: String
    var entityId: String
    var baseRevision: Int64
    var payload: String

    init(
        operationId: String,
        sequence: Int64,
        kind: String,
        entityId: String,
        baseRevision: Int64,
        payload: String
    ) {
        self.operationId = operationId
        self.sequence = sequence
        self.kind = kind
        self.entityId = entityId
        self.baseRevision = baseRevision
        self.payload = payload
    }
}

struct ImportSummary: Equatable, Sendable {
    var imported: Int
    var duplicates: Int
    var failed: [String]

    init(imported: Int = 0, duplicates: Int = 0, failed: [String] = []) {
        self.imported = imported
        self.duplicates = duplicates
        self.failed = failed
    }
}

enum LibraryError: LocalizedError, Equatable, Sendable {
    case invalidName
    case notFound
    case unsupportedFile(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .invalidName:
            return "El nombre de la lista debe tener entre 1 y 100 caracteres."
        case .notFound:
            return "No se encontró el elemento en la biblioteca."
        case let .unsupportedFile(name):
            return "Formato no compatible: \(name). Usa MP3, M4A, AAC o FLAC."
        case let .io(detail):
            return "No se pudo completar la operación de archivo: \(detail)"
        }
    }
}

/// A song for an action on several at once: one from the catalog is saved first.
enum SongReference: Hashable, Sendable {
    case saved(String)
    case remote(YouTubeSong)
}

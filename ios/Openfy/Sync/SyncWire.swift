import Foundation

// MARK: - Pairing

struct SyncPairRequest: Codable, Equatable, Sendable {
    let code: String
    let deviceId: String
    let name: String
}

struct SyncPairResponse: Codable, Equatable, Sendable {
    let token: String
    let deviceId: String
    let protocolVersion: Int
    let serviceId: String?
    let name: String?

    private enum CodingKeys: String, CodingKey {
        case token
        case deviceId
        case protocolVersion = "protocol"
        case serviceId
        case name
    }
}

// MARK: - Library Operations & Changes

enum SyncPeerKind: String, Codable, Sendable { case mac, pc }

/// The existing v1 SyncLink has no stored peer kind. SQLite is authoritative, and
/// this index exposes that immutable attribute on copies of the same pairing.
private final class PeerKinds: @unchecked Sendable {
    static let shared = PeerKinds()
    private let lock = NSLock()
    private var macs: Set<String> = []

    subscript(key: String) -> SyncPeerKind {
        get { lock.withLock { macs.contains(key) ? .mac : .pc } }
        set {
            lock.withLock {
                if newValue == .mac { macs.insert(key) }
                else { macs.remove(key) }
            }
        }
    }
}

extension SyncLink {
    var kind: SyncPeerKind {
        get { PeerKinds.shared[serviceId + ":" + deviceId] }
        set { PeerKinds.shared[serviceId + ":" + deviceId] = newValue }
    }

    init(serviceId: String, kind: SyncPeerKind, pin: String, host: String, port: Int, name: String,
         deviceId: String, token: String, cursor: Int64 = 0, telemetryCursor: Int64 = 0, syncLibrary: Bool = true,
         syncTelemetry: Bool = false, telemetryConfirmedAt: Int64 = 0, preferencesUpdatedAt: Int64 = 0) {
        self.init(serviceId: serviceId, pin: pin, host: host, port: port, name: name, deviceId: deviceId, token: token,
                  cursor: cursor, telemetryCursor: telemetryCursor, syncLibrary: syncLibrary, syncTelemetry: syncTelemetry,
                  telemetryConfirmedAt: telemetryConfirmedAt, preferencesUpdatedAt: preferencesUpdatedAt)
        self.kind = kind
    }

    static func forgetKind(serviceId: String, deviceId: String) {
        PeerKinds.shared[serviceId + ":" + deviceId] = .pc
    }
}

struct SyncFavoritePayload: Codable, Equatable, Hashable, Sendable {
    let song: YouTubeSong
    let favorite: Bool

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(PortableSong(song), forKey: .song)
        try box.encode(favorite, forKey: .favorite)
    }
}

struct SyncPlaylistPayload: Codable, Equatable, Hashable, Sendable {
    let name: String
    let trackIds: [String]
    let songs: [YouTubeSong]

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(name, forKey: .name)
        try box.encode(trackIds, forKey: .trackIds)
        try box.encode(songs.map(PortableSong.init), forKey: .songs)
    }
}

struct SyncEmptyPayload: Codable, Equatable, Hashable, Sendable {}

enum SyncOperationKind: String, Codable, Equatable, Hashable, Sendable {
    case favorite
    case playlist
    case deletePlaylist
}

enum SyncOperationPayload: Equatable, Hashable, Sendable {
    case favorite(SyncFavoritePayload)
    case playlist(SyncPlaylistPayload)
    case deletePlaylist
}

struct SyncOperation: Codable, Equatable, Hashable, Sendable {
    let operationId: String
    let sequence: Int64
    let kind: SyncOperationKind
    let entityId: String
    let baseRevision: Int64
    let payload: SyncOperationPayload

    let stamp: SyncStamp?

    private enum CodingKeys: String, CodingKey {
        case operationId
        case sequence
        case kind
        case entityId
        case baseRevision
        case payload, stamp
    }

    init(
        operationId: String,
        sequence: Int64,
        kind: SyncOperationKind,
        entityId: String,
        baseRevision: Int64,
        payload: SyncOperationPayload,
        stamp: SyncStamp? = nil
    ) {
        self.operationId = operationId
        self.sequence = sequence
        self.kind = kind
        self.entityId = entityId
        self.baseRevision = baseRevision
        self.payload = payload
        self.stamp = stamp
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stamp = try container.decodeIfPresent(SyncStamp.self, forKey: .stamp)
        guard stamp?.valid != false else { throw SyncHubError.invalidRequest }
        operationId = try container.decode(String.self, forKey: .operationId)
        sequence = try container.decode(Int64.self, forKey: .sequence)
        kind = try container.decode(SyncOperationKind.self, forKey: .kind)
        entityId = try container.decode(String.self, forKey: .entityId)
        baseRevision = try container.decode(Int64.self, forKey: .baseRevision)
        switch kind {
        case .favorite:
            payload = .favorite(try container.decode(SyncFavoritePayload.self, forKey: .payload))
        case .playlist:
            payload = .playlist(try container.decode(SyncPlaylistPayload.self, forKey: .payload))
        case .deletePlaylist:
            _ = try container.decode(SyncEmptyPayload.self, forKey: .payload)
            payload = .deletePlaylist
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(operationId, forKey: .operationId)
        try container.encode(sequence, forKey: .sequence)
        try container.encode(kind, forKey: .kind)
        try container.encode(entityId, forKey: .entityId)
        try container.encode(baseRevision, forKey: .baseRevision)
        try container.encodeIfPresent(stamp, forKey: .stamp)
        switch payload {
        case .favorite(let value):
            try container.encode(value, forKey: .payload)
        case .playlist(let value):
            try container.encode(value, forKey: .payload)
        case .deletePlaylist:
            try container.encode(SyncEmptyPayload(), forKey: .payload)
        }
    }
}

enum SyncChangeKind: String, Codable, Equatable, Hashable, Sendable {
    case favorite
    case playlist
}

enum SyncChangePayload: Equatable, Hashable, Sendable {
    case favorite(SyncFavoritePayload)
    case playlist(SyncPlaylistPayload)
}

struct SyncChange: Codable, Equatable, Hashable, Sendable {
    let cursor: Int64
    let kind: SyncChangeKind
    let entityId: String
    let revision: Int64
    let deleted: Bool
    let payload: SyncChangePayload?

    let stamp: SyncStamp?

    private enum CodingKeys: String, CodingKey {
        case cursor
        case kind
        case entityId
        case revision
        case deleted
        case payload, stamp
    }

    init(
        cursor: Int64,
        kind: SyncChangeKind,
        entityId: String,
        revision: Int64,
        deleted: Bool,
        payload: SyncChangePayload?,
        stamp: SyncStamp? = nil
    ) {
        self.cursor = cursor
        self.kind = kind
        self.entityId = entityId
        self.revision = revision
        self.deleted = deleted
        self.payload = payload
        self.stamp = stamp
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stamp = try container.decodeIfPresent(SyncStamp.self, forKey: .stamp)
        guard stamp?.valid != false else { throw SyncHubError.invalidRequest }
        cursor = try container.decode(Int64.self, forKey: .cursor)
        kind = try container.decode(SyncChangeKind.self, forKey: .kind)
        entityId = try container.decode(String.self, forKey: .entityId)
        revision = try container.decode(Int64.self, forKey: .revision)
        deleted = try container.decode(Bool.self, forKey: .deleted)
        let payloadIsNil = container.contains(.payload) ? try container.decodeNil(forKey: .payload) : true
        if deleted || payloadIsNil {
            payload = nil
        } else {
            switch kind {
            case .favorite:
                payload = .favorite(try container.decode(SyncFavoritePayload.self, forKey: .payload))
            case .playlist:
                payload = .playlist(try container.decode(SyncPlaylistPayload.self, forKey: .payload))
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cursor, forKey: .cursor)
        try container.encode(kind, forKey: .kind)
        try container.encode(entityId, forKey: .entityId)
        try container.encode(revision, forKey: .revision)
        try container.encode(deleted, forKey: .deleted)
        try container.encodeIfPresent(stamp, forKey: .stamp)
        switch payload {
        case .favorite(let value):
            try container.encode(value, forKey: .payload)
        case .playlist(let value):
            try container.encode(value, forKey: .payload)
        case nil:
            try container.encodeNil(forKey: .payload)
        }
    }
}

struct SyncAcknowledgement: Codable, Equatable, Hashable, Sendable {
    let operationId: String
    let entityId: String
    let revision: Int64
    let conflictId: String?

    init(operationId: String, entityId: String, revision: Int64, conflictId: String? = nil) {
        self.operationId = operationId
        self.entityId = entityId
        self.revision = revision
        self.conflictId = conflictId
    }
}

// MARK: - Telemetry Wire Models

/// Local track representation leaving its device: no local ids, paths, or URIs.
struct PortableLocalEntry: Codable, Equatable, Hashable, Sendable {
    let source: String
    let hash: String
    let title: String
    let artist: String
    let album: String?
    let durationMs: Int64?

    private enum CodingKeys: String, CodingKey {
        case source
        case hash
        case title
        case artist
        case album
        case durationMs
    }

    var trackKey: String {
        "portable:\(hash)"
    }

    init(hash: String, title: String, artist: String, album: String?, durationMs: Int64?) {
        let cleanHash = hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = String((trimmedTitle.isEmpty ? "Sin título" : trimmedTitle).prefix(1000))
        let cleanArtist = String(artist.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1000))
        let cleanAlbum: String? = album
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : String($0.prefix(1000)) }
        let cleanDuration: Int64? = durationMs.flatMap { (1...86_400_000).contains($0) ? $0 : nil }

        self.source = "portable"
        self.hash = cleanHash
        self.title = cleanTitle
        self.artist = cleanArtist
        self.album = cleanAlbum
        self.durationMs = cleanDuration
    }

    static func fromLocalTrack(
        hash: String?,
        title: String,
        artist: String,
        album: String?,
        durationMs: Int64?
    ) -> PortableLocalEntry? {
        guard let rawHash = hash?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawHash.isEmpty
        else {
            return nil
        }
        return PortableLocalEntry(
            hash: rawHash,
            title: title,
            artist: artist,
            album: album,
            durationMs: durationMs
        )
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let source = try container.decode(String.self, forKey: .source)
        guard source == "portable" else {
            throw DecodingError.dataCorruptedError(
                forKey: .source,
                in: container,
                debugDescription: "Expected source 'portable'"
            )
        }
        let rawHash = try container.decode(String.self, forKey: .hash)
        let rawTitle = try container.decode(String.self, forKey: .title)
        let rawArtist = try container.decode(String.self, forKey: .artist)
        let rawAlbum = try container.decodeIfPresent(String.self, forKey: .album)
        let rawDuration = try container.decodeIfPresent(Int64.self, forKey: .durationMs)
        self.init(hash: rawHash, title: rawTitle, artist: rawArtist, album: rawAlbum, durationMs: rawDuration)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(source, forKey: .source)
        try container.encode(hash, forKey: .hash)
        try container.encode(title, forKey: .title)
        try container.encode(artist, forKey: .artist)
        // Encode explicit JSON null when nil to match the shared contract.
        try container.encode(album, forKey: .album)
        try container.encode(durationMs, forKey: .durationMs)
    }
}

enum ListeningEntryWire: Codable, Equatable, Hashable, Sendable {
    case youtube(YouTubeSong)
    case portable(PortableLocalEntry)

    private enum CodingKeys: String, CodingKey {
        case source
        case song
    }

    var trackKey: String {
        switch self {
        case .youtube(let song):
            return "youtube:\(song.videoId)"
        case .portable(let entry):
            return entry.trackKey
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let source = try container.decode(String.self, forKey: .source)
        switch source {
        case "youtube":
            let song = try container.decode(YouTubeSong.self, forKey: .song)
            self = .youtube(song)
        case "portable":
            self = .portable(try PortableLocalEntry(from: decoder))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .source,
                in: container,
                debugDescription: "Unsupported listening entry source '\(source)'"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .youtube(let song):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode("youtube", forKey: .source)
            try container.encode(PortableSong(song), forKey: .song)
        case .portable(let entry):
            try entry.encode(to: encoder)
        }
    }
}

enum ListeningContextWire: Codable, Equatable, Hashable, Sendable {
    case song
    case favorites
    case playlist(id: String)
    case album(id: String, title: String, subtitle: String, artwork: String?)
    case artist(id: String, title: String, subtitle: String, artwork: String?)

    private enum CodingKeys: String, CodingKey {
        case kind
        case id
        case title
        case subtitle
        case artwork
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(String.self, forKey: .kind)
        switch kind {
        case "song":
            self = .song
        case "favorites":
            self = .favorites
        case "playlist":
            let id = try container.decode(String.self, forKey: .id)
            self = .playlist(id: id)
        case "album":
            self = .album(
                id: try container.decode(String.self, forKey: .id),
                title: try container.decode(String.self, forKey: .title),
                subtitle: try container.decode(String.self, forKey: .subtitle),
                artwork: try container.decodeIfPresent(String.self, forKey: .artwork)
            )
        case "artist":
            self = .artist(
                id: try container.decode(String.self, forKey: .id),
                title: try container.decode(String.self, forKey: .title),
                subtitle: try container.decode(String.self, forKey: .subtitle),
                artwork: try container.decodeIfPresent(String.self, forKey: .artwork)
            )
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .kind,
                in: container,
                debugDescription: "Unsupported listening context kind '\(kind)'"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .song:
            try container.encode("song", forKey: .kind)
        case .favorites:
            try container.encode("favorites", forKey: .kind)
        case .playlist(let id):
            try container.encode("playlist", forKey: .kind)
            try container.encode(id, forKey: .id)
        case .album(let id, let title, let subtitle, let artwork):
            try container.encode("album", forKey: .kind)
            try container.encode(id, forKey: .id)
            try container.encode(title, forKey: .title)
            try container.encode(subtitle, forKey: .subtitle)
            try container.encodeIfPresent(artwork, forKey: .artwork)
        case .artist(let id, let title, let subtitle, let artwork):
            try container.encode("artist", forKey: .kind)
            try container.encode(id, forKey: .id)
            try container.encode(title, forKey: .title)
            try container.encode(subtitle, forKey: .subtitle)
            try container.encodeIfPresent(artwork, forKey: .artwork)
        }
    }
}

struct ListeningSessionWire: Codable, Equatable, Hashable, Sendable {
    let id: String
    let deviceId: String
    let sequence: Int
    let entry: ListeningEntryWire
    let startedAt: Int64
    let updatedAt: Int64
    let durationMs: Int64?
    let listenedMs: Int64
    let days: [String: Int64]
    let qualifiedAt: Int64?
    var context: ListeningContextWire?

    private enum CodingKeys: String, CodingKey {
        case id
        case deviceId
        case sequence
        case entry
        case startedAt
        case updatedAt
        case durationMs
        case listenedMs
        case days
        case qualifiedAt
        case context
    }

    var trackKey: String {
        entry.trackKey
    }

    init(
        id: String,
        deviceId: String,
        sequence: Int,
        entry: ListeningEntryWire,
        startedAt: Int64,
        updatedAt: Int64,
        durationMs: Int64?,
        listenedMs: Int64,
        days: [String: Int64],
        qualifiedAt: Int64?,
        context: ListeningContextWire? = nil
    ) {
        self.id = id
        self.deviceId = deviceId
        self.sequence = sequence
        self.entry = entry
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.durationMs = durationMs
        self.listenedMs = listenedMs
        self.days = days
        self.qualifiedAt = qualifiedAt
        self.context = context
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(deviceId, forKey: .deviceId)
        try container.encode(sequence, forKey: .sequence)
        try container.encode(entry, forKey: .entry)
        try container.encode(startedAt, forKey: .startedAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(durationMs, forKey: .durationMs)
        try container.encode(listenedMs, forKey: .listenedMs)
        try container.encode(days, forKey: .days)
        try container.encode(qualifiedAt, forKey: .qualifiedAt)
        try container.encodeIfPresent(context, forKey: .context)
    }
}

struct SyncTelemetryAccepted: Codable, Equatable, Hashable, Sendable {
    let id: String
    let sequence: Int
}

struct SyncTelemetryExchange: Codable, Equatable, Sendable {
    let accepted: [SyncTelemetryAccepted]
    let sessions: [ListeningSessionWire]
    let cursor: Int64
    let hasMore: Bool
}

// MARK: - Exchange Request & Response

struct SyncExchangeRequest: Codable, Equatable, Sendable {
    let deviceId: String
    let cursor: Int64
    let operations: [SyncOperation]
    let listeningDeviceId: String?
    let preferences: SyncPreferences?
    let telemetryCursor: Int64
    let sessions: [ListeningSessionWire]?
    /// Older PCs ignore both fields and return nothing: the changes stay pending.
    let savedAlbums: [SavedAlbumWire]?
    let savedAlbumsCursor: Int64?

    init(
        deviceId: String,
        cursor: Int64,
        operations: [SyncOperation],
        listeningDeviceId: String? = nil,
        preferences: SyncPreferences? = nil,
        telemetryCursor: Int64 = 0,
        sessions: [ListeningSessionWire]? = nil,
        savedAlbums: [SavedAlbumWire]? = nil,
        savedAlbumsCursor: Int64? = nil
    ) {
        self.deviceId = deviceId
        self.cursor = cursor
        self.operations = operations
        self.listeningDeviceId = listeningDeviceId
        self.preferences = preferences
        self.telemetryCursor = telemetryCursor
        self.sessions = sessions
        self.savedAlbums = savedAlbums
        self.savedAlbumsCursor = savedAlbumsCursor
    }
    // Node acknowledges malformed individual rows by identity without losing the rest of the batch.
    struct InvalidSession: Equatable, Sendable {
        let index: Int
        let deviceId: String?
        let ack: SyncTelemetryAccepted?
    }
    struct InvalidAlbum: Equatable, Sendable {
        let index: Int
        let ack: SyncSavedAlbumsExchange.Accepted?
    }
    private(set) var invalidSessions: [InvalidSession] = []
    private(set) var invalidAlbums: [InvalidAlbum] = []
    var sessionCount: Int { (sessions?.count ?? 0) + invalidSessions.count }
    var albumCount: Int { (savedAlbums?.count ?? 0) + invalidAlbums.count }

    private enum CodingKeys: String, CodingKey {
        case deviceId, cursor, operations, listeningDeviceId, preferences, telemetryCursor, sessions, savedAlbums, savedAlbumsCursor
    }
    private struct Item<Value: Decodable, Ack: Decodable>: Decodable {
        let value: Value?
        let ack: Ack?
        let device: String?

        init(from decoder: Decoder) throws {
            value = try? Value(from: decoder)
            ack = try? Ack(from: decoder)
            device = try? decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .deviceId)
        }
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        deviceId = try box.decode(String.self, forKey: .deviceId)
        cursor = try box.decodeIfPresent(Int64.self, forKey: .cursor) ?? 0
        operations = try box.decodeIfPresent([SyncOperation].self, forKey: .operations) ?? []
        listeningDeviceId = try box.decodeIfPresent(String.self, forKey: .listeningDeviceId)
        preferences = try box.decodeIfPresent(SyncPreferences.self, forKey: .preferences)
        telemetryCursor = try box.decodeIfPresent(Int64.self, forKey: .telemetryCursor) ?? 0
        savedAlbumsCursor = try box.decodeIfPresent(Int64.self, forKey: .savedAlbumsCursor)
        let history = try box.decodeIfPresent([Item<ListeningSessionWire,SyncTelemetryAccepted>].self, forKey: .sessions)
        let albums = try box.decodeIfPresent([Item<SavedAlbumWire,SyncSavedAlbumsExchange.Accepted>].self, forKey: .savedAlbums)
        sessions = history?.compactMap(\.value)
        savedAlbums = albums?.compactMap(\.value)
        var skipped = 0
        for (index, item) in (history ?? []).enumerated() where item.value == nil {
            let ack = item.ack.flatMap { UUID(uuidString: $0.id) != nil && (1...9_007_199_254_740_991).contains($0.sequence) ? $0 : nil }
            invalidSessions.append(.init(index: index - skipped, deviceId: item.device, ack: ack))
            if ack == nil { skipped += 1 }
        }
        skipped = 0
        for (index, item) in (albums ?? []).enumerated() where item.value == nil {
            let ack = item.ack.flatMap { (1...300).contains($0.id.utf16.count) && SyncValidation.timestamp.contains($0.updatedAt) ? $0 : nil }
            invalidAlbums.append(.init(index: index - skipped, ack: ack))
            if ack == nil { skipped += 1 }
        }
    }
}

struct SyncExchangeResponse: Codable, Equatable, Sendable {
    let acknowledgements: [SyncAcknowledgement]
    let changes: [SyncChange]
    let cursor: Int64
    let hasMore: Bool
    let preferences: SyncPreferences?
    let telemetry: SyncTelemetryExchange?
    var savedAlbums: SyncSavedAlbumsExchange? = nil
}

// MARK: - SSE Events

struct SyncAvailablePayload: Codable, Equatable, Sendable {
    let type: String
    let revision: Int64?
}

enum SyncEvent: Equatable, Sendable {
    case connected(Bool)
    case syncAvailable(revision: Int64?)
    case unauthorized
    case pinMismatch
}

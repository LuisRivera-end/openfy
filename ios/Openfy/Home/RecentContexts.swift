import Foundation
import GRDB

/// Kind of recently played listening context shown on the Home screen.
enum RecentContextKind: String, Codable, Hashable, Sendable {
    case song
    case album
    case artist
    case playlist
    case favorites
}

/// Persisted listening context card stored in `sync_meta` under `recent:<kind>:<id>`.
struct RecentContext: Codable, Hashable, Sendable {
    let kind: RecentContextKind
    let id: String
    let title: String
    let subtitle: String
    let artwork: String?
    let lastPlayedAt: Int64

    var homeKey: String { "\(kind.rawValue):\(id)" }
    var storageKey: String { "recent:\(kind.rawValue):\(id)" }

    static let favorites = RecentContext(
        kind: .favorites,
        id: "favorites",
        title: "Tus favoritas"
    )

    init(
        kind: RecentContextKind,
        id: String,
        title: String,
        subtitle: String = "",
        artwork: String? = nil,
        lastPlayedAt: Int64 = 0
    ) {
        self.kind = kind
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.artwork = artwork
        self.lastPlayedAt = lastPlayedAt
    }

    /// The same context as stored with a listening session.
    var listening: ListeningContextWire {
        switch kind {
        case .song: .song
        case .favorites: .favorites
        case .playlist: .playlist(id: id)
        case .album: .album(id: id, title: title, subtitle: subtitle, artwork: artwork)
        case .artist: .artist(id: id, title: title, subtitle: subtitle, artwork: artwork)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case id
        case title
        case subtitle
        case artwork
        case lastPlayedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try container.decode(RecentContextKind.self, forKey: .kind)
        self.id = try container.decode(String.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        self.artwork = try container.decodeIfPresent(String.self, forKey: .artwork)
        self.lastPlayedAt = try container.decodeIfPresent(Int64.self, forKey: .lastPlayedAt) ?? 0
    }
}

/// Observable store for recent listening contexts persisted in SQLite `sync_meta`.
@MainActor
final class RecentContextStore: ObservableObject {
    nonisolated static let maxItems = 10

    @Published private(set) var contexts: [RecentContext] = []

    let database: LibraryDatabase
    private var observationCancellable: (any DatabaseCancellable)?

    init(database: LibraryDatabase) {
        self.database = database

        let observation = ValueObservation.tracking { db -> [RecentContext] in
            try Self.fetchContexts(db)
        }
        observationCancellable = observation.start(
            in: database.writer,
            scheduling: .async(onQueue: .main),
            onError: { _ in },
            onChange: { [weak self] items in
                MainActor.assumeIsolated {
                    guard let self, self.observationCancellable != nil else { return }
                    self.contexts = items
                }
            }
        )
    }

    func close() {
        observationCancellable?.cancel()
        observationCancellable = nil
    }

    /// Persists a recent listening context in `sync_meta` (`recent:<kind>:<id>`)
    /// and trims stored entries to the 10 most recent.
    func record(_ context: RecentContext) {
        let trimmedId = context.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty else { return }
        let nowMs = Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
        let stamped = RecentContext(
            kind: context.kind,
            id: trimmedId,
            title: context.title,
            subtitle: context.subtitle,
            artwork: context.artwork,
            lastPlayedAt: context.lastPlayedAt > 0 ? context.lastPlayedAt : nowMs
        )
        // GRDB serializes writes, including trimming, and publishes the committed order.
        database.writer.asyncWrite({ db in
            let json = String(decoding: try JSONEncoder().encode(stamped), as: UTF8.self)
            try db.execute(
                sql: "INSERT OR REPLACE INTO sync_meta (key, value) VALUES (?, ?)",
                arguments: [stamped.storageKey, json]
            )
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT key, value FROM sync_meta WHERE key LIKE 'recent:%'"
            )
            let decoder = JSONDecoder()
            let parsed: [(key: String, lastPlayedAt: Int64)] = rows.compactMap { row in
                guard let key: String = row["key"],
                      let value: String = row["value"],
                      let raw = value.data(using: .utf8),
                      let decoded = try? decoder.decode(RecentContext.self, from: raw) else {
                    return nil
                }
                return (key, decoded.lastPlayedAt)
            }
            if parsed.count > Self.maxItems {
                let ordered = parsed.sorted { lhs, rhs in
                    if lhs.lastPlayedAt != rhs.lastPlayedAt { return lhs.lastPlayedAt > rhs.lastPlayedAt }
                    return lhs.key < rhs.key
                }
                for stale in ordered.dropFirst(Self.maxItems) {
                    try db.execute(
                        sql: "DELETE FROM sync_meta WHERE key = ?",
                        arguments: [stale.key]
                    )
                }
            }
        }, completion: { _, _ in })
    }

    nonisolated private static func fetchContexts(_ db: Database) throws -> [RecentContext] {
        let values = try String.fetchAll(
            db,
            sql: "SELECT value FROM sync_meta WHERE key LIKE 'recent:%'"
        )
        let decoder = JSONDecoder()
        return values
            .compactMap { raw -> RecentContext? in
                guard let data = raw.data(using: .utf8) else { return nil }
                return try? decoder.decode(RecentContext.self, from: data)
            }
            .sorted { lhs, rhs in
                if lhs.lastPlayedAt != rhs.lastPlayedAt {
                    return lhs.lastPlayedAt > rhs.lastPlayedAt
                }
                return lhs.homeKey < rhs.homeKey
            }
            .prefix(maxItems)
            .map { $0 }
    }
}

import Combine
import Foundation
import GRDB

/// Abstraction over `Catalog.recommendations` so `HomeModel` can be tested without a live JS runtime.
protocol RecommendationsProviding: Sendable {
    func recommendations(seed: YouTubeSong, excluded: [String], year: Int) async throws -> RecommendationsResponse
}

extension Catalog: RecommendationsProviding {}

/// Cached discovery payload persisted in `UserDefaults` under `home-discovery-v2`.
struct DiscoveryCache: Codable, Equatable, Sendable {
    let algorithmVersion: Int
    let songs: [YouTubeSong]
    let albums: [YouTubeAlbum]
    let fetchedAtMs: Int64
}

/// Home screen view model: quick access, cached discovery suggestions & releases, recent activity,
/// and user collections with reactive exclusions against library and listening history.
@MainActor
final class HomeModel: ObservableObject {
    enum DiscoveryState: Equatable, Sendable {
        case idle
        case loading
        case failed(String)
        case loaded
    }

    static let cacheKey = "home-discovery-v2"
    static let cacheTTL: TimeInterval = 60 * 60

    @Published private(set) var quickAccess: [RecentContext] = []
    @Published private(set) var suggestions: [YouTubeSong] = []
    @Published private(set) var releases: [YouTubeAlbum] = []
    @Published private(set) var recentContexts: [RecentContext] = []
    @Published private(set) var recentSongs: [SongRecord] = []
    @Published private(set) var collections: [RecentContext] = []
    @Published private(set) var discoveryState: DiscoveryState = .idle

    private let catalog: any RecommendationsProviding
    private let library: LibraryRepository
    private let recents: RecentContextStore
    private let defaults: UserDefaults
    private let now: @Sendable () -> Date

    private var cachedDiscovery: DiscoveryCache?
    private var listeningRows: [ListeningRecord] = []
    private var activeSongId: String?
    private var isDiscovering = false
    private var cancellables = Set<AnyCancellable>()
    private var listeningObservation: (any DatabaseCancellable)?
    private var recentSongsObservation: (any DatabaseCancellable)?

    init(
        catalog: any RecommendationsProviding,
        library: LibraryRepository,
        recents: RecentContextStore,
        defaults: UserDefaults = .standard,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.catalog = catalog
        self.library = library
        self.recents = recents
        self.defaults = defaults
        self.now = now

        if let data = defaults.data(forKey: Self.cacheKey),
           let decoded = try? JSONDecoder().decode(DiscoveryCache.self, from: data),
           decoded.algorithmVersion == Discovery.version {
            self.cachedDiscovery = decoded
            self.discoveryState = .loaded
        }

        bindObservations()
    }

    /// Calendar year in `America/Mexico_City` used for "Lanzamientos de <año>".
    var currentYear: Int {
        Discovery.homeYear(at: now())
    }

    /// True when the user has no songs, recents, suggestions, releases, or collections to show.
    var isEmpty: Bool {
        library.songsById.isEmpty
            && recentContexts.isEmpty
            && recentSongs.isEmpty
            && suggestions.isEmpty
            && releases.isEmpty
            && collections.isEmpty
            && discoveryState != .loading
    }

    /// Keeps the currently playing suggestion card visible while its first listen is recorded.
    func setActiveSongId(_ songId: String?) {
        guard activeSongId != songId else { return }
        activeSongId = songId
        recompute()
    }

    /// Fetches discovery suggestions and current-year releases from up to 3 distinct artist seeds.
    /// Uses the 1-hour `UserDefaults` cache unless `force == true`, and skips network when no seeds exist.
    func discover(force: Bool = false) async {
        guard !isDiscovering else { return }

        let nowMs = Int64((now().timeIntervalSince1970 * 1000.0).rounded())
        if !force, let cache = cachedDiscovery, cache.algorithmVersion == Discovery.version {
            let ageMs = nowMs - cache.fetchedAtMs
            let ttlMs = Int64(Self.cacheTTL * 1000.0)
            if ageMs >= 0 && ageMs <= ttlMs {
                recompute()
                discoveryState = .loaded
                return
            }
        }

        isDiscovering = true
        defer { isDiscovering = false }

        await refreshListeningFromDatabase()

        let seedRecords = Discovery.seeds(
            songs: Array(library.songsById.values),
            listening: listeningRows
        )
        let seedSongs = seedRecords
            .compactMap { Discovery.youtubeSong(from: $0) }
            .filter { Discovery.hasNamedArtist($0) }
        guard !seedSongs.isEmpty else {
            recompute()
            return
        }

        discoveryState = .loading

        let year = Discovery.homeYear(at: now())
        let initialExclusions = currentExclusions()
        let excludedVideoIds = initialExclusions.excludedVideoIds

        do {
            var songGroups: [[YouTubeSong]] = []
            var albumGroups: [[YouTubeAlbum]] = []
            songGroups.reserveCapacity(seedSongs.count)
            albumGroups.reserveCapacity(seedSongs.count)

            for seed in seedSongs {
                try Task.checkCancellation()
                let response = try await catalog.recommendations(
                    seed: seed,
                    excluded: excludedVideoIds,
                    year: year
                )
                songGroups.append(response.songs)
                albumGroups.append(response.albums)
            }

            try Task.checkCancellation()

            await refreshListeningFromDatabase()
            let latestExclusions = currentExclusions()
            let filteredSongs = Array(
                Discovery.interleave(songGroups, by: \.videoId)
                    .filter { latestExclusions.permits($0, activeId: activeSongId) }
                    .prefix(Discovery.maxSongs)
            )
            let filteredAlbums = Discovery.currentYearReleases(
                Discovery.distinctAlbums(albumGroups, excludedAlbumIds: latestExclusions.albumIds),
                year: year
            )

            let freshCache = DiscoveryCache(
                algorithmVersion: Discovery.version,
                songs: filteredSongs,
                albums: filteredAlbums,
                fetchedAtMs: Int64((now().timeIntervalSince1970 * 1000.0).rounded())
            )
            cachedDiscovery = freshCache
            if let encoded = try? JSONEncoder().encode(freshCache) {
                defaults.set(encoded, forKey: Self.cacheKey)
            }
            recompute()
            discoveryState = .loaded
        } catch is CancellationError {
            discoveryState = cachedDiscovery == nil ? .idle : .loaded
        } catch {
            discoveryState = .failed(catalogMessage(error))
        }
    }

    // MARK: - Reactive derivation

    private func refreshListeningFromDatabase() async {
        let writer = recents.database.writer
        if let rows = try? await writer.read({ db in
            try ListeningRecord.fetchAll(db, sql: "SELECT * FROM listening")
        }) {
            listeningRows = rows
        }
    }

    nonisolated private static func fetchRecentSongs(_ db: Database, limit: Int) throws -> [SongRecord] {
        guard limit > 0 else { return [] }
        return try SongRecord.fetchAll(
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

    private func bindObservations() {
        let observation = ValueObservation.tracking { db -> [ListeningRecord] in
            try ListeningRecord.fetchAll(db, sql: "SELECT * FROM listening")
        }
        listeningObservation = observation.start(
            in: recents.database.writer,
            scheduling: .immediate,
            onError: { _ in },
            onChange: { [weak self] rows in
                MainActor.assumeIsolated {
                    self?.listeningRows = rows
                    self?.recompute()
                }
            }
        )

        let recentSongsQuery = ValueObservation.tracking { db -> [SongRecord] in
            try Self.fetchRecentSongs(db, limit: 12)
        }
        recentSongsObservation = recentSongsQuery.start(
            in: recents.database.writer,
            scheduling: .immediate,
            onError: { _ in },
            onChange: { [weak self] songs in
                MainActor.assumeIsolated {
                    guard let self, self.recentSongs != songs else { return }
                    self.recentSongs = songs
                }
            }
        )

        Publishers.CombineLatest4(
            library.$songsById,
            library.$playlists,
            library.$favorites,
            recents.$contexts
        )
        .sink { [weak self] songsById, playlists, favorites, contexts in
            self?.recompute(
                songsById: songsById,
                playlists: playlists,
                favorites: favorites,
                contexts: contexts
            )
        }
        .store(in: &cancellables)
    }

    private func currentExclusions(
        songsById: [String: SongRecord]? = nil,
        playlists: [PlaylistRecord]? = nil
    ) -> DiscoveryExclusions {
        DiscoveryExclusions(
            songs: Array((songsById ?? library.songsById).values),
            playlists: playlists ?? library.playlists,
            listenedIds: Set(listeningRows.map(\.songId))
        )
    }

    private func recompute(
        songsById: [String: SongRecord]? = nil,
        playlists: [PlaylistRecord]? = nil,
        favorites: [SongRecord]? = nil,
        contexts: [RecentContext]? = nil
    ) {
        let activeSongsById = songsById ?? library.songsById
        let activePlaylists = playlists ?? library.playlists
        let activeFavorites = favorites ?? library.favorites
        let currentRecents = contexts ?? recents.contexts

        let homePlaylists = activePlaylists.map { playlist -> RecentContext in
            let firstArtwork = playlist.entryIds
                .compactMap { activeSongsById[$0]?.artwork }
                .first(where: { !$0.isEmpty })
            return RecentContext(
                kind: .playlist,
                id: playlist.id,
                title: playlist.name,
                subtitle: songCountText(playlist.entryIds.count),
                artwork: firstArtwork
            )
        }

        let hasFavorites = !activeFavorites.isEmpty
        recentContexts = currentRecents
        quickAccess = Discovery.quickAccess(
            hasFavorites: hasFavorites,
            recents: currentRecents,
            playlists: homePlaylists
        )

        var builtCollections: [RecentContext] = []
        if hasFavorites {
            builtCollections.append(.favorites)
        }
        builtCollections.append(contentsOf: homePlaylists)
        collections = Array(builtCollections.prefix(Discovery.maxCollections))

        let exclusions = currentExclusions(songsById: activeSongsById, playlists: activePlaylists)
        if let cache = cachedDiscovery, cache.algorithmVersion == Discovery.version {
            suggestions = Array(
                cache.songs
                    .filter { exclusions.permits($0, activeId: activeSongId) }
                    .prefix(Discovery.maxSongs)
            )
            releases = Discovery.currentYearReleases(
                cache.albums.filter { !exclusions.albumIds.contains($0.id) },
                year: currentYear
            )
        } else {
            suggestions = []
            releases = []
        }
    }
}

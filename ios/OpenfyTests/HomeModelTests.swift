import XCTest
@testable import Openfy

private actor FakeRecommendationsCatalog: RecommendationsProviding {
    struct Call: Sendable {
        let seedVideoId: String
        let excluded: [String]
        let year: Int
    }

    private var handler: @Sendable (YouTubeSong, [String], Int) async throws -> RecommendationsResponse
    private(set) var calls: [Call] = []

    init(handler: @escaping @Sendable (YouTubeSong, [String], Int) async throws -> RecommendationsResponse) {
        self.handler = handler
    }

    func recommendations(seed: YouTubeSong, excluded: [String], year: Int) async throws -> RecommendationsResponse {
        calls.append(Call(seedVideoId: seed.videoId, excluded: excluded, year: year))
        return try await handler(seed, excluded, year)
    }

    func callCount() -> Int {
        calls.count
    }

    func recordedCalls() -> [Call] {
        calls
    }
}

final class HomeModelTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "app.openfy.ios.tests.home.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
        }
        return (defaults, suite)
    }

    @MainActor
    private func makeFixture(
        catalog: any RecommendationsProviding,
        defaults: UserDefaults? = nil,
        now: @escaping @Sendable () -> Date = { Date(timeIntervalSince1970: 1_780_000_000) }
    ) throws -> (HomeModel, LibraryRepository, RecentContextStore, UserDefaults) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-ios-home-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        let db = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: db, filesRoot: root)
        let recents = RecentContextStore(database: db)
        let resolvedDefaults = defaults ?? makeIsolatedDefaults().0
        let model = HomeModel(
            catalog: catalog,
            library: library,
            recents: recents,
            defaults: resolvedDefaults,
            now: now
        )
        return (model, library, recents, resolvedDefaults)
    }

    private func sampleSong(
        videoId: String,
        title: String,
        artist: String = "Artista",
        artistId: String? = "UC_artist",
        albumId: String? = nil
    ) -> YouTubeSong {
        YouTubeSong(
            videoId: videoId,
            title: title,
            artists: [artist],
            album: "Álbum",
            artwork: "https://lh3.googleusercontent.com/\(videoId)=w544-h544-l90-rj",
            duration: 200,
            artistRefs: artistId.map { [YouTubeArtistRef(id: $0, name: artist)] },
            albumId: albumId
        )
    }

    @MainActor
    func testQuickAccessHiddenWithFewerThanTwoItems() async throws {
        let catalog = FakeRecommendationsCatalog { _, _, _ in
            RecommendationsResponse(songs: [], albums: [])
        }
        let (model, library, recents, _) = try makeFixture(catalog: catalog)

        // 0 items -> hidden
        XCTAssertTrue(model.quickAccess.isEmpty)

        // 1 item (only favorites) -> still hidden
        try library.toggleFavorite(sampleSong(videoId: "favSong0001", title: "Favorita"))
        XCTAssertTrue(model.quickAccess.isEmpty)
        XCTAssertEqual(model.collections.map(\.homeKey), ["favorites:favorites"])

        // 2 items (favorites + 1 playlist) -> visible
        let playlist = try library.createPlaylist(name: "Noche")
        XCTAssertEqual(
            model.quickAccess.map(\.homeKey),
            ["favorites:favorites", "playlist:\(playlist.id)"]
        )

        // Recent album inserts between favorites and playlists without duplicating
        recents.record(RecentContext(
            kind: .album,
            id: "MPREb_1",
            title: "Disco Reciente",
            subtitle: "Artista",
            lastPlayedAt: 500
        ))
        try await waitForRecents { recents.contexts.first?.id == "MPREb_1" }
        XCTAssertEqual(
            model.quickAccess.map(\.homeKey),
            ["favorites:favorites", "album:MPREb_1", "playlist:\(playlist.id)"]
        )
    }

    @MainActor
    private func waitForRecents(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !ready(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(ready())
    }

    @MainActor
    func testRecentContextStoreOrdersDescendingAndTrimsToTen() async throws {
        let db = try LibraryDatabase.inMemory()
        let store = RecentContextStore(database: db)

        for i in 1...12 {
            store.record(RecentContext(
                kind: .album,
                id: "alb-\(i)",
                title: "Álbum \(i)",
                lastPlayedAt: Int64(i * 100)
            ))
        }

        try await waitForRecents { store.contexts.first?.id == "alb-12" }
        XCTAssertEqual(store.contexts.count, 10)
        XCTAssertEqual(store.contexts.first?.id, "alb-12")
        XCTAssertEqual(store.contexts.last?.id, "alb-3")
    }

    @MainActor
    func testDiscoverSkipsNetworkWhenNoSeedsExist() async throws {
        let catalog = FakeRecommendationsCatalog { _, _, _ in
            RecommendationsResponse(songs: [], albums: [])
        }
        let (model, _, _, _) = try makeFixture(catalog: catalog)

        await model.discover(force: false)

        let count = await catalog.callCount()
        XCTAssertEqual(count, 0)
        XCTAssertEqual(model.discoveryState, .idle)
    }

    @MainActor
    func testDiscoverUsesFreshCacheAndSkipsNetwork() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_780_000_000) // May 2026
        let year = Discovery.homeYear(at: fixedNow)

        let suggested = sampleSong(videoId: "sugSong0001", title: "Descubrimiento", artist: "Nuevo Artista", artistId: "UC_new")
        let release = YouTubeAlbum(
            id: "MPREb_release",
            title: "Estreno",
            artists: [YouTubeArtistRef(id: "UC_new", name: "Nuevo Artista")],
            artwork: nil,
            year: year
        )
        let catalog = FakeRecommendationsCatalog { _, _, _ in
            RecommendationsResponse(songs: [suggested], albums: [release])
        }
        let (defaults, _) = makeIsolatedDefaults()
        let (model, library, recents, _) = try makeFixture(
            catalog: catalog,
            defaults: defaults,
            now: { fixedNow }
        )

        let seed = try library.saveRemote(sampleSong(videoId: "seedVid0001", title: "Semilla", artist: "Artista Base", artistId: "UC_base"))
        try library.recordListening(songId: seed.id, day: "2026-05-20", deltaMs: 90_000, counted: true, at: fixedNow)

        await model.discover(force: false)
        var calls = await catalog.callCount()
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(model.discoveryState, .loaded)
        XCTAssertEqual(model.suggestions.map(\.videoId), ["sugSong0001"])
        XCTAssertEqual(model.releases.map(\.id), ["MPREb_release"])

        // Second model sharing the same cache within 1 hour skips network.
        let halfHourLater = fixedNow.addingTimeInterval(30 * 60)
        let secondModel = HomeModel(
            catalog: catalog,
            library: library,
            recents: recents,
            defaults: defaults,
            now: { halfHourLater }
        )
        await secondModel.discover(force: false)
        XCTAssertEqual(secondModel.suggestions.map(\.videoId), ["sugSong0001"])
        calls = await catalog.callCount()
        XCTAssertEqual(calls, 1)

        // Force refresh bypasses the cache.
        await secondModel.discover(force: true)
        calls = await catalog.callCount()
        XCTAssertEqual(calls, 2)
    }

    @MainActor
    func testReactiveExclusionsFilterFavoritePlaylistAndListenedSongs() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_780_000_000)
        let songA = sampleSong(videoId: "candA000001", title: "Canción A", artist: "Banda A", artistId: "UC_a")
        let songB = sampleSong(videoId: "candB000002", title: "Canción B", artist: "Banda B", artistId: "UC_b")
        let songC = sampleSong(videoId: "candC000003", title: "Canción C", artist: "Banda C", artistId: "UC_c")
        let songARemaster = sampleSong(
            videoId: "candA000099",
            title: "Canción A (Official Video) [Remastered 2025]",
            artist: "Banda A - Topic",
            artistId: "UC_a"
        )

        let catalog = FakeRecommendationsCatalog { _, _, _ in
            RecommendationsResponse(songs: [songA, songB, songC, songARemaster], albums: [])
        }
        let (model, library, _, _) = try makeFixture(catalog: catalog, now: { fixedNow })

        let seed = try library.saveRemote(sampleSong(videoId: "seedVid0002", title: "Semilla", artist: "Origen", artistId: "UC_orig"))
        try library.recordListening(songId: seed.id, day: "2026-05-20", deltaMs: 60_000, counted: true, at: fixedNow)

        await model.discover(force: true)
        XCTAssertEqual(model.suggestions.map(\.videoId), ["candA000001", "candB000002", "candC000003", "candA000099"])

        // Favoriting songA removes both songA and its remaster variant by normalized identity.
        try library.toggleFavorite(songA)
        XCTAssertEqual(model.suggestions.map(\.videoId), ["candB000002", "candC000003"])

        // Adding songB to a playlist excludes songB.
        let playlist = try library.createPlaylist(name: "Favoritas de prueba")
        try library.addToPlaylist(id: playlist.id, song: songB)
        XCTAssertEqual(model.suggestions.map(\.videoId), ["candC000003"])

        // Recording a listen on songC keeps it while it is the active playing song, then excludes it once inactive.
        let savedC = try library.saveRemote(songC)
        model.setActiveSongId(savedC.id)
        try library.recordListening(songId: savedC.id, day: "2026-05-20", deltaMs: 45_000, counted: true, at: fixedNow)
        // Allow GRDB ValueObservation to deliver the listening table update on the main queue.
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(model.suggestions.map(\.videoId), ["candC000003"])

        model.setActiveSongId(nil)
        XCTAssertTrue(model.suggestions.isEmpty)
    }

    @MainActor
    func testDiscoverSkipsSeedsWithoutNamedArtist() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_780_000_000)
        let catalog = FakeRecommendationsCatalog { _, _, _ in
            RecommendationsResponse(songs: [], albums: [])
        }
        let (model, library, _, _) = try makeFixture(catalog: catalog, now: { fixedNow })

        let nameless = YouTubeSong(
            videoId: "noArtist001",
            title: "Sin Artista",
            artists: [],
            artistRefs: [YouTubeArtistRef(id: "UC_empty", name: "")]
        )
        let saved = try library.saveRemote(nameless)
        try library.recordListening(songId: saved.id, day: "2026-05-20", deltaMs: 90_000, counted: true, at: fixedNow)

        await model.discover(force: true)

        let count = await catalog.callCount()
        XCTAssertEqual(count, 0)
        XCTAssertEqual(model.discoveryState, .idle)
    }

    @MainActor
    func testRecentSongsUpdatesReactivelyViaObservation() async throws {
        let t1 = Date(timeIntervalSince1970: 1_780_000_000)
        let t2 = t1.addingTimeInterval(60)
        let catalog = FakeRecommendationsCatalog { _, _, _ in
            RecommendationsResponse(songs: [], albums: [])
        }
        let (model, library, _, _) = try makeFixture(catalog: catalog, now: { t2 })

        let first = try library.saveRemote(sampleSong(videoId: "recSong0001", title: "Primera", artist: "Banda 1", artistId: "UC_1"))
        let second = try library.saveRemote(sampleSong(videoId: "recSong0002", title: "Segunda", artist: "Banda 2", artistId: "UC_2"))

        try library.recordListening(songId: first.id, day: "2026-05-20", deltaMs: 30_000, counted: true, at: t1)
        try library.recordListening(songId: second.id, day: "2026-05-20", deltaMs: 30_000, counted: true, at: t2)

        try await waitForRecents { model.recentSongs.count == 2 }
        XCTAssertEqual(model.recentSongs.map(\.id), [second.id, first.id])
    }
}

import XCTest
@testable import Openfy

final class SearchAndDetailTests: XCTestCase {
    // MARK: - Top Result ("Resultado más relevante")

    func testTopResultExactMatchPrefersArtistOverSongAndAlbum() {
        let artist = YouTubeArtist(id: "UC1", name: "Junior H", artwork: nil)
        let song = YouTubeSong(videoId: "v1", title: "Junior H", artists: ["Otro"])
        let album = YouTubeAlbum(id: "MPRE1", title: "Junior H", artists: [], artwork: nil, year: 2026)

        let top = SearchCatalogLogic.selectTopResult(
            query: "  junior h ",
            artists: [artist],
            songs: [song],
            albums: [album]
        )

        XCTAssertEqual(top, .artist(artist))
    }

    func testTopResultExactMatchIgnoresDiacriticsAndPrefersSongOverAlbum() {
        let artist = YouTubeArtist(id: "UC1", name: "Otro Artista", artwork: nil)
        let song = YouTubeSong(videoId: "v1", title: "Canción", artists: ["Artista"])
        let album = YouTubeAlbum(id: "MPRE1", title: "Cancion", artists: [], artwork: nil, year: 2025)

        let top = SearchCatalogLogic.selectTopResult(
            query: "cancion",
            artists: [artist],
            songs: [song],
            albums: [album]
        )

        XCTAssertEqual(top, .song(song))
    }

    func testTopResultExactMatchFallsBackToAlbum() {
        let artist = YouTubeArtist(id: "UC1", name: "Junior H", artwork: nil)
        let song = YouTubeSong(videoId: "v1", title: "ERRORE$", artists: ["Junior H"])
        let album = YouTubeAlbum(id: "MPRE1", title: "Sad Boyz 4 Life II", artists: [], artwork: nil, year: 2023)

        let top = SearchCatalogLogic.selectTopResult(
            query: "sad boyz 4 life ii",
            artists: [artist],
            songs: [song],
            albums: [album]
        )

        XCTAssertEqual(top, .album(album))
    }

    func testTopResultWithoutExactMatchUsesSongThenArtistThenAlbum() {
        let artist = YouTubeArtist(id: "UC1", name: "Junior H", artwork: nil)
        let song = YouTubeSong(videoId: "v1", title: "NO TENGA$ MIEDO", artists: ["Junior H"])
        let album = YouTubeAlbum(id: "MPRE1", title: "DEPR</3$$ED MFKZ", artists: [], artwork: nil, year: 2026)

        XCTAssertEqual(
            SearchCatalogLogic.selectTopResult(query: "corridos", artists: [artist], songs: [song], albums: [album]),
            .song(song)
        )
        XCTAssertEqual(
            SearchCatalogLogic.selectTopResult(query: "corridos", artists: [artist], songs: [], albums: [album]),
            .artist(artist)
        )
        XCTAssertEqual(
            SearchCatalogLogic.selectTopResult(query: "corridos", artists: [], songs: [], albums: [album]),
            .album(album)
        )
        XCTAssertNil(
            SearchCatalogLogic.selectTopResult(query: "corridos", artists: [], songs: [], albums: [])
        )
    }

    // MARK: - Recent Searches

    @MainActor
    func testRecentSearchesOrderDeduplicationLimitAndClear() {
        let suiteName = "openfy.tests.recent.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Could not create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = RecentSearchesStore(defaults: defaults, key: RecentSearchesStore.storageKey)
        XCTAssertTrue(store.items.isEmpty)

        // Ignores blank entries.
        store.record("   ")
        XCTAssertTrue(store.items.isEmpty)

        // Newest first + case/diacritic deduplication.
        store.record("Junior H")
        store.record("Canción")
        store.record("cancion")
        XCTAssertEqual(store.items, ["cancion", "Junior H"])

        // Persists across instances.
        let reloaded = RecentSearchesStore(defaults: defaults, key: RecentSearchesStore.storageKey)
        XCTAssertEqual(reloaded.items, ["cancion", "Junior H"])

        // Remove single entry.
        store.remove("Junior H")
        XCTAssertEqual(store.items, ["cancion"])

        // Caps at 20 items, keeping most recent.
        for index in 1...25 {
            store.record("consulta \(index)")
        }
        XCTAssertEqual(store.items.count, 20)
        XCTAssertEqual(store.items.first, "consulta 25")
        XCTAssertEqual(store.items.last, "consulta 6")

        // Clear removes everything and clears persisted storage.
        store.clear()
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertNil(defaults.stringArray(forKey: RecentSearchesStore.storageKey))
    }

    // MARK: - Album vs Single Separation & Latest Release

    func testSeparateReleasesKeepsAlbumsAndSinglesDistinctAndDeduplicated() {
        let album1 = YouTubeAlbum(id: "A1", title: "Album Uno", artists: [], artwork: nil, year: 2024)
        let album1Dup = YouTubeAlbum(id: "A1", title: "Album Uno Dup", artists: [], artwork: nil, year: 2024)
        let album2 = YouTubeAlbum(id: "A2", title: "Album Dos", artists: [], artwork: nil, year: 2026)
        let single1 = YouTubeAlbum(id: "S1", title: "Single Uno", artists: [], artwork: nil, year: 2025)
        let single1Dup = YouTubeAlbum(id: "S1", title: "Single Uno Dup", artists: [], artwork: nil, year: 2025)

        let separated = DetailModel.separateReleases(
            albums: [album1, album1Dup, album2],
            singles: [album2, single1, single1Dup]
        )

        XCTAssertEqual(separated.albums.map(\.id), ["A1", "A2"])
        XCTAssertEqual(separated.singles.map(\.id), ["S1"])
    }

    func testSelectLatestReleasePicksHighestYearAndPrefersAlbumOnTie() {
        let olderAlbum = YouTubeAlbum(id: "A1", title: "Viejo", artists: [], artwork: nil, year: 2023)
        let latestAlbum = YouTubeAlbum(id: "A2", title: "Nuevo", artists: [], artwork: nil, year: 2026)
        let sameYearSingle = YouTubeAlbum(id: "S1", title: "Sencillo 2026", artists: [], artwork: nil, year: 2026)

        let latest = DetailModel.selectLatestRelease(
            albums: [olderAlbum, latestAlbum],
            singles: [sameYearSingle]
        )

        XCTAssertEqual(latest?.album.id, "A2")
        XCTAssertEqual(latest?.isSingle, false)
        XCTAssertEqual(latest?.kindLabel, "Álbum")
    }

    // MARK: - Deduplication

    func testDeduplicationPreservesFirstOccurrence() {
        let songs = [
            YouTubeSong(videoId: "v1", title: "Primero", artists: ["A"]),
            YouTubeSong(videoId: "v2", title: "Segundo", artists: ["B"]),
            YouTubeSong(videoId: "v1", title: "Duplicado", artists: ["A"]),
        ]
        XCTAssertEqual(SearchCatalogLogic.deduplicateSongs(songs).map(\.title), ["Primero", "Segundo"])

        let artists = [
            YouTubeArtist(id: "UC1", name: "Artista 1", artwork: nil),
            YouTubeArtist(id: "UC1", name: "Artista 1 Dup", artwork: nil),
            YouTubeArtist(id: "UC2", name: "Artista 2", artwork: nil),
        ]
        XCTAssertEqual(SearchCatalogLogic.deduplicateArtists(artists).map(\.name), ["Artista 1", "Artista 2"])

        let albums = [
            YouTubeAlbum(id: "M1", title: "Álbum 1", artists: [], artwork: nil, year: 2025),
            YouTubeAlbum(id: "M2", title: "Álbum 2", artists: [], artwork: nil, year: 2026),
            YouTubeAlbum(id: "M1", title: "Álbum 1 Dup", artists: [], artwork: nil, year: 2025),
        ]
        XCTAssertEqual(SearchCatalogLogic.deduplicateAlbums(albums).map(\.title), ["Álbum 1", "Álbum 2"])
    }

    // MARK: - Provider Model Decoding (similar & trackNumber)

    func testDecodesArtistProfileWithAndWithoutSimilar() throws {
        let withoutSimilarJSON = """
        {
            "id": "UC123456",
            "name": "Junior H",
            "artwork": "https://lh3.googleusercontent.com/portrait",
            "banner": "https://lh3.googleusercontent.com/banner",
            "description": "Biografía de prueba.",
            "topSongs": [],
            "albums": [],
            "singles": []
        }
        """
        let profileWithout = try JSONDecoder().decode(
            YouTubeArtistProfile.self,
            from: XCTUnwrap(withoutSimilarJSON.data(using: .utf8))
        )
        XCTAssertEqual(profileWithout.id, "UC123456")
        XCTAssertNil(profileWithout.similar)
        XCTAssertNil(profileWithout.expandable)

        let withSimilarJSON = """
        {
            "id": "UC123456",
            "name": "Junior H",
            "artwork": null,
            "banner": null,
            "description": null,
            "topSongs": [],
            "albums": [],
            "singles": [],
            "similar": [
                { "id": "UC999", "name": "Natanael Cano", "artwork": "https://lh3.googleusercontent.com/nata" }
            ],
            "expandable": { "songs": true, "albums": false, "singles": false, "videos": false }
        }
        """
        let profileWith = try JSONDecoder().decode(
            YouTubeArtistProfile.self,
            from: XCTUnwrap(withSimilarJSON.data(using: .utf8))
        )
        XCTAssertEqual(profileWith.similar?.count, 1)
        XCTAssertEqual(profileWith.similar?.first?.name, "Natanael Cano")
        XCTAssertEqual(profileWith.expandable?.songs, true)
    }

    func testDecodesSongTrackNumberAndFallsBackToPosition() throws {
        let withTrackJSON = """
        {
            "videoId": "abc12345678",
            "title": "Pista 4",
            "artists": ["Junior H"],
            "trackNumber": 4
        }
        """
        let withoutTrackJSON = """
        {
            "videoId": "def12345678",
            "title": "Sin número",
            "artists": ["Junior H"]
        }
        """

        let withTrack = try JSONDecoder().decode(YouTubeSong.self, from: XCTUnwrap(withTrackJSON.data(using: .utf8)))
        let withoutTrack = try JSONDecoder().decode(YouTubeSong.self, from: XCTUnwrap(withoutTrackJSON.data(using: .utf8)))

        XCTAssertEqual(withTrack.trackNumber, 4)
        XCTAssertEqual(DetailModel.trackNumber(for: withTrack, at: 0), 4)
        XCTAssertNil(withoutTrack.trackNumber)
        XCTAssertEqual(DetailModel.trackNumber(for: withoutTrack, at: 2), 3)
    }

    func testProviderRuntimeAllowsSearchSuggestions() {
        XCTAssertTrue(ProviderRuntime.allowedMethods.contains("searchSuggestions"))
    }
}

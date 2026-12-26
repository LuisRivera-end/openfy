import XCTest
@testable import Openfy

@MainActor
final class MacPagesTests: XCTestCase {
    // MARK: - Stack Entry Identity & Release (PageContent State Preservation)

    func testStackEntriesPreserveIdentityOnPushAndReleaseOnBack() {
        let navigation = MacNavigation()
        navigation.section = .library

        navigation.open(.detail(.artist(id: "ar-1", name: "Brisa del Pacífico")))
        guard let artistEntry = navigation.stackEntries.first else {
            XCTFail("Expected artist stack entry")
            return
        }

        navigation.open(.detail(.album(id: "al-1", title: "Horizontes del Norte")))
        XCTAssertEqual(navigation.stackEntries.count, 2)
        XCTAssertEqual(navigation.stackEntries[0].id, artistEntry.id)

        // Going back releases the album entry while keeping the artist entry's exact identity.
        navigation.back()
        XCTAssertEqual(navigation.stackEntries.count, 1)
        XCTAssertEqual(navigation.stackEntries[0].id, artistEntry.id)
        XCTAssertEqual(navigation.stackEntries[0].route, .detail(.artist(id: "ar-1", name: "Brisa del Pacífico")))

        // Forwarding creates a fresh entry on the stack.
        navigation.forward()
        XCTAssertEqual(navigation.stackEntries.count, 2)
        XCTAssertEqual(navigation.stackEntries[0].id, artistEntry.id)
    }

    func testArtistSubpagesRoutesPushAndPopCleanly() {
        let navigation = MacNavigation()
        navigation.open(.detail(.artist(id: "ar-1", name: "Estación Sur")))
        navigation.open(.artistAllSongs(id: "ar-1", name: "Estación Sur"))
        navigation.open(.artistDiscography(id: "ar-1", name: "Estación Sur"))

        XCTAssertEqual(navigation.path.count, 3)
        XCTAssertEqual(navigation.currentRoute, .artistDiscography(id: "ar-1", name: "Estación Sur"))

        navigation.back()
        XCTAssertEqual(navigation.currentRoute, .artistAllSongs(id: "ar-1", name: "Estación Sur"))

        navigation.popToRoot()
        XCTAssertTrue(navigation.path.isEmpty)
        XCTAssertTrue(navigation.stackEntries.isEmpty)
    }

    // MARK: - Home Deduplication Rules

    func testHomeReleasesDeduplicateAgainstRecentContextsAndDuplicates() {
        let album1 = YouTubeAlbum(id: "al-1", title: "Horizontes", artists: [YouTubeArtistRef(id: "a1", name: "Brisa")], artwork: nil, year: 2026)
        let album1Dup = YouTubeAlbum(id: "al-1", title: "Horizontes", artists: [YouTubeArtistRef(id: "a1", name: "Brisa")], artwork: nil, year: 2026)
        let album2 = YouTubeAlbum(id: "al-2", title: "Luces", artists: [YouTubeArtistRef(id: "a2", name: "Solsticio")], artwork: nil, year: 2026)

        let recentAlbum = RecentContext(kind: .album, id: "al-1", title: "Horizontes", subtitle: "Brisa")
        let filtered = MacHomePresentation.displayedReleases(
            releases: [album1, album1Dup, album2],
            recentContexts: [recentAlbum],
            recentSongs: [],
            quickAccess: [],
            showsQuickAccess: false,
            showsSuggestions: true
        )

        XCTAssertEqual(filtered.map(\.id), ["al-2"])
    }

    func testHomeRecentContextsAvoidRepeatingFavoritesWhenInCollections() {
        let recents = [
            RecentContext.favorites,
            RecentContext(kind: .album, id: "al-1", title: "Horizontes", subtitle: "Brisa"),
        ]
        let collections = [RecentContext.favorites]

        let visible = MacHomePresentation.displayedRecentContexts(recentContexts: recents, collections: collections)
        XCTAssertEqual(visible.map(\.homeKey), ["album:al-1"])
    }

    // MARK: - Filter Badge Counts & Local Format Badges

    func testFilterBadgeCountTracksLibraryAndCollectionFilters() {
        var libraryFilters = LibraryFilters.default
        XCTAssertEqual(MacFilterBadgeCount.count(for: libraryFilters), 0)

        libraryFilters.onlyDownloaded = true
        libraryFilters.artist = "Brisa"
        libraryFilters.source = .local
        XCTAssertEqual(MacFilterBadgeCount.count(for: libraryFilters), 3)

        var collectionState = CollectionFilterState()
        XCTAssertEqual(MacFilterBadgeCount.count(for: collectionState), 0)

        collectionState.onlyFavorites = true
        collectionState.sort = .plays
        XCTAssertEqual(MacFilterBadgeCount.count(for: collectionState), 2)
    }

    func testLocalFormatBadgeAndMinutesDecimalFormatting() {
        XCTAssertEqual(MacPageFormat.localFileExtensionBadge(for: "/music/track.flac"), "FLAC")
        XCTAssertEqual(MacPageFormat.localFileExtensionBadge(for: "/music/track.m4a"), "M4A")
        XCTAssertNil(MacPageFormat.localFileExtensionBadge(for: nil))
        XCTAssertNil(MacPageFormat.localFileExtensionBadge(for: ""))

        XCTAssertEqual(MacPageFormat.minutesDecimal(0), "0.0")
        XCTAssertEqual(MacPageFormat.minutesDecimal(150_000), "2.5")

        let es = Locale(identifier: "es")
        XCTAssertEqual(MacPageFormat.songCount(1, locale: es), "1 canción")
        XCTAssertEqual(MacPageFormat.songCount(4, locale: es), "4 canciones")
        XCTAssertEqual(MacPageFormat.albumCount(1, locale: es), "1 álbum")
        XCTAssertEqual(MacPageFormat.albumCount(3, locale: es), "3 álbumes")
        XCTAssertEqual(MacPageFormat.artistCount(1, locale: es), "1 artista")
        XCTAssertEqual(MacPageFormat.artistCount(2, locale: es), "2 artistas")
        XCTAssertEqual(MacPageFormat.playlistCount(1, locale: es), "1 playlist")
        XCTAssertEqual(MacPageFormat.playlistCount(5, locale: es), "5 playlists")
        XCTAssertEqual(MacPageFormat.filteredCount(2, of: "4 canciones", locale: es), "2 de 4 canciones")
    }

    // MARK: - SongActionTarget Multi-Artist Submenu Support

    func testSongActionTargetResolvesMultipleArtistTargets() {
        let song = YouTubeSong(
            videoId: "dQw4w9WgXcQ",
            title: "Colaboración",
            artists: ["Brisa", "Solsticio"],
            artistRefs: [
                YouTubeArtistRef(id: "UC111", name: "Brisa"),
                YouTubeArtistRef(id: "UC222", name: "Solsticio"),
                YouTubeArtistRef(id: "UC111", name: "Brisa"),
            ]
        )
        let target = SongActionTarget.youtube(song)
        XCTAssertEqual(target.artistTargets.count, 2)
        XCTAssertEqual(target.artistTargets[0], .artist(id: "UC111", name: "Brisa"))
        XCTAssertEqual(target.artistTargets[1], .artist(id: "UC222", name: "Solsticio"))
        XCTAssertEqual(target.artistTarget, .artist(id: "UC111", name: "Brisa"))
    }
}

import GRDB
import SwiftUI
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

    // MARK: - Allocation-Free Formatters & Bounded Playlist Cache

    func testDurationAndGroupedIntegerMatchSharedFormatters() {
        let durations: [Double] = [-5, 0, .nan, .infinity, 5, 59, 60, 65.9, 3_599, 3_600, 3_665]
        for seconds in durations {
            XCTAssertEqual(
                MacPageFormat.durationMMSS(seconds),
                Theme.TimeFormat.mmss(seconds),
                "Duration mismatch for \(seconds)"
            )
        }

        let numbers = [-1_234_567, -1_000, -999, 0, 1, 42, 999, 1_000, 12_345, 1_234_567]
        for value in numbers {
            XCTAssertEqual(
                MacPageFormat.groupedInteger(value),
                RecapStoryFormat.integer(value),
                "Grouped integer mismatch for \(value)"
            )
        }

        XCTAssertEqual(MacPageFormat.minutesDecimal(6_000), "0.1")
        XCTAssertEqual(MacPageFormat.minutesDecimal(59_999), "1.0")
    }

    func testPlaylistCacheInvalidatesOnEntriesAndSongRevisionChanges() {
        MacPlaylistCache.reset()
        defer { MacPlaylistCache.reset() }

        let songA = SongRecord(id: "youtube:aaa11111111", title: "A", artist: "Art", artwork: "https://example.com/a.jpg")
        let songB = SongRecord(id: "youtube:bbb22222222", title: "B", artist: "Art", artwork: "https://example.com/b.jpg")
        let songAUpdated = SongRecord(id: "youtube:aaa11111111", title: "A", artist: "Art", artwork: "https://example.com/a2.jpg")

        var playlist = PlaylistRecord(
            id: "pl-cache-1",
            name: "Lista",
            entries: #"["youtube:aaa11111111","youtube:aaa11111111"]"#
        )
        XCTAssertEqual(MacPlaylistCache.entryIds(for: playlist), ["youtube:aaa11111111", "youtube:aaa11111111"])

        let initialCovers = MacPlaylistCache.mosaicCovers(
            for: playlist,
            songsById: [songA.id: songA, songB.id: songB],
            songRevision: 1
        )
        XCTAssertEqual(initialCovers, ["https://example.com/a.jpg"])

        playlist.entries = #"["youtube:aaa11111111","youtube:bbb22222222"]"#
        XCTAssertEqual(MacPlaylistCache.entryIds(for: playlist), ["youtube:aaa11111111", "youtube:bbb22222222"])
        let updatedEntryCovers = MacPlaylistCache.mosaicCovers(
            for: playlist,
            songsById: [songA.id: songA, songB.id: songB],
            songRevision: 1
        )
        XCTAssertEqual(updatedEntryCovers, ["https://example.com/a.jpg", "https://example.com/b.jpg"])

        let updatedArtCovers = MacPlaylistCache.mosaicCovers(
            for: playlist,
            songsById: [songA.id: songAUpdated, songB.id: songB],
            songRevision: 2
        )
        XCTAssertEqual(updatedArtCovers, ["https://example.com/a2.jpg", "https://example.com/b.jpg"])
    }

    func testPlayerThemeColorsCacheMatchesResolvedDarkPalette() {
        let darkGlass = OpenfyColors.resolve(
            style: .glass,
            mode: .dark,
            colorScheme: .dark,
            selection: .custom("#6366F1")
        )
        XCTAssertEqual(PlayerThemeColors.resolve(from: darkGlass), darkGlass)

        let lightClayA = OpenfyColors.resolve(
            style: .clay,
            mode: .light,
            colorScheme: .light,
            selection: .custom("#6366F1")
        )
        let expectedClayA = OpenfyColors.resolve(
            style: .clay,
            mode: .dark,
            colorScheme: .dark,
            selection: .custom("#6366F1")
        )
        XCTAssertEqual(PlayerThemeColors.resolve(from: lightClayA), expectedClayA)
        XCTAssertEqual(PlayerThemeColors.resolve(from: lightClayA), expectedClayA)

        let lightClayB = OpenfyColors.resolve(
            style: .clay,
            mode: .light,
            colorScheme: .light,
            selection: .custom("#10B981")
        )
        let expectedClayB = OpenfyColors.resolve(
            style: .clay,
            mode: .dark,
            colorScheme: .dark,
            selection: .custom("#10B981")
        )
        XCTAssertEqual(PlayerThemeColors.resolve(from: lightClayB), expectedClayB)
    }

    func testFavoritesThemeColorsCachePreservesIdentityAndLightMode() {
        FavoritesThemeColors.reset()
        defer { FavoritesThemeColors.reset() }

        let lightClassic = OpenfyColors.resolve(
            style: .classic,
            mode: .light,
            colorScheme: .light,
            selection: nil
        )
        XCTAssertTrue(FavoritesThemeColors.resolve(from: lightClassic) === lightClassic)

        let darkGlassA = OpenfyColors.resolve(
            style: .glass,
            mode: .dark,
            colorScheme: .dark,
            selection: .custom("#6366F1")
        )
        let first = FavoritesThemeColors.resolve(from: darkGlassA)
        let second = FavoritesThemeColors.resolve(from: darkGlassA)
        XCTAssertTrue(first === second)
        XCTAssertEqual(first, darkGlassA.resolvedFavoritesTintedDark())
        XCTAssertTrue(FavoritesThemeColors.resolve(from: first) === first)

        let darkGlassB = OpenfyColors.resolve(
            style: .glass,
            mode: .dark,
            colorScheme: .dark,
            selection: .custom("#10B981")
        )
        let third = FavoritesThemeColors.resolve(from: darkGlassB)
        XCTAssertFalse(first === third)
        XCTAssertEqual(third, darkGlassB.resolvedFavoritesTintedDark())
    }

    func testFavoritesDurationCacheReusesAndInvalidatesOnChanges() {
        FavoritesDurationCache.reset()
        defer { FavoritesDurationCache.reset() }

        let songA = SongRecord(id: "youtube:aaa11111111", title: "A", artist: "Art", duration: 180_000)
        let songB = SongRecord(id: "youtube:bbb22222222", title: "B", artist: "Art", duration: 240_000)
        let songNegative = SongRecord(id: "youtube:ccc33333333", title: "C", artist: "Art", duration: -5_000)

        XCTAssertEqual(FavoritesDurationCache.totalSeconds(for: [], songRevision: 1), 0, accuracy: 0.001)
        XCTAssertEqual(
            FavoritesDurationCache.totalSeconds(for: [songA, songB, songNegative], songRevision: 1),
            420.0,
            accuracy: 0.001
        )
        XCTAssertEqual(
            FavoritesDurationCache.totalSeconds(for: [songA, songB, songNegative], songRevision: 1),
            420.0,
            accuracy: 0.001
        )

        let songAUpdated = SongRecord(id: "youtube:aaa11111111", title: "A", artist: "Art", duration: 200_000)
        XCTAssertEqual(
            FavoritesDurationCache.totalSeconds(for: [songAUpdated, songB], songRevision: 2),
            440.0,
            accuracy: 0.001
        )
    }

    func testPlaylistCacheReadOnlyLookupsAvoidDecodingUntilWarmed() {
        MacPlaylistCache.reset()
        defer { MacPlaylistCache.reset() }

        let songA = SongRecord(id: "youtube:aaa11111111", title: "A", artist: "Art", artwork: "https://example.com/a.jpg")
        let playlist = PlaylistRecord(
            id: "pl-readonly-1",
            name: "Lista",
            entries: #"["youtube:aaa11111111","youtube:bbb22222222"]"#
        )

        XCTAssertNil(MacPlaylistCache.cachedEntryCount(for: playlist))
        XCTAssertNil(MacPlaylistCache.cachedMosaicCovers(for: playlist, songRevision: 1))

        _ = MacPlaylistCache.mosaicCovers(for: playlist, songsById: [songA.id: songA], songRevision: 1)
        XCTAssertEqual(MacPlaylistCache.cachedEntryCount(for: playlist), 2)
        XCTAssertEqual(MacPlaylistCache.cachedMosaicCovers(for: playlist, songRevision: 1), ["https://example.com/a.jpg"])
        XCTAssertNil(MacPlaylistCache.cachedMosaicCovers(for: playlist, songRevision: 2))
    }

    @MainActor
    func testRecapRepositoryRankingMatchesMostPlayedSnapshotAcrossPeriodsAndMetrics() async throws {
        let database = try LibraryDatabase.inMemory()
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-recap-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let defaults = UserDefaults(suiteName: "openfy.recap.test.\(UUID().uuidString)") ?? .standard

        let now = Date()
        let today = ListeningClock.dayString(for: now)
        let tenDaysAgo = ListeningClock.dayString(for: now.addingTimeInterval(-10 * 86_400))
        let oldDay = "2023-05-15"

        let songs: [SongRecord] = [
            SongRecord(
                id: "youtube:aaa11111111",
                title: "Brisa",
                artist: "Luna, Sol",
                album: "Horizontes",
                duration: 210_000,
                artwork: "https://example.com/a.jpg",
                metadata: #"{"artists":["Luna","Sol"]}"#,
                artistId: "UC-luna",
                albumId: "MPREb_1"
            ),
            SongRecord(
                id: "youtube:bbb22222222",
                title: "Olas",
                artist: "Luna",
                album: "Horizontes",
                duration: 195_000,
                artwork: "https://example.com/b.jpg",
                metadata: "{}",
                artistId: "UC-luna",
                albumId: "MPREb_1"
            ),
            SongRecord(
                id: "local:ccc33333333",
                title: "Atardecer",
                artist: "Costa",
                album: nil,
                duration: 320_000,
                artwork: nil,
                source: "local",
                metadata: "{}"
            )
        ]

        let records: [ListeningRecord] = [
            ListeningRecord(id: "r1", songId: "youtube:aaa11111111", day: today, listenedMs: 420_000, plays: 2, lastPlayedAt: 3_000),
            ListeningRecord(id: "r2", songId: "youtube:bbb22222222", day: tenDaysAgo, listenedMs: 900_000, plays: 4, lastPlayedAt: 2_000),
            ListeningRecord(id: "r3", songId: "local:ccc33333333", day: oldDay, listenedMs: 1_800_000, plays: 1, lastPlayedAt: 1_000)
        ]

        try await database.writer.write { db in
            for song in songs { try song.insert(db) }
            for row in records { try row.insert(db) }
        }

        let library = LibraryRepository(database: database, filesRoot: tempRoot, defaults: defaults)

        for period in ListeningPeriod.allCases {
            for byMinutes in [false, true] {
                let snapshot = await library.mostPlayedSnapshot(
                    since: period.cutoffDay(),
                    songLimit: Int.max,
                    artistLimit: Int.max
                )
                let expected = LibraryQuery.recapRanking(snapshot, byMinutes: byMinutes)
                let actual = await RecapRepository.ranking(library: library, period: period, byMinutes: byMinutes)
                let sync = RecapRepository.rankingSync(database: database, period: period, byMinutes: byMinutes)
                XCTAssertEqual(actual, expected, "Mismatch for period \(period) byMinutes=\(byMinutes)")
                XCTAssertEqual(sync, expected, "Sync mismatch for period \(period) byMinutes=\(byMinutes)")
            }
        }
    }
}

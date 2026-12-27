import Combine
import GRDB
import XCTest
@testable import Openfy

final class LibraryQueryAndHistoryTests: XCTestCase {
    @MainActor
    private func makeRepository() throws -> LibraryRepository {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-ios-p4-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        let db = try LibraryDatabase.inMemory()
        return LibraryRepository(database: db, filesRoot: root)
    }

    private func makeSong(
        id: String,
        title: String,
        artist: String,
        album: String? = nil,
        duration: Int64 = 180_000,
        source: String = "youtube",
        favorite: Bool = false,
        offlineReady: Bool = false,
        addedAt: Int64 = 1_000,
        genres: [String] = []
    ) -> SongRecord {
        let metadata: String
        if genres.isEmpty {
            metadata = "{}"
        } else {
            let encoded = genres.map { "\"\($0)\"" }.joined(separator: ",")
            metadata = "{\"genres\":[\(encoded)]}"
        }
        return SongRecord(
            id: id,
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            artwork: "https://example.com/\(id).jpg",
            source: source,
            path: source == "local" ? "originals/\(id).mp3" : nil,
            hash: nil,
            metadata: metadata,
            favorite: favorite,
            saved: true,
            offlineReady: offlineReady,
            artistId: source == "youtube" ? "UC_\(artist)" : nil,
            albumId: nil,
            addedAt: addedAt
        )
    }

    // MARK: - Filter tests

    func testFiltersByTextArtistAlbumGenreSourceDownloadedAndFavorites() {
        let songA = makeSong(
            id: "youtube:a",
            title: "Alpha",
            artist: "Junior H",
            album: "Sad Boyz",
            source: "youtube",
            favorite: true,
            offlineReady: false,
            genres: ["Corridos", "Regional"]
        )
        let songB = makeSong(
            id: "local:b",
            title: "Beta",
            artist: "Tame Impala",
            album: "Currents",
            source: "local",
            favorite: false,
            offlineReady: true,
            genres: ["Psychedelic Rock"]
        )
        let songC = makeSong(
            id: "youtube:c",
            title: "Gamma",
            artist: "Justice, Tame Impala",
            album: "Hyperdrama",
            source: "youtube",
            favorite: true,
            offlineReady: false,
            genres: ["Electronic"]
        )
        let allSongs = [songA, songB, songC]
        let downloads: [String: DownloadRecord] = [
            "youtube:c": DownloadRecord(id: "youtube:c", state: DownloadState.ready.rawValue)
        ]

        // Search matches title, artist, or album
        XCTAssertEqual(
            LibraryQuery.filterAndSort(songs: allSongs, searchQuery: "currents").map(\.id),
            ["local:b"]
        )
        XCTAssertEqual(
            LibraryQuery.filterAndSort(songs: allSongs, searchQuery: "tame").map(\.id),
            ["local:b", "youtube:c"]
        )

        // Artist filter
        var filters = LibraryFilters.default
        filters.artist = "junior h"
        XCTAssertTrue(filters.hasActiveFilters)
        XCTAssertEqual(LibraryQuery.filterAndSort(songs: allSongs, filters: filters).map(\.id), ["youtube:a"])

        // Album filter
        filters = .default
        filters.album = "hyperdrama"
        XCTAssertEqual(LibraryQuery.filterAndSort(songs: allSongs, filters: filters).map(\.id), ["youtube:c"])

        // Genre filter
        filters = .default
        filters.genre = "corridos"
        XCTAssertEqual(LibraryQuery.filterAndSort(songs: allSongs, filters: filters).map(\.id), ["youtube:a"])

        // Source filter
        filters = .default
        filters.source = .local
        XCTAssertEqual(LibraryQuery.filterAndSort(songs: allSongs, filters: filters).map(\.id), ["local:b"])

        filters.source = .youtube
        XCTAssertEqual(LibraryQuery.filterAndSort(songs: allSongs, filters: filters).map(\.id), ["youtube:a", "youtube:c"])

        // Downloaded filter (local or offlineReady or DownloadState.ready)
        filters = .default
        filters.onlyDownloaded = true
        XCTAssertEqual(
            LibraryQuery.filterAndSort(songs: allSongs, filters: filters, downloads: downloads).map(\.id),
            ["local:b", "youtube:c"]
        )

        // Favorites filter
        filters = .default
        filters.onlyFavorites = true
        XCTAssertEqual(LibraryQuery.filterAndSort(songs: allSongs, filters: filters).map(\.id), ["youtube:a", "youtube:c"])

        // Sort alone does not count as active filter
        filters = .default
        filters.sortOrder = .plays
        filters.descending = true
        XCTAssertFalse(filters.hasActiveFilters)
    }

    // MARK: - Sort tests (every criterion and direction)

    func testSortByEveryCriterionAscendingAndDescending() {
        let s1 = makeSong(id: "s1", title: "Charlie", artist: "Beto", album: "Zeta", duration: 200_000, addedAt: 300)
        let s2 = makeSong(id: "s2", title: "Alpha", artist: "Carlos", album: "AlphaAlbum", duration: 100_000, addedAt: 100)
        let s3 = makeSong(id: "s3", title: "Bravo", artist: "Ana", album: "Medio", duration: 300_000, addedAt: 200)
        let songs = [s1, s2, s3]

        let stats: [String: SongListeningStats] = [
            "s1": SongListeningStats(plays: 5, listenedMs: 600_000),
            "s2": SongListeningStats(plays: 5, listenedMs: 900_000),
            "s3": SongListeningStats(plays: 12, listenedMs: 300_000)
        ]

        func ids(order: LibrarySortOrder, descending: Bool) -> [String] {
            var filters = LibraryFilters.default
            filters.sortOrder = order
            filters.descending = descending
            return LibraryQuery.filterAndSort(songs: songs, filters: filters, listeningStats: stats).map(\.id)
        }

        XCTAssertEqual(ids(order: .original, descending: false), ["s1", "s2", "s3"])
        XCTAssertEqual(ids(order: .original, descending: true), ["s3", "s2", "s1"])

        XCTAssertEqual(ids(order: .title, descending: false), ["s2", "s3", "s1"])
        XCTAssertEqual(ids(order: .title, descending: true), ["s1", "s3", "s2"])

        XCTAssertEqual(ids(order: .artist, descending: false), ["s3", "s1", "s2"])
        XCTAssertEqual(ids(order: .artist, descending: true), ["s2", "s1", "s3"])

        XCTAssertEqual(ids(order: .album, descending: false), ["s2", "s3", "s1"])
        XCTAssertEqual(ids(order: .album, descending: true), ["s1", "s3", "s2"])

        XCTAssertEqual(ids(order: .duration, descending: false), ["s2", "s1", "s3"])
        XCTAssertEqual(ids(order: .duration, descending: true), ["s3", "s1", "s2"])

        // Plays: s1 (5, 600s) < s2 (5, 900s) < s3 (12, 300s)
        XCTAssertEqual(ids(order: .plays, descending: false), ["s1", "s2", "s3"])
        XCTAssertEqual(ids(order: .plays, descending: true), ["s3", "s2", "s1"])

        // Minutes (listenedMs): s3 (300s) < s1 (600s) < s2 (900s)
        XCTAssertEqual(ids(order: .minutes, descending: false), ["s3", "s1", "s2"])
        XCTAssertEqual(ids(order: .minutes, descending: true), ["s2", "s1", "s3"])

        // Date (addedAt): s2 (100) < s3 (200) < s1 (300)
        XCTAssertEqual(ids(order: .date, descending: false), ["s2", "s3", "s1"])
        XCTAssertEqual(ids(order: .date, descending: true), ["s1", "s3", "s2"])
    }

    func testFiltersPersistenceRoundTrip() {
        let suiteName = "openfy.test.filters.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Could not create isolated UserDefaults suite")
            return
        }
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
        }

        XCTAssertEqual(LibraryFilters.load(from: defaults), .default)

        var custom = LibraryFilters.default
        custom.artist = "Junior H"
        custom.album = "Sad Boyz"
        custom.genre = "Corridos"
        custom.source = .youtube
        custom.onlyDownloaded = true
        custom.onlyFavorites = true
        custom.sortOrder = .minutes
        custom.descending = true
        custom.save(to: defaults)

        XCTAssertEqual(LibraryFilters.load(from: defaults), custom)
    }

    func testCollectionGroupingAlphabeticalAndDateAdded() {
        let s1 = makeSong(id: "s1", title: "A", artist: "Zeta", album: "Older", addedAt: 100)
        let s2 = makeSong(id: "s2", title: "B", artist: "Alpha", album: "Newer", addedAt: 500)
        let s3 = makeSong(id: "s3", title: "C", artist: "Zeta", album: "Older", addedAt: 900)

        let albumsAZ = LibraryQuery.albumGroups(from: [s1, s2, s3], sort: .alphabetical)
        XCTAssertEqual(albumsAZ.map(\.name), ["Newer", "Older"])

        let albumsRecent = LibraryQuery.albumGroups(from: [s1, s2, s3], sort: .dateAdded)
        XCTAssertEqual(albumsRecent.map(\.name), ["Older", "Newer"])
        XCTAssertEqual(albumsRecent.first?.latestAddedAt, 900)

        let artistsAZ = LibraryQuery.artistGroups(from: [s1, s2, s3], sort: .alphabetical)
        XCTAssertEqual(artistsAZ.map(\.name), ["Alpha", "Zeta"])

        let artistsRecent = LibraryQuery.artistGroups(from: [s1, s2, s3], sort: .dateAdded)
        XCTAssertEqual(artistsRecent.map(\.name), ["Zeta", "Alpha"])
    }

    // MARK: - ListeningPeriod cutoff tests

    func testListeningPeriodCutoffsWithFixedDates() {
        let tz = TimeZone(identifier: "America/Mexico_City") ?? TimeZone(secondsFromGMT: -6 * 3600)!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz

        // 2026-12-13 15:00 local
        let dec13 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 15))!
        XCTAssertEqual(ListeningPeriod.sevenDays.cutoffDay(relativeTo: dec13, timeZone: tz), "2026-12-07")
        XCTAssertEqual(ListeningPeriod.thirtyDays.cutoffDay(relativeTo: dec13, timeZone: tz), "2026-11-14")
        XCTAssertEqual(ListeningPeriod.thisYear.cutoffDay(relativeTo: dec13, timeZone: tz), "2026-01-01")
        XCTAssertNil(ListeningPeriod.all.cutoffDay(relativeTo: dec13, timeZone: tz))

        // Crossing year boundary: 2026-01-03
        let jan03 = calendar.date(from: DateComponents(year: 2026, month: 1, day: 3, hour: 12))!
        XCTAssertEqual(ListeningPeriod.sevenDays.cutoffDay(relativeTo: jan03, timeZone: tz), "2025-12-28")
        XCTAssertEqual(ListeningPeriod.thirtyDays.cutoffDay(relativeTo: jan03, timeZone: tz), "2025-12-05")
        XCTAssertEqual(ListeningPeriod.thisYear.cutoffDay(relativeTo: jan03, timeZone: tz), "2026-01-01")
        XCTAssertNil(ListeningPeriod.all.cutoffDay(relativeTo: jan03, timeZone: tz))
    }

    // MARK: - Repository history queries (in-memory GRDB)

    @MainActor
    func testMostPlayedTotalsTopArtistsAndStatsFromListeningTable() throws {
        let repo = try makeRepository()

        let yt1 = YouTubeSong(
            videoId: "aaaaaaaaaaa",
            title: "Canción A",
            artists: ["Junior H"],
            album: "Álbum 1",
            artwork: "https://example.com/a.jpg",
            duration: 210,
            artistRefs: [YouTubeArtistRef(id: "UC_junior", name: "Junior H")],
            albumId: nil
        )
        let yt2 = YouTubeSong(
            videoId: "bbbbbbbbbbb",
            title: "Canción B",
            artists: ["Junior H", "Invitado"],
            album: "Álbum 1",
            artwork: "https://example.com/b.jpg",
            duration: 190,
            artistRefs: [YouTubeArtistRef(id: "UC_junior", name: "Junior H")],
            albumId: nil
        )
        let yt3 = YouTubeSong(
            videoId: "ccccccccccc",
            title: "Canción C",
            artists: ["Tame Impala"],
            album: "Currents",
            artwork: "https://example.com/c.jpg",
            duration: 240,
            artistRefs: [YouTubeArtistRef(id: "UC_tame", name: "Tame Impala")],
            albumId: nil
        )

        let songA = try repo.saveRemote(yt1)
        let songB = try repo.saveRemote(yt2)
        let songC = try repo.saveRemote(yt3)

        let now = Date(timeIntervalSince1970: 1_797_150_000)

        // Old listening (outside 7 days, inside 30 days)
        try repo.recordListening(songId: songC.id, day: "2026-11-20", deltaMs: 600_000, counted: true, at: now)
        try repo.recordListening(songId: songC.id, day: "2026-11-21", deltaMs: 600_000, counted: true, at: now)
        try repo.recordListening(songId: songC.id, day: "2026-11-22", deltaMs: 600_000, counted: true, at: now)

        // Recent listening (inside 7 days: >= 2026-12-07)
        // songA: 2 plays, 240_000 ms
        try repo.recordListening(songId: songA.id, day: "2026-12-10", deltaMs: 120_000, counted: true, at: now)
        try repo.recordListening(songId: songA.id, day: "2026-12-11", deltaMs: 120_000, counted: true, at: now)

        // songB: 2 plays, 420_000 ms (tie on plays with songA -> must rank above songA due to more minutes)
        try repo.recordListening(songId: songB.id, day: "2026-12-12", deltaMs: 210_000, counted: true, at: now)
        try repo.recordListening(songId: songB.id, day: "2026-12-13", deltaMs: 210_000, counted: true, at: now)

        // 7-day cutoff: 2026-12-07
        let top7 = repo.mostPlayed(since: "2026-12-07", limit: 10)
        XCTAssertEqual(top7.map(\.song.id), [songB.id, songA.id])
        XCTAssertEqual(top7.map(\.plays), [2, 2])
        XCTAssertEqual(top7[0].listenedMs, 420_000)
        XCTAssertEqual(top7[1].listenedMs, 240_000)

        let totals7 = repo.listeningTotals(since: "2026-12-07")
        XCTAssertEqual(totals7.plays, 4)
        XCTAssertEqual(totals7.listenedMs, 660_000)
        XCTAssertEqual(totals7.minutes, 11)

        // All-time: songC has 3 plays, songB 2 (420s), songA 2 (240s)
        let topAll = repo.mostPlayed(since: nil, limit: 10)
        XCTAssertEqual(topAll.map(\.song.id), [songC.id, songB.id, songA.id])
        XCTAssertEqual(topAll.map(\.plays), [3, 2, 2])

        let topLimited = repo.mostPlayed(since: nil, limit: 2)
        XCTAssertEqual(topLimited.map(\.song.id), [songC.id, songB.id])

        let totalsAll = repo.listeningTotals(since: nil)
        XCTAssertEqual(totalsAll.plays, 7)
        XCTAssertEqual(totalsAll.listenedMs, 2_460_000)
        XCTAssertEqual(totalsAll.minutes, 41)

        // Top artists all-time: Junior H (2+2=4 plays) > Tame Impala (3 plays)
        let artists = repo.topArtists(since: nil, limit: 5)
        XCTAssertEqual(artists.map(\.name), ["Junior H", "Tame Impala"])
        XCTAssertEqual(artists.map(\.plays), [4, 3])
        XCTAssertEqual(artists.first?.artistId, "UC_junior")

        // Empty future period
        XCTAssertTrue(repo.mostPlayed(since: "2027-01-01", limit: 10).isEmpty)
        XCTAssertEqual(repo.listeningTotals(since: "2027-01-01"), .zero)
        XCTAssertTrue(repo.topArtists(since: "2027-01-01", limit: 5).isEmpty)

        // Listening stats map for library sorting
        let stats = repo.listeningStatsBySong()
        XCTAssertEqual(stats[songA.id], SongListeningStats(plays: 2, listenedMs: 240_000))
        XCTAssertEqual(stats[songB.id], SongListeningStats(plays: 2, listenedMs: 420_000))
        XCTAssertEqual(stats[songC.id], SongListeningStats(plays: 3, listenedMs: 1_800_000))
    }

    @MainActor
    func testSetPlaylistKeepDownloadedPersistsWithoutOutboxOp() throws {
        let repo = try makeRepository()
        let playlist = try repo.createPlaylist(name: "GYM")
        let opsBefore = try repo.pendingOperations().count

        XCTAssertFalse(playlist.keepDownloaded)

        try repo.setPlaylistKeepDownloaded(id: playlist.id, keepDownloaded: true)
        XCTAssertEqual(repo.playlists.first(where: { $0.id == playlist.id })?.keepDownloaded, true)
        XCTAssertEqual(try repo.pendingOperations().count, opsBefore)

        try repo.setPlaylistKeepDownloaded(id: playlist.id, keepDownloaded: false)
        XCTAssertEqual(repo.playlists.first(where: { $0.id == playlist.id })?.keepDownloaded, false)
    }

    func testListeningDayIndexMigrationCreatesIdempotentIndex() throws {
        let db = try LibraryDatabase.inMemory()
        let indexName: String? = try db.writer.read { db in
            try String.fetchOne(
                db,
                sql: "SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'listening' AND name = 'idx_listening_day'"
            )
        }
        XCTAssertEqual(indexName, "idx_listening_day")
    }

    @MainActor
    func testRapidPausesCommitInOrderWithoutInvalidatingTheEntireLibrary() async throws {
        let repo = try makeRepository()
        let revision = repo.listeningRevision
        let saved = expectation(description: "Both session updates committed")
        saved.expectedFulfillmentCount = 2
        let sessions = repo.sessionChanges.sink { saved.fulfill() }
        let invalidations = repo.objectWillChange.sink { _ in XCTFail("Unrelated library UI refreshed") }
        defer { sessions.cancel(); invalidations.cancel() }
        let day = "2026-12-20"
        var entry = ListeningSessionRecord(id: "session", deviceId: "", sequence: 1, trackKey: "track",
                                           entryJson: "{}", startedAt: 1000, updatedAt: 2000, listenedMs: 1000)
        repo.enqueueListening(songId: "track", deltas: [day: 1000], countedDay: nil, at: Date(), session: entry)
        entry.sequence = 2
        entry.listenedMs = 1500
        entry.updatedAt = 2500
        repo.enqueueListening(songId: "track", deltas: [day: 500], countedDay: day, at: Date(), session: entry)
        await fulfillment(of: [saved], timeout: 5)
        let (rows, records) = try await repo.database.writer.read { db in
            (try ListeningRecord.fetchAll(db), try ListeningSessionRecord.fetchAll(db))
        }
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.plays, 1)
        XCTAssertEqual(rows.first?.listenedMs, 1500)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.sequence, 2)
        XCTAssertEqual(records.first?.deviceId, repo.listeningDeviceId())
        XCTAssertGreaterThan(repo.listeningRevision, revision)
    }

    @MainActor
    func testMostPlayedSnapshotAndListeningRevisionBehavior() async throws {
        let repo = try makeRepository()
        let yt = YouTubeSong(
            videoId: "ddddddddddd",
            title: "Canción D",
            artists: ["Rosalía"],
            album: "Motomami",
            artwork: "https://example.com/d.jpg",
            duration: 180,
            artistRefs: [YouTubeArtistRef(id: "UC_rosalia", name: "Rosalía")],
            albumId: nil
        )
        let song = try repo.saveRemote(yt)
        let initialRevision = repo.listeningRevision

        // Saving a session without touching `listening` must not bump `listeningRevision`.
        let session = ListeningSessionRecord(
            id: "sess-1",
            deviceId: "dev-1",
            trackKey: song.id,
            entryJson: "{}",
            startedAt: 1_000,
            updatedAt: 2_000
        )
        try repo.upsertSession(session)
        XCTAssertEqual(repo.listeningRevision, initialRevision)

        // Recording actual listening bumps `listeningRevision`.
        try repo.recordListening(
            songId: song.id,
            day: "2026-12-13",
            deltaMs: 180_000,
            counted: true,
            at: Date(timeIntervalSince1970: 1_797_150_000)
        )
        XCTAssertEqual(repo.listeningRevision, initialRevision + 1)

        let snapshot = await repo.mostPlayedSnapshot(since: "2026-12-07", songLimit: 10, artistLimit: 5)
        XCTAssertEqual(snapshot.totals.plays, 1)
        XCTAssertEqual(snapshot.totals.minutes, 3)
        XCTAssertEqual(snapshot.songs.map(\.song.id), [song.id])
        XCTAssertEqual(snapshot.artists.map(\.name), ["Rosalía"])
        XCTAssertEqual(snapshot.artists.map(\.plays), [1])

        let asyncStats = await repo.fetchListeningStatsBySong()
        XCTAssertEqual(asyncStats[song.id], SongListeningStats(plays: 1, listenedMs: 180_000))
    }

    @MainActor
    func testKeepDownloadedAutoEnqueuesNewlyAddedYouTubeSongsOnly() throws {
        let repo = try makeRepository()
        let playlist = try repo.createPlaylist(name: "GYM")

        let yt1 = YouTubeSong(
            videoId: "eeeeeeeeeee",
            title: "Uno",
            artists: ["Artista"],
            album: nil,
            artwork: nil,
            duration: 180,
            artistRefs: nil,
            albumId: nil
        )
        let yt2 = YouTubeSong(
            videoId: "fffffffffff",
            title: "Dos",
            artists: ["Artista"],
            album: nil,
            artwork: nil,
            duration: 180,
            artistRefs: nil,
            albumId: nil
        )
        let ytAlreadyDownloaded = YouTubeSong(
            videoId: "ggggggggggg",
            title: "Tres",
            artists: ["Artista"],
            album: nil,
            artwork: nil,
            duration: 180,
            artistRefs: nil,
            albumId: nil
        )

        var enqueuedIds: [String] = []
        repo.keepDownloadedEnqueuer = { ids in
            enqueuedIds.append(contentsOf: ids)
        }

        // Adding before keepDownloaded is enabled must not auto-enqueue.
        try repo.addToPlaylist(id: playlist.id, song: yt1)
        XCTAssertTrue(enqueuedIds.isEmpty)

        // Enable keepDownloaded: pendingKeepDownloadedSongIds reports yt1.
        try repo.setPlaylistKeepDownloaded(id: playlist.id, keepDownloaded: true)
        XCTAssertEqual(repo.pendingKeepDownloadedSongIds(playlistId: playlist.id), [SongRecord.youtubeId("eeeeeeeeeee")])
        // Toggling keepDownloaded itself does not fire the auto-enqueuer (UI handles >10 confirmation).
        XCTAssertTrue(enqueuedIds.isEmpty)

        // Mark ytAlreadyDownloaded as already ready before adding.
        let saved3 = try repo.saveRemote(ytAlreadyDownloaded)
        try repo.setDownload(DownloadRecord(id: saved3.id, state: DownloadState.ready.rawValue))

        // Adding a new YouTube song while keepDownloaded is active auto-enqueues it once.
        try repo.addToPlaylist(id: playlist.id, song: yt2)
        XCTAssertEqual(enqueuedIds, [SongRecord.youtubeId("fffffffffff")])

        // Adding an already-downloaded song does not auto-enqueue.
        try repo.addToPlaylist(id: playlist.id, songId: saved3.id)
        XCTAssertEqual(enqueuedIds, [SongRecord.youtubeId("fffffffffff")])
    }
}

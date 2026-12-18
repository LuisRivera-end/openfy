import GRDB
import XCTest
@testable import Openfy

final class RecapContractTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Session: Decodable {
            let track: String
            let startedAt: Date
            let qualifiedAt: Date?
            let days: [String: Int64]
        }
        let now: Date
        let periodId: String
        let tracks: [String: RecapMeta]
        let sessions: [Session]
        let threshold: [String: Int]
    }

    private func fixture() throws -> (Fixture, RecapSummary) {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "recap-contract", withExtension: "json", subdirectory: "fixtures"
        ))
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let fixture = try decoder.decode(Fixture.self, from: data)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var expected = try XCTUnwrap(object["expected"] as? [String: Any])
        expected["generatedAt"] = Int64((fixture.now.timeIntervalSince1970 * 1000).rounded())
        return (fixture, try decoder.decode(RecapSummary.self, from: JSONSerialization.data(withJSONObject: expected)))
    }

    func testCompleteSharedContract() throws {
        let (fixture, expected) = try fixture()
        XCTAssertEqual(fixture.threshold, ["activeDays": 3, "distinctTracks": 5, "listenedMs": 1_800_000])
        let sessions = fixture.sessions.map {
            RecapSession(key: $0.track, startedAt: $0.startedAt, qualifiedAt: $0.qualifiedAt, days: $0.days)
        }
        let metadata = fixture.tracks.mapValues { meta -> RecapMeta in
            var copy = meta
            copy.artwork = "/art/\(meta.title).jpg"
            return copy
        }
        let period = try XCTUnwrap(Recap.period(fixture.periodId))
        let summary = Recap.build(sessions, period: period, metadata: metadata, now: fixture.now)
        XCTAssertEqual(summary, expected)
        XCTAssertTrue(summary.totals.qualifies)
        XCTAssertEqual(Recap.availablePeriods(sessions, now: fixture.now), [
            .init(id: "2026", kind: "year", partial: true, listenedMs: 3_460_000, activeDays: 8),
            .init(id: "2026-11", kind: "month", partial: false, listenedMs: 3_260_000, activeDays: 7)
        ])
        let annual = RecapRepository.annual(sessions: sessions, metadata: metadata, now: fixture.now)
        XCTAssertEqual(annual.summary?.from, "2025-12-01")
        XCTAssertEqual(annual.summary?.to, "2026-11-30")
        XCTAssertEqual(annual.summary?.totals.listenedMs, 3_460_000)
    }

    func testRankingPeriodsAndFullStoryOrder() throws {
        let (_, summary) = try fixture()
        XCTAssertEqual(ListeningPeriod.allCases.map(\.rawValue), ["sevenDays", "thirtyDays", "thisYear", "all"])
        XCTAssertEqual(RecapStoryFormat.buildSlides(for: summary).map(\.kind), [
            .intro, .minutes, .topTrack, .topTracks, .topArtist, .topArtists, .topAlbum, .topAlbums,
            .topGenres, .hour, .weekday, .streak, .discoveries, .summary
        ])
    }

    func testArtistCoverIsPresentationOnly() throws {
        let (_, summary) = try fixture()
        let artist = try XCTUnwrap(summary.top.artists.first)
        let cover = try XCTUnwrap(summary.top.tracks.first { $0.key == artist.trackKey }?.artwork)
        XCTAssertNil(artist.artwork)
        XCTAssertEqual(RecapStoryFormat.displayedArtists(for: summary).first?.artwork, cover)
        XCTAssertNil(summary.top.artists.first?.artwork)
    }

    @MainActor
    func testUnreadableHistoryDoesNotBecomeEmptyProgress() async throws {
        let database = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: database, filesRoot: FileManager.default.temporaryDirectory)
        try await database.writer.write { db in try db.execute(sql: "DROP TABLE listening_sessions") }
        do {
            _ = try await RecapRepository.annual(library: library)
            XCTFail("An unreadable history should propagate its database error")
        } catch is DatabaseError {
            // Expected: a failed query must not be presented as zero listening time.
        }
    }

    func testPreviewRestoresOnlyItsOwnPause() {
        let pause = RecapMainPause(songID: "a", revision: 8)
        XCTAssertTrue(pause.canResume(songID: "a", revision: 8, status: .paused))
        XCTAssertFalse(pause.canResume(songID: "a", revision: 9, status: .paused))
        XCTAssertFalse(pause.canResume(songID: "b", revision: 8, status: .paused))
        XCTAssertFalse(pause.canResume(songID: "a", revision: 8, status: .playing))
        XCTAssertFalse(pause.canResume(songID: nil, revision: 8, status: .idle))
    }

    func testCalendarAndProgress() throws {
        XCTAssertNil(Recap.period("2026-13"))
        XCTAssertNil(Recap.period("2026-1"))
        XCTAssertEqual(Recap.period("2024-02")?.to, "2024-02-29")
        let period = try XCTUnwrap(Recap.period("2026"))
        let before = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-01T05:59:59Z"))
        XCTAssertFalse(period.available(on: before))
        XCTAssertTrue(period.available(on: before.addingTimeInterval(1)))
        let session = RecapSession(key: "a", startedAt: before, qualifiedAt: nil, days: ["2026-11-30": 90_000])
        let result = RecapRepository.annual(sessions: [session], metadata: [:], now: before)
        XCTAssertNil(result.summary)
        XCTAssertEqual(result.year, 2026)
        XCTAssertEqual(result.remainingMinutes, 29)
        XCTAssertEqual(result.remainingDays, 2)
        XCTAssertEqual(result.remainingTracks, 4)
    }

    func testRemoteReplayAndHistoricalResidualAreCountedOnlyOnce() throws {
        let database = try LibraryDatabase.inMemory()
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-02T16:00:00Z"))
        let timestamp = Int64(now.timeIntervalSince1970 * 1000)
        let song = SongRecord(id: "local-id", title: "Alba", artist: "Luz Norte", source: "local", hash: "abc")
        try database.writer.write { db in
            try song.insert(db)
            let session = ListeningSessionRecord(
                id: "remote", deviceId: "pc", trackKey: "portable:abc", entryJson: "{}",
                startedAt: timestamp, updatedAt: timestamp, listenedMs: 60_000,
                daysJson: #"{"2026-11-02":60000}"#, qualifiedAt: timestamp, remote: true
            )
            try session.save(db)
            try session.save(db)
            try ListeningRecord(id: "daily", songId: song.id, day: "2026-11-02", listenedMs: 90_000,
                                plays: 2, lastPlayedAt: timestamp).insert(db)
        }
        let history = try database.writer.read { db in try RecapRepository.readHistory(db) }
        let period = try XCTUnwrap(Recap.period("2026-11"))
        let result = Recap.build(history.sessions, period: period, metadata: history.metadata, now: now)
        XCTAssertEqual(result.totals.listenedMs, 90_000)
        XCTAssertEqual(result.totals.plays, 2)
        XCTAssertEqual(result.totals.distinctTracks, 1)
        XCTAssertEqual(result.top.tracks.first?.item?.id, song.id)
    }

    func testAlbumGroupingAndRankingBeforePagination() {
        let songs = (0..<55).map { index -> MostPlayedSong in
            let song = SongRecord(id: String(index), title: "Canción", artist: "Luz", album: "Mareas")
            return MostPlayedSong(song: song, plays: index, listenedMs: Int64(55 - index) * 60_000)
        }
        let snapshot = MostPlayedSnapshot(totals: .zero, songs: songs, artists: [])
        let minutes = LibraryQuery.recapRanking(snapshot, byMinutes: true)
        XCTAssertEqual(minutes.songs.count, 55)
        XCTAssertEqual(minutes.songs.first?.id, "0")
        XCTAssertEqual(minutes.albums.count, 1)
        XCTAssertEqual(minutes.albums.first?.plays, 1_485)
        XCTAssertEqual(LibraryQuery.recapRanking(snapshot, byMinutes: false).songs.first?.id, "54")
    }

    @MainActor
    func testShareCanvas() throws {
        let (_, summary) = try fixture()
        let image = RecapShare.image(for: summary)
        XCTAssertEqual(image.size, CGSize(width: 1080, height: 1350))
        XCTAssertNotNil(image.pngData())
    }
}

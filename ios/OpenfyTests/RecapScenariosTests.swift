import GRDB
import XCTest
@testable import Openfy

/// Edge cases pinned for every platform by recap-scenarios-contract.json and recap-bridge-contract.json,
/// plus the histories only the iPhone's own database can produce.
final class RecapScenariosTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Bounds: Decodable { let id, kind, from, to: String }
        struct Moment: Decodable {
            let at: Date
            let id: String
            let available, home: Bool
        }
        struct Session: Decodable {
            let track: String
            let startedAt: Date
            let qualifiedAt: Date?
            let days: [String: Int64]
        }
        struct Scenario: Decodable {
            let name, periodId: String
            let now: Date
            let sessions: [Session]
            let expected: Outline
        }
        let periods: [Bounds]
        let invalidPeriods: [String]
        let calendar: [Moment]
        let tracks: [String: RecapMeta]
        let scenarios: [Scenario]
    }

    private struct Outline: Decodable, Equatable {
        struct Album: Decodable, Equatable {
            let name: String
            let artwork, trackKey: String?
        }
        struct Discoveries: Decodable, Equatable {
            let newTracks, newArtists: Int
            let topNew: [String]
        }
        struct Highlight: Decodable, Equatable {
            let kind, track, from, to: String
            let plays, previousPlays: Int
            let firstListenMs: Int64?
        }
        let available, partial: Bool
        let from, to: String
        let dataFrom: String?
        let totals: RecapTotals
        let tracks, artistLabels, artists, genres: [String]
        let albums: [Album]
        let hours: [String: Int]
        let weekdays: [Int64]
        let favoriteHour, favoriteWeekday: Int?
        let longestStreak: RecapHabits.Streak?
        let biggestDay: RecapHabits.Day?
        let discoveries: Discoveries
        let highlight: Highlight?
        let slides: [String]

        init(_ summary: RecapSummary, available: Bool) {
            self.available = available
            partial = summary.partial
            from = summary.from
            to = summary.to
            dataFrom = summary.dataFrom
            totals = summary.totals
            tracks = summary.top.tracks.map(\.key)
            artistLabels = summary.top.tracks.map(\.artist)
            artists = summary.top.artists.map(\.name)
            genres = summary.top.genres.map(\.name)
            albums = summary.top.albums.map { Album(name: $0.name, artwork: $0.artwork, trackKey: $0.trackKey) }
            hours = Dictionary(uniqueKeysWithValues: summary.habits.hours.enumerated().filter { $0.element > 0 }.map { (String($0.offset), $0.element) })
            weekdays = summary.habits.weekdays
            favoriteHour = summary.habits.favoriteHour
            favoriteWeekday = summary.habits.favoriteWeekday
            longestStreak = summary.habits.longestStreak
            biggestDay = summary.habits.biggestDay
            discoveries = Discoveries(newTracks: summary.discoveries.newTracks, newArtists: summary.discoveries.newArtists,
                                      topNew: summary.discoveries.topNew.map(\.key))
            highlight = summary.highlight.map {
                Highlight(kind: $0.kind.rawValue, track: $0.track.key, from: $0.from, to: $0.to, plays: $0.plays,
                          previousPlays: $0.previousPlays, firstListenMs: $0.firstListenMs)
            }
            slides = RecapStoryFormat.buildSlides(for: summary).map(\.kind.rawValue)
        }
    }

    private func data(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json", subdirectory: "fixtures")))
    }

    private func fixture() throws -> Fixture {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Fixture.self, from: data("recap-scenarios-contract"))
    }

    func testPeriodBoundsAndOpeningTimes() throws {
        let fixture = try fixture()
        for row in fixture.periods {
            XCTAssertEqual(Recap.period(row.id), Recap.Period(id: row.id, kind: row.kind, from: row.from, to: row.to))
        }
        for id in fixture.invalidPeriods { XCTAssertNil(Recap.period(id), "«\(id)»") }
        for row in fixture.calendar {
            XCTAssertEqual(try XCTUnwrap(Recap.period(row.id)).available(on: row.at), row.available, "\(row)")
            XCTAssertEqual(Recap.isHomePeriodEligible(row.id, now: row.at), row.home, "\(row)")
        }
    }

    func testEveryScenarioMatchesTheOtherEngines() throws {
        let fixture = try fixture()
        for scenario in fixture.scenarios {
            let sessions = scenario.sessions.map {
                RecapSession(key: $0.track, startedAt: $0.startedAt, qualifiedAt: $0.qualifiedAt, days: $0.days)
            }
            let period = try XCTUnwrap(Recap.period(scenario.periodId))
            let summary = Recap.build(sessions.reversed(), period: period, metadata: fixture.tracks, now: scenario.now)
            let available = Recap.availablePeriods(sessions, now: scenario.now).contains { $0.id == scenario.periodId }
            XCTAssertEqual(Outline(summary, available: available), scenario.expected, scenario.name)
        }
    }

    func testMalformedPlayerMessagesAreIgnored() throws {
        struct Contract: Decodable {
            struct Invalid: Decodable { let name, message: String }
            let maxChunkBase64: Int
            let invalidPlayerToHost: [Invalid]
        }
        let contract = try JSONDecoder().decode(Contract.self, from: data("recap-bridge-contract"))
        for row in contract.invalidPlayerToHost {
            XCTAssertNil(RecapBridge.decodePlayerMessage(from: row.message), row.name)
        }
        // WebKit delivers dictionaries, numbers or null, whatever the page posts.
        for body: Any in [NSNull(), 7, ["ready"], ["protocol": 1], ["protocol": 1, "type": "ready", "date": Date()]] {
            XCTAssertNil(RecapBridge.decodePlayerMessage(from: body))
        }
        func chunk(_ length: Int) -> [String: Any] {
            ["protocol": 1, "type": "shareChunk", "requestId": "1-0", "filename": "a.gif", "offset": 0, "last": false,
             "base64": String(repeating: "A", count: length)]
        }
        XCTAssertNotNil(RecapBridge.decodePlayerMessage(from: chunk(contract.maxChunkBase64)))
        XCTAssertNil(RecapBridge.decodePlayerMessage(from: chunk(contract.maxChunkBase64 + 4)))
    }

    // MARK: - The iPhone's own history

    private let december = ISO8601DateFormatter().date(from: "2026-12-10T18:00:00Z")!

    private func session(_ id: String, _ track: String, _ day: String, ms: Int64 = 400_000, days: String? = nil, entry: String = "{}") -> ListeningSessionRecord {
        let at = Int64(ISO8601DateFormatter().date(from: "\(day)T18:00:00Z")!.timeIntervalSince1970 * 1000)
        return ListeningSessionRecord(id: id, deviceId: "pc", trackKey: track, entryJson: entry, startedAt: at, updatedAt: at,
                                      listenedMs: ms, daysJson: days ?? "{\"\(day)\":\(ms)}", qualifiedAt: at, remote: true)
    }

    @MainActor
    func testEmptyHistoryAsksForTheWholeThreshold() async throws {
        let library = LibraryRepository(database: try .inMemory(), filesRoot: FileManager.default.temporaryDirectory)
        let result = try await RecapRepository.annual(library: library, now: december)
        XCTAssertNil(result.summary)
        XCTAssertEqual([result.remainingMinutes, result.remainingDays, result.remainingTracks, result.year], [30, 3, 5, 2027])
    }

    @MainActor
    func testAnyUnreadableTableIsAnErrorAndNotAnEmptyHistory() async throws {
        for table in ["listening", "listening_sessions"] {
            let database = try LibraryDatabase.inMemory()
            let library = LibraryRepository(database: database, filesRoot: FileManager.default.temporaryDirectory)
            try await database.writer.write { db in try db.execute(sql: "DROP TABLE \(table)") }
            do {
                _ = try await RecapRepository.annual(library: library, now: december)
                XCTFail("\(table) is unreadable")
            } catch is DatabaseError {}
        }
    }

    /// Closing the screen drops the repository while the detached read is still running.
    @MainActor
    func testClosingTheScreenDuringTheReadKeepsTheDatabaseAlive() async throws {
        for _ in 0..<20 {
            var library: LibraryRepository? = LibraryRepository(database: try .inMemory(), filesRoot: FileManager.default.temporaryDirectory)
            let read = Task { [library] in try await RecapRepository.annual(library: library!, now: december) }
            library = nil
            let result = try await read.value
            XCTAssertNil(result.summary)
        }
    }

    func testCorruptSessionsDoNotHideTheRestOrLoseTheDailyTotals() throws {
        let database = try LibraryDatabase.inMemory()
        let song = SongRecord(id: "youtube:aaaaaaaaaaa", title: "Alba", artist: "Luz")
        try database.writer.write { db in
            try song.insert(db)
            try session("broken", song.id, "2026-12-02", days: "not json", entry: "not json").insert(db)
            try session("good", song.id, "2026-12-03").insert(db)
            try ListeningRecord(id: "daily", songId: song.id, day: "2026-12-02", listenedMs: 400_000, plays: 1,
                                lastPlayedAt: Int64(december.timeIntervalSince1970 * 1000)).insert(db)
        }
        let history = try database.writer.read { try RecapRepository.readHistory($0) }
        let summary = Recap.build(history.sessions, period: try XCTUnwrap(Recap.period("2026")), metadata: history.metadata, now: december)
        XCTAssertEqual(summary.totals.listenedMs, 800_000)
        XCTAssertEqual(summary.totals.plays, 2)
        XCTAssertEqual(summary.totals.activeDays, 2)
        XCTAssertEqual(summary.top.tracks.map(\.title), ["Alba"])
    }

    /// Years of listening synced from the PC, delivered twice.
    @MainActor
    func testLargeSyncedHistoryIsCountedOnce() async throws {
        let database = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: database, filesRoot: FileManager.default.temporaryDirectory)
        let rows = (0..<5000).map { index in
            session("s\(index)", "youtube:\(String(format: "%011d", index % 500))", String(format: "2026-%02d-%02d", index % 11 + 1, index % 28 + 1), ms: 60_000)
        }
        try await database.writer.write { db in
            for index in 0..<500 {
                try SongRecord(id: "youtube:\(String(format: "%011d", index))", title: "Canción \(index)", artist: "Artista \(index % 40)").insert(db)
            }
            for _ in 0..<2 { for row in rows { try row.save(db) } }
        }
        let summary = try await RecapRepository.annual(library: library, now: december).summary
        XCTAssertEqual(summary?.totals, RecapTotals(listenedMs: 300_000_000, plays: 5000, distinctTracks: 500, distinctArtists: 40, activeDays: 308))
        XCTAssertEqual(summary?.top.tracks.count, 5)
    }
}

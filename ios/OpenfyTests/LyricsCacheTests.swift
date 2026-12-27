import XCTest
@testable import Openfy

final class LyricsCacheTests: XCTestCase {
    func testMigrationV2CreatesLyricsTable() async throws {
        let database = try LibraryDatabase.inMemory()
        let exists = try await SQLiteLyricsCache.lyricsTableExists(in: database)
        XCTAssertTrue(exists)

        let columns = try await SQLiteLyricsCache.lyricsTableColumns(in: database)
        XCTAssertEqual(
            Set(columns),
            Set(["id", "status", "plainText", "lines", "source", "fetchedAt", "expiresAt", "format"])
        )
    }

    func testRoundTripSyncedLyricsWithWords() async throws {
        let database = try LibraryDatabase.inMemory()
        let cache = SQLiteLyricsCache(database: database)
        let songId = "youtube:SyncedWords1"

        let words: [LyricsWord] = [
            LyricsWord(time: 12.10, text: "Hola ", end: 12.60),
            LyricsWord(time: 12.65, text: "mundo", end: 13.40),
        ]
        let expected = LyricsResult(
            status: .synced,
            source: .lrclib,
            plainText: "Hola mundo\nSegundo verso",
            lines: [
                LyricsLine(time: 12.10, text: "Hola mundo", words: words, end: 13.40),
                LyricsLine(time: 15.00, text: "Segundo verso"),
            ],
            fetchedAt: 1_700_000_000_000,
            expiresAt: 1_702_592_000_000,
            format: LyricsResult.format
        )

        await cache.save(songId, expected)
        let loaded = await cache.load(songId)

        XCTAssertEqual(loaded, expected)
        XCTAssertEqual(loaded?.lines.count, 2)
        XCTAssertEqual(loaded?.lines[0].words, words)
        XCTAssertEqual(loaded?.lines[0].end, 13.40)
        XCTAssertTrue(loaded?.lines[1].words.isEmpty == true)
    }

    func testMissingReturnsNilAndSaveOverwritesExistingEntry() async throws {
        let database = try LibraryDatabase.inMemory()
        let cache = SQLiteLyricsCache(database: database)
        let songId = "youtube:Overwrite01"

        let missing = await cache.load(songId)
        XCTAssertNil(missing)

        let notFound = LyricsResult(
            status: .notFound,
            source: .none,
            plainText: "",
            lines: [],
            fetchedAt: 1_000,
            expiresAt: 87_400_000,
            format: LyricsResult.format
        )
        await cache.save(songId, notFound)
        let firstLoad = await cache.load(songId)
        XCTAssertEqual(firstLoad, notFound)

        let plain = LyricsResult(
            status: .plain,
            source: .youtube,
            plainText: "Verso único de YouTube Music",
            lines: [],
            fetchedAt: 2_000,
            expiresAt: 2_592_002_000,
            format: LyricsResult.format
        )
        await cache.save(songId, plain)
        let secondLoad = await cache.load(songId)
        XCTAssertEqual(secondLoad, plain)
    }
}

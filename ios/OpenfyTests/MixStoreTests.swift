import GRDB
import XCTest
@testable import Openfy

final class MixStoreTests: XCTestCase {
    private func insertSampleSong(in database: LibraryDatabase, id: String = "youtube:MixStore001") async throws -> SongRecord {
        let song = SongRecord(
            id: id,
            title: "Noche de Neón",
            artist: "Artista Prueba",
            album: "Álbum Uno",
            duration: 210_000,
            artwork: "https://i.ytimg.com/vi/MixStore001/hqdefault.jpg",
            source: "youtube",
            path: nil,
            hash: nil,
            metadata: "{\"videoId\":\"MixStore001\",\"title\":\"Noche de Neón\"}",
            favorite: true,
            saved: true,
            offlineReady: false,
            artistId: "UC123",
            albumId: "MPRE123",
            addedAt: 1_700_000_000_000
        )
        try await database.writer.write { db in
            try song.insert(db)
        }
        return song
    }

    func testSaveAndLoadRoundTripWithoutTouchingOtherSongColumns() async throws {
        let database = try LibraryDatabase.inMemory()
        let originalSong = try await insertSampleSong(in: database)
        let store = MixStore(database: database)

        let initial = try await store.load(songId: originalSong.id)
        XCTAssertEqual(initial?.state, .notScanned)
        XCTAssertNil(initial?.analysis)

        let expected = MixAnalysisResult(
            bpm: 124.5,
            beatOffsetMs: 320,
            camelot: "8A",
            bpmConfidence: 0.962,
            keyConfidence: 0.885,
            introEndMs: 2_500,
            outroStartMs: 198_000,
            introPeakMs: 14_000,
            outroFadeStartMs: 186_000,
            mixAnalyzedAt: 1_700_000_123_456,
            introBpm: 124.51, introDownbeatMs: 1_290, introGridConfidence: 0.7,
            outroBpm: 124.49, outroDownbeatMs: 188_400, outroGridConfidence: 0.6,
            audibleEndMs: 197_000
        )

        let updated = try await store.save(songId: originalSong.id, videoId: "MixStore001", analysis: expected)
        XCTAssertTrue(updated)

        let freshStore = MixStore(database: database)
        let loaded = try await freshStore.load(songId: originalSong.id)
        XCTAssertEqual(loaded?.state, .scanned)
        XCTAssertEqual(loaded?.analysis, expected)

        // Verify SongRecord columns were not altered by MixStore.save.
        let reloadedSong: SongRecord? = try await database.writer.read { db in
            try SongRecord.fetchOne(db, sql: "SELECT * FROM songs WHERE id = ?", arguments: [originalSong.id])
        }
        XCTAssertEqual(reloadedSong, originalSong)

        // Verify updating SongRecord via GRDB save does not clobber v4-mix columns.
        if var edited = reloadedSong {
            edited.favorite = false
            try await database.writer.write { db in
                try edited.update(db)
            }
        }
        let afterSongUpdate = try await freshStore.load(songId: originalSong.id)
        XCTAssertEqual(afterSongUpdate?.state, .scanned)
        XCTAssertEqual(afterSongUpdate?.analysis, expected)
    }

    func testLegacyAnalysisRemainsAvailableUntilSuccessfulRefresh() async throws {
        let db = try LibraryDatabase.inMemory()
        let song = try await insertSampleSong(in: db)
        try await db.writer.write { connection in
            try connection.execute(sql: """
                UPDATE songs SET mixScanned = 1, bpm = 120, beatOffsetMs = 123, camelot = '8A',
                    mixAnalyzerVersion = 2, bpmConfidence = 0.1, keyConfidence = 0.2
                """)
        }
        let store = MixStore(database: db)
        let row = try await store.load(songId: song.id)
        XCTAssertEqual(row?.state, .scanned)
        XCTAssertEqual(row?.needsReanalysis, true)
        let legacy = try XCTUnwrap(row?.analysis)
        XCTAssertEqual(legacy.beatOffsetMs, 123)
        XCTAssertNil(legacy.bpmConfidence)
        XCTAssertNil(legacy.keyConfidence)
        XCTAssertTrue(store.needsAnalysis(songId: song.id))
        _ = try await store.markFailed(songId: song.id)

        let fresh = MixStore(database: db)
        let batch = await fresh.loadAnalyses(songIds: [song.id])
        XCTAssertEqual(batch[song.id], legacy)
        XCTAssertTrue(fresh.needsAnalysis(songId: "", videoId: "MixStore001"))
        let updated = MixAnalysisResult(bpm: 122, beatOffsetMs: 99, camelot: "8A",
                                        bpmConfidence: 0.95, keyConfidence: 0.9, mixAnalyzedAt: 100)
        try await fresh.save(songId: song.id, analysis: updated)
        XCTAssertFalse(fresh.needsAnalysis(songId: song.id))
        XCTAssertFalse(fresh.needsAnalysis(songId: "", videoId: "MixStore001"))
        let saved = try await MixStore(database: db).load(songId: song.id)
        XCTAssertEqual(saved?.analysis, updated)
        XCTAssertEqual(saved?.needsReanalysis, false)
    }

    func testMigrationToleratesPartiallyAndFullyUpgradedDatabases() throws {
        for count in [1, 3] {
            let queue = try DatabaseQueue()
            let migrator = LibraryDatabase.migrator
            try migrator.migrate(queue, upTo: "v5-listening-index")
            let columns = ["mixAnalyzerVersion INTEGER", "bpmConfidence REAL", "keyConfidence REAL"]
            try queue.write { db in
                for column in columns.prefix(count) {
                    try db.execute(sql: "ALTER TABLE songs ADD COLUMN " + column)
                }
            }
            try migrator.migrate(queue)
            try queue.read { db in
                let names = Set(try db.columns(in: "songs").map(\.name))
                XCTAssertTrue(Set(["mixAnalyzerVersion", "bpmConfidence", "keyConfidence"]).isSubset(of: names))
            }
        }
    }

    func testGridMigrationKeepsTheOldAnalysisAndAsksForANewOne() throws {
        let queue = try DatabaseQueue()
        try LibraryDatabase.migrator.migrate(queue, upTo: "v7-saved-albums")
        try queue.write { db in
            try SongRecord(id: "youtube:aaaaaaaaaaa", title: "Uno").save(db)
            try db.execute(sql: "UPDATE songs SET mixScanned = 1, bpm = 120, beatOffsetMs = 1, camelot = '8A', mixAnalyzerVersion = 3")
        }
        try LibraryDatabase.migrator.migrate(queue)
        let row = try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT bpm, mixScanned, outroGridConfidence, audibleEndMs FROM songs")
        }
        let song = try XCTUnwrap(row)
        XCTAssertEqual(song["bpm"] as Double?, 120)
        XCTAssertEqual(song["mixScanned"] as Int?, 1)
        XCTAssertNil(song["outroGridConfidence"] as Double?)
        XCTAssertNil(song["audibleEndMs"] as Int?)
        XCTAssertNotEqual(MixStore.analyzerVersion, 3)
        XCTAssertNotEqual(MixStore.analyzerVersion, 4, "those scans lost the ending of downloaded songs")
        XCTAssertNotEqual(MixStore.analyzerVersion, 5, "those scans took a dip that comes back for the final fade")
    }

    func testMigrationAddsColumnsBeforeFirstStoreAccessAndHandlesUnversionedRows() async throws {
        let db = try LibraryDatabase.inMemory()
        let song = try await insertSampleSong(in: db)
        try await db.writer.write { connection in
            try connection.execute(sql: """
                UPDATE songs SET mixScanned = 1, bpm = 120, beatOffsetMs = 0, camelot = '8A',
                    mixAnalyzerVersion = NULL, bpmConfidence = 0, keyConfidence = 0
                """)
        }
        let record = try await MixStore(database: db).load(songId: song.id)
        XCTAssertEqual(record?.analysis?.bpm, 120)
        XCTAssertNil(record?.analysis?.bpmConfidence)
        XCTAssertNil(record?.analysis?.keyConfidence)
        XCTAssertEqual(record?.needsReanalysis, true)
    }

    func testMarkFailedSetsMixScannedToTwoWithoutAlteringOtherColumns() async throws {
        let database = try LibraryDatabase.inMemory()
        let originalSong = try await insertSampleSong(in: database, id: "local:silent01")
        let store = MixStore(database: database)

        let updated = try await store.markFailed(songId: originalSong.id)
        XCTAssertTrue(updated)

        let freshStore = MixStore(database: database)
        let loaded = try await freshStore.load(songId: originalSong.id)
        XCTAssertEqual(loaded?.state, .failed)
        XCTAssertNil(loaded?.analysis)

        let reloadedSong: SongRecord? = try await database.writer.read { db in
            try SongRecord.fetchOne(db, sql: "SELECT * FROM songs WHERE id = ?", arguments: [originalSong.id])
        }
        XCTAssertEqual(reloadedSong, originalSong)
    }

    func testStreamingTrackNotInLibraryStaysCachedInMemoryByVideoId() async throws {
        let database = try LibraryDatabase.inMemory()
        let store = MixStore(database: database)
        let analysis = MixAnalysisResult(
            bpm: 118.0,
            beatOffsetMs: 140,
            camelot: "5B",
            introEndMs: 1_200,
            outroStartMs: 180_000,
            introPeakMs: 10_000,
            outroFadeStartMs: 170_000,
            mixAnalyzedAt: 1_700_000_555_000
        )

        let dbUpdated = try await store.save(
            songId: "youtube:NotInLib001",
            videoId: "NotInLib001",
            analysis: analysis
        )
        XCTAssertFalse(dbUpdated)
        XCTAssertEqual(store.cachedAnalysis(songId: "youtube:NotInLib001"), analysis)
        XCTAssertEqual(store.cachedAnalysis(songId: "", videoId: "NotInLib001"), analysis)

        let loaded = await store.loadAnalysis(songId: "youtube:NotInLib001", videoId: "NotInLib001")
        XCTAssertEqual(loaded, analysis)
    }

    func testBatchLoadAnalysesReturnsOnlyScannedRows() async throws {
        let database = try LibraryDatabase.inMemory()
        _ = try await insertSampleSong(in: database, id: "youtube:BatchTrack1")
        _ = try await insertSampleSong(in: database, id: "youtube:BatchTrack2")
        _ = try await insertSampleSong(in: database, id: "youtube:BatchTrack3")

        let writerStore = MixStore(database: database)
        let analysis1 = MixAnalysisResult(bpm: 120.0, beatOffsetMs: 0, camelot: "8A", mixAnalyzedAt: 100)
        _ = try await writerStore.save(songId: "youtube:BatchTrack1", analysis: analysis1)
        _ = try await writerStore.markFailed(songId: "youtube:BatchTrack2")

        let readerStore = MixStore(database: database)
        let batch = await readerStore.loadAnalyses(songIds: [
            "youtube:BatchTrack1",
            "youtube:BatchTrack2",
            "youtube:BatchTrack3",
        ])

        XCTAssertEqual(batch.count, 1)
        XCTAssertEqual(batch["youtube:BatchTrack1"], analysis1)
        XCTAssertNil(batch["youtube:BatchTrack2"])
        XCTAssertNil(batch["youtube:BatchTrack3"])
    }
}

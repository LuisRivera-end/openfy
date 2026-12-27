package app.openfy.android

import androidx.room.testing.MigrationTestHelper
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.data.LibraryDatabase
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class DatabaseMigrationTest {
    @get:Rule
    val helper = MigrationTestHelper(
        InstrumentationRegistry.getInstrumentation(),
        LibraryDatabase::class.java
    )

    @Test
    fun migrate2To3PreservesExistingLyricsAndAssignsFormat2() {
        val dbName = "migration-2-to-3-test"
        helper.createDatabase(dbName, 2).apply {
            execSQL(
                """
                INSERT INTO lyrics (id, status, plainText, lines, source, fetchedAt, expiresAt)
                VALUES ('youtube:legacyTrack1', 'synced', 'Linea previa', '[{"time":1.0,"text":"Linea previa"}]', 'lrclib', 1000, 2000)
                """.trimIndent()
            )
            execSQL(
                """
                INSERT INTO songs (id, title, artist, album, duration, source, metadata, favorite, addedAt, offlineReady, saved)
                VALUES ('youtube:legacyTrack1', 'Cancion', 'Artista', 'Album', 180000, 'youtube', '{}', 0, 1000, 1, 1)
                """.trimIndent()
            )
            close()
        }

        val migrated = helper.runMigrationsAndValidate(dbName, 3, true, LibraryDatabase.MIGRATION_2_3)
        migrated.query("SELECT id, status, plainText, lines, source, fetchedAt, expiresAt, format FROM lyrics WHERE id = 'youtube:legacyTrack1'").use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals("synced", cursor.getString(1))
            assertEquals("Linea previa", cursor.getString(2))
            assertEquals("[{\"time\":1.0,\"text\":\"Linea previa\"}]", cursor.getString(3))
            assertEquals("lrclib", cursor.getString(4))
            assertEquals(1000L, cursor.getLong(5))
            assertEquals(2000L, cursor.getLong(6))
            assertEquals(2, cursor.getInt(7))
        }
        migrated.close()
    }

    @Test
    fun migrate3To4AddsLoudnessColumnsAndKeepsSongs() {
        val dbName = "migration-3-to-4-test"
        helper.createDatabase(dbName, 3).apply {
            execSQL(
                """
                INSERT INTO songs (id, title, artist, album, duration, source, metadata, favorite, addedAt, offlineReady, saved)
                VALUES ('youtube:legacyTrack2', 'Cancion', 'Artista', 'Album', 180000, 'youtube', '{}', 0, 1000, 1, 1)
                """.trimIndent()
            )
            close()
        }

        val migrated = helper.runMigrationsAndValidate(dbName, 4, true, LibraryDatabase.MIGRATION_3_4)
        migrated.query("SELECT title, loudnessLufs, truePeakDb, loudnessScanned FROM songs WHERE id = 'youtube:legacyTrack2'").use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals("Cancion", cursor.getString(0))
            assertTrue(cursor.isNull(1))
            assertTrue(cursor.isNull(2))
            assertEquals(0, cursor.getInt(3))
        }
        migrated.close()
    }

    @Test
    fun migrate4To5AddsMixAnalysisColumnsAndKeepsSongs() {
        val dbName = "migration-4-to-5-test"
        helper.createDatabase(dbName, 4).apply {
            execSQL(
                """
                INSERT INTO songs (id, title, artist, album, duration, source, metadata, favorite, addedAt, offlineReady, saved, loudnessLufs, truePeakDb, loudnessScanned)
                VALUES ('local:legacyTrack3', 'Pista', 'Artista', 'Album', 210000, 'local', '{}', 1, 2000, 1, 1, -14.2, -0.5, 1)
                """.trimIndent()
            )
            close()
        }

        val migrated = helper.runMigrationsAndValidate(dbName, 5, true, LibraryDatabase.MIGRATION_4_5)
        migrated.query(
            "SELECT title, loudnessLufs, bpm, beatOffsetMs, camelot, introEndMs, outroStartMs, introPeakMs, outroFadeStartMs, mixAnalyzedAt, mixScanned FROM songs WHERE id = 'local:legacyTrack3'"
        ).use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals("Pista", cursor.getString(0))
            assertEquals(-14.2, cursor.getDouble(1), 1e-9)
            for (col in 2..9) assertTrue("Expected column $col to be NULL", cursor.isNull(col))
            assertEquals(0, cursor.getInt(10))
        }
        migrated.close()
    }

    @Test
    fun migrate5To6CreatesListeningSessionsTableAndPreservesListeningRows() {
        val dbName = "migration-5-to-6-test"
        helper.createDatabase(dbName, 5).apply {
            execSQL(
                """
                INSERT INTO listening (id, songId, day, listenedMs, plays, lastPlayedAt)
                VALUES ('2026-12-07:youtube:abc12345678', 'youtube:abc12345678', '2026-12-07', 180000, 1, 1765100000000)
                """.trimIndent()
            )
            close()
        }

        val migrated = helper.runMigrationsAndValidate(dbName, 6, true, LibraryDatabase.MIGRATION_5_6)
        migrated.query("SELECT songId, day, listenedMs, plays, lastPlayedAt FROM listening WHERE id = '2026-12-07:youtube:abc12345678'").use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals("youtube:abc12345678", cursor.getString(0))
            assertEquals("2026-12-07", cursor.getString(1))
            assertEquals(180000L, cursor.getLong(2))
            assertEquals(1, cursor.getInt(3))
            assertEquals(1765100000000L, cursor.getLong(4))
        }
        migrated.execSQL(
            """
            INSERT INTO listening_sessions (
                id, deviceId, sequence, trackKey, entryJson, startedAt, updatedAt,
                durationMs, listenedMs, daysJson, qualifiedAt, contextJson, synthetic, remote, syncedSequence
            ) VALUES (
                '11111111-1111-4111-8111-111111111111',
                '22222222-2222-4222-8222-222222222222',
                1,
                'youtube:abc12345678',
                '{"source":"youtube","song":{"videoId":"abc12345678","title":"Tema","artists":["Artista"],"album":null,"artwork":null,"duration":200}}',
                1765100000000,
                1765100180000,
                200000,
                180000,
                '{"2026-12-07":180000}',
                1765100180000,
                NULL,
                0,
                0,
                0
            )
            """.trimIndent()
        )
        migrated.query("SELECT trackKey, sequence, synthetic, remote, syncedSequence FROM listening_sessions WHERE id = '11111111-1111-4111-8111-111111111111'").use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals("youtube:abc12345678", cursor.getString(0))
            assertEquals(1, cursor.getInt(1))
            assertEquals(0, cursor.getInt(2))
            assertEquals(0, cursor.getInt(3))
            assertEquals(0, cursor.getInt(4))
        }
        migrated.close()
    }

    @Test
    fun migrate6To7AddsConfidenceTrackDiscAndRequeuesLocalMixScan() {
        val dbName = "migration-6-to-7-test"
        helper.createDatabase(dbName, 6).apply {
            execSQL(
                """
                INSERT INTO songs (id, title, artist, album, duration, source, metadata, favorite, addedAt, offlineReady, saved, bpm, beatOffsetMs, camelot, mixAnalyzedAt, mixScanned)
                VALUES ('local:legacyMix', 'Pista local', 'Artista', 'Album', 200000, 'local', '{}', 0, 3000, 1, 1, 124.0, 50, '8A', 3000, 1)
                """.trimIndent()
            )
            execSQL(
                """
                INSERT INTO songs (id, title, artist, album, duration, source, metadata, favorite, addedAt, offlineReady, saved, bpm, beatOffsetMs, camelot, mixAnalyzedAt, mixScanned)
                VALUES ('youtube:remoteMix01', 'Pista remota', 'Artista', 'Album', 200000, 'youtube', '{}', 0, 3000, 0, 1, 128.0, 10, '9A', 3000, 1)
                """.trimIndent()
            )
            close()
        }

        val migrated = helper.runMigrationsAndValidate(dbName, 7, true, LibraryDatabase.MIGRATION_6_7)
        migrated.query(
            "SELECT bpmConfidence, keyConfidence, trackNumber, disc, mixScanned FROM songs WHERE id = 'local:legacyMix'"
        ).use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertTrue(cursor.isNull(0))
            assertTrue(cursor.isNull(1))
            assertTrue(cursor.isNull(2))
            assertTrue(cursor.isNull(3))
            assertEquals(0, cursor.getInt(4))
        }
        migrated.query(
            "SELECT bpmConfidence, keyConfidence, trackNumber, disc, mixScanned FROM songs WHERE id = 'youtube:remoteMix01'"
        ).use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertTrue(cursor.isNull(0))
            assertTrue(cursor.isNull(1))
            assertTrue(cursor.isNull(2))
            assertTrue(cursor.isNull(3))
            assertEquals(1, cursor.getInt(4))
        }
        migrated.close()
    }

    @Test
    fun migrate8To9AddsBeatGridsAndRequeuesLocalMixScan() {
        val dbName = "migration-8-to-9-test"
        helper.createDatabase(dbName, 8).apply {
            for ((id, source) in listOf("local:old" to "local", "youtube:remoteMix01" to "youtube")) {
                execSQL(
                    "INSERT INTO songs (id, title, artist, album, duration, source, metadata, favorite, addedAt, offlineReady, saved, bpm, beatOffsetMs, camelot, mixAnalyzedAt, mixScanned) " +
                        "VALUES ('$id', 'Pista', 'Artista', 'Album', 200000, '$source', '{}', 0, 3000, 1, 1, 124.0, 50, '8A', 3000, 1)"
                )
            }
            close()
        }
        val migrated = helper.runMigrationsAndValidate(dbName, 9, true, LibraryDatabase.MIGRATION_8_9)
        migrated.query("SELECT bpm, outroGridConfidence, audibleEndMs, mixScanned FROM songs ORDER BY id").use { cursor ->
            for (scanned in listOf(0, 1)) {
                assertTrue(cursor.moveToNext())
                assertEquals(124.0, cursor.getDouble(0), 0.0)
                assertTrue(cursor.isNull(1))
                assertTrue(cursor.isNull(2))
                assertEquals(scanned, cursor.getInt(3))
            }
        }
        migrated.close()
    }

    @Test
    fun migrate7To8AddsSavedAlbumsAndKeepsTheLibrary() {
        val dbName = "migration-7-to-8-test"
        helper.createDatabase(dbName, 7).apply {
            execSQL("INSERT INTO playlists (id, name, entries, revision, syncRevision, keepDownloaded, localOnly) VALUES ('list', 'Lista', '[]', 1, 1, 0, 0)")
            close()
        }
        val migrated = helper.runMigrationsAndValidate(dbName, 8, true, LibraryDatabase.MIGRATION_7_8)
        migrated.query("SELECT (SELECT COUNT(*) FROM playlists), (SELECT COUNT(*) FROM saved_albums)").use { cursor ->
            assertTrue(cursor.moveToFirst())
            assertEquals(1, cursor.getInt(0))
            assertEquals(0, cursor.getInt(1))
        }
        migrated.close()
    }
}

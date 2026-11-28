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
}

package app.openfy.android

import androidx.room.Room
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.data.*
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Saved albums against a real, in-memory Room database. */
class SavedAlbumsTest {
    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OpenfyApplication
    private val open = mutableListOf<LibraryDatabase>()
    private fun repository() = LibraryRepository(app, Room.inMemoryDatabaseBuilder(app, LibraryDatabase::class.java).build().also(open::add), app.provider)
    @After fun close() = open.forEach { it.close() }

    private fun song(id: String) = buildJsonObject {
        put("videoId", id); put("title", id); put("artists", buildJsonArray { add("Artista") })
        put("album", null as String?); put("artwork", null as String?); put("duration", 120)
    }
    private val artists = buildJsonArray { add(buildJsonObject { put("id", "UCa"); put("name", "Artista") }) }
    private suspend fun LibraryRepository.save(id: String, now: Long) =
        saveAlbum(id, "Disco", artists, "https://cover", 2024, listOf(song("aaaaaaaaaaa"), song("bbbbbbbbbbb")), now = now)

    @Test fun savingAddsNoLooseSongsAndRemovingLeavesATombstone(): Unit = runBlocking {
        val library = repository()
        library.save("MPREb_a", 100)
        library.save("MPREb_a", 50)
        assertEquals(listOf(100L to 101L), library.dao.savedAlbums().map { it.savedAt to it.updatedAt })
        assertTrue(library.dao.songs().isEmpty())

        val copy = repository()
        copy.importLibrary(library.exportLibrary())
        copy.importLibrary(library.exportLibrary())
        assertEquals(listOf(100L), copy.dao.savedAlbums().map { it.savedAt })

        library.removeSavedAlbum("MPREb_a", 60)
        assertTrue(library.dao.savedAlbums().isEmpty())
        val wire = SavedAlbums.toWire(library.dao.pendingSavedAlbums(10).single())
        assertEquals("true" to "102", wire["deleted"].toString() to wire["updatedAt"].toString())
    }

    @Test fun exchangeClearsAcceptedChangesAndAppliesOnlyNewerOnes(): Unit = runBlocking {
        val library = repository()
        library.save("MPREb_a", 100)
        val mine = SavedAlbums.toWire(library.dao.pendingSavedAlbums(10).single())
        fun change(vararg values: Pair<String, JsonElement>) = JsonObject(mine + values)
        val again = library.applySavedAlbums(buildJsonObject {
            put("accepted", buildJsonArray { add(buildJsonObject { put("id", "MPREb_a"); put("updatedAt", 100) }) })
            put("changes", buildJsonArray {
                add(change("deleted" to JsonPrimitive(true)))
                add(change("id" to JsonPrimitive("MPREb_b"), "updatedAt" to JsonPrimitive(5)))
                add(buildJsonObject { put("id", "broken") })
            })
            put("cursor", 7); put("hasMore", false)
        })
        assertFalse(again)
        assertEquals(setOf("MPREb_a", "MPREb_b"), library.dao.savedAlbums().map { it.id }.toSet())
        assertTrue(library.dao.pendingSavedAlbums(10).isEmpty())
        assertEquals("7", library.dao.meta("savedAlbumsCursor"))
    }
}

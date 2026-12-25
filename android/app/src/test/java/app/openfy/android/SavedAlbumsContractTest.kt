package app.openfy.android

import app.openfy.android.data.SavedAlbumRow
import app.openfy.android.data.SavedAlbums
import app.openfy.android.data.Song
import kotlinx.serialization.json.*
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SavedAlbumsContractTest {
    private val contract = Json.parseToJsonElement(
        javaClass.classLoader!!.getResourceAsStream("saved-albums-contract.json")!!.bufferedReader().readText()).jsonObject
    private fun cases(name: String) = contract.getValue(name).jsonArray.map { it.jsonObject }
    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.contentOrNull
    private fun JsonObject.number(key: String) = getValue(key).jsonPrimitive.longOrNull

    @Test fun stampsAndMergesMatch() {
        for (case in cases("stamps")) assertEquals(case.text("name"), case.number("expected"), SavedAlbums.nextStamp(case.number("now")!!, case.number("stored")))
        for (case in cases("merges")) assertEquals(case.text("name"), case.getValue("accepted").jsonPrimitive.boolean,
            SavedAlbums.accepts(case.number("stored"), case.number("incoming")!!))
    }

    @Test fun groupsMatch() {
        for (case in cases("groups")) {
            val songs = case.getValue("songs").jsonArray.map { it.jsonObject }.map {
                val source = it.text("source")!!
                Song(id = if (source == "local") "local" else "youtube:${it.text("videoId")}", title = "", source = source, albumId = it.text("albumId"))
            }
            val ids = case.getValue("videoIds").jsonArray.map { "youtube:" + it.jsonPrimitive.content }.toSet()
            assertEquals(case.text("name"), case.getValue("covered").jsonPrimitive.boolean, SavedAlbums.coversGroup(case.text("album")!!, ids, songs))
        }
    }

    @Test fun orderMatches() {
        val order = contract.getValue("order").jsonObject
        val rows = order.getValue("albums").jsonArray.map { it.jsonObject }.map { SavedAlbumRow(it.text("id")!!, "", "[]", null, null, "[]", it.number("savedAt")!!, 0) }
        assertEquals(order.getValue("expected").jsonArray.map { it.jsonPrimitive.content }, SavedAlbums.newestFirst(rows).map { it.id })
    }

    @Test fun wireRoundTripsAndTombstonesCarryNoSongs() {
        val wire = contract.getValue("wire").jsonObject
        val row = SavedAlbums.fromWire(wire)
        assertEquals(wire, SavedAlbums.toWire(row))
        assertEquals("Artista", SavedAlbums.artistNames(row))
        assertTrue(SavedAlbums.toWire(row.copy(deleted = true)).getValue("songs").jsonArray.isEmpty())
    }

    @Test fun snapshotFillsTheAlbumAndDropsRepeatedSongs() {
        val song = Json.parseToJsonElement("""{"videoId":"aaaaaaaaaaa","title":"Uno","artists":["Artista"]}""").jsonObject
        val stored = SavedAlbums.snapshot("MPREb_a", "Disco", "https://cover", listOf(song, song)).single().jsonObject
        assertEquals(listOf("Disco", "MPREb_a", "https://cover"), listOf("album", "albumId", "artwork").map { stored.text(it) })
        assertEquals(JsonNull, stored["duration"])
    }
}

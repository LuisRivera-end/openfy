package app.openfy.android

import app.openfy.android.data.backupIds
import kotlinx.serialization.json.*
import org.junit.Assert.assertEquals
import org.junit.Test

class LibraryBackupTest {
    @Test fun sharedBackupPreservesOrderAndFavorites() {
        val text = javaClass.getResourceAsStream("/library-backup.json")!!.bufferedReader().use { it.readText() }
        val library = Json.parseToJsonElement(text).jsonObject.getValue("library").jsonObject
        val list = library.getValue("playlists").jsonArray.single().jsonObject
        assertEquals(listOf("youtube:backup00001"), backupIds(library.getValue("favorites")))
        assertEquals(listOf("youtube:backup00002", "youtube:backup00001"), backupIds(list.getValue("trackIds")))
    }
}

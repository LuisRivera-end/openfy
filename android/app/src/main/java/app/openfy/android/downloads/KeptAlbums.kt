package app.openfy.android.downloads

import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** A YouTube album whose songs stay downloaded on this phone. */
@Serializable
data class KeptAlbum(val title: String, val artwork: String? = null, val songIds: List<String> = emptyList(), val updatedAt: Long = 0)

/** Keyed by YouTube album id. Turning an album off only stops future downloads. */
internal object KeptAlbums {
    val key = stringPreferencesKey("keptAlbums")
    private val json = Json { ignoreUnknownKeys = true }

    fun decode(stored: String?): Map<String, KeptAlbum> =
        stored?.let { runCatching { json.decodeFromString<Map<String, KeptAlbum>>(it) }.getOrNull() }.orEmpty()

    fun encode(albums: Map<String, KeptAlbum>): String = json.encodeToString(albums)

    /** An opened page updates the stored list; an empty answer never erases it. */
    fun refresh(albums: Map<String, KeptAlbum>, id: String, title: String, artwork: String?, songIds: List<String>, now: Long): Map<String, KeptAlbum> {
        val current = albums[id] ?: return albums
        if (songIds.isEmpty() || current.songIds == songIds && current.title == title) return albums
        return albums + (id to KeptAlbum(title, artwork, songIds, now))
    }
}

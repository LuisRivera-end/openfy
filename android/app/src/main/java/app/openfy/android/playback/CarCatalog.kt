package app.openfy.android.playback

import app.openfy.android.data.CollectionRules
import app.openfy.android.data.PlaylistRow
import app.openfy.android.data.Song
import java.text.Normalizer

/** A browse ID describes a collection and an occurrence, never a file or stream URI. */
internal class CarCatalog(songs: List<Song>, val playlists: List<PlaylistRow>) {
    data class Selection(val songs: List<Song>, val index: Int)
    data class Entry(val parent: String, val index: Int, val songId: String) {
        val id get() = "$TRACK$index/$songId/$parent"
    }

    private val byId = songs.filter { song ->
        when (song.source) {
            "local" -> !song.path.isNullOrBlank()
            "youtube" -> song.id.startsWith("youtube:") && song.id.length > "youtube:".length
            else -> false
        }
    }.associateBy(Song::id)

    private val entries by lazy {
        playlists.associate { list ->
            list.id to runCatching { CollectionRules.entries(list.entries) }.getOrDefault(emptyList())
        }
    }

    private val library by lazy {
        val inPlaylists = entries.values.flatten().toHashSet()
        byId.values.filter { it.saved || it.favorite || it.offlineReady || it.source == "local" || it.id in inPlaylists }
            .sortedWith(compareByDescending<Song> { it.addedAt }.thenBy { it.id })
    }

    fun songs(parent: String): List<Song> = when {
        parent == FAVORITES -> library.filter { it.favorite }
        parent == OFFLINE -> library.filter { it.source == "local" || it.offlineReady }
        parent == SONGS -> library
        parent.startsWith(PLAYLIST) -> entries[parent.removePrefix(PLAYLIST)].orEmpty().mapNotNull(byId::get)
        parent.startsWith(SEARCH) -> search(parent.removePrefix(SEARCH))
        else -> emptyList()
    }

    private fun search(query: String): List<Song> {
        val text = normalized(query)
        if (text.isBlank()) return library
        val words = text.split(whitespace)
        return library.filter { song ->
            val fields = normalized("${song.title} ${song.artist} ${song.album.orEmpty()}")
            words.all { it in fields }
        }.sortedByDescending { normalized(it.title) == text }
    }

    fun resolve(id: String): Selection? {
        val entry = parse(id) ?: return null
        val collection = songs(entry.parent)
        // A sync may have moved the item since browsing. Never play a different song at that offset.
        val index = if (collection.getOrNull(entry.index)?.id == entry.songId) entry.index
            else collection.indexOfFirst { it.id == entry.songId }
        return if (index < 0) null else Selection(collection, index)
    }

    companion object {
        const val ROOT = "car/root"
        const val FAVORITES = "car/favorites"
        const val PLAYLISTS = "car/playlists"
        const val OFFLINE = "car/offline"
        const val SONGS = "car/songs"
        const val PLAYLIST = "car/list/"
        const val TRACK = "car/track/"
        const val SEARCH = "car/search/"
        private val marks = Regex("\\p{M}+")
        private val whitespace = Regex("\\s+")
        private fun normalized(text: String) =
            Normalizer.normalize(text.trim().lowercase(), Normalizer.Form.NFD).replace(marks, "")

        fun parse(id: String): Entry? {
            if (!id.startsWith(TRACK)) return null
            val parts = id.removePrefix(TRACK).split('/', limit = 3)
            if (parts.size != 3 || parts[1].isBlank() || parts[2].isBlank()) return null
            val offset = parts[0].toIntOrNull()?.takeIf { it >= 0 } ?: return null
            return Entry(parts[2], offset, parts[1])
        }

        fun page(count: Int, page: Int, size: Int): IntRange {
            if (page < 0 || size <= 0) return IntRange.EMPTY
            val start = page.toLong() * size
            if (start >= count) return IntRange.EMPTY
            return start.toInt() until minOf(count.toLong(), start + size).toInt()
        }
    }
}

package app.openfy.android.ui

import app.openfy.android.data.Song
import kotlinx.serialization.json.*
import java.text.Normalizer
import java.util.Locale

enum class SearchBucketStatus {
    Idle,
    Loading,
    Success,
    Error,
}

data class SearchBucket<T>(
    val items: List<T> = emptyList(),
    val cursor: String? = null,
    val status: SearchBucketStatus = SearchBucketStatus.Idle,
    val error: String? = null,
    val expired: Boolean = false,
) {
    val loading: Boolean get() = status == SearchBucketStatus.Loading
    val settled: Boolean get() = status == SearchBucketStatus.Success || status == SearchBucketStatus.Error
}

/**
 * Cards exist only for artist and album searches. A song search answers `{ songs }`, whose items carry
 * `videoId` and no `id`; treating them as cards crashed the search list on its `id` keys.
 */
fun searchCards(kind: String, result: JsonObject): List<JsonObject> =
    if(kind !in setOf("artists","albums")) emptyList()
    else (result[kind] as? JsonArray).orEmpty().mapNotNull { item ->
        (item as? JsonObject)?.takeIf { ((it["id"] as? JsonPrimitive)?.takeUnless { id -> id is JsonNull }?.contentOrNull) != null }
    }

private val searchCombiningMarks = Regex("\\p{Mn}+")
private val searchMatchLocale = Locale.forLanguageTag("es")

internal fun normalizeSearchMatch(value: String): String =
    Normalizer.normalize(value.trim(), Normalizer.Form.NFD)
        .replace(searchCombiningMarks, "")
        .lowercase(searchMatchLocale)

internal fun searchAlbumArtists(card: JsonObject): String =
    (card["artists"] as? JsonArray).orEmpty().mapNotNull { entry ->
        (entry as? JsonObject)?.get("name")?.jsonPrimitive?.contentOrNull
            ?: (entry as? JsonPrimitive)?.contentOrNull
    }.joinToString(", ")

private fun artistCardName(card: JsonObject): String =
    (card["name"] ?: card["title"])?.jsonPrimitive?.contentOrNull.orEmpty()

private fun featuredArtistFromCard(card: JsonObject): FeaturedSearchResult.Artist? {
    val id = card["id"]?.jsonPrimitive?.contentOrNull ?: return null
    return FeaturedSearchResult.Artist(id, artistCardName(card), card["artwork"]?.jsonPrimitive?.contentOrNull)
}

private fun featuredAlbumFromCard(card: JsonObject): FeaturedSearchResult.Album? {
    val id = card["id"]?.jsonPrimitive?.contentOrNull ?: return null
    val title = (card["title"] ?: card["name"])?.jsonPrimitive?.contentOrNull.orEmpty()
    return FeaturedSearchResult.Album(id, title, searchAlbumArtists(card), card["artwork"]?.jsonPrimitive?.contentOrNull)
}

/**
 * Mirrors web (`app/stores/search.ts`) and Windows (`MainWindow.Search.cs`): exact accent/case-insensitive
 * match prioritizing artist, song, album; otherwise first available song, artist, album.
 */
internal fun pickFeaturedSearchResult(
    query: String,
    songs: List<Song>,
    artists: List<JsonObject>,
    albums: List<JsonObject>,
): FeaturedSearchResult? {
    val needle = normalizeSearchMatch(query)
    if (needle.isEmpty()) return null
    artists.firstOrNull { normalizeSearchMatch(artistCardName(it)) == needle }?.let { card ->
        featuredArtistFromCard(card)?.let { return it }
    }
    songs.firstOrNull { normalizeSearchMatch(it.title) == needle }?.let { song ->
        return FeaturedSearchResult.SongResult(song)
    }
    albums.firstOrNull { normalizeSearchMatch((it["title"] ?: it["name"])?.jsonPrimitive?.contentOrNull.orEmpty()) == needle }?.let { card ->
        featuredAlbumFromCard(card)?.let { return it }
    }
    songs.firstOrNull()?.let { return FeaturedSearchResult.SongResult(it) }
    artists.firstNotNullOfOrNull { featuredArtistFromCard(it) }?.let { return it }
    albums.firstNotNullOfOrNull { featuredAlbumFromCard(it) }?.let { return it }
    return null
}

sealed class FeaturedSearchResult {
    abstract val title: String
    abstract val subtitle: String
    abstract val artwork: String?
    abstract val themeKey: String
    abstract val isArtist: Boolean

    data class Artist(
        val id: String,
        val name: String,
        override val artwork: String?
    ) : FeaturedSearchResult() {
        override val title: String get() = name
        override val subtitle: String get() = "Artista"
        override val themeKey: String get() = "youtube:$id"
        override val isArtist: Boolean get() = true
    }

    data class Album(
        val id: String,
        override val title: String,
        val artist: String,
        override val artwork: String?
    ) : FeaturedSearchResult() {
        override val subtitle: String get() = if (artist.isNotBlank()) "Álbum · $artist" else "Álbum"
        override val themeKey: String get() = "youtube:album:$id"
        override val isArtist: Boolean get() = false
    }

    data class SongResult(
        val song: Song
    ) : FeaturedSearchResult() {
        override val title: String get() = song.title
        override val subtitle: String get() = if (song.artist.isNotBlank()) "Canción · ${song.artist}" else "Canción"
        override val artwork: String? get() = song.artwork
        override val themeKey: String get() = song.id
        override val isArtist: Boolean get() = false
    }
}

package app.openfy.android

import app.openfy.android.data.Song
import app.openfy.android.ui.FeaturedSearchResult
import app.openfy.android.ui.SearchBucket
import app.openfy.android.ui.SearchBucketStatus
import app.openfy.android.ui.SearchState
import app.openfy.android.ui.normalizeSearchMatch
import app.openfy.android.ui.pickFeaturedSearchResult
import app.openfy.android.ui.searchCards
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class SearchResultsTests {
    private val songs = Json.parseToJsonElement("""{"songs":[{"videoId":"abc","title":"Get Lucky","artists":["Daft Punk"]}],"nextCursor":"next"}""").jsonObject

    private fun song(id: String, title: String, artist: String = "Artista") = Song(
        id = id,
        title = title,
        artist = artist,
        album = "Álbum",
        duration = 180_000L,
        artwork = null,
        metadata = "{}",
    )

    private fun artist(id: String, name: String) = buildJsonObject {
        put("id", id)
        put("name", name)
    }

    private fun album(id: String, title: String, artistName: String = "Artista") = buildJsonObject {
        put("id", id)
        put("title", title)
        put("artists", buildJsonArray {
            add(buildJsonObject { put("name", artistName) })
        })
    }

    @Test fun songSearchProducesNoCards() {
        // Song results have videoId, not id: rendering them as cards crashed the search screen.
        assertTrue(searchCards("songs",songs).isEmpty())
    }

    @Test fun artistAndAlbumCardsKeepOnlyItemsWithAnId() {
        val artists = Json.parseToJsonElement("""{"artists":[{"id":"UC1","name":"Daft Punk"},{"name":"Sin id"},{"id":null,"name":"Nulo"},"texto"]}""").jsonObject
        assertEquals(listOf("UC1"),searchCards("artists",artists).map { it.getValue("id").jsonPrimitive.content })
        val albums = Json.parseToJsonElement("""{"albums":[{"id":"MPRE1","title":"Discovery"}]}""").jsonObject
        assertEquals(1,searchCards("albums",albums).size)
        assertTrue(searchCards("albums",songs).isEmpty())
    }

    @Test fun normalizeStripsAccentsCaseAndWhitespace() {
        assertEquals("cancion unica", normalizeSearchMatch("  Canción Única "))
    }

    @Test fun featuredWaitsForAllBucketsToSettle() {
        val state = SearchState(
            query = "Bad Bunny",
            kind = "all",
            songBucket = SearchBucket(items = listOf(song("s1", "Dakiti")), status = SearchBucketStatus.Success),
            artistBucket = SearchBucket(status = SearchBucketStatus.Loading),
            albumBucket = SearchBucket(status = SearchBucketStatus.Idle),
        )
        assertFalse(state.settled)
        assertNull(state.featured)
    }

    @Test fun featuredPrioritizesExactMatchArtistThenSongThenAlbumIgnoringAccents() {
        val s1 = song("s1", "Verano Sin Ti", "Bad Bunny")
        val a1 = artist("UC1", "Verano Sin Tí")
        val al1 = album("MPR1", "Verano Sin Ti", "Bad Bunny")

        val pickedArtist = pickFeaturedSearchResult("verano sin ti", listOf(s1), listOf(a1), listOf(al1))
        assertTrue(pickedArtist is FeaturedSearchResult.Artist)
        assertEquals("UC1", (pickedArtist as FeaturedSearchResult.Artist).id)

        val pickedSong = pickFeaturedSearchResult("verano sin ti", listOf(s1), listOf(artist("UC2", "Otro")), listOf(al1))
        assertTrue(pickedSong is FeaturedSearchResult.SongResult)
        assertEquals("s1", (pickedSong as FeaturedSearchResult.SongResult).song.id)

        val pickedAlbum = pickFeaturedSearchResult("verano sin ti", listOf(song("s2", "Otra")), listOf(artist("UC2", "Otro")), listOf(al1))
        assertTrue(pickedAlbum is FeaturedSearchResult.Album)
        assertEquals("MPR1", (pickedAlbum as FeaturedSearchResult.Album).id)
    }

    @Test fun featuredFallsBackToFirstSongThenArtistThenAlbum() {
        val s1 = song("s1", "Primera")
        val a1 = artist("UC1", "Artista 1")
        val al1 = album("MPR1", "Álbum 1")

        assertTrue(pickFeaturedSearchResult("consulta", listOf(s1), listOf(a1), listOf(al1)) is FeaturedSearchResult.SongResult)
        assertTrue(pickFeaturedSearchResult("consulta", emptyList(), listOf(a1), listOf(al1)) is FeaturedSearchResult.Artist)
        assertTrue(pickFeaturedSearchResult("consulta", emptyList(), emptyList(), listOf(al1)) is FeaturedSearchResult.Album)
        assertNull(pickFeaturedSearchResult("consulta", emptyList(), emptyList(), emptyList()))
    }

    @Test fun allCategoryDisablesPaginationCursorAndDefaultsToAll() {
        val state = SearchState(
            query = "Daft Punk",
            songBucket = SearchBucket(items = listOf(song("s1", "One More Time")), cursor = "c1", status = SearchBucketStatus.Success),
            artistBucket = SearchBucket(items = listOf(artist("UC1", "Daft Punk")), cursor = "c2", status = SearchBucketStatus.Error, error = "fail"),
            albumBucket = SearchBucket(items = listOf(album("MPR1", "Discovery")), cursor = "c3", status = SearchBucketStatus.Success),
        )
        assertEquals("all", state.kind)
        assertTrue(state.settled)
        assertNull(state.cursor)
        assertNull(state.error)
        assertEquals("c1", state.copy(kind = "songs").cursor)
        assertEquals("c2", state.copy(kind = "artists").cursor)
        assertEquals("fail", state.copy(kind = "artists").error)
        assertEquals("c3", state.copy(kind = "albums").cursor)
    }
}

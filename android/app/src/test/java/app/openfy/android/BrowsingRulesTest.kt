package app.openfy.android

import app.openfy.android.data.SavedAlbum
import app.openfy.android.data.SavedAlbumRow
import app.openfy.android.data.DownloadRow
import app.openfy.android.data.ListeningRow
import app.openfy.android.data.RecentContext
import app.openfy.android.data.Song
import app.openfy.android.ui.DetailState
import app.openfy.android.ui.Filters
import app.openfy.android.ui.NoGenre
import app.openfy.android.ui.TabPages
import app.openfy.android.ui.distinctReleases
import app.openfy.android.ui.downloadPercent
import app.openfy.android.ui.filterOptions
import app.openfy.android.ui.homeFavorites
import app.openfy.android.ui.homeRecents
import app.openfy.android.ui.libraryGridColumns
import app.openfy.android.ui.libraryGroups
import app.openfy.android.ui.orderedDownloads
import app.openfy.android.ui.rankAlbums
import app.openfy.android.ui.rankArtists
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Rules behind browsing: tabs, downloads, library groups, rankings, filters and the Home shelves. */
class BrowsingRulesTest {
    private fun song(id: String, title: String = id, artist: String = "Ana", album: String = "Uno", metadata: String = "{}",
        artistId: String? = null, albumId: String? = null, artwork: String? = null) =
        Song(id = id, title = title, artist = artist, album = album, duration = 1000, artwork = artwork, metadata = metadata,
            artistId = artistId, albumId = albumId)

    private fun stats(vararg rows: Triple<String, Int, Long>) = rows.associate { (id, plays, ms) ->
        id to listOf(ListeningRow(id = id, songId = id, day = "2026-12-24", plays = plays, listenedMs = ms))
    }

    @Test fun eachTabKeepsItsPagesAndTheActiveTabGoesBackToItsFirstPage() {
        val album = DetailState("album", "a", "A")
        val artist = DetailState("artist", "b", "B")
        val tabs = TabPages()
        assertTrue(tabs.select(1, 2, listOf(album, artist)).isEmpty())
        assertEquals(listOf(album, artist), tabs.select(2, 1, emptyList()))
        assertTrue(tabs.select(1, 1, listOf(album)).isEmpty())
        assertTrue(tabs.select(1, 3, emptyList()).isEmpty())
        assertTrue(tabs.select(3, 1, emptyList()).isEmpty())
    }

    @Test fun deletedPlaylistsLeaveEverySavedTab() {
        val playlist = DetailState("playlist", "p", "P")
        val album = DetailState("album", "a", "A")
        val tabs = TabPages()
        tabs.select(0, 1, listOf(album, playlist))
        tabs.remove { it.kind == "playlist" && it.id == "p" }
        assertEquals(listOf(album), tabs.all())
        assertEquals(listOf(album), tabs.select(1, 0, emptyList()))
    }

    @Test fun downloadsListActiveTransfersFirstAndThenByTitle() {
        val songs = listOf("ready", "error", "paused", "queued", "downloading", "verifying").associateWith { song(it) } +
            ("ready2" to song("ready2", title = "Alfa"))
        val rows = songs.keys.map { DownloadRow(it, it.removeSuffix("2")) } + DownloadRow("gone", "removed") + DownloadRow("unknown", "ready")
        assertEquals(listOf("downloading", "verifying", "queued", "paused", "error", "ready2", "ready"),
            orderedDownloads(rows, songs).map { it.id })
    }

    @Test fun downloadPercentNeedsAKnownSize() {
        assertNull(downloadPercent(DownloadRow("a", "downloading", bytes = 10)))
        assertEquals(33, downloadPercent(DownloadRow("a", "downloading", bytes = 1, total = 3)))
        assertEquals(100, downloadPercent(DownloadRow("a", "downloading", bytes = 9, total = 3)))
    }

    @Test fun libraryAlbumsWithTheSameTitleStaySeparateByArtist() {
        val groups = libraryGroups(listOf(song("1", artist = "Zoe"), song("2", artist = "Ana"), song("3", artist = "Ana", album = "alfa")), albums = true)
        assertEquals(listOf("alfa", "Uno", "Uno"), groups.map { it.name })
        assertEquals(setOf("Ana", "Zoe"), groups.drop(1).map { it.artist }.toSet())
        assertEquals(listOf("Ana", "Zoe"), libraryGroups(groups.flatMap { it.songs }, albums = false).map { it.name })
    }

    @Test fun aSavedAlbumReplacesTheGroupOfItsLooseSongs() {
        val loose = song("1", album = "Disco", albumId = "MPREb_a")
        val saved = SavedAlbum(SavedAlbumRow("MPREb_a", "Disco", """[{"id":null,"name":"Ana"}]""", null, 2024, "[]", 1, 1), listOf(loose, song("2")))
        val whole = libraryGroups(listOf(loose), albums = true, saved = listOf(saved)).single()
        assertEquals("MPREb_a" to 2, whole.savedId to whole.songs.size)
        assertEquals(emptyList<String>(), libraryGroups(listOf(loose), albums = true, saved = listOf(saved), shown = emptyList()).map { it.id })
        assertEquals(1, libraryGroups(listOf(loose), albums = false, saved = listOf(saved)).size)
    }

    @Test fun libraryGridNeverDropsBelowOneColumn() {
        assertEquals(2, libraryGridColumns(411, 1f))
        assertEquals(1, libraryGridColumns(411, 2f))
        assertEquals(1, libraryGridColumns(100, 1f))
        assertTrue(libraryGridColumns(840, 1f) > 3)
    }

    @Test fun rankingsGroupByMainArtistAndAlbumId() {
        val songs = listOf(
            song("1", artist = "Ana, Leo", metadata = """{"artists":["Ana","Leo"]}""", albumId = "x"),
            song("2", artist = "ana", artistId = "uc-ana", albumId = "x"),
            song("3", artist = "Leo", album = "Dos"),
            song("4", artist = "Leo", album = ""),
        )
        val stats = stats(Triple("1", 1, 10L), Triple("2", 1, 10L), Triple("3", 1, 90L), Triple("4", 0, 5L))
        val artists = rankArtists(songs, stats, byMinutes = false)
        assertEquals(listOf("ana", "leo"), artists.map { it.key })
        assertEquals(2, artists.first().plays)
        assertEquals("uc-ana", artists.first().remoteId)
        assertEquals(listOf("leo", "ana"), rankArtists(songs, stats, byMinutes = true).map { it.key })
        assertEquals(listOf("x", "dos|leo"), rankAlbums(songs, stats, byMinutes = false).map { it.key })
    }

    @Test fun artistAlbumAndGenreMatchTheWholeValueLikeTheWeb() {
        val songs = listOf(song("1", artist = "Ana"), song("2", artist = "Anahí", metadata = """{"genres":["Pop"]}"""), song("3", artist = "ÁNA "))
        fun ids(filters: Filters, query: String = "") = filters.apply(songs, query, emptyMap()).map { it.id }
        assertEquals(listOf("1", "3"), ids(Filters(artist = "ana")))
        assertEquals(emptyList<String>(), ids(Filters(album = "Un")))
        assertEquals(listOf("2"), ids(Filters(genre = "pop")))
        assertEquals(listOf("1", "3"), ids(Filters(genre = NoGenre)))
        assertEquals(listOf("1", "2", "3"), ids(Filters(), "ana"))
        assertEquals(listOf("Ana", "Beto"), filterOptions(sequenceOf("Beto", "Ana", " ", "ana ")))
    }

    @Test fun homeDoesNotRepeatFavoritesNorAlbumsAlreadyShown() {
        val album = RecentContext("album", "youtube:a1", "Disco", "Ana")
        assertEquals(listOf(album), homeRecents(listOf(homeFavorites, album), listOf(homeFavorites)))
        assertEquals(listOf(homeFavorites, album), homeRecents(listOf(homeFavorites, album), emptyList()))
        fun release(id: String, title: String) = Json.parseToJsonElement("""{"id":"$id","title":"$title","artists":[{"name":"Ana"}]}""").jsonObject
        val releases = listOf(release("a1", "Otro"), release("a2", "Disco (Deluxe)"), release("a3", "Nuevo"), release("a4", "Nuevo"))
        assertEquals(listOf("a3"), distinctReleases(releases, listOf(album), emptyList()).map { it["id"].toString().trim('"') })
    }
}

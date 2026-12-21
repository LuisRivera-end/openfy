package app.openfy.android.playback

import app.openfy.android.data.CollectionRules
import app.openfy.android.data.PlaylistRow
import app.openfy.android.data.Song
import org.junit.Assert.*
import org.junit.Test

class CarCatalogTest {
    private val favorite = Song("youtube:abcdefghijk", "Sol", "María", "Días", favorite = true, addedAt = 3)
    private val local = Song("local:a", "Luna", source = "local", path = "a.m4a", addedAt = 2)
    private val download = Song("youtube:12345678901", "Amanecer", offlineReady = true, addedAt = 1)
    private val hidden = Song("youtube:abcdefghijL", "Caché", addedAt = 4)
    private val playlist = PlaylistRow("p", "Viaje", CollectionRules.encode(
        listOf(local.id, "missing", download.id, local.id, favorite.id)
    ))
    private val catalog = CarCatalog(listOf(local, download, favorite, hidden), listOf(playlist))

    @Test fun browsesSavedContentAndKeepsPlaylistOnlyEntries() {
        assertEquals(listOf(favorite), catalog.songs(CarCatalog.FAVORITES))
        assertEquals(listOf(local, download), catalog.songs(CarCatalog.OFFLINE))
        assertEquals(listOf(favorite, local, download), catalog.songs(CarCatalog.SONGS))
        val extra = playlist.copy(entries = CollectionRules.encode(listOf(hidden.id)))
        assertEquals(listOf(hidden), CarCatalog(listOf(hidden), listOf(extra)).songs(CarCatalog.SONGS))
        assertTrue(CarCatalog(listOf(local.copy(path = null)), emptyList()).songs(CarCatalog.SONGS).isEmpty())
        assertTrue(catalog.songs(CarCatalog.PLAYLIST + "deleted").isEmpty())
    }

    @Test fun resolvesTheExactOccurrenceWithTheRestOfTheCollection() {
        val parent = CarCatalog.PLAYLIST + playlist.id
        val selected = CarCatalog.Entry(parent, 2, local.id)
        val queue = requireNotNull(catalog.resolve(selected.id))
        assertEquals(listOf(local, download, local, favorite), queue.songs)
        assertEquals(2, queue.index)
        assertEquals(selected, CarCatalog.parse(selected.id))
        assertFalse(selected.id.contains(local.path!!))
        assertNull(catalog.resolve(CarCatalog.Entry(parent, 0, hidden.id).id))
        assertEquals(3, catalog.resolve(CarCatalog.Entry(parent, 0, favorite.id).id)?.index)
    }

    @Test fun searchIsLocalMatchesAccentsAndCombinesFields() {
        assertEquals(listOf(favorite), catalog.songs(CarCatalog.SEARCH + " DIAS  maria sol "))
        assertEquals(listOf(download), catalog.songs(CarCatalog.SEARCH + "aman"))
        assertTrue(catalog.songs(CarCatalog.SEARCH + "cache").isEmpty())
        assertEquals(catalog.songs(CarCatalog.SONGS), catalog.songs(CarCatalog.SEARCH))
        val id = CarCatalog.Entry(CarCatalog.SEARCH + "luna", 0, local.id).id
        assertEquals(listOf(local), catalog.resolve(id)?.songs)
    }

    @Test fun malformedOrStaleIdsNeverResolveExternalSources() {
        for (id in listOf("file:///x", "car/track/0", "car/track/-1/a/b", "car/track/0//car/songs",
            "car/track/0/local:a/file:///a", "car/track/0/local:a/car/list/deleted")) {
            assertNull(catalog.resolve(id))
        }
    }

    @Test fun pageHandlesLegacyUnboundedRequestsAndLargeIndices() {
        assertEquals(0..9, CarCatalog.page(10, 0, Int.MAX_VALUE))
        assertEquals(8..9, CarCatalog.page(10, 2, 4))
        assertTrue(CarCatalog.page(10, Int.MAX_VALUE, Int.MAX_VALUE).isEmpty())
        assertTrue(CarCatalog.page(10, -1, 1).isEmpty())
        assertTrue(CarCatalog.page(0, 0, 1).isEmpty())
    }
}

package app.openfy.android

import app.openfy.android.data.RecentContext
import app.openfy.android.ui.currentYearReleases
import app.openfy.android.ui.homeAlbumId
import app.openfy.android.ui.homeKey
import app.openfy.android.ui.quickAccess
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class HomeModelTest {
    @Test fun quickAccessPrioritizesFavoritesThenRecentContextsThenPlaylists() {
        val recents = listOf(
            context("song", "song"),
            context("favorites", "favorites"),
            context("playlist", "same"),
            context("album", "same"),
            context("artist", "artist"),
            context("album", "same"),
        )
        val playlists = listOf(context("playlist", "same")) + (1..8).map { context("playlist", "$it") }

        assertEquals(
            listOf("favorites:favorites", "playlist:same", "album:same", "artist:artist", "playlist:1", "playlist:2", "playlist:3", "playlist:4"),
            quickAccess(true, recents, playlists).map { it.homeKey },
        )
    }

    @Test fun quickAccessStaysHiddenWhenOnlyOneUniqueTileIsAvailable() {
        val playlist = context("playlist", "playlist")
        assertTrue(quickAccess(false, listOf(playlist, context("song", "song")), listOf(playlist)).isEmpty())
        assertTrue(quickAccess(true, emptyList(), emptyList()).isEmpty())
        assertEquals(listOf("favorites:favorites", "playlist:playlist"),
            quickAccess(true, emptyList(), listOf(playlist)).map { it.homeKey })
    }

    @Test fun currentYearReleasesAppliesTheYearAndIdFiltersBeforeTheLimit() {
        val releases = (1..15).map { release("old-$it", 2025) } + listOf(
            release("future", 2027), release("undated", null), release("", 2026), release("one", 2026), release("one", 2026),
        ) + (1..14).map { release("new-$it", 2026) }

        assertEquals(listOf("one") + (1..11).map { "new-$it" }, currentYearReleases(releases, 2026).map { it.homeAlbumId })
        assertTrue(currentYearReleases(releases, 2024).isEmpty())
    }

    private fun context(kind: String, id: String) = RecentContext(kind, id, id)

    private fun release(id: String, year: Int?) = buildJsonObject {
        put("id", id)
        if (year == null) put("year", JsonNull) else put("year", year)
    }
}

package app.openfy.android

import app.openfy.android.data.Song
import app.openfy.android.ui.ArtistLinkRef
import app.openfy.android.ui.DetailState
import app.openfy.android.ui.artistRefs
import app.openfy.android.ui.forHistory
import app.openfy.android.ui.resolveAlbumArtistLinks
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DetailHistoryTest {
    private val album = buildJsonObject { put("id", "album-1"); put("title", "Álbum") }

    @Test fun interruptedPaginationIsDroppedSoTheRestoredPageCanPaginateAgain() {
        val paginating = DetailState("artist", "artist-1", "Artista", albums = listOf(album), moreSongs = true, loading = true)
        val kept = paginating.forHistory()
        assertFalse(kept.loading)
        assertEquals(paginating.copy(loading = false), kept)
    }

    @Test fun interruptedFirstLoadStaysLoadingSoBackFetchesItAgain() {
        val first = DetailState("album", "album-1", "Álbum", loading = true)
        assertTrue(first.forHistory().loading)
    }

    @Test fun settledPagesAreKeptAsTheyAre() {
        val settled = DetailState("artist", "artist-1", "Artista", singles = listOf(album), error = "No se pudieron cargar más canciones.")
        assertEquals(settled, settled.forHistory())
    }

    @Test fun songArtistRefsPreferMetadataRefsThenFallback() {
        val multi = Song(
            id = "youtube:1",
            title = "Tema",
            artist = "Artist A, Artist B",
            album = "Disco",
            duration = 1000L,
            artwork = null,
            metadata = """{"artistRefs":[{"id":"uc-a","name":"Artist A"},{"id":"uc-b","name":"Artist B"}]}""",
            artistId = "uc-a",
        )
        assertEquals(listOf(ArtistLinkRef("uc-a", "Artist A"), ArtistLinkRef("uc-b", "Artist B")), multi.artistRefs())

        val single = Song(id = "youtube:2", title = "Tema 2", artist = "Luis Enrique", album = "El Alma en Clave", duration = 1000L, artwork = null, artistId = "uc-le")
        assertEquals(listOf(ArtistLinkRef("uc-le", "Luis Enrique")), single.artistRefs())

        val local = Song(id = "local:3", title = "Local", artist = "Andy Montañez", album = "Disco", duration = 1000L, artwork = null, source = "local")
        assertEquals(listOf(ArtistLinkRef(null, "Andy Montañez")), local.artistRefs())
    }

    @Test fun resolveAlbumArtistLinksUsesDetailRefsOrTrackIds() {
        val remoteDetail = DetailState(
            kind = "album",
            id = "MPRE-1",
            title = "El Alma en Clave",
            artist = "Luis Enrique",
            artistRefs = listOf(ArtistLinkRef("uc-le", "Luis Enrique")),
        )
        assertEquals(listOf(ArtistLinkRef("uc-le", "Luis Enrique")), resolveAlbumArtistLinks(remoteDetail, "Luis Enrique", emptyList()))

        val localSavedAlbum = DetailState(kind = "localalbum", id = "Luis Enrique\u0000El Alma en Clave", title = "El Alma en Clave")
        val track = Song(id = "youtube:9", title = "Track", artist = "Luis Enrique", album = "El Alma en Clave", duration = 1000L, artwork = null, artistId = "uc-le")
        assertEquals(listOf(ArtistLinkRef("uc-le", "Luis Enrique")), resolveAlbumArtistLinks(localSavedAlbum, "Luis Enrique", listOf(track)))
    }
}

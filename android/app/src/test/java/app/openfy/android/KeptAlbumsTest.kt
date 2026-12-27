package app.openfy.android

import app.openfy.android.downloads.KeptAlbum
import app.openfy.android.downloads.KeptAlbums
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

class KeptAlbumsTest {
    private val album = KeptAlbum("Uno", null, listOf("youtube:a"), 1)

    @Test fun survivesStorageAndRejectsDamagedData() {
        val albums = mapOf("MPRE1" to album)
        assertEquals(albums, KeptAlbums.decode(KeptAlbums.encode(albums)))
        assertEquals(emptyMap<String, KeptAlbum>(), KeptAlbums.decode(null))
        assertEquals(emptyMap<String, KeptAlbum>(), KeptAlbums.decode("[dañado"))
    }

    @Test fun refreshOnlyChangesKeptAlbumsWithSongs() {
        val albums = mapOf("MPRE1" to album)
        assertSame(albums, KeptAlbums.refresh(albums, "MPRE2", "Dos", null, listOf("youtube:b"), 2))
        assertSame(albums, KeptAlbums.refresh(albums, "MPRE1", "Uno", null, emptyList(), 2))
        assertSame(albums, KeptAlbums.refresh(albums, "MPRE1", "Uno", null, listOf("youtube:a"), 2))
        assertEquals(KeptAlbum("Uno", null, listOf("youtube:a", "youtube:b"), 2),
            KeptAlbums.refresh(albums, "MPRE1", "Uno", null, listOf("youtube:a", "youtube:b"), 2).getValue("MPRE1"))
    }
}

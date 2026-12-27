package app.openfy.android

import androidx.compose.ui.graphics.Color
import app.openfy.android.ui.detailTopBarTargetFill
import org.junit.Assert.assertEquals
import org.junit.Test

class DetailTopBarTest {
    private val albumBg = Color(0xFF242D45)
    private val artistTint = Color(0xFF1A2032)
    private val neutralBg = Color(0xFF09090B)

    @Test
    fun albumTopBarAlwaysFillsWithOpaqueAlbumBackground() {
        assertEquals(
            albumBg,
            detailTopBarTargetFill(
                isArtistPage = false,
                isAlbumPage = true,
                hasBack = true,
                showCompactTitle = false,
                artistTint = null,
                chromeBg = albumBg
            )
        )
        assertEquals(
            albumBg,
            detailTopBarTargetFill(
                isArtistPage = false,
                isAlbumPage = true,
                hasBack = true,
                showCompactTitle = true,
                artistTint = null,
                chromeBg = albumBg
            )
        )
    }

    @Test
    fun artistTopBarStaysTransparentAtTopAndFillsWhenCompactTitleShows() {
        assertEquals(
            artistTint.copy(alpha = 0f),
            detailTopBarTargetFill(
                isArtistPage = true,
                isAlbumPage = false,
                hasBack = true,
                showCompactTitle = false,
                artistTint = artistTint,
                chromeBg = artistTint
            )
        )
        assertEquals(
            artistTint,
            detailTopBarTargetFill(
                isArtistPage = true,
                isAlbumPage = false,
                hasBack = true,
                showCompactTitle = true,
                artistTint = artistTint,
                chromeBg = artistTint
            )
        )
    }

    @Test
    fun playlistDetailTopBarFillsWhenScrolledAndRootStaysClear() {
        assertEquals(
            neutralBg.copy(alpha = 0f),
            detailTopBarTargetFill(
                isArtistPage = false,
                isAlbumPage = false,
                hasBack = true,
                showCompactTitle = false,
                artistTint = null,
                chromeBg = neutralBg
            )
        )
        assertEquals(
            neutralBg,
            detailTopBarTargetFill(
                isArtistPage = false,
                isAlbumPage = false,
                hasBack = true,
                showCompactTitle = true,
                artistTint = null,
                chromeBg = neutralBg
            )
        )
        assertEquals(
            neutralBg.copy(alpha = 0f),
            detailTopBarTargetFill(
                isArtistPage = false,
                isAlbumPage = false,
                hasBack = false,
                showCompactTitle = true,
                artistTint = null,
                chromeBg = neutralBg
            )
        )
    }
}

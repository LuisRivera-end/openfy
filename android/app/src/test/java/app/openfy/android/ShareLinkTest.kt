package app.openfy.android

import app.openfy.android.data.Song
import app.openfy.android.ui.ShareLink
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ShareLinkTest {
    @Test fun prefixOrSourceIdentifiesYouTube() {
        val url = "https://music.youtube.com/watch?v=Az9_-"
        assertEquals(url, ShareLink.youTubeMusicUrl(Song("youtube:Az9_-", "Title", source = "local")))
        assertEquals(url, ShareLink.youTubeMusicUrl(Song("Az9_-", "Title", source = "youtube")))
    }

    @Test fun encodesTheVideoIdAsOneQueryValue() {
        assertEquals(
            "https://music.youtube.com/watch?v=a%20b%2B%2F%3F%26%3D%23%C3%B1",
            ShareLink.youTubeMusicUrl(Song("youtube:a b+/?&=#ñ", "Title"))
        )
    }

    @Test fun localOrMissingIdHasNoLink() {
        assertNull(ShareLink.youTubeMusicUrl(Song("file:abc", "Title", source = "local")))
        assertNull(ShareLink.youTubeMusicUrl(Song("youtube:", "Title")))
    }
}

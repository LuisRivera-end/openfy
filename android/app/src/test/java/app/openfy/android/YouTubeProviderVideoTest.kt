package app.openfy.android

import app.openfy.android.playback.ParsedVideoUri
import app.openfy.android.playback.buildVideoUriString
import app.openfy.android.playback.normalizeVideoQuality
import app.openfy.android.playback.parseVideoUri
import app.openfy.android.playback.redactVideoDataSpec
import app.openfy.android.playback.redactVideoUri
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Test

class YouTubeProviderVideoTest {
    private val sampleId = "4NRXx6U8ABQ"

    @Test
    fun buildsAndParsesVideoUrisWithValidOrDefaultQuality() {
        assertEquals("openfy://youtube-video/$sampleId/1080", buildVideoUriString(sampleId))
        assertEquals("openfy://youtube-video/$sampleId/1080", buildVideoUriString(sampleId, 1080))
        assertEquals("openfy://youtube-video/$sampleId/360", buildVideoUriString(sampleId, 360))
        assertEquals("openfy://youtube-video/$sampleId/1080", buildVideoUriString(sampleId, 720))
        assertEquals(1080, normalizeVideoQuality(null))
        assertEquals(1080, normalizeVideoQuality(720))
        assertEquals(360, normalizeVideoQuality(360))

        assertEquals(ParsedVideoUri(sampleId, 1080), parseVideoUri("openfy://youtube-video/$sampleId/1080"))
        assertEquals(ParsedVideoUri(sampleId, 360), parseVideoUri("openfy://youtube-video/$sampleId/360"))
        assertEquals(ParsedVideoUri(sampleId, 1080), parseVideoUri("openfy://youtube-video/$sampleId"))
    }

    @Test
    fun rejectsMalformedOrQueryBearingVideoUris() {
        val invalidUris = listOf(
            "openfy://youtube-video/$sampleId/1080?sig=secret",
            "openfy://youtube-video/$sampleId/720",
            "openfy://youtube-video/$sampleId/1080/extra",
            "openfy://youtube-video/too_short/1080",
            "openfy://youtube/$sampleId",
            "https://rr1.googlevideo.com/videoplayback?id=$sampleId",
        )
        for (uri in invalidUris) {
            assertThrows("Expected rejection for $uri", IllegalArgumentException::class.java) {
                parseVideoUri(uri)
            }
        }
        assertThrows(IllegalArgumentException::class.java) { buildVideoUriString("bad") }
    }

    @Test
    fun redactsSignedUrlsAndDataSpecsWithoutExposingSecrets() {
        val signedUrl =
            "https://rr1---sn-4g5ednsz.googlevideo.com/videoplayback?expire=1700000000&itag=137&sig=SECRET_TOKEN&lmt=1700"
        val rawDataSpec = "DataSpec[GET $signedUrl, 0, 1048576, null, 0]"

        for (raw in listOf(signedUrl, rawDataSpec, null, "")) {
            val redacted = redactVideoDataSpec(raw, sampleId, 360)
            assertEquals("openfy://youtube-video/$sampleId/360", redacted)
            assertFalse("Leaked googlevideo in $redacted", redacted.contains("googlevideo", ignoreCase = true))
            assertFalse("Leaked sig= in $redacted", redacted.contains("sig=", ignoreCase = true))
            assertFalse("Leaked query marker in $redacted", redacted.contains("?"))
        }

        val fallback = redactVideoUri("invalid", 1080)
        assertEquals("openfy://youtube-video/unknown/1080", fallback)
        assertFalse(fallback.contains("googlevideo"))
        assertFalse(fallback.contains("sig="))
        assertFalse(fallback.contains("?"))
    }
}

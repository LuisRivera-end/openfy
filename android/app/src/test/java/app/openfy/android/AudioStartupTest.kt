package app.openfy.android

import app.openfy.android.playback.AudioLoginRequirement
import app.openfy.android.playback.terminalAudioFailure
import app.openfy.android.provider.AudioSdkCache
import app.openfy.android.provider.ProviderException
import app.openfy.android.provider.ProviderTimeoutException
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.util.Base64

class AudioStartupTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun verificationLinkMatchesOnlyTheFailedYouTubeAudio() {
        val item = "youtube:qe8Q7mjxjig"
        val issue = AudioLoginRequirement(item, "HUMAN_CHECK")
        assertEquals("https://www.youtube.com/watch?v=qe8Q7mjxjig", issue.verificationUrlFor(item))
        assertEquals("https://www.youtube.com/watch?v=URzOGF_QGls", issue.copy(requestedId = "URzOGF_QGls").verificationUrlFor(item))
        assertNull(issue.verificationUrlFor("youtube:4D7u5KF7SP8"))
        assertNull(issue.verificationUrlFor(null))
        assertNull(issue.copy(requestedId = "x&list=1234").verificationUrlFor(item))
        assertNull(issue.copy(mediaId = "local:qe8Q7mjxjig").verificationUrlFor("local:qe8Q7mjxjig"))
        for (reason in listOf("SIGN_IN", "AGE_CHECK", "PRIVATE", "MEMBERS_ONLY", "OTHER", null)) {
            assertNull(issue.copy(reason = reason).verificationUrlFor(item))
        }
    }

    @Test fun loginNoticeUsesKnownReasonsAndNeverEchoesProviderText() {
        fun notice(reason: String?) = AudioLoginRequirement("song", reason).notice
        assertTrue(notice("HUMAN_CHECK").contains("robot"))
        assertTrue(notice("AGE_CHECK").contains("edad"))
        assertTrue(notice("PRIVATE").contains("privado"))
        assertTrue(notice("MEMBERS_ONLY").contains("miembros"))
        assertEquals(notice(null), notice("untrusted provider response"))
        assertTrue(notice(null).contains("iniciar sesión"))
    }

    @Test fun onlyDefinitiveFailuresStopMediaRetries() {
        for (status in listOf("LOGIN_REQUIRED", "UNPLAYABLE", "AGE_CHECK_REQUIRED")) {
            val error = ProviderException("UNAVAILABLE", "error", 422, status)
            assertSame(error, terminalAudioFailure(IOException("wrapped", IOException(error))))
        }
        assertNotNull(terminalAudioFailure(ProviderException("UNSUPPORTED_FORMAT", "error", 422)))
        assertNotNull(terminalAudioFailure(ProviderException("INVALID_ID", "error", 400)))
        assertNull(terminalAudioFailure(ProviderException("AUDIO_UNAVAILABLE", "error", 503)))
        assertNull(terminalAudioFailure(ProviderException("UNAVAILABLE", "error", 422, "UNKNOWN")))
        assertNull(terminalAudioFailure(ProviderTimeoutException("resolve")))
        assertNull(terminalAudioFailure(IOException("network")))
    }

    @Test fun sdkStorageSurvivesRecreationExpiresAndStaysBounded() {
        val directory = folder.newFolder()
        val cache = AudioSdkCache(directory)
        val bytes = Base64.getEncoder().encodeToString(byteArrayOf(0, 1, -1, 99))
        assertEquals("", cache.access("get", "a"))
        cache.access("set", "a", bytes)
        assertEquals(bytes, AudioSdkCache(directory).access("get", "a"))
        cache.access("set", "a", "bad!!")
        assertEquals(bytes, cache.access("get", "a"))
        for (key in listOf("b", "x", "y")) cache.access("set", key, bytes)
        cache.access("set", "c", bytes)
        assertEquals(4, directory.listFiles()!!.size)
        assertEquals(bytes, cache.access("get", "c"))
        assertTrue(File(directory, "entry-c").setLastModified(1000L))
        assertEquals("", cache.access("get", "c"))
        cache.access("set", "d", bytes)
        cache.access("remove", "d")
        assertEquals("", cache.access("get", "d"))
    }

    @Test fun unsafeOrOversizedEntriesAndDiskFailuresAreMisses() {
        val directory = folder.newFolder()
        val cache = AudioSdkCache(directory)
        cache.access("set", "../outside", "AAAA")
        cache.access("set", "huge", "A".repeat(710000))
        assertTrue(directory.listFiles()!!.isEmpty())
        val unavailable = AudioSdkCache(folder.newFile())
        unavailable.access("set", "item", "AAAA")
        assertEquals("", unavailable.access("get", "item"))
    }
}

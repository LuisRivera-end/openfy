package app.openfy.android

import app.openfy.android.playback.ActiveSessionTracker
import app.openfy.android.sync.PinnedTls
import app.openfy.android.sync.TelemetryCodec
import app.openfy.android.sync.nextPreferencesTimestamp
import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class SyncHardeningTest {
    @Test
    fun preferencesTimestampIsStrictlyNewerEvenWhenTheClockStepsBack() {
        assertEquals(2_000L, nextPreferencesTimestamp(2_000L, 1_000L))
        assertEquals(5_001L, nextPreferencesTimestamp(2_000L, 5_000L))
        assertEquals(6_001L, nextPreferencesTimestamp(5_000L, 6_000L))
        assertEquals(1L, nextPreferencesTimestamp(0L, 0L))
    }

    @Test
    fun wireContextDropsLocalOnlyPlaylistsButKeepsSharedOnes() {
        val localId = "7d6c1c52-0c0b-4a0a-9a39-0d1b5f8d0a11"
        val sharedId = "0f4c61a7-3f5a-4c60-8a3d-6a9d7bd2b222"
        val localOnly = setOf(localId)
        assertNull(TelemetryCodec.sanitizeWireContext("""{"kind":"playlist","id":"$localId"}""", localOnly))
        assertNotNull(TelemetryCodec.sanitizeWireContext("""{"kind":"playlist","id":"$sharedId"}""", localOnly))
        assertNotNull(TelemetryCodec.sanitizeWireContext("""{"kind":"playlist","id":"$localId"}"""))
        assertNotNull(TelemetryCodec.sanitizeWireContext("""{"kind":"favorites"}""", localOnly))
    }

    @Test
    fun sessionUpdatedAtNeverRegressesAfterAClockStepBack() {
        val tracker = ActiveSessionTracker(
            songId = "youtube:abc12345678",
            contextJson = null,
            fallbackTitle = "Tema",
            fallbackArtist = "Artista",
            fallbackAlbum = null,
            fallbackArtwork = null,
        )
        tracker.record(mapOf("2026-12-07" to 10_000L), false, 100_000L, 200_000L)
        val first = tracker.drainSnapshot()!!
        // Wall clock jumps one hour back.
        tracker.record(mapOf("2026-12-07" to 5_000L), false, 100_000L - 3_600_000L, 200_000L)
        val second = tracker.drainSnapshot()!!
        assertTrue(second.updatedAt >= first.updatedAt)
        assertTrue(second.listenedMs <= second.updatedAt - second.startedAt + 1_000L)
        assertEquals(second.days.values.sum(), second.listenedMs)
    }

    @Test
    fun pinnedClientsAreCachedPerPinAndUseModernTlsOnly() {
        val base = OkHttpClient()
        val pin = "A".repeat(43) + "="
        val first = PinnedTls.pinnedClient(base, pin)
        val second = PinnedTls.pinnedClient(base, pin)
        assertSame(first.client, second.client)
        val specs = first.client.connectionSpecs
        assertEquals(1, specs.size)
        assertEquals(okhttp3.ConnectionSpec.MODERN_TLS, specs.single())
    }
}

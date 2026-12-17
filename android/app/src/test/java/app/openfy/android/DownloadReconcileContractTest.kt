package app.openfy.android

import app.openfy.android.data.DiagnosticsLog
import app.openfy.android.data.DownloadRow
import app.openfy.android.data.Song
import app.openfy.android.downloads.reconcileOfflineFlags
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

class DownloadReconcileContractTest {

    private fun ytSong(id: String, offlineReady: Boolean) = Song(
        id = id,
        title = "Track $id",
        artist = "Artist",
        source = "youtube",
        offlineReady = offlineReady,
    )

    @Test
    fun failedCacheInitializationNeverClearsOfflineReadyFlags() = runBlocking {
        val updates = mutableListOf<Pair<String, Boolean>>()
        val outcome = reconcileOfflineFlags(
            checkCache = { throw IOException("SQLiteDatabaseLockedException: database is locked") },
            songs = listOf(
                ytSong("youtube:aaaaaaaaaaa", offlineReady = true),
                ytSong("youtube:bbbbbbbbbbb", offlineReady = true),
            ),
            downloads = listOf(
                DownloadRow("youtube:aaaaaaaaaaa", "ready", 4_000_000L, 4_000_000L),
                DownloadRow("youtube:bbbbbbbbbbb", "ready", 5_000_000L, 5_000_000L),
            ),
            cachedBytes = { _, _ -> 0L },
            setOfflineReady = { id, ready -> updates += id to ready },
        )

        assertNotNull(outcome.cacheError)
        assertTrue("offlineReady must not be touched when SimpleCache failed to initialize", updates.isEmpty())
        assertEquals(0, outcome.cleared)
        assertEquals(0, outcome.restored)
    }

    @Test
    fun healthyCacheRestoresPreviouslyClearedDownloadsAndClearsGenuinelyMissingOnes() = runBlocking {
        val updates = mutableMapOf<String, Boolean>()
        val outcome = reconcileOfflineFlags(
            checkCache = {},
            songs = listOf(
                ytSong("youtube:intact00001", offlineReady = true),
                ytSong("youtube:healed00002", offlineReady = false),
                ytSong("youtube:missing0003", offlineReady = true),
                Song(id = "local-1", title = "Local", source = "local", path = "/tmp/a.mp3", offlineReady = true),
            ),
            downloads = listOf(
                DownloadRow("youtube:intact00001", "ready", 3_000_000L, 3_000_000L),
                DownloadRow("youtube:healed00002", "ready", 4_500_000L, 4_500_000L),
                DownloadRow("youtube:missing0003", "ready", 2_000_000L, 2_000_000L),
            ),
            cachedBytes = { id, total ->
                when (id) {
                    "youtube:intact00001", "youtube:healed00002" -> total
                    else -> 0L
                }
            },
            setOfflineReady = { id, ready -> updates[id] = ready },
        )

        assertNull(outcome.cacheError)
        assertEquals(1, outcome.verified)
        assertEquals(1, outcome.restored)
        assertEquals(1, outcome.cleared)
        assertEquals(true, updates["youtube:healed00002"])
        assertEquals(false, updates["youtube:missing0003"])
        assertFalse("Intact song should not be needlessly rewritten", "youtube:intact00001" in updates)
        assertFalse("Local song should never be touched by YouTube reconciliation", "local-1" in updates)
    }

    @Test
    fun diagnosticsRedactsSignedUrlsAndBearerTokens() {
        val raw = "Failed opening https://rr3---sn-abc.googlevideo.com/videoplayback?expire=12345&sig=SECRET_SIG with Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig"
        val clean = DiagnosticsLog.redact(raw)
        assertFalse(clean.contains("googlevideo.com"))
        assertFalse(clean.contains("SECRET_SIG"))
        assertFalse(clean.contains("eyJhbGciOiJIUzI1NiJ9"))
        assertTrue(clean.contains("<redacted-googlevideo>"))
        assertTrue(clean.contains("Bearer <redacted>"))
    }
}

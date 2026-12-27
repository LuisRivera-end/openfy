package app.openfy.android

import app.openfy.android.playback.VideoRangeRetry
import app.openfy.android.playback.VideoStartGate
import app.openfy.android.playback.videoHoldMs
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VideoStartupTest {
    @Test fun onlyTheCurrentFrameCanReleaseBufferedAudioOnce() = runBlocking {
        val gate = VideoStartGate(this)
        val played = mutableListOf<String>()
        gate.arm("old") { played += "old" }
        gate.update(true, null)
        gate.arm("current") { played += "current" }
        gate.update(false, "current")
        gate.update(true, "old")
        assertTrue(played.isEmpty())
        gate.update(true, "current")
        gate.update(true, "current")
        gate.release()
        assertEquals(listOf("current"), played)
        assertFalse(gate.pending)
    }

    @Test fun audioFallbackStartsItsClockOnlyAfterBufferingAndHonorsCancellation() = runBlocking {
        val gate = VideoStartGate(this)
        var starts = 0
        gate.arm("slow") { starts++ }
        gate.update(false, null)
        delay(850)
        assertTrue(gate.pending)
        gate.update(true, null)
        delay(450)
        gate.update(true, null)
        assertEquals(0, starts)
        delay(450)
        assertEquals(1, starts)
        gate.arm("paused") { starts++ }
        gate.update(true, null)
        gate.cancel()
        gate.update(true, "paused")
        gate.release()
        assertEquals(1, starts)
    }

    @Test fun shortVideoLeadCanWaitWithoutDiscardingBufferedFrames() {
        assertEquals(500L, videoHoldMs(1.0, 1.5, 1f))
        assertEquals(250L, videoHoldMs(1.0, 1.5, 2f))
        assertEquals(0L, videoHoldMs(1.0, 0.0, 1f))
        assertEquals(0L, videoHoldMs(1.0, 4.0, 1f))
        assertEquals(0L, videoHoldMs(0.0, 0.4, 1f))
    }

    @Test fun rangeRetriesAreBoundedAndRenewOnlyOnce() {
        val retry = VideoRangeRetry()
        assertEquals(VideoRangeRetry.Attempt(false, 50), retry.next(null))
        assertEquals(VideoRangeRetry.Attempt(true, 100), retry.next(503))
        retry.markRenewed()
        assertEquals(VideoRangeRetry.Attempt(false, 200), retry.next(408))
        assertEquals(VideoRangeRetry.Attempt(false, 400), retry.next(null))
        assertNull(retry.next(500))
    }

    @Test fun expiredUrlsRenewImmediatelyAndPermanentErrorsDoNotRetry() {
        for (status in listOf(401, 403, 410)) {
            val retry = VideoRangeRetry()
            assertEquals(VideoRangeRetry.Attempt(true, 0), retry.next(status))
            retry.markRenewed()
            assertNull(retry.next(status))
        }
        for (status in listOf(400, 404, 416, 429)) assertNull(VideoRangeRetry().next(status))
    }
}

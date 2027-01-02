package app.openfy.android

import app.openfy.android.sync.TELEMETRY_BACKGROUND_MS
import app.openfy.android.sync.telemetrySyncDelayMs
import app.openfy.android.ui.MotionCadence
import org.junit.Assert.*
import org.junit.Test

class BackgroundCostTest {
    @Test fun listeningIsGroupedOnlyWhilePlayingInTheBackground() {
        assertEquals(0L, telemetrySyncDelayMs(foreground = true, playing = true, sinceExchangeMs = 0))
        assertEquals(0L, telemetrySyncDelayMs(foreground = false, playing = false, sinceExchangeMs = 0))
        assertEquals(TELEMETRY_BACKGROUND_MS, telemetrySyncDelayMs(foreground = false, playing = true, sinceExchangeMs = 0))
        assertEquals(TELEMETRY_BACKGROUND_MS - 15_000, telemetrySyncDelayMs(false, true, 15_000))
        assertEquals(0L, telemetrySyncDelayMs(false, true, TELEMETRY_BACKGROUND_MS * 2))
    }

    /** Two animations that start on different vsyncs must end up moving in the same frames, near 30 per second. */
    @Test fun animationsShareTheirFrames() {
        for (hz in listOf(60, 90, 120, 144)) {
            val cadence = MotionCadence()
            val drawn = sortedSetOf<Long>()
            var first = 0
            var second = 0
            for (vsync in 0 until hz * 2) {
                val time = 1_000_000_000L + vsync * 1_000_000_000L / hz + if (vsync % 2 == 0) 0 else 200_000
                if (cadence.due(time)) { first++; drawn += time }
                if (vsync > 0 && cadence.due(time)) { second++; drawn += time }
            }
            assertEquals(first, drawn.size)
            assertTrue("$hz Hz: $second of $first", first - second <= 1)
            assertTrue("$hz Hz: ${drawn.size}", drawn.size in 57..62)
        }
    }

    @Test fun waitsForTheNextSharedFrameInsteadOfEveryVsync() {
        val cadence = MotionCadence()
        assertEquals(0L, cadence.waitMs(5_000_000_000L))
        assertTrue(cadence.due(5_000_000_000L))
        assertEquals(23L, cadence.waitMs(5_003_000_000L))
        assertEquals(0L, cadence.waitMs(5_040_000_000L))
    }
}

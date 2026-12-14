package app.openfy.android

import app.openfy.android.ui.SwipeDirection
import app.openfy.android.ui.SwipeResistance
import app.openfy.android.ui.SwipeThresholdTracker
import app.openfy.android.ui.mapSwipeOffsetPx
import app.openfy.android.ui.swipeCrossedDirection
import app.openfy.android.ui.swipeDirectionForOffset
import app.openfy.android.ui.swipeMaxOffsetPx
import app.openfy.android.ui.swipeMaxRawDragPx
import app.openfy.android.ui.swipeThresholdPx
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SwipeActionRowTest {

    @Test
    fun thresholdUsesThirtyPercentOrMaxCap() {
        // Narrow row: 30% of 240 px = 72 px (< 96 px cap)
        assertEquals(72f, swipeThresholdPx(rowWidthPx = 240f, maxThresholdPx = 96f), 0.001f)
        // Wide row: 30% of 400 px = 120 px (> 96 px cap) -> capped at 96 px
        assertEquals(96f, swipeThresholdPx(rowWidthPx = 400f, maxThresholdPx = 96f), 0.001f)
        // Fallback when row width has not been measured yet
        assertEquals(96f, swipeThresholdPx(rowWidthPx = 0f, maxThresholdPx = 96f), 0.001f)
    }

    @Test
    fun offsetFollowsOneToOneUpToThresholdThenRubberBandsAndCaps() {
        val width = 400f
        val maxThreshold = 96f
        val threshold = swipeThresholdPx(width, maxThreshold) // 96f
        val maxOffset = swipeMaxOffsetPx(width) // 180f (45% of 400)

        assertEquals(180f, maxOffset, 0.001f)
        // 1:1 up to threshold
        assertEquals(0f, mapSwipeOffsetPx(0f, width, maxThreshold), 0.001f)
        assertEquals(40f, mapSwipeOffsetPx(40f, width, maxThreshold), 0.001f)
        assertEquals(-40f, mapSwipeOffsetPx(-40f, width, maxThreshold), 0.001f)
        assertEquals(threshold, mapSwipeOffsetPx(threshold, width, maxThreshold), 0.001f)
        assertEquals(-threshold, mapSwipeOffsetPx(-threshold, width, maxThreshold), 0.001f)

        // Beyond threshold: 0.35x resistance
        val expectedPast = threshold + 100f * SwipeResistance // 96 + 35 = 131
        assertEquals(expectedPast, mapSwipeOffsetPx(threshold + 100f, width, maxThreshold), 0.001f)
        assertEquals(-expectedPast, mapSwipeOffsetPx(-(threshold + 100f), width, maxThreshold), 0.001f)

        // Capped at 45% of row width
        assertEquals(maxOffset, mapSwipeOffsetPx(1000f, width, maxThreshold), 0.001f)
        assertEquals(-maxOffset, mapSwipeOffsetPx(-1000f, width, maxThreshold), 0.001f)

        // Max raw drag maps exactly to max offset (no reverse dead zone)
        val maxRaw = swipeMaxRawDragPx(width, maxThreshold)
        assertEquals(maxOffset, mapSwipeOffsetPx(maxRaw, width, maxThreshold), 0.01f)
    }

    @Test
    fun directionAndThresholdCrossingMirrorInRtl() {
        val threshold = 96f

        // LTR: right (+) = Queue, left (-) = Secondary
        assertEquals(SwipeDirection.None, swipeDirectionForOffset(0f, isRtl = false))
        assertEquals(SwipeDirection.Queue, swipeDirectionForOffset(50f, isRtl = false))
        assertEquals(SwipeDirection.Secondary, swipeDirectionForOffset(-50f, isRtl = false))

        assertEquals(SwipeDirection.None, swipeCrossedDirection(95.9f, threshold, isRtl = false))
        assertEquals(SwipeDirection.Queue, swipeCrossedDirection(96f, threshold, isRtl = false))
        assertEquals(SwipeDirection.Secondary, swipeCrossedDirection(-96f, threshold, isRtl = false))

        // RTL: left (-) = Queue, right (+) = Secondary
        assertEquals(SwipeDirection.Queue, swipeDirectionForOffset(-50f, isRtl = true))
        assertEquals(SwipeDirection.Secondary, swipeDirectionForOffset(50f, isRtl = true))

        assertEquals(SwipeDirection.None, swipeCrossedDirection(-95.9f, threshold, isRtl = true))
        assertEquals(SwipeDirection.Queue, swipeCrossedDirection(-96f, threshold, isRtl = true))
        assertEquals(SwipeDirection.Secondary, swipeCrossedDirection(96f, threshold, isRtl = true))
    }

    @Test
    fun thresholdTrackerFiresOncePerCrossing() {
        val tracker = SwipeThresholdTracker()

        assertFalse(tracker.update(SwipeDirection.None))
        assertTrue(tracker.update(SwipeDirection.Queue))
        // Staying past threshold does not re-fire
        assertFalse(tracker.update(SwipeDirection.Queue))
        assertEquals(SwipeDirection.Queue, tracker.crossed)

        // Pulling back below threshold does not fire
        assertFalse(tracker.update(SwipeDirection.None))
        assertEquals(SwipeDirection.None, tracker.crossed)

        // Crossing again fires once
        assertTrue(tracker.update(SwipeDirection.Queue))
        // Swinging directly to the other threshold fires once
        assertTrue(tracker.update(SwipeDirection.Secondary))
        assertFalse(tracker.update(SwipeDirection.Secondary))

        tracker.reset()
        assertEquals(SwipeDirection.None, tracker.crossed)
        assertTrue(tracker.update(SwipeDirection.Secondary))
    }
}

package app.openfy.android

import androidx.compose.ui.geometry.Offset
import app.openfy.android.ui.exceedsPressSlop
import app.openfy.android.ui.SwipeChipVisibleProgress
import app.openfy.android.ui.SwipeDirection
import app.openfy.android.ui.SwipeThresholdTracker
import app.openfy.android.ui.swipeChipAvailableWidthPx
import app.openfy.android.ui.swipeChipShowsLabel
import app.openfy.android.ui.swipeChipVisible
import app.openfy.android.ui.swipeCrossedDirection
import app.openfy.android.ui.swipeDirectionForOffset
import app.openfy.android.ui.swipeProgress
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
    fun progressNormalizesAndClampsBetweenZeroAndOne() {
        val threshold = 96f
        assertEquals(0f, swipeProgress(0f, threshold), 0.001f)
        assertEquals(0.25f, swipeProgress(24f, threshold), 0.001f)
        assertEquals(0.25f, swipeProgress(-24f, threshold), 0.001f)
        assertEquals(0.5f, swipeProgress(48f, threshold), 0.001f)
        assertEquals(1f, swipeProgress(96f, threshold), 0.001f)
        assertEquals(1f, swipeProgress(-96f, threshold), 0.001f)
        // Clamped past threshold in both directions
        assertEquals(1f, swipeProgress(180f, threshold), 0.001f)
        assertEquals(1f, swipeProgress(-180f, threshold), 0.001f)
        // Safe against zero/negative threshold
        assertEquals(1f, swipeProgress(10f, 0f), 0.001f)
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
    fun chipAvailableWidthRespectsMeasuredTextEndAndFallsBackToIconOnly() {
        // Short title leaves 160 px free after text -> full label chip (148 px) fits cleanly.
        val shortTitleAvailable = swipeChipAvailableWidthPx(
            rowWidthPx = 360f,
            contentTextEndPx = 200f,
            minTrailingSlotPx = 48f,
        )
        assertEquals(160f, shortTitleAvailable, 0.001f)
        assertTrue(swipeChipShowsLabel(fullChipWidthPx = 148f, availableChipWidthPx = shortTitleAvailable))

        // Long title extends past row width -> available space collapses to trailing slot (48 px).
        val longTitleAvailable = swipeChipAvailableWidthPx(
            rowWidthPx = 360f,
            contentTextEndPx = 380f,
            minTrailingSlotPx = 48f,
        )
        assertEquals(48f, longTitleAvailable, 0.001f)
        assertFalse(swipeChipShowsLabel(fullChipWidthPx = 148f, availableChipWidthPx = longTitleAvailable))

        // Unmeasured row falls back to minimum trailing slot.
        assertEquals(
            48f,
            swipeChipAvailableWidthPx(rowWidthPx = 0f, contentTextEndPx = 120f, minTrailingSlotPx = 48f),
            0.001f,
        )
    }

    @Test
    fun chipVisibilityWaitsUntilMinimumProgress() {
        assertFalse(swipeChipVisible(0f, swiping = true))
        assertFalse(swipeChipVisible(0.05f, swiping = true))
        assertFalse(swipeChipVisible(SwipeChipVisibleProgress - 0.001f, swiping = true))
        assertTrue(swipeChipVisible(SwipeChipVisibleProgress, swiping = true))
        assertTrue(swipeChipVisible(0.5f, swiping = true))
        assertTrue(swipeChipVisible(1f, swiping = true))
    }

    @Test
    fun chipDisappearsWhileSweepStillHasFullProgressAfterRelease() {
        assertFalse(swipeChipVisible(1f, swiping = false))
    }

    @Test
    fun pressSlopUsesDistanceFromDownInAnyDirection() {
        val down = Offset(100f, 200f)
        assertFalse(exceedsPressSlop(down, down, 10f))
        assertFalse(exceedsPressSlop(down, Offset(106f, 208f), 10f))
        assertTrue(exceedsPressSlop(down, Offset(108f, 208f), 10f))
        assertTrue(exceedsPressSlop(down, Offset(89f, 200f), 10f))
        assertTrue(exceedsPressSlop(down, Offset(111f, 200f), 10f))
        assertTrue(exceedsPressSlop(down, Offset(100f, 189f), 10f))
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

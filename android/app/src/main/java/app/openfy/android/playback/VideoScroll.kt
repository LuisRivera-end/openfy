package app.openfy.android.playback

import kotlin.math.roundToInt

/**
 * Shared continuous video-scroll rules (YouTube-style fullscreen scroll).
 * Mirrored in `shared/utils/video-scroll.ts` and `desktop/Openfy.Core/VideoScroll.cs`,
 * pinned by `tests/fixtures/video-scroll-contract.json`.
 */
object VideoScroll {
    /** Fraction of the viewport height scrolled before the queue section is considered revealed. */
    const val REVEAL_THRESHOLD_RATIO = 0.08

    /** Minimum scroll threshold in pixels before the queue section is considered revealed. */
    const val REVEAL_MIN_PX = 24

    /** Target fraction of the viewport height scrolled when revealing the queue programmatically. */
    const val REVEAL_TARGET_RATIO = 0.62

    /** Minimum container width (px or dp) required for a 2-column video queue grid. */
    const val TWO_COLUMN_MIN_WIDTH = 520

    /** Minimum container width (px or dp) required for a 3-column video queue grid. */
    const val THREE_COLUMN_MIN_WIDTH = 900

    /** Normalized scroll progress through the fullscreen hero viewport in `[0.0, 1.0]`. */
    fun progress(scrollOffset: Double, viewportHeight: Double): Double {
        if (!scrollOffset.isFinite() || !viewportHeight.isFinite() || viewportHeight <= 0.0 || scrollOffset <= 0.0) {
            return 0.0
        }
        val ratio = scrollOffset / viewportHeight
        return if (ratio >= 1.0) 1.0 else ratio
    }

    /** Minimum scroll offset before the queue section is considered revealed. */
    fun revealThreshold(viewportHeight: Double): Int {
        if (!viewportHeight.isFinite() || viewportHeight <= 0.0) {
            return REVEAL_MIN_PX
        }
        return maxOf(REVEAL_MIN_PX, (viewportHeight * REVEAL_THRESHOLD_RATIO).roundToInt())
    }

    /** Returns `true` once the user has scrolled far enough down to reveal the video queue below the hero. */
    fun isRevealed(scrollOffset: Double, viewportHeight: Double): Boolean {
        if (!scrollOffset.isFinite() || scrollOffset <= 0.0) return false
        return scrollOffset >= revealThreshold(viewportHeight)
    }

    /** Target scroll offset when clicking the chevron or queue button from fullscreen video. */
    fun revealOffset(viewportHeight: Double): Int {
        if (!viewportHeight.isFinite() || viewportHeight <= 0.0) return 0
        return (viewportHeight * REVEAL_TARGET_RATIO).roundToInt()
    }

    /** Target scroll offset when toggling the queue button or chevron: reveals queue or returns to top. */
    fun toggleTarget(scrollOffset: Double, viewportHeight: Double): Int =
        if (isRevealed(scrollOffset, viewportHeight)) 0 else revealOffset(viewportHeight)

    /** Responsive 16:9 video queue grid column count for a given container width (px or dp). */
    fun gridColumns(containerWidth: Double): Int {
        if (!containerWidth.isFinite() || containerWidth < TWO_COLUMN_MIN_WIDTH) return 1
        if (containerWidth < THREE_COLUMN_MIN_WIDTH) return 2
        return 3
    }
}

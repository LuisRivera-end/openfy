package app.openfy.android

import app.openfy.android.ui.MixCrossSceneController
import app.openfy.android.ui.MixLayoutPref
import app.openfy.android.ui.MixLayoutSnapshot
import app.openfy.android.ui.MixScene
import app.openfy.android.ui.mixBridgeMetrics
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MixCrossSceneLayoutTest {
    @Test
    fun mixLayoutPreferenceKeyAndSanitization() {
        assertEquals("mix_layout", MixLayoutPref.name)
        assertEquals(MixScene.Arrangement.Pair, MixScene.parseArrangement(null))
        assertEquals(MixScene.Arrangement.Pair, MixScene.parseArrangement(""))
        assertEquals(MixScene.Arrangement.Pair, MixScene.parseArrangement("unknown"))
        assertEquals(MixScene.Arrangement.Pair, MixScene.parseArrangement("pair"))
        assertEquals(MixScene.Arrangement.Diagonal, MixScene.parseArrangement("diagonal"))
        assertEquals(MixScene.Arrangement.Diagonal, MixScene.parseArrangement(" DIAGONAL "))
        assertEquals(MixScene.Arrangement.Stacked, MixScene.parseArrangement("stacked"))
        assertEquals(MixScene.Arrangement.Stacked, MixScene.parseArrangement("Stacked"))
    }

    @Test
    fun bridgeMetricsFitInsideEveryArrangementAndOrientation() {
        val portraitStage = MixScene.Box(x = 24.0, y = 72.0, width = 364.0, height = 560.0)
        val landscapeStage = MixScene.Box(x = 20.0, y = 58.0, width = 800.0, height = 300.0)
        val cases = listOf(
            Triple(true, portraitStage, 412.0),
            Triple(false, landscapeStage, 840.0)
        )
        for (arrangement in MixScene.Arrangement.entries) {
            for ((portrait, stage, vw) in cases) {
                val layout = MixScene.arrange(arrangement, portrait, stage, vw)
                val pad = if (arrangement == MixScene.Arrangement.Pair && !portrait) 12.0 else 0.0
                val width = (layout.bridge.width - pad * 2.0).coerceAtLeast(40.0)
                val height = layout.bridge.height.coerceAtLeast(1.0)
                val metrics = mixBridgeMetrics(width, height, portrait, longFigure = false)
                assertTrue(
                    "Bridge content (${metrics.totalHeightDp} dp) must fit inside bridge height ($height dp) for $arrangement portrait=$portrait",
                    metrics.totalHeightDp <= height.toFloat()
                )
            }
        }
    }

    @Test
    fun diagonalDepthRelayFlipsIncomingInFrontAtMidpoint() {
        val stage = MixScene.Box(x = 24.0, y = 72.0, width = 364.0, height = 560.0)
        val slot = MixScene.Box(x = 66.0, y = 140.0, width = 280.0, height = 280.0)
        val vw = 412.0
        val desc = MixScene.MixDescription(
            label = "crossfade",
            figure = MixScene.MixFigure(kind = "seconds"),
            note = MixScene.MixNote(kind = "crossfade"),
            countdown = true
        )

        val controller = MixCrossSceneController()
        controller.activeArrangement = MixScene.Arrangement.Diagonal
        val layout = MixScene.arrange(MixScene.Arrangement.Diagonal, portrait = true, stage = stage, viewportWidth = vw)
        val snapshot = MixLayoutSnapshot(slot, stage, vw, layout, density = 3f, portrait = true, arrangement = MixScene.Arrangement.Diagonal)
        controller.layoutSnapshot = snapshot

        // Start of mix: outgoing is louder, so incomingInFront must be false.
        controller.stepSceneFrame(frameNanos = 1_000_000_000L, durationSec = 6.0, estimateSec = 0.0, desc = desc, fallbackSnapshot = snapshot)
        assertFalse(controller.incomingInFront)

        // Advance past midpoint (t = 3.5s / 6.0s): incoming becomes louder, so incomingInFront flips to true.
        controller.lastClock = 3.5
        controller.stepSceneFrame(frameNanos = 1_016_000_000L, durationSec = 6.0, estimateSec = 3.6, desc = desc, fallbackSnapshot = snapshot)
        assertTrue(controller.incomingInFront)

        // Non-diagonal arrangements keep incomingInFront false.
        controller.restoreImmediate()
        controller.activeArrangement = MixScene.Arrangement.Stacked
        val stackedLayout = MixScene.arrange(MixScene.Arrangement.Stacked, portrait = true, stage = stage, viewportWidth = vw)
        val stackedSnapshot = MixLayoutSnapshot(slot, stage, vw, stackedLayout, density = 3f, portrait = true, arrangement = MixScene.Arrangement.Stacked)
        controller.layoutSnapshot = stackedSnapshot
        controller.lastClock = 4.0
        controller.stepSceneFrame(frameNanos = 2_000_000_000L, durationSec = 6.0, estimateSec = 4.1, desc = desc, fallbackSnapshot = stackedSnapshot)
        assertFalse(controller.incomingInFront)
    }
}

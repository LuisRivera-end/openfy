package app.openfy.android

import app.openfy.android.playback.EndingListener
import app.openfy.android.playback.LevelMeter
import app.openfy.android.playback.TrackMixAnalysis
import app.openfy.android.playback.TransitionMode
import app.openfy.android.playback.TransitionTrackInput
import app.openfy.android.playback.computeTransitionPlan
import app.openfy.android.playback.mixLogLine
import org.junit.Assert.*
import org.junit.Test

class MixLevelsTests {
    @Test
    fun measuresOneLevelEveryTenthOfASecondAndDropsWhatNobodyReads() {
        val meter = LevelMeter()
        val second = DoubleArray(48_000 * 2) { if (it % 2 == 0) 0.5 else -0.5 }
        meter.add(second, 48_000, 2, 48_000)
        repeat(10) { assertEquals(0.5, meter.next(), 1e-9) }
        assertTrue(meter.next().isNaN())
        repeat(40) { meter.add(second, 48_000, 2, 48_000) }
        var count = 0
        while (!meter.next().isNaN()) count++
        assertEquals(256, count)
        meter.add(DoubleArray(48_000 * 2), 48_000, 2, 48_000)
        assertEquals(0.0, meter.next(), 0.0)
    }

    /** Plays [levels], one every 0.1 s, read every 0.2 s; returns the position where the listener asked for the next song. */
    private fun fires(duration: Double, from: Double = 0.0, listener: EndingListener = EndingListener(), key: String = "a", level: (Double) -> Double): Double? {
        var tick = 0
        while (from + tick * 0.2 < duration) {
            val position = from + tick * 0.2
            val pending = ArrayDeque(listOf(level(position), level(position + 0.1)))
            if (listener.poll(key, duration, position) { pending.removeFirstOrNull() ?: Double.NaN }) return position
            tick++
        }
        return null
    }

    @Test
    fun asksForTheNextSongAfterTheSoundIsGoneButNeverBefore() {
        val quietAt = 170.0
        val at = fires(180.0) { if (it < quietAt) 0.2 else 0.004 }!!
        assertTrue("$at", at in quietAt + 1.0..quietAt + 2.4)
        assertNull(fires(180.0) { 0.2 })
    }

    @Test
    fun forgetsTheEndingAfterASeekOrAnotherSong() {
        val listener = EndingListener()
        assertNotNull(fires(180.0, listener = listener) { if (it < 170) 0.2 else 0.004 })
        assertFalse(listener.poll("a", 180.0, 60.0) { Double.NaN })
        assertNotNull(fires(180.0, from = 60.0, listener = listener) { if (it < 170) 0.2 else 0.004 })
        assertFalse(listener.poll("b", 200.0, 0.0) { Double.NaN })
        assertEquals(0.0, listener.level, 0.0)
    }

    @Test
    fun theLogLineHasNumbersAndNoSongData() {
        val plan = computeTransitionPlan(
            TransitionTrackInput(180.0, TrackMixAnalysis(120.0, 0, "8A", outroBpm = 121.456, outroGridConfidence = 0.7)),
            TransitionTrackInput(200.0, null), TransitionMode.Automix, 6.0, true, false,
        )
        val line = mixLogLine(plan, TrackMixAnalysis(120.0, 0, "8A", outroBpm = 121.456, outroGridConfidence = 0.7), null, 0.0123, 0.1)
        assertTrue(line, line.startsWith("mix.transition kind=crossfade reason="))
        assertTrue(line, "lateMs=12.3 outgoingLevelDb=-20.0 rate=1.0 outgoingBpm=121.46 incomingBpm=- outgoingConfidence=0.7 incomingConfidence=-" in line)
    }
}

package app.openfy.android

import androidx.media3.common.Player
import app.openfy.android.playback.SleepTimer
import app.openfy.android.playback.SleepTimerState
import app.openfy.android.playback.SleepTimerStore
import org.junit.Assert.*
import org.junit.Test

class SleepTimerTest {
    @Test fun presetsAndWallClock() {
        assertEquals(listOf(5, 15, 30, 45, 60), SleepTimer.options)
        val timer = SleepTimerState.At(1_800_000L, 30)
        assertEquals(900_000L, timer.remaining(900_000L))
        assertEquals(30, timer.minutes)
        assertEquals(0L, timer.remaining(1_800_001L))
        assertEquals(1_799_000L, timer.remaining(1_000L))
        assertNull(SleepTimerState.Off.remaining(0))
        assertNull(SleepTimerState.EndOfTrack.remaining(0))
    }

    @Test fun countdownRoundsUpAndPadsClockFields() {
        assertEquals("0:00", SleepTimer.formatRemaining(-1))
        assertEquals("0:01", SleepTimer.formatRemaining(1))
        assertEquals("5:03", SleepTimer.formatRemaining(303_000))
        assertEquals("59:59", SleepTimer.formatRemaining(3_599_000))
        assertEquals("1:00:00", SleepTimer.formatRemaining(3_600_000))
        assertEquals("2:01:09", SleepTimer.formatRemaining(7_269_000))
    }

    @Test fun fadeIsLinearAndClamped() {
        assertEquals(3000L, SleepTimer.FadeDurationMs)
        fun gain(ms: Long) = SleepTimer.fadeGain(ms, SleepTimer.FadeDurationMs, 0.2f)
        assertEquals(0.2f, gain(-10), 0f)
        assertEquals(0.15f, gain(750), 0.00001f)
        assertEquals(0.1f, gain(1500), 0f)
        assertEquals(0f, gain(3000), 0f)
        assertEquals(0f, gain(3100), 0f)
        assertEquals(0f, SleepTimer.fadeGain(0, 0, 1f), 0f)
    }

    @Test fun focusLossKeepsExpiryButExplicitPausesCancelIt() {
        assertFalse(SleepTimer.cancelsFadeOnPause(Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS, false))
        assertFalse(SleepTimer.cancelsFadeOnPause(Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST, true))
        assertFalse(SleepTimer.cancelsFadeOnPause(Player.PLAY_WHEN_READY_CHANGE_REASON_END_OF_MEDIA_ITEM, false))
        assertTrue(SleepTimer.cancelsFadeOnPause(Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST, false))
        assertTrue(SleepTimer.cancelsFadeOnPause(Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_BECOMING_NOISY, true))
        assertTrue(SleepTimer.cancelsFadeOnPause(Player.PLAY_WHEN_READY_CHANGE_REASON_REMOTE, false))
    }

    @Test fun duckingAndRegainingFocusPreserveFadeProgress() {
        val half = SleepTimer.fadeGain(1500, SleepTimer.FadeDurationMs, 1f)
        assertEquals(0.1f, SleepTimer.focusGain(true, half), 0f)
        assertEquals(0.5f, SleepTimer.focusGain(false, half), 0f)
        assertEquals(0.2f, SleepTimer.focusGain(true, 1f), 0f)
        assertEquals(0f, SleepTimer.focusGain(false, 0f), 0f)
    }

    @Test fun onlyEndOfTrackPreventsAdvance() {
        assertFalse(SleepTimer.shouldPauseInsteadOfAdvance(SleepTimerState.Off))
        assertFalse(SleepTimer.shouldPauseInsteadOfAdvance(SleepTimerState.At(0)))
        assertTrue(SleepTimer.shouldPauseInsteadOfAdvance(SleepTimerState.EndOfTrack))
    }

    @Test fun staleExpiryCannotCancelReplacement() {
        val old = SleepTimerState.At(1234)
        try {
            SleepTimerStore.set(old)
            SleepTimerStore.set(SleepTimerState.EndOfTrack)
            assertFalse(SleepTimerStore.finish(old))
            assertEquals(SleepTimerState.EndOfTrack, SleepTimerStore.state.value)
            assertTrue(SleepTimerStore.finish(SleepTimerState.EndOfTrack))
            assertEquals(SleepTimerState.Off, SleepTimerStore.state.value)
        } finally {
            SleepTimerStore.set(SleepTimerState.Off)
        }
    }
}

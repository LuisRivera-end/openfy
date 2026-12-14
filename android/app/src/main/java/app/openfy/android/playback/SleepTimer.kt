package app.openfy.android.playback

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

sealed interface SleepTimerState {
    data object Off : SleepTimerState
    // Keep the original choice as the countdown passes shorter presets.
    data class At(val endEpochMillis: Long, val minutes: Int? = null) : SleepTimerState {
        override fun remaining(now: Long): Long = (endEpochMillis - now).coerceAtLeast(0L)
    }
    data object EndOfTrack : SleepTimerState

    fun remaining(now: Long): Long? = null
}

object SleepTimer {
    val options = listOf(5, 15, 30, 45, 60)
    const val FadeDurationMs = 3_000L

    fun formatRemaining(remainingMs: Long): String {
        val seconds = (remainingMs.coerceAtLeast(0) + 999) / 1000
        val minutes = seconds / 60
        val prefix = if (minutes >= 60) "${minutes / 60}:${(minutes % 60).toString().padStart(2, '0')}" else minutes.toString()
        return "$prefix:${(seconds % 60).toString().padStart(2, '0')}"
    }

    fun fadeGain(elapsedMs: Long, durationMs: Long, startGain: Float): Float =
        if (durationMs <= 0) 0f
        else startGain.coerceIn(0f, 1f) * (1f - elapsedMs.coerceIn(0, durationMs).toFloat() / durationMs)

    fun shouldPauseInsteadOfAdvance(state: SleepTimerState) = state == SleepTimerState.EndOfTrack
}

internal object SleepTimerStore {
    private val current = MutableStateFlow<SleepTimerState>(SleepTimerState.Off)
    val state = current.asStateFlow()

    fun set(timer: SleepTimerState) { current.value = timer }

    fun finish(timer: SleepTimerState) = current.compareAndSet(timer, SleepTimerState.Off)
}

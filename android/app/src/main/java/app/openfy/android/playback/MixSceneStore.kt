package app.openfy.android.playback

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.util.concurrent.atomic.AtomicLong

/**
 * Track snapshot exposed to the active mix scene while a dual-deck transition is running.
 */
data class MixSceneTrack(
    val mediaId: String,
    val title: String,
    val artist: String,
    val artwork: String?,
    val bpm: Double?,
    val camelot: String?,
)

/**
 * Immutable description of an active Crossfade or Automix transition.
 * Pure Kotlin (no Android imports) so timing math can be unit-tested on the JVM.
 */
data class MixSceneStart(
    val generation: Long,
    val startElapsedMs: Long,
    val durationMs: Long,
    val mode: TransitionMode,
    val planKind: TransitionKind,
    val outgoing: MixSceneTrack,
    val incoming: MixSceneTrack,
) {
    val durationSec: Double
        get() = durationMs.coerceAtLeast(0L) / 1000.0

    /** Seconds since start, clamped to [0, durationMs/1000]. */
    fun elapsedSec(nowElapsedMs: Long): Double {
        val maxSec = durationSec
        if (maxSec <= 0.0) return 0.0
        val rawSec = (nowElapsedMs - startElapsedMs) / 1000.0
        return rawSec.coerceIn(0.0, maxSec)
    }
}

/**
 * Process-wide singleton signaling active dual-deck mix transitions from [PlaybackService]
 * to UI observers via [StateFlow].
 */
object MixSceneStore {
    private val generationCounter = AtomicLong(0L)

    private val _scene = MutableStateFlow<MixSceneStart?>(null)
    val scene: StateFlow<MixSceneStart?> = _scene.asStateFlow()

    private val _mixesTransitions = MutableStateFlow(false)
    val mixesTransitions: StateFlow<Boolean> = _mixesTransitions.asStateFlow()

    fun start(
        startElapsedMs: Long,
        durationMs: Long,
        mode: TransitionMode,
        planKind: TransitionKind,
        outgoing: MixSceneTrack,
        incoming: MixSceneTrack,
    ): MixSceneStart {
        val next = MixSceneStart(
            generation = generationCounter.incrementAndGet(),
            startElapsedMs = startElapsedMs,
            durationMs = durationMs,
            mode = mode,
            planKind = planKind,
            outgoing = outgoing,
            incoming = incoming,
        )
        _scene.value = next
        return next
    }

    fun clear() {
        _scene.value = null
    }

    fun setMixesTransitions(value: Boolean) {
        _mixesTransitions.value = value
    }
}

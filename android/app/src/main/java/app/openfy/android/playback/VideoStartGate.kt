package app.openfy.android.playback

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Large backwards jumps are explicit seeks. Short leads can use the buffered frame. */
internal fun videoHoldMs(audioSec: Double, videoSec: Double, speed: Float): Long {
    val ahead = videoSec - audioSec
    if (ahead <= 0.4 || ahead > 2.0) return 0
    return (ahead * 1000.0 / speed).toLong()
}

/** Main-thread only. Start the deadline when audio is buffered, never during network setup. */
internal class VideoStartGate(private val scope: CoroutineScope) {
    private var start: (() -> Unit)? = null
    private var deadline: Job? = null
    private var target: String? = null
    val pending get() = start != null

    fun arm(videoId: String, play: () -> Unit) {
        cancel()
        target = videoId
        start = play
    }

    fun update(audioReady: Boolean, readyFrameId: String?) {
        if (!pending || !audioReady) return
        if (readyFrameId == target) release()
        else if (deadline == null) deadline = scope.launch {
            delay(800)
            release()
        }
    }

    fun release() {
        val action = start
        cancel()
        action?.invoke()
    }

    fun cancel() {
        deadline?.cancel()
        deadline = null
        start = null
        target = null
    }
}

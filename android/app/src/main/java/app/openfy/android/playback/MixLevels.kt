package app.openfy.android.playback

import java.util.concurrent.atomic.AtomicLong
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.sqrt

/**
 * RMS of the decoded song, before gains, every [MixConstants.ENDING_SAMPLE_MS] of audio. The audio thread writes and the
 * transition monitor reads; when nobody reads, new levels are dropped. No locks and no allocation while playing.
 */
class LevelMeter {
    private val values = DoubleArray(SIZE)
    private val written = AtomicLong(0L)
    private val read = AtomicLong(0L)
    private var sum = 0.0
    private var frames = 0

    /** False while the buffer is full because nobody reads it: [add] would drop every level. */
    val wanted: Boolean get() = written.get() - read.get() < SIZE

    fun add(samples: DoubleArray, frameCount: Int, channels: Int, sampleRate: Int) {
        if (!wanted) return
        val every = max(1, sampleRate * MixConstants.ENDING_SAMPLE_MS / 1000)
        var i = 0
        repeat(frameCount) {
            var energy = 0.0
            repeat(channels) {
                val s = samples[i++]
                energy += s * s
            }
            sum += energy / channels
            if (++frames >= every) {
                val at = written.get()
                if (at - read.get() < SIZE) {
                    values[(at % SIZE).toInt()] = sqrt(sum / frames)
                    written.set(at + 1)
                }
                sum = 0.0
                frames = 0
            }
        }
    }

    /** Next level, or NaN when there is none. */
    fun next(): Double {
        val at = read.get()
        if (at >= written.get()) return Double.NaN
        val value = values[(at % SIZE).toInt()]
        read.set(at + 1)
        return value
    }

    private companion object { const val SIZE = 256 }
}

/**
 * Feeds [EndingWatch] with the levels of the current song. The effects chain runs ahead of what is heard by the
 * AudioTrack buffer, so levels wait [LAG] samples: the fade must not start over a word that has not sounded yet.
 */
class EndingListener {
    private var watch: EndingWatch? = null
    private var song: Any? = null
    private val waiting = ArrayDeque<Double>()
    private var lastPosition = 0.0
    private var heard = false
    /** Last level already heard, or 0 when unknown. */
    var level = 0.0
        private set

    /** True once the current song went quiet near its end; it stays true until a seek or another song. */
    fun poll(songKey: String, durationSec: Double, positionSec: Double, nextLevel: () -> Double): Boolean {
        val key = songKey to durationSec
        if (watch == null || song != key) {
            watch = EndingWatch(durationSec)
            song = key
            heard = false
            level = 0.0
        } else if (abs(positionSec - lastPosition) > SEEK_SECONDS) {
            waiting.clear()
            heard = false
        }
        lastPosition = positionSec
        while (true) {
            val next = nextLevel()
            if (next.isNaN()) break
            waiting.addLast(next)
            if (waiting.size > LAG) {
                level = waiting.removeFirst()
                if (watch!!.sample(positionSec, level)) heard = true
            }
        }
        return heard
    }

    private companion object {
        const val LAG = 6
        const val SEEK_SECONDS = 1.5
    }
}

/** One line per mix for the diagnostics log: only numbers and reasons, never titles or addresses. */
fun mixLogLine(plan: TransitionPlan, outgoing: TrackMixAnalysis?, incoming: TrackMixAnalysis?, lateSec: Double, outgoingLevel: Double): String {
    fun number(value: Double?, digits: Int): String {
        if (value == null || !value.isFinite()) return "-"
        var scale = 1.0
        repeat(digits) { scale *= 10 }
        return (jsRound(value * scale) / scale).toString()
    }
    return listOf(
        "kind" to plan.kind.name.lowercase(),
        "reason" to plan.reason,
        "durationSec" to number(plan.durationSec, 2),
        "lateMs" to number(lateSec * 1000, 1),
        "outgoingLevelDb" to number(if (outgoingLevel > 0) 20 * log10(outgoingLevel) else null, 1),
        "rate" to number(plan.incomingInitialRate, 4),
        "outgoingBpm" to number(outgoing?.outroBpm ?: outgoing?.bpm, 2),
        "incomingBpm" to number(incoming?.introBpm ?: incoming?.bpm, 2),
        "outgoingConfidence" to number(outgoing?.outroGridConfidence, 2),
        "incomingConfidence" to number(incoming?.introGridConfidence, 2),
    ).joinToString(" ", "mix.transition ") { (name, value) -> "$name=$value" }
}

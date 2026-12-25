package app.openfy.android.playback

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.ln1p
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt

/**
 * Beat grid of one section of a song (its first or last ~45 s): exact tempo, and which beat starts the bar.
 * Twin of server/utils/mix-grid.ts, which explains the method; tests/fixtures/mix-grid-contract.json pins both.
 */
internal data class SectionGrid(val bpm: Double, val downbeatSec: Double, val confidence: Double)

private const val HOP = 128
private const val MIN_SECONDS = 12
private const val ZONE_SECONDS = 20
private const val PULSE_FLOOR = 0.5
private const val PULSE_SPAN = 1.0
private const val BAR_FLOOR = 0.5
private const val BAR_SPAN = 0.4
private const val SLOTS = 8
private val ONSET_BANDS = arrayOf(30.0 to 120.0, 120.0 to 650.0, 650.0 to 4000.0)
private val CUE_BANDS = arrayOf(30.0 to 110.0, 150.0 to 600.0, 700.0 to 4000.0, 5000.0 to 0.0)
private val BAR_WEIGHTS = arrayOf(
    doubleArrayOf(1.70, 0.22, -0.88, -0.17, -0.47, 0.27, -0.40, -0.27), // kick
    doubleArrayOf(1.53, -1.63, 0.33, 0.06, 0.03, 0.34, -0.33, -0.31), // low mids
    doubleArrayOf(0.00, 0.31, -0.33, 0.17, 0.21, 0.27, 0.00, -0.63), // mids
    doubleArrayOf(0.00, -0.28, -0.28, 0.24, 1.22, 0.08, -0.77, -0.22), // highs
    doubleArrayOf(0.41, -0.51, 0.37, -0.34, 0.18, -0.42, 0.42, -0.11), // snare body
    doubleArrayOf(0.32, -0.27, -0.39, -0.25, -0.06, -0.14, 0.19, 0.60), // chord change
    doubleArrayOf(0.39, 0.15, -0.25, -0.14, -0.16, -0.19, 0.26, -0.06), // bass note change
)
private val BACKBEAT_WEIGHTS = arrayOf(3 to 1.46, 2 to 0.84)

private fun FloatArray.safe(i: Int): Double = this[i].let { if (it.isFinite()) it.toDouble() else 0.0 }

private fun pole(hz: Double, sampleRate: Int) = 1 - exp(-2 * PI * hz / sampleRate)

private fun onsetFlux(samples: FloatArray, sampleRate: Int): DoubleArray {
    val frames = samples.size / HOP
    val flux = DoubleArray(frames)
    var sumSq = 0.0
    for (i in samples.indices) samples.safe(i).let { sumSq += it * it }
    val scale = 1 / max(1e-9, sqrt(sumSq / max(1, samples.size)))
    for ((from, to) in ONSET_BANDS) {
        val kLow = pole(from, sampleRate)
        val kHigh = pole(to, sampleRate)
        val energy = DoubleArray(frames)
        var a = 0.0
        var b = 0.0
        var c = 0.0
        for (i in 0 until frames * HOP) {
            a += kHigh * (samples.safe(i) * scale - a)
            b += kHigh * (a - b)
            c += kLow * (b - c)
            energy[i / HOP] += (b - c) * (b - c)
        }
        fun level(t: Int) = ln1p(30 * sqrt((energy[t] + energy[t - 1]) / (2 * HOP)))
        for (t in 4 until frames) flux[t] += max(0.0, level(t) - level(t - 2))
    }
    return flux
}

private class Onsets(flux: DoubleArray) {
    val smooth = DoubleArray(flux.size)
    val deviation: Double

    init {
        val n = flux.size
        var mean = 0.0
        for (value in flux) mean += value / n
        var variance = 0.0
        for (t in 2 until n - 2) {
            smooth[t] = (flux[t - 2] + 2 * flux[t - 1] + 3 * flux[t] + 2 * flux[t + 1] + flux[t + 2]) / 9 - mean
            variance += smooth[t] * smooth[t] / n
        }
        deviation = sqrt(variance + 1e-12)
    }

    /** Mean strength at `first`, `first + period`... before [end]. */
    fun score(first: Double, period: Double, end: Double): Double {
        var sum = 0.0
        var count = 0
        var x = first
        while (x < end) {
            val i = x.toInt()
            val f = x - i
            sum += smooth[i] * (1 - f) + smooth[i + 1] * f
            count++
            x += period
        }
        return if (count > 0) sum / count else 0.0
    }
}

private class GridFit(val bpm: Double, val phase: Double, val period: Double, val pulse: Double)

/** Joint search of period and phase around a known tempo: the grid that collects the most attacks. */
private fun fitGrid(onsets: Onsets, fps: Double, approxBpm: Double): GridFit {
    var bestScore = Double.NEGATIVE_INFINITY
    var bestBpm = approxBpm
    var bestPhase = 0.0
    fun scan(from: Double, to: Double, step: Double, phaseStep: Double, around: Double?) {
        var bpm = from
        while (bpm <= to) {
            val period = 60 * fps / bpm
            val hi = if (around == null) period else around + 6
            var phase = if (around == null) 0.0 else around - 6
            while (phase < hi) {
                val value = onsets.score(if (phase < 0) phase + period else phase, period, onsets.smooth.size - 1.0)
                if (value > bestScore) {
                    bestScore = value
                    bestBpm = bpm
                    bestPhase = phase
                }
                phase += phaseStep
            }
            bpm += step
        }
    }
    scan(approxBpm * 0.99, approxBpm * 1.01, approxBpm * 0.0005, 1.0, null)
    val coarse = bestBpm
    scan(coarse - approxBpm * 0.0005, coarse + approxBpm * 0.0005, approxBpm * 0.00005, 0.25, bestPhase)
    return GridFit(bestBpm, bestPhase, 60 * fps / bestBpm, bestScore / onsets.deviation)
}

/** Refits tempo and one known beat inside `from..to` (frames). The beat moves less than a fifth, so it keeps its identity. */
private fun refine(onsets: Onsets, fps: Double, bpm: Double, beat: Double, from: Double, to: Double): Pair<Double, Double> {
    var bestScore = Double.NEGATIVE_INFINITY
    var bestBpm = bpm
    var bestBeat = beat
    fun scan(centerBpm: Double, centerBeat: Double, span: Double, step: Double, move: Double, moveStep: Double) {
        var ratio = -span
        while (ratio <= span + 1e-9) {
            var shift = -move
            while (shift <= move) {
                val tempo = centerBpm * (1 + ratio)
                val anchor = centerBeat + shift
                val period = 60 * fps / tempo
                val value = onsets.score(anchor - floor((anchor - from) / period) * period, period, to)
                if (value > bestScore) {
                    bestScore = value
                    bestBpm = tempo
                    bestBeat = anchor
                }
                shift += moveStep
            }
            ratio += step
        }
    }
    scan(bpm, beat, 0.015, 0.001, 60 * fps / bpm / 5, 1.0)
    scan(bestBpm, bestBeat, 0.001, 0.0001, 1.0, 0.25)
    return bestBpm to bestBeat
}

/** Loudness per frame of one band. `to` 0 keeps everything above `from`. */
private fun bandLevel(samples: FloatArray, sampleRate: Int, from: Double, to: Double, frames: Int): DoubleArray {
    val kLow = pole(from, sampleRate)
    val kHigh = if (to > 0) pole(to, sampleRate) else 1.0
    val level = DoubleArray(frames)
    var a = 0.0
    var b = 0.0
    var c = 0.0
    var d = 0.0
    for (i in 0 until frames * HOP) {
        a += kHigh * (samples.safe(i) - a)
        b += kHigh * (a - b)
        c += kLow * (b - c)
        d += kLow * (b - c - d)
        val high = b - c - d
        level[i / HOP] += high * high
    }
    for (t in level.indices) level[t] = sqrt(level[t] / HOP)
    return level
}

/** The seven cues of [BAR_WEIGHTS] at every half beat. A change that cannot be measured is -1. */
private fun slotCues(samples: FloatArray, sampleRate: Int, slots: DoubleArray, half: Double, frames: Int): Array<DoubleArray> {
    val bands = CUE_BANDS.map { (from, to) -> bandLevel(samples, sampleRate, from, to, frames) }
    val mids = bands[2]
    val highs = bands[3]
    // Notes are read at a quarter of the rate: nothing above 900 Hz is needed.
    val rate = sampleRate / 4.0
    val slow = FloatArray(samples.size / 4) { i ->
        val sum = samples[4 * i].toDouble() + samples[4 * i + 1] + samples[4 * i + 2] + samples[4 * i + 3]
        if (sum.isFinite()) (sum / 4).toFloat() else 0f
    }
    val slotSamples = half * HOP / 4
    val window = jsRound(min(slotSamples * 1.7, rate * 0.5)).toInt()
    val back = jsRound(window / slotSamples).toInt()
    val hann = DoubleArray(window) { 0.5 - 0.5 * cos(2 * PI * (it + 0.5) / window) }
    fun notes(start: Int, from: Int, to: Int): DoubleArray? {
        if (start < 0 || start + window > slow.size) return null
        val chroma = DoubleArray(12)
        for (midi in from..to) {
            val coeff = 2 * cos(2 * PI * 440 * 2.0.pow((midi - 69) / 12.0) / rate)
            var s1 = 0.0
            var s2 = 0.0
            for (i in 0 until window) {
                val s0 = slow[start + i] * hann[i] + coeff * s1 - s2
                s2 = s1
                s1 = s0
            }
            chroma[midi % 12] += sqrt(max(0.0, s1 * s1 + s2 * s2 - coeff * s1 * s2))
        }
        val norm = sqrt(chroma.sumOf { it * it }).let { if (it > 0) it else 1.0 }
        for (c in chroma.indices) chroma[c] /= norm
        return chroma
    }
    val starts = IntArray(slots.size) { jsRound((slots[it] * HOP + 0.02 * sampleRate) / 4).toInt() }
    val chords = starts.map { notes(it, 50, 81) }
    val basses = starts.map { notes(it, 33, 50) }
    fun change(list: List<DoubleArray?>, i: Int): Double {
        val before = list.getOrNull(i - back)
        val after = list[i]
        if (before == null || after == null) return -1.0
        var dot = 0.0
        for (c in 0 until 12) dot += before[c] * after[c]
        return max(0.0, 1 - dot)
    }
    fun bright(t: Int) = if (t in 0 until frames) mids[t] + highs[t] else 0.0
    return Array(slots.size) { i ->
        val at = jsRound(slots[i]).toInt()
        val row = DoubleArray(BAR_WEIGHTS.size)
        for ((cue, level) in bands.withIndex()) {
            for (t in max(3, at - 3)..min(at + 4, frames - 1)) {
                row[cue] = max(row[cue], level[t] - min(level[t - 2], level[t - 3]))
            }
        }
        // A snare rings on after its attack; a hat or a chord attack does not.
        var ring = 0.0
        var before = 0.0
        for (t in at + 6 until at + 16) ring += bright(t)
        for (t in at - 10 until at - 2) before += bright(t)
        row[4] = max(0.0, ring / 10 - before / 8)
        row[5] = change(chords, i)
        row[6] = change(basses, i)
        row
    }
}

/** Mean of one cue at each slot of the bar, as a relative difference from the overall mean. */
private fun barProfile(cues: Array<DoubleArray>, cue: Int): DoubleArray {
    val sum = DoubleArray(SLOTS)
    val count = IntArray(SLOTS)
    for (i in cues.indices) {
        if (cues[i][cue] >= 0) {
            sum[i % SLOTS] += cues[i][cue]
            count[i % SLOTS]++
        }
    }
    var mean = 0.0
    for (k in 0 until SLOTS) {
        sum[k] /= max(1, count[k]).toDouble()
        mean += sum[k] / SLOTS
    }
    return DoubleArray(SLOTS) { if (mean > 1e-5) (sum[it] / mean - 1).coerceIn(-1.0, 4.0) else 0.0 }
}

/** The slot where the bar starts, and its probability among the eight. */
private fun firstSlot(cues: Array<DoubleArray>): Pair<Int, Double> {
    val profiles = Array(BAR_WEIGHTS.size) { barProfile(cues, it) }
    val scores = DoubleArray(SLOTS) { slot ->
        var score = 0.0
        for ((cue, weights) in BAR_WEIGHTS.withIndex()) {
            for (k in 0 until SLOTS) score += weights[k] * profiles[cue][(k + slot) % SLOTS]
        }
        for ((cue, weight) in BACKBEAT_WEIGHTS) {
            fun at(k: Int) = profiles[cue][(k + slot) % SLOTS]
            score += weight * (min(at(2), at(6)) - max(at(0), at(4)))
        }
        score
    }
    val best = scores.indices.maxBy { scores[it] }
    return best to 1 / scores.sumOf { exp(it - scores[best]) }
}

/** [atStart]: the songs overlap at the start of this section; otherwise at its end. */
internal fun fitSectionGrid(samples: FloatArray, sampleRate: Int, approxBpm: Double, atStart: Boolean): SectionGrid? {
    if (sampleRate <= 0 || !(approxBpm > 0) || samples.size < sampleRate * MIN_SECONDS) return null
    val flux = onsetFlux(samples, sampleRate)
    val fps = sampleRate.toDouble() / HOP
    val frames = flux.size
    val onsets = Onsets(flux)
    val grid = fitGrid(onsets, fps, approxBpm)
    val half = grid.period / 2
    val slots = generateSequence(grid.phase % half) { it + half }.takeWhile { it < frames - 1 }.toList().toDoubleArray()
    if (slots.size < 32) return null
    val (first, probability) = firstSlot(slotCues(samples, sampleRate, slots, half, frames))
    val pulse = ((grid.pulse - PULSE_FLOOR) / PULSE_SPAN).coerceIn(0.0, 1.0)
    val bar = ((probability - BAR_FLOOR) / BAR_SPAN).coerceIn(0.0, 1.0)
    val zone = min(frames.toDouble(), ZONE_SECONDS * fps)
    val from = if (atStart) 0.0 else frames - zone
    val to = min(from + zone, frames - 1.0)
    val middle = (from + to) / 2
    var downbeat = slots[first]
    for (i in first until slots.size step SLOTS) if (abs(slots[i] - middle) < abs(downbeat - middle)) downbeat = slots[i]
    val (bpm, beat) = refine(onsets, fps, grid.bpm, downbeat, from, to)
    return SectionGrid(
        bpm = jsRound(bpm * 100) / 100,
        downbeatSec = beat * HOP / sampleRate,
        confidence = jsRound(min(pulse, bar) * 1000) / 1000,
    )
}

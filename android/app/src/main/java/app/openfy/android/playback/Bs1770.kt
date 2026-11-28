package app.openfy.android.playback

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.tan

/**
 * ITU-R BS.1770-4 integrated loudness (K-weighting, 400 ms blocks with 75 % overlap, -70 LUFS absolute gate and -10 LU
 * relative gate) plus 4x oversampled true peak. The K-weighting filters use the standard 48 kHz design recomputed for the
 * file's own sample rate with the bilinear transform. Feed interleaved samples scaled to [-1, 1].
 */
class Bs1770Meter(val sampleRate: Int, val channels: Int) {
    private class Biquad(val b0: Double, val b1: Double, val b2: Double, val a1: Double, val a2: Double) {
        var z1 = 0.0; var z2 = 0.0
        fun process(x: Double): Double { val y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y }
    }

    private val weights = channelWeights(channels)
    private val shelf = Array(channels) { highShelf(sampleRate.toDouble()) }
    private val highPass = Array(channels) { rlbHighPass(sampleRate.toDouble()) }
    private val subBlockFrames = max(1, (sampleRate * 0.1).roundToInt())
    private val sumSquares = DoubleArray(channels)
    private var framesInSubBlock = 0
    private var subBlockPowers = DoubleArray(1024)
    private var subBlockCount = 0

    // True peak: 4 polyphase branches of 12 taps over a ring of the last 12 samples per channel.
    private val history = Array(channels) { DoubleArray(PHASE_TAPS) }
    private var historyHead = 0
    private var peak = 0.0

    fun add(interleaved: DoubleArray, frames: Int) {
        for (f in 0 until frames) {
            val base = f * channels
            for (c in 0 until channels) {
                val x = interleaved[base + c]
                val k = highPass[c].process(shelf[c].process(x))
                sumSquares[c] += k * k
                val ring = history[c]
                ring[historyHead] = x
            }
            for (c in 0 until channels) {
                val ring = history[c]
                for (phase in 0 until 4) {
                    var acc = 0.0
                    for (tap in 0 until PHASE_TAPS) acc += FIR[phase][tap] * ring[(historyHead - tap + PHASE_TAPS) % PHASE_TAPS]
                    val a = abs(acc)
                    if (a > peak) peak = a
                }
                val a = abs(ring[historyHead])
                if (a > peak) peak = a
            }
            historyHead = (historyHead + 1) % PHASE_TAPS
            if (++framesInSubBlock == subBlockFrames) closeSubBlock()
        }
    }

    private fun closeSubBlock() {
        var power = 0.0
        for (c in 0 until channels) { power += weights[c] * sumSquares[c] / subBlockFrames; sumSquares[c] = 0.0 }
        if (subBlockCount == subBlockPowers.size) subBlockPowers = subBlockPowers.copyOf(subBlockPowers.size * 2)
        subBlockPowers[subBlockCount++] = power
        framesInSubBlock = 0
    }

    /** Linear true peak seen so far. */
    val truePeakLinear get() = peak
    val truePeakDb get() = if (peak > 0) 20 * log10(peak) else Double.NEGATIVE_INFINITY

    /** Gated integrated loudness in LUFS, or null when the signal never rises above the absolute gate. */
    fun integratedLufs(): Double? {
        val blocks = subBlockCount - 3
        if (blocks <= 0) return null
        val powers = DoubleArray(blocks) { (subBlockPowers[it] + subBlockPowers[it + 1] + subBlockPowers[it + 2] + subBlockPowers[it + 3]) / 4 }
        fun lufs(power: Double) = -0.691 + 10 * log10(power)
        val absolute = powers.filter { it > 0 && lufs(it) > -70.0 }
        if (absolute.isEmpty()) return null
        val relativeGate = lufs(absolute.average()) - 10
        val gated = absolute.filter { lufs(it) > relativeGate }
        if (gated.isEmpty()) return null
        return lufs(gated.average())
    }

    companion object {
        private const val PHASE_TAPS = 12

        /** BS.1770 channel weights: surround channels +1.5 dB, LFE excluded. Order is the Android/MediaCodec order. */
        fun channelWeights(channels: Int): DoubleArray = when (channels) {
            1, 2, 3 -> DoubleArray(channels) { 1.0 }
            4 -> doubleArrayOf(1.0, 1.0, 1.41, 1.41)
            5 -> doubleArrayOf(1.0, 1.0, 1.0, 1.41, 1.41)
            6 -> doubleArrayOf(1.0, 1.0, 1.0, 0.0, 1.41, 1.41)
            else -> DoubleArray(channels) { if (it < 2) 1.0 else 1.0 }
        }

        private fun highShelf(fs: Double): Biquad {
            val f0 = 1681.9744509555319; val gain = 3.999843853973347; val q = 0.7071752369554196
            val k = tan(PI * f0 / fs)
            val vh = 10.0.pow(gain / 20); val vb = vh.pow(0.4996667741545416)
            val a0 = 1 + k / q + k * k
            return Biquad((vh + vb * k / q + k * k) / a0, 2 * (k * k - vh) / a0, (vh - vb * k / q + k * k) / a0,
                2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0)
        }

        private fun rlbHighPass(fs: Double): Biquad {
            val f0 = 38.13547087613982; val q = 0.5003270373253953
            val k = tan(PI * f0 / fs)
            val a0 = 1 + k / q + k * k
            return Biquad(1.0, -2.0, 1.0, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0)
        }

        /** 48-tap Blackman-Harris windowed sinc interpolator, split into 4 phases of 12 taps with unity DC gain per phase. */
        private val FIR: Array<DoubleArray> = run {
            val n = 4 * PHASE_TAPS
            val h = DoubleArray(n) { i ->
                val t = (i - (n - 1) / 2.0) / 4.0
                val sinc = if (t == 0.0) 1.0 else sin(PI * t) / (PI * t)
                val w = 0.35875 - 0.48829 * cos(2 * PI * i / (n - 1)) + 0.14128 * cos(4 * PI * i / (n - 1)) - 0.01168 * cos(6 * PI * i / (n - 1))
                sinc * w
            }
            Array(4) { phase ->
                val taps = DoubleArray(PHASE_TAPS) { h[4 * it + phase] }
                val sum = taps.sum()
                DoubleArray(PHASE_TAPS) { taps[it] / sum }
            }
        }
    }
}

package app.openfy.android.playback

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/** One media sink writes PCM, the visible stage consumes it at the audible media time. */
internal class SceneSpectrum {
    companion object {
        const val SIZE = 2048
        private const val SLOTS = 64
        @Volatile var active: SceneSpectrum? = null
        @Volatile var enabled = false
    }

    data class Bands(val bass: Double = 0.0, val mid: Double = 0.0, val high: Double = 0.0)
    private val silence = Bands()
    private val buffer = FloatArray(SIZE * SLOTS)
    private val times = LongArray(SLOTS)
    private val rates = IntArray(SLOTS)
    private val epochs = IntArray(SLOTS)
    @Volatile private var generation = 0
    @Volatile private var written = 0L
    @Volatile private var read = 0L
    private var startUs = 0L
    private var frames = 0L
    private var offset = 0
    private var lastTime = -1000L
    private var lastGeneration = -1
    private var last = silence

    private val hann = DoubleArray(SIZE) { 0.5 - 0.5 * cos(2 * PI * it / (SIZE - 1)) }
    private val cosTable = DoubleArray(SIZE / 2) { cos(2 * PI * it / SIZE) }
    private val sinTable = DoubleArray(SIZE / 2) { -sin(2 * PI * it / SIZE) }
    private val re = DoubleArray(SIZE)
    private val im = DoubleArray(SIZE)

    fun flush(positionOffsetUs: Long) {
        startUs = positionOffsetUs.coerceAtLeast(0L)
        frames = 0L
        offset = 0
        generation++
    }

    fun add(pcm: DoubleArray, count: Int, channels: Int, rate: Int, capture: Boolean) {
        if (!capture || rate <= 0) {
            frames += count
            offset = 0
            return
        }
        var pos = 0
        while (pos < count) {
            val at = written
            if (at - read >= SLOTS) {
                frames += count - pos
                offset = 0
                return
            }
            val slot = at.toInt() and (SLOTS - 1)
            val take = minOf(SIZE - offset, count - pos)
            for (i in 0 until take) {
                var sum = 0.0
                for (c in 0 until channels) sum += pcm[(pos + i) * channels + c]
                buffer[slot * SIZE + offset + i] = (sum / channels).toFloat()
            }
            pos += take
            frames += take
            offset += take
            if (offset == SIZE) {
                times[slot] = (startUs + frames * 1_000_000 / rate) / 1000
                rates[slot] = rate
                epochs[slot] = generation
                written = at + 1
                offset = 0
            }
        }
    }

    fun sample(positionMs: Long): Bands {
        val end = written
        val epoch = generation
        var at = read
        var selected = -1
        while (at < end) {
            val slot = at.toInt() and (SLOTS - 1)
            if (epochs[slot] == epoch) {
                val age = positionMs - times[slot]
                if (age < 0) break
                if (age < 180) selected = slot
            }
            at++
        }
        if (selected >= 0) {
            for (i in 0 until SIZE) re[i] = buffer[selected * SIZE + i] * hann[i]
            im.fill(0.0)
            fftInPlace(re, im, cosTable, sinTable)
            var bass = 0.0
            var mid = 0.0
            var high = 0.0
            for (bin in 1 until SIZE / 2) {
                val hz = bin.toDouble() * rates[selected] / SIZE
                val level = sqrt(re[bin] * re[bin] + im[bin] * im[bin]) / SIZE
                if (!level.isFinite()) continue
                if (hz < 250) bass += level else if (hz < 2500) mid += level else high += level
            }
            last = Bands(minOf(1.0, bass * 5), minOf(1.0, mid * 3), minOf(1.0, high * 2))
            lastTime = times[selected]
            lastGeneration = epoch
        }
        read = at
        return if (lastGeneration == generation && positionMs - lastTime in 0L..180L) last else silence
    }
}

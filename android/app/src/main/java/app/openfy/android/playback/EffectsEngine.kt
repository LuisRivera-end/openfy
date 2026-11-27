package app.openfy.android.playback

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.floor

/** Equalizer settings as the DSP consumes them: immutable, so one volatile reference swap is an atomic snapshot. */
class EqParams(val active: Boolean, val preampDb: Double, val gainsDb: DoubleArray) {
    companion object {
        val OFF = EqParams(false, 0.0, DoubleArray(Eq.BAND_COUNT))
        fun from(settings: AudioEffectsSettings): EqParams =
            if (settings.equalizerIsFlat) OFF else EqParams(true, settings.equalizer.preamp, settings.equalizer.bands.toDoubleArray())
    }
}

/** Linear ramp of a gain (or mix) value, advanced one frame at a time. */
private class Ramp(var current: Double, var target: Double) {
    private var step = 0.0
    private var remaining = 0
    fun set(newTarget: Double, frames: Int) {
        if (newTarget == target) return
        target = newTarget
        if (frames <= 0) { current = newTarget; remaining = 0 } else { step = (newTarget - current) / frames; remaining = frames }
    }
    fun snap() { current = target; remaining = 0 }
    val settled get() = remaining == 0 && current == target
    fun next(): Double {
        val value = current
        if (remaining > 0) { remaining--; current = if (remaining == 0) target else current + step }
        return value
    }
}

/**
 * The Openfy effects chain for one stream configuration, twin of the Windows and web chains:
 *
 *     input -> preamp -> 10 biquads -> normalization gain -> lookahead limiter -> output
 *
 * Everything runs in double precision on interleaved frames scaled to [-1, 1). The engine is a pure state machine with no
 * Android dependency so the JVM tests can drive it directly.
 *
 * Latency model: the limiter looks [lookahead] frames ahead, so the output lags the input by that many frames of
 * *processing*, but no frames are invented or dropped. The first [lookahead] outputs are held back while the delay line
 * primes and [drain] releases them at the end of the stream, so the output has exactly as many frames as the input and
 * the playback position stays correct. The delay line is always in the path (also when every effect is off), so toggling
 * an effect never shifts the audio, and with everything off the output is bit-exact.
 */
class EffectsEngine(val sampleRate: Int, val channels: Int) {
    private val rampFrames = max(1, floor(Loudness.GAIN_RAMP_MS / 1000 * sampleRate + 0.5).toInt())
    private val lookahead = max(1, floor(Loudness.LIMITER_ATTACK_MS / 1000 * sampleRate + 0.5).toInt())
    private val window = lookahead + 1
    private val releaseCoefficient = 1 - exp(-1.0 / (Loudness.LIMITER_RELEASE_MS / 1000 * sampleRate))
    private val ceiling = dbToGain(Loudness.LIMITER_THRESHOLD_DB)

    // Equalizer.
    private val bandCount = Eq.BAND_COUNT
    private val z1 = DoubleArray(bandCount * channels)
    private val z2 = DoubleArray(bandCount * channels)
    // Coefficients as flat b0,b1,b2,a1,a2 per band: current values (used per frame), targets and per-frame steps.
    private val coefCurrent = DoubleArray(bandCount * 5)
    private val coefTarget = DoubleArray(bandCount * 5)
    private val coefStep = DoubleArray(bandCount * 5)
    private var coefRemaining = 0
    private val preamp = Ramp(1.0, 1.0)
    /** 0 = dry (exact input), 1 = fully equalized. Fades over the gain ramp so switching never clicks. */
    private val eqMix = Ramp(0.0, 0.0)
    private var eq = EqParams.OFF
    private var eqRunning = false

    // Normalization gain (linear).
    private val norm = Ramp(1.0, 1.0)
    private var framesSinceReset = 0L

    // Delay line holds post-gain frames until the limiter has decided their gain.
    private val delay = DoubleArray(lookahead * channels)
    private var delayHead = 0
    private var delayFilled = 0

    // Limiter: sliding minimum of the required gain (monotonic deque), smoothed by a moving average over the lookahead,
    // then a one-pole release. The gain applied to a frame is never above what that frame needs.
    private val dequeIndex = LongArray(window + 1)
    private val dequeValue = DoubleArray(window + 1)
    private var dequeStart = 0
    private var dequeSize = 0
    private val held = DoubleArray(window) { 1.0 }
    private var heldHead = 0
    private var heldSum = window.toDouble()
    private var heldNonUnity = 0
    private var limiterEnvelope = 1.0
    private var frameIndex = 0L

    /** Applies equalizer settings; coefficients are recomputed here, never in the per-sample loop. */
    fun setEqualizer(params: EqParams) {
        eq = params
        if (params.active) {
            for (band in 0 until bandCount) {
                val gain = if (band < params.gainsDb.size) params.gainsDb[band] else 0.0
                biquadInto(coefTarget, band * 5, bandType(band), Eq.BANDS[band], gain, Eq.Q, sampleRate.toDouble())
            }
            val fresh = !eqRunning && eqMix.target == 0.0
            if (fresh || framesSinceReset == 0L) {
                // Nothing audible depends on the old curve: take the new one at once.
                System.arraycopy(coefTarget, 0, coefCurrent, 0, coefTarget.size); coefRemaining = 0
            } else {
                // Live edit: glide every coefficient to the new curve over the gain ramp so slider drags do not zipper.
                for (i in coefTarget.indices) coefStep[i] = (coefTarget[i] - coefCurrent[i]) / rampFrames
                coefRemaining = rampFrames
            }
            preamp.set(dbToGain(params.preampDb), rampFrames)
            if (fresh) {
                // Starting from silence of history: clean filter memory and fade in.
                z1.fill(0.0); z2.fill(0.0); preamp.snap(); eqRunning = true
            }
            // A fresh engine (start, seek, new stream) is fully equalized at once; only live switching fades.
            if (framesSinceReset == 0L) { eqMix.target = 1.0; eqMix.snap() } else eqMix.set(1.0, rampFrames)
        } else {
            eqMix.set(0.0, rampFrames)
        }
    }

    /** Normalization gain of the current track. The first call after a reset applies at once, later ones ramp. */
    fun setNormalizationDb(db: Double) {
        val gain = if (db.isFinite()) dbToGain(db) else 1.0
        if (framesSinceReset == 0L) { norm.target = gain; norm.snap() } else norm.set(gain, rampFrames)
    }

    private fun limiterWanted() = eqRunning || !norm.settled || norm.target != 1.0

    /**
     * Processes [frames] interleaved frames from [input] into [output] (which must hold at least [frames] frames) and returns
     * the number of frames produced: fewer than [frames] while the delay line primes.
     */
    fun process(input: DoubleArray, frames: Int, output: DoubleArray): Int {
        var produced = 0
        val ch = channels
        for (f in 0 until frames) {
            val base = f * ch
            val limiterOn = limiterWanted()
            val mix = eqMix.next()
            val pre = preamp.next()
            val gain = norm.next()
            var peak = 0.0
            val slot = delayHead * ch
            // The delay slot is overwritten after reading its oldest content below, so keep the new frame aside first.
            val running = eqRunning
            if (running && coefRemaining > 0) {
                // One step per frame, shared by every channel.
                coefRemaining--
                if (coefRemaining == 0) System.arraycopy(coefTarget, 0, coefCurrent, 0, coefTarget.size)
                else for (i in coefCurrent.indices) coefCurrent[i] += coefStep[i]
            }
            for (c in 0 until ch) {
                val dry = input[base + c]
                var value = dry
                if (running) {
                    var x = dry * pre
                    val zi = c
                    for (band in 0 until bandCount) {
                        val o = band * 5
                        val s = band * ch + zi
                        val y = coefCurrent[o] * x + z1[s]
                        z1[s] = coefCurrent[o + 1] * x - coefCurrent[o + 3] * y + z2[s]
                        z2[s] = coefCurrent[o + 2] * x - coefCurrent[o + 4] * y
                        x = y
                    }
                    value = dry * (1 - mix) + x * mix
                }
                if (gain != 1.0) value *= gain
                scratch[c] = value
                if (limiterOn) { val a = abs(value); if (a > peak) peak = a }
            }
            // Limiter detection for the frame entering the delay line.
            val required = if (peak > ceiling) ceiling / peak else 1.0
            val smoothed = pushRequired(required)
            limiterEnvelope = if (smoothed < limiterEnvelope) smoothed else limiterEnvelope + (smoothed - limiterEnvelope) * releaseCoefficient
            if (limiterEnvelope > 1 - 1e-9 && smoothed == 1.0) limiterEnvelope = 1.0
            if (delayFilled == lookahead) {
                val out = produced * ch
                val reduction = limiterEnvelope
                for (c in 0 until ch) {
                    var v = delay[slot + c]
                    if (reduction != 1.0) v *= reduction
                    // Safety net only: the envelope already keeps every frame at or below the ceiling.
                    if (reduction != 1.0) v = v.coerceIn(-ceiling, ceiling)
                    output[out + c] = v
                }
                produced++
            } else delayFilled++
            for (c in 0 until ch) delay[slot + c] = scratch[c]
            delayHead = if (delayHead + 1 == lookahead) 0 else delayHead + 1
            if (eqRunning && eqMix.settled && eqMix.target == 0.0) eqRunning = false
            frameIndex++
        }
        framesSinceReset += frames
        return produced
    }

    private val scratch = DoubleArray(channels)

    /**
     * Releases the frames still inside the delay line (end of stream). [output] must hold [lookahead] frames; silence is
     * fed through the limiter so the tail gets the gain it would have had.
     */
    fun drain(output: DoubleArray): Int {
        if (delayFilled == 0) return 0
        // Feeding a full lookahead of silence pushes every pending frame out, also when the stream was shorter than it.
        val produced = process(DoubleArray(lookahead * channels), lookahead, output)
        delayFilled = 0
        delayHead = 0
        return produced
    }

    val lookaheadFrames get() = lookahead

    /** Sliding minimum over the last [window] required gains, smoothed by their moving average. Returns the smoothed gain. */
    private fun pushRequired(required: Double): Double {
        val index = frameIndex
        while (dequeSize > 0 && dequeValue[(dequeStart + dequeSize - 1) % dequeValue.size] >= required) dequeSize--
        val tail = (dequeStart + dequeSize) % dequeValue.size
        dequeIndex[tail] = index; dequeValue[tail] = required; dequeSize++
        while (dequeIndex[dequeStart] <= index - window) { dequeStart = (dequeStart + 1) % dequeValue.size; dequeSize-- }
        val minimum = dequeValue[dequeStart]
        val old = held[heldHead]
        held[heldHead] = minimum
        heldHead = if (heldHead + 1 == window) 0 else heldHead + 1
        if (old != 1.0) heldNonUnity--
        if (minimum != 1.0) heldNonUnity++
        heldSum += minimum - old
        if (heldNonUnity == 0) heldSum = window.toDouble()
        return if (heldNonUnity == 0) 1.0 else heldSum / window
    }
}

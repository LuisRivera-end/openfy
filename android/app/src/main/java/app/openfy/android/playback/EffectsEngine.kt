package app.openfy.android.playback

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.max
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Equalizer settings as the DSP consumes them: immutable, so one volatile reference swap is an atomic snapshot. */
class EqParams(val active: Boolean, val preampDb: Double, val gainsDb: DoubleArray) {
    companion object {
        val OFF = EqParams(false, 0.0, DoubleArray(Eq.BAND_COUNT))
        fun from(settings: AudioEffectsSettings): EqParams =
            if (settings.equalizerIsFlat) OFF else EqParams(true, settings.equalizer.preamp, settings.equalizer.bands.toDoubleArray())
    }
}

enum class MixTransitionRole { None, Outgoing, Incoming }

data class MixTransitionSpec(
    val role: MixTransitionRole = MixTransitionRole.None,
    val durationSec: Double = 0.0,
    val outCurvePower: Double = 1.0,
    val inCurvePower: Double = 1.0,
    val bassSwap: Boolean = false,
    val outHold: Double = 0.0,
) {
    companion object {
        val NONE = MixTransitionSpec(MixTransitionRole.None, 0.0)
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
 *     input -> per-deck normalization -> bass-swap low-shelf -> mix gain -> preamp + 10 biquads -> lookahead limiter -> output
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

    // Per-deck mix transition & bass-swap (zero allocation on audio thread).
    private enum class MixState { IDLE, ACTIVE, HOLD_SILENCE, CANCEL_RAMP }
    private var forceLimiter = false
    private var mixState = MixState.IDLE
    private var activeRole = MixTransitionRole.None
    private var activeOutCurvePower = 1.0
    private var activeInCurvePower = 1.0
    private var activeOutHold = 0.0
    private var activeBassSwap = false
    private var transitionElapsedFrames = 0L
    private var transitionTotalFrames = 0L
    private var currentMixGain = 1.0
    private var cancelStartGain = 1.0
    private var cancelStartBassDb = 0.0
    private var cancelElapsedFrames = 0
    private var cancelTotalFrames = 1

    private var bassActive = false
    private var bassTargetZero = true
    private var currentBassDb = 0.0
    private var lastUpdatedBassDb = Double.NaN
    private var bassUpdateCountdown = 0
    private val bassCoef = DoubleArray(5)
    private val bassZ1 = DoubleArray(channels)
    private val bassZ2 = DoubleArray(channels)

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

    val isMixTransitionActive: Boolean get() = mixState == MixState.ACTIVE || mixState == MixState.CANCEL_RAMP
    val isForceLimiterActive: Boolean get() = forceLimiter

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

    /** Forces the -1 dBTP lookahead limiter active even with flat EQ and zero normalization (e.g., while summing two decks). */
    fun setForceLimiter(active: Boolean) {
        forceLimiter = active
    }

    /** Arms or updates a per-deck mix transition on the audio thread. */
    fun setMixTransition(spec: MixTransitionSpec) {
        if (spec.role == MixTransitionRole.None) {
            clearMixTransition(10.0)
            return
        }
        val cleanDuration = if (spec.durationSec.isFinite() && spec.durationSec > 0.0) spec.durationSec else 0.0
        if (cleanDuration <= 0.0) {
            if (spec.role == MixTransitionRole.Outgoing) {
                mixState = MixState.HOLD_SILENCE
                activeRole = MixTransitionRole.Outgoing
                activeBassSwap = false
                currentMixGain = 0.0
                bassActive = false
                bassTargetZero = true
                currentBassDb = 0.0
                lastUpdatedBassDb = Double.NaN
                bassZ1.fill(0.0)
                bassZ2.fill(0.0)
            } else {
                clearMixTransition(0.0)
            }
            return
        }

        activeRole = spec.role
        activeOutCurvePower = if (spec.outCurvePower.isFinite()) spec.outCurvePower.coerceIn(0.5, 2.0) else 1.0
        activeInCurvePower = if (spec.inCurvePower.isFinite()) spec.inCurvePower.coerceIn(0.5, 2.0) else 1.0
        activeOutHold = if (spec.outHold.isFinite()) spec.outHold.coerceIn(0.0, 0.9) else 0.0
        activeBassSwap = spec.bassSwap
        transitionTotalFrames = max(1L, jsRound(cleanDuration * sampleRate).toLong())
        transitionElapsedFrames = 0L
        mixState = MixState.ACTIVE

        if (spec.bassSwap) {
            if (!bassActive) {
                bassZ1.fill(0.0)
                bassZ2.fill(0.0)
            }
            bassActive = true
            bassTargetZero = false
            bassUpdateCountdown = 0
            lastUpdatedBassDb = Double.NaN
        } else {
            bassActive = false
            bassTargetZero = true
            currentBassDb = 0.0
            lastUpdatedBassDb = Double.NaN
            bassZ1.fill(0.0)
            bassZ2.fill(0.0)
        }

        currentMixGain = if (activeRole == MixTransitionRole.Outgoing) {
            equalPowerOutGain(0.0, activeOutCurvePower)
        } else {
            equalPowerInGain(0.0, activeInCurvePower)
        }
    }

    /** Smoothly ramps gain and bass-swap shelf back to unity / 0 dB over [rampMs] ms (or snaps when <= 0). */
    fun clearMixTransition(rampMs: Double = 10.0) {
        if (mixState == MixState.IDLE && !bassActive) {
            currentMixGain = 1.0
            currentBassDb = 0.0
            return
        }
        if (!rampMs.isFinite() || rampMs <= 0.0) {
            mixState = MixState.IDLE
            activeRole = MixTransitionRole.None
            activeBassSwap = false
            currentMixGain = 1.0
            bassActive = false
            bassTargetZero = true
            currentBassDb = 0.0
            lastUpdatedBassDb = Double.NaN
            bassZ1.fill(0.0)
            bassZ2.fill(0.0)
            return
        }
        cancelStartGain = currentMixGain
        cancelStartBassDb = if (bassActive) currentBassDb else 0.0
        cancelTotalFrames = max(1, jsRound(rampMs / 1000.0 * sampleRate).toInt())
        cancelElapsedFrames = 0
        mixState = MixState.CANCEL_RAMP
        bassUpdateCountdown = 0
        bassTargetZero = false
    }

    private fun limiterWanted() = eqRunning || !norm.settled || norm.target != 1.0 || forceLimiter || mixState != MixState.IDLE

    private fun outgoingBassDb(progress: Double): Double = when {
        progress <= 0.15 -> 0.0
        progress >= 0.75 -> MixConstants.BASS_SWAP_CUT_DB
        else -> MixConstants.BASS_SWAP_CUT_DB * ((progress - 0.15) / (0.75 - 0.15))
    }

    private fun incomingBassDb(progress: Double): Double = when {
        progress <= 0.25 -> MixConstants.BASS_SWAP_CUT_DB
        progress >= 0.85 -> 0.0
        else -> MixConstants.BASS_SWAP_CUT_DB * (1.0 - (progress - 0.25) / (0.85 - 0.25))
    }

    private fun updateBassShelf(bassDb: Double) {
        biquadInto(
            bassCoef,
            0,
            BiquadType.LowShelf,
            MixConstants.BASS_SWAP_FREQ_HZ,
            bassDb,
            MixConstants.BASS_SWAP_Q,
            sampleRate.toDouble(),
        )
        lastUpdatedBassDb = bassDb
    }

    /**
     * Processes [frames] interleaved frames from [input] into [output] (which must hold at least [frames] frames) and returns
     * the number of frames produced: fewer than [frames] while the delay line primes.
     */
    fun process(input: DoubleArray, frames: Int, output: DoubleArray): Int {
        if (rawDelayed) restoreDelay()
        var produced = 0
        val ch = channels
        for (f in 0 until frames) {
            val base = f * ch
            val limiterOn = limiterWanted()
            val mix = eqMix.next()
            val pre = preamp.next()
            val gain = norm.next()

            var mixGain = 1.0
            when (mixState) {
                MixState.IDLE -> {
                    mixGain = 1.0
                    currentMixGain = 1.0
                    if (bassActive && !bassTargetZero) {
                        bassTargetZero = true
                        currentBassDb = 0.0
                        if (lastUpdatedBassDb != 0.0) updateBassShelf(0.0)
                    }
                }
                MixState.HOLD_SILENCE -> {
                    mixGain = 0.0
                    currentMixGain = 0.0
                }
                MixState.ACTIVE -> {
                    val progress = if (transitionTotalFrames > 0L) {
                        (transitionElapsedFrames.toDouble() / transitionTotalFrames.toDouble()).coerceIn(0.0, 1.0)
                    } else 1.0
                    mixGain = if (activeRole == MixTransitionRole.Outgoing) {
                        equalPowerOutGain(progress, activeOutCurvePower, activeOutHold)
                    } else {
                        equalPowerInGain(progress, activeInCurvePower)
                    }
                    currentMixGain = mixGain
                    if (activeBassSwap) {
                        val bassDb = if (activeRole == MixTransitionRole.Outgoing) outgoingBassDb(progress) else incomingBassDb(progress)
                        currentBassDb = bassDb
                        if (bassUpdateCountdown <= 0 || (bassDb == 0.0 && lastUpdatedBassDb != 0.0)) {
                            updateBassShelf(bassDb)
                            bassUpdateCountdown = 128
                        }
                        bassUpdateCountdown--
                    }
                    transitionElapsedFrames++
                    if (transitionElapsedFrames >= transitionTotalFrames) {
                        if (activeRole == MixTransitionRole.Outgoing) {
                            mixState = MixState.HOLD_SILENCE
                            currentMixGain = 0.0
                        } else {
                            mixState = MixState.IDLE
                            activeRole = MixTransitionRole.None
                            activeBassSwap = false
                            currentMixGain = 1.0
                            currentBassDb = 0.0
                            if (bassActive) {
                                bassTargetZero = true
                                if (lastUpdatedBassDb != 0.0) updateBassShelf(0.0)
                            }
                        }
                    }
                }
                MixState.CANCEL_RAMP -> {
                    val u = if (cancelTotalFrames > 0) {
                        (cancelElapsedFrames.toDouble() / cancelTotalFrames.toDouble()).coerceIn(0.0, 1.0)
                    } else 1.0
                    mixGain = cancelStartGain + (1.0 - cancelStartGain) * u
                    currentMixGain = mixGain
                    if (bassActive) {
                        val bassDb = cancelStartBassDb * (1.0 - u)
                        currentBassDb = bassDb
                        if (bassUpdateCountdown <= 0 || (bassDb == 0.0 && lastUpdatedBassDb != 0.0)) {
                            updateBassShelf(bassDb)
                            bassUpdateCountdown = 32
                        }
                        bassUpdateCountdown--
                    }
                    cancelElapsedFrames++
                    if (cancelElapsedFrames >= cancelTotalFrames) {
                        mixState = MixState.IDLE
                        activeRole = MixTransitionRole.None
                        activeBassSwap = false
                        currentMixGain = 1.0
                        currentBassDb = 0.0
                        if (bassActive) {
                            bassTargetZero = true
                            if (lastUpdatedBassDb != 0.0) updateBassShelf(0.0)
                        }
                    }
                }
            }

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
                if (gain != 1.0) value *= gain
                if (bassActive) {
                    val y = bassCoef[0] * value + bassZ1[c]
                    bassZ1[c] = bassCoef[1] * value - bassCoef[3] * y + bassZ2[c]
                    bassZ2[c] = bassCoef[2] * value - bassCoef[4] * y
                    value = y
                }
                if (mixGain != 1.0) value *= mixGain
                if (running) {
                    val eqDry = value
                    var x = eqDry * pre
                    val zi = c
                    for (band in 0 until bandCount) {
                        val o = band * 5
                        val s = band * ch + zi
                        val y = coefCurrent[o] * x + z1[s]
                        z1[s] = coefCurrent[o + 1] * x - coefCurrent[o + 3] * y + z2[s]
                        z2[s] = coefCurrent[o + 2] * x - coefCurrent[o + 4] * y
                        x = y
                    }
                    value = eqDry * (1 - mix) + x * mix
                }
                if (!value.isFinite()) value = 0.0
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
                    if (reduction != 1.0) {
                        v *= reduction
                        // Safety net only: the envelope already keeps every frame at or below the ceiling.
                        v = v.coerceIn(-ceiling, ceiling)
                    }
                    output[out + c] = v
                }
                produced++
            } else delayFilled++
            for (c in 0 until ch) delay[slot + c] = scratch[c]
            delayHead = if (delayHead + 1 == lookahead) 0 else delayHead + 1
            if (eqRunning && eqMix.settled && eqMix.target == 0.0) eqRunning = false
            frameIndex++
        }

        if (bassActive) {
            var settled = bassTargetZero && mixState == MixState.IDLE
            for (c in 0 until ch) {
                if (!bassZ1[c].isFinite() || abs(bassZ1[c]) < 1e-30) bassZ1[c] = 0.0
                if (!bassZ2[c].isFinite() || abs(bassZ2[c]) < 1e-30) bassZ2[c] = 0.0
                if (abs(bassZ1[c]) >= 1e-12 || abs(bassZ2[c]) >= 1e-12) settled = false
            }
            if (settled) {
                bassActive = false
                bassZ1.fill(0.0)
                bassZ2.fill(0.0)
                lastUpdatedBassDb = Double.NaN
            }
        }

        framesSinceReset += frames
        return produced
    }

    private val scratch = DoubleArray(channels)

    // While nothing alters the audio the delay line holds the original 16-bit frames, so a buffer is only copied.
    private val rawDelay = ByteBuffer.allocate(lookahead * channels * 2).order(ByteOrder.nativeOrder())
    private var rawDelayed = false

    /** True when the chain is an exact copy: every effect off, every ramp finished and the limiter fully released. */
    val transparent: Boolean
        get() = delayFilled == lookahead && !eqRunning && eqMix.settled && eqMix.target == 0.0 && preamp.settled &&
            norm.settled && norm.target == 1.0 && !forceLimiter && mixState == MixState.IDLE && !bassActive &&
            limiterEnvelope == 1.0 && heldNonUnity == 0

    /**
     * Same result as [process] while [transparent], on native-order 16-bit frames and without converting them. Consumes
     * all of [input] and writes as many bytes to [output].
     */
    fun copy16(input: ByteBuffer, output: ByteBuffer) {
        if (!rawDelayed) {
            for (f in 0 until lookahead) for (c in 0 until channels) {
                val value = delay[((delayHead + f) % lookahead) * channels + c]
                rawDelay.putShort((f * channels + c) * 2, toPcm16(value))
            }
            rawDelayed = true
        }
        val line = rawDelay.array()
        val bytes = input.remaining()
        val frames = bytes / (channels * 2)
        if (bytes >= line.size) {
            output.put(line)
            val end = input.limit()
            input.limit(end - line.size)
            output.put(input)
            input.limit(end)
            input.get(line)
        } else {
            output.put(line, 0, bytes)
            System.arraycopy(line, bytes, line, 0, line.size - bytes)
            input.get(line, line.size - bytes, bytes)
        }
        frameIndex += frames
        framesSinceReset += frames
    }

    private fun restoreDelay() {
        for (i in delay.indices) delay[i] = rawDelay.getShort(i * 2) / 32768.0
        delayHead = 0
        rawDelayed = false
    }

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

internal fun toPcm16(value: Double): Short = Math.round(value * 32768.0).coerceIn(-32768L, 32767L).toShort()

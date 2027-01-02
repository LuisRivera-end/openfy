package app.openfy.android.playback

import android.util.Log
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.AudioProcessor.StreamMetadata
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicLong

/**
 * Media3 wrapper around [EffectsEngine]: equalizer, normalization gain and safety limiter on the decoded PCM.
 *
 * Encoding: accepts 16-bit and float PCM and always outputs the encoding it received, so the AudioTrack format never
 * changes and float output is never enabled globally. [androidx.media3.exoplayer.audio.DefaultAudioSink] runs user
 * processors only on its non-float path, where everything is already converted to 16-bit, so in practice this sees 16-bit.
 * 16-bit output is rounded to nearest (no dither: the decoder output was 16-bit already). Other encodings and more than
 * eight channels are reported as inactive, which makes the sink skip the processor instead of failing the stream.
 *
 * Always active: Media3 evaluates [isActive] only when the sink is configured, so toggling it at runtime would not take
 * effect. The processor therefore stays in the chain and the engine does an exact copy (through its fixed delay line, see
 * [EffectsEngine]) while every effect is off, which keeps toggling seamless and the output bit-exact. In that state 16-bit
 * buffers are moved with [EffectsEngine.copy16] instead of sample by sample: it is most of the playback time.
 *
 * Settings arrive as immutable snapshots through @Volatile fields and are applied at the start of each buffer, on the
 * playback thread. A failure inside the DSP never stops playback: the processor falls back to copying the input.
 */
@UnstableApi
class EffectsAudioProcessor : BaseAudioProcessor() {
    private class TransitionCommand(val seq: Long, val spec: MixTransitionSpec?, val isClear: Boolean, val clearRampMs: Double)

    @Volatile private var equalizer: EqParams = EqParams.OFF
    @Volatile private var trackGainDb: Double = 0.0
    @Volatile private var forceLimiter: Boolean = false
    private val transitionSeq = AtomicLong(0L)
    @Volatile private var latestTransition = TransitionCommand(0L, null, isClear = true, clearRampMs = 0.0)
    private var engine: EffectsEngine? = null
    private val levels = LevelMeter()
    internal val spectrum = SceneSpectrum()
    private var appliedEqualizer: EqParams? = null
    private var appliedGain = Double.NaN
    private var appliedForceLimiter = false
    private var appliedTransitionSeq = 0L
    private var failed = false
    private var scratchIn = DoubleArray(0)
    private var scratchOut = DoubleArray(0)
    private var frameSize = 0
    private var isFloat = false

    /** Equalizer snapshot to use from the next buffer on. */
    fun setEqualizer(params: EqParams) { equalizer = params }
    /** Normalization gain (dB) of the track being processed; ramped over 50 ms at the next buffer. */
    fun setTrackGainDb(db: Double) { trackGainDb = db }
    /** Forces the -1 dBTP safety limiter active (e.g., while two decks are summing). */
    fun setForceLimiter(active: Boolean) { forceLimiter = active }
    /** Arms or updates a per-deck mix transition snapshot to apply from the next buffer on. */
    fun setMixTransition(spec: MixTransitionSpec) {
        if (spec.role == MixTransitionRole.None) {
            clearMixTransition(10.0)
        } else {
            latestTransition = TransitionCommand(transitionSeq.incrementAndGet(), spec, isClear = false, clearRampMs = 0.0)
        }
    }
    /** Smoothly clears the active mix transition over [rampMs] ms back to unity gain and flat bass. */
    fun clearMixTransition(rampMs: Double = 10.0) {
        latestTransition = TransitionCommand(transitionSeq.incrementAndGet(), null, isClear = true, clearRampMs = rampMs)
    }

    /** Next level of the decoded song, or NaN; see [LevelMeter]. */
    fun nextLevel(): Double = levels.next()

    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat {
        val supported = (inputAudioFormat.encoding == C.ENCODING_PCM_16BIT || inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT) &&
            inputAudioFormat.channelCount in 1..8 && inputAudioFormat.sampleRate > 0
        return if (supported) inputAudioFormat else AudioFormat.NOT_SET
    }

    override fun onFlush(streamMetadata: StreamMetadata) {
        spectrum.flush(streamMetadata.positionOffsetUs)
        val format = inputAudioFormat
        isFloat = format.encoding == C.ENCODING_PCM_FLOAT
        frameSize = format.channelCount * (if (isFloat) 4 else 2)
        engine = if (format.sampleRate > 0 && format.channelCount > 0) EffectsEngine(format.sampleRate, format.channelCount) else null
        appliedEqualizer = null
        appliedGain = Double.NaN
        appliedForceLimiter = false
        val cmd = latestTransition
        appliedTransitionSeq = if (cmd.isClear) cmd.seq else 0L
        failed = false
    }

    override fun onReset() { engine = null; scratchIn = DoubleArray(0); scratchOut = DoubleArray(0) }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val frames = if (frameSize > 0) inputBuffer.remaining() / frameSize else 0
        if (frames == 0) return
        val current = engine
        if (current == null || failed) { passThrough(inputBuffer, frames * frameSize); return }
        val start = inputBuffer.position()
        try {
            val samples = frames * current.channels
            if (scratchIn.size < samples || scratchOut.size < samples) { scratchIn = DoubleArray(samples); scratchOut = DoubleArray(samples) }
            val eq = equalizer
            if (eq !== appliedEqualizer) { current.setEqualizer(eq); appliedEqualizer = eq }
            val gain = trackGainDb
            if (gain != appliedGain) { current.setNormalizationDb(gain); appliedGain = gain }
            val fl = forceLimiter
            if (fl != appliedForceLimiter) { current.setForceLimiter(fl); appliedForceLimiter = fl }
            val trans = latestTransition
            if (trans.seq != appliedTransitionSeq) {
                if (trans.isClear) current.clearMixTransition(trans.clearRampMs)
                else trans.spec?.let { current.setMixTransition(it) }
                appliedTransitionSeq = trans.seq
            }
            val capture = SceneSpectrum.enabled && SceneSpectrum.active === spectrum
            val copy = !isFloat && !capture && current.transparent
            if (!copy || levels.wanted) {
                decode(inputBuffer, samples)
                levels.add(scratchIn, frames, current.channels, current.sampleRate)
            }
            if (copy) {
                val bytes = frames * frameSize
                inputBuffer.position(start)
                val limit = inputBuffer.limit()
                inputBuffer.limit(start + bytes)
                val out = replaceOutputBuffer(bytes)
                current.copy16(inputBuffer, out)
                inputBuffer.limit(limit)
                out.flip()
                spectrum.add(scratchOut, frames, current.channels, current.sampleRate, false)
                return
            }
            val produced = current.process(scratchIn, frames, scratchOut)
            spectrum.add(scratchOut, produced, current.channels, current.sampleRate, capture)
            if (produced > 0) encode(replaceOutputBuffer(produced * frameSize), scratchOut, produced * current.channels).flip()
        } catch (error: Throwable) {
            // The audio must keep playing: stop processing and copy from here on. Nothing about the track is logged.
            Log.e("OpenfyEffects", "Effects chain failed, passing audio through", error)
            failed = true
            inputBuffer.position(start)
            passThrough(inputBuffer, frames * frameSize)
        }
    }

    override fun onQueueEndOfStream() {
        val current = engine ?: return
        if (failed) return
        try {
            val tail = DoubleArray(current.lookaheadFrames * current.channels)
            val produced = current.drain(tail)
            if (produced > 0) {
                val out = replaceOutputBuffer(produced * frameSize)
                encode(out, tail, produced * current.channels).flip()
            }
        } catch (error: Throwable) {
            Log.e("OpenfyEffects", "Effects chain failed while draining", error)
            failed = true
        }
    }

    private fun passThrough(input: ByteBuffer, bytes: Int) {
        val out = replaceOutputBuffer(bytes)
        val limit = input.limit()
        input.limit(input.position() + bytes)
        out.put(input)
        input.limit(limit)
        out.flip()
    }

    private fun decode(input: ByteBuffer, samples: Int) {
        var position = input.position()
        if (isFloat) for (i in 0 until samples) { scratchIn[i] = input.getFloat(position).toDouble(); position += 4 }
        else for (i in 0 until samples) { scratchIn[i] = input.getShort(position) / 32768.0; position += 2 }
        input.position(position)
    }

    private fun encode(out: ByteBuffer, source: DoubleArray, samples: Int): ByteBuffer {
        if (isFloat) for (i in 0 until samples) out.putFloat(source[i].toFloat())
        else for (i in 0 until samples) out.putShort(toPcm16(source[i]))
        return out
    }
}

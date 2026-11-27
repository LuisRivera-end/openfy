package app.openfy.android.playback

import android.content.Context
import android.os.Handler
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.media3.common.Format
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.audio.AudioRendererEventListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.audio.MediaCodecAudioRenderer
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.MediaSource
import app.openfy.android.preferences
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import java.util.concurrent.ConcurrentHashMap

/**
 * Owns the effects processor and decides which normalization gain it runs with.
 *
 * Track alignment: ExoPlayer decodes ahead and the AudioTrack buffers hundreds of milliseconds, so `onMediaItemTransition`
 * (which fires when the new track becomes *audible*) comes long after the new track's first samples went through the
 * processors. [EffectsAudioRenderer] therefore reports the boundary where it happens, on the playback thread, in order with
 * the PCM: [onStreamStart] runs after the last buffer of the previous stream was handed to the sink and before the first
 * buffer of the next one. The gain is set then and ramps over 50 ms from that sample. `onMediaItemTransition` is only a
 * fallback for the first item, for hosts where the renderer hook never fires, and for periods the timeline map does not know
 * yet.
 */
@UnstableApi
class EffectsController {
    val processor = EffectsAudioProcessor()
    private val loudness = ConcurrentHashMap<String, LoudnessInfo>()
    @Volatile private var periodSongs: Map<Any, String> = emptyMap()
    @Volatile private var streamPeriod: Any? = null
    @Volatile private var fallbackSongId: String? = null
    @Volatile private var hooksSeen = false
    @Volatile private var settings = AudioEffectsSettings.DEFAULT

    fun applySettings(value: AudioEffectsSettings) {
        settings = value
        processor.setEqualizer(EqParams.from(value))
        refresh()
    }

    fun setLoudness(songId: String, info: LoudnessInfo) { loudness[songId] = info; refresh() }
    fun loudnessOf(songId: String): LoudnessInfo? = loudness[songId]
    fun missing(ids: Collection<String>): List<String> = ids.filter { !loudness.containsKey(it) }

    /** Period uid to media id of every item in the current timeline (main thread). */
    fun onTimeline(map: Map<Any, String>) { periodSongs = map; refresh() }

    /** Renderer hook (playback thread): the PCM now entering the sink belongs to this period. */
    fun onStreamStart(periodUid: Any?) { hooksSeen = true; streamPeriod = periodUid; refresh() }

    /** Player callback (main thread), also used when the renderer hook is unavailable. */
    fun onItemTransition(songId: String?) { fallbackSongId = songId; refresh() }

    /** Gain in dB the current settings give to a song; 0 when "Ajustar volumen" is off or nothing is known. */
    fun gainFor(songId: String?): Double =
        if (!settings.normalize || songId == null) 0.0 else normalizationGain(loudness[songId])

    private fun refresh() {
        val id = if (hooksSeen && streamPeriod != null) periodSongs[streamPeriod!!] ?: fallbackSongId else fallbackSongId
        processor.setTrackGainDb(gainFor(id))
    }
}

/** Reports stream boundaries in the order the PCM reaches the audio sink. */
@UnstableApi
class EffectsAudioRenderer(
    context: Context, codecAdapterFactory: androidx.media3.exoplayer.mediacodec.MediaCodecAdapter.Factory, selector: MediaCodecSelector,
    enableFallback: Boolean, handler: Handler?, listener: AudioRendererEventListener?, sink: AudioSink,
    private val controller: EffectsController,
) : MediaCodecAudioRenderer(context, codecAdapterFactory, selector, enableFallback, handler, listener, sink) {
    private val pending = ArrayDeque<Any>()

    init { experimentalEnableProcessedStreamChangedAtStart() }

    override fun onStreamChanged(formats: Array<Format>, startPositionUs: Long, offsetUs: Long, mediaPeriodId: MediaSource.MediaPeriodId) {
        pending.addLast(mediaPeriodId.periodUid)
        super.onStreamChanged(formats, startPositionUs, offsetUs, mediaPeriodId)
    }

    override fun onProcessedStreamChange() {
        super.onProcessedStreamChange()
        controller.onStreamStart(pending.removeFirstOrNull())
    }

    override fun onPositionReset(positionUs: Long, joining: Boolean, sampleStreamIsResetToKeyFrame: Boolean) {
        // A reset drops the queued stream changes without reporting them; the stream the sample queue now serves is the last.
        val last = pending.lastOrNull()
        pending.clear()
        super.onPositionReset(positionUs, joining, sampleStreamIsResetToKeyFrame)
        if (last != null) controller.onStreamStart(last)
    }

    override fun onDisabled() { pending.clear(); super.onDisabled() }
}

/**
 * Plays through [EffectsAudioProcessor]. Float output stays disabled on purpose: [DefaultAudioSink] only runs user processors
 * on its non-float path, so enabling it would silently bypass the effects.
 */
@UnstableApi
class EffectsRenderersFactory(context: Context, private val controller: EffectsController) : DefaultRenderersFactory(context) {
    override fun buildAudioSink(context: Context, enableFloatOutput: Boolean, enableAudioTrackPlaybackParams: Boolean): AudioSink =
        DefaultAudioSink.Builder(context)
            .setEnableFloatOutput(false)
            .setEnableAudioOutputPlaybackParameters(enableAudioTrackPlaybackParams)
            .setAudioProcessors(arrayOf(controller.processor))
            .build()

    override fun buildAudioRenderers(
        context: Context, extensionRendererMode: Int, mediaCodecSelector: MediaCodecSelector, enableDecoderFallback: Boolean,
        audioSink: AudioSink, eventHandler: Handler, eventListener: AudioRendererEventListener, out: ArrayList<Renderer>,
    ) {
        out.add(EffectsAudioRenderer(context, getCodecAdapterFactory(), mediaCodecSelector, enableDecoderFallback, eventHandler, eventListener, audioSink, controller))
    }
}

/**
 * Per-device effect settings: an in-memory [StateFlow] that every edit updates synchronously (so UI actions can return a
 * result at once), persisted to DataStore as sanitized JSON under the `audioEffects` key by a conflated writer.
 */
class EffectsSettingsStore(private val context: Context, scope: CoroutineScope) {
    private val lock = Any()
    private val mutable = MutableStateFlow(AudioEffectsSettings.DEFAULT)
    val state: StateFlow<AudioEffectsSettings> = mutable.asStateFlow()
    private val writes = Channel<Unit>(Channel.CONFLATED)
    private var touched = false

    init {
        scope.launch {
            runCatching {
                val stored = context.preferences.data.first()[KEY]
                synchronized(lock) { if (!touched) mutable.value = sanitizeAudioEffects(stored) }
            }
            for (ignored in writes) runCatching { context.preferences.edit { it[KEY] = mutable.value.toJson() } }
        }
    }

    /** Applies [operation] atomically and persists the result; returns whatever the operation returns. */
    fun <T> mutate(operation: (AudioEffectsSettings) -> Pair<AudioEffectsSettings, T>): T = synchronized(lock) {
        val (next, result) = operation(mutable.value)
        if (next != mutable.value) { touched = true; mutable.value = next; writes.trySend(Unit) }
        result
    }

    companion object { val KEY = stringPreferencesKey("audioEffects") }
}

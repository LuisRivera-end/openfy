package app.openfy.android.recap

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.SystemClock
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import app.openfy.android.OpenfyApplication
import app.openfy.android.data.Song
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.File
import kotlin.math.roundToLong

/**
 * Dedicated preview audio engine for «Tu resumen» stories.
 * Uses its own [ExoPlayer] instance (never [app.openfy.android.playback.PlaybackService]'s decks)
 * and never logs playback to telemetry or `ListeningClock`.
 */
@OptIn(UnstableApi::class)
internal class RecapAudioPlayer(
    private val app: OpenfyApplication,
    private val scope: CoroutineScope,
    initialMuted: Boolean,
    private val isMainPlaying: () -> Boolean,
    private val pauseMain: () -> Unit,
    private val resumeMain: () -> Unit,
) {
    companion object {
        private const val FADE_IN_MS = 600L
        private const val FADE_OUT_MS = 400L
        private const val RESUME_FADE_MS = 200L
        private const val SNIPPET_MS = 20_000L
        private const val OFFSET_RATIO = 0.35
        private const val FADE_STEP_MS = 20L
    }

    private enum class Status { Idle, Pending, Playing, Failed }

    private var ratio = OFFSET_RATIO
    private var position = 0L
    private var player: ExoPlayer? = null
    private var muted = initialMuted
    private var pausedMainPlayer = false
    private var currentTrackKey: String? = null
    private var currentSong: Song? = null
    private var status = Status.Idle
    private var snippetStarted = false
    private var seekApplied = false
    private var isHoldPaused = false
    private var currentGain = 0f
    private var lastRequestedDurationMs = 0L
    private var snippetRemainingMs = 0L
    private var snippetStartedAtElapsed = 0L
    private var playToken = 0L

    private var fadeJob: Job? = null
    private var snippetTimerJob: Job? = null
    private var networkCallbackRegistered = false
    private val connectivity = app.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager

    @Volatile
    private var meteredNetwork = checkMetered()

    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
            updateMeteredState()
        }

        override fun onLost(network: Network) {
            updateMeteredState()
        }

        override fun onAvailable(network: Network) {
            updateMeteredState()
        }
    }

    init {
        connectivity?.let { cm ->
            runCatching {
                cm.registerDefaultNetworkCallback(networkCallback)
                networkCallbackRegistered = true
            }
        }
    }

    private fun checkMetered(): Boolean {
        val cm = connectivity ?: return false
        if (app.isDebuggable && app.qaUnmetered) return false
        if (cm.isActiveNetworkMetered) return true
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return false
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) return true
        return !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }

    private fun updateMeteredState() {
        val nowMetered = checkMetered()
        val wasMetered = meteredNetwork
        meteredNetwork = nowMetered
        if (!wasMetered && nowMetered && isRemoteActiveTrack()) {
            scope.launch {
                dropCurrentPlayback()
            }
        }
    }

    private fun isRemoteActiveTrack(): Boolean {
        val song = currentSong ?: return currentTrackKey?.startsWith("youtube:") == true
        return song.source == "youtube" && !song.offlineReady
    }

    private fun ensurePlayer(): ExoPlayer {
        player?.let { return it }
        val attrs = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .build()
        val engine = ExoPlayer.Builder(app)
            .setMediaSourceFactory(DefaultMediaSourceFactory(app.audioFactory))
            .setAudioAttributes(attrs, false)
            .build()
        engine.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == Player.STATE_READY) {
                    applyStartOffsetIfNeeded(engine)
                } else if (playbackState == Player.STATE_ENDED) {
                    clearSnippetTimer()
                    status = Status.Idle
                    snippetRemainingMs = 0L
                }
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (!isPlaying) return
                if (isHoldPaused || muted) {
                    engine.playWhenReady = false
                    return
                }
                status = Status.Playing
                if (!pausedMainPlayer && isMainPlaying()) {
                    pausedMainPlayer = true
                    pauseMain()
                }
                val fadeMs = if (snippetStarted) RESUME_FADE_MS else FADE_IN_MS
                snippetStarted = true
                if (!muted) {
                    fadeTo(1f, fadeMs)
                }
                if (snippetRemainingMs > 0L && snippetTimerJob == null) {
                    scheduleSnippetStop(playToken, snippetRemainingMs)
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                clearSnippetTimer()
                status = Status.Failed
            }
        })
        player = engine
        return engine
    }

    private fun applyStartOffsetIfNeeded(engine: ExoPlayer) {
        if (seekApplied) return
        val dur = engine.duration.takeIf { it != C.TIME_UNSET && it > 0L }
            ?: currentSong?.duration?.takeIf { it > 0L }
            ?: return
        seekApplied = true
        val target = (dur * ratio).roundToLong().coerceIn(0L, (dur - lastRequestedDurationMs).coerceAtLeast(0L)) + position
        if (target > 0L) {
            engine.seekTo(target)
        }
    }

    private fun cancelFade() {
        fadeJob?.cancel()
        fadeJob = null
    }

    private fun setImmediateGain(gain: Float) {
        cancelFade()
        val clamped = gain.coerceIn(0f, 1f)
        currentGain = clamped
        player?.volume = if (muted) 0f else clamped
    }

    private fun fadeTo(target: Float, durationMs: Long, onDone: (() -> Unit)? = null) {
        cancelFade()
        val clamped = target.coerceIn(0f, 1f)
        val from = currentGain
        if (durationMs <= 0L || kotlin.math.abs(clamped - from) < 0.005f) {
            setImmediateGain(clamped)
            onDone?.invoke()
            return
        }
        fadeJob = scope.launch {
            val start = SystemClock.elapsedRealtime()
            while (isActive) {
                val progress = ((SystemClock.elapsedRealtime() - start).toFloat() / durationMs.toFloat()).coerceIn(0f, 1f)
                val next = from + (clamped - from) * progress
                currentGain = next
                player?.volume = if (muted) 0f else next
                if (progress >= 1f) break
                delay(FADE_STEP_MS)
            }
            currentGain = clamped
            player?.volume = if (muted) 0f else clamped
            onDone?.invoke()
        }
    }

    private fun clearSnippetTimer() {
        snippetTimerJob?.cancel()
        snippetTimerJob = null
    }

    private fun scheduleSnippetStop(token: Long, delayMs: Long) {
        clearSnippetTimer()
        if (delayMs <= 0L) return
        snippetStartedAtElapsed = SystemClock.elapsedRealtime()
        snippetRemainingMs = delayMs
        snippetTimerJob = scope.launch {
            delay(delayMs)
            snippetTimerJob = null
            if (token != playToken || isHoldPaused || status != Status.Playing) return@launch
            snippetRemainingMs = 0L
            fadeTo(0f, FADE_OUT_MS) {
                if (token == playToken) {
                    player?.playWhenReady = false
                    status = Status.Idle
                }
            }
        }
    }

    @OptIn(UnstableApi::class)
    fun exportSource(key: String, song: Song?): java.io.InputStream? {
        val media = resolveMediaItem(key, song)?.localConfiguration ?: return null
        val spec = androidx.media3.datasource.DataSpec.Builder().setUri(media.uri).setKey(media.customCacheKey).build()
        return androidx.media3.datasource.DataSourceInputStream(app.audioFactory.createDataSource(), spec)
    }

    private fun resolveMediaItem(trackKey: String, song: Song?): MediaItem? {
        if (song == null) return null
        if (song.source == "local") {
            val path = song.path?.takeIf(String::isNotBlank) ?: return null
            val file = File(path)
            if (!file.exists()) return null
            return MediaItem.Builder()
                .setMediaId(song.id)
                .setUri(Uri.fromFile(file))
                .build()
        }
        val videoId = trackKey.removePrefix("youtube:")
        if (videoId.isBlank() || trackKey == videoId) return null
        // Never load remote streams on metered network; offline downloads remain playable.
        if (meteredNetwork && !song.offlineReady) return null
        return MediaItem.Builder()
            .setMediaId(song.id)
            .setUri(Uri.parse("openfy://youtube/$videoId"))
            .setCustomCacheKey("youtube:$videoId")
            .build()
    }

    private fun startTrackPlayback(trackKey: String, song: Song?, token: Long) {
        if (muted) return
        val item = resolveMediaItem(trackKey, song)
        if (item == null) {
            clearSource()
            status = Status.Idle
            return
        }
        val engine = ensurePlayer()
        setImmediateGain(0f)
        snippetStarted = false
        seekApplied = false
        status = Status.Pending
        val knownDuration = song?.duration?.takeIf { it > 0L }
        val initialPos = if (knownDuration != null) {
            seekApplied = true
            (knownDuration * ratio).roundToLong().coerceIn(0L, (knownDuration - lastRequestedDurationMs).coerceAtLeast(0L)) + position
        } else 0L
        engine.setMediaItem(item, initialPos)
        engine.prepare()
        engine.playWhenReady = true
    }

    private fun clearSource() {
        clearSnippetTimer()
        cancelFade()
        player?.let { engine ->
            engine.playWhenReady = false
            engine.stop()
            engine.clearMediaItems()
        }
        currentGain = 0f
        seekApplied = false
        snippetStarted = false
    }

    private fun dropCurrentPlayback() {
        playToken++
        clearSource()
        status = Status.Idle
    }

    fun play(trackKey: String?, song: Song?, durationMs: Long?, cue: Int? = null, positionMs: Int? = null) {
        ratio = (cue ?: 350).coerceIn(0, 950) / 1000.0
        position = (positionMs ?: 0).coerceIn(0, 12000).toLong()
        if (cue == null && trackKey != null && trackKey == currentTrackKey && (status == Status.Pending || status == Status.Playing)) {
            if (durationMs != null) {
                lastRequestedDurationMs = maxOf(lastRequestedDurationMs, durationMs)
                if (status == Status.Pending) {
                    snippetRemainingMs = maxOf(snippetRemainingMs, SNIPPET_MS, durationMs)
                } else if (snippetTimerJob != null) {
                    val elapsed = (SystemClock.elapsedRealtime() - snippetStartedAtElapsed).coerceAtLeast(0L)
                    val currentRem = (snippetRemainingMs - elapsed).coerceAtLeast(0L)
                    if (durationMs > currentRem) {
                        if (isHoldPaused) snippetRemainingMs = durationMs
                        else scheduleSnippetStop(playToken, durationMs)
                    }
                } else if (isHoldPaused) {
                    snippetRemainingMs = maxOf(snippetRemainingMs, durationMs)
                }
            }
            return
        }

        if (trackKey == null && currentTrackKey == null && status == Status.Idle) return

        val token = ++playToken
        val wasPlaying = player != null && status == Status.Playing && !isHoldPaused
        currentTrackKey = trackKey
        currentSong = song
        isHoldPaused = false
        clearSnippetTimer()
        lastRequestedDurationMs = durationMs ?: 0L
        snippetRemainingMs = if (trackKey != null) maxOf(SNIPPET_MS, durationMs ?: 0L) else 0L

        if (wasPlaying) {
            fadeTo(0f, FADE_OUT_MS) {
                if (token != playToken) return@fadeTo
                clearSource()
                status = Status.Idle
                if (trackKey != null && !muted) {
                    startTrackPlayback(trackKey, song, token)
                }
            }
            return
        }

        clearSource()
        status = Status.Idle
        if (trackKey != null && !muted) {
            startTrackPlayback(trackKey, song, token)
        }
    }

    fun pause() {
        if (isHoldPaused || currentTrackKey == null || status == Status.Idle) return
        isHoldPaused = true
        if (snippetTimerJob != null) {
            val elapsed = (SystemClock.elapsedRealtime() - snippetStartedAtElapsed).coerceAtLeast(0L)
            snippetRemainingMs = (snippetRemainingMs - elapsed).coerceAtLeast(0L)
            clearSnippetTimer()
        }
        setImmediateGain(0f)
        player?.playWhenReady = false
    }

    fun resume() {
        if (!isHoldPaused) return
        isHoldPaused = false
        val key = currentTrackKey ?: return
        if (muted || (meteredNetwork && isRemoteActiveTrack())) return
        if (status == Status.Failed || player == null || player?.mediaItemCount == 0) {
            if (snippetRemainingMs <= 0L) {
                snippetRemainingMs = maxOf(SNIPPET_MS, lastRequestedDurationMs)
            }
            startTrackPlayback(key, currentSong, ++playToken)
            return
        }
        if ((status != Status.Pending && status != Status.Playing) || snippetRemainingMs <= 0L) return
        player?.volume = currentGain
        player?.playWhenReady = true
    }

    fun setMuted(nextMuted: Boolean) {
        if (muted == nextMuted) return
        muted = nextMuted
        if (muted) {
            dropCurrentPlayback()
            return
        }
        val key = currentTrackKey ?: return
        if (isHoldPaused || (meteredNetwork && isRemoteActiveTrack())) return
        if (status == Status.Idle || status == Status.Failed) {
            if (snippetRemainingMs <= 0L) {
                snippetRemainingMs = maxOf(SNIPPET_MS, lastRequestedDurationMs)
            }
            startTrackPlayback(key, currentSong, ++playToken)
        } else if (status == Status.Playing) {
            fadeTo(1f, RESUME_FADE_MS)
        }
    }

    fun onMainPlayerStateChanged(mainPlaying: Boolean) {
        // Clear pausedMainPlayer if the user resumed main playback manually while stories are open.
        if (mainPlaying && pausedMainPlayer) {
            pausedMainPlayer = false
        }
    }

    fun stopAndRelease() {
        playToken++
        clearSnippetTimer()
        cancelFade()
        currentTrackKey = null
        currentSong = null
        status = Status.Idle
        isHoldPaused = false
        player?.let { engine ->
            runCatching {
                engine.playWhenReady = false
                engine.stop()
                engine.release()
            }
        }
        player = null
        if (networkCallbackRegistered) {
            runCatching { connectivity?.unregisterNetworkCallback(networkCallback) }
            networkCallbackRegistered = false
        }
        if (pausedMainPlayer) {
            pausedMainPlayer = false
            resumeMain()
        }
    }
}

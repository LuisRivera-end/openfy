package app.openfy.android.playback

import android.content.Context
import android.net.ConnectivityManager
import android.os.SystemClock
import android.util.Log
import android.view.TextureView
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import app.openfy.android.OpenfyApplication
import app.openfy.android.provider.MusicVideoMatch
import app.openfy.android.provider.ProviderException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlin.math.abs

/**
 * Snapshot of the active audio deck used by [MusicVideoController] to slave video playback.
 * All methods are invoked on the Main thread.
 */
internal interface AudioDeckClock {
    fun positionMs(): Long
    fun durationMs(): Long
    fun isPlaying(): Boolean
    fun playWhenReady(): Boolean
    fun isBuffering(): Boolean
    fun isReady(): Boolean
    fun speed(): Float
    fun audibleVideoId(): String?
}

/**
 * Service-scoped muted video player slaved to the active audio deck.
 * Lives outside Activity/ViewModel lifecycles so configuration changes (rotation) only re-bind
 * the [TextureView] without losing sync or restarting retries.
 *
 * Coordinates hardware decoder access with [MotionPlaybackCoordinator] so motion cover art never
 * runs concurrently with a music video (avoiding dual hardware decoders on API 29).
 */
@UnstableApi
class MusicVideoController internal constructor(
    private val app: OpenfyApplication,
    private val scope: CoroutineScope,
    private val clock: AudioDeckClock,
    private val onForegroundChanged: (Boolean) -> Unit,
) {
    private val _videoReady = MutableStateFlow(false)
    val videoReady: StateFlow<Boolean> = _videoReady.asStateFlow()

    private val _videoSize = MutableStateFlow(0 to 0)
    val videoSize: StateFlow<Pair<Int, Int>> = _videoSize.asStateFlow()

    private val _activeVideoId = MutableStateFlow<String?>(null)
    val activeVideoId: StateFlow<String?> = _activeVideoId.asStateFlow()

    private val motionLease = Any()
    private val motionReleaseCallback: () -> Unit = {
        releasePlayerOnly()
        cancelJobs(keepSyncLoop = false)
        currentTargetVideoId = null
        retryCount = 0
        _activeVideoId.value = null
        _videoReady.value = false
    }

    private var videoPlayer: ExoPlayer? = null
    private var attachedTexture: TextureView? = null
    private var surfaceVisible = true
    private var uiInForeground = false

    private var currentTargetVideoId: String? = null
    private var currentQuality = 1080
    private var firstFrameRendered = false
    private var retryCount = 0
    private var lastSeekElapsedMs = 0L
    private var lastAppliedSpeed = 1f

    private var observerJob: Job? = null
    private var syncLoopJob: Job? = null
    private var frameTimeoutJob: Job? = null
    private var retryJob: Job? = null
    private var detachReleaseJob: Job? = null

    fun start() {
        if (observerJob != null) return
        observerJob = scope.launch {
            combine(VideoModeStore.videoMode, VideoModeStore.loadedVideo) { mode, match ->
                mode to match
            }.collectLatest {
                reconcile()
            }
        }
    }

    fun attach(textureView: TextureView) {
        detachReleaseJob?.cancel()
        detachReleaseJob = null
        val changed = attachedTexture !== textureView
        attachedTexture = textureView
        surfaceVisible = true
        if (!uiInForeground) {
            uiInForeground = true
            onForegroundChanged(true)
        }
        val player = videoPlayer
        if (player != null && changed) {
            player.setVideoTextureView(textureView)
        }
        reconcile()
        syncNow()
    }

    fun detach(textureView: TextureView) {
        if (attachedTexture !== textureView) return
        videoPlayer?.clearVideoTextureView(textureView)
        attachedTexture = null
        // Allow short rotation window for a new TextureView to attach without dropping the source;
        // if nothing re-attaches (e.g., player collapsed), release the decoder and stream.
        detachReleaseJob?.cancel()
        detachReleaseJob = scope.launch {
            delay(DETACH_GRACE_MS)
            if (attachedTexture == null) {
                reconcile()
            }
        }
    }

    fun setSurfaceVisible(visible: Boolean) {
        if (surfaceVisible == visible) return
        surfaceVisible = visible
        if (!visible) {
            detachReleaseJob?.cancel()
            detachReleaseJob = null
        }
        reconcile()
    }

    fun onUiStart() {
        if (!uiInForeground) {
            uiInForeground = true
            onForegroundChanged(true)
        }
        reconcile()
        syncNow()
    }

    /**
     * Releases the video source, decoder, and [TextureView] reference immediately when navigating Home / background (`onStop`)
     * so the controller never retains an [android.app.Activity] context while backgrounded.
     * Audio playback continues uninterrupted; returning to foreground must re-bind the view via [attach] (and [onUiStart]).
     */
    fun onUiStop() {
        uiInForeground = false
        detachReleaseJob?.cancel()
        detachReleaseJob = null
        attachedTexture?.let { videoPlayer?.clearVideoTextureView(it) }
        attachedTexture = null
        onForegroundChanged(false)
        teardownVideoPlayback(releaseMotionLease = true)
    }

    fun syncNow() {
        reconcile()
        syncStep()
    }

    fun destroy() {
        observerJob?.cancel()
        observerJob = null
        detachReleaseJob?.cancel()
        detachReleaseJob = null
        attachedTexture?.let { videoPlayer?.clearVideoTextureView(it) }
        attachedTexture = null
        teardownVideoPlayback(releaseMotionLease = true)
    }

    internal fun preferredVideoQuality(): Int {
        val connectivity = app.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return 1080
        val dataSaver = connectivity.restrictBackgroundStatus == ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED
        val metered = connectivity.isActiveNetworkMetered || dataSaver
        return if (metered) 360 else 1080
    }

    private fun desiredMatch(): MusicVideoMatch? {
        if (!VideoModeStore.videoMode.value) return null
        if (!uiInForeground || !surfaceVisible || attachedTexture == null) return null
        val match = VideoModeStore.loadedVideo.value ?: return null
        val videoId = match.videoId?.takeIf { it.isNotBlank() } ?: return null
        if (VideoModeStore.isKnownFailed(videoId)) return null
        // Never display a counterpart video while the song's original audio is still playing
        // (e.g., late resolve >= 5 s or offline fallback).
        val audibleId = clock.audibleVideoId()
        if (audibleId != null && audibleId != videoId) return null
        return match
    }

    private fun reconcile() {
        val desired = desiredMatch()
        val desiredId = desired?.videoId
        if (desiredId == null) {
            if (currentTargetVideoId != null || videoPlayer != null) {
                teardownVideoPlayback(releaseMotionLease = true)
            }
            return
        }
        if (desiredId != currentTargetVideoId) {
            teardownVideoPlayback(releaseMotionLease = false)
            currentTargetVideoId = desiredId
            _activeVideoId.value = desiredId
            retryCount = 0
            startAttempt(desiredId)
        } else if (videoPlayer == null && retryJob?.isActive != true) {
            startAttempt(desiredId)
        }
    }

    private fun startAttempt(videoId: String) {
        val texture = attachedTexture ?: return
        if (!uiInForeground || !surfaceVisible) return

        val playback = app.motion.playback
        playback.request(motionLease, MOTION_VIDEO_PRIORITY)
        if (!playback.prepareReplacement(motionLease)) {
            return
        }

        val quality = preferredVideoQuality()
        currentQuality = quality
        val uriString = try {
            buildVideoUriString(videoId, quality)
        } catch (error: IllegalArgumentException) {
            Log.w(TAG, "Rejected invalid music video id (${redactVideoUri(videoId, quality)})")
            VideoModeStore.markVideoFailed(videoId)
            return
        }

        firstFrameRendered = false
        _videoReady.value = false
        _videoSize.value = 0 to 0
        lastSeekElapsedMs = 0L
        lastAppliedSpeed = 1f

        val renderers = DefaultRenderersFactory(app)
            .setEnableDecoderFallback(true)
        val player = ExoPlayer.Builder(app, renderers)
            .setMediaSourceFactory(DefaultMediaSourceFactory(app.videoFactory))
            .setAudioAttributes(AudioAttributes.DEFAULT, /* handleAudioFocus = */ false)
            .setHandleAudioBecomingNoisy(false)
            .build()

        player.volume = 0f
        player.videoScalingMode = C.VIDEO_SCALING_MODE_SCALE_TO_FIT
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true)
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
            .build()

        val listener = object : Player.Listener {
            override fun onRenderedFirstFrame() {
                if (videoPlayer !== player || currentTargetVideoId != videoId) return
                firstFrameRendered = true
                retryCount = 0
                frameTimeoutJob?.cancel()
                frameTimeoutJob = null
                _videoReady.value = true
                syncStep()
            }

            override fun onVideoSizeChanged(videoSize: VideoSize) {
                if (videoPlayer !== player) return
                _videoSize.value = videoSize.width to videoSize.height
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                if (videoPlayer !== player) return
                syncStep()
            }

            override fun onPlayerError(error: PlaybackException) {
                if (videoPlayer !== player || currentTargetVideoId != videoId) return
                val providerCode = findProviderCode(error)
                val codeLabel = providerCode ?: error.errorCodeName
                Log.w(TAG, "Video playback error for ${redactVideoUri(videoId, quality)}: $codeLabel")
                handleAttemptFailure(videoId)
            }
        }
        player.addListener(listener)
        videoPlayer = player
        playback.attach(motionLease, motionReleaseCallback)
        player.setVideoTextureView(texture)

        val audioPosSec = clock.positionMs().coerceAtLeast(0L) / 1000.0
        val shouldPlay = shouldPlayWithAudio()
        val initialPosMs = ((audioPosSec + if (shouldPlay) MusicVideoSync.SEEK_LEAD_SECONDS else 0.0) * 1000.0)
            .toLong()
            .coerceAtLeast(0L)

        player.setMediaItem(MediaItem.fromUri(uriString), initialPosMs)
        player.playWhenReady = shouldPlay
        player.prepare()

        ensureSyncLoop()
        if (shouldPlay) {
            armFrameTimeout(videoId)
        }
    }

    private fun shouldPlayWithAudio(): Boolean =
        clock.playWhenReady() && !clock.isBuffering() && clock.isReady()

    private fun ensureSyncLoop() {
        if (syncLoopJob?.isActive == true) return
        syncLoopJob = scope.launch {
            while (isActive) {
                syncStep()
                delay(SYNC_INTERVAL_MS)
            }
        }
    }

    private fun syncStep() {
        val player = videoPlayer ?: return
        val videoId = currentTargetVideoId ?: return
        if (desiredMatch()?.videoId != videoId) {
            reconcile()
            return
        }

        val audioBuffering = clock.isBuffering()
        val audioReady = clock.isReady()
        val shouldPlay = clock.playWhenReady() && !audioBuffering && audioReady
        val audioTimeSec = clock.positionMs().coerceAtLeast(0L) / 1000.0
        val audioSpeed = clock.speed().takeIf { it.isFinite() && it > 0f } ?: 1f

        if (!shouldPlay) {
            frameTimeoutJob?.cancel()
            frameTimeoutJob = null
            if (player.playWhenReady) {
                player.playWhenReady = false
            }
            applySpeed(player, audioSpeed)
            if (!audioBuffering && audioReady && player.playbackState == Player.STATE_READY) {
                val videoTimeSec = player.currentPosition.coerceAtLeast(0L) / 1000.0
                if (abs(audioTimeSec - videoTimeSec) > 0.08) {
                    seekVideoIfCooldownElapsed(player, audioTimeSec, withLead = false)
                }
            }
            return
        }

        if (!firstFrameRendered && player.playbackState != Player.STATE_ENDED) {
            armFrameTimeout(videoId)
        }

        when (player.playbackState) {
            Player.STATE_READY -> {
                val videoTimeSec = player.currentPosition.coerceAtLeast(0L) / 1000.0
                when (val drift = MusicVideoSync.drift(audioTimeSec, videoTimeSec)) {
                    VideoDrift.None -> applySpeed(player, audioSpeed)
                    is VideoDrift.Nudge -> applySpeed(player, (drift.rate * audioSpeed).toFloat())
                    is VideoDrift.Seek -> {
                        applySpeed(player, audioSpeed)
                        seekVideoIfCooldownElapsed(player, drift.to, withLead = true)
                    }
                }
                if (!player.playWhenReady) {
                    player.playWhenReady = true
                }
            }
            Player.STATE_BUFFERING -> {
                applySpeed(player, audioSpeed)
                if (!player.playWhenReady) {
                    player.playWhenReady = true
                }
            }
            Player.STATE_ENDED -> {
                applySpeed(player, audioSpeed)
            }
            Player.STATE_IDLE -> Unit
        }
    }

    private fun seekVideoIfCooldownElapsed(player: ExoPlayer, targetAudioSec: Double, withLead: Boolean) {
        val nowElapsed = SystemClock.elapsedRealtime()
        if (nowElapsed - lastSeekElapsedMs < SEEK_DEBOUNCE_MS) return
        lastSeekElapsedMs = nowElapsed
        val targetSec = targetAudioSec + if (withLead) MusicVideoSync.SEEK_LEAD_SECONDS else 0.0
        var targetMs = (targetSec * 1000.0).toLong().coerceAtLeast(0L)
        val durationMs = player.duration
        if (durationMs != C.TIME_UNSET && durationMs > 100L) {
            targetMs = minOf(targetMs, durationMs - 100L)
        }
        player.seekTo(targetMs)
    }

    private fun applySpeed(player: ExoPlayer, speed: Float) {
        val clamped = speed.coerceIn(0.5f, 2.0f)
        if (abs(lastAppliedSpeed - clamped) > 0.001f) {
            lastAppliedSpeed = clamped
            player.playbackParameters = PlaybackParameters(clamped, 1.0f)
        }
    }

    private fun armFrameTimeout(videoId: String) {
        if (firstFrameRendered || frameTimeoutJob?.isActive == true) return
        val timeoutMs = if (retryCount > 0) {
            MusicVideoSync.RETRY_FRAME_TIMEOUT_MS.toLong()
        } else {
            MusicVideoSync.FIRST_FRAME_TIMEOUT_MS.toLong()
        }
        frameTimeoutJob = scope.launch {
            delay(timeoutMs)
            frameTimeoutJob = null
            if (!firstFrameRendered && currentTargetVideoId == videoId && shouldPlayWithAudio()) {
                Log.w(TAG, "First-frame timeout (${timeoutMs} ms) for ${redactVideoUri(videoId, currentQuality)}")
                handleAttemptFailure(videoId)
            }
        }
    }

    private fun handleAttemptFailure(videoId: String) {
        releasePlayerOnly()
        frameTimeoutJob?.cancel()
        frameTimeoutJob = null
        retryJob?.cancel()
        retryJob = null
        _videoReady.value = false
        firstFrameRendered = false

        if (retryCount >= MusicVideoSync.RETRIES) {
            currentTargetVideoId = null
            _activeVideoId.value = null
            syncLoopJob?.cancel()
            syncLoopJob = null
            releaseMotionLease()
            VideoModeStore.markVideoFailed(videoId)
            return
        }

        val delayMs = MusicVideoSync.RETRY_DELAYS_MS[
            retryCount.coerceAtMost(MusicVideoSync.RETRY_DELAYS_MS.lastIndex)
        ].toLong()
        retryCount++
        retryJob = scope.launch {
            delay(delayMs)
            retryJob = null
            if (currentTargetVideoId == videoId && desiredMatch()?.videoId == videoId) {
                startAttempt(videoId)
            }
        }
    }

    private fun releasePlayerOnly() {
        val player = videoPlayer ?: return
        videoPlayer = null
        attachedTexture?.let { player.clearVideoTextureView(it) }
        player.playWhenReady = false
        player.stop()
        player.clearMediaItems()
        player.release()
    }

    private fun cancelJobs(keepSyncLoop: Boolean) {
        frameTimeoutJob?.cancel()
        frameTimeoutJob = null
        retryJob?.cancel()
        retryJob = null
        if (!keepSyncLoop) {
            syncLoopJob?.cancel()
            syncLoopJob = null
        }
    }

    private fun releaseMotionLease() {
        val playback = app.motion.playback
        playback.detach(motionLease, motionReleaseCallback)
        playback.cancel(motionLease)
    }

    private fun teardownVideoPlayback(releaseMotionLease: Boolean) {
        cancelJobs(keepSyncLoop = false)
        releasePlayerOnly()
        firstFrameRendered = false
        lastAppliedSpeed = 1f
        lastSeekElapsedMs = 0L
        _videoReady.value = false
        _videoSize.value = 0 to 0
        if (releaseMotionLease) {
            currentTargetVideoId = null
            _activeVideoId.value = null
            retryCount = 0
            releaseMotionLease()
        }
    }

    private fun findProviderCode(error: Throwable): String? {
        for (cause in generateSequence(error) { it.cause }.take(8)) {
            when (cause) {
                is RedactedVideoException -> {
                    val code = cause.code ?: "PROVIDER_ERROR"
                    val status = cause.statusCode?.let { "HTTP $it " } ?: ""
                    return "$status$code"
                }
                is ProviderException -> {
                    val code = cause.code ?: "PROVIDER_ERROR"
                    val status = cause.statusCode?.let { "HTTP $it " } ?: ""
                    return "$status$code"
                }
            }
        }
        return null
    }

    companion object {
        private const val TAG = "MusicVideoController"
        private const val SYNC_INTERVAL_MS = 250L
        private const val SEEK_DEBOUNCE_MS = 750L
        private const val DETACH_GRACE_MS = 1500L
        private const val MOTION_VIDEO_PRIORITY = 10
    }
}

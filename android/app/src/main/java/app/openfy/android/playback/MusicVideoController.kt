package app.openfy.android.playback

import android.content.Context
import android.net.ConnectivityManager
import android.os.SystemClock
import android.util.Log
import android.view.TextureView
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.mediacodec.MediaCodecDecoderException
import androidx.media3.exoplayer.mediacodec.MediaCodecRenderer.DecoderInitializationException
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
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
import kotlinx.coroutines.yield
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
    private val onVideoPrepared: () -> Unit,
    private val onForegroundChanged: (Boolean) -> Unit,
) {
    private val _videoReady = MutableStateFlow(false)
    val videoReady: StateFlow<Boolean> = _videoReady.asStateFlow()

    private val _videoSize = MutableStateFlow(0 to 0)
    val videoSize: StateFlow<Pair<Int, Int>> = _videoSize.asStateFlow()

    private val _activeVideoId = MutableStateFlow<String?>(null)
    val activeVideoId: StateFlow<String?> = _activeVideoId.asStateFlow()

    private val motionLease = Any()
    private val failedDecodersAtQuality = HashMap<String, Int>()
    private var internalReleaseInProgress = false
    private val motionReleaseCallback: () -> Unit = {
        releasePlayerOnly()
        if (!internalReleaseInProgress) {
            cancelJobs(keepSyncLoop = false)
            currentTargetVideoId = null
            retryCount = 0
            qualityOverride = null
            _activeVideoId.value = null
            _videoReady.value = false
        }
    }

    private var videoPlayer: ExoPlayer? = null
    internal val preparedVideoId: String?
        get() = currentTargetVideoId?.takeIf {
            firstFrameRendered && videoPlayer?.playbackState == Player.STATE_READY
        }

    internal fun playbackSample(): LongArray? = videoPlayer?.let {
        longArrayOf(clock.positionMs(), it.currentPosition, if (clock.isPlaying()) 1 else 0,
            if (it.isPlaying) 1 else 0, if (firstFrameRendered) 1 else 0, it.videoSize.height.toLong())
    }
    private var attachedTexture: TextureView? = null
    private var surfaceVisible = true
    private var uiInForeground = false
    internal val hasVisibleSurface get() = uiInForeground && surfaceVisible && attachedTexture != null

    private var currentTargetVideoId: String? = null
    private var currentQuality = 1080
    private var qualityOverride: Int? = null
    private var firstFrameRendered = false
    private var retryCount = 0
    private var lastSeekElapsedMs = 0L
    private var readySinceMs = 0L
    private var resumeVideoJob: Job? = null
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
        if (!hasVisibleSurface) return null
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
            qualityOverride = null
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
        internalReleaseInProgress = true
        val prepared = try {
            playback.prepareReplacement(motionLease)
        } finally {
            internalReleaseInProgress = false
        }
        if (!prepared) {
            return
        }

        val quality = qualityOverride ?: preferredVideoQuality()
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
            .setMediaCodecSelector(decoderSelector(quality))
        val trackSelector = DefaultTrackSelector(app).apply {
            parameters = buildUponParameters()
                .setExceedRendererCapabilitiesIfNecessary(false)
                .setExceedVideoConstraintsIfNecessary(false)
                .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true)
                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                .build()
        }
        val player = ExoPlayer.Builder(app, renderers)
            .setTrackSelector(trackSelector)
            .setLoadControl(DefaultLoadControl.Builder()
                .setBufferDurationsMs(50_000, 50_000, 300, 1_500)
                .build())
            .setMediaSourceFactory(DefaultMediaSourceFactory(app.videoFactory))
            .setAudioAttributes(AudioAttributes.DEFAULT, /* handleAudioFocus = */ false)
            .setHandleAudioBecomingNoisy(false)
            .build()

        player.volume = 0f
        player.videoScalingMode = C.VIDEO_SCALING_MODE_SCALE_TO_FIT

        val listener = object : Player.Listener {
            override fun onRenderedFirstFrame() {
                if (videoPlayer !== player || currentTargetVideoId != videoId) return
                firstFrameRendered = true
                retryCount = 0
                frameTimeoutJob?.cancel()
                frameTimeoutJob = null
                syncStep()
            }

            override fun onVideoSizeChanged(videoSize: VideoSize) {
                if (videoPlayer !== player) return
                _videoSize.value = videoSize.width to videoSize.height
            }

            override fun onTracksChanged(tracks: Tracks) {
                if (videoPlayer !== player || currentTargetVideoId != videoId) return
                val hasVideoGroup = tracks.groups.any { it.type == C.TRACK_TYPE_VIDEO }
                val hasSelectedVideo = tracks.groups.any { it.type == C.TRACK_TYPE_VIDEO && it.isSelected }
                if (hasVideoGroup && !hasSelectedVideo && quality > 360 && qualityOverride == null) {
                    Log.i(TAG, "Selected video exceeds decoder capabilities at ${quality}p; falling back to 360p")
                    qualityOverride = 360
                    scheduleImmediateAttempt(videoId)
                }
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                if (videoPlayer !== player) return
                readySinceMs = if (playbackState == Player.STATE_READY) SystemClock.elapsedRealtime() else 0L
                syncStep()
            }

            override fun onPlayerError(error: PlaybackException) {
                if (videoPlayer !== player || currentTargetVideoId != videoId) return
                val providerCode = findProviderCode(error)
                val codeLabel = providerCode ?: error.errorCodeName
                Log.w(TAG, "Video playback error for ${redactVideoUri(videoId, quality)}: $codeLabel")
                if (providerCode == null && error.isVideoDecodingError && tryAdvanceDecoderFallback(error, quality)) {
                    scheduleImmediateAttempt(videoId)
                    return
                }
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

        if (!_videoReady.value && preparedVideoId == videoId && clock.isReady()) {
            _videoReady.value = true
            onVideoPrepared()
        }
        val audioBuffering = clock.isBuffering()
        val audioReady = clock.isReady()
        val shouldPlay = clock.playWhenReady() && !audioBuffering && audioReady
        val audioTimeSec = clock.positionMs().coerceAtLeast(0L) / 1000.0
        val audioSpeed = clock.speed().takeIf { it.isFinite() && it > 0f } ?: 1f

        if (!shouldPlay) {
            resumeVideoJob?.cancel()
            resumeVideoJob = null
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
                        // A stalled audio clock can leave the muted decoder slightly ahead.
                        // Hold that frame instead of discarding the buffer to seek backwards.
                        val holdMs = videoHoldMs(audioTimeSec, videoTimeSec, audioSpeed)
                        if (holdMs > 0) {
                            player.pause()
                            if (resumeVideoJob == null) resumeVideoJob = scope.launch {
                                delay(holdMs)
                                resumeVideoJob = null
                                if (videoPlayer === player) syncStep()
                            }
                            return
                        }
                        // A READY callback can still report the position of the last seek.
                        // Allow a full sync interval of progress before seeking again.
                        if (player.isPlaying && player.currentPosition > 0 &&
                            SystemClock.elapsedRealtime() - readySinceMs >= SYNC_INTERVAL_MS) {
                            seekVideoIfCooldownElapsed(player, drift.to, withLead = true)
                        }
                    }
                }
                if (resumeVideoJob != null && videoTimeSec > audioTimeSec + 0.08) return
                resumeVideoJob?.cancel()
                resumeVideoJob = null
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
            qualityOverride = null
            _activeVideoId.value = null
            syncLoopJob?.cancel()
            syncLoopJob = null
            releaseMotionLease()
            VideoModeStore.markVideoFailed(videoId)
            return
        }

        val delayMs = if (retryCount == 0 && !clock.isPlaying()) 100L else MusicVideoSync.RETRY_DELAYS_MS[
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
        resumeVideoJob?.cancel()
        resumeVideoJob = null
        readySinceMs = 0L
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
        internalReleaseInProgress = true
        try {
            playback.detach(motionLease, motionReleaseCallback)
        } finally {
            internalReleaseInProgress = false
        }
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
            qualityOverride = null
            releaseMotionLease()
        }
    }

    private fun scheduleImmediateAttempt(videoId: String) {
        releasePlayerOnly()
        frameTimeoutJob?.cancel()
        frameTimeoutJob = null
        retryJob?.cancel()
        _videoReady.value = false
        firstFrameRendered = false
        retryJob = scope.launch {
            yield()
            retryJob = null
            if (currentTargetVideoId == videoId && desiredMatch()?.videoId == videoId) {
                startAttempt(videoId)
            }
        }
    }

    private fun decoderSelector(quality: Int): MediaCodecSelector {
        val failedSnapshot = failedDecodersAtQuality.toMap()
        return MediaCodecSelector { mimeType, secure, tunneling ->
            val candidates = MediaCodecSelector.DEFAULT.getDecoderInfos(mimeType, secure, tunneling)
            if (!MimeTypes.isVideo(mimeType) || failedSnapshot.isEmpty()) {
                candidates
            } else {
                val allowed = availableVideoDecoders(candidates.map { it.name }, failedSnapshot, quality).toSet()
                candidates.filter { it.name in allowed }
            }
        }
    }

    private fun tryAdvanceDecoderFallback(error: PlaybackException, quality: Int): Boolean {
        val activeNames = runCatching {
            decoderSelector(quality).getDecoderInfos(MimeTypes.VIDEO_H264, false, false).map { it.name }
        }.getOrDefault(emptyList())
        if (activeNames.isNotEmpty()) {
            val reported = reportedFailedDecoders(error).intersect(activeNames.toSet())
            val newlyFailed = reported.ifEmpty { setOf(activeNames.first()) }
            for (name in newlyFailed) {
                val prev = failedDecodersAtQuality[name]
                failedDecodersAtQuality[name] = if (prev == null) quality else minOf(prev, quality)
            }
            val remaining = runCatching {
                decoderSelector(quality).getDecoderInfos(MimeTypes.VIDEO_H264, false, false)
            }.getOrDefault(emptyList())
            if (remaining.isNotEmpty()) {
                Log.i(TAG, "Falling back to alternate video decoder (${remaining.first().name}) at ${quality}p")
                return true
            }
        }
        if (quality > 360 && qualityOverride == null) {
            val fallbackRemaining = runCatching {
                decoderSelector(360).getDecoderInfos(MimeTypes.VIDEO_H264, false, false)
            }.getOrDefault(emptyList())
            if (fallbackRemaining.isNotEmpty()) {
                qualityOverride = 360
                Log.i(TAG, "Falling back to 360p video quality after ${quality}p decoder exhaustion")
                return true
            }
        }
        return false
    }

    private val PlaybackException.isVideoDecodingError: Boolean
        get() = when (errorCode) {
            PlaybackException.ERROR_CODE_DECODING_FAILED,
            PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
            PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES,
            PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED -> true
            else -> false
        }

    private fun reportedFailedDecoders(error: PlaybackException): Set<String> = buildSet {
        for (cause in generateSequence<Throwable>(error) { it.cause }.take(12)) {
            when (cause) {
                is MediaCodecDecoderException -> cause.codecInfo?.name?.let(::add)
                is DecoderInitializationException -> {
                    for (failure in generateSequence(cause) { it.fallbackDecoderInitializationException }) {
                        failure.codecInfo?.name?.let(::add)
                    }
                }
            }
        }
    }

    private fun availableVideoDecoders(
        names: List<String>,
        failedAtQuality: Map<String, Int>,
        quality: Int,
    ): List<String> {
        val unfailed = names.filterNot(failedAtQuality::containsKey)
        return unfailed.ifEmpty { names.filter { quality < failedAtQuality.getValue(it) } }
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

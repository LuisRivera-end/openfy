package app.openfy.android

import android.app.KeyguardManager
import android.app.WallpaperColors
import android.app.wallpaper.WallpaperDescription
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.media.Image
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.service.wallpaper.WallpaperService
import android.view.Choreographer
import android.view.SurfaceHolder
import androidx.annotation.RequiresApi
import androidx.compose.ui.graphics.toArgb
import androidx.core.content.ContextCompat
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.hls.HlsMediaSource
import app.openfy.android.data.Song
import app.openfy.android.ui.AMBIENT
import app.openfy.android.ui.AmbientPhoneMotion
import app.openfy.android.ui.AmbientVeil
import app.openfy.android.ui.ArtworkUrls
import app.openfy.android.ui.LightTexture
import app.openfy.android.ui.MotionVideo
import app.openfy.android.ui.MotionRepository
import app.openfy.android.ui.WallpaperFallbackStore
import app.openfy.android.ui.WallpaperFpsPref
import app.openfy.android.ui.PlayerSurface
import app.openfy.android.ui.ambientFade
import app.openfy.android.ui.ambientTexture
import app.openfy.android.ui.isMotionDecodingError
import app.openfy.android.ui.motionArtist
import app.openfy.android.ui.neutralLightTexture
import app.openfy.android.ui.readArtwork
import java.io.FileDescriptor
import java.io.IOException
import java.io.PrintWriter
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * «Fondo animado de Openfy». Paints the current song with the expanded player's ambient light and its
 * Motion cover when one is already cached, at the draw rate picked in settings. While the playback
 * session is alive it animates even when paused (the in-app effects/motion switches and the system
 * reduced-motion setting do not gate the wallpaper); once the session stops, it draws the still idle
 * image chosen for that screen in settings (or the neutral base) exactly once. It reads playback from the process
 * ([OpenfyApplication.nowPlaying]), never starts playback and makes no network requests of its own.
 */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class OpenfyWallpaperService : WallpaperService() {
    private val app get() = application as OpenfyApplication
    private val engines = linkedSetOf<OpenfyEngine>()
    /** Destinations the system asked this process to describe (Android 16+), newest last, for dumpsys. */
    private val applied = ArrayDeque<String>()

    override fun onCreateEngine(): Engine = OpenfyEngine(described = null)

    @RequiresApi(Build.VERSION_CODES.BAKLAVA)
    override fun onCreateEngine(description: WallpaperDescription): Engine =
        OpenfyEngine(WallpaperTarget.of(description.content.getString(TargetKey)))

    override fun dump(fd: FileDescriptor?, out: PrintWriter, args: Array<out String>?) {
        super.dump(fd, out, args)
        out.println()
        out.println("  Openfy applied descriptions: ${applied.joinToString().ifEmpty { "none" }}")
        engines.forEach { it.dump(out) }
    }

    internal inner class OpenfyEngine(private val described: WallpaperTarget?) : Engine() {
        private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        private val density = resources.displayMetrics.density
        private val scene = WallpaperScene(density)
        private val neutral = neutralLightTexture()
        private val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        private val main = Handler(Looper.getMainLooper())
        private val choreographer = Choreographer.getInstance()
        private val coordinator get() = app.motion.playback
        private val lease = Any()

        private var holder: SurfaceHolder? = null
        private var width = 0
        private var height = 0
        private var visible = false
        private var keyguardLocked = true
        /** PlaybackService is alive; the wallpaper animates (even paused) only while this holds. */
        private var sessionActive = false
        private var fps = WallpaperFps.NORMAL
        private var destroyed = false

        private var song: Song? = null
        private var video: MotionVideo? = null
        private var failedVideo: String? = null
        private var videoLookup: Job? = null
        private var coverLookup: Job? = null
        private var fallbackBitmap: Bitmap? = null
        private var fallbackStamp = Long.MIN_VALUE
        /** Screen [fallbackBitmap] belongs to; a shared (BOTH) engine reloads when the keyguard flips it. */
        private var fallbackScreen: WallpaperScreen? = null
        private var player: ExoPlayer? = null
        private var videoBridge: WallpaperVideoBridge? = null
        private var activeVideoImage: Image? = null
        private var retiringVideoImage: Image? = null
        private var videoBitmap: Bitmap? = null
        private var videoShowing = false
        private var videoFrames = 0L
        private var decoderRetries = 0

        private var previous: LightTexture = neutral
        private var current: LightTexture = neutral
        private var previousCover: Bitmap? = null
        private var cover: Bitmap? = null
        private var mix = 1f
        private var elapsed = AMBIENT.fadeSeconds
        private var phase = 0f

        private var mode = WallpaperMode.IDLE
        private var drawMode = WallpaperMode.IDLE
        private var framePosted = false
        private var lastFrameNanos = 0L
        private var hasDrawn = false
        private var drawnPrevious: LightTexture? = null
        private var drawnCurrent: LightTexture? = null
        private var drawnPreviousCover: Bitmap? = null
        private var drawnCover: Bitmap? = null
        private var drawnVideoFrame: Bitmap? = null
        private var drawnFallback: Bitmap? = null
        private var drawnScreen: WallpaperScreen? = null
        private var drawnWidth = 0
        private var drawnHeight = 0
        private var updating = false
        private var updateAgain = false

        private val frameCallback = Choreographer.FrameCallback(::onFrame)
        private val ownerListener: (Any?) -> Unit = { update() }
        private val releaseVideo: () -> Unit = {
            stopVideo()
            update()
        }
        private val screenReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                keyguardLocked = when (intent.action) {
                    Intent.ACTION_SCREEN_OFF -> true
                    Intent.ACTION_USER_PRESENT -> false
                    else -> keyguard.isKeyguardLocked
                }
                update()
            }
        }
        private val target: WallpaperTarget
            get() = WallpaperTarget.resolve(
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) wallpaperFlags else null, described)
        private val screen: WallpaperScreen get() = target.screen(keyguardLocked)
        /** A single destination animates only on its own screen; a preview always paints its version. */
        private val onTargetScreen: Boolean get() = isPreview || target.allowsScreen(keyguardLocked)

        override fun onCreate(surfaceHolder: SurfaceHolder) {
            super.onCreate(surfaceHolder)
            setOffsetNotificationsEnabled(false)
            engines += this
            if (!isPreview) app.wallpaperAttached.value = true
            keyguardLocked = keyguard.isKeyguardLocked
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_USER_PRESENT)
            }
            ContextCompat.registerReceiver(this@OpenfyWallpaperService, screenReceiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
            coordinator.addOwnerListener(ownerListener)
            scope.launch {
                app.wallpaperVideoReady.collect { id ->
                    if (song?.id == id && sessionActive) {
                        videoLookup?.cancel()
                        videoLookup = scope.launch { resolveVideo() }
                    }
                }
            }
            // (active, songId) as one distinct pair: play/pause publishes keep the pair and do not
            // reload the cover, while session stop or a cleared queue drops straight to the fallback.
            scope.launch {
                app.nowPlaying.map { it.active to it.songId }.distinctUntilChanged().collectLatest { (active, id) ->
                    sessionActive = active
                    if (active && id != null) showSong(id) else showFallback()
                }
            }
            scope.launch {
                app.preferences.data.map { WallpaperFps.fromPref(it[WallpaperFpsPref]) }
                    .catch { if (it !is IOException) throw it }
                    .distinctUntilChanged().collect {
                        fps = it
                        applyVideoRate()
                        update()
                    }
            }
        }

        override fun onSurfaceCreated(holder: SurfaceHolder) {
            super.onSurfaceCreated(holder)
            this.holder = holder
        }

        override fun onSurfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
            super.onSurfaceChanged(holder, format, width, height)
            this.holder = holder
            this.width = width
            this.height = height
            scene.resize(width, height)
            update()
        }

        override fun onSurfaceRedrawNeeded(holder: SurfaceHolder) {
            super.onSurfaceRedrawNeeded(holder)
            // Off its destination screen a single-target engine stays still: no new frame there.
            if (!onTargetScreen) return
            drawFrame(waitForPresent = true)
        }

        override fun onSurfaceDestroyed(holder: SurfaceHolder) {
            this.holder = null
            resetDrawnFrame()
            stopLoop()
            coordinator.detach(lease, releaseVideo)
            coordinator.cancel(lease)
            scene.release()
            super.onSurfaceDestroyed(holder)
        }

        override fun onVisibilityChanged(visible: Boolean) {
            this.visible = visible
            if (visible) {
                keyguardLocked = keyguard.isKeyguardLocked
                if (decoderRetries == 0) failedVideo = null
                // The app may have cached the cover or a Motion cover since the last look.
                if (sessionActive && song != null && cover == null && coverLookup?.isActive != true) {
                    coverLookup = scope.launch { reloadCover() }
                }
                if (video == null && song != null && videoLookup?.isActive != true) {
                    videoLookup = scope.launch { resolveVideo() }
                }
            }
            update()
        }

        @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
        override fun onWallpaperFlagsChanged(which: Int) {
            super.onWallpaperFlagsChanged(which)
            update()
        }

        @RequiresApi(Build.VERSION_CODES.BAKLAVA)
        override fun onApplyWallpaper(which: Int): WallpaperDescription? {
            val chosen = WallpaperTarget.fromFlags(which) ?: return null
            applied.addLast(chosen.id)
            if (applied.size > 4) applied.removeFirst()
            return WallpaperDescription.Builder()
                .setId("openfy-${chosen.id}")
                .setTitle(getString(R.string.wallpaper_label))
                .setDescription(listOf(getString(
                    if (chosen == WallpaperTarget.HOME) R.string.wallpaper_home_summary else R.string.wallpaper_lock_summary)))
                .setContent(PersistableBundle().apply { putString(TargetKey, chosen.id) })
                .build()
        }

        /** Fixed neutral colors: changing them per song would re-theme the whole system on every track. */
        override fun onComputeColors(): WallpaperColors {
            val primary = android.graphics.Color.valueOf(PlayerSurface.toArgb())
            val secondary = android.graphics.Color.valueOf(AmbientVeil.toArgb())
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                WallpaperColors(primary, secondary, secondary, WallpaperColors.HINT_SUPPORTS_DARK_THEME)
            } else WallpaperColors(primary, secondary, secondary)
        }

        override fun onDestroy() {
            destroyed = true
            engines -= this
            app.wallpaperAttached.value = engines.any { !it.isPreview }
            main.removeCallbacksAndMessages(null)
            stopLoop()
            scope.cancel()
            coordinator.removeOwnerListener(ownerListener)
            coordinator.cancel(lease)
            stopVideo()
            unregisterReceiver(screenReceiver)
            scene.destroy()
            super.onDestroy()
        }

        private suspend fun showSong(id: String?) {
            val next = id?.let { withContext(Dispatchers.IO) { app.database.library().song(it) } }
            if (next != null && next == song) return
            videoLookup?.cancel()
            song = next
            video = null
            coordinator.detach(lease, releaseVideo)
            failedVideo = null
            decoderRetries = 0
            val bitmap = next?.artwork?.let { loadCover(it) }
            if (song !== next) return
            setArtwork(bitmap?.let { ambientTexture(it) } ?: neutral, bitmap)
            videoLookup = scope.launch { resolveVideo() }
        }

        private suspend fun loadCover(source: String): Bitmap? {
            val large = ArtworkUrls.sized(source, CoverPx)
            val candidates = sequenceOf(large, ArtworkUrls.sized(source, 512), ArtworkUrls.sized(source, 256),
                ArtworkUrls.sized(source, 128), source, large?.let(ArtworkUrls::fallback)).filterNotNull().distinct()
            return try {
                readArtwork(this@OpenfyWallpaperService, candidates, CoverPx, offline = true)
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                null
            }
        }

        private suspend fun resolveVideo(squareOnly: Boolean = false) {
            val song = song ?: return
            if (song.album.isBlank() || song.artist.isBlank()) return
            val found = try {
                if (squareOnly) app.motion.resolve(song.motionArtist(), song.album, allowNetwork = false).video
                else app.motion.resolveWallpaper(song.motionArtist(), song.album)
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                null
            }
            if (this.song === song && found != video) {
                video = found
                decoderRetries = 0
                coordinator.detach(lease, releaseVideo)
                update()
            }
        }

        /** No live session: forget the song entirely (never resurrect the saved queue) and show the still idle image. */
        private fun showFallback() {
            videoLookup?.cancel()
            videoLookup = null
            coverLookup?.cancel()
            coverLookup = null
            song = null
            video = null
            failedVideo = null
            decoderRetries = 0
            setArtwork(neutral, null)
            // setArtwork may no-op when the neutral frame is already current (fresh engine).
            update()
        }

        private suspend fun reloadCover() {
            val current = song ?: return
            if (!sessionActive) return
            val bitmap = current.artwork?.let { loadCover(it) }
            if (song !== current || !sessionActive) return
            setArtwork(bitmap?.let { ambientTexture(it) } ?: neutral, bitmap)
        }

        private fun setArtwork(texture: LightTexture, bitmap: Bitmap?) {
            if (texture === current && bitmap === cover) return
            // Fade only while the light is moving, as the expanded player does.
            val instant = drawMode != WallpaperMode.AMBIENT || current === neutral || texture === neutral
            previous = if (instant) texture else current
            previousCover = if (instant) bitmap else cover
            current = texture
            cover = bitmap
            elapsed = if (instant) AMBIENT.fadeSeconds else 0.0
            mix = if (instant) 1f else 0f
            update()
        }

        private fun update() {
            if (destroyed) return
            if (updating) {
                updateAgain = true
                return
            }
            updating = true
            try {
                do {
                    updateAgain = false
                    reconcile()
                } while (updateAgain)
            } finally {
                updating = false
            }
        }

        private fun reconcile() {
            val input = WallpaperInputs(
                visible = visible && holder != null && width > 0,
                active = sessionActive,
                hasCover = cover != null,
                hasVideo = video?.let { it.url != failedVideo } == true,
                onTargetScreen = onTargetScreen
            )
            mode = wallpaperMode(input)
            if (mode == WallpaperMode.VIDEO) {
                coordinator.request(lease, MotionPriority)
                if (coordinator.owner === lease) {
                    if (player == null) startVideo() else player?.playWhenReady = true
                }
            } else {
                // Releases our decoder through releaseVideo when we own it.
                coordinator.cancel(lease)
                stopVideo()
            }
            drawMode = when {
                !input.visible || !input.onTargetScreen -> WallpaperMode.IDLE
                mode == WallpaperMode.FALLBACK -> WallpaperMode.FALLBACK
                input.hasCover || player != null -> WallpaperMode.AMBIENT
                else -> WallpaperMode.STILL
            }
            when (drawMode) {
                WallpaperMode.AMBIENT -> startLoop()
                WallpaperMode.FALLBACK -> {
                    ensureFallbackLoaded()
                    stopLoop()
                    // 0 FPS: one still frame, redrawn only when what it shows has changed.
                    if (!isFrameDrawn()) drawFrame()
                }
                WallpaperMode.STILL -> {
                    stopLoop()
                    if (!isFrameDrawn()) drawFrame()
                }
                else -> stopLoop()
            }
        }

        /** Loads this screen's chosen idle image once per file version; never blocks reconcile on decode. */
        private fun ensureFallbackLoaded() {
            val currentScreen = screen
            val stamp = WallpaperFallbackStore.stamp(this@OpenfyWallpaperService, currentScreen)
            if (stamp == fallbackStamp && fallbackScreen == currentScreen) return
            fallbackStamp = stamp
            fallbackScreen = currentScreen
            // The other screen's image must not show here while this one loads.
            fallbackBitmap = null
            scope.launch(Dispatchers.IO) {
                val bitmap = WallpaperFallbackStore.loadBitmap(this@OpenfyWallpaperService, currentScreen)
                withContext(Dispatchers.Main.immediate) {
                    if (!sessionActive && fallbackStamp == stamp && fallbackScreen == currentScreen && screen == currentScreen) {
                        fallbackBitmap = bitmap
                        update()
                    }
                }
            }
        }

        private fun applyVideoRate() {
            val engine = player ?: return
            engine.trackSelectionParameters = engine.trackSelectionParameters.buildUpon()
                .setMaxVideoFrameRate(fps.videoRate)
                .build()
        }

        private fun fallbackFrameBitmap(): Bitmap? =
            if (drawMode == WallpaperMode.FALLBACK) fallbackBitmap else null

        private fun isFrameDrawn(): Boolean =
            hasDrawn && drawnPrevious === previous && drawnCurrent === current &&
            drawnPreviousCover === previousCover && drawnCover === cover &&
            drawnVideoFrame === videoBitmap && drawnFallback === fallbackFrameBitmap() &&
            drawnScreen == screen && drawnWidth == width && drawnHeight == height

        private fun recordDrawnFrame() {
            hasDrawn = true
            drawnPrevious = previous
            drawnCurrent = current
            drawnPreviousCover = previousCover
            drawnCover = cover
            drawnVideoFrame = videoBitmap
            drawnFallback = fallbackFrameBitmap()
            drawnScreen = screen
            drawnWidth = width
            drawnHeight = height
        }

        private fun resetDrawnFrame() {
            hasDrawn = false
            drawnPrevious = null
            drawnCurrent = null
            drawnPreviousCover = null
            drawnCover = null
            drawnVideoFrame = null
            drawnFallback = null
            drawnScreen = null
            drawnWidth = 0
            drawnHeight = 0
        }

        private fun drawFrame(waitForPresent: Boolean = false) {
            val surface = holder?.surface?.takeIf { it.isValid } ?: return
            if (width <= 0 || height <= 0) return
            scene.attach(surface, width, height)
            scene.draw(
                WallpaperFrame(previous, current, previousCover, cover, mix, phase, screen, videoBitmap, fallbackFrameBitmap()),
                waitForPresent,
            )
            recordDrawnFrame()
        }

        private fun startLoop() {
            if (framePosted) return
            framePosted = true
            lastFrameNanos = 0L
            choreographer.postFrameCallback(frameCallback)
        }

        private fun stopLoop() {
            if (!framePosted) return
            framePosted = false
            choreographer.removeFrameCallback(frameCallback)
        }

        private fun onFrame(frameTimeNanos: Long) {
            framePosted = false
            if (drawMode != WallpaperMode.AMBIENT) return
            // Cap the drawn frames at the picked rate even on 90/120 Hz panels: a vsync that arrives
            // early reposts for the remainder without drawing or advancing the phase.
            if (lastFrameNanos != 0L) {
                val elapsedNs = frameTimeNanos - lastFrameNanos
                if (elapsedNs < fps.intervalNs) {
                    val remainingMs = ((fps.intervalNs - elapsedNs) / 1_000_000L).coerceAtLeast(1L)
                    framePosted = true
                    choreographer.postFrameCallbackDelayed(frameCallback, remainingMs)
                    return
                }
            }
            val seconds = if (lastFrameNanos == 0L) 0.0 else (frameTimeNanos - lastFrameNanos) / 1e9
            lastFrameNanos = frameTimeNanos
            phase += (seconds.coerceAtMost(0.1) * AMBIENT.motionSpeed * AmbientPhoneMotion).toFloat()
            if (mix < 1f) {
                elapsed += seconds
                mix = ambientFade(elapsed).toFloat()
                if (mix >= 1f) {
                    previous = current
                    previousCover = cover
                }
            }
            drawFrame()
            framePosted = true
            // Aligned to vsync at the picked rate (see WallpaperFps.delayMs).
            choreographer.postFrameCallbackDelayed(frameCallback, fps.delayMs)
        }

        private fun startVideo() {
            val video = video ?: return
            if (holder?.surface?.takeIf { it.isValid } == null || width <= 0 || height <= 0) return
            if (!coordinator.prepareReplacement(lease)) return
            val coverSide = if (MotionRepository.isPortrait(video.width, video.height)) height
                else WallpaperScene.coverBounds(width, height, density).width()
            var createdBridge: WallpaperVideoBridge? = null
            createdBridge = WallpaperVideoBridge.create(
                video = video,
                coverSidePx = coverSide,
                mainHandler = main,
                onFrame = { image, bitmap ->
                    if (destroyed || videoBridge !== createdBridge) {
                        image.close()
                    } else {
                        val previousRetiring = retiringVideoImage
                        retiringVideoImage = activeVideoImage
                        activeVideoImage = image
                        videoBitmap = bitmap
                        if (drawMode == WallpaperMode.STILL) drawFrame()
                        previousRetiring?.close()
                    }
                },
                onFailure = {
                    if (!destroyed && videoBridge === createdBridge) {
                        failedVideo = video.url
                        coordinator.detach(lease, releaseVideo)
                    }
                },
            )
            val bridgeSurface = createdBridge?.inputSurface
            if (createdBridge == null || bridgeSurface == null) {
                createdBridge?.release()
                failedVideo = video.url
                coordinator.cancel(lease)
                return
            }
            videoBridge = createdBridge
            val selector = app.motion.decoderSelector(video.maxEdge)
            val renderers = DefaultRenderersFactory(app)
                .setEnableDecoderFallback(true)
                .setMediaCodecSelector(selector)
            val engine = ExoPlayer.Builder(app, renderers).build()
            player = engine
            engine.addListener(object : Player.Listener {
                override fun onRenderedFirstFrame() { videoShowing = true }
                override fun onPlayerError(error: PlaybackException) {
                    if (player !== engine) return
                    // Stay still until another decoder is known to exist; release outside the player's callback.
                    failedVideo = video.url
                    main.post {
                        if (player !== engine) return@post
                        coordinator.detach(lease, releaseVideo)
                        recoverVideo(error, video, selector)
                    }
                }
            })
            coordinator.attach(lease, releaseVideo)
            if (player !== engine) return
            engine.volume = 0f
            engine.repeatMode = Player.REPEAT_MODE_ONE
            engine.setAudioAttributes(AudioAttributes.DEFAULT, false)
            engine.trackSelectionParameters = engine.trackSelectionParameters.buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true)
                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                .setMaxVideoFrameRate(fps.videoRate)
                .build()
            engine.setVideoSurface(bridgeSurface)
            engine.setMediaSource(HlsMediaSource.Factory(app.motion.videoFactory(allowNetwork = false))
                .createMediaSource(MediaItem.fromUri(video.url)))
            engine.playWhenReady = true
            engine.prepare()
        }

        private fun recoverVideo(error: PlaybackException, video: MotionVideo,
                                 selector: androidx.media3.exoplayer.mediacodec.MediaCodecSelector) {
            scope.launch {
                if (error.isMotionDecodingError && decoderRetries < MaxDecoderRetries) {
                    decoderRetries++
                    // Shares the app's learned decoder policy, so both skip a decoder that failed here.
                    if (app.motion.retryWithAnotherDecoder(video, selector, error) && this@OpenfyEngine.video == video) {
                        failedVideo = null
                        update()
                        return@launch
                    }
                }
                if (this@OpenfyEngine.video == video && MotionRepository.isPortrait(video.width, video.height)) {
                    resolveVideo(squareOnly = true)
                }
            }
        }

        private fun stopVideo() {
            val engine = player
            val bridge = videoBridge
            if (engine == null && bridge == null && activeVideoImage == null && retiringVideoImage == null && videoBitmap == null) return
            player = null
            videoBridge = null
            videoShowing = false
            videoBitmap = null
            if (engine != null) {
                videoFrames += engine.videoDecoderCounters?.renderedOutputBufferCount?.toLong() ?: 0L
                engine.clearVideoSurface()
                engine.release()
            }
            bridge?.release()
            activeVideoImage?.close()
            activeVideoImage = null
            retiringVideoImage?.close()
            retiringVideoImage = null
        }

        fun dump(out: PrintWriter) {
            val decoded = videoFrames + (player?.videoDecoderCounters?.renderedOutputBufferCount ?: 0)
            out.println("  Openfy engine ${Integer.toHexString(System.identityHashCode(this))}: preview=$isPreview " +
                "described=${described?.id} target=$target screen=$screen onTarget=$onTargetScreen visible=$visible active=$sessionActive fps=$fps mode=$mode drawing=$drawMode " +
                "decoderOwner=${coordinator.owner === lease} " +
                "song=${song != null} cover=${cover != null} fallback=${fallbackBitmap != null} " +
                "fallbackLock=${WallpaperFallbackStore.hasImage(this@OpenfyWallpaperService, WallpaperScreen.LOCK)} " +
                "fallbackHome=${WallpaperFallbackStore.hasImage(this@OpenfyWallpaperService, WallpaperScreen.HOME)} " +
                "video=${video != null} videoSize=${video?.width}x${video?.height} decoder=${player != null} " +
                "videoShowing=$videoShowing shader=${scene.usesShader} " +
                "frames=${scene.framesDrawn} videoFrames=$decoded")
        }
    }

    companion object {
        internal const val TargetKey = "openfy.target"
        /** Below every in-app Motion surface: the app's own artwork always wins the decoder. */
        private const val MotionPriority = -1
        private const val CoverPx = 1024
        private const val MaxDecoderRetries = 3
    }
}

package app.openfy.android.ui

import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.PlaybackException
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import kotlinx.coroutines.*

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
internal class ProfileClip(private val vm: OpenfyViewModel, private val scope: CoroutineScope) {
    private var player: ExoPlayer? = null
    private var token = ""
    private var resume: ((Boolean) -> Unit)? = null
    private var complete: ((Boolean) -> Unit)? = null
    private var timeout: Job? = null

    fun stop(key: String = token, failed: Boolean = false, restore: Boolean = true) {
        if (key != token) return
        val old = player ?: return
        player = null
        timeout?.cancel()
        old.release()
        resume?.invoke(restore)
        resume = null
        complete?.invoke(failed)
        complete = null
    }

    fun play(key: String, video: String, start: Int, done: (Boolean) -> Unit) {
        require(SocialWire.bytes(key) != null && SocialWire.validVideo(video) && SocialWire.validCue(start))
        stop()
        val engine = ExoPlayer.Builder(vm.app).setMediaSourceFactory(DefaultMediaSourceFactory(vm.app.audioFactory)).build()
        player = engine
        token = key
        complete = done
        try {
            resume = vm.pauseForRecognition { stop(key, restore = false) }
            engine.addListener(object : Player.Listener {
                override fun onPlaybackStateChanged(state: Int) {
                    if (state == Player.STATE_ENDED) stop(key)
                }
                override fun onPlayerError(error: PlaybackException) { stop(key, failed = true) }
            })
            val window = MediaItem.ClippingConfiguration.Builder()
                .setStartPositionMs(start * 1000L)
                .setEndPositionMs((start + SocialWire.CLIP_SECONDS) * 1000L).build()
            engine.setMediaItem(MediaItem.Builder().setMediaId("youtube:$video")
                .setUri("openfy://youtube/$video").setCustomCacheKey("youtube:$video")
                .setClippingConfiguration(window).build())
            timeout = scope.launch { delay(50000); stop(key, failed = true) }
            engine.prepare()
            engine.play()
        } catch (_: Exception) { stop(key, failed = true) }
    }
}

package app.openfy.android

import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.ShuffleOrder
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
@OptIn(UnstableApi::class)
class PlaybackShuffleOrderTest {
    private fun ExoPlayer.resetUnshuffledOrder() {
        setShuffleOrder(ShuffleOrder.UnshuffledShuffleOrder(mediaItemCount))
    }

    private fun items(count: Int): List<MediaItem> =
        (0 until count).map { i -> MediaItem.fromUri("https://example.invalid/$i.m4a") }

    private fun withMainPlayer(block: (ExoPlayer) -> Unit) {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        instrumentation.runOnMainSync {
            val player = ExoPlayer.Builder(context).build()
            try {
                block(player)
            } finally {
                player.release()
            }
        }
    }

    @Test
    fun resetUnshuffledOrderAfterMutatingDeckSucceeds() {
        withMainPlayer { player ->
            // (a) empty deck -> setMediaItems(5) -> resetUnshuffledOrder
            assertEquals(0, player.mediaItemCount)
            player.setMediaItems(items(5))
            player.resetUnshuffledOrder()
            assertEquals(5, player.mediaItemCount)

            // (b) replace with 3 items -> resetUnshuffledOrder
            player.setMediaItems(items(3))
            player.resetUnshuffledOrder()
            assertEquals(3, player.mediaItemCount)
        }

        withMainPlayer { player ->
            // (c) empty deck -> setMediaItem(1) -> resetUnshuffledOrder
            assertEquals(0, player.mediaItemCount)
            player.setMediaItem(MediaItem.fromUri("https://example.invalid/0.m4a"))
            player.resetUnshuffledOrder()
            assertEquals(1, player.mediaItemCount)
        }
    }

    @Test
    fun setShuffleOrderBeforeMutatingEmptyDeckThrowsIllegalArgumentException() {
        withMainPlayer { player ->
            assertEquals(0, player.mediaItemCount)
            assertThrows(IllegalArgumentException::class.java) {
                player.setShuffleOrder(ShuffleOrder.UnshuffledShuffleOrder(5))
            }
        }
    }
}

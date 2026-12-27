package app.openfy.android

import androidx.activity.ComponentActivity
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.data.Song
import app.openfy.android.ui.OpenfyViewModel
import java.io.File
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

/** Exercise the real player without a microphone, network request or provider account. */
class RecognitionPlaybackTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    @Test fun resumeOnlyOurPauseAndNeverReplaceTheUsersSelection() {
        val app = compose.activity.application as OpenfyApplication
        val model = compose.runOnUiThread { ViewModelProvider(compose.activity)[OpenfyViewModel::class.java] }
        val fixture = File.createTempFile("recognition-", ".m4a", app.cacheDir)
        InstrumentationRegistry.getInstrumentation().context.assets.open("fixture.m4a").use { input ->
            fixture.outputStream().use { input.copyTo(it) }
        }
        val song = Song("local:${fixture.name}-a", "Primera", "Openfy", source = "local", path = fixture.path)
        val other = song.copy(id = "local:${fixture.name}-b", title = "Segunda")
        fun playing(item: Song) = model.player.value.let { it.id == item.id && it.playing }
        fun pause(): (Boolean) -> Unit {
            val close = compose.runOnUiThread { model.pauseForRecognition {} }
            compose.waitUntil(5_000) { !model.player.value.playing }
            return close
        }
        try {
            runBlocking { app.database.library().putSong(song); app.database.library().putSong(other) }
            compose.waitUntil(10_000) { app.playbackCommands != null }
            compose.runOnUiThread { model.play(song) }
            compose.waitUntil(10_000) { playing(song) }

            val close = pause()
            compose.runOnUiThread { close(true) }
            compose.waitUntil(5_000) { playing(song) }

            // Play the recognition result instead of resuming the original track.
            val replace = pause()
            compose.runOnUiThread { replace(false); model.play(other) }
            compose.waitUntil(10_000) { playing(other) }

            // A manual play and pause while the sheet is visible invalidates the resume.
            var interrupted = false
            val stale = compose.runOnUiThread { model.pauseForRecognition { interrupted = true } }
            compose.waitUntil(5_000) { !model.player.value.playing }
            compose.runOnUiThread { model.toggle() }
            compose.waitUntil(5_000) { playing(other) }
            compose.runOnUiThread { model.toggle() }
            compose.waitUntil(5_000) { !model.player.value.playing }
            compose.runOnUiThread { assertTrue(interrupted); stale(true) }
            compose.waitForIdle()
            assertEquals(other.id, model.player.value.id)
            assertFalse(model.player.value.playing)
        } finally {
            compose.runOnUiThread { model.pauseMainPlayerForRecap() }
            app.database.openHelper.writableDatabase.apply {
                execSQL("DELETE FROM listening WHERE songId IN (?, ?)", arrayOf(song.id, other.id))
                execSQL("DELETE FROM songs WHERE id IN (?, ?)", arrayOf(song.id, other.id))
            }
            app.database.invalidationTracker.refreshVersionsAsync()
            fixture.delete()
        }
    }
}

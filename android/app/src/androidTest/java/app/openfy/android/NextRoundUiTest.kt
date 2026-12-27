package app.openfy.android

import android.graphics.Bitmap
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasAnyDescendant
import androidx.datastore.preferences.core.edit
import androidx.lifecycle.ViewModelProvider
import androidx.media3.common.Player
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.playback.ShuffleMode
import app.openfy.android.ui.LanguagePref
import app.openfy.android.ui.LocaleEsMx
import app.openfy.android.ui.OpenfyViewModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Rule
import org.junit.Test
import java.io.File

/** Repeat-all lists the next round after the pending songs, keeps it stable and can play from it. */
class NextRoundUiTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private fun capture(name: String) {
        compose.waitForIdle()
        val directory = File(compose.activity.filesDir, "qa").apply { mkdirs() }
        InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot().let { bitmap ->
            File(directory, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }; bitmap.recycle()
        }
    }

    @Test fun repeatAllShowsAndPlaysTheNextRound() {
        val app = compose.activity.application as OpenfyApplication
        val model = ViewModelProvider(compose.activity)[OpenfyViewModel::class.java]
        val previousLanguage = runBlocking { app.themePreferences.data.first()[LanguagePref] }
        runBlocking { app.themePreferences.edit { it[LanguagePref] = LocaleEsMx } }
        try { run(app, model) } finally {
            compose.runOnUiThread { model.pauseMainPlayerForRecap() }
            app.database.openHelper.writableDatabase.apply {
                execSQL("DELETE FROM listening WHERE songId LIKE 'round-qa-%'")
                execSQL("DELETE FROM songs WHERE id LIKE 'round-qa-%'")
            }
            app.database.invalidationTracker.refreshVersionsAsync()
            runBlocking { app.themePreferences.edit { if (previousLanguage == null) it.remove(LanguagePref) else it[LanguagePref] = previousLanguage } }
        }
    }

    private fun run(app: OpenfyApplication, model: OpenfyViewModel) {
        compose.waitForIdle()
        val songs = runBlocking {
            val file = File(app.cacheDir, "round-fixture.m4a")
            InstrumentationRegistry.getInstrumentation().context.assets.open("fixture.m4a").use { input -> file.outputStream().use { input.copyTo(it) } }
            app.repository.importFile(android.net.Uri.fromFile(file), file.name)
            val base = app.database.library().songs().first { it.source == "local" && it.path?.endsWith(".m4a") == true }
            val copies = listOf("A", "B", "C", "D").map { letter ->
                base.copy(id = "round-qa-$letter", title = "Vuelta $letter", artist = "QA", hash = "round-qa-$letter").also { app.database.library().putSong(it) }
            }
            withContext(Dispatchers.Main) { model.play(copies.first(), copies) }.join()
            copies
        }
        compose.waitUntil(10_000) { model.player.value.queue.size == songs.size }
        compose.runOnUiThread { model.pauseMainPlayerForRecap() }
        compose.waitUntil(5_000) { !model.player.value.playing }
        // Without repeat-all there is no next round.
        assertEquals(emptyList<NextRoundSong>(), model.nextRound.value)

        // Repeat: off -> all (one tap); then shuffle on.
        compose.runOnUiThread { model.repeat() }
        compose.waitUntil(5_000) { model.player.value.repeat == Player.REPEAT_MODE_ALL }
        compose.runOnUiThread { model.shuffle() }
        compose.waitUntil(5_000) { app.shuffleMode.value == ShuffleMode.Shuffle && model.nextRound.value.size == songs.size }
        compose.waitForIdle()
        val round = model.nextRound.value
        assertEquals(songs.map { it.id }.sorted(), round.map { it.songId }.sorted())
        assertNotEquals("the round never starts with the song that ends this one", model.player.value.queue.last(), round.first().songId)

        // Moving to another song of this round keeps the previewed round.
        compose.runOnUiThread { model.next() }
        compose.waitUntil(5_000) { model.player.value.index == 1 }
        compose.waitForIdle()
        assertEquals(round, model.nextRound.value)
        // Keep it playing: the next-round tap is checked with audio running, as in real use.
        compose.runOnUiThread { model.resumeMainPlayerForRecap() }

        compose.onAllNodesWithText("Entendido").fetchSemanticsNodes().takeIf { it.isNotEmpty() }?.let {
            compose.onAllNodesWithText("Entendido").onFirst().performClick(); compose.waitForIdle()
        }
        compose.onNodeWithContentDescription("Abrir reproductor ampliado").performClick()
        compose.waitUntil(5_000) { runCatching { compose.onNodeWithContentDescription("Mostrar cola").assertExists() }.isSuccess }
        compose.onNodeWithContentDescription("Mostrar cola").performClick()
        val heading = "Siguiente vuelta · 4 canciones"
        val queueList = hasScrollAction() and hasAnyDescendant(hasText("A continuación"))
        compose.waitUntil(5_000) { compose.onAllNodes(queueList).fetchSemanticsNodes().isNotEmpty() }
        compose.onAllNodes(queueList).onFirst().performScrollToNode(hasText(heading))
        compose.onNodeWithText(heading).assertExists()
        capture("next-round-queue")
        // Also readable from the host: adb pull /data/local/tmp/next-round-queue.png
        InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("screencap -p /data/local/tmp/next-round-queue.png").close()

        // Playing the second song of the next round adopts that round as the queue.
        compose.waitUntil(5_000) { model.player.value.playing }
        compose.runOnUiThread { model.jumpToNextRound(round[1].queueId) }
        // The fixture lasts a few seconds, so playback may already have moved past index 1: check the order only.
        runCatching { compose.waitUntil(5_000) { model.player.value.queue == round.map { it.songId } } }
        assertEquals(round.map { it.songId }, model.player.value.queue)
        compose.runOnUiThread { model.pauseMainPlayerForRecap() }
        // And a new round is previewed for after that one.
        compose.waitUntil(5_000) { model.nextRound.value.size == songs.size }
    }
}

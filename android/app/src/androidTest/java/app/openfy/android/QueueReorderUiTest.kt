package app.openfy.android

import android.graphics.Bitmap
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.datastore.preferences.core.edit
import app.openfy.android.ui.LanguagePref
import app.openfy.android.ui.LocaleEsMx
import kotlinx.coroutines.flow.first
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.ui.OpenfyViewModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import java.io.File

/** Drag-to-reorder in the portrait player's queue ("A continuación"). */
class QueueReorderUiTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private fun capture(name: String) {
        compose.waitForIdle()
        val directory = File(compose.activity.filesDir, "qa").apply { mkdirs() }
        InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot().let { bitmap ->
            File(directory, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }; bitmap.recycle()
        }
    }

    @Test fun dragHandleMovesUpcomingTrack() {
        val app = compose.activity.application as OpenfyApplication
        val model = ViewModelProvider(compose.activity)[OpenfyViewModel::class.java]
        val previousLanguage = runBlocking { app.themePreferences.data.first()[LanguagePref] }
        runBlocking { app.themePreferences.edit { it[LanguagePref] = LocaleEsMx } }
        try { run(app, model) } finally {
            // Leave the emulator's library as it was: drop the QA tracks this test created.
            compose.runOnUiThread { model.pauseMainPlayerForRecap() }
            app.database.openHelper.writableDatabase.apply {
                execSQL("DELETE FROM listening WHERE songId LIKE 'queue-qa-%'")
                execSQL("DELETE FROM songs WHERE id LIKE 'queue-qa-%'")
            }
            app.database.invalidationTracker.refreshVersionsAsync()
            runBlocking { app.themePreferences.edit { if (previousLanguage == null) it.remove(LanguagePref) else it[LanguagePref] = previousLanguage } }
        }
    }

    private fun run(app: OpenfyApplication, model: OpenfyViewModel) {
        compose.waitForIdle()
        val songs = runBlocking {
            val file = File(app.cacheDir, "queue-fixture.m4a")
            InstrumentationRegistry.getInstrumentation().context.assets.open("fixture.m4a").use { input -> file.outputStream().use { input.copyTo(it) } }
            app.repository.importFile(android.net.Uri.fromFile(file), file.name)
            val base = app.database.library().songs().first { it.source == "local" && it.path?.endsWith(".m4a") == true }
            val copies = listOf("A", "B", "C", "D", "E").map { letter ->
                base.copy(id = "queue-qa-$letter", title = "Pista $letter", artist = "QA", hash = "queue-qa-$letter").also { app.database.library().putSong(it) }
            }
            withContext(Dispatchers.Main) { model.play(copies.first(), copies) }.join()
            copies
        }
        compose.waitUntil(10_000) { model.player.value.queue.size == songs.size }
        // The fixture is a few seconds long; keep "Pista A" current while the test drags.
        compose.waitUntil(10_000) { model.player.value.playing }
        compose.runOnUiThread { model.pauseMainPlayerForRecap() }
        compose.waitUntil(5_000) { !model.player.value.playing }
        assertEquals(0, model.player.value.index)
        // A fresh install shows "Novedades" over everything; dismiss it first.
        compose.waitForIdle()
        compose.onAllNodesWithText("Entendido").fetchSemanticsNodes().takeIf { it.isNotEmpty() }?.let {
            compose.onAllNodesWithText("Entendido").onFirst().performClick(); compose.waitForIdle()
        }
        compose.onNodeWithContentDescription("Abrir reproductor").performClick()
        compose.waitUntil(5_000) { runCatching { compose.onNodeWithContentDescription("Mostrar cola").assertExists() }.isSuccess }
        compose.onNodeWithContentDescription("Mostrar cola").performClick()
        compose.waitUntil(5_000) {
            runCatching { compose.onNodeWithContentDescription("Arrastrar para mover Pista B", useUnmergedTree = true).assertExists() }.isSuccess
        }
        capture("queue-before")
        // Drag "Pista B" down past C and D (rows are 56 dp).
        val rowPx = 56f * compose.activity.resources.displayMetrics.density
        val handle = compose.onNodeWithContentDescription("Arrastrar para mover Pista B", useUnmergedTree = true)
        handle.performTouchInput { down(center) }
        // One move per frame, as a finger delivers them, so the list lays out between swaps.
        repeat(40) {
            handle.performTouchInput { moveBy(androidx.compose.ui.geometry.Offset(0f, rowPx * 2.3f / 40f)) }
            compose.mainClock.advanceTimeByFrame()
        }
        capture("queue-dragging")
        handle.performTouchInput { up() }
        compose.waitForIdle()
        compose.waitUntil(5_000) { model.player.value.queue.indexOf("queue-qa-B") == 3 }
        assertEquals(listOf("queue-qa-A", "queue-qa-C", "queue-qa-D", "queue-qa-B", "queue-qa-E"), model.player.value.queue)
        capture("queue-after")
    }
}

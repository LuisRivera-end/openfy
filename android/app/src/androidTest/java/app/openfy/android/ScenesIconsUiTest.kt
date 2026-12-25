package app.openfy.android

import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.Bitmap
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.datastore.preferences.core.edit
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.data.LyricsRow
import app.openfy.android.lyrics.BigPictureStyle
import app.openfy.android.lyrics.LYRICS_FORMAT
import app.openfy.android.lyrics.LyricsLine
import app.openfy.android.lyrics.LyricsWord
import app.openfy.android.ui.BigPictureStylePref
import app.openfy.android.ui.OpenfyViewModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class ScenesIconsUiTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()

    private fun capture(name: String) {
        compose.waitForIdle()
        Thread.sleep(350)
        compose.waitForIdle()
        val directory = File(compose.activity.filesDir, "qa").apply { mkdirs() }
        instrumentation.uiAutomation.takeScreenshot().let { bitmap ->
            File(directory, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            bitmap.recycle()
        }
    }

    @Test
    fun scenesRendersSemanticIconsOnMatchingWords() {
        val app = compose.activity.application as OpenfyApplication
        val vm = ViewModelProvider(compose.activity)[OpenfyViewModel::class.java]
        val now = System.currentTimeMillis()
        val lines = listOf(
            LyricsLine(
                time = 0.0,
                text = "missing my stars",
                words = listOf(
                    LyricsWord(0.0, "missing ", end = 0.6),
                    LyricsWord(0.6, "my ", end = 1.0),
                    LyricsWord(1.0, "stars", end = 2.0)
                ),
                end = 2.0
            ),
            LyricsLine(
                time = 2.2,
                text = "and corazón fuego",
                words = listOf(
                    LyricsWord(2.2, "and ", end = 2.7),
                    LyricsWord(2.7, "corazón ", end = 3.4),
                    LyricsWord(3.4, "fuego", end = 4.2)
                ),
                end = 4.2
            )
        )

        var songId = ""
        try {
            val song = runBlocking {
                app.preferences.edit { it[BigPictureStylePref] = BigPictureStyle.Scenes.value }
                val file = File(app.cacheDir, "scenes-icons-fixture.m4a")
                instrumentation.context.assets.open("fixture.m4a").use { input ->
                    file.outputStream().use { input.copyTo(it) }
                }
                app.repository.importFile(android.net.Uri.fromFile(file), file.name)
                val imported = app.database.library().songs().last { it.source == "local" && it.path?.endsWith(".m4a") == true }
                songId = imported.id
                withContext(Dispatchers.Main) {
                    vm.play(imported)
                }.join()
                imported
            }

            compose.waitUntil(10_000) {
                vm.player.value.id == song.id && vm.player.value.playing && vm.player.value.duration > 0
            }
            compose.runOnUiThread {
                vm.toggle()
                vm.seek(1_400L)
            }
            compose.waitUntil(10_000) {
                !vm.player.value.playing &&
                    compose.onAllNodesWithContentDescription("Abrir reproductor ampliado").fetchSemanticsNodes().isNotEmpty()
            }

            val row = LyricsRow(
                id = song.id,
                status = "synced",
                plainText = "missing my stars\nand corazón fuego",
                lines = Json.encodeToString(lines),
                source = "lrclib",
                fetchedAt = now,
                expiresAt = now + 86_400_000L,
                format = LYRICS_FORMAT
            )
            runBlocking {
                app.database.library().putLyrics(row)
            }
            compose.runOnUiThread {
                vm.lyrics.value = row
            }

            for (label in listOf("Got it", "Entendido")) {
                val nodes = compose.onAllNodesWithText(label).fetchSemanticsNodes()
                if (nodes.isNotEmpty()) {
                    compose.onAllNodesWithText(label)[0].performClick()
                    compose.waitForIdle()
                }
            }
            compose.onNodeWithContentDescription("Abrir reproductor ampliado").performClick()
            compose.onNodeWithContentDescription("Abrir Big Picture").performClick()
            compose.waitUntil(5_000) {
                compose.activity.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
            }
            compose.onNodeWithTag("mobile-big-picture").assertIsDisplayed()
            compose.waitUntil(5_000) {
                compose.onAllNodesWithTagCompat("scenes-full-line")
            }
            compose.onNodeWithTag("scenes-full-line").assertContentDescriptionEqualsCompat("missing my stars")
            capture("android-scenes-star")

            compose.runOnUiThread { vm.seek(2_950L) }
            compose.waitUntil(5_000) { vm.position.value in 2800L..3200L }
            compose.onNodeWithTag("scenes-full-line").assertContentDescriptionEqualsCompat("and corazón fuego")
            capture("android-scenes-heart")
        } finally {
            runBlocking {
                withContext(Dispatchers.Main) {
                    if (vm.player.value.playing) vm.toggle()
                    compose.activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                    app.preferences.edit { it[BigPictureStylePref] = BigPictureStyle.Classic.value }
                }
                if (songId.isNotEmpty()) {
                    val db = app.database.openHelper.writableDatabase
                    db.execSQL("DELETE FROM lyrics WHERE id = ?", arrayOf(songId))
                }
            }
        }
    }

    private fun androidx.compose.ui.test.junit4.ComposeTestRule.onAllNodesWithTagCompat(tag: String): Boolean =
        onAllNodes(androidx.compose.ui.test.hasTestTag(tag)).fetchSemanticsNodes().isNotEmpty()

    private fun androidx.compose.ui.test.SemanticsNodeInteraction.assertContentDescriptionEqualsCompat(expected: String) {
        val node = fetchSemanticsNode()
        val desc = node.config[androidx.compose.ui.semantics.SemanticsProperties.ContentDescription].joinToString("")
        org.junit.Assert.assertEquals(expected, desc)
    }
}

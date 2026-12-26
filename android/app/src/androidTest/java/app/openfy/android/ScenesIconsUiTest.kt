package app.openfy.android

import android.content.Context
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.click
import androidx.compose.ui.test.onAllNodesWithText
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
import kotlinx.coroutines.flow.first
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

    private val expand = hasContentDescription("Abrir reproductor ampliado") or hasContentDescription("Open expanded player")
    private val enter = hasContentDescription("Abrir Big Picture") or hasContentDescription("Open Big Picture")
    private val choose = hasContentDescription("Elegir escena") or hasContentDescription("Choose scene")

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
        val priorStyle = runBlocking { app.preferences.data.first()[BigPictureStylePref] }
        val studioPrefs = app.getSharedPreferences("scenes-studio", Context.MODE_PRIVATE)
        val priorChoices = studioPrefs.getString("choices", null)
        studioPrefs.edit().remove("choices").commit()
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
                    compose.onAllNodes(expand).fetchSemanticsNodes().isNotEmpty()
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
            compose.onNode(expand).performClick()
            compose.onNode(enter).performClick()
            compose.waitUntil(5_000) {
                compose.activity.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
            }
            compose.onNodeWithTag("mobile-big-picture").assertIsDisplayed()
            val studio = SceneStudioProbe(compose)
            studio.waitFor("document.querySelector('.native-stage .scenes .sr-only') && " +
                "document.querySelector('.scenes .sr-only').textContent === 'missing my stars'")
            studio.waitFor("document.querySelector('.scenes-icon[data-icon=star]')")
            studio.capture("android-scenes-star")
            compose.runOnUiThread { vm.seek(2_950L) }
            compose.waitUntil(5_000) { vm.position.value in 2800L..3200L }
            studio.waitFor("document.querySelector('.scenes .sr-only').textContent === 'and corazón fuego'")
            studio.waitFor("document.querySelector('.scenes-icon[data-icon=heart]')")
            studio.capture("android-scenes-heart")
            if (compose.onAllNodes(choose).fetchSemanticsNodes().isEmpty()) {
                compose.onNodeWithTag("mobile-big-picture").performTouchInput { click() }
            }
            compose.onNode(choose).performClick()
            studio.waitFor("document.querySelector('.scenes-menu .scenes-gallery')")
            studio.capture("android-scenes-landscape")
            studio.script("document.querySelector('.mobile-close').click()")
            studio.waitFor("!document.querySelector('.scenes-menu')")
            studio.script("(() => { const slider = document.querySelector('.scenes-header-progress-input'); " +
                "slider.value = '1.4'; slider.dispatchEvent(new Event('input', { bubbles: true })) })()")
            compose.waitUntil(5_000) { vm.position.value in 1250L..1550L }
            studio.waitFor("document.querySelector('.scenes-icon[data-icon=star]')")
        } finally {
            studioPrefs.edit().putString("choices", priorChoices).commit()
            runBlocking {
                withContext(Dispatchers.Main) {
                    if (vm.player.value.playing) vm.toggle()
                    compose.activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                    app.preferences.edit {
                        if (priorStyle == null) it.remove(BigPictureStylePref) else it[BigPictureStylePref] = priorStyle
                    }
                }
                if (songId.isNotEmpty()) {
                    val db = app.database.openHelper.writableDatabase
                    db.execSQL("DELETE FROM lyrics WHERE id = ?", arrayOf(songId))
                }
            }
        }
    }
}

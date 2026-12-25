package app.openfy.android

import android.app.Activity
import android.app.Instrumentation
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.Bitmap
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.datastore.preferences.core.edit
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.ui.LanguagePref
import app.openfy.android.ui.LocaleEsMx
import app.openfy.android.ui.OpenfyViewModel
import app.openfy.android.ui.ReleaseNotes
import app.openfy.android.ui.ReleaseNotesLastSeenPref
import app.openfy.android.ui.verificationTab
import kotlinx.coroutines.runBlocking
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ExternalResource
import java.io.File

class UiSmokeTest {
    // An APK reinstall can show release notes above the controls these tests exercise.
    @get:Rule(order = 0) val testPreferences: ExternalResource = object : ExternalResource() {
        private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
        private var previous: String? = null
        private var language: String? = null
        override fun before() {
            runBlocking {
                context.themePreferences.edit {
                    language = it[LanguagePref]
                    it[LanguagePref] = LocaleEsMx
                }
                context.preferences.edit {
                    previous = it[ReleaseNotesLastSeenPref]
                    it[ReleaseNotesLastSeenPref] = ReleaseNotes.normalizeAppVersion(BuildConfig.VERSION_NAME)
                }
            }
        }
        override fun after() {
            runBlocking {
                context.themePreferences.edit { prefs ->
                    val saved = language
                    if (saved == null) prefs.remove(LanguagePref) else prefs[LanguagePref] = saved
                }
                context.preferences.edit { prefs ->
                    val saved = previous
                    if (saved == null) prefs.remove(ReleaseNotesLastSeenPref) else prefs[ReleaseNotesLastSeenPref] = saved
                }
            }
        }
    }
    @get:Rule(order = 1) val compose=createAndroidComposeRule<MainActivity>()
    private fun capture(name: String, composeRoot: Boolean = false) {
        compose.waitForIdle()
        val directory=File(compose.activity.filesDir,"qa").apply { mkdirs() }
        val screenshot = if (composeRoot) compose.onRoot().captureToImage().asAndroidBitmap()
            else InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot()
        screenshot.let { bitmap ->
            File(directory,"$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG,100,it) }; bitmap.recycle()
        }
    }
    @Test fun verificationUsesAnInAppBrowserAndWaitsForManualRetry() {
        val inst = InstrumentationRegistry.getInstrumentation()
        val model = androidx.lifecycle.ViewModelProvider(compose.activity)[OpenfyViewModel::class.java]
        val url = "https://www.youtube.com/watch?v=qe8Q7mjxjig"
        val opened = java.util.concurrent.ConcurrentLinkedQueue<Intent>()
        val monitor = object : Instrumentation.ActivityMonitor() {
            override fun onStartActivity(intent: Intent): Instrumentation.ActivityResult? {
                if (intent.action != Intent.ACTION_VIEW) return null
                opened.add(Intent(intent))
                return Instrumentation.ActivityResult(Activity.RESULT_CANCELED, null)
            }
        }
        compose.waitUntil(10000) { model.library.value.ready && model.app.playbackCommands != null }
        compose.waitForIdle()
        inst.addMonitor(monitor)
        try {
            val original = model.player.value
            val failed = original.copy(id = "youtube:qe8Q7mjxjig", failed = true, verificationUrl = url)
            compose.runOnIdle { model.player.value = failed }
            check(verificationTab(compose.activity, "$url&list=other") == null)
            check(verificationTab(compose.activity, url.replace("www.youtube.com", "example.org")) == null)
            compose.onNodeWithText("Ver en YouTube").assertIsDisplayed()
            compose.onNodeWithText("Reintentar").assertIsDisplayed().performClick()
            check(opened.isEmpty())
            capture("youtube-verification")
            compose.onNodeWithContentDescription("Cerrar aviso").performClick()
            compose.onNodeWithText("Ver en YouTube").assertDoesNotExist()
            check(opened.isEmpty())
            compose.runOnIdle { model.player.value = original }
            compose.waitForIdle()
            compose.runOnIdle { model.player.value = failed }
            compose.onNodeWithText("Ver en YouTube").performClick()
            compose.waitUntil(5000) { compose.onAllNodesWithText("Reintentar en Openfy").fetchSemanticsNodes().isNotEmpty() }
            val request = opened.single()
            check(request.dataString == url && request.hasExtra(CustomTabsIntent.EXTRA_SESSION))
            check(!request.`package`.isNullOrBlank() && request.`package` != "com.google.android.youtube")
            check(request.resolveActivity(compose.activity.packageManager) != null)
            check(model.player.value == failed)
            capture("youtube-return")
            compose.onNodeWithText("Reintentar en Openfy").performClick()
            compose.onNodeWithText("Reintentar en Openfy").assertDoesNotExist()
            compose.onNodeWithText("Reintentar").assertIsDisplayed()
            check(opened.size == 1)
            compose.runOnIdle { model.player.value = original }
        } finally {
            inst.removeMonitor(monitor)
        }
    }
    @Test fun dockSelectionAndPersonalizationPreview() {
        // Finish the transition on the Compose clock before reading the rendered window.
        fun capturePage(name: String) {
            compose.mainClock.advanceTimeBy(500)
            capture(name, composeRoot = true)
        }
        val selectable = SemanticsMatcher.keyIsDefined(androidx.compose.ui.semantics.SemanticsProperties.Selected)
        for (label in listOf("Inicio", "Buscar", "Biblioteca", "Descargas")) {
            val tab = hasText(label) and selectable
            compose.waitUntil(10000) { compose.onAllNodes(tab).fetchSemanticsNodes().isNotEmpty() }
            compose.onNode(tab).assertIsDisplayed().performClick()
            compose.onNode(tab).assertIsSelected()
            capture("dock-$label")
        }
        compose.onNodeWithContentDescription("Ajustes").performClick()
        compose.waitUntil(5000) { compose.onAllNodesWithText("Personalización").fetchSemanticsNodes().isNotEmpty() }
        capturePage("dock-settings")
        compose.onNodeWithText("Personalización").performScrollTo().performClick()
        val preview = hasContentDescription("Vista previa en ", substring = true)
        compose.waitUntil(5000) { compose.onAllNodes(preview).fetchSemanticsNodes().isNotEmpty() }
        compose.onNode(preview).assertIsDisplayed().assertHasNoClickAction()
        capturePage("dock-preview")
        compose.onNodeWithText("Fuente").performClick()
        compose.onNode(preview).assertIsDisplayed().assertHasNoClickAction()
        compose.onNodeWithContentDescription("Volver").performClick()
        compose.waitUntil(5000) { compose.onAllNodesWithText("Personalización").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithContentDescription("Volver").performClick()
        compose.onNode(hasText("Descargas") and selectable).assertIsSelected()
    }

    @Test fun nativeNavigationSettingsAndPlaylistCreation() {
        compose.waitForIdle()
        compose.onAllNodesWithText("Inicio",useUnmergedTree=true).onFirst().assertExists()
        capture("home")
        compose.onNodeWithText("Biblioteca",useUnmergedTree=true).performClick()
        compose.onNodeWithText("Tu biblioteca").assertExists()
        capture("library")
        compose.onNodeWithText("Playlists").performScrollTo().performClick()
        compose.onNodeWithContentDescription("Añadir").performClick()
        compose.onNodeWithText("Crear playlist").performClick()
        compose.onNode(hasSetTextAction() and hasText("Nombre")).performTextInput("Prueba Android")
        compose.onNodeWithText("Guardar").performClick()
        compose.waitUntil(10000) { compose.onAllNodesWithText("Prueba Android").fetchSemanticsNodes().isNotEmpty() }
        compose.onAllNodesWithText("Prueba Android").onFirst().performClick()
        capture("playlist")
        compose.onNodeWithContentDescription("Volver").performClick()
        compose.onNodeWithText("Buscar",useUnmergedTree=true).performClick()
        compose.onNodeWithText("¿Qué quieres escuchar?").assertIsDisplayed()
        capture("search")
        compose.onNodeWithText("Descargas",useUnmergedTree=true).performClick()
        capture("downloads")
        compose.onNodeWithContentDescription("Ajustes").performClick()
        compose.waitUntil(5000) { compose.onAllNodesWithText("Personalización", useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Sincronizar con tu PC").performScrollTo().assertExists()
        capture("settings")
        compose.onNodeWithText("Personalización").performScrollTo().performClick()
        compose.waitUntil(5000) { compose.onAllNodesWithText("Clay", useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Fuente").performClick()
        compose.waitUntil(5000) { compose.onAllNodesWithText("Del sistema", useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithContentDescription("Volver").performClick()
        compose.waitUntil(5000) { compose.onAllNodesWithText("Sincronizar con tu PC", useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithContentDescription("Volver").performClick()
    }
    @Test fun fullPlayerKeepsTransportAndLyricsAccessibleAfterRotation() {
        val app=compose.activity.application as OpenfyApplication
        val model=androidx.lifecycle.ViewModelProvider(compose.activity)[OpenfyViewModel::class.java]
        kotlinx.coroutines.runBlocking {
            val file=File(app.cacheDir,"ui-fixture.m4a")
            InstrumentationRegistry.getInstrumentation().context.assets.open("fixture.m4a").use { input -> file.outputStream().use { input.copyTo(it) } }
            app.repository.importFile(android.net.Uri.fromFile(file),file.name)
            val song=app.database.library().songs().first { it.source=="local" && it.path?.endsWith(".m4a")==true }
            kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) { model.play(song) }.join()
        }
        compose.waitUntil(10000) { compose.onAllNodesWithContentDescription("Abrir reproductor ampliado").fetchSemanticsNodes().isNotEmpty() }
        capture("mini-player")
        compose.onNodeWithContentDescription("Abrir reproductor ampliado").performClick()
        compose.onNodeWithContentDescription("Cerrar reproductor ampliado").assertIsDisplayed()
        compose.onNodeWithContentDescription("Mostrar letras").performClick()
        capture("player-lyrics")
        compose.onNodeWithContentDescription("Cerrar letras").performClick()
        capture("player-portrait")
        compose.runOnUiThread { compose.activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT }
        compose.onNodeWithContentDescription("Abrir Big Picture").performClick()
        waitForOrientation(Configuration.ORIENTATION_LANDSCAPE)
        compose.onNodeWithTag("mobile-big-picture").assertIsDisplayed()
        compose.onAllNodesWithContentDescription("Siguiente").onLast().assertIsDisplayed()
        compose.onNodeWithContentDescription("Salir de Big Picture").assertIsDisplayed()
        compose.onNodeWithTag("big-picture-style-toggle").assertIsDisplayed()
        capture("player-landscape")
        // The idle delay runs on Compose's test clock. Advancing it one frame per
        // wall-clock poll makes this assertion depend on emulator rendering speed.
        compose.mainClock.advanceTimeBy(4_000L)
        compose.waitUntil(6_000) {
            compose.onAllNodesWithContentDescription("Salir de Big Picture").fetchSemanticsNodes().isEmpty() &&
                compose.onAllNodesWithTag("big-picture-style-toggle").fetchSemanticsNodes().isEmpty()
        }
        capture("player-landscape-compact")
        compose.onNodeWithTag("mobile-big-picture").performTouchInput { click() }
        compose.waitUntil(3_000) {
            compose.onAllNodesWithContentDescription("Salir de Big Picture").fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithTag("big-picture-style-toggle").assertIsDisplayed()
        // The Big Picture queue keeps the cover's ambient tint instead of a flat panel.
        compose.onNodeWithContentDescription("Cola de reproducción").performClick()
        compose.onNodeWithText("Cola de reproducción").assertIsDisplayed()
        capture("player-landscape-queue")
        compose.onNodeWithContentDescription("Cerrar reproductor ampliado").performClick()
        compose.onNodeWithTag("mobile-big-picture").assertIsDisplayed()
        compose.onNodeWithContentDescription("Salir de Big Picture").performClick()
        waitForOrientation(Configuration.ORIENTATION_PORTRAIT)
        compose.onNodeWithContentDescription("Cerrar reproductor ampliado").assertIsDisplayed()
        compose.runOnUiThread { compose.activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE }
        waitForOrientation(Configuration.ORIENTATION_LANDSCAPE)
        compose.onNodeWithContentDescription("Salir de Big Picture").assertIsDisplayed().performClick()
        compose.onNodeWithContentDescription("Cerrar reproductor ampliado").assertIsDisplayed()
        compose.runOnUiThread { compose.activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT }
        waitForOrientation(Configuration.ORIENTATION_PORTRAIT)
    }
    private fun waitForOrientation(orientation: Int) {
        compose.waitUntil(10000) { compose.activity.resources.configuration.orientation == orientation }
        // Wait for the system rotation animation after the new configuration is active.
        android.os.SystemClock.sleep(700)
    }
}

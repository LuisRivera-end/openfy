package app.openfy.android

import android.graphics.Bitmap
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Surface
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.data.Song
import app.openfy.android.recognize.Fingerprint
import app.openfy.android.ui.*
import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class RecognitionUiTest {
    @get:Rule val compose = createComposeRule()

    @Test fun signatureUsesSharedRustFixture() {
        val samples = ShortArray(48000) { if (it % 4000 < 24) 12000 else 0 }
        val expected = InstrumentationRegistry.getInstrumentation().context.assets.open("recognition-pulses.txt")
            .bufferedReader().use { it.readText().trim() }
        assertEquals(expected, Fingerprint.create(samples))
        assertNull(Fingerprint.create(shortArrayOf(1)))
    }

    @Test fun recognitionStatesAndActions() {
        val state = mutableStateOf<RecognitionState>(RecognitionState.Listening)
        val song = Song("youtube:sample", "Horizonte", "Luna del Sur")
        val actions = mutableListOf<String>()
        compose.setContent {
            OpenfyTheme {
                Surface(Modifier.fillMaxWidth(), color = OpenfyTheme.colors.surface, contentColor = OpenfyTheme.colors.text) {
                    RecognitionContent(state.value, null, emptyList(), { actions += "close" }, { actions += "retry" },
                        { actions += "settings" }, { actions += "search" }, { state.value = RecognitionState.Found(it) },
                        { actions += "play" }, { actions += "favorite" }, { actions += "add" })
                }
            }
        }
        compose.onNodeWithText("Escuchando…").assertIsDisplayed()
        compose.onNodeWithText("Cancelar").performClick()
        compose.runOnIdle { state.value = RecognitionState.Denied }
        compose.onNodeWithText("Abrir Ajustes").performClick()
        compose.runOnIdle { state.value = RecognitionState.Failure("No encontramos la canción") }
        compose.onNodeWithText("Intentar de nuevo").performClick()
        compose.onNodeWithText("Buscar por texto").performClick()
        compose.runOnIdle { state.value = RecognitionState.Matching }
        compose.onNodeWithText("Buscando…").assertIsDisplayed()
        compose.runOnIdle { state.value = RecognitionState.Review(listOf(song)) }
        compose.onNodeWithText("Horizonte").performClick()
        compose.onNodeWithText("Reproducir").assertIsDisplayed()
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val file = File(instrumentation.targetContext.filesDir, "recognition-result.png")
        instrumentation.uiAutomation.takeScreenshot().let { bitmap ->
            file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            bitmap.recycle()
        }
        compose.onNodeWithText("Favorita").performClick()
        compose.onNodeWithText("Añadir a lista").performClick()
        compose.onNodeWithText("Reproducir").performClick()
        assertEquals(listOf("close", "settings", "retry", "search", "favorite", "add", "play"), actions)
    }
}

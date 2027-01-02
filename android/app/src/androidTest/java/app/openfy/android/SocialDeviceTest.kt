package app.openfy.android

import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.PixelCopy
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import androidx.activity.ComponentActivity
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.social.*
import app.openfy.android.ui.*
import kotlinx.coroutines.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Native Friends. Pass `socialPort` with the port of `scripts/social-local.mjs --test --memory` (through `adb reverse`)
 * to cover the account too. Without it only the signed-out panel and the protected store run.
 */
class SocialDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private var theme by mutableStateOf(OpenfyThemeStyle.Plain to true)

    private fun browsers(view: View = compose.activity.window.decorView): Int = when (view) {
        is WebView -> 1
        is ViewGroup -> (0 until view.childCount).sumOf { browsers(view.getChildAt(it)) }
        else -> 0
    }

    private fun waitFor(what: String, timeout: Long = 20_000, ok: () -> Boolean) {
        val until = SystemClock.elapsedRealtime() + timeout
        do {
            compose.mainClock.advanceTimeByFrame()
            if (ok()) return
            Thread.sleep(60)
        } while (SystemClock.elapsedRealtime() < until)
        fail("Missing $what")
    }
    private fun has(matcher: SemanticsMatcher) = compose.onAllNodes(matcher).fetchSemanticsNodes(false).isNotEmpty()
    private fun button(label: String) = (hasText(label) or hasContentDescription(label)) and hasClickAction()
    private fun tap(label: String) {
        waitFor(label) { has(button(label)) }
        compose.onAllNodes(button(label)).onLast().performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.OnClick)
    }

    private fun snapshot(name: String) {
        Thread.sleep(250)
        compose.mainClock.advanceTimeByFrame()
        val finished = CountDownLatch(1)
        var result = -1
        val window = compose.activity.window
        val view = window.decorView
        val image = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        PixelCopy.request(window, image, { result = it; finished.countDown() }, Handler(Looper.getMainLooper()))
        assertTrue(finished.await(8, TimeUnit.SECONDS))
        assertEquals(PixelCopy.SUCCESS, result)
        File(File(context.filesDir, "qa").apply { mkdirs() }, "$name.png").outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    @Test fun protectedStore() {
        val folder = File(context.noBackupFilesDir, "friends-store-test").apply { deleteRecursively() }
        try {
            val store = FriendsStore(folder)
            val secret = buildJsonObject { put("token", "only-for-tests") }
            store.access("write", "active-session", secret)
            assertEquals(secret, FriendsStore(folder).access("read", "active-session"))
            assertTrue(folder.listFiles()!!.none { "only-for-tests" in String(it.readBytes()) || "active-session" in it.name })
        } finally { folder.deleteRecursively() }
    }

    @Test fun nativePanelAndAccount() = with(SceneStudioProbe(compose)) {
        val port = InstrumentationRegistry.getArguments().getString("socialPort")?.toIntOrNull()
        // Without the local service nothing may leave the device.
        val origin = "http://127.0.0.1:" + (port ?: 9)
        File(context.noBackupFilesDir, "friends-test").deleteRecursively()
        val vm = compose.runOnUiThread { ViewModelProvider(compose.activity)[OpenfyViewModel::class.java] }
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
        fun session() = compose.runOnUiThread { SocialState(vm, scope, origin, "friends-test") }
        var session by mutableStateOf(session())
        fun waitForm(expression: String) = waitFor(expression) { compose.runOnUiThread { browsers() } == 1 && script("!!($expression)") == "true" }
        try {
            compose.runOnUiThread { session.open() }
            compose.setContent {
                val look = resolveTheme(theme.first.name.lowercase().replace("plain", "classic"), if (theme.second) "dark" else "light", theme.second, false, 29, { null })
                OpenfyTheme(look, true) {
                    // A banner that never rests keeps Compose busy on a loaded computer, and the test rule waits for it to be idle.
                    CompositionLocalProvider(LocalReducedMotion provides true) { SocialPanel(vm, session, null, PlayerState(), LibraryState()) }
                }
            }
            waitFor("welcome") { has(hasText("La música\nde tu gente")) }
            assertEquals("The panel must not open a browser", 0, compose.runOnUiThread { browsers() })
            snapshot("friends-welcome")
            if (port != null) {
                tap("Iniciar sesión")
                waitForm("document.querySelector('.of-social') && document.body.innerText.includes('Entorno local de pruebas')")
                script("""
                    window.fill = (selector, value) => {
                        const field = document.querySelector(selector);
                        field.value = value;
                        field.dispatchEvent(new Event('input', {bubbles:true}));
                    };
                    window.button = label => [...document.querySelectorAll('button')].find(b => (b.getAttribute('aria-label') || b.textContent.trim()) === label);
                """.trimIndent())
                assertEquals("\"https://social.openfy.invalid\"", script("location.origin"))
                script("button('Crear cuenta de Openfy').click()")
                waitForm("document.querySelector('.of-login input[autocomplete=username]')")
                assertEquals("true", script("document.documentElement.scrollWidth <= window.innerWidth + 1"))
                snapshot("friends-register")
                script("""
                    const user = 'android_' + Math.random().toString(36).slice(2, 10);
                    fill('input[type=email]', user + '@example.test');
                    fill('input[type=password]', 'Solo-para-pruebas');
                    fill('input[autocomplete=username]', user);
                    document.querySelector('.of-login input[type=checkbox]').click();
                    button('Crear perfil').click();
                """.trimIndent())
                waitFor("own profile") { has(hasTestTag("friend-profile")) && has(button("Editar perfil")) }
                waitFor("closed form") { compose.runOnUiThread { browsers() } == 0 }
                for (style in OpenfyThemeStyle.entries) for (dark in listOf(true, false)) {
                    theme = style to dark
                    snapshot("friends-profile-$style-$dark")
                }
                theme = OpenfyThemeStyle.Plain to true

                tap("Compartir perfil")
                waitFor("profile link") { has(hasText("openfy-profile:v1:", substring = true)) }
                tap("Cerrar")
                tap("Editar perfil")
                waitForm("document.querySelector('button[aria-label=\"Cambiar banner\"]')")
                snapshot("friends-editor")
                // The system gesture first closes the dialog, then leaves the editor.
                script("document.querySelector('button[aria-label=\"Cambiar banner\"]').click()")
                waitForm("document.querySelector('dialog[open]')")
                compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
                waitForm("!document.querySelector('dialog[open]')")
                compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
                waitFor("profile without browser") { has(button("Editar perfil")) && compose.runOnUiThread { browsers() } == 0 }

                tap("Buscar personas")
                waitFor("search over the profile") { has(hasTestTag("friends-drawer")) && has(hasTestTag("friends-query")) }
                compose.onNodeWithTag("friends-query").performTextInput("nadie_con_este_nombre")
                tap("Buscar")
                waitFor("empty result") { has(hasText("Sin coincidencias")) }
                snapshot("friends-search")
                tap("Cerrar Amigos")
                waitFor("profile under the panel") { !has(hasTestTag("friends-drawer")) && has(button("Editar perfil")) }

                compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
                tap("Sesión privada")
                waitFor("private session") { has(hasText("Tu actividad está oculta en todos los equipos. El", substring = true)) }
                for (style in OpenfyThemeStyle.entries) for (dark in listOf(true, false)) {
                    theme = style to dark
                    snapshot("friends-people-$style-$dark")
                }
                theme = OpenfyThemeStyle.Plain to true

                // A new process finds the account in the protected store.
                compose.runOnUiThread { session.release() }
                session = session()
                compose.runOnUiThread { session.open() }
                waitFor("restored account") { has(hasText("Tu actividad está oculta en todos los equipos. El", substring = true)) }
                tap("Mi perfil")
                tap("Cerrar sesión")
                waitFor("confirmation") { has(hasText("¿Cerrar sesión?")) }
                tap("Cerrar sesión")
                waitFor("signed out") { has(hasText("La música\nde tu gente")) }
            }
            tap("Cerrar Amigos")
            waitFor("closed") { !session.showing && !session.started && !has(hasTestTag("social-panel")) }
        } finally {
            compose.runOnUiThread { session.release(); scope.cancel() }
            File(context.noBackupFilesDir, "friends-test").deleteRecursively()
        }
    }
}

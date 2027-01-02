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

    /** Dialogs have their own window, so this one captures the whole screen. */
    private fun screen(name: String) {
        Thread.sleep(400)
        compose.mainClock.advanceTimeByFrame()
        val image = checkNotNull(InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot())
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

    @Test fun nativePanelAndAccount() {
        val port = InstrumentationRegistry.getArguments().getString("socialPort")?.toIntOrNull()
        // Without the local service nothing may leave the device.
        val origin = "http://127.0.0.1:" + (port ?: 9)
        File(context.noBackupFilesDir, "friends-test").deleteRecursively()
        val vm = compose.runOnUiThread { ViewModelProvider(compose.activity)[OpenfyViewModel::class.java] }
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
        fun session() = compose.runOnUiThread { SocialState(vm, scope, origin, "friends-test") }
        var session by mutableStateOf(session())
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
                waitFor("native access") { has(hasText("Entorno local de pruebas. Usa datos ficticios.")) }
                tap("Crear cuenta de Openfy")
                waitFor("register") { has(hasTestTag("form-handle")) }
                snapshot("friends-register")
                val user = "android_" + System.nanoTime().toString(36).takeLast(8)
                // Typing is covered by the forms themselves. Here each answer waits for the session.
                fun fill(key: String, value: JsonElement) {
                    compose.runOnUiThread { session.input("auth", key, value, 1) }
                    if (key != "password") waitFor(key) { session.forms["auth"]?.nodes?.any { it.key == key && it.value == value } == true }
                }
                fill("email", JsonPrimitive("moderador@example.test"))
                fill("password", JsonPrimitive("Solo-para-pruebas"))
                fill("handle", JsonPrimitive(user))
                fill("name", JsonPrimitive("Aurora Ríos"))
                fill("terms", JsonPrimitive(true))
                assertEquals("The access form must not open a browser", 0, compose.runOnUiThread { browsers() })
                tap("Crear perfil")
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
                fun sheet() = session.forms["edit"]?.sheet?.key
                waitFor("native editor") { has(hasTestTag("form-bio")) }
                snapshot("friends-editor")
                // The system gesture first closes the dialog, then leaves the editor.
                tap("Cambiar banner")
                waitFor("banner menu") { sheet() == "menu" && has(hasTestTag("form-sheet-menu")) }
                screen("friends-menu")
                tap("Cerrar")
                waitFor("closed menu") { sheet() == null && !has(hasTestTag("form-sheet-menu")) }
                tap("Elegir canción")
                waitFor("songs") { has(hasTestTag("form-sheet-songs")) }
                screen("friends-songs")
                tap("Cerrar")
                waitFor("closed songs") { sheet() == null }
                // The local service does not review what this address uploads.
                for (banner in listOf(true, false)) {
                    tap(if (banner) "Cambiar banner" else "Cambiar foto de perfil")
                    waitFor("menu") { sheet() == "menu" }
                    compose.runOnUiThread { session.input("edit", "@dismiss") }
                    waitFor("closed menu") { sheet() == null }
                    val file = File(context.cacheDir, "friends-pick.png")
                    Bitmap.createBitmap(900, 600, Bitmap.Config.ARGB_8888).also { image ->
                        android.graphics.Canvas(image).drawPaint(android.graphics.Paint().apply {
                            shader = android.graphics.LinearGradient(0f, 0f, 900f, 600f, 0xffe06c3c.toInt(), 0xff3050c8.toInt(), android.graphics.Shader.TileMode.CLAMP)
                        })
                        file.outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
                    }
                    compose.runOnUiThread { session.pick("edit", android.net.Uri.fromFile(file), banner) }
                    waitFor("crop") { sheet() == "crop" && has(hasTestTag("form-crop-area")) }
                    compose.onNodeWithTag("form-crop-area").performTouchInput { swipe(center, center + androidx.compose.ui.geometry.Offset(0f, 60f)) }
                    screen(if (banner) "friends-crop-banner" else "friends-crop-photo")
                    compose.onNodeWithTag("form-crop-save").performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.OnClick)
                    waitFor("upload") { sheet() == null }
                    file.delete()
                    assertEquals("", session.view?.error)
                }
                snapshot("friends-editor-media")
                assertEquals("The editor must not open a browser", 0, compose.runOnUiThread { browsers() })
                tap("Cambiar banner")
                waitFor("menu before the gesture") { sheet() == "menu" }
                compose.runOnUiThread { session.back() }
                waitFor("dialog closed by the gesture") { sheet() == null && session.view?.route == "edit" }
                compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
                waitFor("profile without browser") { has(button("Editar perfil")) && compose.runOnUiThread { browsers() } == 0 }

                fun privacy(key: String) = session.forms["privacy"]?.nodes?.firstOrNull { it.key == key }
                compose.runOnUiThread { session.command("privacy") }
                waitFor("native privacy") { has(hasTestTag("form-discover")) }
                assertEquals("Privacy must not open a browser", 0, compose.runOnUiThread { browsers() })
                snapshot("friends-privacy")
                compose.runOnUiThread { session.input("privacy", "audience.last", JsonPrimitive("selected")) }
                waitFor("people") { has(hasTestTag("form-audience.last.query")) }
                tap("Vista previa de los permisos")
                waitFor("permissions") { has(hasText("Invitado: nada", substring = true)) }
                compose.onNodeWithTag("form-preview").performScrollTo()
                snapshot("friends-privacy-people")
                compose.runOnUiThread { session.input("privacy", "audience.last", JsonPrimitive("friends")); session.input("privacy", "discover", JsonPrimitive(false)) }
                waitFor("choices") { privacy("audience.last")?.value == JsonPrimitive("friends") && privacy("discover")?.value == JsonPrimitive(false) }
                tap("Guardar privacidad")
                waitFor("saved privacy") { session.view?.route == "mine" && has(button("Editar perfil")) }
                compose.runOnUiThread { session.command("privacy") }
                waitFor("stored choices") { privacy("audience.last")?.value == JsonPrimitive("friends") && privacy("discover")?.value == JsonPrimitive(false) }
                compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
                waitFor("profile after privacy") { session.view?.route == "mine" && has(button("Editar perfil")) }

                fun node(route: String, key: String) = session.forms[route]?.let { form -> (form.nodes + form.sheet?.nodes.orEmpty()).firstOrNull { node ->
                    node.key == key || node.items.any { it.key == key } } }
                fun send(route: String, key: String, value: JsonElement = JsonNull) = compose.runOnUiThread { session.input(route, key, value) }
                fun leave() {
                    compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
                    waitFor("profile after the form") { session.view?.route == "mine" && has(button("Editar perfil")) }
                }
                for ((route, ready) in listOf("account" to "signout", "backup" to "submit", "moderation" to "")) {
                    compose.runOnUiThread { session.command(route) }
                    waitFor("native $route") { session.view?.route == route && session.forms[route]?.busy == false && (ready.isEmpty() || has(hasTestTag("form-$ready"))) }
                    snapshot("friends-$route")
                    if (route == "account") {
                        send(route, "signout")
                        waitFor("leave") { has(hasTestTag("form-sheet-leave")) }
                        screen("friends-leave")
                        tap("Cerrar")
                        waitFor("stay") { session.forms[route]?.sheet == null && !has(hasTestTag("form-sheet-leave")) }
                    }
                    if (route == "backup") {
                        send(route, "protect")
                        waitFor("recovery code") { node(route, "generated")?.text.orEmpty().length > 60 }
                        snapshot("friends-backup-code")
                        send(route, "cancel")
                        waitFor("automatic") { node(route, "generated") == null }
                    }
                    leave()
                }

                // Three catalogue songs in the isolated library of the debug build.
                val repository = vm.app.repository
                val list = kotlinx.coroutines.runBlocking {
                    repository.createPlaylist("Ruta de la costa").also { row ->
                        repeat(3) {
                            val song = Json.encodeToString(app.openfy.android.provider.YouTubeSongRef("qaSong0000$it", "Marea ${it + 1}", listOf("Aurora Ríos"), "Costa", duration = 180.0 + it))
                            repository.addToPlaylist(row, app.openfy.android.data.Song("youtube:qaSong0000$it", "Marea ${it + 1}", metadata = song))
                        }
                    }
                }
                try {
                    compose.runOnUiThread { session.libraryChanged(); session.command("share") }
                    val local = { session.forms["share"]?.nodes?.firstOrNull { it.key.startsWith("local.") && it.label == "Ruta de la costa" } }
                    waitFor("share over the profile") { has(hasTestTag("friends-share")) }
                    try { waitFor("local") { local() != null } } catch (e: AssertionError) { snapshot("friends-share-fail"); fail(session.view?.error + session.forms["share"]?.nodes?.map { it.key + "=" + it.label + it.text }) }
                    snapshot("friends-share")
                    send("share", local()!!.key)
                    waitFor("permissions") { node("share", "audience") != null }
                    send("share", "audience", JsonPrimitive("friends"))
                    waitFor("valid permissions") { node("share", "submit")?.disabled == false }
                    snapshot("friends-share-permissions")
                    send("share", "submit")
                    waitFor("published") { node("share", "copyLink") != null && node("share", "track.2") != null }
                    send("share", "copyLink")
                    waitFor("copied link") { node("share", "copyLink")?.items?.any { it.label == "Copiado" } == true }
                    snapshot("friends-share-published")
                    repeat(2) { step ->
                        compose.runOnUiThread { session.back() }
                        waitFor("back $step") { if (step == 0) node("share", "tab") != null else session.view?.route == "mine" }
                    }
                    waitFor("list in the profile") { session.view?.profile?.lists?.size == 1 }
                    compose.runOnUiThread { session.command("playlist", session.view!!.profile!!.lists!!.first().id) }
                    waitFor("native playlist") { has(hasTestTag("form-filter")) && node("playlist", "track.2") != null }
                    snapshot("friends-playlist")
                    send("playlist", "withdraw")
                    waitFor("withdraw confirmation") { has(hasTestTag("form-sheet-confirm")) }
                    send("playlist", "confirmRun")
                    waitFor("withdrawn") { session.view?.route == "mine" && session.view?.profile?.lists.isNullOrEmpty() }
                } finally { kotlinx.coroutines.runBlocking { repository.deletePlaylist(list) } }

                compose.runOnUiThread { session.command("near") }
                waitFor("native near") { has(hasTestTag("form-invite")) }
                send("near", "invite")
                waitFor("invitation") { (node("near", "qr")?.bits?.length ?: 0) > 400 && has(hasTestTag("form-qr")) }
                snapshot("friends-near")
                val invitation = node("near", "code")!!.text
                compose.runOnUiThread { session.found("scan", invitation) }
                waitFor("own invitation") { node("near", "keep") != null }
                send("near", "revoke")
                waitFor("cancelled invitation") { node("near", "qr") == null }
                assertEquals("No form may open a browser", 0, compose.runOnUiThread { browsers() })
                compose.runOnUiThread { session.command("mine") }
                waitFor("profile after near") { session.view?.route == "mine" && has(button("Editar perfil")) }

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

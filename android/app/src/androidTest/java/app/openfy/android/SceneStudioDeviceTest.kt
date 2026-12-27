package app.openfy.android

import android.content.Context
import android.graphics.Bitmap
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.AndroidComposeTestRule
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.data.Song
import app.openfy.android.lyrics.LyricsLine
import app.openfy.android.ui.OpenfyViewModel
import app.openfy.android.ui.SceneStudio
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class SceneStudioDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    @Test fun studioToStage() = with(SceneStudioProbe(compose)) {
        val editor = mutableStateOf(true)
        val menu = mutableStateOf(false)
        val vm = compose.runOnUiThread { ViewModelProvider(compose.activity)[OpenfyViewModel::class.java] }
        val preferences = compose.activity.getSharedPreferences("scenes-studio", Context.MODE_PRIVATE)
        val saved = preferences.getString("choices", null)
        preferences.edit().remove("choices").commit()
        try {
            compose.setContent {
                key(editor.value) {
                    SceneStudio(vm, Song("test", "Horizonte", "Openfy", duration = 32000), Modifier.fillMaxSize(),
                        effects = true, motion = true, settings = editor.value,
                        lines = if (editor.value) null else listOf(LyricsLine(0.0, "La noche se ilumina")),
                        editing = menu.value, onMenu = { menu.value = it })
                }
            }
            waitFor("document.querySelector('.scenes-gallery')")
            capture("editor")
            assertEquals("true", script("document.querySelector('.scenes-studio-preview').clientHeight > 100 && document.querySelector('.mobile-editor').clientHeight >= innerHeight - 2"))
            click("scene-tile-nebula", "studio-preset-spiral-galaxy", "scene-spatial-3d")
            val selected = "document.querySelector('.scenes') && document.querySelector('.scenes').dataset.variant === 'spiral-galaxy'"
            waitFor(selected)
            capture("galaxy")
            assertTrue(preferences.getString("choices", "")!!.contains("spiral-galaxy"))
            compose.runOnIdle { editor.value = false }
            compose.waitForIdle()
            compose.onNodeWithTag("studio-stage").assertExists()
            waitFor("document.querySelector('.native-stage') && " + selected)
            capture("player")
            assertEquals("true", script("document.querySelector('.scenes').clientHeight >= innerHeight - 2"))
            waitFor("document.querySelector('.scenes[data-spatial=\"3d\"]') || " +
                "document.querySelector('.scenes-still img[src*=\"3d-spiral-galaxy\"]')")
            waitFor("document.querySelector('.scenes-word.is-current')")
            compose.runOnIdle { menu.value = true }
            compose.waitForIdle()
            waitFor("document.querySelector('.scenes-menu')")
            capture("picker")
            assertEquals("true", script("document.querySelector('.scenes-menu').clientHeight > 150"))
            click("studio-tab-color", "popover-color-mode-preset", "popover-color-preset-obsidian-gold")
            waitFor("document.querySelector('.scenes[data-color-mode=preset]')")
            capture("color")
            click("studio-tab-style", "popover-layout-center", "popover-typography-mono", "popover-hud-style-floating")
            waitFor("document.querySelector('.scenes[data-layout=center][data-typography=mono]')")
            waitFor("document.querySelector('.scenes-stack').clientWidth > 100 && " +
                "document.querySelector('.scenes-word.is-current').offsetHeight > 14")
            capture("style")
            script("document.querySelector('.mobile-close').click()")
            waitFor("!document.querySelector('.scenes-menu')")
            waitFor("document.querySelector('.scenes-header-track[data-hud-style=floating]')")
            compose.waitUntil(5_000) { preferences.getString("choices", "")!!.contains("obsidian-gold") }
            compose.runOnIdle { editor.value = true }
            compose.waitForIdle()
            waitFor("document.querySelector('.mobile-editor .scenes[data-layout=center][data-typography=mono][data-color-mode=preset]')")
            waitFor(selected)
        } finally {
            preferences.edit().putString("choices", saved).commit()
        }
    }
}

internal class SceneStudioProbe(private val compose: AndroidComposeTestRule<*, *>) {
    private fun find(view: View): WebView? {
        if (view is WebView) return view
        if (view is ViewGroup) for (i in 0 until view.childCount) find(view.getChildAt(i))?.let { return it }
        return null
    }

    fun script(code: String): String {
        var result = "null"
        val done = CountDownLatch(1)
        compose.runOnUiThread {
            val web = find(compose.activity.window.decorView)
            if (web == null) done.countDown() else web.evaluateJavascript(code) { result = it; done.countDown() }
        }
        assertTrue(done.await(6, TimeUnit.SECONDS))
        return result
    }

    fun click(vararg ids: String) {
        for (id in ids) {
            val element = "document.querySelector('[data-testid=" + id + "]')"
            waitFor(element)
            script(element + ".click()")
        }
    }

    fun waitFor(check: String) {
        val limit = System.currentTimeMillis() + 20000
        do {
            compose.waitForIdle()
            if (script("!!(" + check + ")") == "true") return
            Thread.sleep(150)
        } while (System.currentTimeMillis() < limit)
        fail("Missing " + check + " " + script("location.href + ' ' + document.body.innerText.slice(0,180)"))
    }

    fun capture(name: String) {
        compose.waitForIdle()
        val drawn = CountDownLatch(1)
        compose.runOnUiThread {
            val view = requireNotNull(find(compose.activity.window.decorView))
            view.postVisualStateCallback(1L, object : WebView.VisualStateCallback() {
                override fun onComplete(requestId: Long) { drawn.countDown() }
            })
        }
        assertTrue("Missing visible frame " + name, drawn.await(18, TimeUnit.SECONDS))
        compose.waitForIdle()
        Thread.sleep(550)
        compose.waitForIdle()
        val shot = InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot()
        val directory = File(compose.activity.filesDir, "qa").apply { mkdirs() }
        val image = File(directory, name + ".png")
        image.outputStream().use { shot.compress(Bitmap.CompressFormat.PNG, 100, it) }
        shot.recycle()
    }
}

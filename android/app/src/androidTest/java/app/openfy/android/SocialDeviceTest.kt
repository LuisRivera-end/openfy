package app.openfy.android

import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.ui.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class SocialDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private fun snapshot(name: String) {
        android.util.Log.i("OpenfySocialTest", "Capturing $name")
        // A successful DOM query can precede the first visible frame of the next screen.
        fun findWebView(view: View): WebView? {
            if (view is WebView) return view
            if (view is ViewGroup) for (i in 0 until view.childCount) findWebView(view.getChildAt(i))?.let { return it }
            return null
        }
        val drawn = CountDownLatch(1)
        compose.runOnUiThread {
            val web = requireNotNull(findWebView(compose.activity.window.decorView))
            web.postVisualStateCallback(1L, object : WebView.VisualStateCallback() {
                override fun onComplete(requestId: Long) {
                    web.invalidate()
                    web.postOnAnimation { web.postOnAnimation { drawn.countDown() } }
                }
            })
        }
        assertTrue("Missing frame $name", drawn.await(12, TimeUnit.SECONDS))
        val finished = CountDownLatch(1)
        var result = -1
        val bitmap = compose.runOnUiThread {
            val window = compose.activity.window
            val view = window.decorView
            Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888).also { image ->
                PixelCopy.request(window, image, { result = it; finished.countDown() }, Handler(Looper.getMainLooper()))
            }
        }
        assertTrue(finished.await(8, TimeUnit.SECONDS))
        assertEquals(PixelCopy.SUCCESS, result)
        // Reading compose.activity on the instrumentation thread calls waitForIdleSync.
        // A continuously animating WebView may never idle, even after PixelCopy completed.
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val dir = File(context.filesDir, "qa").apply { mkdirs() }
        File(dir, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        bitmap.recycle()
    }

    @Test fun packagedPanelAndStorage() = with(SceneStudioProbe(compose)) {
        // The animated WebView can keep Espresso busy even after the requested DOM is visible.
        // Bound each condition by the monotonic clock, independently of rendering idleness.
        fun waitForSocial(expression: String) {
            val until = android.os.SystemClock.elapsedRealtime() + 20_000
            android.util.Log.i("OpenfySocialTest", "Waiting for $expression")
            do {
                compose.mainClock.advanceTimeByFrame()
                if (script("!!($expression)") == "true") return
                Thread.sleep(125)
            } while (android.os.SystemClock.elapsedRealtime() < until)
            val state = script("JSON.stringify([document.readyState,location.origin,typeof window.openfyReceiveSocial,(document.querySelector('h2') || {}).innerText,!!document.querySelector('[role=alert]')])")
            fail("Missing $expression. WebView state: $state")
        }
        val vm = compose.runOnUiThread { ViewModelProvider(compose.activity)[OpenfyViewModel::class.java] }
        val session = SocialState(compose.activity).apply { open() }
        compose.setContent { SocialPanel(vm, session, null, PlayerState(), LibraryState()) }
        waitForSocial("document.querySelector('.of-native .of-title')")
        assertEquals("\"https://social.openfy.invalid\"", script("location.origin"))
        script("crypto.subtle.generateKey({name:'AES-GCM',length:256},false,['encrypt','decrypt']).then(k=>window.keyReady=!k.extractable)")
        waitForSocial("window.keyReady && window.indexedDB")
        assertEquals("true", script("document.documentElement.scrollWidth <= window.innerWidth + 1"))
        val port = InstrumentationRegistry.getArguments().getString("socialPort")?.toIntOrNull()
        if (port != null) {
            require(port in 1024..65535)
            script("""
                window.fill = (selector, value) => {
                    const field = document.querySelector(selector);
                    field.value = value;
                    field.dispatchEvent(new Event('input', {bubbles:true}));
                };
                window.button = label => [...document.querySelectorAll('.of-social button')].find(b => (b.getAttribute('aria-label') || b.textContent.trim()) === label);
                window.fits = () => [...document.querySelectorAll('.of-head button,.of-banner,.of-id,.of-message')].every(el =>
                    el.getBoundingClientRect().right <= window.innerWidth + 1 && el.getBoundingClientRect().left >= -1);
            """.trimIndent())
            waitForSocial("button('Iniciar sesión') || button('Mi perfil')")
            if (script("!!button('Mi perfil')") == "true") {
                assertEquals("\"http://127.0.0.1:$port\"", script("localStorage.getItem('openfy-social-origin')"))
                script("button('Mi perfil').click()")
                waitForSocial("button('Cuenta') && document.body.innerText.includes('@android_')")
                script("button('Cuenta').click()")
                waitForSocial("button('Cerrar sesión')")
                script("button('Cerrar sesión').click()")
                waitForSocial("document.querySelector('.of-dialog .of-signout')")
                script("document.querySelector('.of-dialog .of-signout').click()")
                waitForSocial("button('Iniciar sesión')")
            }
            script("localStorage.setItem('openfy-social-origin','http://127.0.0.1:$port'); button('Iniciar sesión').click()")
            waitForSocial("button('Crear cuenta de Openfy') && document.body.innerText.includes('Entorno local de pruebas')")
            waitForSocial("!document.querySelector('input[type=url]') && !document.body.innerText.includes('127.0.0.1')")
            assertEquals("\"http://127.0.0.1:$port\"", script("localStorage.getItem('openfy-social-origin')"))
            script("button('Crear cuenta de Openfy').click()")
            waitForSocial("document.querySelector('.of-login input[autocomplete=username]')")
            assertEquals("true", script("""
                (() => {
                    const luminance = color => color.match(/[\d.]+/g).slice(0, 3).reduce((total, v, i) => {
                        const n = Number(v) / 255;
                        return total + [0.2126, 0.7152, 0.0722][i] * (n <= 0.04045 ? n / 12.92 : ((n + 0.055) / 1.055) ** 2.4);
                    }, 0);
                    const fields = [...document.querySelectorAll('.of-login input:not([type=checkbox]),.of-login select')];
                    return fields.length >= 5 && fields.every(field => {
                        const style = getComputedStyle(field);
                        const fg = luminance(style.color), bg = luminance(style.backgroundColor);
                        return getComputedStyle(field.parentElement).display === 'grid' && field.offsetHeight >= 44 &&
                            style.backgroundColor !== 'rgba(0, 0, 0, 0)' && (Math.max(fg,bg) + 0.05) / (Math.min(fg,bg) + 0.05) >= 4.5;
                    });
                })()
            """.trimIndent()))
            snapshot("social-register")
            script("""
                const user = 'android_' + Math.random().toString(36).slice(2, 10);
                fill('input[type=email]', user + '@example.test');
                fill('input[type=password]', 'Solo-para-pruebas');
                fill('input[autocomplete=username]', user);
                document.querySelector('.of-login input[type=checkbox]').click();
            """.trimIndent())
            script("button('Crear perfil').click()")
            waitForSocial("button('Editar perfil') && !document.querySelector('[role=alert]')")
            waitForSocial("fits()")
            snapshot("social-profile")
            script("button('Compartir perfil').click()")
            waitForSocial("document.querySelector('.of-dialog input') && document.querySelector('.of-dialog input').value.startsWith('openfy-profile:v1:') && !document.querySelector('.of-progress')")
            snapshot("social-share")
            script("button('Cerrar').click()")
            waitForSocial("!document.querySelector('.of-dialog')")
            script("button('Editar perfil').click()")
            waitForSocial("button('Cambiar banner') && !button('Elegir banner')")
            script("button('Cambiar banner').click()")
            waitForSocial("button('Elegir banner') && button('Ver banner').disabled && button('Quitar banner').disabled")
            snapshot("social-editor")
            script("button('Cerrar').click()")
            waitForSocial("!document.querySelector('.of-dialog')")
            assertEquals("true", script("document.documentElement.scrollWidth <= window.innerWidth + 1"))
            script("document.querySelector('.of-title').click()")
            waitForSocial("button('Sesión privada')")
            script("button('Sesión privada').click()")
            waitForSocial("document.body.innerText.includes('Tu actividad está oculta')")
            waitForSocial("fits()")
            snapshot("social-friends")
        }
        script("document.querySelector('[aria-label=\"Cerrar Amigos\"]').click()")
        compose.waitUntil(4000) { !session.showing }
        waitForSocial("!document.querySelector('.of-social')")
        compose.runOnUiThread { session.open() }
        waitForSocial("document.querySelector('.of-native .of-title')")
        assertEquals("true", script("window.keyReady"))
        if (port != null) {
            waitForSocial("document.body.innerText.includes('Tu actividad está oculta')")
            script("button('Mi perfil').click()")
            waitForSocial("button('Cuenta')")
            script("button('Cuenta').click()")
            waitForSocial("button('Cerrar sesión')")
            script("button('Cerrar sesión').click()")
            waitForSocial("document.querySelector('.of-dialog .of-signout')")
            script("document.querySelector('.of-dialog .of-signout').click()")
            waitForSocial("button('Iniciar sesión')")
        }
    }
}

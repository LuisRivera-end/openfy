package app.openfy.android

import android.graphics.Bitmap
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.datastore.preferences.core.edit
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.data.ListeningRow
import app.openfy.android.data.ListeningSessionRow
import app.openfy.android.data.Song
import app.openfy.android.recap.RecapArtistPhotos
import app.openfy.android.ui.LanguagePref
import app.openfy.android.ui.LocaleEsMx
import app.openfy.android.ui.OpenfyViewModel
import app.openfy.android.ui.ThemeClassic
import app.openfy.android.ui.ThemeModePref
import app.openfy.android.ui.ThemePref
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/**
 * Instrumented QA & visual capture runner for «Tu resumen» on Android.
 * Run with `-e recapQa true` to seed emulator listening rows and capture all story screens at 1080x2400.
 */
class RecapQaTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val args get() = InstrumentationRegistry.getArguments()
    private val app get() = compose.activity.application as OpenfyApplication
    private val model get() = ViewModelProvider(compose.activity)[OpenfyViewModel::class.java]

    private fun main(block: () -> Unit) = runBlocking { withContext(Dispatchers.Main) { block() } }

    private fun settle(ms: Long) {
        compose.waitForIdle()
        Thread.sleep(ms)
        compose.waitForIdle()
    }

    private val capturePool = Executors.newFixedThreadPool(2)

    private var lastFrame: IntArray? = null

    private fun capture(dir: File, name: String, webView: WebView? = null) {
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        val deadline = System.currentTimeMillis() + 6_000
        var frame = checkNotNull(automation.takeScreenshot())
        if (webView != null) {
            // The emulator can return the preceding composition even after the DOM has changed.
            while (true) {
                val sample = IntArray(144) { i ->
                    frame.getPixel(frame.width * (i % 12 + 1) / 13, frame.height * (i / 12 + 2) / 18)
                }
                if (!sample.contentEquals(lastFrame)) {
                    lastFrame = sample
                    break
                }
                frame.recycle()
                check(System.currentTimeMillis() < deadline) { "Previous frame still visible for $name" }
                webView.postInvalidate()
                Thread.sleep(250)
                frame = checkNotNull(automation.takeScreenshot())
            }
        }
        val bitmap = frame
        capturePool.execute {
            try {
                FileOutputStream(File(dir, "$name.png")).use { out ->
                    bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
                }
            } finally {
                bitmap.recycle()
            }
        }
    }

    private fun flushCaptures() {
        capturePool.shutdown()
        capturePool.awaitTermination(90, TimeUnit.SECONDS)
    }

    private suspend fun resolveRealTrack(
        query: String,
        fallbackVideoId: String,
        fallbackTitle: String,
        fallbackArtist: String,
        fallbackAlbum: String,
        fallbackArtwork: String,
        fallbackArtistId: String?,
        fallbackAlbumId: String,
        genre: String,
        durationMs: Long,
    ): Song {
        val searchHit = runCatching {
            app.provider.call(
                "search",
                buildJsonObject {
                    put("query", query)
                    put("kind", "songs")
                },
                timeoutMillis = 6_000L,
            )
        }.getOrNull()
        val songsArr = searchHit?.get("songs") as? JsonArray
        val match = songsArr?.firstOrNull() as? JsonObject
        val realVid = match?.get("videoId")?.jsonPrimitive?.contentOrNull?.takeIf(String::isNotBlank) ?: fallbackVideoId
        val realArtwork = match?.get("artwork")?.jsonPrimitive?.contentOrNull?.takeIf(String::isNotBlank) ?: fallbackArtwork
        val artistRefs = match?.get("artistRefs") as? JsonArray
        val firstRefId = (artistRefs?.firstOrNull() as? JsonObject)?.get("id")?.jsonPrimitive?.contentOrNull?.takeIf(String::isNotBlank) ?: fallbackArtistId
        val realAlbumId = match?.get("albumId")?.jsonPrimitive?.contentOrNull?.takeIf(String::isNotBlank) ?: fallbackAlbumId
        return Song(
            id = "youtube:$fallbackVideoId",
            title = fallbackTitle,
            artist = fallbackArtist,
            album = fallbackAlbum,
            duration = durationMs,
            artwork = realArtwork,
            source = "youtube",
            artistId = firstRefId,
            albumId = realAlbumId,
            saved = true,
            metadata = buildJsonObject {
                put("artists", JsonArray(fallbackArtist.split(",").map { JsonPrimitive(it.trim()) }))
                if (!firstRefId.isNullOrBlank()) {
                    put("artistRefs", JsonArray(listOf(buildJsonObject {
                        put("id", firstRefId)
                        put("name", fallbackArtist.split(",").first().trim())
                    })))
                }
                put("genres", JsonArray(listOf(JsonPrimitive(genre))))
                put("resolvedVideoId", realVid)
            }.toString(),
        )
    }

    private fun seedListeningHistory() = runBlocking {
        val dao = app.database.library()
        // Resolve real YouTube Music covers & channel IDs in-process so every slide displays real art.
        val songs = listOf(
            resolveRealTrack(
                query = "BAILE INoLVIDABLE Bad Bunny",
                fallbackVideoId = "a1b2c3d4e5f",
                fallbackTitle = "BAILE INoLVIDABLE",
                fallbackArtist = "Bad Bunny",
                fallbackAlbum = "DeBÍ TiRAR MáS FOToS",
                fallbackArtwork = "https://i.ytimg.com/vi/GCdwKhTtNNw/maxresdefault.jpg",
                fallbackArtistId = "UCmBA_wu8xGg1OfOkfW13Q0Q",
                fallbackAlbumId = "MPREb_badbunny_dtmf",
                genre = "Reggaetón",
                durationMs = 367_000L,
            ),
            resolveRealTrack(
                query = "Moscow Mule Bad Bunny",
                fallbackVideoId = "6aP43B7N5yA",
                fallbackTitle = "Moscow Mule",
                fallbackArtist = "Bad Bunny",
                fallbackAlbum = "Un Verano Sin Ti",
                fallbackArtwork = "https://i.ytimg.com/vi/GCdwKhTtNNw/maxresdefault.jpg",
                fallbackArtistId = "UCmBA_wu8xGg1OfOkfW13Q0Q",
                fallbackAlbumId = "MPREb_uvst",
                genre = "Reggaetón",
                durationMs = 245_000L,
            ),
            resolveRealTrack(
                query = "Sweater Weather The Neighbourhood",
                fallbackVideoId = "xVwe_l6o94M",
                fallbackTitle = "Sweater Weather",
                fallbackArtist = "The Neighbourhood",
                fallbackAlbum = "I Love You.",
                fallbackArtwork = "https://i.ytimg.com/vi/GCdwKhTtNNw/maxresdefault.jpg",
                fallbackArtistId = "UCDAXusPgJG-5vS_X_41aT-g",
                fallbackAlbumId = "MPREb_iloveyou",
                genre = "Alternative rock",
                durationMs = 240_000L,
            ),
            resolveRealTrack(
                query = "Y LLORO Junior H",
                fallbackVideoId = "k8W2cM9jT4E",
                fallbackTitle = "Y LLORO",
                fallbackArtist = "Junior H",
                fallbackAlbum = "\$AD BOYZ 4 LIFE II",
                fallbackArtwork = "https://i.ytimg.com/vi/GCdwKhTtNNw/maxresdefault.jpg",
                fallbackArtistId = null,
                fallbackAlbumId = "MPREb_sadboyz",
                genre = "Regional mexicano",
                durationMs = 179_000L,
            ),
            resolveRealTrack(
                query = "TQM Fuerza Regida",
                fallbackVideoId = "n3R8pQ1vZ2L",
                fallbackTitle = "TQM",
                fallbackArtist = "Fuerza Regida",
                fallbackAlbum = "Pa las Baby's Y Belikeada",
                fallbackArtwork = "https://i.ytimg.com/vi/GCdwKhTtNNw/maxresdefault.jpg",
                fallbackArtistId = null,
                fallbackAlbumId = "MPREb_fuerza",
                genre = "Regional mexicano",
                durationMs = 158_000L,
            ),
            resolveRealTrack(
                query = "Ella Baila Sola Eslabon Armado",
                fallbackVideoId = "m7T4bW9cQ8X",
                fallbackTitle = "Ella Baila Sola",
                fallbackArtist = "Eslabon Armado, Peso Pluma",
                fallbackAlbum = "DESVELADO",
                fallbackArtwork = "https://i.ytimg.com/vi/GCdwKhTtNNw/maxresdefault.jpg",
                fallbackArtistId = null,
                fallbackAlbumId = "MPREb_desvelado",
                genre = "Regional mexicano",
                durationMs = 165_000L,
            ),
        )
        songs.forEach { dao.putSong(it) }

        // Prior history ensures the weekly winner can also be a previously known song.
        val rows = listOf(
            ListeningRow("2025-10-15:youtube:6aP43B7N5yA", "youtube:6aP43B7N5yA", "2025-10-15", 1_200_000L, 4, 1760540000000L),
            ListeningRow("2026-08-01:youtube:a1b2c3d4e5f", "youtube:a1b2c3d4e5f", "2026-08-01", 6_240_000L, 18, 1785580000000L),
            ListeningRow("2026-08-02:youtube:a1b2c3d4e5f", "youtube:a1b2c3d4e5f", "2026-08-02", 4_800_000L, 12, 1785660000000L),
            ListeningRow("2026-08-03:youtube:6aP43B7N5yA", "youtube:6aP43B7N5yA", "2026-08-03", 12_540_000L, 57, 1785750000000L),
            ListeningRow("2026-08-09:youtube:xVwe_l6o94M", "youtube:xVwe_l6o94M", "2026-08-09", 3_600_000L, 15, 1786270000000L),
            ListeningRow("2026-08-16:youtube:k8W2cM9jT4E", "youtube:k8W2cM9jT4E", "2026-08-16", 3_600_000L, 20, 1786870000000L),
            ListeningRow("2026-08-23:youtube:n3R8pQ1vZ2L", "youtube:n3R8pQ1vZ2L", "2026-08-23", 3_480_000L, 22, 1787480000000L),
            ListeningRow("2026-08-30:youtube:m7T4bW9cQ8X", "youtube:m7T4bW9cQ8X", "2026-08-30", 3_300_000L, 20, 1788080000000L),
        )
        rows.forEach { dao.putListening(it) }
        // Daily totals do not contain an hour. Seed one non-synthetic session for the clock.
        dao.upsertSession(ListeningSessionRow(
            id = "recap-qa-hour", deviceId = "recap-qa", sequence = 1, syncedSequence = 1,
            trackKey = "youtube:6aP43B7N5yA", entryJson = "{}", startedAt = 1785750000000L,
            updatedAt = 1785750180000L, listenedMs = 180000L, daysJson = """{"2026-08-03":180000}""",
        ))
    }

    @Test
    fun captureRecapFlowsAndVerifySemantics() {
        assumeTrue(args.getString("recapQa") == "true")

        runBlocking {
            app.themePreferences.edit {
                it[ThemePref] = ThemeClassic
                it[ThemeModePref] = "dark"
                it[LanguagePref] = LocaleEsMx
            }
            // Reset recap seen & muted for clean QA capture
            app.preferences.edit { prefs ->
                prefs.asMap().keys.filter { it.name == "recap-seen" || it.name == "recap-muted" }.forEach {
                    prefs.remove(it)
                }
            }
        }

        seedListeningHistory()
        val outDir = File(compose.activity.getExternalFilesDir(null), "qa/recap").apply { mkdirs() }
        outDir.listFiles()?.forEach { it.delete() }

        main { model.selectTab(0) }
        compose.waitUntil(15_000) {
            compose.onAllNodesWithText("Tu resumen 2026").fetchSemanticsNodes().isNotEmpty()
        }
        settle(2_000)
        if (compose.onAllNodesWithText("Entendido").fetchSemanticsNodes().isNotEmpty()) {
            compose.onNodeWithText("Entendido").performClick()
            settle(600)
        }
        compose.onNodeWithText("Tu resumen 2026").performScrollTo().assertExists()
        settle(500)
        capture(outDir, "01-home-new")

        // Warm the production cache before pausing the story for the captures.
        val artists = compose.runOnIdle { model.homeRecapSummary.value?.top?.artists.orEmpty() }
        runBlocking { RecapArtistPhotos.resolveTopArtists(app, app.provider, artists) }

        // Open recap story from home card
        compose.onNodeWithText("Tu resumen 2026").performClick()

        compose.waitUntil(10_000) { model.activeRecapSummary.value != null }
        val webView = waitForWebView(15_000L)
        waitForJs(
            webView,
            "Boolean(window.__OPENFY_RECAP__ && document.querySelector('.story-controls button') && document.querySelector('.rc-scene-layer'))",
            15_000L,
        )

        // Verify Mute button in WebView controls (aria-label, rendered touch area, aria-pressed toggle)
        val muteInfoJson = evalJsString(
            webView,
            """
            (function(){
              var btn = document.querySelector('.story-controls button');
              if (!btn) return '';
              var r = btn.getBoundingClientRect();
              return JSON.stringify({
                label: btn.getAttribute('aria-label') || '',
                pressed: btn.getAttribute('aria-pressed') || '',
                w: r.width,
                h: r.height
              });
            })()
            """.trimIndent(),
        )
        val muteInfo = Json.parseToJsonElement(muteInfoJson).jsonObject
        check(muteInfo["label"]?.jsonPrimitive?.contentOrNull == "Silenciar") {
            "Unexpected mute aria-label: $muteInfoJson"
        }
        val muteW = muteInfo["w"]?.jsonPrimitive?.doubleOrNull ?: 0.0
        val muteH = muteInfo["h"]?.jsonPrimitive?.doubleOrNull ?: 0.0
        check(muteW >= 36.0 && muteH >= 36.0) {
            "Unexpected mute button size: ${muteW}x${muteH}"
        }
        check(muteInfo["pressed"]?.jsonPrimitive?.contentOrNull == "false") {
            "Expected mute aria-pressed=false initially, got: $muteInfoJson"
        }

        evalJsString(webView, "document.querySelector('.story-controls button').click(); 'ok'")
        Thread.sleep(300L)
        val muteAfter = evalJsString(
            webView,
            "document.querySelector('.story-controls button').getAttribute('aria-pressed') || ''",
        )
        check(muteAfter == "true") {
            "Expected mute aria-pressed=true after click, got: $muteAfter"
        }

        // Pause auto-advance timer so each slide capture is deterministic.
        evalJsString(
            webView,
            "window.__OPENFY_RECAP__.receive({protocol:1,type:'setPaused',paused:true,reason:'host'})",
        )

        val slideSpecs = listOf(
            "02-intro", "03-minutes", "04-topTrack", "05-topTracks", "06-topArtist",
            "07-topArtists", "08-topAlbum", "09-topAlbums", "10-topGenres", "11-hour",
            "12-weekday", "13-streak", "14-discoveries", "15-summary",
        )

        slideSpecs.forEachIndexed { idx, name ->
            val expectedSub = name.substringAfter('-')
            evalJsString(
                webView,
                "window.__OPENFY_RECAP__.receive({protocol:1,type:'command',command:{type:'seekSlide',index:$idx,settled:true,animateEntrance:false}})",
            )
            val deadline = System.currentTimeMillis() + 6_000L
            var matched = false
            while (System.currentTimeMillis() < deadline) {
                val sceneText = evalJsString(
                    webView,
                    "document.querySelector('canvas[data-slide]')?.dataset.slide || ''",
                )
                if (sceneText == expectedSub) {
                    matched = true
                    break
                }
                Thread.sleep(120L)
            }
            check(matched) { "Slide $name ($expectedSub) did not become visible in WebView" }
            val waitMs = if (name == "06-topArtist" || name == "08-topAlbum") 1_450L else 600L
            settle(waitMs)
            val visible = evalJsRaw(webView, """
                (() => {
                  const scene = document.querySelector('canvas[data-slide]')
                  const rect = scene?.getBoundingClientRect()
                  const title = document.querySelector('.rc-scene-layer h1')
                  return Boolean(rect && rect.width > 0 && rect.height > 0 &&
                    rect.right > 0 && rect.bottom > 0 && rect.left < innerWidth && rect.top < innerHeight &&
                    getComputedStyle(scene).visibility === 'visible' &&
                    scene.width === 1080 && scene.height === 1920 && scene.getAttribute('aria-label') &&
                    title && getComputedStyle(title).visibility === 'visible' && Number(getComputedStyle(title).opacity) > 0)
                })()
            """.trimIndent())
            check(visible == "true") { "Slide $name had no visible area in WebView" }
            if (expectedSub == "discoveries") {
                val label = evalJsString(webView, "document.querySelector('canvas[data-slide]').getAttribute('aria-label')")
                check(label.contains("Tu mayor obsesión") && label.contains("Moscow Mule") && label.contains("0 a 57")) {
                    "Unexpected weekly winner: $label"
                }
            }
            capture(outDir, name, webView)
        }

        if (args.getString("recapExports") == "true") {
            val exportIndex = if (args.getString("recapExportSlide") == "13") 12 else 5
            // Exercise the device codecs and Downloads bridge without streaming the fixture IDs.
            evalJsRaw(webView, """
                (() => {
                  const original = window.fetch.bind(window)
                  const wave = new ArrayBuffer(44 + 16000), view = new DataView(wave)
                  const tag = (i, s) => [...s].forEach((c, j) => view.setUint8(i+j, c.charCodeAt(0)))
                  tag(0,'RIFF'); tag(8,'WAVE'); tag(12,'fmt '); tag(36,'data')
                  view.setUint32(4, wave.byteLength - 8, true); view.setUint32(16,16,true)
                  view.setUint16(20,1,true); view.setUint16(22,1,true)
                  view.setUint32(24,8000,true); view.setUint32(28,16000,true)
                  view.setUint16(32,2,true); view.setUint16(34,16,true); view.setUint32(40,16000,true)
                  for (let i=0; i<8000; i++) view.setInt16(44+i*2, 4096*Math.sin(i*440*Math.PI/4000), true)
                  window.fetch = (url, ...rest) => String(url).startsWith('/audio?')
                    ? Promise.resolve(new Response(wave)) : original(url, ...rest)
                  document.querySelectorAll('.rowSave')[$exportIndex].click()
                  return true
                })()
            """.trimIndent())
            waitForJs(webView, "document.querySelectorAll('#saveSheet[open] [data-format]').length === 5", 8_000L)
            settle(400)
            capture(outDir, "17-downloads")
            evalJsRaw(webView, """
                (async () => {
                  const video = typeof VideoEncoder !== 'undefined' && (await VideoEncoder.isConfigSupported({
                    codec:'avc1.42002a', width:1080, height:1920, bitrate:6300000, framerate:60, latencyMode:'quality'
                  })).supported
                  const audio = async codec => typeof AudioEncoder !== 'undefined' && (await AudioEncoder.isConfigSupported({
                    codec, numberOfChannels:2, sampleRate:48000, bitrate:160000
                  })).supported
                  const vp9 = typeof VideoEncoder !== 'undefined' && (await VideoEncoder.isConfigSupported({
                    codec:'vp09.00.41.08', width:1080, height:1920, bitrate:6300000, framerate:60, latencyMode:'quality'
                  })).supported
                  window.recapCodecs = JSON.stringify({video, vp9, aac:await audio('mp4a.40.2'), opus:await audio('opus')})
                })()
            """.trimIndent())
            waitForJs(webView, "typeof window.recapCodecs === 'string'", 8_000L)
            File(outDir, "codecs.json").writeText(evalJsString(webView, "window.recapCodecs"))
            for (format in listOf("png", "gif", "mp4")) {
                evalJsRaw(webView, "document.querySelector('[data-format=$format]').click()")
                waitForJs(webView, "!document.querySelector('[data-format=$format]').disabled", 150_000L)
                val status = evalJsString(webView, "document.querySelector('#saveStatus').textContent")
                check(status.startsWith("Archivo preparado")) {
                    "Failed to export $format in Android WebView: $status"
                }
            }
            evalJsRaw(webView, "document.querySelector('#dismiss').click()")
        }

        // Close story via WebView close button -> home card should now show "Volver a ver"
        evalJsString(webView, "var b = document.querySelector('button[aria-label=\"Cerrar\"]'); if (b) b.click(); Boolean(b)")
        compose.waitUntil(8_000) {
            compose.onAllNodesWithText("Volver a ver").fetchSemanticsNodes().isNotEmpty()
        }
        settle(1_200)
        capture(outDir, "15-home-seen")

        // Open Biblioteca -> Más reproducidas and capture "Tu resumen" link
        main { model.openLocal("top", "top", "Más reproducidas", emptyList()) }
        compose.waitUntil(5_000) {
            compose.onAllNodesWithText("Tu resumen").fetchSemanticsNodes().isNotEmpty()
        }
        settle(1_500)
        capture(outDir, "16-most-played-link")
        flushCaptures()

        // Ensure emulator stays in Clásico
        runBlocking {
            app.themePreferences.edit {
                it[ThemePref] = ThemeClassic
                it[ThemeModePref] = "dark"
            }
        }
    }

    private fun waitForWebView(timeoutMs: Long): WebView {
        val found = AtomicReference<WebView?>(null)
        // Let Compose advance its frame clock while the AndroidView is being mounted.
        compose.waitUntil(timeoutMs) {
            main { found.set(findWebView(compose.activity.window.decorView)) }
            found.get() != null
        }
        return checkNotNull(found.get())
    }

    private fun findWebView(view: View): WebView? {
        if (view is WebView) return view
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                findWebView(view.getChildAt(i))?.let { return it }
            }
        }
        return null
    }

    private fun waitForJs(webView: WebView, expr: String, timeoutMs: Long) {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            val raw = evalJsRaw(webView, expr)
            val ok = runCatching {
                (Json.parseToJsonElement(raw) as? JsonPrimitive)?.booleanOrNull == true
            }.getOrDefault(false)
            if (ok) return
            Thread.sleep(150L)
        }
        error("Timed out waiting for WebView JS condition: $expr")
    }

    private fun evalJsString(webView: WebView, expr: String): String {
        val raw = evalJsRaw(webView, expr)
        if (raw.isBlank() || raw == "null") return ""
        return runCatching {
            Json.parseToJsonElement(raw).jsonPrimitive.contentOrNull.orEmpty()
        }.getOrDefault(raw)
    }

    private fun evalJsRaw(webView: WebView, expr: String): String {
        val out = AtomicReference("null")
        val latch = CountDownLatch(1)
        compose.activity.runOnUiThread {
            webView.evaluateJavascript(expr) { value ->
                out.set(value ?: "null")
                latch.countDown()
            }
        }
        latch.await(5, TimeUnit.SECONDS)
        return out.get()
    }
}

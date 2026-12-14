package app.openfy.android

import android.graphics.Bitmap
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertHeightIsEqualTo
import androidx.compose.ui.test.assertWidthIsEqualTo
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import androidx.datastore.preferences.core.edit
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.data.ListeningRow
import app.openfy.android.data.Song
import app.openfy.android.ui.LanguagePref
import app.openfy.android.ui.LocaleEsMx
import app.openfy.android.ui.OpenfyViewModel
import app.openfy.android.ui.ThemeClassic
import app.openfy.android.ui.ThemeModePref
import app.openfy.android.ui.ThemePref
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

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

    private fun capture(dir: File, name: String) {
        val bitmap = InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot() ?: return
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

        // Prior season row (Oct 2025) so season 2026 is not first-history period and shows Discoveries!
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
        capture(outDir, "01-home-new")

        // Open recap story from home card
        compose.onNodeWithText("Tu resumen 2026").performClick()
        compose.waitUntil(10_000) {
            compose.onAllNodesWithContentDescription("Silenciar").fetchSemanticsNodes().isNotEmpty()
        }

        // Verify Mute button size (44 dp), contentDescription («Silenciar»), and semantic toggle state
        val muteBtn = compose.onNodeWithContentDescription("Silenciar")
        muteBtn.assertWidthIsEqualTo(44.dp)
        muteBtn.assertHeightIsEqualTo(44.dp)
        muteBtn.assert(SemanticsMatcher.expectValue(SemanticsProperties.ToggleableState, ToggleableState.Off))
        muteBtn.performClick()
        settle(300)
        muteBtn.assert(SemanticsMatcher.expectValue(SemanticsProperties.ToggleableState, ToggleableState.On))

        val slideSpecs = listOf(
            "02-intro" to "Tu 2026 en Openfy",
            "03-minutes" to "Tu tiempo con la música",
            "04-topTrack" to "La que más repetiste",
            "05-topTracks" to "Tus 5 canciones",
            "06-topArtist" to "Tu artista del año",
            "07-topArtists" to "Tus 5 artistas del año",
            "08-topAlbum" to "Tu disco del año",
            "09-topAlbums" to "Tus 5 discos del año",
            "10-topGenres" to "marcó el tono",
            "11-weekday" to "fueron tu día",
            "12-streak" to "Tu racha sin pausa",
            "13-discoveries" to "Lo nuevo que llegó",
            "14-summary" to "Así sonó 2026",
        )
        val rootBounds = compose.onRootBoundsWidthHeight()
        val tapNext = Offset(rootBounds.first * 0.85f, rootBounds.second * 0.55f)
        val tapPrev = Offset(rootBounds.first * 0.15f, rootBounds.second * 0.55f)

        fun pumpFrames(ms: Long) {
            val steps = (ms / 32L).toInt().coerceAtLeast(1)
            repeat(steps) {
                compose.mainClock.advanceTimeByFrame()
                Thread.sleep(32L)
            }
        }

        // Disable autoAdvance so infinite withFrameNanos loops (AmbientBackground) never starve waitForIdle().
        compose.mainClock.autoAdvance = false
        try {
            slideSpecs.forEachIndexed { idx, (name, expectedSub) ->
                var found = false
                repeat(40) {
                    if (compose.onAllNodesWithText(expectedSub, substring = true).fetchSemanticsNodes().isNotEmpty()) {
                        found = true
                        return@repeat
                    }
                    pumpFrames(64L)
                }
                if (!found) {
                    // If auto-dwell raced past while pumping, tap left to step back.
                    compose.onNode(SemanticsMatcher("root") { it.isRoot }).performTouchInput {
                        down(tapPrev); up()
                    }
                    pumpFrames(320L)
                }
                check(compose.onAllNodesWithText(expectedSub, substring = true).fetchSemanticsNodes().isNotEmpty()) {
                    "Slide $name ($expectedSub) did not become visible"
                }
                val waitMs = if (name == "06-topArtist" || name == "08-topAlbum") 1_450L else 550L
                pumpFrames(waitMs)
                compose.waitForIdle()
                capture(outDir, name)
                if (idx < slideSpecs.lastIndex) {
                    val nextSub = slideSpecs[idx + 1].second
                    if (compose.onAllNodesWithText(nextSub, substring = true).fetchSemanticsNodes().isEmpty()) {
                        compose.onNode(SemanticsMatcher("root") { it.isRoot }).performTouchInput {
                            down(tapNext); up()
                        }
                        pumpFrames(320L)
                    }
                }
            }
        } finally {
            compose.mainClock.autoAdvance = true
        }

        // Close story -> home card should now show "Volver a ver"
        compose.onNodeWithContentDescription("Cerrar").performClick()
        compose.waitUntil(5_000) {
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

    private fun androidx.compose.ui.test.junit4.AndroidComposeTestRule<*, *>.onRootBoundsWidthHeight(): Pair<Float, Float> {
        val node = onNode(SemanticsMatcher("root") { it.isRoot }).fetchSemanticsNode()
        return node.size.width.toFloat() to node.size.height.toFloat()
    }
}

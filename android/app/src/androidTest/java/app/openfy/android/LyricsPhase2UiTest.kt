package app.openfy.android

import android.content.Context
import android.graphics.Bitmap
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.SystemClock
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.data.LyricsRow
import app.openfy.android.data.Song
import app.openfy.android.lyrics.LYRICS_FORMAT
import app.openfy.android.lyrics.LyricsLine
import app.openfy.android.lyrics.LyricsWord
import app.openfy.android.ui.OpenfyViewModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class LyricsPhase2UiTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()

    private fun capture(name: String) {
        compose.waitForIdle()
        val directory = File(compose.activity.filesDir, "qa").apply { mkdirs() }
        instrumentation.uiAutomation.takeScreenshot().let { bitmap ->
            File(directory, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            bitmap.recycle()
        }
    }

    private fun shell(command: String) {
        instrumentation.uiAutomation.executeShellCommand(command).close()
    }

    private fun hasNetwork(context: Context): Boolean {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val net = cm.activeNetwork ?: return false
        val caps = cm.getNetworkCapabilities(net) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
    }

    @Test
    fun wordSyncedLyricsAndErrorRecoveryUpdateRetryButton() {
        val app = compose.activity.application as OpenfyApplication
        val vm = ViewModelProvider(compose.activity)[OpenfyViewModel::class.java]
        val now = System.currentTimeMillis()
        val lines = listOf(
            LyricsLine(
                time = 0.0,
                text = "Uno dos tres",
                words = listOf(
                    LyricsWord(0.0, "Uno ", end = 0.8),
                    LyricsWord(1.2, "dos ", end = 2.0),
                    LyricsWord(2.2, "tres", end = 4.0)
                ),
                end = 4.0
            ),
            LyricsLine(time = 6.0, text = "Segundo verso")
        )

        var songId = ""
        try {
            val song = runBlocking {
                val file = File(app.cacheDir, "phase2-ui-fixture.m4a")
                instrumentation.context.assets.open("fixture.m4a").use { input ->
                    file.outputStream().use { input.copyTo(it) }
                }
                app.repository.importFile(android.net.Uri.fromFile(file), file.name)
                val imported = app.database.library().songs().last { it.source == "local" && it.path?.endsWith(".m4a") == true }
                songId = imported.id
                // Pause at 1600 ms: "Uno " is fully sung, "dos " is at 50% (1.2..2.0), "tres" is unsung.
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
                vm.seek(1600L)
            }
            compose.waitUntil(10_000) {
                !vm.player.value.playing &&
                    compose.onAllNodesWithContentDescription("Abrir reproductor ampliado").fetchSemanticsNodes().isNotEmpty() &&
                    vm.lyrics.value?.id == song.id
            }

            val wordSyncedRow = LyricsRow(
                id = song.id,
                status = "synced",
                plainText = "Uno dos tres\nSegundo verso",
                lines = Json.encodeToString(lines),
                source = "lrclib",
                fetchedAt = now,
                expiresAt = now + 86_400_000L,
                format = LYRICS_FORMAT
            )
            val errorRow = LyricsRow(
                id = song.id,
                status = "error",
                plainText = "No se pudieron consultar las letras. Reintenta cuando tengas conexión."
            )

            compose.onNodeWithContentDescription("Abrir reproductor ampliado").performClick()
            compose.onNodeWithContentDescription("Mostrar letras").performClick()
            compose.waitUntil(5_000) { vm.position.value in 1400L..1800L }

            compose.runOnUiThread { vm.lyrics.value = errorRow }
            compose.waitUntil(5_000) {
                compose.onAllNodesWithText("Reintentar").fetchSemanticsNodes().isNotEmpty()
            }
            compose.onNodeWithText("Reintentar").assertIsDisplayed()
            capture("phase2-lyrics-error")

            compose.runOnUiThread { vm.lyrics.value = wordSyncedRow }
            compose.waitUntil(5_000) {
                compose.onAllNodesWithText("Uno dos tres").fetchSemanticsNodes().isNotEmpty()
            }
            compose.onAllNodesWithText("Reintentar").assertCountEquals(0)
            compose.onNodeWithText("Uno dos tres").assertIsDisplayed()
            compose.onNodeWithText("Segundo verso").assertIsDisplayed()
            capture("phase2-lyrics-word-sync")

            // Advance past word.end (2.0s) into the gap before "tres" (2.2s): "Uno dos " stay lit, "tres" unsung.
            compose.runOnUiThread { vm.seek(2050L) }
            compose.waitUntil(5_000) { vm.position.value in 2000L..2150L }
            capture("phase2-lyrics-word-end-gap")
        } finally {
            runBlocking {
                withContext(Dispatchers.Main) {
                    if (vm.player.value.playing) vm.toggle()
                }
                if (songId.isNotEmpty()) {
                    val db = app.database.openHelper.writableDatabase
                    db.execSQL("DELETE FROM lyrics WHERE id = ?", arrayOf(songId))
                }
            }
        }
    }

    @Test
    fun liveNetworkRecoveryAndFormatUpgradeWithRealLrclib() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("phase2LiveQa") == "true")
        val app = compose.activity.application as OpenfyApplication
        val vm = ViewModelProvider(compose.activity)[OpenfyViewModel::class.java]
        val liveSongId = "youtube:Phase2Live01"
        val liveSong = Song(
            id = liveSongId,
            title = "Blinding Lights",
            artist = "The Weeknd",
            album = "After Hours",
            duration = 200_040L,
            source = "youtube",
            offlineReady = true
        )

        try {
            // 1. Disable Wi-Fi and mobile data, clear any cached lyrics, and open the song.
            shell("svc wifi disable")
            shell("svc data disable")
            val offDeadline = SystemClock.uptimeMillis() + 15_000L
            while (hasNetwork(app) && SystemClock.uptimeMillis() < offDeadline) {
                SystemClock.sleep(250)
            }
            assertFalse("Network should be offline", hasNetwork(app))

            runBlocking {
                val db = app.database.openHelper.writableDatabase
                db.execSQL("DELETE FROM lyrics WHERE id = ?", arrayOf(liveSongId))
                app.database.library().putSong(liveSong)
                withContext(Dispatchers.Main) {
                    vm.player.value = vm.player.value.copy(id = liveSongId, playing = false, position = 28_000L, duration = 200_040L)
                }
            }

            compose.waitUntil(10_000) {
                compose.onAllNodesWithContentDescription("Abrir reproductor ampliado").fetchSemanticsNodes().isNotEmpty()
            }
            compose.onNodeWithContentDescription("Abrir reproductor ampliado").performClick()
            compose.onNodeWithContentDescription("Mostrar letras").performClick()

            compose.waitUntil(10_000) {
                vm.lyrics.value?.status == "error" &&
                    compose.onAllNodesWithText("Reintentar").fetchSemanticsNodes().isNotEmpty()
            }
            capture("phase2-live-offline-error")

            // 2. Re-enable Wi-Fi and mobile data; NetworkCallback should auto-fetch without pressing Retry.
            shell("svc wifi enable")
            shell("svc data enable")
            compose.waitUntil(25_000) {
                val current = vm.lyrics.value
                current != null && current.id == liveSongId && current.status == "synced" && current.format == LYRICS_FORMAT
            }
            val recovered = vm.lyrics.value!!
            val recoveredLines = Json.decodeFromString<List<LyricsLine>>(recovered.lines)
            assertTrue("Expected synced lines from LRCLIB", recoveredLines.isNotEmpty())
            assertTrue("Expected word-level timing from Blinding Lights lyricsfile", recoveredLines.any { it.words.isNotEmpty() })
            compose.onAllNodesWithText("Reintentar").assertCountEquals(0)
            capture("phase2-live-recovered-wordsync")

            // 3. Seed legacy format = 2 cached row and verify single upgrade to format = 3 + zero repeat calls on reopen.
            runBlocking {
                val dao = app.database.library()
                val legacy = LyricsRow(
                    id = liveSongId,
                    status = "synced",
                    plainText = "Legacy line",
                    lines = """[{"time":1.0,"text":"Legacy line"}]""",
                    source = "lrclib",
                    fetchedAt = 1_000L,
                    expiresAt = System.currentTimeMillis() + 86_400_000L,
                    format = 2
                )
                dao.putLyrics(legacy)
                val upgraded = app.lyrics.resolve(liveSong, refresh = false)
                assertEquals(LYRICS_FORMAT, upgraded.format)
                val upgradedLines = Json.decodeFromString<List<LyricsLine>>(upgraded.lines)
                assertTrue(upgradedLines.any { it.words.isNotEmpty() })
                val persisted = dao.lyrics(liveSongId)!!
                assertEquals(LYRICS_FORMAT, persisted.format)

                val reopened = app.lyrics.resolve(liveSong, refresh = false)
                assertEquals(persisted.fetchedAt, reopened.fetchedAt)
                assertEquals(persisted.lines, reopened.lines)
            }
        } finally {
            shell("svc wifi enable")
            shell("svc data enable")
            runBlocking {
                val db = app.database.openHelper.writableDatabase
                db.execSQL("DELETE FROM lyrics WHERE id = ?", arrayOf(liveSongId))
                db.execSQL("DELETE FROM songs WHERE id = ?", arrayOf(liveSongId))
            }
        }
    }
}

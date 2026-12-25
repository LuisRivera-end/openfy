package app.openfy.android

import android.content.ComponentName
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.data.Song
import app.openfy.android.playback.EqualizerEdits
import app.openfy.android.playback.PlaybackService
import app.openfy.android.playback.TransitionMode
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit
import kotlin.math.PI
import kotlin.math.sin
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Real decks, real clocks: what the unit tests of the rules cannot see. */
@RunWith(AndroidJUnit4::class)
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class MixPlaybackTest {
    private val app get() = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OpenfyApplication
    private val log get() = File(app.filesDir, "diagnostics/events.log")
    private val before = app.effectsSettings.state.value
    private val ids = mutableListOf<String>()

    /** Mono tone; quiet from [quietAfter]. */
    private fun wav(name: String, seconds: Int, quietAfter: Int = Int.MAX_VALUE): File {
        val rate = 22_050
        val data = ByteBuffer.allocate(44 + seconds * rate * 2).order(ByteOrder.LITTLE_ENDIAN)
        data.put("RIFF".toByteArray()).putInt(36 + seconds * rate * 2).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(rate).putInt(rate * 2).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(seconds * rate * 2)
        for (i in 0 until seconds * rate) {
            val gain = if (i >= quietAfter.toLong() * rate) 30 else 6000
            data.putShort((gain * sin(2 * PI * 220 * i / rate)).toInt().toShort())
        }
        return File(app.cacheDir, name).apply { writeBytes(data.array()) }
    }

    private suspend fun song(name: String, seconds: Int, quietAfter: Int = Int.MAX_VALUE, change: Song.() -> Song = { this }): Song {
        val id = "local:mix-test-$name"
        ids += id
        val song = Song(
            id = id, title = name, duration = seconds * 1000L, source = "local", offlineReady = true, loudnessScanned = 2,
            mixScanned = 2, path = wav("mix-test-$name.wav", seconds, quietAfter).path,
        ).change()
        app.database.library().putSong(song)
        return song
    }

    private suspend fun play(songs: List<Song>, fromMs: Long, block: suspend (MediaController) -> Unit) {
        val player = withContext(Dispatchers.Main) {
            val future = MediaController.Builder(app, SessionToken(app, ComponentName(app, PlaybackService::class.java))).buildAsync()
            withContext(Dispatchers.IO) { future.get(30, TimeUnit.SECONDS) }
        }
        try {
            withContext(Dispatchers.Main) {
                player.setMediaItems(songs.map { PlaybackService.mediaItem(it) }, 0, fromMs)
                player.prepare()
                player.play()
            }
            block(player)
        } finally {
            withContext(Dispatchers.Main) { player.stop(); player.clearMediaItems(); player.release() }
        }
    }

    /** Lines written since [from], once one of them contains [text]. */
    private suspend fun logged(from: Int, text: String, timeoutMs: Long): List<String> = withTimeout(timeoutMs) {
        while (true) {
            val lines = log.takeIf { it.exists() }?.readLines().orEmpty().drop(from)
            if (lines.any { text in it }) return@withTimeout lines
            delay(100)
        }
        @Suppress("UNREACHABLE_CODE") emptyList()
    }

    private fun lines() = log.takeIf { it.exists() }?.readLines()?.size ?: 0

    @After
    fun restore() = runBlocking {
        app.effectsSettings.mutate { before to Unit }
        for (id in ids) app.database.library().deleteSong(id)
        app.cacheDir.listFiles { file -> file.name.startsWith("mix-test-") }?.forEach { it.delete() }
        Unit
    }

    @Test
    fun beatmatchEndsOnTheBeatWithTwoRealDecks() = runBlocking {
        app.effectsSettings.mutate { EqualizerEdits.setSmartDuration(EqualizerEdits.setCrossfadeSeconds(EqualizerEdits.setTransitionMode(it, TransitionMode.Automix), 8.0), false) to Unit }
        val songs = (0..3).map { i ->
            song("beat$i", 40) {
                copy(
                    bpm = 120.0, beatOffsetMs = 0, camelot = "8A", mixScanned = 1, mixAnalyzedAt = 1,
                    introBpm = if (i % 2 == 0) 120.0 else 126.0, introDownbeatMs = 0, introGridConfidence = 0.9,
                    outroBpm = if (i % 2 == 0) 120.0 else 126.0, outroDownbeatMs = 0, outroGridConfidence = 0.9,
                )
            }
        }
        val offsets = mutableListOf<Int>()
        play(songs, 22_000) { player ->
            repeat(3) { i ->
                val from = lines()
                val found = logged(from, "mix.start", 45_000)
                assertTrue(found.joinToString("\n"), found.any { "kind=beatmatch reason=beat" in it })
                delay(9_000)
                // The error left after the correction, or the first one when it was too small to correct.
                val last = log.readLines().drop(from).last { "mix.start" in it || "mix.align" in it }
                offsets += Regex("(?:offsetMs|afterMs)=(-?\\d+)").find(last)!!.groupValues[1].toInt()
                if (i < 2) withContext(Dispatchers.Main) { player.seekTo(24_000) }
            }
        }
        assertTrue("$offsets", offsets.all { it in -40..40 })
    }

    @Test
    fun bringsTheNextSongInWhenASongWithoutCuesGoesQuiet() = runBlocking {
        app.effectsSettings.mutate { EqualizerEdits.setTransitionMode(it, TransitionMode.Automix) to Unit }
        val songs = listOf(song("quiet", 70, quietAfter = 52), song("after", 40))
        val from = lines()
        play(songs, 37_000) { player ->
            val found = logged(from, "mix.transition", 30_000).first { "mix.transition" in it }
            assertTrue(found, "kind=fade reason=watcher durationSec=3" in found)
            withContext(Dispatchers.Main) { assertTrue(player.currentMediaItem?.mediaId == songs[1].id) }
        }
    }
}

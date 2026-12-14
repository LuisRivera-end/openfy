package app.openfy.android

import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class PlaybackTaskRemovedSourceTest {
    private fun playbackServiceFile(): File {
        val candidates = listOf(
            "src/main/java/app/openfy/android/playback/PlaybackService.kt",
            "app/src/main/java/app/openfy/android/playback/PlaybackService.kt",
            "android/app/src/main/java/app/openfy/android/playback/PlaybackService.kt",
        )
        return listOf(File("."), File(".."), File("../.."), File("../../.."))
            .map { it.canonicalFile }
            .firstNotNullOfOrNull { base ->
                candidates.map { File(base, it) }.firstOrNull { it.isFile }
            }
            ?: error("Could not locate PlaybackService.kt from ${File(".").canonicalPath}")
    }

    private fun extractOnTaskRemovedBlock(source: String): String {
        val header = Regex("""override\s+fun\s+onTaskRemoved\s*\([^)]*\)\s*\{""")
            .find(source)
        assertNotNull("PlaybackService.kt must override onTaskRemoved()", header)
        val openBrace = header!!.range.last
        var depth = 0
        var end = -1
        for (i in openBrace until source.length) {
            when (source[i]) {
                '{' -> depth++
                '}' -> {
                    depth--
                    if (depth == 0) {
                        end = i
                        break
                    }
                }
            }
        }
        assertTrue("Unclosed brace in onTaskRemoved()", end > openBrace)
        return source.substring(header.range.first..end)
    }

    @Test
    fun swipingTheAppAwayAlwaysStopsTheService() {
        val source = playbackServiceFile().readText(Charsets.UTF_8)
        val block = extractOnTaskRemovedBlock(source)

        assertTrue(
            "onTaskRemoved() must stopSelf() so onDestroy clears NowPlaying.active",
            block.contains("stopSelf()"),
        )
        // Closing from Recents ends the session sounding or paused; a paused-only gate would keep a
        // playing song (and the animated wallpaper) alive after the user swiped the app away.
        assertFalse(
            "onTaskRemoved() must not gate stopSelf() on playWhenReady",
            block.contains("playWhenReady"),
        )
        assertFalse(
            "onTaskRemoved() must not gate stopSelf() on the playing state",
            block.contains("isPlaying"),
        )
        assertFalse(
            "onTaskRemoved() must stop unconditionally, with no if() guard",
            Regex("""\bif\s*\(""").containsMatchIn(block),
        )
    }
}

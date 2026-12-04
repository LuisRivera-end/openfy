package app.openfy.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class PlaybackShuffleOrderSourceTest {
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

    private fun extractResetUnshuffledOrderRange(source: String): IntRange {
        val header = Regex("""private\s+fun\s+ExoPlayer\.resetUnshuffledOrder\s*\(\s*\)\s*\{""")
            .find(source)
        assertNotNull("PlaybackService.kt must define private fun ExoPlayer.resetUnshuffledOrder()", header)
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
        assertTrue("Unclosed brace in resetUnshuffledOrder()", end > openBrace)
        return header.range.first..end
    }

    @Test
    fun unshuffledShuffleOrderOnlyAppearsInsideResetHelper() {
        val source = playbackServiceFile().readText(Charsets.UTF_8)
        val helperRange = extractResetUnshuffledOrderRange(source)
        val helperBlock = source.substring(helperRange)
        val outsideHelper = source.removeRange(helperRange)

        val unshuffledRegex = Regex("""UnshuffledShuffleOrder\(""")
        assertEquals(
            "PlaybackService.kt must have exactly one UnshuffledShuffleOrder( occurrence",
            1,
            unshuffledRegex.findAll(source).count(),
        )
        assertEquals(
            "UnshuffledShuffleOrder( must be inside resetUnshuffledOrder()",
            1,
            unshuffledRegex.findAll(helperBlock).count(),
        )
        assertEquals(
            "No UnshuffledShuffleOrder( calls allowed outside resetUnshuffledOrder()",
            0,
            unshuffledRegex.findAll(outsideHelper).count(),
        )
        assertTrue(
            "resetUnshuffledOrder() must size UnshuffledShuffleOrder with mediaItemCount",
            helperBlock.contains("ShuffleOrder.UnshuffledShuffleOrder(mediaItemCount)"),
        )
    }

    @Test
    fun setShuffleOrderNeverAppearsOutsideResetHelper() {
        val source = playbackServiceFile().readText(Charsets.UTF_8)
        val helperRange = extractResetUnshuffledOrderRange(source)
        val helperBlock = source.substring(helperRange)
        val outsideHelper = source.removeRange(helperRange)

        val setShuffleRegex = Regex("""setShuffleOrder\(""")
        assertEquals(
            "resetUnshuffledOrder() must call setShuffleOrder(",
            1,
            setShuffleRegex.findAll(helperBlock).count(),
        )
        assertEquals(
            "No setShuffleOrder( calls allowed outside resetUnshuffledOrder()",
            0,
            setShuffleRegex.findAll(outsideHelper).count(),
        )
    }
}

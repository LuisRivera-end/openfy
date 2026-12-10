package app.openfy.android

import app.openfy.android.playback.VideoScroll
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class VideoScrollContractTest {
    private val tolerance = 1e-9

    private val json = Json { ignoreUnknownKeys = true }

    private fun fixture(): JsonObject =
        javaClass.classLoader!!.getResourceAsStream("video-scroll-contract.json")!!
            .bufferedReader()
            .use { json.parseToJsonElement(it.readText()).jsonObject }

    private fun readDoubleOrNaN(element: JsonElement): Double {
        val primitive = element.jsonPrimitive
        return if (primitive.isString && primitive.content == "NaN") {
            Double.NaN
        } else {
            primitive.double
        }
    }

    @Test
    fun matchesPinnedConstants() {
        val constants = fixture().getValue("constants").jsonObject
        assertTrue(
            "revealThresholdRatio",
            abs(VideoScroll.REVEAL_THRESHOLD_RATIO - constants.getValue("revealThresholdRatio").jsonPrimitive.double) <= tolerance,
        )
        assertEquals(constants.getValue("revealMinPx").jsonPrimitive.int, VideoScroll.REVEAL_MIN_PX)
        assertTrue(
            "revealTargetRatio",
            abs(VideoScroll.REVEAL_TARGET_RATIO - constants.getValue("revealTargetRatio").jsonPrimitive.double) <= tolerance,
        )
        assertEquals(constants.getValue("twoColumnMinWidth").jsonPrimitive.int, VideoScroll.TWO_COLUMN_MIN_WIDTH)
        assertEquals(constants.getValue("threeColumnMinWidth").jsonPrimitive.int, VideoScroll.THREE_COLUMN_MIN_WIDTH)
    }

    @Test
    fun computesNormalizedScrollProgress() {
        for (item in fixture().getValue("progress").jsonArray) {
            val entry = item.jsonObject
            val name = entry.getValue("name").jsonPrimitive.content
            val scrollOffset = readDoubleOrNaN(entry.getValue("scrollOffset"))
            val viewportHeight = readDoubleOrNaN(entry.getValue("viewportHeight"))
            val expected = entry.getValue("expected").jsonPrimitive.double

            val actual = VideoScroll.progress(scrollOffset, viewportHeight)
            assertTrue("$name: expected $expected, got $actual", abs(actual - expected) <= tolerance)
        }
    }

    @Test
    fun computesRevealThreshold() {
        for (item in fixture().getValue("revealThreshold").jsonArray) {
            val entry = item.jsonObject
            val name = entry.getValue("name").jsonPrimitive.content
            val viewportHeight = readDoubleOrNaN(entry.getValue("viewportHeight"))
            val expected = entry.getValue("expected").jsonPrimitive.int

            assertEquals(name, expected, VideoScroll.revealThreshold(viewportHeight))
        }
    }

    @Test
    fun evaluatesRevealedState() {
        for (item in fixture().getValue("isRevealed").jsonArray) {
            val entry = item.jsonObject
            val name = entry.getValue("name").jsonPrimitive.content
            val scrollOffset = readDoubleOrNaN(entry.getValue("scrollOffset"))
            val viewportHeight = readDoubleOrNaN(entry.getValue("viewportHeight"))
            val expected = entry.getValue("expected").jsonPrimitive.boolean

            assertEquals(name, expected, VideoScroll.isRevealed(scrollOffset, viewportHeight))
        }
    }

    @Test
    fun computesRevealOffset() {
        for (item in fixture().getValue("revealOffset").jsonArray) {
            val entry = item.jsonObject
            val name = entry.getValue("name").jsonPrimitive.content
            val viewportHeight = readDoubleOrNaN(entry.getValue("viewportHeight"))
            val expected = entry.getValue("expected").jsonPrimitive.int

            assertEquals(name, expected, VideoScroll.revealOffset(viewportHeight))
        }
    }

    @Test
    fun computesToggleTarget() {
        for (item in fixture().getValue("toggleTarget").jsonArray) {
            val entry = item.jsonObject
            val name = entry.getValue("name").jsonPrimitive.content
            val scrollOffset = readDoubleOrNaN(entry.getValue("scrollOffset"))
            val viewportHeight = readDoubleOrNaN(entry.getValue("viewportHeight"))
            val expected = entry.getValue("expected").jsonPrimitive.int

            assertEquals(name, expected, VideoScroll.toggleTarget(scrollOffset, viewportHeight))
        }
    }

    @Test
    fun computesResponsiveGridColumns() {
        for (item in fixture().getValue("gridColumns").jsonArray) {
            val entry = item.jsonObject
            val name = entry.getValue("name").jsonPrimitive.content
            val containerWidth = readDoubleOrNaN(entry.getValue("containerWidth"))
            val expected = entry.getValue("expected").jsonPrimitive.int

            assertEquals(name, expected, VideoScroll.gridColumns(containerWidth))
        }
    }
}

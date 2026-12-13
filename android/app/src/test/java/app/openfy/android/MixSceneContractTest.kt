package app.openfy.android

import app.openfy.android.ui.MixScene
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class MixSceneContractTest {
    private fun parseBox(obj: JsonObject): MixScene.Box = MixScene.Box(
        x = obj.getValue("x").jsonPrimitive.double,
        y = obj.getValue("y").jsonPrimitive.double,
        width = obj.getValue("width").jsonPrimitive.double,
        height = obj.getValue("height").jsonPrimitive.double
    )

    private fun assertClose(expected: Double, actual: Double, tol: Double, label: String) {
        val diff = abs(expected - actual)
        assertTrue("$label: expected $expected, got $actual (diff $diff > $tol)", diff <= tol)
    }

    private fun assertBoxClose(expected: MixScene.Box, actual: MixScene.Box, tol: Double, label: String) {
        assertClose(expected.x, actual.x, tol, "$label.x")
        assertClose(expected.y, actual.y, tol, "$label.y")
        assertClose(expected.width, actual.width, tol, "$label.width")
        assertClose(expected.height, actual.height, tol, "$label.height")
    }

    @Test
    fun matchesTheSharedMixSceneContract() {
        val fixture = javaClass.classLoader!!.getResourceAsStream("mix-scene-contract.json")!!
            .bufferedReader().use { Json.parseToJsonElement(it.readText()).jsonObject }

        val tol = fixture.getValue("tolerance").jsonPrimitive.double
        val constants = fixture.getValue("constants").jsonObject

        assertClose(constants.getValue("minPresentSeconds").jsonPrimitive.double, MixScene.minPresentSeconds, tol, "constants.minPresentSeconds")
        assertClose(constants.getValue("maxPhaseSeconds").jsonPrimitive.double, MixScene.maxPhaseSeconds, tol, "constants.maxPhaseSeconds")
        assertClose(constants.getValue("phaseShare").jsonPrimitive.double, MixScene.phaseShare, tol, "constants.phaseShare")
        assertClose(constants.getValue("stageMargin").jsonPrimitive.double, MixScene.stageMargin, tol, "constants.stageMargin")
        assertClose(constants.getValue("bridgeShare").jsonPrimitive.double, MixScene.bridgeShare, tol, "constants.bridgeShare")
        assertClose(constants.getValue("bridgeMin").jsonPrimitive.double, MixScene.bridgeMin, tol, "constants.bridgeMin")
        assertClose(constants.getValue("maxHeightShare").jsonPrimitive.double, MixScene.maxHeightShare, tol, "constants.maxHeightShare")
        assertClose(constants.getValue("captionSpace").jsonPrimitive.double, MixScene.captionSpace, tol, "constants.captionSpace")
        assertClose(constants.getValue("captionGap").jsonPrimitive.double, MixScene.captionGap, tol, "constants.captionGap")
        assertClose(constants.getValue("depthScale").jsonPrimitive.double, MixScene.depthScale, tol, "constants.depthScale")
        assertClose(constants.getValue("depthDim").jsonPrimitive.double, MixScene.depthDim, tol, "constants.depthDim")
        assertClose(constants.getValue("pulseScale").jsonPrimitive.double, MixScene.pulseScale, tol, "constants.pulseScale")
        assertClose(constants.getValue("arriveShare").jsonPrimitive.double, MixScene.arriveShare, tol, "constants.arriveShare")
        assertClose(constants.getValue("infoLands").jsonPrimitive.double, MixScene.infoLands, tol, "constants.infoLands")
        assertClose(constants.getValue("lyricsLand").jsonPrimitive.double, MixScene.lyricsLand, tol, "constants.lyricsLand")
        assertClose(constants.getValue("veilOpacity").jsonPrimitive.double, MixScene.veilOpacity, tol, "constants.veilOpacity")
        assertClose(constants.getValue("beamAlpha").jsonPrimitive.double, MixScene.beamAlpha, tol, "constants.beamAlpha")
        assertClose(constants.getValue("portraitPairGap").jsonPrimitive.double, MixScene.portraitPairGap, tol, "constants.portraitPairGap")
        assertClose(constants.getValue("portraitCaptionSpace").jsonPrimitive.double, MixScene.portraitCaptionSpace, tol, "constants.portraitCaptionSpace")
        assertClose(constants.getValue("portraitCaptionGap").jsonPrimitive.double, MixScene.portraitCaptionGap, tol, "constants.portraitCaptionGap")
        assertClose(constants.getValue("portraitBridgeGap").jsonPrimitive.double, MixScene.portraitBridgeGap, tol, "constants.portraitBridgeGap")
        assertClose(constants.getValue("portraitBridgeHeight").jsonPrimitive.double, MixScene.portraitBridgeHeight, tol, "constants.portraitBridgeHeight")
        assertClose(constants.getValue("portraitMaxHeightShare").jsonPrimitive.double, MixScene.portraitMaxHeightShare, tol, "constants.portraitMaxHeightShare")
        assertClose(constants.getValue("portraitFootRoom").jsonPrimitive.double, MixScene.portraitFootRoom, tol, "constants.portraitFootRoom")

        for (element in fixture.getValue("phaseSeconds").jsonArray) {
            val c = element.jsonObject
            val durationSec = c.getValue("durationSec").jsonPrimitive.double
            val expected = c.getValue("expected").jsonPrimitive.double
            assertClose(expected, MixScene.phaseSeconds(durationSec), tol, "phaseSeconds($durationSec)")
        }

        for (element in fixture.getValue("presents").jsonArray) {
            val c = element.jsonObject
            val durationSec = c.getValue("durationSec").jsonPrimitive.double
            val expected = c.getValue("expected").jsonPrimitive.boolean
            assertEquals("presents($durationSec)", expected, MixScene.presents(durationSec))
        }

        for (element in fixture.getValue("depth").jsonArray) {
            val c = element.jsonObject
            val gain = c.getValue("gain").jsonPrimitive.double
            val expected = c.getValue("expected").jsonPrimitive.double
            assertClose(expected, MixScene.depth(gain), tol, "depth($gain)")
        }

        for (element in fixture.getValue("dim").jsonArray) {
            val c = element.jsonObject
            val gain = c.getValue("gain").jsonPrimitive.double
            val expected = c.getValue("expected").jsonPrimitive.double
            assertClose(expected, MixScene.dim(gain), tol, "dim($gain)")
        }

        for (element in fixture.getValue("grow").jsonArray) {
            val c = element.jsonObject
            val elapsedSec = c.getValue("elapsedSec").jsonPrimitive.double
            val durationSec = c.getValue("durationSec").jsonPrimitive.double
            val expected = c.getValue("expected").jsonPrimitive.double
            assertClose(expected, MixScene.grow(elapsedSec, durationSec), tol, "grow($elapsedSec, $durationSec)")
        }

        for (element in fixture.getValue("pair").jsonArray) {
            val c = element.jsonObject
            val name = c.getValue("name").jsonPrimitive.content
            val stage = parseBox(c.getValue("stage").jsonObject)
            val viewportWidth = c.getValue("viewportWidth").jsonPrimitive.double
            val expected = c.getValue("expected").jsonObject
            val actual = MixScene.pair(stage, viewportWidth)
            assertBoxClose(parseBox(expected.getValue("left").jsonObject), actual.left, tol, "pair[$name].left")
            assertBoxClose(parseBox(expected.getValue("right").jsonObject), actual.right, tol, "pair[$name].right")
            assertBoxClose(parseBox(expected.getValue("bridge").jsonObject), actual.bridge, tol, "pair[$name].bridge")
        }

        for (element in fixture.getValue("frame").jsonArray) {
            val c = element.jsonObject
            val name = c.getValue("name").jsonPrimitive.content
            val elapsedSec = c.getValue("elapsedSec").jsonPrimitive.double
            val durationSec = c.getValue("durationSec").jsonPrimitive.double
            val slot = parseBox(c.getValue("slot").jsonObject)
            val stage = parseBox(c.getValue("stage").jsonObject)
            val viewportWidth = c.getValue("viewportWidth").jsonPrimitive.double
            val expected = c.getValue("expected").jsonObject
            val actual = MixScene.frame(elapsedSec, durationSec, slot, stage, viewportWidth)
            assertBoxClose(parseBox(expected.getValue("outgoing").jsonObject), actual.outgoing, tol, "frame[$name].outgoing")
            assertClose(expected.getValue("outgoingOpacity").jsonPrimitive.double, actual.outgoingOpacity, tol, "frame[$name].outgoingOpacity")
            assertBoxClose(parseBox(expected.getValue("incoming").jsonObject), actual.incoming, tol, "frame[$name].incoming")
            assertClose(expected.getValue("incomingOpacity").jsonPrimitive.double, actual.incomingOpacity, tol, "frame[$name].incomingOpacity")
            assertClose(expected.getValue("beams").jsonPrimitive.double, actual.beams, tol, "frame[$name].beams")
            assertClose(expected.getValue("captions").jsonPrimitive.double, actual.captions, tol, "frame[$name].captions")
            assertClose(expected.getValue("fader").jsonPrimitive.double, actual.fader, tol, "frame[$name].fader")
            assertClose(expected.getValue("outgoingGain").jsonPrimitive.double, actual.outgoingGain, tol, "frame[$name].outgoingGain")
            assertClose(expected.getValue("incomingGain").jsonPrimitive.double, actual.incomingGain, tol, "frame[$name].incomingGain")
        }

        for (element in fixture.getValue("stepClock").jsonArray) {
            val c = element.jsonObject
            val name = c.getValue("name").jsonPrimitive.content
            val prevElem = c.getValue("previous")
            val previous = if (prevElem is JsonNull) null else prevElem.jsonPrimitive.double
            val estimate = c.getValue("estimate").jsonPrimitive.double
            val durationSec = c.getValue("durationSec").jsonPrimitive.double
            val dt = c.getValue("dt").jsonPrimitive.double
            val expected = c.getValue("expected").jsonPrimitive.double
            assertClose(expected, MixScene.stepClock(previous, estimate, durationSec, dt), tol, "stepClock[$name]")
        }

        for (element in fixture.getValue("portraitPair").jsonArray) {
            val c = element.jsonObject
            val name = c.getValue("name").jsonPrimitive.content
            val stage = parseBox(c.getValue("stage").jsonObject)
            val viewportWidth = c.getValue("viewportWidth").jsonPrimitive.double
            val expected = c.getValue("expected").jsonObject
            val actual = MixScene.portraitPair(stage, viewportWidth)
            assertBoxClose(parseBox(expected.getValue("left").jsonObject), actual.left, tol, "portraitPair[$name].left")
            assertBoxClose(parseBox(expected.getValue("right").jsonObject), actual.right, tol, "portraitPair[$name].right")
            assertBoxClose(parseBox(expected.getValue("bridge").jsonObject), actual.bridge, tol, "portraitPair[$name].bridge")
        }

        for (element in fixture.getValue("portraitFrame").jsonArray) {
            val c = element.jsonObject
            val name = c.getValue("name").jsonPrimitive.content
            val elapsedSec = c.getValue("elapsedSec").jsonPrimitive.double
            val durationSec = c.getValue("durationSec").jsonPrimitive.double
            val slot = parseBox(c.getValue("slot").jsonObject)
            val stage = parseBox(c.getValue("stage").jsonObject)
            val viewportWidth = c.getValue("viewportWidth").jsonPrimitive.double
            val expected = c.getValue("expected").jsonObject
            val actual = MixScene.portraitFrame(elapsedSec, durationSec, slot, stage, viewportWidth)
            assertBoxClose(parseBox(expected.getValue("outgoing").jsonObject), actual.outgoing, tol, "portraitFrame[$name].outgoing")
            assertClose(expected.getValue("outgoingOpacity").jsonPrimitive.double, actual.outgoingOpacity, tol, "portraitFrame[$name].outgoingOpacity")
            assertBoxClose(parseBox(expected.getValue("incoming").jsonObject), actual.incoming, tol, "portraitFrame[$name].incoming")
            assertClose(expected.getValue("incomingOpacity").jsonPrimitive.double, actual.incomingOpacity, tol, "portraitFrame[$name].incomingOpacity")
            assertClose(expected.getValue("beams").jsonPrimitive.double, actual.beams, tol, "portraitFrame[$name].beams")
            assertClose(expected.getValue("captions").jsonPrimitive.double, actual.captions, tol, "portraitFrame[$name].captions")
            assertClose(expected.getValue("fader").jsonPrimitive.double, actual.fader, tol, "portraitFrame[$name].fader")
            assertClose(expected.getValue("outgoingGain").jsonPrimitive.double, actual.outgoingGain, tol, "portraitFrame[$name].outgoingGain")
            assertClose(expected.getValue("incomingGain").jsonPrimitive.double, actual.incomingGain, tol, "portraitFrame[$name].incomingGain")
        }
    }

    @Test
    fun boxPropertiesAndNonFiniteGuards() {
        val box = MixScene.Box(100.0, 200.0, 400.0, 400.0)
        assertClose(500.0, box.right, 1e-9, "box.right")
        assertClose(600.0, box.bottom, 1e-9, "box.bottom")
        assertBoxClose(MixScene.Box(200.0, 300.0, 200.0, 200.0), box.scaled(0.5), 1e-9, "box.scaled")
        assertClose(0.0, MixScene.phaseSeconds(Double.NaN), 1e-9, "phaseSeconds(NaN)")
        assertEquals(false, MixScene.presents(Double.POSITIVE_INFINITY))
        assertClose(1.0, MixScene.stepClock(1.0, Double.NaN, 6.0, 0.016), 1e-9, "stepClock(NaN estimate)")
        assertClose(1.0, MixScene.stepClock(1.0, 2.0, 6.0, Double.NaN), 1e-9, "stepClock(NaN dt)")
        assertClose(0.0, MixScene.grow(Double.NaN, 6.0), 1e-9, "grow(NaN)")
    }
}

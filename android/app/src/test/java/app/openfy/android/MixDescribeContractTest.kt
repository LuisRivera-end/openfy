package app.openfy.android

import app.openfy.android.playback.TransitionKind
import app.openfy.android.playback.TransitionMode
import app.openfy.android.ui.MixDescribeTrack
import app.openfy.android.ui.MixScene
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Test

class MixDescribeContractTest {
    private fun parseMode(wire: String): TransitionMode = when (wire) {
        "automix" -> TransitionMode.Automix
        "crossfade" -> TransitionMode.Crossfade
        "off" -> TransitionMode.Off
        else -> error("Unknown TransitionMode: $wire")
    }

    private fun parsePlanKind(wire: String): TransitionKind = when (wire) {
        "none" -> TransitionKind.None
        "fade" -> TransitionKind.Fade
        "crossfade" -> TransitionKind.Crossfade
        "beatmatch" -> TransitionKind.Beatmatch
        else -> error("Unknown TransitionKind: $wire")
    }

    private fun parseTrack(elem: JsonElement?): MixDescribeTrack? {
        if (elem == null || elem is JsonNull) return null
        val obj = elem.jsonObject
        val bpm = obj["bpm"]?.takeIf { it !is JsonNull }?.jsonPrimitive?.doubleOrNull
        val camelot = obj["camelot"]?.takeIf { it !is JsonNull }?.jsonPrimitive?.contentOrNull
        return MixDescribeTrack(bpm = bpm, camelot = camelot)
    }

    private fun parseFigure(obj: JsonObject): MixScene.MixFigure = MixScene.MixFigure(
        kind = obj.getValue("kind").jsonPrimitive.content,
        from = obj["from"]?.takeIf { it !is JsonNull }?.jsonPrimitive?.int,
        to = obj["to"]?.takeIf { it !is JsonNull }?.jsonPrimitive?.int
    )

    private fun parseNote(obj: JsonObject): MixScene.MixNote = MixScene.MixNote(
        kind = obj.getValue("kind").jsonPrimitive.content,
        key = obj["key"]?.takeIf { it !is JsonNull }?.jsonPrimitive?.contentOrNull,
        from = obj["from"]?.takeIf { it !is JsonNull }?.jsonPrimitive?.contentOrNull,
        to = obj["to"]?.takeIf { it !is JsonNull }?.jsonPrimitive?.contentOrNull
    )

    @Test
    fun matchesTheSharedMixDescribeContract() {
        val fixture = javaClass.classLoader!!.getResourceAsStream("mix-describe-contract.json")!!
            .bufferedReader().use { Json.parseToJsonElement(it.readText()).jsonObject }

        val cases = fixture.getValue("cases").jsonArray
        assertEquals(7, cases.size)
        for (element in cases) {
            val c = element.jsonObject
            val name = c.getValue("name").jsonPrimitive.content
            val input = c.getValue("input").jsonObject
            val expectedObj = c.getValue("expected").jsonObject

            val actual = MixScene.describe(
                mode = parseMode(input.getValue("mode").jsonPrimitive.content),
                durationSec = input.getValue("durationSec").jsonPrimitive.double,
                planKind = parsePlanKind(input.getValue("planKind").jsonPrimitive.content),
                outgoing = parseTrack(input["outgoing"]),
                incoming = parseTrack(input["incoming"])
            )

            val expected = MixScene.MixDescription(
                label = expectedObj.getValue("label").jsonPrimitive.content,
                figure = parseFigure(expectedObj.getValue("figure").jsonObject),
                note = parseNote(expectedObj.getValue("note").jsonObject),
                countdown = expectedObj.getValue("countdown").jsonPrimitive.boolean
            )

            assertEquals("describe[$name]", expected, actual)
        }

        val secondsCases = fixture.getValue("seconds").jsonArray
        assertEquals(5, secondsCases.size)
        for (element in secondsCases) {
            val c = element.jsonObject
            val sec = c.getValue("seconds").jsonPrimitive.double
            val expected = c.getValue("expected").jsonPrimitive.content
            assertEquals("seconds($sec)", expected, MixScene.seconds(sec))
        }
    }

    @Test
    fun secondsGuardsNonFiniteValues() {
        assertEquals("0.0", MixScene.seconds(Double.NaN))
        assertEquals("0.0", MixScene.seconds(Double.NEGATIVE_INFINITY))
        assertEquals("0.0", MixScene.seconds(Double.POSITIVE_INFINITY))
    }
}

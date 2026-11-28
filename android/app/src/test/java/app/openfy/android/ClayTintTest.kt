package app.openfy.android

import app.openfy.android.ui.ClayTint
import app.openfy.android.ui.clayTint
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.pow

class ClayTintTest {
    private fun rgb(hex: String): List<Int> = listOf(1, 3, 5).map { hex.substring(it, it + 2).toInt(16) }

    private fun linear(byte: Int): Double {
        val s = byte / 255.0
        return if (s <= 0.04045) s / 12.92 else ((s + 0.055) / 1.055).pow(2.4)
    }

    private fun luminance(hex: String): Double {
        val (r, g, b) = rgb(hex).map(::linear)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    private fun contrast(a: String, b: String): Double {
        val la = luminance(a)
        val lb = luminance(b)
        return (maxOf(la, lb) + 0.05) / (minOf(la, lb) + 0.05)
    }

    private fun assertContrastFloors(tint: ClayTint, label: String) {
        assertTrue("$label slab luminance <= 0.08", luminance(tint.slab) <= 0.08)
        assertTrue("$label boundary on well >= 3", contrast(tint.boundary, tint.well) >= 3.0)
        assertTrue("$label boundary on surface >= 3", contrast(tint.boundary, tint.surface) >= 3.0)
        assertTrue("$label boundary on raised >= 3", contrast(tint.boundary, tint.raised) >= 3.0)
        for ((groundName, ground) in listOf(
            "well" to tint.well,
            "slab" to tint.slab,
            "surface" to tint.surface,
            "raised" to tint.raised
        )) {
            assertTrue("$label text on $groundName >= 4.5", contrast(tint.text, ground) >= 4.5)
            assertTrue("$label textMuted on $groundName >= 4.5", contrast(tint.textMuted, ground) >= 4.5)
        }
        assertTrue("$label accent on slab >= 4.5", contrast(tint.accent, tint.slab) >= 4.5)
        assertTrue("$label accent on well >= 4.5", contrast(tint.accent, tint.well) >= 4.5)
        assertTrue("$label accent on raised >= 3", contrast(tint.accent, tint.raised) >= 3.0)
        assertTrue("$label onAccent on accent >= 4.5", contrast(tint.onAccent, tint.accent) >= 4.5)
    }

    @Test
    fun matchesTheSharedClayTintContract() {
        val fixture = javaClass.classLoader!!.getResourceAsStream("clay-tint-contract.json")!!
            .bufferedReader().use { Json.parseToJsonElement(it.readText()).jsonObject }

        val cases = fixture.getValue("tints").jsonArray.map { it.jsonObject }
        assertEquals(10, cases.size)
        val hex6 = Regex("^#[0-9A-F]{6}$")
        val hex8 = Regex("^#[0-9A-F]{8}$")

        for (example in cases) {
            val name = example.getValue("name").jsonPrimitive.content
            val input = example.getValue("input").jsonPrimitive.content
            val expected = example.getValue("expected").jsonObject

            val actual = clayTint(input)
            assertEquals("$name.slab", expected.getValue("slab").jsonPrimitive.content, actual.slab)
            assertEquals("$name.surface", expected.getValue("surface").jsonPrimitive.content, actual.surface)
            assertEquals("$name.raised", expected.getValue("raised").jsonPrimitive.content, actual.raised)
            assertEquals("$name.well", expected.getValue("well").jsonPrimitive.content, actual.well)
            assertEquals("$name.boundary", expected.getValue("boundary").jsonPrimitive.content, actual.boundary)
            assertEquals("$name.text", expected.getValue("text").jsonPrimitive.content, actual.text)
            assertEquals("$name.textMuted", expected.getValue("textMuted").jsonPrimitive.content, actual.textMuted)
            assertEquals("$name.accent", expected.getValue("accent").jsonPrimitive.content, actual.accent)
            assertEquals("$name.onAccent", expected.getValue("onAccent").jsonPrimitive.content, actual.onAccent)
            assertEquals("$name.dropContact", expected.getValue("dropContact").jsonPrimitive.content, actual.dropContact)
            assertEquals("$name.dropAmbient", expected.getValue("dropAmbient").jsonPrimitive.content, actual.dropAmbient)
            assertEquals("$name.highlight", expected.getValue("highlight").jsonPrimitive.content, actual.highlight)
            assertEquals("$name.shade", expected.getValue("shade").jsonPrimitive.content, actual.shade)

            for (field in listOf(
                actual.slab, actual.surface, actual.raised, actual.well, actual.boundary,
                actual.text, actual.textMuted, actual.accent, actual.onAccent
            )) {
                assertTrue("$name color format: $field", hex6.matches(field))
            }
            for (field in listOf(actual.dropContact, actual.dropAmbient, actual.highlight, actual.shade)) {
                assertTrue("$name alpha color format: $field", hex8.matches(field))
            }
            assertContrastFloors(actual, name)
        }
    }

    @Test
    fun handlesMissingAndUnprefixedInputsAndSrgbCubeContrast() {
        assertEquals(clayTint("#09090B"), clayTint())
        assertEquals(clayTint("#09090B"), clayTint(null))
        assertEquals(clayTint("#F2E9D8"), clayTint("  f2e9d8  "))
        assertEquals("#211A30", clayTint("#211A30").slab)
        assertEquals("#003B00", clayTint("#003B00").slab)
        assertTrue(luminance(clayTint("#FFFFFF").slab) <= 0.08)

        for (r in 0..255 step 51) {
            for (g in 0..255 step 51) {
                for (b in 0..255 step 51) {
                    val hex = String.format("#%02x%02x%02x", r, g, b)
                    assertContrastFloors(clayTint(hex), hex)
                }
            }
        }
    }
}

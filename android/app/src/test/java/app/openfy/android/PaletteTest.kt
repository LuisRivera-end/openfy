package app.openfy.android

import app.openfy.android.ui.DefaultPalettePreset
import app.openfy.android.ui.Palette
import app.openfy.android.ui.PaletteReferenceClay
import app.openfy.android.ui.PaletteReferenceTokens
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class PaletteTest {
    private val hexRegex = Regex("^#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?$")

    private fun parseChannels(hex: String): List<Int> {
        val digits = hex.removePrefix("#")
        return (digits.indices step 2).map { digits.substring(it, it + 2).toInt(16) }
    }

    @Test
    fun matchesSharedPaletteContract() {
        val fixture = javaClass.classLoader!!.getResourceAsStream("palette-contract.json")!!
            .bufferedReader().use { Json.parseToJsonElement(it.readText()).jsonObject }

        val cases = fixture.getValue("cases").jsonArray.map { it.jsonObject }
        assertTrue("Expected non-empty palette contract cases", cases.isNotEmpty())

        for (entry in cases) {
            val style = entry.getValue("style").jsonPrimitive.content
            val mode = entry.getValue("mode").jsonPrimitive.content
            val name = entry.getValue("name").jsonPrimitive.content
            val seed = entry.getValue("seed").jsonPrimitive.content
            val expectedAdjusted = entry.getValue("adjusted").jsonPrimitive.boolean
            val expectedValues = entry.getValue("values").jsonObject
            val label = "$style/$mode/$name($seed)"

            val result = Palette.derive(style, mode, seed)
            assertEquals("$label adjusted", expectedAdjusted, result.adjusted)

            val actualValues = buildMap {
                putAll(result.tokens)
                result.clay?.forEach { (k, v) -> put("clay.$k", v) }
            }
            assertEquals("$label keys", expectedValues.keys, actualValues.keys)

            for ((key, expectedElement) in expectedValues) {
                val expected = expectedElement.jsonPrimitive.content
                val actual = actualValues[key]
                assertNotNull("$label missing $key", actual)
                actual!!

                if (hexRegex.matches(expected)) {
                    assertTrue("$label $key expected hex but got $actual", hexRegex.matches(actual))
                    assertEquals("$label $key length", expected.length, actual.length)
                    val expChannels = parseChannels(expected)
                    val actChannels = parseChannels(actual)
                    for (i in expChannels.indices) {
                        val diff = abs(expChannels[i] - actChannels[i])
                        assertTrue(
                            "$label $key channel $i: expected $expected, actual $actual (diff=$diff)",
                            diff <= 1,
                        )
                    }
                } else {
                    assertEquals("$label $key", expected, actual)
                }
            }
        }
    }

    @Test
    fun lilacAndInvalidSeedsReturnReferenceUnchanged() {
        for (style in listOf("glass", "clay", "minimal")) {
            for (mode in listOf("dark", "light")) {
                val key = "lilac-$style/$mode"
                val refTokens = PaletteReferenceTokens.getValue(key)
                val refClay = PaletteReferenceClay[key]

                for (seed in listOf(Palette.LILAC_SEED, "b5a6d6", "  #b5a6d6  ", null, "", "#GGGGGG", "#B5A6D6FF")) {
                    val result = Palette.derive(style, mode, seed)
                    assertFalse("$key seed=$seed should not adjust", result.adjusted)
                    assertEquals("$key seed=$seed tokens", refTokens, result.tokens)
                    assertEquals("$key seed=$seed clay", refClay, result.clay)
                }
            }
        }
    }

    @Test
    fun hasTwelveUniquePresetsAndNormalizesSeeds() {
        val presets = Palette.presets
        assertEquals(12, presets.size)
        assertEquals(12, presets.map { it.id }.distinct().size)
        assertEquals(12, presets.map { it.seed }.distinct().size)
        assertTrue(presets.any { it.id == DefaultPalettePreset && it.seed == Palette.LILAC_SEED })
        for (preset in presets) {
            assertEquals(preset.seed, Palette.normalizeSeed(preset.seed))
        }

        assertEquals("#B5A6D6", Palette.normalizeSeed("b5a6d6"))
        assertNull(Palette.normalizeSeed("#B5A6D6FF"))
        assertNull(Palette.normalizeSeed("invalid"))
        assertNull(Palette.normalizeSeed(null))
        assertEquals(21.0, Palette.contrastRatio("#FFFFFF", "#000000"), 1e-6)
    }
}

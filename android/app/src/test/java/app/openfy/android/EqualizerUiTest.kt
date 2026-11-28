package app.openfy.android

import app.openfy.android.playback.AudioEffectsSettings
import app.openfy.android.playback.CustomPreset
import app.openfy.android.playback.EQ_PRESETS
import app.openfy.android.playback.Eq
import app.openfy.android.playback.EqualizerEdits
import app.openfy.android.playback.EqualizerSettings
import app.openfy.android.ui.EqualizerCurveMath
import app.openfy.android.ui.LocaleEnUs
import app.openfy.android.ui.LocaleEsMx
import app.openfy.android.ui.LocaleManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.abs

class EqualizerUiTest {
    private val esStrings by lazy {
        val raw = File("../../shared/locales/es-MX.json").readText(Charsets.UTF_8)
        LocaleManager.stringsFromJson(LocaleEsMx, raw)
    }

    private val enStrings by lazy {
        val esRaw = File("../../shared/locales/es-MX.json").readText(Charsets.UTF_8)
        val enRaw = File("../../shared/locales/en-US.json").readText(Charsets.UTF_8)
        LocaleManager.stringsFromJson(LocaleEnUs, enRaw, esRaw)
    }

    @Test
    fun curveFrequenciesAreMonotonicLogSpacedWith120Points() {
        assertEquals(120, EqualizerCurveMath.CURVE_POINTS)
        assertEquals(120, EqualizerCurveMath.CURVE_FREQUENCIES.size)
        assertEquals(10, EqualizerCurveMath.BAND_NORMALIZED_X.size)
        assertEquals(10, EqualizerCurveMath.BAND_SHORT_LABELS.size)
        for (i in 1 until EqualizerCurveMath.CURVE_FREQUENCIES.size) {
            assertTrue(EqualizerCurveMath.CURVE_FREQUENCIES[i] > EqualizerCurveMath.CURVE_FREQUENCIES[i - 1])
        }
        assertTrue(EqualizerCurveMath.CURVE_FREQUENCIES.first() < Eq.BANDS.first())
        assertTrue(EqualizerCurveMath.CURVE_FREQUENCIES.last() > Eq.BANDS.last())
        assertTrue(EqualizerCurveMath.CURVE_FREQUENCIES.last() < EqualizerCurveMath.SAMPLE_RATE / 2.0)
    }

    @Test
    fun flatCurveWithZeroPreampEvaluatesToZeroDb() {
        val response = EqualizerCurveMath.computeResponseDb(List(Eq.BAND_COUNT) { 0.0 }, 0.0)
        assertEquals(EqualizerCurveMath.CURVE_POINTS, response.size)
        for (db in response) {
            assertEquals(0f, db, 1e-4f)
        }
    }

    @Test
    fun responseCurveReflectsPreampAndBandBoost() {
        val bands = MutableList(Eq.BAND_COUNT) { 0.0 }.also { it[5] = 6.0 } // 1 kHz +6 dB
        val response = EqualizerCurveMath.computeResponseDb(bands, -2.0)
        val idxNear1k = EqualizerCurveMath.CURVE_FREQUENCIES.indices.minBy {
            abs(EqualizerCurveMath.CURVE_FREQUENCIES[it] - 1000.0)
        }
        // Combined magnitude at 1 kHz should be ~ (+6.0 - 2.0) = +4.0 dB
        assertEquals(4.0f, response[idxNear1k], 0.25f)
    }

    @Test
    fun gainSnappingAndFormattingHandleHalfStepsAndEdgeCases() {
        assertEquals(0.0, EqualizerCurveMath.snapGainDb(-0.0), 0.0)
        assertEquals(0.0, EqualizerCurveMath.snapGainDb(Double.NaN), 0.0)
        assertEquals(12.0, EqualizerCurveMath.snapGainDb(18.0), 0.0)
        assertEquals(-12.0, EqualizerCurveMath.snapGainDb(-18.0), 0.0)
        assertEquals(3.5, EqualizerCurveMath.snapGainDb(3.4), 0.0)
        assertEquals(-2.5, EqualizerCurveMath.snapGainDb(-2.6), 0.0)

        assertEquals("0", EqualizerCurveMath.formatGainValue(0.0))
        assertEquals("0", EqualizerCurveMath.formatGainValue(-0.0))
        assertEquals("+3.5", EqualizerCurveMath.formatGainValue(3.5))
        assertEquals("-6", EqualizerCurveMath.formatGainValue(-6.0))
        assertEquals("+12", EqualizerCurveMath.formatGainValue(12.0))
        assertEquals("-12", EqualizerCurveMath.formatGainValue(-12.0))
    }

    @Test
    fun yFractionMapsBidirectionallyWithBandRange() {
        assertEquals(0f, EqualizerCurveMath.dbToNormalizedY(12.0), 1e-6f)
        assertEquals(0.5f, EqualizerCurveMath.dbToNormalizedY(0.0), 1e-6f)
        assertEquals(1f, EqualizerCurveMath.dbToNormalizedY(-12.0), 1e-6f)
        assertEquals(12.0, EqualizerCurveMath.yFractionToGainDb(0f), 0.0)
        assertEquals(0.0, EqualizerCurveMath.yFractionToGainDb(0.5f), 0.0)
        assertEquals(-12.0, EqualizerCurveMath.yFractionToGainDb(1f), 0.0)
        for (i in 0 until Eq.BAND_COUNT) {
            assertEquals(i, EqualizerCurveMath.nearestBandIndex(EqualizerCurveMath.BAND_NORMALIZED_X[i]))
        }
    }

    @Test
    fun canResetDetectsNonFlatBandsEvenWhenDisabled() {
        val defaultSettings = AudioEffectsSettings.DEFAULT
        assertFalse(EqualizerCurveMath.canReset(defaultSettings))

        val rockDisabled = EqualizerEdits.setEnabled(EqualizerEdits.selectPreset(defaultSettings, "rock"), false)
        assertTrue(rockDisabled.equalizerIsFlat)
        assertTrue(EqualizerCurveMath.canReset(rockDisabled))

        val flatWithPreampDisabled = defaultSettings.copy(
            equalizer = EqualizerSettings(enabled = false, presetId = Eq.FLAT_PRESET_ID, preamp = -2.0)
        )
        assertTrue(EqualizerCurveMath.canReset(flatWithPreampDisabled))
    }

    @Test
    fun all23BuiltInPresetsLocalizeAndFallbackCleanly() {
        assertEquals(23, EQ_PRESETS.size)
        for (preset in EQ_PRESETS) {
            val esLabel = EqualizerCurveMath.localizedPresetName(preset, esStrings)
            val enLabel = EqualizerCurveMath.localizedPresetName(preset, enStrings)
            assertFalse("Missing es-MX key for ${preset.id}", esLabel.startsWith("settings.equalizer.presets."))
            assertFalse("Missing en-US key for ${preset.id}", enLabel.startsWith("settings.equalizer.presets."))
        }
        val emptyStrings = LocaleManager.stringsFromJson(LocaleEsMx, "{}")
        assertEquals("Rock", EqualizerCurveMath.localizedPresetName(EQ_PRESETS.first { it.id == "rock" }, emptyStrings))

        val custom = CustomPreset("custom-1", "Mi mezcla nocturna", List(Eq.BAND_COUNT) { 0.0 })
        val customSettings = AudioEffectsSettings(
            equalizer = EqualizerSettings(enabled = true, presetId = custom.id),
            customPresets = listOf(custom)
        )
        assertEquals("Mi mezcla nocturna", EqualizerCurveMath.currentPresetLabel(customSettings, enStrings))

        val manualSettings = AudioEffectsSettings(
            equalizer = EqualizerSettings(enabled = true, presetId = Eq.MANUAL_PRESET_ID)
        )
        assertEquals("Manual", EqualizerCurveMath.currentPresetLabel(manualSettings, esStrings))
        assertEquals("Manual", EqualizerCurveMath.currentPresetLabel(manualSettings, enStrings))
    }

    @Test
    fun accessibleBandLabelsUseLocaleTemplates() {
        assertEquals("Banda de 32 Hz", EqualizerCurveMath.bandAccessibleLabel(0, esStrings))
        assertEquals("Banda de 1 kHz", EqualizerCurveMath.bandAccessibleLabel(5, esStrings))
        assertEquals("Banda de 16 kHz", EqualizerCurveMath.bandAccessibleLabel(9, esStrings))
        assertEquals("32 Hz band", EqualizerCurveMath.bandAccessibleLabel(0, enStrings))
        assertEquals("1 kHz band", EqualizerCurveMath.bandAccessibleLabel(5, enStrings))
        assertEquals("16 kHz band", EqualizerCurveMath.bandAccessibleLabel(9, enStrings))
    }
}

package app.openfy.android.ui

import app.openfy.android.playback.AudioEffectsSettings
import app.openfy.android.playback.EQ_PRESETS
import app.openfy.android.playback.Eq
import app.openfy.android.playback.EqPreset
import app.openfy.android.playback.bandCoefficients
import app.openfy.android.playback.magnitudeDb
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Pure math and formatting helpers for the 10-band equalizer curve and labels.
 * Uses the exact RBJ biquad math from [app.openfy.android.playback.Equalizer] at 44.1 kHz.
 */
internal object EqualizerCurveMath {
    const val SAMPLE_RATE = 44_100.0
    const val CURVE_POINTS = 120
    const val MIN_GAIN_DB = -Eq.MAX_GAIN_DB
    const val MAX_GAIN_DB = Eq.MAX_GAIN_DB
    const val STEP_DB = 0.5
    const val SLIDER_STEPS = 47 // 48 intervals of 0.5 dB across -12..+12 dB

    /** Half an octave below 32 Hz gives symmetric visual margins for band 0 and band 9. */
    val MIN_FREQ = Eq.BANDS.first() / sqrt(2.0)

    /** Stays safely below 44.1 kHz Nyquist (22050 Hz) while framing 16 kHz cleanly. */
    const val MAX_FREQ = 22_000.0

    val BAND_SHORT_LABELS: List<String> = listOf(
        "32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"
    )

    private val LOG_MIN = ln(MIN_FREQ)
    private val LOG_SPAN = ln(MAX_FREQ) - LOG_MIN

    val CURVE_FREQUENCIES: DoubleArray = DoubleArray(CURVE_POINTS) { index ->
        val t = index.toDouble() / (CURVE_POINTS - 1)
        exp(LOG_MIN + t * LOG_SPAN)
    }

    val CURVE_NORMALIZED_X: FloatArray = FloatArray(CURVE_POINTS) { index ->
        index.toFloat() / (CURVE_POINTS - 1)
    }

    val BAND_NORMALIZED_X: FloatArray = FloatArray(Eq.BAND_COUNT) { index ->
        ((ln(Eq.BANDS[index]) - LOG_MIN) / LOG_SPAN).toFloat().coerceIn(0f, 1f)
    }

    /**
     * Evaluates the combined response curve (preamp + sum of all 10 biquad magnitudes in dB)
     * across [CURVE_POINTS] log-spaced frequencies at 44.1 kHz.
     */
    fun computeResponseDb(bands: List<Double>, preamp: Double): FloatArray {
        val coeffs = Array(Eq.BAND_COUNT) { index ->
            val gain = bands.getOrNull(index)?.takeIf { it.isFinite() } ?: 0.0
            bandCoefficients(index, gain, SAMPLE_RATE)
        }
        val safePreamp = if (preamp.isFinite()) preamp else 0.0
        return FloatArray(CURVE_POINTS) { pointIndex ->
            val freq = CURVE_FREQUENCIES[pointIndex]
            var total = safePreamp
            for (bandIndex in coeffs.indices) {
                total += magnitudeDb(coeffs[bandIndex], freq, SAMPLE_RATE)
            }
            if (total.isFinite()) total.toFloat() else 0f
        }
    }

    /** Clamps a gain to +-12 dB and snaps to 0.5 dB increments, normalizing -0.0 to 0.0. */
    fun snapGainDb(rawDb: Double): Double {
        if (!rawDb.isFinite()) return 0.0
        val clamped = rawDb.coerceIn(MIN_GAIN_DB, MAX_GAIN_DB)
        val snapped = (clamped * 2.0).roundToInt() / 2.0
        return if (snapped == 0.0) 0.0 else snapped
    }

    /** Maps +12 dB -> 0f, 0 dB -> 0.5f, -12 dB -> 1f. */
    fun dbToNormalizedY(db: Double): Float {
        if (!db.isFinite()) return 0.5f
        return ((MAX_GAIN_DB - db) / (MAX_GAIN_DB - MIN_GAIN_DB)).toFloat()
    }

    /** Maps vertical fraction 0f (+12 dB) .. 1f (-12 dB) to a snapped 0.5 dB gain. */
    fun yFractionToGainDb(yFraction: Float): Double {
        val clamped = yFraction.coerceIn(0f, 1f).toDouble()
        val raw = MAX_GAIN_DB - clamped * (MAX_GAIN_DB - MIN_GAIN_DB)
        return snapGainDb(raw)
    }

    /** Returns the band index whose log-frequency position is closest to [xFraction]. */
    fun nearestBandIndex(xFraction: Float): Int {
        var bestIndex = 0
        var bestDistance = Float.MAX_VALUE
        for (index in BAND_NORMALIZED_X.indices) {
            val distance = abs(BAND_NORMALIZED_X[index] - xFraction)
            if (distance < bestDistance) {
                bestDistance = distance
                bestIndex = index
            }
        }
        return bestIndex
    }

    /** Formats a dB number for `settings.equalizer.gain` (e.g. "+3.5", "-6", "0"). */
    fun formatGainValue(db: Double): String {
        if (!db.isFinite()) return "0"
        val tenths = (db.coerceIn(MIN_GAIN_DB, MAX_GAIN_DB) * 10.0).roundToInt()
        if (tenths == 0) return "0"
        val sign = if (tenths > 0) "+" else "-"
        val absTenths = abs(tenths)
        val whole = absTenths / 10
        val frac = absTenths % 10
        return if (frac == 0) "$sign$whole" else "$sign$whole.$frac"
    }

    /** True when any equalizer value differs from Plano (regardless of on/off switch). */
    fun canReset(settings: AudioEffectsSettings): Boolean {
        val eq = settings.equalizer
        return eq.presetId != Eq.FLAT_PRESET_ID ||
            eq.preamp != 0.0 ||
            eq.bands.any { it != 0.0 }
    }

    /** Localized display name for a built-in preset, falling back to [EqPreset.name]. */
    fun localizedPresetName(preset: EqPreset, strings: OpenfyStrings): String {
        val key = "settings.equalizer.presets.${preset.id}"
        val translated = strings.t(key)
        return if (translated == key) preset.name else translated
    }

    /** Current preset label: localized built-in, verbatim custom preset, or localized Manual. */
    fun currentPresetLabel(settings: AudioEffectsSettings, strings: OpenfyStrings): String {
        val presetId = settings.equalizer.presetId
        if (presetId == Eq.MANUAL_PRESET_ID) {
            return strings.t("settings.equalizer.manual")
        }
        EQ_PRESETS.firstOrNull { it.id == presetId }?.let { builtIn ->
            return localizedPresetName(builtIn, strings)
        }
        settings.customPresets.firstOrNull { it.id == presetId }?.let { custom ->
            return custom.name
        }
        val flat = EQ_PRESETS.first()
        return localizedPresetName(flat, strings)
    }

    /** Localized accessible frequency label (e.g. "32 Hz", "1 kHz"). */
    fun bandAccessibleFrequency(index: Int, strings: OpenfyStrings): String {
        val freq = Eq.BANDS.getOrElse(index) { 1000.0 }
        return if (freq < 1000.0) {
            strings.t("settings.equalizer.hz", "value" to freq.roundToInt())
        } else {
            strings.t("settings.equalizer.khz", "value" to (freq / 1000.0).roundToInt())
        }
    }

    /** Localized accessible band name (e.g. "Banda de 1 kHz"). */
    fun bandAccessibleLabel(index: Int, strings: OpenfyStrings): String =
        strings.t("settings.equalizer.band", "frequency" to bandAccessibleFrequency(index, strings))
}

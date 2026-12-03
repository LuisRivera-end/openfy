package app.openfy.android.ui

import app.openfy.android.playback.AudioEffectsSettings
import app.openfy.android.playback.EQ_PRESETS
import app.openfy.android.playback.Eq
import app.openfy.android.playback.EqPreset
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Pure math and formatting helpers for the 10-band equalizer curve and labels.
 * Builds a monotone cubic Hermite (PCHIP) spline passing directly through every
 * band handle without overshoot while keeping audio DSP filters untouched.
 */
internal object EqualizerCurveMath {
    const val SAMPLE_RATE = 44_100.0
    const val CURVE_POINTS = 120
    const val MIN_GAIN_DB = -Eq.MAX_GAIN_DB
    const val MAX_GAIN_DB = Eq.MAX_GAIN_DB
    const val STEP_DB = 0.5
    const val SLIDER_STEPS = 47 // 48 intervals of 0.5 dB across -12..+12 dB

    data class CubicSegment(
        val x0: Double,
        val y0: Double,
        val cx1: Double,
        val cy1: Double,
        val cx2: Double,
        val cy2: Double,
        val x1: Double,
        val y1: Double
    )

    data class CurveGeometry(
        val startX: Double,
        val startDb: Double,
        val endX: Double,
        val endDb: Double,
        val segments: List<CubicSegment>
    )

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

    private fun finiteOrZero(value: Double): Double = if (value.isFinite()) value else 0.0

    /**
     * Computes Fritsch-Carlson monotone piecewise cubic Hermite slopes (dB per normalized X)
     * for strictly increasing knot positions [xs].
     */
    fun computeBandSlopes(xs: DoubleArray, values: DoubleArray): DoubleArray {
        val count = min(xs.size, values.size)
        val slopes = DoubleArray(count)
        if (count <= 1) return slopes

        val h = DoubleArray(count - 1)
        val sec = DoubleArray(count - 1)
        for (i in 0 until count - 1) {
            h[i] = xs[i + 1] - xs[i]
            sec[i] = if (h[i] > 1e-12) (finiteOrZero(values[i + 1]) - finiteOrZero(values[i])) / h[i] else 0.0
        }

        for (i in 1 until count - 1) {
            val prev = sec[i - 1]
            val next = sec[i]
            if (prev * next > 0.0) {
                val w1 = 2.0 * h[i] + h[i - 1]
                val w2 = h[i] + 2.0 * h[i - 1]
                slopes[i] = (w1 + w2) / (w1 / prev + w2 / next)
            }
        }

        fun endpointSlope(h0: Double, h1: Double, sec0: Double, sec1: Double): Double {
            if (sec0 == 0.0) return 0.0
            val denom = h0 + h1
            val slope = if (denom > 1e-12) ((2.0 * h0 + h1) * sec0 - h0 * sec1) / denom else sec0
            if (slope * sec0 <= 0.0) return 0.0
            if (sec0 * sec1 <= 0.0 && abs(slope) > 2.0 * abs(sec0)) return 2.0 * sec0
            return slope
        }

        if (count == 2) {
            slopes[0] = sec[0]
            slopes[1] = sec[0]
        } else {
            slopes[0] = endpointSlope(h[0], h[1], sec[0], sec[1])
            slopes[count - 1] = endpointSlope(h[count - 2], h[count - 3], sec[count - 2], sec[count - 3])
        }
        return slopes
    }

    private fun makeSegment(x0: Double, y0: Double, m0: Double, x1: Double, y1: Double, m1: Double): CubicSegment {
        val dx = x1 - x0
        return CubicSegment(
            x0 = x0,
            y0 = y0,
            cx1 = x0 + dx / 3.0,
            cy1 = y0 + (m0 * dx) / 3.0,
            cx2 = x1 - dx / 3.0,
            cy2 = y1 - (m1 * dx) / 3.0,
            x1 = x1,
            y1 = y1
        )
    }

    /**
     * Builds C1 cubic Bezier geometry spanning [0, 1] in normalized X and passing directly
     * through `(BAND_NORMALIZED_X[i], bands[i] + preamp)` for every band.
     */
    fun buildCurveGeometry(bands: List<Double>, preamp: Double): CurveGeometry {
        val xs = DoubleArray(Eq.BAND_COUNT) { BAND_NORMALIZED_X[it].toDouble() }
        val count = xs.size
        val safePreamp = finiteOrZero(preamp)
        val values = DoubleArray(count) { i ->
            finiteOrZero(bands.getOrNull(i) ?: 0.0) + safePreamp
        }
        val slopes = computeBandSlopes(xs, values)

        val minTailDb = safePreamp + MIN_GAIN_DB
        val maxTailDb = safePreamp + MAX_GAIN_DB

        val hasLeftTail = xs[0] > 1e-6
        val startX = if (hasLeftTail) 0.0 else xs[0]
        var startDb = values[0]
        if (hasLeftTail) {
            val hL = xs[0]
            val rawLeft = values[0] - 0.5 * slopes[0] * hL
            val low = min(values[0], minTailDb)
            val high = max(values[0], maxTailDb)
            startDb = rawLeft.coerceIn(low, high)
            val chordL = (values[0] - startDb) / hL
            if (slopes[0] * chordL <= 0.0) {
                slopes[0] = 0.0
            } else if (abs(slopes[0]) > 3.0 * abs(chordL)) {
                slopes[0] = 3.0 * chordL
            }
        }

        val hasRightTail = 1.0 - xs[count - 1] > 1e-6
        val endX = if (hasRightTail) 1.0 else xs[count - 1]
        var endDb = values[count - 1]
        if (hasRightTail) {
            val hR = 1.0 - xs[count - 1]
            val rawRight = values[count - 1] + 0.5 * slopes[count - 1] * hR
            val low = min(values[count - 1], minTailDb)
            val high = max(values[count - 1], maxTailDb)
            endDb = rawRight.coerceIn(low, high)
            val chordR = (endDb - values[count - 1]) / hR
            if (slopes[count - 1] * chordR <= 0.0) {
                slopes[count - 1] = 0.0
            } else if (abs(slopes[count - 1]) > 3.0 * abs(chordR)) {
                slopes[count - 1] = 3.0 * chordR
            }
        }

        val segments = ArrayList<CubicSegment>((count - 1) + (if (hasLeftTail) 1 else 0) + (if (hasRightTail) 1 else 0))
        if (hasLeftTail) {
            segments.add(makeSegment(0.0, startDb, 0.0, xs[0], values[0], slopes[0]))
        }
        for (i in 0 until count - 1) {
            segments.add(makeSegment(xs[i], values[i], slopes[i], xs[i + 1], values[i + 1], slopes[i + 1]))
        }
        if (hasRightTail) {
            segments.add(makeSegment(xs[count - 1], values[count - 1], slopes[count - 1], 1.0, endDb, 0.0))
        }
        return CurveGeometry(startX, startDb, endX, endDb, segments)
    }

    /** Evaluates the PCHIP visual spline in dB at [normalizedX] in [0, 1]. */
    fun evaluateDbAtX(geometry: CurveGeometry, normalizedX: Double): Double {
        if (geometry.segments.isEmpty()) return geometry.startDb
        val clampedX = finiteOrZero(normalizedX).coerceIn(geometry.startX, geometry.endX)
        for (i in geometry.segments.indices) {
            val seg = geometry.segments[i]
            if (clampedX <= seg.x1 || i == geometry.segments.lastIndex) {
                val dx = seg.x1 - seg.x0
                val t = if (dx > 1e-12) ((clampedX - seg.x0) / dx).coerceIn(0.0, 1.0) else 0.0
                val u = 1.0 - t
                return (u * u * u * seg.y0) +
                    (3.0 * u * u * t * seg.cy1) +
                    (3.0 * u * t * t * seg.cy2) +
                    (t * t * t * seg.y1)
            }
        }
        return geometry.endDb
    }

    /**
     * Evaluates the monotone PCHIP equalizer curve in dB across [CURVE_POINTS] normalized positions.
     */
    fun computeResponseDb(bands: List<Double>, preamp: Double): FloatArray {
        val geometry = buildCurveGeometry(bands, preamp)
        return FloatArray(CURVE_POINTS) { pointIndex ->
            val value = evaluateDbAtX(geometry, CURVE_NORMALIZED_X[pointIndex].toDouble())
            if (value.isFinite()) value.toFloat() else 0f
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

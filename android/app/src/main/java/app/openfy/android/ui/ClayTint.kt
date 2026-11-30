package app.openfy.android.ui

import androidx.compose.ui.graphics.Color
import java.util.Locale
import kotlin.math.floor
import kotlin.math.pow

/**
 * Deterministic tinted clay palette derived in plain sRGB from a page tint hex.
 * Literal port of `shared/utils/clay-tint.ts`.
 */
data class ClayTint(
    val slab: String,
    val surface: String,
    val raised: String,
    val well: String,
    val boundary: String,
    val text: String,
    val textMuted: String,
    val accent: String,
    val onAccent: String,
    val dropContact: String,
    val dropAmbient: String,
    val highlight: String,
    val shade: String
) {
    val slabColor: Color get() = Color(parseClayTintColor(slab))
    val surfaceColor: Color get() = Color(parseClayTintColor(surface))
    val raisedColor: Color get() = Color(parseClayTintColor(raised))
    val wellColor: Color get() = Color(parseClayTintColor(well))
    val boundaryColor: Color get() = Color(parseClayTintColor(boundary))
    val textColor: Color get() = Color(parseClayTintColor(text))
    val textMutedColor: Color get() = Color(parseClayTintColor(textMuted))
    val accentColor: Color get() = Color(parseClayTintColor(accent))
    val onAccentColor: Color get() = Color(parseClayTintColor(onAccent))
    val dropContactColor: Color get() = Color(parseClayTintColor(dropContact))
    val dropAmbientColor: Color get() = Color(parseClayTintColor(dropAmbient))
    val highlightColor: Color get() = Color(parseClayTintColor(highlight))
    val shadeColor: Color get() = Color(parseClayTintColor(shade))
}

private val BASE = intArrayOf(9, 9, 11)
private val WHITE = intArrayOf(255, 255, 255)
private val BLACK = intArrayOf(0, 0, 0)
private val NEUTRAL_ACCENT = intArrayOf(216, 216, 216)
private val PASTEL_ANCHOR = intArrayOf(232, 232, 232)

private const val MAX_SLAB_LUMINANCE = 0.08
private const val SURFACE_WEIGHT = 10
private const val RAISED_WEIGHT = 16
private const val WELL_WEIGHT = 34
private const val ON_ACCENT_WEIGHT = 70
private const val TEXT_TINT_MAX_WEIGHT = 6
private const val MUTED_START_WEIGHT = 62
private const val ACHROMATIC_SPREAD = 8
private const val MAX_ACCENT_SAT = 40
private const val MIN_ACCENT_SAT = 18
private const val ACCENT_SPREAD_SCALE = 48

private const val DROP_CONTACT = "#0000008C"
private const val DROP_AMBIENT = "#00000061"
private const val HIGHLIGHT = "#FFFFFF1F"
private const val SHADE = "#0000008C"

private val HEX_REGEX = Regex("^#?([0-9a-fA-F]{6})$")

private fun parseClayTintColor(hex: String): Int {
    val digits = hex.removePrefix("#")
    return if (digits.length == 8) {
        val r = digits.substring(0, 2).toInt(16)
        val g = digits.substring(2, 4).toInt(16)
        val b = digits.substring(4, 6).toInt(16)
        val a = digits.substring(6, 8).toInt(16)
        (a shl 24) or (r shl 16) or (g shl 8) or b
    } else {
        val rgb = digits.toInt(16)
        (0xFF shl 24) or rgb
    }
}

private fun roundChannel(value: Double): Int = floor(value + 0.5).toInt()
private fun clampByte(value: Double): Int = minOf(255, maxOf(0, roundChannel(value)))
private fun hex(rgb: IntArray): String =
    String.format(Locale.US, "#%02X%02X%02X", rgb[0], rgb[1], rgb[2])

private fun mix(a: IntArray, b: IntArray, weight: Int): IntArray =
    IntArray(3) { i -> clampByte(((100 - weight) * a[i] + weight * b[i]) / 100.0) }

private fun linear(byte: Int): Double {
    val s = byte / 255.0
    return if (s <= 0.04045) s / 12.92 else ((s + 0.055) / 1.055).pow(2.4)
}

private fun luminance(rgb: IntArray): Double =
    0.2126 * linear(rgb[0]) + 0.7152 * linear(rgb[1]) + 0.0722 * linear(rgb[2])

private fun contrast(a: IntArray, b: IntArray): Double {
    val la = luminance(a)
    val lb = luminance(b)
    val hi = maxOf(la, lb)
    val lo = minOf(la, lb)
    return (hi + 0.05) / (lo + 0.05)
}

private fun parseHex(input: String?): IntArray {
    val digits = HEX_REGEX.matchEntire(input?.trim() ?: "")?.groupValues?.get(1) ?: return BASE
    val value = digits.toInt(16)
    return intArrayOf((value shr 16) and 255, (value shr 8) and 255, value and 255)
}

fun clayTint(tintHex: String? = null): ClayTint {
    val src = parseHex(tintHex)

    var slab = src
    if (luminance(slab) > MAX_SLAB_LUMINANCE) {
        slab = BLACK
        for (weight in 1..100) {
            val candidate = mix(src, BLACK, weight)
            if (luminance(candidate) <= MAX_SLAB_LUMINANCE) {
                slab = candidate
                break
            }
        }
    }

    val surface = mix(slab, WHITE, SURFACE_WEIGHT)
    val raised = mix(slab, WHITE, RAISED_WEIGHT)
    val well = mix(slab, BLACK, WELL_WEIGHT)
    val onAccent = mix(slab, BLACK, ON_ACCENT_WEIGHT)

    var boundary = WHITE
    for (weight in 0..100) {
        val candidate = mix(slab, WHITE, weight)
        if (
            contrast(candidate, well) >= 3.0 &&
            contrast(candidate, surface) >= 3.0 &&
            contrast(candidate, raised) >= 3.0
        ) {
            boundary = candidate
            break
        }
    }

    var text = WHITE
    for (weight in TEXT_TINT_MAX_WEIGHT downTo 0) {
        val candidate = mix(WHITE, slab, weight)
        if (
            contrast(candidate, well) >= 4.5 &&
            contrast(candidate, slab) >= 4.5 &&
            contrast(candidate, surface) >= 4.5 &&
            contrast(candidate, raised) >= 4.5
        ) {
            text = candidate
            break
        }
    }

    var textMuted = WHITE
    for (weight in MUTED_START_WEIGHT..100) {
        val candidate = mix(slab, WHITE, weight)
        if (
            contrast(candidate, well) >= 4.5 &&
            contrast(candidate, slab) >= 4.5 &&
            contrast(candidate, surface) >= 4.5 &&
            contrast(candidate, raised) >= 4.5
        ) {
            textMuted = candidate
            break
        }
    }

    val maxC = maxOf(src[0], src[1], src[2])
    val minC = minOf(src[0], src[1], src[2])
    val spread = maxC - minC

    val baseAccent = if (spread <= ACHROMATIC_SPREAD) {
        NEUTRAL_ACCENT
    } else {
        val vivid = intArrayOf(
            clampByte(((src[0] - minC) * 255) / spread.toDouble()),
            clampByte(((src[1] - minC) * 255) / spread.toDouble()),
            clampByte(((src[2] - minC) * 255) / spread.toDouble())
        )
        val sat = minOf(
            MAX_ACCENT_SAT,
            maxOf(MIN_ACCENT_SAT, roundChannel((spread * MAX_ACCENT_SAT) / ACCENT_SPREAD_SCALE.toDouble()))
        )
        mix(PASTEL_ANCHOR, vivid, sat)
    }

    var accent = WHITE
    for (weight in 0..100) {
        val candidate = mix(baseAccent, WHITE, weight)
        if (
            contrast(candidate, slab) >= 4.5 &&
            contrast(candidate, well) >= 4.5 &&
            contrast(candidate, raised) >= 3.0 &&
            contrast(onAccent, candidate) >= 4.5
        ) {
            accent = candidate
            break
        }
    }

    return ClayTint(
        slab = hex(slab),
        surface = hex(surface),
        raised = hex(raised),
        well = hex(well),
        boundary = hex(boundary),
        text = hex(text),
        textMuted = hex(textMuted),
        accent = hex(accent),
        onAccent = hex(onAccent),
        dropContact = DROP_CONTACT,
        dropAmbient = DROP_AMBIENT,
        highlight = HIGHLIGHT,
        shade = SHADE
    )
}

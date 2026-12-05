package app.openfy.android.ui

import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cbrt
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Colorful palette engine: recolours a hand-tuned Lila reference palette to any seed colour.
 *
 * Every Lila token is read as an OKLCH offset from the Lila seed (#B5A6D6) and replayed on the new
 * seed, so each style keeps its own lightness ladder, shadows, rims and glass veils. Literal port
 * of `shared/utils/palette.ts`:
 *
 * 1. Parsing: `#RRGGBB` or `#RRGGBBAA`, case-insensitive, `#` optional for the seed. An invalid seed
 *    is the Lila seed. A seed equal to the Lila seed returns the reference unchanged (`adjusted=false`).
 * 2. Colour space: sRGB (IEC 61966-2-1 transfer, exponent 2.4) -> linear -> OKLab (Ottosson 2020
 *    matrices below) -> OKLCH with hue in degrees `[0, 360)` from `atan2(b, a)`.
 * 3. Per token with OKLCH (L, C, h) and the seeds (L0, C0, h0) Lila and (L1, C1, h1) new:
 *    - fixed tokens (`FIXED_TOKENS`) and achromatic tokens (`C < 0.004`) are copied unchanged;
 *    - `k = min(C1 / C0, 1.25)` (a seed never makes a style louder than 1.25x Lila); `C' = C * k`;
 *      for low-chroma tones (`C < 0.03`) `C' = min(C', C * 1.5)`;
 *      for surface-depth tones (`L < 0.3` or `L > 0.9`) `C' = min(C', C)`;
 *    - `h' = h1 + wrap(h - h0)` with `wrap` into `(-180, 180]`; an achromatic seed (`C1 < 0.004`) uses `h1 = h0`;
 *    - `L' = L`;
 *    - gamut: if (L', C', h') is outside sRGB, binary-search C in `[0, C']` for 24 steps and keep the in-gamut bound;
 *    - alpha is copied from the reference byte.
 * 4. Channel rounding: `floor(clamp01(v) * 255 + 0.5)`; output is uppercase `#RRGGBB` (+ the reference `AA`).
 * 5. Contrast pass, in `CONTRAST_RULES` order, only between opaque colours: the floor for a pair is
 *    `min(target, ratio of the same pair in the reference)`. While a foreground is below its floor on
 *    any of its backgrounds, step its L by 0.005 (up when the first background's luminance is < 0.2,
 *    else down), re-apply the gamut rule, at most 200 steps. Any step marks the result `adjusted`.
 * 6. `adjusted` is also true when `|L1 - L0| > 0.25`, because the visible accent then differs from the picked swatch.
 * 7. Strings that embed colours (`glassShadow`) have each hex recoloured by rules 3-4 and no contrast rule.
 */
internal data class PaletteResult(
    val tokens: Map<String, String>,
    val clay: Map<String, String>?,
    val adjusted: Boolean,
)

internal object Palette {
    const val LILAC_SEED = "#B5A6D6"

    private val FIXED_TOKENS = setOf("danger", "statusOffline")

    private data class ContrastRule(
        val foreground: String,
        val backgrounds: List<String>,
        val target: Double,
    )

    private val CONTRAST_RULES = listOf(
        ContrastRule("accent", listOf("bg", "surface"), 3.0),
        ContrastRule("accentHover", listOf("bg", "surface"), 3.0),
        ContrastRule("accentPressed", listOf("bg", "surface"), 3.0),
        ContrastRule("focus", listOf("bg", "surface"), 3.0),
        ContrastRule("glassBorder", listOf("bg", "surface"), 3.0),
        ContrastRule("text", listOf("bg", "surface", "raised"), 4.5),
        ContrastRule("textStrong", listOf("bg", "surface", "raised"), 4.5),
        ContrastRule("textSoft", listOf("bg", "surface", "raised"), 4.5),
        ContrastRule("textBody", listOf("bg", "surface", "raised"), 4.5),
        ContrastRule("textSecondary", listOf("bg", "surface", "raised"), 4.5),
        ContrastRule("textMuted", listOf("bg", "surface", "raised"), 4.5),
        ContrastRule("textSubtle", listOf("bg", "surface", "raised"), 4.5),
        ContrastRule("textMeta", listOf("bg", "surface", "raised"), 4.5),
        ContrastRule("textFaint", listOf("bg", "surface"), 4.5),
        ContrastRule("onAccent", listOf("accent", "accentHover", "accentPressed"), 4.5),
        ContrastRule("onAccentAlt", listOf("accent"), 4.5),
        ContrastRule("onText", listOf("text"), 4.5),
        ContrastRule("onChipSelected", listOf("chipSelected"), 4.5),
        ContrastRule("frameMuted", listOf("frameBackground", "frameSurface"), 4.5),
        ContrastRule("panelMuted", listOf("bg"), 4.5),
        ContrastRule("avatarInk", listOf("avatarFill"), 4.5),
        ContrastRule("clay.boundary", listOf("raised", "clay.well"), 3.0),
    )

    private val HEX_PATTERN = Regex("^#?([0-9a-fA-F]{6})([0-9a-fA-F]{2})?$")
    private val EMBEDDED_HEX = Regex("#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?\\b")

    private data class ParsedHex(val r: Int, val g: Int, val b: Int, val alpha: String)
    private data class Lch(val l: Double, val c: Double, val h: Double)
    private data class LinearRgb(val r: Double, val g: Double, val b: Double)
    private data class Transfer(val k: Double, val h0: Double, val h1: Double)

    val presets: List<GeneratedPalettePreset>
        get() = GeneratedPalettePresets

    // --- colour math ---------------------------------------------------------------------------

    private fun clamp01(v: Double): Double = if (v < 0.0) 0.0 else if (v > 1.0) 1.0 else v

    private fun toLinear(c: Double): Double =
        if (c <= 0.04045) c / 12.92 else ((c + 0.055) / 1.055).pow(2.4)

    private fun fromLinear(c: Double): Double =
        if (c <= 0.0031308) 12.92 * c else 1.055 * c.pow(1.0 / 2.4) - 0.055

    private fun byte(v: Double): Int = floor(clamp01(v) * 255.0 + 0.5).toInt()

    private fun parse(hex: String): ParsedHex? {
        val m = HEX_PATTERN.matchEntire(hex.trim()) ?: return null
        val n = m.groupValues[1].toInt(16)
        val alpha = m.groupValues[2].uppercase(Locale.ROOT)
        return ParsedHex((n shr 16) and 255, (n shr 8) and 255, n and 255, alpha)
    }

    private fun rgbToLch(r8: Int, g8: Int, b8: Int): Lch {
        val r = toLinear(r8 / 255.0)
        val g = toLinear(g8 / 255.0)
        val b = toLinear(b8 / 255.0)
        val l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        val m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        val s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        val bigL = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        val a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        val bLab = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        var h = atan2(bLab, a) * 180.0 / PI
        if (h < 0.0) h += 360.0
        return Lch(bigL, sqrt(a * a + bLab * bLab), h)
    }

    private fun lchToLinear(lch: Lch): LinearRgb {
        val rad = lch.h * PI / 180.0
        val a = lch.c * cos(rad)
        val b = lch.c * sin(rad)
        val l = lch.l + 0.3963377774 * a + 0.2158037573 * b
        val m = lch.l - 0.1055613458 * a - 0.0638541728 * b
        val s = lch.l - 0.0894841775 * a - 1.2914855480 * b
        val l3 = l * l * l
        val m3 = m * m * m
        val s3 = s * s * s
        return LinearRgb(
            4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
            -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
            -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3,
        )
    }

    private fun inGamut(lch: Lch): Boolean {
        val (r, g, b) = lchToLinear(lch)
        return r >= -1e-6 && r <= 1.0 + 1e-6 &&
            g >= -1e-6 && g <= 1.0 + 1e-6 &&
            b >= -1e-6 && b <= 1.0 + 1e-6
    }

    private fun gamut(lch: Lch): Lch {
        val clampedL = clamp01(lch.l)
        val lc = Lch(clampedL, lch.c, lch.h)
        if (inGamut(lc)) return lc
        var lo = 0.0
        var hi = lch.c
        for (i in 0 until 24) {
            val mid = (lo + hi) / 2.0
            if (inGamut(Lch(clampedL, mid, lch.h))) lo = mid else hi = mid
        }
        return Lch(clampedL, lo, lch.h)
    }

    private fun formatRgb(r: Int, g: Int, b: Int, alpha: String = ""): String =
        String.format(Locale.ROOT, "#%02X%02X%02X%s", r, g, b, alpha)

    private fun formatLch(lch: Lch, alpha: String): String {
        val (r, g, b) = lchToLinear(lch)
        return formatRgb(
            byte(fromLinear(clamp01(r))),
            byte(fromLinear(clamp01(g))),
            byte(fromLinear(clamp01(b))),
            alpha,
        )
    }

    private fun luminance(r: Int, g: Int, b: Int): Double =
        0.2126 * toLinear(r / 255.0) + 0.7152 * toLinear(g / 255.0) + 0.0722 * toLinear(b / 255.0)

    fun contrastRatio(a: String, b: String): Double {
        val pa = parse(a) ?: return 1.0
        val pb = parse(b) ?: return 1.0
        val la = luminance(pa.r, pa.g, pa.b)
        val lb = luminance(pb.r, pb.g, pb.b)
        return (maxOf(la, lb) + 0.05) / (minOf(la, lb) + 0.05)
    }

    /** Normalised `#RRGGBB` for a seed, or null when it is not a 6-digit hex colour. */
    fun normalizeSeed(seed: String?): String? {
        if (seed == null) return null
        val p = parse(seed) ?: return null
        return if (p.alpha.isEmpty()) formatRgb(p.r, p.g, p.b) else null
    }

    // --- transfer ------------------------------------------------------------------------------

    private fun transferColor(hex: String, t: Transfer): String {
        val p = parse(hex) ?: return hex
        val (l, cOrig, h) = rgbToLch(p.r, p.g, p.b)
        if (cOrig < 0.004) return hex.uppercase(Locale.ROOT)
        var c = cOrig * t.k
        if (cOrig < 0.03) c = minOf(c, cOrig * 1.5)
        if (l < 0.3 || l > 0.9) c = minOf(c, cOrig)
        var d = h - t.h0
        while (d > 180.0) d -= 360.0
        while (d <= -180.0) d += 360.0
        var nh = t.h1 + d
        nh = ((nh % 360.0) + 360.0) % 360.0
        return formatLch(gamut(Lch(l, c, nh)), p.alpha)
    }

    private fun recolorString(value: String, t: Transfer): String =
        EMBEDDED_HEX.replace(value) { match -> transferColor(match.value, t) }

    private fun step(hex: String, up: Boolean): String {
        val p = parse(hex)!!
        val (l, c, h) = rgbToLch(p.r, p.g, p.b)
        return formatLch(gamut(Lch(l + if (up) 0.005 else -0.005, c, h)), p.alpha)
    }

    private fun opaque(hex: String?): Boolean {
        val alpha = hex?.let { parse(it)?.alpha } ?: return false
        return alpha.isEmpty() || alpha == "FF"
    }

    /** Recolours one reference (style `"glass"|"clay"|"minimal"`, mode `"dark"|"light"`) to `seed`. */
    fun derive(style: String, mode: String, seed: String?): PaletteResult {
        val key = "$style/$mode"
        val reference = requireNotNull(PaletteReferenceTokens[key]) {
            "Unknown palette reference: $key"
        }
        return transfer(reference, PaletteReferenceClay[key], seed)
    }

    /** Recolours one reference palette (one style, one mode) to `seed`. */
    fun transfer(
        reference: Map<String, String>,
        referenceClay: Map<String, String>?,
        seed: String?,
    ): PaletteResult {
        val target = normalizeSeed(seed) ?: LILAC_SEED
        if (target == LILAC_SEED) {
            return PaletteResult(reference.toMap(), referenceClay?.toMap(), adjusted = false)
        }

        val p0 = parse(LILAC_SEED)!!
        val p1 = parse(target)!!
        val (l0, c0, h0) = rgbToLch(p0.r, p0.g, p0.b)
        val (l1, c1, h1raw) = rgbToLch(p1.r, p1.g, p1.b)
        val h1 = if (c1 < 0.004) h0 else h1raw
        val t = Transfer(minOf(c1 / c0, 1.25), h0, h1)

        val tokens = LinkedHashMap<String, String>(reference.size)
        for ((name, value) in reference) {
            tokens[name] = when {
                name in FIXED_TOKENS -> value
                name == "glassShadow" -> recolorString(value, t)
                else -> transferColor(value, t)
            }
        }

        val clay = referenceClay?.let { refClay ->
            LinkedHashMap<String, String>(refClay.size).apply {
                for ((k, v) in refClay) put(k, transferColor(v, t))
            }
        }

        fun getVal(out: Boolean, name: String): String? =
            if (name.startsWith("clay.")) {
                val key = name.removePrefix("clay.")
                if (out) clay?.get(key) else referenceClay?.get(key)
            } else {
                if (out) tokens[name] else reference[name]
            }

        fun setVal(name: String, value: String) {
            if (name.startsWith("clay.")) {
                clay?.set(name.removePrefix("clay."), value)
            } else {
                tokens[name] = value
            }
        }

        var adjusted = abs(l1 - l0) > 0.25
        for (rule in CONTRAST_RULES) {
            val initial = getVal(true, rule.foreground)
            if (!opaque(initial)) continue
            val pairs = buildList {
                for (bg in rule.backgrounds) {
                    val outBg = getVal(true, bg)
                    val refBg = getVal(false, bg)
                    val refFg = getVal(false, rule.foreground)
                    if (!opaque(outBg) || !opaque(refBg) || refFg == null) continue
                    add(outBg!! to minOf(rule.target, contrastRatio(refFg, refBg!!)))
                }
            }
            if (pairs.isEmpty()) continue
            val firstBg = parse(pairs[0].first)!!
            val up = luminance(firstBg.r, firstBg.g, firstBg.b) < 0.2
            var color = initial!!
            for (i in 0 until 200) {
                if (pairs.none { (bg, floor) -> contrastRatio(color, bg) < floor - 1e-9 }) break
                color = step(color, up)
                adjusted = true
            }
            setVal(rule.foreground, color)
        }

        return PaletteResult(tokens, clay, adjusted)
    }
}

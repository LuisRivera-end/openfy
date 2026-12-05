package app.openfy.android.ui

import androidx.compose.material3.ColorScheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Immutable
import androidx.compose.ui.graphics.Color
import com.materialkolor.dynamiccolor.MaterialDynamicColors
import com.materialkolor.hct.Hct
import com.materialkolor.scheme.SchemeTonalSpot
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import java.util.Locale

internal const val ThemeClassic = "classic"
internal const val ThemeGlass = "glass"
internal const val ThemeClay = "clay"
internal const val ThemeMinimal = "minimal"
internal const val ThemeMaterial = "material"

internal val LegacyThemeIds: Map<String, String> = mapOf(
    "lilac-glass" to ThemeGlass,
    "lilac-clay" to ThemeClay,
    "lilac-minimal" to ThemeMinimal,
    "lilac-material" to ThemeMaterial,
)

internal val PaletteStyles: List<String> = listOf(ThemeGlass, ThemeClay, ThemeMinimal, ThemeMaterial)

private val AndroidKnownThemes = setOf(ThemeClassic, ThemeGlass, ThemeClay, ThemeMinimal, ThemeMaterial)
private val WebKnownThemes = setOf(ThemeClassic, ThemeGlass, ThemeClay, ThemeMinimal)

/**
 * Style ids, legacy theme ids and per-style colour choices. Pinned across web, Windows and Android
 * by `tests/fixtures/theme-migration-contract.json` (`shared/utils/theme-colors.ts`).
 */
internal fun migrateThemeId(value: String?, platform: String = "android"): String? {
    if (value == null) return null
    val id = LegacyThemeIds[value] ?: value
    val known = if (platform == "android") AndroidKnownThemes else WebKnownThemes
    return if (id in known) id else null
}

internal fun isPaletteStyle(value: String?): Boolean = value != null && value in PaletteStyles

@Immutable
internal sealed interface ColorChoice {
    @Immutable data class Preset(val preset: String) : ColorChoice
    @Immutable data class Custom(val custom: String) : ColorChoice
}

internal typealias ThemeColors = Map<String, ColorChoice>

internal val DefaultColorChoice: ColorChoice = ColorChoice.Preset(DefaultPalettePreset)

internal fun normalizeColorChoice(element: JsonElement?): ColorChoice? {
    val obj = element as? JsonObject ?: return null
    val presetEl = obj["preset"] as? JsonPrimitive
    if (presetEl != null && presetEl.isString) {
        val id = presetEl.content
        if (Palette.presets.any { it.id == id }) return ColorChoice.Preset(id)
    }
    val customEl = obj["custom"] as? JsonPrimitive
    if (customEl != null && customEl.isString) {
        val seed = Palette.normalizeSeed(customEl.content)
        if (seed != null) return ColorChoice.Custom(seed)
    }
    return null
}

/** Drops unknown styles and invalid choices; accepts a JSON string. */
internal fun normalizeThemeColors(raw: String?): ThemeColors {
    if (raw.isNullOrBlank()) return emptyMap()
    val parsed = runCatching { Json.parseToJsonElement(raw) }.getOrNull() ?: return emptyMap()
    return normalizeThemeColors(parsed)
}

/** Drops unknown styles and invalid choices; accepts a parsed JSON element (object or string). */
internal fun normalizeThemeColors(element: JsonElement?): ThemeColors {
    if (element == null) return emptyMap()
    val source = if (element is JsonPrimitive && element.isString) {
        runCatching { Json.parseToJsonElement(element.content) }.getOrNull() ?: return emptyMap()
    } else {
        element
    }
    val obj = source as? JsonObject ?: return emptyMap()
    val out = LinkedHashMap<String, ColorChoice>()
    for (style in PaletteStyles) {
        val choice = normalizeColorChoice(obj[style])
        if (choice != null) out[style] = choice
    }
    return out
}

internal fun serializeThemeColors(colors: ThemeColors): String {
    val jsonObj = buildJsonObject {
        for (style in PaletteStyles) {
            when (val choice = colors[style]) {
                is ColorChoice.Preset -> {
                    if (Palette.presets.any { it.id == choice.preset }) {
                        putJsonObject(style) { put("preset", choice.preset) }
                    }
                }
                is ColorChoice.Custom -> {
                    Palette.normalizeSeed(choice.custom)?.let { seed ->
                        putJsonObject(style) { put("custom", seed) }
                    }
                }
                null -> Unit
            }
        }
    }
    return Json.encodeToString(jsonObj)
}

internal fun colorChoiceFor(colors: ThemeColors, style: String): ColorChoice =
    colors[style] ?: DefaultColorChoice

/** The seed hex of a choice; unknown presets fall back to the default preset. */
internal fun colorSeed(choice: ColorChoice?): String {
    val defaultSeed = Palette.presets.first { it.id == DefaultPalettePreset }.seed
    return when (choice) {
        is ColorChoice.Custom -> Palette.normalizeSeed(choice.custom) ?: defaultSeed
        is ColorChoice.Preset -> Palette.presets.firstOrNull { it.id == choice.preset }?.seed ?: defaultSeed
        null -> defaultSeed
    }
}

internal fun sameColorChoice(a: ColorChoice?, b: ColorChoice?): Boolean {
    if (a == null || b == null) return false
    return when {
        a is ColorChoice.Preset && b is ColorChoice.Preset -> a.preset == b.preset
        a is ColorChoice.Custom && b is ColorChoice.Custom -> a.custom.uppercase(Locale.ROOT) == b.custom.uppercase(Locale.ROOT)
        else -> false
    }
}

/** Parses a preset id or `#RRGGBB` / `RRGGBB` string (used by QA hooks). */
internal fun parseColorChoiceArg(raw: String?): ColorChoice? {
    val trimmed = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
    val lower = trimmed.lowercase(Locale.ROOT)
    if (Palette.presets.any { it.id == lower }) return ColorChoice.Preset(lower)
    val seed = Palette.normalizeSeed(trimmed) ?: return null
    return ColorChoice.Custom(seed)
}

internal fun colorChoiceLabel(choice: ColorChoice, strings: OpenfyStrings, includeCustomHex: Boolean = false): String =
    when (choice) {
        is ColorChoice.Preset -> {
            val preset = Palette.presets.firstOrNull { it.id == choice.preset }
                ?: Palette.presets.first { it.id == DefaultPalettePreset }
            ColorStrings.presetName(preset, strings)
        }
        is ColorChoice.Custom -> {
            val hex = Palette.normalizeSeed(choice.custom) ?: choice.custom.uppercase(Locale.ROOT)
            if (includeCustomHex) strings.tColor("settings.personalization.color.customWithHex", "hex" to hex)
            else strings.tColor("settings.personalization.color.custom")
        }
    }

/**
 * Parses a CSS hex token from [Palette] (`#RRGGBB` or `#RRGGBBAA`, alpha last) into a Compose [Color].
 */
internal fun parsePaletteColor(hex: String, fallback: Color = Color.Transparent): Color {
    val clean = hex.trim().removePrefix("#")
    return when (clean.length) {
        6 -> {
            val rgb = clean.toLongOrNull(16) ?: return fallback
            Color((0xFF000000L or rgb).toInt())
        }
        8 -> {
            val rgb = clean.substring(0, 6).toLongOrNull(16) ?: return fallback
            val alpha = clean.substring(6, 8).toLongOrNull(16) ?: return fallback
            Color(((alpha shl 24) or rgb).toInt())
        }
        else -> fallback
    }
}

private val EmbeddedHexPattern = Regex("#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?\\b")

internal fun extractShadowColor(shadowCss: String?, fallback: Color = Color.Black): Color {
    if (shadowCss.isNullOrBlank()) return fallback
    val match = EmbeddedHexPattern.find(shadowCss) ?: return fallback
    return parsePaletteColor(match.value, fallback)
}

/**
 * Builds a Material 3 [ColorScheme] at runtime from a hex seed using [SchemeTonalSpot]
 * (matching `scripts/generate-themes.mjs`'s `@material/material-color-utilities` generation).
 */
internal fun materialColorSchemeFromSeed(seedHex: String?, dark: Boolean): ColorScheme {
    val seed = Palette.normalizeSeed(seedHex) ?: Palette.LILAC_SEED
    val rgb = seed.removePrefix("#").toInt(16)
    val argb = (0xFF shl 24) or rgb
    val scheme = SchemeTonalSpot(Hct.fromInt(argb), dark, 0.0)
    val mdc = MaterialDynamicColors()
    fun role(color: com.materialkolor.dynamiccolor.DynamicColor): Color = Color(color.getArgb(scheme))
    return if (dark) {
        darkColorScheme(
            primary = role(mdc.primary()),
            onPrimary = role(mdc.onPrimary()),
            primaryContainer = role(mdc.primaryContainer()),
            onPrimaryContainer = role(mdc.onPrimaryContainer()),
            inversePrimary = role(mdc.inversePrimary()),
            secondary = role(mdc.secondary()),
            onSecondary = role(mdc.onSecondary()),
            secondaryContainer = role(mdc.secondaryContainer()),
            onSecondaryContainer = role(mdc.onSecondaryContainer()),
            tertiary = role(mdc.tertiary()),
            onTertiary = role(mdc.onTertiary()),
            tertiaryContainer = role(mdc.tertiaryContainer()),
            onTertiaryContainer = role(mdc.onTertiaryContainer()),
            background = role(mdc.background()),
            onBackground = role(mdc.onBackground()),
            surface = role(mdc.surface()),
            onSurface = role(mdc.onSurface()),
            surfaceVariant = role(mdc.surfaceVariant()),
            onSurfaceVariant = role(mdc.onSurfaceVariant()),
            surfaceTint = role(mdc.surfaceTint()),
            inverseSurface = role(mdc.inverseSurface()),
            inverseOnSurface = role(mdc.inverseOnSurface()),
            error = role(mdc.error()),
            onError = role(mdc.onError()),
            errorContainer = role(mdc.errorContainer()),
            onErrorContainer = role(mdc.onErrorContainer()),
            outline = role(mdc.outline()),
            outlineVariant = role(mdc.outlineVariant()),
            scrim = role(mdc.scrim()),
            surfaceBright = role(mdc.surfaceBright()),
            surfaceDim = role(mdc.surfaceDim()),
            surfaceContainer = role(mdc.surfaceContainer()),
            surfaceContainerHigh = role(mdc.surfaceContainerHigh()),
            surfaceContainerHighest = role(mdc.surfaceContainerHighest()),
            surfaceContainerLow = role(mdc.surfaceContainerLow()),
            surfaceContainerLowest = role(mdc.surfaceContainerLowest()),
        )
    } else {
        lightColorScheme(
            primary = role(mdc.primary()),
            onPrimary = role(mdc.onPrimary()),
            primaryContainer = role(mdc.primaryContainer()),
            onPrimaryContainer = role(mdc.onPrimaryContainer()),
            inversePrimary = role(mdc.inversePrimary()),
            secondary = role(mdc.secondary()),
            onSecondary = role(mdc.onSecondary()),
            secondaryContainer = role(mdc.secondaryContainer()),
            onSecondaryContainer = role(mdc.onSecondaryContainer()),
            tertiary = role(mdc.tertiary()),
            onTertiary = role(mdc.onTertiary()),
            tertiaryContainer = role(mdc.tertiaryContainer()),
            onTertiaryContainer = role(mdc.onTertiaryContainer()),
            background = role(mdc.background()),
            onBackground = role(mdc.onBackground()),
            surface = role(mdc.surface()),
            onSurface = role(mdc.onSurface()),
            surfaceVariant = role(mdc.surfaceVariant()),
            onSurfaceVariant = role(mdc.onSurfaceVariant()),
            surfaceTint = role(mdc.surfaceTint()),
            inverseSurface = role(mdc.inverseSurface()),
            inverseOnSurface = role(mdc.inverseOnSurface()),
            error = role(mdc.error()),
            onError = role(mdc.onError()),
            errorContainer = role(mdc.errorContainer()),
            onErrorContainer = role(mdc.onErrorContainer()),
            outline = role(mdc.outline()),
            outlineVariant = role(mdc.outlineVariant()),
            scrim = role(mdc.scrim()),
            surfaceBright = role(mdc.surfaceBright()),
            surfaceDim = role(mdc.surfaceDim()),
            surfaceContainer = role(mdc.surfaceContainer()),
            surfaceContainerHigh = role(mdc.surfaceContainerHigh()),
            surfaceContainerHighest = role(mdc.surfaceContainerHighest()),
            surfaceContainerLow = role(mdc.surfaceContainerLow()),
            surfaceContainerLowest = role(mdc.surfaceContainerLowest()),
        )
    }
}

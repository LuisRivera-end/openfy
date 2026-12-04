package app.openfy.android.ui

/**
 * Temporary Kotlin fallback strings for the per-style colour palette UI.
 * The orchestrator will move these keys into `shared/locales/es-MX.json` and `en-US.json`;
 * [OpenfyStrings.tColor] prefers the loaded shared locale first and falls back to this table.
 */
internal object ColorStrings {
    val esMx: Map<String, String> = mapOf(
        "settings.personalization.color.title" to "Color",
        "settings.personalization.color.activeLabel" to "{style}: {color}",
        "settings.personalization.color.groupAria" to "Color de {style}",
        "settings.personalization.color.custom" to "Personalizado",
        "settings.personalization.color.customWithHex" to "Personalizado ({hex})",
        "settings.personalization.color.customTitle" to "Color personalizado",
        "settings.personalization.color.hue" to "Matiz",
        "settings.personalization.color.tone" to "Tono",
        "settings.personalization.color.hex" to "Hex",
        "settings.personalization.color.hexInvalid" to "Usa un código hex de 6 dígitos, por ejemplo #1A237E.",
        "settings.personalization.color.apply" to "Aplicar",
        "settings.personalization.color.adjustedNotice" to "Ajustamos el tono para que todo se lea bien",
        "settings.personalization.color.previewIn" to "Vista previa en {style} ({mode})",
        "settings.personalization.color.previewAccent" to "Acento {hex}",
        "settings.personalization.color.previewBackground" to "Fondo {hex}",
        "settings.personalization.color.previewChip" to "Vista previa",
        "settings.personalization.color.presets.lilac" to "Lila",
        "settings.personalization.color.presets.indigo" to "Índigo",
        "settings.personalization.color.presets.blue" to "Azul",
        "settings.personalization.color.presets.teal" to "Turquesa",
        "settings.personalization.color.presets.mint" to "Menta",
        "settings.personalization.color.presets.green" to "Verde",
        "settings.personalization.color.presets.amber" to "Ámbar",
        "settings.personalization.color.presets.sand" to "Arena",
        "settings.personalization.color.presets.coral" to "Coral",
        "settings.personalization.color.presets.red" to "Rojo",
        "settings.personalization.color.presets.pink" to "Rosa",
        "settings.personalization.color.presets.graphite" to "Grafito",
        "settings.personalization.logo.color" to "Color",
        "settings.personalization.logo.colorDesc" to "Teñido con el color activo",
        "settings.personalization.logo.colorTintedDesc" to "Teñido en {color}",
    )

    val enUs: Map<String, String> = mapOf(
        "settings.personalization.color.title" to "Color",
        "settings.personalization.color.activeLabel" to "{style}: {color}",
        "settings.personalization.color.groupAria" to "{style} color",
        "settings.personalization.color.custom" to "Custom",
        "settings.personalization.color.customWithHex" to "Custom ({hex})",
        "settings.personalization.color.customTitle" to "Custom color",
        "settings.personalization.color.hue" to "Hue",
        "settings.personalization.color.tone" to "Tone",
        "settings.personalization.color.hex" to "Hex",
        "settings.personalization.color.hexInvalid" to "Enter a 6-digit hex code, for example #1A237E.",
        "settings.personalization.color.apply" to "Apply",
        "settings.personalization.color.adjustedNotice" to "We adjusted the tone to keep everything easy to read",
        "settings.personalization.color.previewIn" to "Preview in {style} ({mode})",
        "settings.personalization.color.previewAccent" to "Accent {hex}",
        "settings.personalization.color.previewBackground" to "Background {hex}",
        "settings.personalization.color.previewChip" to "Preview",
        "settings.personalization.color.presets.lilac" to "Lilac",
        "settings.personalization.color.presets.indigo" to "Indigo",
        "settings.personalization.color.presets.blue" to "Blue",
        "settings.personalization.color.presets.teal" to "Teal",
        "settings.personalization.color.presets.mint" to "Mint",
        "settings.personalization.color.presets.green" to "Green",
        "settings.personalization.color.presets.amber" to "Amber",
        "settings.personalization.color.presets.sand" to "Sand",
        "settings.personalization.color.presets.coral" to "Coral",
        "settings.personalization.color.presets.red" to "Red",
        "settings.personalization.color.presets.pink" to "Pink",
        "settings.personalization.color.presets.graphite" to "Graphite",
        "settings.personalization.logo.color" to "Color",
        "settings.personalization.logo.colorDesc" to "Tinted with the active color",
        "settings.personalization.logo.colorTintedDesc" to "Tinted in {color}",
    )

    fun presetName(preset: GeneratedPalettePreset, strings: OpenfyStrings): String {
        val key = "settings.personalization.color.presets.${preset.id}"
        val fromLocale = strings.t(key)
        if (fromLocale != key) return fromLocale
        return if (strings.locale.startsWith("en", ignoreCase = true)) preset.nameEn else preset.nameEs
    }
}

internal fun OpenfyStrings.tColor(key: String, vararg args: Pair<String, Any?>): String {
    val fromLocale = t(key, *args)
    if (fromLocale != key) return fromLocale
    val table = if (locale.startsWith("en", ignoreCase = true)) ColorStrings.enUs else ColorStrings.esMx
    var result = table[key] ?: ColorStrings.esMx[key] ?: key
    for ((name, value) in args) {
        result = result.replace("{$name}", value?.toString() ?: "")
    }
    return result
}

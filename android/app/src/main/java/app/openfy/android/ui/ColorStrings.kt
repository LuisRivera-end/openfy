package app.openfy.android.ui

/** Colour palette strings live in shared/locales (settings.personalization.color.*); preset names come from shared/palette/presets.json. */
internal object ColorStrings {
    fun presetName(preset: GeneratedPalettePreset, strings: OpenfyStrings): String {
        val key = "settings.personalization.color.presets.${preset.id}"
        val fromLocale = strings.t(key)
        if (fromLocale != key) return fromLocale
        return if (strings.locale.startsWith("en", ignoreCase = true)) preset.nameEn else preset.nameEs
    }
}

internal fun OpenfyStrings.tColor(key: String, vararg args: Pair<String, Any?>): String = t(key, *args)

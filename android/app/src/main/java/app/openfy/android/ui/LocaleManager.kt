package app.openfy.android.ui

import android.content.Context
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import java.util.Locale

internal const val LocaleSystem = "system"
internal const val LocaleEsMx = "es-MX"
internal const val LocaleEnUs = "en-US"

internal val LanguagePref = stringPreferencesKey("language")

@Immutable
internal data class OpenfyStrings(
    val locale: String,
    private val map: Map<String, String>,
    private val fallback: Map<String, String> = emptyMap(),
) {
    fun t(key: String, vararg args: Pair<String, Any?>): String {
        val template = map[key] ?: fallback[key] ?: key
        if (args.isEmpty()) return template
        var result = template
        for ((name, value) in args) {
            result = result.replace("{$name}", value?.toString() ?: "")
        }
        return result
    }

    fun tp(baseKey: String, count: Int, vararg args: Pair<String, Any?>): String {
        val suffix = if (count == 1) "one" else "other"
        return t("${baseKey}_$suffix", "count" to count, *args)
    }
}

internal val LocalStrings = staticCompositionLocalOf {
    OpenfyStrings(LocaleEsMx, emptyMap())
}

/**
 * Strings of the language on screen, for code that cannot read [LocalStrings]: list scopes, semantics and the view model.
 * It is snapshot state, so a composable that reads it is redrawn when the language changes.
 */
internal var uiStrings by mutableStateOf(OpenfyStrings(LocaleEsMx, emptyMap()))

internal fun uiText(key: String, vararg args: Pair<String, Any?>): String = uiStrings.t(key, *args)

internal object LocaleManager {
    @Volatile
    private var cached: Map<String, Map<String, String>>? = null

    fun resolveLocale(preference: String?, systemLocale: Locale = Locale.getDefault()): String {
        if (preference == LocaleEsMx || preference == LocaleEnUs) return preference
        val lang = systemLocale.language.lowercase(Locale.ROOT)
        return if (lang == "en") LocaleEnUs else LocaleEsMx
    }

    fun strings(context: Context, preference: String?, systemLocale: Locale = Locale.getDefault()): OpenfyStrings {
        val all = ensureLoaded(context)
        val resolved = resolveLocale(preference, systemLocale)
        val fallback = all[LocaleEsMx].orEmpty()
        return OpenfyStrings(resolved, all[resolved] ?: fallback, fallback)
    }

    fun stringsFromJson(locale: String, primaryJson: String, fallbackJson: String = primaryJson): OpenfyStrings {
        val primary = parse(primaryJson)
        val fallback = if (fallbackJson == primaryJson) primary else parse(fallbackJson)
        return OpenfyStrings(locale, primary, fallback)
    }

    private fun ensureLoaded(context: Context): Map<String, Map<String, String>> {
        cached?.let { return it }
        synchronized(this) {
            cached?.let { return it }
            val loaded = buildMap {
                for (code in listOf(LocaleEsMx, LocaleEnUs)) {
                    val text = runCatching {
                        context.assets.open("locales/$code.json").bufferedReader().use { it.readText() }
                    }.getOrDefault("{}")
                    put(code, parse(text))
                }
            }
            cached = loaded
            return loaded
        }
    }

    /** Built-in preset names and the manual label in every language; custom equalizer presets may not take them. */
    fun equalizerReservedNames(context: Context): List<String> = app.openfy.android.playback.reservedPresetNames(ensureLoaded(context).values)

    internal fun parse(raw: String): Map<String, String> {
        val out = LinkedHashMap<String, String>()
        val root = Json.parseToJsonElement(raw) as? JsonObject ?: return out
        flatten(root, "", out)
        return out
    }

    private fun flatten(obj: JsonObject, prefix: String, out: MutableMap<String, String>) {
        for ((key, value) in obj) {
            val path = if (prefix.isEmpty()) key else "$prefix.$key"
            when (value) {
                is JsonPrimitive -> value.contentOrNull?.let { out[path] = it }
                is JsonObject -> flatten(value, path, out)
                else -> Unit
            }
        }
    }
}

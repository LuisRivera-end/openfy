package app.openfy.android.playback

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import java.text.Normalizer
import java.util.Locale
import java.util.UUID
import kotlin.math.*

/**
 * Equalizer rules shared with the PWA and the Windows app. Twin of shared/utils/equalizer.ts: the same ten RBJ
 * biquads, the same presets and the same sanitization, all in double precision and pinned by
 * tests/fixtures/audio-effects-contract.json. Change every twin and the fixture together.
 */
object Eq {
    val BANDS = doubleArrayOf(32.0, 64.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0)
    val BAND_COUNT = BANDS.size
    /** Quality factor of the eight peaking bands (band 0 is a low shelf, band 9 a high shelf). */
    const val Q = 1.41
    const val MAX_GAIN_DB = 12.0
    const val MAX_PREAMP_DB = 12.0
    const val MAX_CUSTOM_PRESETS = 12
    const val MAX_PRESET_NAME = 40
    /** Reserved preset id: bands edited by hand and not saved as a preset. */
    const val MANUAL_PRESET_ID = "manual"
    const val FLAT_PRESET_ID = "flat"
}

enum class BiquadType { LowShelf, Peaking, HighShelf }

data class BiquadCoefficients(val b0: Double, val b1: Double, val b2: Double, val a1: Double, val a2: Double) {
    companion object { val IDENTITY = BiquadCoefficients(1.0, 0.0, 0.0, 0.0, 0.0) }
}

/** Filter type of a band index: shelf at both ends, peaking in between. */
fun bandType(index: Int): BiquadType = when (index) {
    0 -> BiquadType.LowShelf
    Eq.BAND_COUNT - 1 -> BiquadType.HighShelf
    else -> BiquadType.Peaking
}

/**
 * Normalized biquad coefficients (a0 divided out). Shelves use slope S = 1, which the Web Audio specification reduces to
 * alpha = sin(w0) / 2 * sqrt(2).
 */
fun biquadCoefficients(type: BiquadType, frequency: Double, gainDb: Double, q: Double, sampleRate: Double): BiquadCoefficients {
    val out = DoubleArray(5)
    biquadInto(out, 0, type, frequency, gainDb, q, sampleRate)
    return BiquadCoefficients(out[0], out[1], out[2], out[3], out[4])
}

/** Allocation-free form of [biquadCoefficients]: writes b0, b1, b2, a1, a2 at [offset]. */
fun biquadInto(out: DoubleArray, offset: Int, type: BiquadType, frequency: Double, gainDb: Double, q: Double, sampleRate: Double) {
    val nyquist = sampleRate / 2
    val f = (if (frequency.isFinite()) frequency else 1000.0).coerceIn(1e-3, nyquist * 0.999)
    val gain = if (gainDb.isFinite()) gainDb else 0.0
    val a = 10.0.pow(gain / 40)
    val w0 = 2 * PI * f / sampleRate
    val cos = cos(w0)
    val sin = sin(w0)
    val b0: Double; val b1: Double; val b2: Double; val a0: Double; val a1: Double; val a2: Double
    if (type == BiquadType.Peaking) {
        val alpha = sin / (2 * (if (q > 0) q else Eq.Q))
        b0 = 1 + alpha * a; b1 = -2 * cos; b2 = 1 - alpha * a
        a0 = 1 + alpha / a; a1 = -2 * cos; a2 = 1 - alpha / a
    } else {
        val alpha = sin / 2 * sqrt(2.0)
        val k = 2 * sqrt(a) * alpha
        if (type == BiquadType.LowShelf) {
            b0 = a * ((a + 1) - (a - 1) * cos + k); b1 = 2 * a * ((a - 1) - (a + 1) * cos); b2 = a * ((a + 1) - (a - 1) * cos - k)
            a0 = (a + 1) + (a - 1) * cos + k; a1 = -2 * ((a - 1) + (a + 1) * cos); a2 = (a + 1) + (a - 1) * cos - k
        } else {
            b0 = a * ((a + 1) + (a - 1) * cos + k); b1 = -2 * a * ((a - 1) + (a + 1) * cos); b2 = a * ((a + 1) + (a - 1) * cos - k)
            a0 = (a + 1) - (a - 1) * cos + k; a1 = 2 * ((a - 1) - (a + 1) * cos); a2 = (a + 1) - (a - 1) * cos - k
        }
    }
    out[offset] = b0 / a0; out[offset + 1] = b1 / a0; out[offset + 2] = b2 / a0; out[offset + 3] = a1 / a0; out[offset + 4] = a2 / a0
}

/** Coefficients of band [index] for a given gain. */
fun bandCoefficients(index: Int, gainDb: Double, sampleRate: Double) =
    biquadCoefficients(bandType(index), Eq.BANDS[index], gainDb, Eq.Q, sampleRate)

/** Magnitude response in dB of one biquad at [frequency]. */
fun magnitudeDb(c: BiquadCoefficients, frequency: Double, sampleRate: Double): Double {
    val w = 2 * PI * frequency / sampleRate
    fun re(x0: Double, x1: Double, x2: Double) = x0 + x1 * cos(w) + x2 * cos(2 * w)
    fun im(x1: Double, x2: Double) = -(x1 * sin(w) + x2 * sin(2 * w))
    val nr = re(c.b0, c.b1, c.b2); val ni = im(c.b1, c.b2)
    val dr = re(1.0, c.a1, c.a2); val di = im(c.a1, c.a2)
    return 10 * log10((nr * nr + ni * ni) / (dr * dr + di * di))
}

data class EqPreset(val id: String, val name: String, val bands: List<Double>)

private fun preset(id: String, name: String, vararg bands: Int) = EqPreset(id, name, bands.map { it.toDouble() })

/** Built-in presets. Bands follow [Eq.BANDS] (32 Hz ... 16 kHz); the preamp of every preset is 0. */
val EQ_PRESETS: List<EqPreset> = listOf(
    preset("flat", "Plano", 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    preset("acoustic", "Acústico", 4, 4, 3, 1, 2, 2, 3, 3, 3, 2),
    preset("bass-booster", "Aumentar graves", 6, 5, 4, 2, 1, 0, 0, 0, 0, 0),
    preset("bass-reducer", "Reducir graves", -6, -5, -4, -2, -1, 0, 0, 0, 0, 0),
    preset("classical", "Clásica", 2, 1, 0, 0, 0, 0, -1, -2, -2, -3),
    preset("dance", "Dance", 6, 5, 3, 0, 0, -2, -1, 2, 3, 3),
    preset("deep", "Profundo", 4, 3, 2, 1, 0, -1, -2, -3, -4, -5),
    preset("electronic", "Electrónica", 5, 4, 1, 0, -2, 2, 1, 1, 4, 5),
    preset("hip-hop", "Hip-Hop", 5, 4, 1, 3, -1, -1, 1, -1, 2, 3),
    preset("jazz", "Jazz", 3, 2, 1, 2, -2, -2, 0, 1, 2, 3),
    preset("late-night", "Noche", 4, 4, 3, 3, 2, 1, 0, -1, -1, 0),
    preset("latin", "Latina", 3, 2, 0, 0, -1, -1, -1, 0, 3, 4),
    preset("loudness", "Sonoridad", 6, 4, 1, 0, -1, 0, -1, 0, 3, 5),
    preset("lounge", "Lounge", -3, -1, 1, 2, 4, 3, 1, -1, 2, 1),
    preset("piano", "Piano", 2, 1, 0, 2, 3, 1, 2, 3, 3, 2),
    preset("pop", "Pop", -1, 1, 3, 4, 3, 0, -1, -1, -1, -1),
    preset("rnb", "R&B", 3, 6, 5, 1, -2, -1, 2, 2, 3, 3),
    preset("rock", "Rock", 5, 4, 3, 1, -1, -1, 1, 3, 4, 5),
    preset("small-speakers", "Altavoces pequeños", 6, 6, 5, 3, 1, 0, -1, -1, -1, -2),
    preset("spoken-word", "Voz hablada", -3, -2, 0, 2, 4, 5, 5, 4, 2, 0),
    preset("treble-booster", "Aumentar agudos", 0, 0, 0, 0, 0, 1, 3, 4, 5, 6),
    preset("treble-reducer", "Reducir agudos", 0, 0, 0, 0, 0, -1, -3, -4, -5, -6),
    preset("vocal-booster", "Aumentar voces", -2, -3, -3, 1, 4, 5, 5, 3, 1, 0),
)

@Serializable
data class CustomPreset(val id: String, val name: String, val bands: List<Double>, val preamp: Double = 0.0)

@Serializable
data class EqualizerSettings(
    val enabled: Boolean = false,
    val presetId: String = Eq.FLAT_PRESET_ID,
    val bands: List<Double> = List(Eq.BAND_COUNT) { 0.0 },
    val preamp: Double = 0.0,
)

/** Same JSON shape as the TypeScript `AudioEffectsSettings`. */
@Serializable
data class AudioEffectsSettings(
    val equalizer: EqualizerSettings = EqualizerSettings(),
    val customPresets: List<CustomPreset> = emptyList(),
    val normalize: Boolean = false,
    val transitionMode: TransitionMode = MixConstants.DEFAULT_TRANSITION_MODE,
    val crossfadeSeconds: Double = MixConstants.DEFAULT_CROSSFADE_SECONDS,
    val smartDuration: Boolean = MixConstants.DEFAULT_SMART_DURATION,
) {
    /** True when the filters can be skipped: disabled, or every band and the preamp are 0. */
    val equalizerIsFlat: Boolean get() = !equalizer.enabled || (equalizer.preamp == 0.0 && equalizer.bands.all { it == 0.0 })

    /** Built-in presets first, then the user's own. */
    val selectedPreset: EqPreset? get() = EQ_PRESETS.firstOrNull { it.id == equalizer.presetId }
        ?: customPresets.firstOrNull { it.id == equalizer.presetId }?.let { EqPreset(it.id, it.name, it.bands) }

    fun withTransitionMode(mode: TransitionMode): AudioEffectsSettings =
        copy(transitionMode = sanitizeTransitionMode(mode))

    fun withCrossfadeSeconds(seconds: Double): AudioEffectsSettings =
        copy(crossfadeSeconds = sanitizeCrossfadeSeconds(seconds))

    fun withSmartDuration(smart: Boolean): AudioEffectsSettings =
        copy(smartDuration = sanitizeSmartDuration(smart))

    fun toJson(): String = effectsJson.encodeToString(this)

    companion object { val DEFAULT = AudioEffectsSettings() }
}

internal val effectsJson = Json { encodeDefaults = true; ignoreUnknownKeys = true }

private fun isBuiltIn(id: String) = EQ_PRESETS.any { it.id == id }

private fun JsonElement?.asNumber(): Double? {
    val primitive = this as? JsonPrimitive ?: return null
    if (primitive is JsonNull || primitive.isString) return null
    return primitive.doubleOrNull?.takeIf { it.isFinite() }
}
private fun JsonElement?.asString(): String? = (this as? JsonPrimitive)?.takeIf { it !is JsonNull && it.isString }?.content
private fun JsonElement?.isTrue(): Boolean = (this as? JsonPrimitive)?.let { it !is JsonNull && !it.isString && it.content == "true" } == true
private fun JsonElement?.asBooleanOrNull(): Boolean? = (this as? JsonPrimitive)?.let {
    if (it !is JsonNull && !it.isString) when (it.content) {
        "true" -> true
        "false" -> false
        else -> null
    } else null
}
private fun JsonElement?.asObject(): JsonObject? = this as? JsonObject

/** JavaScript's Math.round: halves round toward +infinity (exact, unlike floor(x + 0.5) near 0.49999999999999994). */
internal fun jsRound(value: Double): Double {
    val floor = floor(value)
    return if (value - floor >= 0.5) floor + 1 else floor
}

/** Gain clamped to +-12 dB and rounded to 0.1 dB; non-finite values become 0. */
fun sanitizeGain(value: Double?, limit: Double = Eq.MAX_GAIN_DB): Double {
    if (value == null || !value.isFinite()) return 0.0
    return jsRound(value.coerceIn(-limit, limit) * 10) / 10 + 0.0
}

private fun sanitizeGain(value: JsonElement?, limit: Double = Eq.MAX_GAIN_DB) = sanitizeGain(value.asNumber(), limit)

/** Ten sanitized band gains; a wrong length falls back to flat. */
fun sanitizeBands(values: List<Double>?): List<Double> =
    if (values == null || values.size != Eq.BAND_COUNT) List(Eq.BAND_COUNT) { 0.0 } else values.map { sanitizeGain(it) }

private fun sanitizeBands(value: JsonElement?): List<Double> {
    val array = value as? JsonArray
    return if (array == null || array.size != Eq.BAND_COUNT) List(Eq.BAND_COUNT) { 0.0 } else array.map { sanitizeGain(it) }
}

/** JavaScript's WhiteSpace and LineTerminator set (String.prototype.trim): not Kotlin's isWhitespace (U+001C..U+001F, U+FEFF). */
private fun isJsWhiteSpace(c: Char) = when (c) {
    '\t', '\n', '\u000B', '\u000C', '\r', ' ', '\u00A0', '\u1680', '\u2028', '\u2029', '\u202F', '\u205F', '\u3000', '\uFEFF' -> true
    else -> c in '\u2000'..'\u200A'
}

private val COMBINING_MARKS = Regex("\\p{M}")

/** Comparison key of a preset name: NFD, combining marks removed, lowercased without locale rules (twin of presetNameKey). */
fun presetNameKey(name: String): String = COMBINING_MARKS.replace(Normalizer.normalize(name, Normalizer.Form.NFD), "").lowercase(Locale.ROOT)

/**
 * Names a custom preset may not take: built-in presets and the "manual" label of every locale dictionary
 * (flattened `settings.equalizer.manual` / `settings.equalizer.presets.<id>` keys).
 */
fun reservedPresetNames(dictionaries: Collection<Map<String, String>>): List<String> {
    val names = EQ_PRESETS.map { it.name }.toMutableList()
    for (dictionary in dictionaries) {
        dictionary["settings.equalizer.manual"]?.let(names::add)
        for (preset in EQ_PRESETS) dictionary["settings.equalizer.presets.${preset.id}"]?.let(names::add)
    }
    return names
}

/** True when [name] (already sanitized) equals, by comparison key, a reserved name or another custom preset (twin of presetNameTaken). */
fun presetNameTaken(name: String, customPresets: List<CustomPreset>, reservedNames: Collection<String>, exceptId: String? = null): Boolean {
    val key = presetNameKey(name)
    return reservedNames.any { presetNameKey(it) == key } || customPresets.any { it.id != exceptId && presetNameKey(it.name) == key }
}

/** Same result as JavaScript's trim(). */
fun jsTrim(value: String): String = value.trim(::isJsWhiteSpace)

/** Trimmed, at most [Eq.MAX_PRESET_NAME] UTF-16 units without cutting a surrogate pair, trimmed again. */
fun sanitizeName(raw: String): String {
    var name = jsTrim(raw).take(Eq.MAX_PRESET_NAME)
    if (name.isNotEmpty() && name.last().isHighSurrogate()) name = name.dropLast(1)
    return jsTrim(name)
}

private fun sanitizeCustomPresets(value: JsonElement?): List<CustomPreset> {
    val array = value as? JsonArray ?: return emptyList()
    val seen = HashSet<String>()
    val result = ArrayList<CustomPreset>()
    for (item in array) {
        if (result.size >= Eq.MAX_CUSTOM_PRESETS) break
        val obj = item.asObject() ?: continue
        val rawId = obj["id"].asString() ?: continue
        val rawName = obj["name"].asString() ?: continue
        val id = jsTrim(rawId)
        val name = sanitizeName(rawName)
        if (id.isEmpty() || id.length > 64 || name.isEmpty() || id == Eq.MANUAL_PRESET_ID || isBuiltIn(id) || !seen.add(id)) continue
        result += CustomPreset(id, name, sanitizeBands(obj["bands"]), sanitizeGain(obj["preamp"], Eq.MAX_PREAMP_DB))
    }
    return result
}

/** Bands and preamp of a built-in or custom preset; null for `manual` and unknown ids. */
fun presetSettings(id: String, customPresets: List<CustomPreset> = emptyList()): Pair<List<Double>, Double>? {
    EQ_PRESETS.firstOrNull { it.id == id }?.let { return it.bands to 0.0 }
    return customPresets.firstOrNull { it.id == id }?.let { it.bands to it.preamp }
}

/** Never throws: any input becomes a valid settings object shared by every client. */
fun sanitizeAudioEffects(raw: JsonElement?): AudioEffectsSettings = try {
    val source = raw.asObject() ?: JsonObject(emptyMap())
    val eq = source["equalizer"].asObject() ?: JsonObject(emptyMap())
    val customPresets = sanitizeCustomPresets(source["customPresets"])
    val requested = eq["presetId"].asString() ?: Eq.FLAT_PRESET_ID
    val presetId = if (requested == Eq.MANUAL_PRESET_ID || isBuiltIn(requested) || customPresets.any { it.id == requested }) requested else Eq.FLAT_PRESET_ID
    AudioEffectsSettings(
        EqualizerSettings(eq["enabled"].isTrue(), presetId, sanitizeBands(eq["bands"]), sanitizeGain(eq["preamp"], Eq.MAX_PREAMP_DB)),
        customPresets,
        source["normalize"].isTrue(),
        sanitizeTransitionMode(source["transitionMode"].asString()),
        sanitizeCrossfadeSeconds(source["crossfadeSeconds"].asNumber()),
        sanitizeSmartDuration(source["smartDuration"].asBooleanOrNull()),
    )
} catch (_: Exception) { AudioEffectsSettings.DEFAULT }

/** Parses stored JSON text; null, blank or damaged text gives the defaults. */
fun sanitizeAudioEffects(text: String?): AudioEffectsSettings =
    if (text.isNullOrBlank()) AudioEffectsSettings.DEFAULT
    else sanitizeAudioEffects(runCatching { Json.parseToJsonElement(text) }.getOrNull())

/**
 * Pure edit operations behind the ViewModel API. Each returns the new settings; operations that can be refused return a
 * [Result] whose failure message is Spanish and ready to show.
 */
/** Why a preset operation was refused; the UI maps each code to `settings.equalizer.errors.*`. */
enum class EqualizerError(val key: String) {
    NameRequired("nameRequired"), Full("full"), Duplicate("duplicate"), Missing("missing");
}

/** Failure carried by the [Result] of save and rename. [message] is a Spanish fallback; localize with [error]. */
class EqualizerException(val error: EqualizerError) : IllegalArgumentException(when (error) {
    EqualizerError.NameRequired -> "Escribe un nombre."
    EqualizerError.Full -> "Puedes guardar hasta ${Eq.MAX_CUSTOM_PRESETS} preajustes."
    EqualizerError.Duplicate -> "Ya tienes un preajuste con ese nombre."
    EqualizerError.Missing -> "Ese preajuste ya no existe."
}) {
    /** Value for the `{max}` placeholder of `full`. */
    val max: Int get() = Eq.MAX_CUSTOM_PRESETS
}

object EqualizerEdits {
    fun setEnabled(s: AudioEffectsSettings, enabled: Boolean) = s.copy(equalizer = s.equalizer.copy(enabled = enabled))

    fun selectPreset(s: AudioEffectsSettings, id: String): AudioEffectsSettings {
        val (bands, preamp) = presetSettings(id, s.customPresets) ?: return s
        return s.copy(equalizer = s.equalizer.copy(enabled = true, presetId = id, bands = sanitizeBands(bands), preamp = preamp))
    }

    /** Editing a band by hand leaves any preset: the id becomes `manual` unless nothing changed. */
    fun setBand(s: AudioEffectsSettings, index: Int, db: Double): AudioEffectsSettings {
        if (index !in 0 until Eq.BAND_COUNT) return s
        val gain = sanitizeGain(db)
        val bands = s.equalizer.bands.toMutableList().also { it[index] = gain }
        return s.copy(equalizer = s.equalizer.copy(enabled = true, presetId = Eq.MANUAL_PRESET_ID, bands = bands))
    }

    fun setPreamp(s: AudioEffectsSettings, db: Double): AudioEffectsSettings {
        val gain = sanitizeGain(db, Eq.MAX_PREAMP_DB)
        return s.copy(equalizer = s.equalizer.copy(enabled = true, presetId = Eq.MANUAL_PRESET_ID, preamp = gain))
    }

    /** Back to Plano; the on/off switch (unlike select/band/preamp/save, which turn the equalizer on) and the saved presets are untouched. */
    fun reset(s: AudioEffectsSettings) = s.copy(equalizer = s.equalizer.copy(presetId = Eq.FLAT_PRESET_ID, bands = List(Eq.BAND_COUNT) { 0.0 }, preamp = 0.0))

    fun setNormalize(s: AudioEffectsSettings, on: Boolean) = s.copy(normalize = on)

    fun setTransitionMode(s: AudioEffectsSettings, mode: TransitionMode) = s.withTransitionMode(mode)

    fun setCrossfadeSeconds(s: AudioEffectsSettings, seconds: Double) = s.withCrossfadeSeconds(seconds)

    fun setSmartDuration(s: AudioEffectsSettings, smartDuration: Boolean) = s.withSmartDuration(smartDuration)

    private fun validateName(s: AudioEffectsSettings, raw: String, builtInNames: Collection<String>, ignoreId: String? = null): Result<String> {
        val name = sanitizeName(raw)
        if (name.isEmpty()) return Result.failure(EqualizerException(EqualizerError.NameRequired))
        // The stored Spanish built-in names are always reserved; the caller adds every localized built-in name and manual label.
        if (presetNameTaken(name, s.customPresets, EQ_PRESETS.map { it.name } + builtInNames, ignoreId)) {
            return Result.failure(EqualizerException(EqualizerError.Duplicate))
        }
        return Result.success(name)
    }

    /** Saves the current bands and preamp as a custom preset and selects it. */
    fun save(s: AudioEffectsSettings, rawName: String, builtInNames: Collection<String> = emptyList(),
             newId: () -> String = { "custom-" + UUID.randomUUID().toString().take(8) }): Result<AudioEffectsSettings> {
        if (s.customPresets.size >= Eq.MAX_CUSTOM_PRESETS) return Result.failure(EqualizerException(EqualizerError.Full))
        val name = validateName(s, rawName, builtInNames).getOrElse { return Result.failure(it) }
        var id = newId()
        while (s.customPresets.any { it.id == id } || isBuiltIn(id) || id == Eq.MANUAL_PRESET_ID) id = newId()
        val preset = CustomPreset(id, name, s.equalizer.bands, s.equalizer.preamp)
        return Result.success(s.copy(customPresets = s.customPresets + preset, equalizer = s.equalizer.copy(enabled = true, presetId = id)))
    }

    fun rename(s: AudioEffectsSettings, id: String, rawName: String, builtInNames: Collection<String> = emptyList()): Result<AudioEffectsSettings> {
        if (s.customPresets.none { it.id == id }) return Result.failure(EqualizerException(EqualizerError.Missing))
        val name = validateName(s, rawName, builtInNames, ignoreId = id).getOrElse { return Result.failure(it) }
        return Result.success(s.copy(customPresets = s.customPresets.map { if (it.id == id) it.copy(name = name) else it }))
    }

    /** Deleting the selected preset keeps its sound as a manual edit, so the music does not change. */
    fun delete(s: AudioEffectsSettings, id: String): AudioEffectsSettings {
        if (s.customPresets.none { it.id == id }) return s
        val equalizer = if (s.equalizer.presetId == id) s.equalizer.copy(presetId = Eq.MANUAL_PRESET_ID) else s.equalizer
        return s.copy(customPresets = s.customPresets.filterNot { it.id == id }, equalizer = equalizer)
    }
}

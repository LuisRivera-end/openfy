package app.openfy.android.ui

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Typeface
import android.net.Uri
import android.util.Log
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap

internal val FontPref = stringPreferencesKey("font")

internal const val FontOpenfy = "openfy"
internal const val UserFontPrefix = "custom:"
internal const val MaxCustomFontBytes = 20L * 1024L * 1024L
internal const val MaxCustomFonts = 10

private const val LogTag = "OpenfyBranding"

private val brandingJson = Json { ignoreUnknownKeys = true }

@Serializable
internal data class FontPresetCatalog(
    val id: String,
    val labelKey: String? = null,
    val name: String,
    val category: String = "sans",
    val web: String? = null,
    val windows: String? = null,
    val android: String? = null,
)

@Serializable
internal data class FontCatalogFile(
    val fonts: List<FontPresetCatalog> = emptyList(),
)

@Serializable
internal data class CustomFontMeta(
    val id: String,
    val family: String,
    val format: String,
    val fileName: String,
    val weight: Int? = null,
    val addedAt: Long = 0L,
)

internal enum class FontImportError {
    LimitReached,
    InvalidFile,
}

internal class FontImportException(val error: FontImportError, message: String) : Exception(message)

internal object BrandingCatalog {
    private val FallbackFonts = listOf(
        FontPresetCatalog(id = "openfy", labelKey = "settings.personalization.font.presets.openfy", name = "Openfy", category = "sans", android = "inter"),
        FontPresetCatalog(id = "system", labelKey = "settings.personalization.font.presets.system", name = "Sistema", category = "sans", android = "sans-serif"),
        FontPresetCatalog(id = "condensed", labelKey = "settings.personalization.font.presets.condensed", name = "Condensada", category = "sans", android = "sans-serif-condensed"),
        FontPresetCatalog(id = "serif", labelKey = "settings.personalization.font.presets.serif", name = "Serif clásica", category = "serif", android = "serif"),
        FontPresetCatalog(id = "mono", labelKey = "settings.personalization.font.presets.mono", name = "Monoespaciada", category = "mono", android = "monospace"),
        FontPresetCatalog(id = "typewriter", labelKey = "settings.personalization.font.presets.typewriter", name = "Máquina de escribir", category = "mono", android = "serif-monospace"),
        FontPresetCatalog(id = "casual", labelKey = "settings.personalization.font.presets.casual", name = "Informal", category = "display", android = "casual"),
        FontPresetCatalog(id = "script", labelKey = "settings.personalization.font.presets.script", name = "Manuscrita", category = "display", android = "cursive"),
        FontPresetCatalog(id = "smallcaps", labelKey = "settings.personalization.font.presets.smallcaps", name = "Versalitas", category = "display", android = "sans-serif-smallcaps"),
    )

    @Volatile private var cachedFonts: List<FontPresetCatalog>? = null

    fun cachedFontsOrNull(): List<FontPresetCatalog>? = cachedFonts

    fun warm(context: Context) {
        androidFonts(context)
    }

    fun androidFonts(context: Context? = null): List<FontPresetCatalog> {
        cachedFonts?.let { return it }
        val loaded = if (context == null) {
            FallbackFonts
        } else {
            runCatching {
                val raw = context.assets.open("branding/fonts.json").bufferedReader().use { it.readText() }
                brandingJson.decodeFromString<FontCatalogFile>(raw).fonts.filter { !it.android.isNullOrBlank() }
                    .takeIf { it.isNotEmpty() }
            }.getOrNull() ?: FallbackFonts
        }
        cachedFonts = loaded
        return loaded
    }

    fun normalizeFont(
        raw: String?,
        presets: List<FontPresetCatalog> = cachedFonts ?: FallbackFonts,
    ): String {
        if (raw.isNullOrBlank()) return FontOpenfy
        if (raw.startsWith(UserFontPrefix)) {
            val hash = raw.removePrefix(UserFontPrefix)
            if (hash.length == 16 && hash.all { it in '0'..'9' || it in 'a'..'f' }) return raw
            return FontOpenfy
        }
        return if (presets.any { it.id == raw }) raw else FontOpenfy
    }
}

/**
 * The launcher always shows the original icon. Older versions could enable a lilac alias and disable the classic
 * one, and Android keeps that state across updates, so it is undone here. `.LauncherLilac` stays in the manifest
 * (with the original icon) because those installs have no other launcher entry until this runs.
 */
internal object LauncherIcon {
    private val lock = Any()

    fun restoreIfNeeded(context: Context) = synchronized(lock) {
        val pm = context.packageManager
        val classic = ComponentName(context.packageName, "app.openfy.android.LauncherClassic")
        val lilac = ComponentName(context.packageName, "app.openfy.android.LauncherLilac")
        runCatching {
            if (pm.getComponentEnabledSetting(classic) == PackageManager.COMPONENT_ENABLED_STATE_DISABLED) {
                pm.setComponentEnabledSetting(classic, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
            }
            if (pm.getComponentEnabledSetting(lilac) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
                pm.setComponentEnabledSetting(lilac, PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
            }
        }.onFailure { Log.w(LogTag, "Failed restoring the launcher icon", it) }
        // Image imported by versions that had a logo picker.
        File(File(context.filesDir, "branding"), "custom-logo.png").delete()
    }
}

internal data class SystemFontPresetState(
    val preset: FontPresetCatalog,
    val supported: Boolean,
    val family: FontFamily,
)

internal data class CustomFontItemState(
    val meta: CustomFontMeta,
    val family: FontFamily,
)

internal object FontStore {
    val revision = MutableStateFlow(0)
    private val cache = ConcurrentHashMap<String, FontFamily>()
    private val aliasSupportCache = ConcurrentHashMap<String, Boolean>()
    @Volatile private var systemPresetsCache: List<SystemFontPresetState>? = null
    @Volatile private var customFontsCachePath: String? = null
    @Volatile private var customFontsCacheLoaded: Boolean = false
    @Volatile private var customFontsCache: List<CustomFontItemState> = emptyList()
    private val lock = Any()

    private fun rootDir(context: Context) = File(context.filesDir, "branding")
    private fun fontsDir(context: Context) = File(rootDir(context), "fonts")
    private fun metaFile(context: Context) = File(rootDir(context), "fonts.json")

    fun listCustomFonts(context: Context): List<CustomFontMeta> = synchronized(lock) {
        val file = metaFile(context)
        if (!file.isFile) return@synchronized emptyList()
        val entries = runCatching {
            brandingJson.decodeFromString<List<CustomFontMeta>>(file.readText())
        }.getOrDefault(emptyList())
        entries.filter { File(fontsDir(context), it.fileName).isFile }
    }

    private fun saveMeta(context: Context, entries: List<CustomFontMeta>) {
        val dir = rootDir(context).apply { mkdirs() }
        val tmp = File(dir, "fonts.json.tmp")
        tmp.writeText(brandingJson.encodeToString(entries))
        val target = metaFile(context)
        if (target.exists()) target.delete()
        tmp.renameTo(target)
    }

    fun isSystemAliasSupported(androidAlias: String?): Boolean {
        if (androidAlias.isNullOrBlank()) return false
        if (androidAlias == "inter" || androidAlias == "sans-serif") return true
        return aliasSupportCache.getOrPut(androidAlias) {
            runCatching {
                val base = Typeface.create("sans-serif", Typeface.NORMAL)
                val candidate = Typeface.create(androidAlias, Typeface.NORMAL)
                candidate != null && candidate != base
            }.getOrDefault(true)
        }
    }

    private fun resolveSystemPreset(preset: FontPresetCatalog): SystemFontPresetState {
        val alias = preset.android
        if (alias.isNullOrBlank() || alias == "inter") {
            cache[preset.id] = InterFontFamily
            return SystemFontPresetState(preset, supported = true, family = InterFontFamily)
        }
        if (alias == "sans-serif") {
            aliasSupportCache[alias] = true
            cache[preset.id] = FontFamily.SansSerif
            return SystemFontPresetState(preset, supported = true, family = FontFamily.SansSerif)
        }
        val cachedFamily = cache[preset.id]
        val cachedSupport = aliasSupportCache[alias]
        if (cachedFamily != null && cachedSupport != null) {
            return SystemFontPresetState(preset, supported = cachedSupport, family = cachedFamily)
        }
        val (supported, family) = runCatching {
            val base = Typeface.create("sans-serif", Typeface.NORMAL)
            val typeface = Typeface.create(alias, Typeface.NORMAL)
            val isSupported = typeface != null && typeface != base
            val resolvedFamily = when (alias) {
                "serif" -> FontFamily.Serif
                "monospace" -> FontFamily.Monospace
                "cursive" -> FontFamily.Cursive
                else -> if (typeface != null) FontFamily(typeface) else InterFontFamily
            }
            isSupported to resolvedFamily
        }.getOrElse { true to InterFontFamily }
        aliasSupportCache[alias] = supported
        cache[preset.id] = family
        return SystemFontPresetState(preset, supported = supported, family = family)
    }

    fun cachedSystemPresets(): List<SystemFontPresetState>? = systemPresetsCache

    fun loadAllSystemPresets(context: Context): List<SystemFontPresetState> {
        systemPresetsCache?.let { return it }
        val resolved = BrandingCatalog.androidFonts(context).map(::resolveSystemPreset)
        systemPresetsCache = resolved
        return resolved
    }

    fun warmSystemPresets(context: Context) {
        loadAllSystemPresets(context)
        loadCustomFontItems(context)
    }

    fun cachedCustomFontItems(context: Context): List<CustomFontItemState>? {
        val path = metaFile(context).absolutePath
        return if (customFontsCacheLoaded && customFontsCachePath == path) customFontsCache else null
    }

    fun loadCustomFontItems(context: Context): List<CustomFontItemState> {
        val path = metaFile(context).absolutePath
        if (customFontsCacheLoaded && customFontsCachePath == path) return customFontsCache
        val items = listCustomFonts(context).map { meta ->
            CustomFontItemState(meta, resolveFontFamily(context, "$UserFontPrefix${meta.id}"))
        }
        synchronized(lock) {
            customFontsCachePath = path
            customFontsCache = items
            customFontsCacheLoaded = true
        }
        return items
    }

    fun importFromUri(context: Context, uri: Uri): Result<CustomFontMeta> = runCatching {
        val bytes = readBoundedBytes(context, uri, MaxCustomFontBytes)
            ?: throw FontImportException(FontImportError.InvalidFile, "Invalid or oversized font file.")
        val info = try {
            FontNameReader.parse(bytes)
        } catch (err: IllegalArgumentException) {
            throw FontImportException(FontImportError.InvalidFile, err.message ?: "Invalid font header.")
        }
        val hash = sha256Hex16(bytes)
        val fileName = "$hash.${info.format}"

        synchronized(lock) {
            val current = listCustomFonts(context).toMutableList()
            val existing = current.firstOrNull { it.id == hash }
            if (existing == null && current.size >= MaxCustomFonts) {
                throw FontImportException(FontImportError.LimitReached, "Maximum number of imported fonts reached.")
            }

            val dir = fontsDir(context).apply { mkdirs() }
            val tmp = File(dir, "$fileName.tmp")
            tmp.writeBytes(bytes)
            val probe = runCatching { Typeface.createFromFile(tmp) }.getOrNull()
            if (probe == null || probe == Typeface.DEFAULT) {
                tmp.delete()
                throw FontImportException(FontImportError.InvalidFile, "Android failed to load this font file.")
            }

            val target = File(dir, fileName)
            if (target.exists()) target.delete()
            if (!tmp.renameTo(target)) {
                tmp.copyTo(target, overwrite = true)
                tmp.delete()
            }

            val meta = CustomFontMeta(
                id = hash,
                family = info.family,
                format = info.format,
                fileName = fileName,
                weight = info.weight,
                addedAt = System.currentTimeMillis(),
            )
            current.removeAll { it.id == hash }
            current.add(0, meta)
            saveMeta(context, current)
            cache.remove("$UserFontPrefix$hash")
            customFontsCacheLoaded = false
            revision.value += 1
            meta
        }
    }

    fun removeCustomFont(context: Context, id: String) {
        synchronized(lock) {
            val current = listCustomFonts(context).toMutableList()
            val removed = current.filter { it.id == id }
            if (removed.isEmpty()) return
            for (item in removed) {
                File(fontsDir(context), item.fileName).delete()
            }
            current.removeAll { it.id == id }
            saveMeta(context, current)
            cache.remove("$UserFontPrefix$id")
            customFontsCacheLoaded = false
            revision.value += 1
        }
    }

    fun resolveFontFamily(context: Context, fontChoice: String?): FontFamily {
        val normalized = BrandingCatalog.normalizeFont(fontChoice, BrandingCatalog.androidFonts(context))
        if (normalized == FontOpenfy) return InterFontFamily
        cache[normalized]?.let { return it }

        val resolved = if (normalized.startsWith(UserFontPrefix)) {
            val id = normalized.removePrefix(UserFontPrefix)
            val meta = listCustomFonts(context).firstOrNull { it.id == id }
            val file = meta?.let { File(fontsDir(context), it.fileName) }?.takeIf { it.isFile && it.length() > 0L }
            if (file != null) {
                runCatching {
                    // Verify native Typeface first so corrupt files fall back cleanly rather than crashing draw.
                    Typeface.createFromFile(file)
                    FontFamily(Font(file = file, weight = FontWeight.Normal))
                }.getOrNull() ?: InterFontFamily
            } else {
                InterFontFamily
            }
        } else {
            val alias = BrandingCatalog.androidFonts(context).firstOrNull { it.id == normalized }?.android
            when (alias) {
                null, "inter" -> InterFontFamily
                "sans-serif" -> FontFamily.SansSerif
                "serif" -> FontFamily.Serif
                "monospace" -> FontFamily.Monospace
                "cursive" -> FontFamily.Cursive
                else -> runCatching { FontFamily(Typeface.create(alias, Typeface.NORMAL)) }.getOrDefault(InterFontFamily)
            }
        }

        if (resolved != InterFontFamily || !normalized.startsWith(UserFontPrefix)) {
            cache[normalized] = resolved
        }
        return resolved
    }
}

private fun readBoundedBytes(context: Context, uri: Uri, maxBytes: Long): ByteArray? {
    return context.contentResolver.openInputStream(uri)?.use { input ->
        val out = ByteArrayOutputStream()
        val buf = ByteArray(16 * 1024)
        var total = 0L
        while (true) {
            val n = input.read(buf)
            if (n < 0) break
            total += n
            if (total > maxBytes) return null
            out.write(buf, 0, n)
        }
        if (total == 0L) null else out.toByteArray()
    }
}

private fun sha256Hex16(bytes: ByteArray): String {
    val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
    val sb = StringBuilder(16)
    for (i in 0 until 8) {
        sb.append("%02x".format(digest[i].toInt() and 0xFF))
    }
    return sb.toString()
}

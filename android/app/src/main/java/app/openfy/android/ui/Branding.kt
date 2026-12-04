package app.openfy.android.ui

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Typeface
import android.net.Uri
import android.util.Log
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap

internal val LogoPref = stringPreferencesKey("logo")
internal val FontPref = stringPreferencesKey("font")

internal const val LogoAuto = "auto"
internal const val LogoCustom = "custom"
internal const val LogoClassic = "classic"
internal const val FontOpenfy = "openfy"
internal const val UserFontPrefix = "custom:"
internal const val MaxCustomFontBytes = 20L * 1024L * 1024L
internal const val MaxCustomFonts = 10
internal const val MaxCustomLogoBytes = 5L * 1024L * 1024L
private const val CustomLogoPx = 512
private const val AdaptiveIconPx = 432

private const val LogTag = "OpenfyBranding"

private val brandingJson = Json { ignoreUnknownKeys = true }

@Serializable
internal data class LogoVariant(
    val id: String,
    val labelKey: String,
    val themeIds: List<String> = emptyList(),
    val bg: String,
    val accent: String,
    val lightBg: String? = null,
    val lightAccent: String? = null,
    val windowsPrefix: String = "Openfy",
    val androidDrawable: String = "ic_openfy",
    val androidAlias: String = ".LauncherClassic",
)

@Serializable
internal data class LogoCatalogFile(
    val logos: List<LogoVariant> = emptyList(),
)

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
    private val FallbackLogos = listOf(
        LogoVariant(
            id = "classic",
            labelKey = "settings.personalization.logo.classic",
            themeIds = listOf("classic"),
            bg = "#09090b",
            accent = "#1ed760",
            windowsPrefix = "Openfy",
            androidDrawable = "ic_openfy",
            androidAlias = ".LauncherClassic",
        ),
        LogoVariant(
            id = "lilac",
            labelKey = "settings.personalization.logo.lilac",
            themeIds = listOf(ThemeGlass, ThemeMaterial, ThemeClay, ThemeMinimal),
            bg = "#09090b",
            accent = "#c3b2ee",
            lightBg = "#e9e1f7",
            lightAccent = "#6e54b5",
            windowsPrefix = "Openfy-lilac",
            androidDrawable = "ic_openfy_lilac",
            androidAlias = ".LauncherLilac",
        ),
    )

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

    @Volatile private var cachedLogos: List<LogoVariant>? = null
    @Volatile private var cachedFonts: List<FontPresetCatalog>? = null

    fun cachedLogosOrNull(): List<LogoVariant>? = cachedLogos

    fun cachedFontsOrNull(): List<FontPresetCatalog>? = cachedFonts

    fun warm(context: Context) {
        logos(context)
        androidFonts(context)
    }

    fun logos(context: Context? = null): List<LogoVariant> {
        cachedLogos?.let { return it }
        val loaded = if (context == null) {
            FallbackLogos
        } else {
            runCatching {
                val raw = context.assets.open("branding/logos.json").bufferedReader().use { it.readText() }
                brandingJson.decodeFromString<LogoCatalogFile>(raw).logos.takeIf { it.isNotEmpty() }
            }.getOrNull() ?: FallbackLogos
        }
        cachedLogos = loaded
        return loaded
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

    fun normalizeLogo(raw: String?, logos: List<LogoVariant> = cachedLogos ?: FallbackLogos): String {
        if (raw == LogoAuto || raw == LogoCustom) return raw
        if (raw != null && logos.any { it.id == raw }) return raw
        return LogoAuto
    }

    fun launcherVariant(
        logo: String?,
        themeId: String,
        logos: List<LogoVariant> = cachedLogos ?: FallbackLogos,
    ): String {
        val normalizedTheme = normalizeTheme(themeId)
        val choice = normalizeLogo(logo, logos)
        if (choice == LogoCustom) return logos.firstOrNull { it.id == LogoClassic }?.id ?: logos.first().id
        if (choice == LogoAuto) {
            return logos.firstOrNull { it.themeIds.contains(normalizedTheme) || it.themeIds.contains(themeId) }?.id ?: logos.first().id
        }
        return logos.firstOrNull { it.id == choice }?.id ?: logos.first().id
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

    fun parseHexColor(hex: String, fallback: Color = Color(0xFF09090B)): Color {
        val clean = hex.trim().removePrefix("#")
        if (clean.length != 6 && clean.length != 8) return fallback
        val parsed = clean.toLongOrNull(16) ?: return fallback
        val argb = if (clean.length == 6) (0xFF000000L or parsed) else parsed
        return Color(argb.toInt())
    }

    fun logoColors(variant: LogoVariant, dark: Boolean): Pair<Color, Color> {
        val bgHex = if (!dark && !variant.lightBg.isNullOrBlank()) variant.lightBg else variant.bg
        val accentHex = if (!dark && !variant.lightAccent.isNullOrBlank()) variant.lightAccent else variant.accent
        return parseHexColor(bgHex) to parseHexColor(accentHex, Color(0xFF1ED760))
    }
}

internal object LauncherIcon {
    private val lock = Any()

    private fun isEffectivelyEnabled(state: Int, alias: String): Boolean = when (state) {
        PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
        PackageManager.COMPONENT_ENABLED_STATE_DISABLED -> false
        PackageManager.COMPONENT_ENABLED_STATE_DEFAULT -> alias == ".LauncherClassic"
        else -> false
    }

    fun applyIfNeeded(
        context: Context,
        variantId: String,
        variants: List<LogoVariant> = BrandingCatalog.logos(context),
    ) {
        val target = variants.firstOrNull { it.id == variantId } ?: variants.firstOrNull() ?: return
        synchronized(lock) {
            val pm = context.packageManager
            val pkg = context.packageName
            val targetCn = ComponentName(pkg, "app.openfy.android${target.androidAlias}")
            val targetState = runCatching { pm.getComponentEnabledSetting(targetCn) }.getOrNull() ?: return
            val targetActive = isEffectivelyEnabled(targetState, target.androidAlias)
            val othersActive = variants.any { other ->
                if (other.id == target.id) return@any false
                val otherCn = ComponentName(pkg, "app.openfy.android${other.androidAlias}")
                val otherState = runCatching { pm.getComponentEnabledSetting(otherCn) }.getOrNull() ?: return@any false
                isEffectivelyEnabled(otherState, other.androidAlias)
            }
            if (targetActive && !othersActive) return

            if (!targetActive) {
                runCatching {
                    pm.setComponentEnabledSetting(
                        targetCn,
                        PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                        PackageManager.DONT_KILL_APP,
                    )
                }.onFailure { Log.w(LogTag, "Failed enabling alias ${target.androidAlias}", it) }
            }
            for (other in variants) {
                if (other.id == target.id) continue
                val otherCn = ComponentName(pkg, "app.openfy.android${other.androidAlias}")
                val otherState = runCatching { pm.getComponentEnabledSetting(otherCn) }.getOrNull() ?: continue
                if (isEffectivelyEnabled(otherState, other.androidAlias)) {
                    runCatching {
                        pm.setComponentEnabledSetting(
                            otherCn,
                            PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                            PackageManager.DONT_KILL_APP,
                        )
                    }.onFailure { Log.w(LogTag, "Failed disabling alias ${other.androidAlias}", it) }
                }
            }
        }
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

internal object CustomLogoStore {
    val revision = MutableStateFlow(0)
    private val lock = Any()
    @Volatile private var cachedPath: String? = null
    @Volatile private var cachedLoaded: Boolean = false
    @Volatile private var cachedBitmap: Bitmap? = null

    fun file(context: Context): File = File(File(context.filesDir, "branding"), "custom-logo.png")

    fun exists(context: Context): Boolean = file(context).let { it.isFile && it.length() > 0L }

    fun cachedOrNull(context: Context): Pair<Boolean, Bitmap?>? {
        val path = file(context).absolutePath
        return if (cachedLoaded && cachedPath == path) true to cachedBitmap else null
    }

    fun loadBitmap(context: Context): Bitmap? = synchronized(lock) {
        val target = file(context)
        val path = target.absolutePath
        if (cachedLoaded && cachedPath == path) return@synchronized cachedBitmap
        val loaded = if (!target.isFile) null else runCatching { BitmapFactory.decodeFile(path) }.getOrNull()
        cachedPath = path
        cachedBitmap = loaded
        cachedLoaded = true
        loaded
    }

    fun importFromUri(context: Context, uri: Uri): Result<Bitmap> = runCatching {
        val bytes = readBoundedBytes(context, uri, MaxCustomLogoBytes)
            ?: throw IllegalArgumentException("Image missing or exceeds 5 MB.")

        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        val width = bounds.outWidth
        val height = bounds.outHeight
        if (width <= 0 || height <= 0) {
            throw IllegalArgumentException("Unsupported image format.")
        }

        var sample = 1
        while (minOf(width, height) / (sample * 2) >= CustomLogoPx * 2) {
            sample *= 2
        }
        val decoded = BitmapFactory.decodeByteArray(
            bytes,
            0,
            bytes.size,
            BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.ARGB_8888
            },
        ) ?: throw IllegalArgumentException("Could not decode image.")

        val out = Bitmap.createBitmap(CustomLogoPx, CustomLogoPx, Bitmap.Config.ARGB_8888)
        try {
            val side = minOf(decoded.width, decoded.height)
            val left = (decoded.width - side) / 2
            val top = (decoded.height - side) / 2
            val canvas = Canvas(out)
            val srcRect = android.graphics.Rect(left, top, left + side, top + side)
            val dstRect = android.graphics.Rect(0, 0, CustomLogoPx, CustomLogoPx)
            canvas.drawBitmap(decoded, srcRect, dstRect, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
        } finally {
            if (decoded !== out) decoded.recycle()
        }

        synchronized(lock) {
            val target = file(context)
            target.parentFile?.mkdirs()
            val tmp = File(target.parentFile, "custom-logo.png.tmp")
            FileOutputStream(tmp).use { stream ->
                if (!out.compress(Bitmap.CompressFormat.PNG, 100, stream)) {
                    throw IllegalStateException("Failed to encode PNG.")
                }
            }
            if (target.exists()) target.delete()
            if (!tmp.renameTo(target)) {
                tmp.copyTo(target, overwrite = true)
                tmp.delete()
            }
            cachedPath = target.absolutePath
            cachedBitmap = out
            cachedLoaded = true
            revision.value += 1
        }
        out
    }

    fun clear(context: Context) {
        synchronized(lock) {
            val target = file(context)
            if (target.exists()) target.delete()
            cachedPath = target.absolutePath
            cachedBitmap = null
            cachedLoaded = true
            revision.value += 1
        }
    }
}

internal fun pinCustomShortcut(context: Context, label: String, logoBitmap: Bitmap): Boolean {
    if (!ShortcutManagerCompat.isRequestPinShortcutSupported(context)) return false
    val adaptive = Bitmap.createBitmap(AdaptiveIconPx, AdaptiveIconPx, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(adaptive)
    canvas.drawColor(0xFF09090B.toInt())
    // Place user artwork inside Android adaptive icon 72/108 safe zone so launcher masks do not clip edges.
    val safeMargin = (AdaptiveIconPx * 0.17f).toInt()
    val dst = android.graphics.Rect(safeMargin, safeMargin, AdaptiveIconPx - safeMargin, AdaptiveIconPx - safeMargin)
    canvas.drawBitmap(logoBitmap, null, dst, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))

    val launchIntent = Intent(Intent.ACTION_MAIN).apply {
        addCategory(Intent.CATEGORY_LAUNCHER)
        component = ComponentName(context.packageName, "app.openfy.android.MainActivity")
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
    }
    val shortcut = ShortcutInfoCompat.Builder(context, "openfy-custom-${System.currentTimeMillis()}")
        .setShortLabel(label)
        .setLongLabel(label)
        .setIcon(IconCompat.createWithAdaptiveBitmap(adaptive))
        .setIntent(launchIntent)
        .build()
    return ShortcutManagerCompat.requestPinShortcut(context, shortcut, null)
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

package app.openfy.android.ui

import android.app.WallpaperManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.core.graphics.scale
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openfy.android.LegacyWallpaperFallbackFileName
import app.openfy.android.OpenfyWallpaperService
import app.openfy.android.WallpaperFps
import app.openfy.android.WallpaperScene
import app.openfy.android.WallpaperScreen
import app.openfy.android.resolveWallpaperFallbackFileName
import app.openfy.android.wallpaperFallbackFileName
import java.io.File
import java.io.FileOutputStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Ajustes → «Fondo animado de Openfy»: a preview of the wallpaper and the way into the system picker. */
@Composable
internal fun LiveWallpaperSettings(vm: OpenfyViewModel, showTitle: Boolean = false) {
    val context = LocalContext.current
    val strings = LocalStrings.current
    val typography = MaterialTheme.typography
    val colors = OpenfyTheme.colors
    val scope = rememberCoroutineScope()
    val player by vm.player.collectAsStateWithLifecycle()
    var artwork by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(player.id) {
        artwork = vm.artworkFor(player.id)
    }
    val wallpaperFps by vm.wallpaperFps.collectAsStateWithLifecycle()
    val fallbackLockSet by vm.wallpaperFallbackLockSet.collectAsStateWithLifecycle()
    val fallbackHomeSet by vm.wallpaperFallbackHomeSet.collectAsStateWithLifecycle()
    var supported by remember { mutableStateOf<Boolean?>(null) }
    LaunchedEffect(context) {
        supported = withContext(Dispatchers.IO) {
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_LIVE_WALLPAPER)
        }
    }
    var status by remember { mutableStateOf<LiveWallpaperStatus?>(null) }
    var failed by remember { mutableStateOf(false) }
    // The picker is another app; read the state off Main whenever the page comes back.
    LifecycleResumeEffect(context) {
        val job = scope.launch {
            status = readWallpaperStatus(context)
        }
        onPauseOrDispose { job.cancel() }
    }

    if (showTitle) {
        SectionTitle(strings.t("android.wallpaper.title"))
    }
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val rowModifier = when {
        isMinimal -> Modifier.fillMaxWidth()
        isClay -> Modifier.fillMaxWidth()
            .clay(RoundedCornerShape(ClaySurfaceRadius), colors, OpenfyTheme.clay, backgroundColor = colors.surface, borderColor = colors.line, elevation = 6.dp)
            .padding(16.dp)
        OpenfyTheme.isGlass -> Modifier.fillMaxWidth().openfyGlass(RoundedCornerShape(Radii.feature), GlassLevel.Surface).padding(16.dp)
        else -> Modifier
    }
    Row(rowModifier, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        WallpaperPreview(artwork)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(strings.t("android.wallpaper.description"),
                color = colors.textMuted, style = if (isMinimal) typography.bodyMedium.minimalWrapping(strings.locale) else typography.bodyMedium)
            Text(strings.t("android.wallpaper.motionNote"),
                color = colors.textMuted, style = if (isMinimal) typography.bodySmall.minimalWrapping(strings.locale) else typography.bodySmall)
            val resolvedStatus = status
            val resolvedSupported = supported
            if (resolvedStatus == null || resolvedSupported == null) {
                SettingsSkeletonBar(Modifier.fillMaxWidth(0.55f), height = 14.dp)
                SettingsSkeletonBar(Modifier.fillMaxWidth(0.85f), height = 44.dp, cornerRadius = 22.dp)
            } else {
                Text(
                    strings.t(resolvedStatus.labelKey),
                    color = if (resolvedStatus == LiveWallpaperStatus.INACTIVE) colors.textMuted else colors.accent,
                    style = typography.bodyMedium,
                )
                // The system picker only assigns the chosen screen; the other keeps its previous wallpaper.
                if (resolvedStatus == LiveWallpaperStatus.BOTH) {
                    Text(
                        strings.t("android.wallpaper.destinationNote"),
                        color = colors.textMuted,
                        style = if (isMinimal) typography.bodySmall.minimalWrapping(strings.locale) else typography.bodySmall,
                    )
                }
                if (!resolvedSupported) {
                    Text(strings.t("android.wallpaper.unsupported"), color = colors.textMuted, style = typography.bodySmall)
                } else {
                    val open = { failed = !openWallpaperPicker(context) }
                    if (resolvedStatus == LiveWallpaperStatus.INACTIVE) {
                        if (isMinimal) MinimalPrimaryButton(onClick = open) { Text(strings.t("android.wallpaper.chooseAction")) }
                        else if (isClay) ClayPrimaryButton(onClick = open) { Text(strings.t("android.wallpaper.chooseAction")) }
                        else Button(onClick = open) { Text(strings.t("android.wallpaper.chooseAction")) }
                    } else {
                        if (isMinimal) MinimalSecondaryButton(onClick = open) { Text(strings.t("android.wallpaper.changeAction")) }
                        else if (isClay) ClaySecondaryButton(onClick = open) { Text(strings.t("android.wallpaper.changeAction")) }
                        else OutlinedButton(onClick = open) { Text(strings.t("android.wallpaper.changeAction")) }
                    }
                    if (failed) Text(strings.t("android.wallpaper.openFailed"), color = colors.textMuted, style = typography.bodySmall)
                }
            }
        }
    }
    Column(
        Modifier.fillMaxWidth().padding(top = 20.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            strings.t("android.wallpaper.performanceTitle"),
            color = colors.text,
            style = typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
            modifier = Modifier.semantics { heading() },
        )
        val fpsOptions = listOf(
            WallpaperFps.SAVER to strings.t("android.wallpaper.performanceSaver"),
            WallpaperFps.NORMAL to strings.t("android.wallpaper.performanceNormal"),
            WallpaperFps.FLUID to strings.t("android.wallpaper.performanceFluid"),
        )
        FlowRow(
            Modifier.fillMaxWidth().selectableGroup(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            fpsOptions.forEach { (option, label) ->
                PillChip(label = label, selected = wallpaperFps == option) {
                    vm.setWallpaperFps(option)
                }
            }
        }
        if (wallpaperFps == WallpaperFps.FLUID) {
            val warningTint = if (OpenfyTheme.material) MaterialTheme.colorScheme.error else colors.accent
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Filled.Warning, contentDescription = null, tint = warningTint, modifier = Modifier.size(18.dp))
                Text(
                    strings.t("android.wallpaper.performanceFluidWarning"),
                    color = colors.textMuted,
                    style = if (isMinimal) typography.bodySmall.minimalWrapping(strings.locale) else typography.bodySmall,
                )
            }
        }
        Text(
            strings.t("android.wallpaper.fallbackTitle"),
            color = colors.text,
            style = typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
            modifier = Modifier.padding(top = 12.dp).semantics { heading() },
        )
        WallpaperFallbackRow(WallpaperScreen.LOCK, "android.wallpaper.fallbackLockLabel", fallbackLockSet) {
            vm.setWallpaperFallbackLockSet(it)
        }
        WallpaperFallbackRow(WallpaperScreen.HOME, "android.wallpaper.fallbackHomeLabel", fallbackHomeSet) {
            vm.setWallpaperFallbackHomeSet(it)
        }
        Text(
            strings.t("android.wallpaper.fallbackNote"),
            color = colors.textMuted,
            style = if (isMinimal) typography.bodySmall.minimalWrapping(strings.locale) else typography.bodySmall,
        )
    }
    if (isMinimal) {
        MinimalHairlineDivider(colors.line)
    }
}

/** One screen's idle image: its own picker, status and remove, like the system wallpaper pickers. */
@Composable
private fun WallpaperFallbackRow(
    screen: WallpaperScreen,
    labelKey: String,
    imageSet: Boolean,
    onImageSetChanged: (Boolean) -> Unit,
) {
    val context = LocalContext.current
    val strings = LocalStrings.current
    val typography = MaterialTheme.typography
    val colors = OpenfyTheme.colors
    val scope = rememberCoroutineScope()
    var error by remember(screen) { mutableStateOf(false) }
    // Replacing the image keeps imageSet true, so the preview reloads off this counter too.
    var previewVersion by remember(screen) { mutableStateOf(0) }
    var previewBitmap by remember(screen) { mutableStateOf<Bitmap?>(null) }
    LaunchedEffect(context, screen, imageSet, previewVersion) {
        previewBitmap = if (imageSet) {
            withContext(Dispatchers.IO) { WallpaperFallbackStore.loadThumbnail(context, screen) }
        } else {
            null
        }
    }
    val handleUri: (Uri) -> Unit = { uri ->
        error = false
        scope.launch {
            val imported = withContext(Dispatchers.IO) { WallpaperFallbackStore.importFromUri(context, uri, screen) }
            if (imported) {
                previewVersion++
                onImageSetChanged(true)
            } else {
                error = true
            }
        }
    }
    val imagePicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        uri?.let(handleUri)
    }
    val documentPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        uri?.let(handleUri)
    }
    val launchPicker: () -> Unit = {
        val launched = runCatching {
            imagePicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
        }.isSuccess
        if (!launched) documentPicker.launch(arrayOf("image/*"))
    }
    val isMinimal = OpenfyTheme.isMinimal
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        WallpaperFallbackPreview(previewBitmap)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                strings.t(labelKey),
                color = colors.text,
                style = typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold),
                modifier = Modifier.semantics { heading() },
            )
            Text(
                strings.t(if (imageSet) "android.wallpaper.fallbackSet" else "android.wallpaper.fallbackNone"),
                color = colors.textMuted,
                style = if (isMinimal) typography.bodySmall.minimalWrapping(strings.locale) else typography.bodySmall,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (isMinimal) {
                    MinimalSecondaryButton(onClick = launchPicker) {
                        Text(strings.t(if (imageSet) "android.wallpaper.fallbackChange" else "android.wallpaper.fallbackChoose"))
                    }
                } else if (isClay) {
                    ClaySecondaryButton(onClick = launchPicker) {
                        Text(strings.t(if (imageSet) "android.wallpaper.fallbackChange" else "android.wallpaper.fallbackChoose"))
                    }
                } else {
                    OutlinedButton(onClick = launchPicker) {
                        Text(strings.t(if (imageSet) "android.wallpaper.fallbackChange" else "android.wallpaper.fallbackChoose"))
                    }
                }
                if (imageSet) {
                    OutlinedButton(onClick = {
                        error = false
                        scope.launch {
                            if (withContext(Dispatchers.IO) { WallpaperFallbackStore.clear(context, screen) }) {
                                previewVersion++
                                onImageSetChanged(false)
                            } else {
                                error = true
                            }
                        }
                    }) {
                        Text(strings.t("android.wallpaper.fallbackRemove"))
                    }
                }
            }
            if (error) {
                val errorTint = if (OpenfyTheme.material) MaterialTheme.colorScheme.error else colors.accent
                Text(
                    strings.t("android.wallpaper.fallbackError"),
                    color = errorTint,
                    style = if (isMinimal) typography.bodySmall.minimalWrapping(strings.locale) else typography.bodySmall,
                )
            }
        }
    }
}

/** Phone-shaped still preview of the selected idle image, like [WallpaperPreview] but static and full-bleed. */
@Composable
private fun WallpaperFallbackPreview(bitmap: Bitmap?) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val shape = RoundedCornerShape(if (isMinimal) MinimalPanelRadius else if (isClay) ClaySurfaceRadius else 18.dp)
    val previewMod = when {
        isMinimal -> Modifier.size(FallbackPreviewWidth, FallbackPreviewHeight).clip(shape).border(1.dp, minimalControlBorderColor(OpenfyTheme.tokens), shape)
        isClay -> Modifier.size(FallbackPreviewWidth, FallbackPreviewHeight)
            .clay(shape, colors, OpenfyTheme.clay, backgroundColor = colors.surface, borderColor = colors.line, elevation = 6.dp)
        else -> Modifier.size(FallbackPreviewWidth, FallbackPreviewHeight).clip(shape)
    }
    Box(
        previewMod
            .background(if (bitmap == null) colors.surface else Color.Transparent)
            .semantics {
                contentDescription = strings.t(
                    if (bitmap != null) "android.wallpaper.fallbackPreviewAria" else "android.wallpaper.fallbackNone")
            },
    ) {
        if (bitmap != null) {
            Image(
                bitmap.asImageBitmap(),
                contentDescription = null,
                modifier = Modifier.fillMaxSize(),
                contentScale = ContentScale.Crop,
            )
        }
    }
}

private val FallbackPreviewWidth = 60.dp
private val FallbackPreviewHeight = 130.dp

internal enum class LiveWallpaperStatus(val labelKey: String) {
    INACTIVE("android.wallpaper.statusInactive"),
    LOCK("android.wallpaper.statusLock"),
    HOME("android.wallpaper.statusHome"),
    BOTH("android.wallpaper.statusBoth")
}

internal suspend fun readWallpaperStatus(context: Context): LiveWallpaperStatus =
    withContext(Dispatchers.IO) { liveWallpaperStatus(context) }

internal fun liveWallpaperStatus(context: Context): LiveWallpaperStatus {
    val manager = WallpaperManager.getInstance(context)
    val ours = ComponentName(context, OpenfyWallpaperService::class.java)
    return runCatching {
        val home = manager.wallpaperInfo?.component == ours
        val lock = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            // A lock screen without its own wallpaper shows the home one.
            manager.getWallpaperInfo(WallpaperManager.FLAG_LOCK)?.component == ours ||
                (home && manager.getWallpaperId(WallpaperManager.FLAG_LOCK) < 0)
        } else home
        when {
            home && lock -> LiveWallpaperStatus.BOTH
            lock -> LiveWallpaperStatus.LOCK
            home -> LiveWallpaperStatus.HOME
            else -> LiveWallpaperStatus.INACTIVE
        }
    }.getOrDefault(LiveWallpaperStatus.INACTIVE)
}

/** Opens the system preview with Openfy's wallpaper selected; the user confirms and picks the screens there. */
internal fun openWallpaperPicker(context: Context): Boolean {
    val component = ComponentName(context, OpenfyWallpaperService::class.java)
    val intents = listOf(
        Intent(WallpaperManager.ACTION_CHANGE_LIVE_WALLPAPER).putExtra(WallpaperManager.EXTRA_LIVE_WALLPAPER_COMPONENT, component),
        Intent(WallpaperManager.ACTION_LIVE_WALLPAPER_CHOOSER)
    )
    return intents.any { intent ->
        try {
            context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }
}

private const val AmbientPreviewDelayMs = 280L

/** Phone-shaped twin of the wallpaper's lock screen: the same light, veil and cover proportions.
 *  Always shown moving, like the wallpaper itself (its internal loop stays at ~30 FPS; the picked
 *  wallpaper rate only applies to the engine). */
@Composable
private fun WallpaperPreview(artwork: String?) {
    val strings = LocalStrings.current
    val context = LocalContext.current
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val shape = RoundedCornerShape(if (isMinimal) MinimalPanelRadius else if (isClay) ClaySurfaceRadius else 18.dp)
    var ambientReady by remember { mutableStateOf(false) }

    // Defer GPU shader compile and artwork grading until the subpage entrance transition settles.
    LaunchedEffect(artwork) {
        if (!ambientReady) {
            withFrameNanos { }
            delay(AmbientPreviewDelayMs)
        }
        if (artwork != null) {
            runCatching { readAmbientArtwork(context, artwork, offline = false) }
        }
        ambientReady = true
    }

    if (!ambientReady) {
        WallpaperPreviewSkeleton(PreviewWidth, PreviewHeight)
        return
    }

    val previewMod = when {
        isMinimal -> Modifier.size(PreviewWidth, PreviewHeight).clip(shape).border(1.dp, minimalControlBorderColor(OpenfyTheme.tokens), shape)
        isClay -> Modifier.size(PreviewWidth, PreviewHeight)
            .clay(shape, OpenfyTheme.colors, OpenfyTheme.clay, backgroundColor = OpenfyTheme.colors.surface, borderColor = OpenfyTheme.colors.line, elevation = 6.dp)
        else -> Modifier.size(PreviewWidth, PreviewHeight).clip(shape)
    }
    Box(
        previewMod.semantics { contentDescription = strings.t("android.wallpaper.previewAria") },
    ) {
        AmbientBackground(artwork, true, Modifier.fillMaxSize(), enabled = true, playerBands = false)
        // Same geometry as WallpaperScene.coverBounds, scaled from a 412 × 892 dp phone.
        val scale = PreviewWidth.value / 412f
        val bounds = WallpaperScene.coverBounds((PreviewWidth.value / scale).toInt(), (PreviewHeight.value / scale).toInt(), 1f)
        val cover = RoundedCornerShape((16 * scale).dp)
        Box(
            Modifier
                .offset((bounds.left * scale).dp, (bounds.top * scale).dp)
                .size((bounds.width() * scale).dp)
                .shadow((24 * scale).dp, cover, ambientColor = Color.Black, spotColor = Color.Black),
        ) {
            Cover(artwork, Modifier.fillMaxSize().clip(cover), sizePx = 256)
        }
    }
}

private val PreviewWidth = 108.dp
private val PreviewHeight = 234.dp

/**
 * The user's own still images shown by the wallpaper when no playback session is alive, one per
 * screen. Each is imported once from the system photo picker into private storage (the picker grant
 * does not outlive the result), downscaled to [MaxEdge] so a camera photo cannot spike the engine's
 * memory. The wallpaper engine is in this same app process, so it reads the files directly — Android
 * offers no way to read back whatever wallpaper the system had before this live wallpaper was picked.
 * The single legacy image seeds both screens until the first per-screen import or clear.
 */
internal object WallpaperFallbackStore {
    private const val MaxEdge = 2048
    /** Edge the settings preview decodes to: crisp at phone-thumbnail size without holding the full image. */
    private const val ThumbnailMaxEdge = 512
    private const val MaxImportBytes = 32L * 1024L * 1024L
    private val lock = Any()
    /** Decoded bitmaps by resolved file path, with the stamp they were decoded from. */
    private val cached = mutableMapOf<String, Pair<Long, Bitmap?>>()
    /** Downscaled decodes for the settings preview, keyed and stamped like [cached]. */
    private val thumbnails = mutableMapOf<String, Pair<Long, Bitmap?>>()

    fun directory(context: Context): File = File(context.filesDir, "wallpaper")

    fun file(context: Context, screen: WallpaperScreen): File =
        File(directory(context), wallpaperFallbackFileName(screen))

    fun legacyFile(context: Context): File = File(directory(context), LegacyWallpaperFallbackFileName)

    /** The file a screen actually shows: its own, or the legacy shared image while it still exists. */
    fun resolveFile(context: Context, screen: WallpaperScreen): File? {
        val dir = directory(context)
        val name = resolveWallpaperFallbackFileName(
            screen = screen,
            lockExists = File(dir, wallpaperFallbackFileName(WallpaperScreen.LOCK)).isFile,
            homeExists = File(dir, wallpaperFallbackFileName(WallpaperScreen.HOME)).isFile,
            legacyExists = File(dir, LegacyWallpaperFallbackFileName).isFile,
        ) ?: return null
        return File(dir, name)
    }

    fun hasImage(context: Context, screen: WallpaperScreen): Boolean = resolveFile(context, screen) != null

    /** Version key for the file a screen shows (0 when absent): cheap to poll from the engine. */
    fun stamp(context: Context, screen: WallpaperScreen): Long =
        resolveFile(context, screen)?.let { stampOf(it) } ?: 0L

    private fun stampOf(file: File): Long = file.lastModified() * 31L + file.length() + file.name.hashCode()

    fun loadBitmap(context: Context, screen: WallpaperScreen): Bitmap? = synchronized(lock) {
        val target = resolveFile(context, screen) ?: return@synchronized null
        val stamp = stampOf(target)
        val path = target.absolutePath
        cached[path]?.let { (cachedStamp, bitmap) -> if (cachedStamp == stamp) return@synchronized bitmap }
        val loaded = runCatching { decodeSampled(target.absolutePath) }.getOrNull()
        cached[path] = stamp to loaded
        loaded
    }

    /** Small decode of the image a screen shows, for the settings preview (same cache rules as [loadBitmap]). */
    fun loadThumbnail(context: Context, screen: WallpaperScreen): Bitmap? = synchronized(lock) {
        val target = resolveFile(context, screen) ?: return@synchronized null
        val stamp = stampOf(target)
        val path = target.absolutePath
        thumbnails[path]?.let { (cachedStamp, bitmap) -> if (cachedStamp == stamp) return@synchronized bitmap }
        val loaded = runCatching { decodeSampled(target.absolutePath, ThumbnailMaxEdge) }.getOrNull()
        thumbnails[path] = stamp to loaded
        loaded
    }

    fun importFromUri(context: Context, uri: Uri, screen: WallpaperScreen): Boolean = runCatching {
        val dir = directory(context)
        dir.mkdirs()
        // The other screen keeps the legacy image as its own file before the shared copy goes away.
        materializeLegacyForOtherScreen(context, screen)
        val incoming = File(dir, "fallback-import.tmp")
        val staged = File(dir, wallpaperFallbackFileName(screen) + ".tmp")
        try {
            val input = context.contentResolver.openInputStream(uri)
                ?: throw IllegalArgumentException("Image missing.")
            input.use { stream ->
                FileOutputStream(incoming).use { out ->
                    val buffer = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        val read = stream.read(buffer)
                        if (read < 0) break
                        total += read
                        if (total > MaxImportBytes) throw IllegalArgumentException("Image too large.")
                        out.write(buffer, 0, read)
                    }
                }
            }
            val decoded = decodeSampled(incoming.absolutePath)
                ?: throw IllegalArgumentException("Unsupported image format.")
            val scaled = fitToMaxEdge(decoded)
            try {
                FileOutputStream(staged).use { out ->
                    if (!scaled.compress(Bitmap.CompressFormat.JPEG, 85, out)) {
                        throw IllegalStateException("Failed to encode image.")
                    }
                }
            } finally {
                if (scaled !== decoded) scaled.recycle()
                decoded.recycle()
            }
            val target = file(context, screen)
            if (target.exists()) target.delete()
            if (!staged.renameTo(target)) {
                staged.copyTo(target, overwrite = true)
                staged.delete()
            }
        } finally {
            incoming.delete()
            staged.delete()
        }
        synchronized(lock) { cached.clear(); thumbnails.clear() }
        true
    }.isSuccess

    /** Removes one screen's image; that screen falls back to the neutral base, the other is untouched. */
    fun clear(context: Context, screen: WallpaperScreen): Boolean = runCatching {
        materializeLegacyForOtherScreen(context, screen)
        val target = file(context, screen)
        if (target.exists()) target.delete()
        synchronized(lock) { cached.clear(); thumbnails.clear() }
        resolveFile(context, screen) == null
    }.getOrDefault(false)

    /**
     * Before the first per-screen write, the legacy shared image becomes the other screen's own
     * file and the shared copy goes away, so replacing or clearing one screen never alters the other.
     */
    private fun materializeLegacyForOtherScreen(context: Context, screen: WallpaperScreen) {
        val legacy = legacyFile(context)
        if (!legacy.isFile) return
        val other = when (screen) {
            WallpaperScreen.LOCK -> WallpaperScreen.HOME
            WallpaperScreen.HOME -> WallpaperScreen.LOCK
        }
        val otherFile = file(context, other)
        if (!otherFile.isFile) legacy.copyTo(otherFile, overwrite = false)
        legacy.delete()
    }

    private fun decodeSampled(path: String, maxEdge: Int = MaxEdge): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) > maxEdge) sample *= 2
        val decoded = BitmapFactory.decodeFile(
            path,
            BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.ARGB_8888
            },
        ) ?: return null
        return fitToMaxEdge(decoded, maxEdge)
    }

    private fun fitToMaxEdge(bitmap: Bitmap, maxEdge: Int = MaxEdge): Bitmap {
        val longest = maxOf(bitmap.width, bitmap.height)
        if (longest <= maxEdge) return bitmap
        val scale = maxEdge.toFloat() / longest
        val scaled = bitmap.scale(
            (bitmap.width * scale).toInt().coerceAtLeast(1),
            (bitmap.height * scale).toInt().coerceAtLeast(1),
            true,
        )
        if (scaled !== bitmap) bitmap.recycle()
        return scaled
    }
}

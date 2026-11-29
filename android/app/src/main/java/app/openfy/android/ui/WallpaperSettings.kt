package app.openfy.android.ui

import android.app.WallpaperManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openfy.android.OpenfyWallpaperService
import app.openfy.android.WallpaperScene
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Ajustes → «Fondo animado de Openfy»: a preview of the wallpaper and the way into the system picker. */
@Composable
internal fun LiveWallpaperSettings(vm: OpenfyViewModel, effects: Boolean, showTitle: Boolean = false) {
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
        isLilacGlass(colors) -> Modifier.fillMaxWidth().openfyGlass(RoundedCornerShape(Radii.feature), colors, GlassLevel.Surface).padding(16.dp)
        else -> Modifier
    }
    Row(rowModifier, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        WallpaperPreview(artwork, player.playing, effects)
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
    if (isMinimal) {
        MinimalHairlineDivider(colors.line)
    }
}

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

/** Phone-shaped twin of the wallpaper's lock screen: the same light, veil and cover proportions. */
@Composable
private fun WallpaperPreview(artwork: String?, playing: Boolean, effects: Boolean) {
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
        isMinimal -> Modifier.size(PreviewWidth, PreviewHeight).clip(shape).border(1.dp, minimalControlBorderColor(OpenfyTheme.colors), shape)
        isClay -> Modifier.size(PreviewWidth, PreviewHeight)
            .clay(shape, OpenfyTheme.colors, OpenfyTheme.clay, backgroundColor = OpenfyTheme.colors.surface, borderColor = OpenfyTheme.colors.line, elevation = 6.dp)
        else -> Modifier.size(PreviewWidth, PreviewHeight).clip(shape)
    }
    Box(
        previewMod.semantics { contentDescription = strings.t("android.wallpaper.previewAria") },
    ) {
        AmbientBackground(artwork, playing, Modifier.fillMaxSize(), enabled = effects, playerBands = false)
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

package app.openfy.android.ui

import android.media.MediaPlayer
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.BlurredEdgeTreatment
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp as lerpColor
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import app.openfy.android.R
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import java.util.Calendar
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

private val IntroStageBg = Color(0xFF0B0A10)
private val IntroKickerInk = Color(0xFFC8C4D4)
private val IntroSubtitleInk = Color(0xFFE4E0F0)
private val IntroBodyInk = Color(0xFFECEAF2)
private val IntroCreditInk = Color(0xFFB5B0C2)
private val IntroCtaInk = Color(0xFF1B1430)
private val IntroCardBg = Color(0x16FFFFFF)
private val IntroCardBorder = Color(0x26FFFFFF)
private val IntroSkipBg = Color(0x28FFFFFF)
private val IntroSkipBorder = Color(0x3DFFFFFF)
private val IntroLogoBg = Color(0xFF14101F)
private val IntroLogoAccent = Color(0xFFC3B2EE)

private const val IntroTitleWord = "Colorful"
private const val TwoPi = (2.0 * PI).toFloat()
private const val CurtainSkewTan = 0.21255656f // tan(12 deg)

// --- 18 s schedule (strict 80 BPM grid: 0.75 s per beat), shared with Web and Windows ------------
private const val IntroCurtain = 4.05f
private const val IntroCurtainSwap = 4.45f
private const val IntroShowIn = 4.55f
private const val IntroShowStart = 5.00f
private const val IntroBeat = 0.75f
private const val IntroShowExit = 14.00f
private const val IntroFeatures = 14.68f
private val IntroFeatureSteps = floatArrayOf(15.40f, 16.20f)
private const val IntroCta = 15.55f
private const val IntroCtaBurst = 15.95f
private const val IntroCtaSheen = 16.55f
private const val IntroCredit = 16.35f
private const val IntroInteractive = 16.90f
private const val IntroEnd = 18.00f
private const val IntroColorFade = 0.30f

private val IntroMorphBeats = floatArrayOf(7.13f, 9.38f, 11.63f)

private data class IntroBlobSpec(
    val color: Color,
    val alignment: Alignment,
    val size: Dp,
    val restX: Dp,
    val restY: Dp,
    val periodSec: Float,
    val signX: Float,
    val signY: Float,
    val signRot: Float,
)

private data class IntroShowcasePalette(
    val styleId: String,
    val colorName: String,
    val bg: Color,
    val surface: Color,
    val raised: Color,
    val player: Color,
    val text: Color,
    val textStrong: Color,
    val textMuted: Color,
    val accent: Color,
    val onAccent: Color,
    val line: Color,
    val border: Color,
    val well: Color,
    val clayBoundary: Color,
    val pebble: Color,
    val navIndicator: Color,
)

private data class IntroShowcaseEvent(
    val at: Float,
    val palette: IntroShowcasePalette,
)

private fun introClamp01(v: Float): Float = v.coerceIn(0f, 1f)
private fun introProgress(t: Float, start: Float, dur: Float): Float =
    if (dur <= 0f) (if (t >= start) 1f else 0f) else introClamp01((t - start) / dur)

private fun easePower2In(p: Float): Float = p * p
private fun easePower2Out(p: Float): Float = 1f - (1f - p) * (1f - p)
private fun easePower2InOut(p: Float): Float =
    if (p < 0.5f) 2f * p * p else 1f - (-2f * p + 2f).pow(2) / 2f
private fun easePower3In(p: Float): Float = p * p * p
private fun easePower3Out(p: Float): Float = 1f - (1f - p).pow(3)
private fun easePower4Out(p: Float): Float = 1f - (1f - p).pow(4)
private fun easeExpoOut(p: Float): Float = if (p >= 1f) 1f else 1f - 2f.pow(-10f * p)
private fun easeSineInOut(p: Float): Float = (-(cos(PI * p) - 1.0) / 2.0).toFloat()
private fun easeBackOut(p: Float, s: Float): Float {
    val q = p - 1f
    return 1f + (s + 1f) * q * q * q + s * q * q
}

private fun lerpFloat(a: Float, b: Float, p: Float): Float = a + (b - a) * p
private fun introFade(at: Float, t: Float, dur: Float = IntroColorFade): Float =
    easeSineInOut(introClamp01((t - at) / dur))

private fun buildAndroidShowcaseEvents(strings: OpenfyStrings): List<IntroShowcaseEvent> {
    // 4 styles x 3 presets @ 0.75 s = exact 9.0 s window (5.00 - 14.00 s) on the 80 BPM grid.
    val styleIds = listOf(ThemeGlass, ThemeClay, ThemeMinimal, ThemeMaterial)
    val presetIds = listOf("lilac", "blue", "pink")
    val out = ArrayList<IntroShowcaseEvent>(styleIds.size * presetIds.size)

    styleIds.forEachIndexed { si, styleId ->
        val blockStart = IntroShowStart + si * presetIds.size * IntroBeat
        presetIds.forEachIndexed { pi, presetId ->
            val preset = Palette.presets.firstOrNull { it.id == presetId } ?: Palette.presets.first()
            val label = ColorStrings.presetName(preset, strings)
            val clayRef = Palette.derive(ThemeClay, ModeDark, preset.seed)
            val clayWell = parsePaletteColor(clayRef.clay?.get("well") ?: "#15101F")
            val clayBoundary = parsePaletteColor(clayRef.clay?.get("boundary") ?: "#8E82AA")
            val clayPebble = parsePaletteColor(clayRef.clay?.get("pebbleFill") ?: clayRef.tokens.getValue("accent"))

            val palette = if (styleId == ThemeMaterial) {
                val scheme = materialColorSchemeFromSeed(preset.seed, dark = true)
                IntroShowcasePalette(
                    styleId = styleId,
                    colorName = label,
                    bg = scheme.background,
                    surface = scheme.surfaceContainer,
                    raised = scheme.surfaceContainerHigh,
                    player = scheme.surfaceContainerHighest,
                    text = scheme.onSurface,
                    textStrong = scheme.onSurface,
                    textMuted = scheme.onSurfaceVariant,
                    accent = scheme.primary,
                    onAccent = scheme.onPrimary,
                    line = scheme.outlineVariant,
                    border = scheme.outlineVariant,
                    well = clayWell,
                    clayBoundary = clayBoundary,
                    pebble = scheme.primary,
                    navIndicator = scheme.secondaryContainer,
                )
            } else {
                val derived = Palette.derive(styleId, ModeDark, preset.seed)
                val tk = derived.tokens
                val borderHex = tk["glassBorder"]?.takeIf { it.startsWith('#') } ?: tk.getValue("line")
                val accent = parsePaletteColor(tk.getValue("accent"))
                val raised = parsePaletteColor(tk.getValue("raised"))
                IntroShowcasePalette(
                    styleId = styleId,
                    colorName = label,
                    bg = parsePaletteColor(tk.getValue("bg")),
                    surface = parsePaletteColor(tk.getValue("surface")),
                    raised = raised,
                    player = parsePaletteColor(tk["playerGlass"] ?: tk.getValue("surface")),
                    text = parsePaletteColor(tk.getValue("text")),
                    textStrong = parsePaletteColor(tk["textStrong"] ?: tk.getValue("text")),
                    textMuted = parsePaletteColor(tk.getValue("textMuted")),
                    accent = accent,
                    onAccent = parsePaletteColor(tk.getValue("onAccent")),
                    line = parsePaletteColor(tk.getValue("line")),
                    border = parsePaletteColor(borderHex),
                    well = clayWell,
                    clayBoundary = clayBoundary,
                    pebble = clayPebble,
                    navIndicator = lerpColor(raised, accent, 0.28f),
                )
            }
            out += IntroShowcaseEvent(at = blockStart + pi * IntroBeat, palette = palette)
        }
    }
    return out
}

private fun blendShowcase(events: List<IntroShowcaseEvent>, t: Float): IntroShowcasePalette {
    var idx = 0
    for (i in events.indices) {
        if (events[i].at <= t) idx = i
    }
    val cur = events[idx]
    if (idx == 0) return cur.palette
    val prev = events[idx - 1].palette
    val next = cur.palette
    val p = introFade(cur.at, t)
    if (p >= 0.999f) return next
    return IntroShowcasePalette(
        styleId = next.styleId,
        colorName = next.colorName,
        bg = lerpColor(prev.bg, next.bg, p),
        surface = lerpColor(prev.surface, next.surface, p),
        raised = lerpColor(prev.raised, next.raised, p),
        player = lerpColor(prev.player, next.player, p),
        text = lerpColor(prev.text, next.text, p),
        textStrong = lerpColor(prev.textStrong, next.textStrong, p),
        textMuted = lerpColor(prev.textMuted, next.textMuted, p),
        accent = lerpColor(prev.accent, next.accent, p),
        onAccent = lerpColor(prev.onAccent, next.onAccent, p),
        line = lerpColor(prev.line, next.line, p),
        border = lerpColor(prev.border, next.border, p),
        well = lerpColor(prev.well, next.well, p),
        clayBoundary = lerpColor(prev.clayBoundary, next.clayBoundary, p),
        pebble = lerpColor(prev.pebble, next.pebble, p),
        navIndicator = lerpColor(prev.navIndicator, next.navIndicator, p),
    )
}

/**
 * Full-screen animated presentation for Openfy 0.9.0 («Colorful», v3 — 18 s at 80 BPM).
 * Shows a faithful mobile Openfy Inicio preview morphing through Glass, Clay, Minimal, and Material
 * with real palette tokens, bilingual ES/EN copy, synced 80 BPM audio, and touch-revealed Skip + Mute.
 */
@Composable
internal fun ColorfulIntroOverlay(
    release: ReleaseNote,
    activeThemeId: String,
    themeColors: ThemeColors,
    isAudioPlaying: Boolean = false,
    onFinish: () -> Unit,
) {
    val context = LocalContext.current
    val strings = LocalStrings.current
    val density = LocalDensity.current
    val reducedMotion = LocalReducedMotion.current || !OpenfyTheme.motionUi
    val isEn = strings.locale.startsWith("en", ignoreCase = true)

    var finished by remember { mutableStateOf(false) }
    var controlsVisible by remember { mutableStateOf(false) }
    var controlsBump by remember { mutableIntStateOf(0) }
    var audioMuted by remember(reducedMotion, isAudioPlaying) { mutableStateOf(reducedMotion || isAudioPlaying) }

    val clockSec = remember(reducedMotion) {
        mutableFloatStateOf(if (reducedMotion) IntroInteractive else 0f)
    }

    // Optional synced 80 BPM soundtrack via MediaPlayer (released on finish/dispose).
    val mediaPlayer = remember(reducedMotion) {
        if (reducedMotion) null
        else runCatching {
            MediaPlayer.create(context, R.raw.colorful_intro)?.apply {
                isLooping = false
                setVolume(if (audioMuted) 0f else 0.85f, if (audioMuted) 0f else 0.85f)
            }
        }.getOrNull()
    }

    val stopAudio: () -> Unit = {
        runCatching {
            mediaPlayer?.let { mp ->
                if (mp.isPlaying) mp.pause()
            }
        }
    }

    val finishOnce: () -> Unit = {
        if (!finished) {
            finished = true
            stopAudio()
            onFinish()
        }
    }

    DisposableEffect(mediaPlayer) {
        if (mediaPlayer != null && !audioMuted) {
            runCatching { mediaPlayer.start() }
        }
        onDispose {
            runCatching {
                mediaPlayer?.let { mp ->
                    if (mp.isPlaying) mp.stop()
                    mp.release()
                }
            }
        }
    }

    BackHandler(enabled = true) { finishOnce() }
    SystemBarAppearance(dark = true, bg = IntroStageBg)

    val spectrum = remember { Palette.presets.map { parsePaletteColor(it.seed) } }
    val showcaseEvents = remember(strings) { buildAndroidShowcaseEvents(strings) }
    val highlightTexts = remember(release, strings, isEn) {
        if (isEn) {
            listOf(
                strings.t("colorfulIntro.highlights.one"),
                strings.t("colorfulIntro.highlights.two"),
                strings.t("colorfulIntro.highlights.three"),
            )
        } else {
            release.items.filter { it.type == "new" }.take(3).map { it.text }
        }
    }

    val hueWheel8 = remember(spectrum) {
        listOf(spectrum[9], spectrum[8], spectrum[6], spectrum[5], spectrum[3], spectrum[2], spectrum[1], spectrum[0])
    }
    val blobs = remember(spectrum) {
        listOf(
            IntroBlobSpec(spectrum[9], Alignment.TopStart, 340.dp, 72.dp, 56.dp, 4.8f, 1f, 1f, 1f),
            IntroBlobSpec(spectrum[6], Alignment.TopEnd, 300.dp, (-72).dp, 56.dp, 5.4f, -1f, 1f, -1f),
            IntroBlobSpec(spectrum[2], Alignment.BottomStart, 310.dp, 72.dp, (-56).dp, 5.9f, 1f, -1f, -1f),
            IntroBlobSpec(spectrum[0], Alignment.BottomEnd, 350.dp, (-72).dp, (-56).dp, 6.4f, -1f, -1f, 1f),
        )
    }

    LaunchedEffect(reducedMotion, finished) {
        if (reducedMotion || finished) return@LaunchedEffect
        var startNanos = -1L
        while (isActive && !finished) {
            withFrameNanos { frameNanos ->
                if (startNanos < 0L) startNanos = frameNanos
                clockSec.floatValue = (frameNanos - startNanos) / 1_000_000_000f
            }
        }
    }

    val finalStageInteractive by remember(reducedMotion) {
        derivedStateOf { reducedMotion || clockSec.floatValue >= IntroInteractive }
    }

    // Auto-hide touch-revealed controls after 3 s while main timeline runs.
    LaunchedEffect(controlsBump, finalStageInteractive) {
        if (!controlsVisible || finalStageInteractive) return@LaunchedEffect
        delay(3000)
        if (!finalStageInteractive) controlsVisible = false
    }

    val rootOrigin = remember { floatArrayOf(0f, 0f) }
    val letterCenters = remember { Array(IntroTitleWord.length) { Offset.Zero } }
    val ctaCenter = remember { floatArrayOf(0f, 0f) }
    val stripePath = remember { Path() }
    val releaseYear = remember { Calendar.getInstance().get(Calendar.YEAR) }

    BoxWithConstraints(
        modifier = Modifier
            .fillMaxSize()
            .background(IntroStageBg)
            .onGloballyPositioned { coords ->
                val pos = coords.positionInRoot()
                rootOrigin[0] = pos.x
                rootOrigin[1] = pos.y
            }
            .semantics { contentDescription = strings.t("colorfulIntro.dialogAria") }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
            ) {
                controlsVisible = true
                controlsBump++
            },
    ) {
        val stageWidthPx = with(density) { maxWidth.toPx().coerceAtLeast(320f) }
        val stageHeightPx = with(density) { maxHeight.toPx().coerceAtLeast(600f) }
        val isWide = maxWidth >= 560.dp
        val logoSize = if (isWide) 124.dp else 104.dp
        val logoSizePx = with(density) { logoSize.toPx() }
        val perspectiveCamera = 12f * density.density

        // Ambient radial blobs
        Box(modifier = Modifier.fillMaxSize().zIndex(0f)) {
            blobs.forEachIndexed { index, spec ->
                val startAt = 0.95f + index * 0.08f
                val restXPx = with(density) { spec.restX.toPx() }
                val restYPx = with(density) { spec.restY.toPx() }
                val driftXPx = stageWidthPx * 0.055f
                val driftYPx = stageHeightPx * 0.055f
                Box(
                    modifier = Modifier
                        .align(spec.alignment)
                        .size(spec.size)
                        .graphicsLayer {
                            val t = clockSec.floatValue
                            if (reducedMotion) {
                                alpha = 0.48f
                                translationX = restXPx
                                translationY = restYPx
                            } else {
                                val enter = easePower3Out(introProgress(t, startAt, 1.0f))
                                val drift = if (t >= 2.0f) sin((t - 2.0f) * TwoPi / spec.periodSec) else 0f
                                alpha = 0.52f * enter
                                translationX = restXPx * enter + spec.signX * driftXPx * drift
                                translationY = restYPx * enter + spec.signY * driftYPx * drift
                                rotationZ = spec.signRot * 7.5f * drift
                            }
                        }
                        .then(
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Modifier.blur(26.dp, BlurredEdgeTreatment.Unbounded)
                            else Modifier,
                        )
                        .drawBehind {
                            drawCircle(
                                brush = Brush.radialGradient(
                                    0f to spec.color.copy(alpha = 0.55f),
                                    0.66f to Color.Transparent,
                                ),
                            )
                        },
                )
            }
        }

        // Opening Canvas: shockwaves, ignition spark, and reusable particles (16 max)
        if (!reducedMotion) {
            Canvas(modifier = Modifier.fillMaxSize().zIndex(3f)) {
                val t = clockSec.floatValue
                val cx = size.width / 2f
                val cy = size.height / 2f
                val vmin = min(size.width, size.height)

                // Ignition spark + 12 spectrum orbiting particles (0.00 - 1.06 s)
                if (t < 1.08f) {
                    val sparkIn = easePower4Out(introProgress(t, 0f, 0.32f))
                    val sparkOut = 1f - easePower2In(introProgress(t, 0.94f, 0.12f))
                    val sparkAlpha = (sparkIn * sparkOut).coerceIn(0f, 1f)
                    if (sparkAlpha > 0.001f) {
                        val sr = 12.dp.toPx() * (0.4f + 0.6f * sparkIn)
                        drawCircle(
                            brush = Brush.radialGradient(
                                0f to Color.White.copy(alpha = sparkAlpha),
                                0.55f to Color.White.copy(alpha = 0.45f * sparkAlpha),
                                1f to Color.Transparent,
                                center = Offset(cx, cy),
                                radius = sr * 1.9f,
                            ),
                            radius = sr * 1.9f,
                            center = Offset(cx, cy),
                        )
                    }
                    val orbitR = vmin * 0.22f
                    val spin = (120.0 * PI / 180.0).toFloat() * easePower2InOut(introProgress(t, 0.38f, 0.62f))
                    val converge = easePower3In(introProgress(t, 0.58f, 0.42f))
                    val fadeOut = 1f - easePower2In(introProgress(t, 0.94f, 0.12f))
                    for (i in 0 until 12) {
                        val delay = i * 0.02f
                        if (t < delay) continue
                        val exp = easeExpoOut(introProgress(t, delay, 0.38f))
                        val r = orbitR * exp * (1f - converge)
                        val angle = (i / 12f) * TwoPi - (PI / 2.0).toFloat() + spin
                        val pr = (3f + (i % 4)).dp.toPx() * (1f - 0.6f * converge)
                        val a = (exp * 3f).coerceAtMost(1f) * fadeOut
                        if (a > 0.005f) {
                            drawCircle(
                                color = spectrum[i % spectrum.size].copy(alpha = a),
                                radius = pr,
                                center = Offset(cx + cos(angle) * r, cy + sin(angle) * r),
                            )
                        }
                    }
                }

                // Dual shockwave rings + logo halo (0.98 - 1.65 s)
                if (t in 0.98f..1.72f) {
                    val haloA = if (t < 1.20f) 0.8f * easePower2Out(introProgress(t, 0.98f, 0.22f))
                    else 0.8f * (1f - easePower2InOut(introProgress(t, 1.20f, 0.38f)))
                    if (haloA > 0.005f) {
                        val hr = logoSizePx * 1.35f
                        drawCircle(
                            brush = Brush.radialGradient(
                                0f to Color.White.copy(alpha = haloA * 0.7f),
                                0.45f to IntroLogoAccent.copy(alpha = haloA * 0.45f),
                                1f to Color.Transparent,
                                center = Offset(cx, cy),
                                radius = hr,
                            ),
                            radius = hr,
                            center = Offset(cx, cy),
                        )
                    }
                    listOf(0.98f to spectrum[9], 1.07f to spectrum[3]).forEach { (start, col) ->
                        val p = introProgress(t, start, 0.54f)
                        if (p > 0f && p < 1f) {
                            val e = easeExpoOut(p)
                            drawCircle(
                                color = col.copy(alpha = 0.9f * (1f - e)),
                                radius = (logoSizePx * 0.5f) * (0.3f + 2.8f * e),
                                center = Offset(cx, cy),
                                style = Stroke(width = 2.dp.toPx()),
                            )
                        }
                    }
                }

                // Color wave rising sparks (3.05 - 3.90 s)
                if (t in 3.05f..3.95f) {
                    for (i in 0 until IntroTitleWord.length) {
                        val start = 3.05f + i * 0.04f
                        val p = introProgress(t, start, 0.48f)
                        if (p <= 0f || p >= 1f) continue
                        val e = easePower2Out(p)
                        val origin = letterCenters[i].takeIf { it != Offset.Zero }
                            ?: Offset(cx + (i - 3.5f) * 32.dp.toPx(), cy)
                        val col = hueWheel8[i % hueWheel8.size].copy(alpha = 1f - p)
                        val r = 3.2.dp.toPx() * (1f - 0.55f * p)
                        drawCircle(col, r, Offset(origin.x - (4f + 16f * e).dp.toPx(), origin.y - (8f + 36f * e).dp.toPx()))
                        drawCircle(col, r, Offset(origin.x + (4f + 16f * e).dp.toPx(), origin.y - (8f + 36f * e).dp.toPx()))
                    }
                }

                // CTA 16-particle burst (15.95 - 16.70 s)
                if (t in IntroCtaBurst..(IntroCtaBurst + 0.72f)) {
                    val p = introProgress(t, IntroCtaBurst, 0.68f)
                    val e = easeExpoOut(p)
                    val bx = if (ctaCenter[0] > 0f) ctaCenter[0] else cx
                    val by = if (ctaCenter[1] > 0f) ctaCenter[1] else cy + 120.dp.toPx()
                    for (i in 0 until 16) {
                        val angle = (i / 16f) * TwoPi + if (i % 2 == 0) 0.08f else -0.06f
                        val dist = (56f + ((i * 23) % 58)).dp.toPx() * e
                        val r = (3f + (i % 3)).dp.toPx() * (1f - 0.5f * p)
                        drawCircle(
                            color = spectrum[i % spectrum.size].copy(alpha = 1f - p),
                            radius = r,
                            center = Offset(bx + cos(angle) * dist, by + sin(angle) * dist),
                        )
                    }
                }
            }
        }

        // Opening logo, kicker, 3D «Colorful» title, and localized «Actualización» / «Update» subtitle
        if (!reducedMotion) {
            Box(
                modifier = Modifier
                    .align(Alignment.Center)
                    .size(logoSize)
                    .zIndex(2f)
                    .graphicsLayer {
                        val t = clockSec.floatValue
                        if (t < 0.98f || t >= IntroCurtainSwap) {
                            alpha = 0f
                            return@graphicsLayer
                        }
                        val pop = introProgress(t, 0.98f, 0.52f)
                        val rise = easePower2InOut(introProgress(t, 1.55f, 0.48f))
                        alpha = easePower2Out(introProgress(t, 0.98f, 0.10f))
                        val s = easeBackOut(pop, 2.2f) * (1f - 0.6f * rise)
                        scaleX = s
                        scaleY = s
                        rotationZ = -120f * (1f - easeBackOut(pop, 2.2f))
                        translationY = -stageHeightPx * 0.28f * rise
                    }
                    .clip(RoundedCornerShape(24.dp))
                    .background(IntroLogoBg),
                contentAlignment = Alignment.Center,
            ) {
                Canvas(modifier = Modifier.fillMaxSize()) {
                    val c = Offset(size.width / 2f, size.height / 2f)
                    drawCircle(IntroLogoAccent, radius = size.minDimension * 0.30f, center = c)
                    drawCircle(IntroLogoBg, radius = size.minDimension * 0.175f, center = c, style = Stroke(size.minDimension * 0.036f))
                    drawCircle(IntroLogoBg, radius = size.minDimension * 0.058f, center = c)
                    drawLine(
                        color = IntroLogoAccent,
                        start = Offset(c.x + size.minDimension * 0.095f, c.y - size.minDimension * 0.185f),
                        end = Offset(c.x + size.minDimension * 0.095f, c.y + size.minDimension * 0.032f),
                        strokeWidth = size.minDimension * 0.064f,
                    )
                }
            }

            Text(
                text = strings.t("colorfulIntro.kicker", "version" to release.version),
                color = IntroKickerInk,
                fontSize = 14.sp,
                letterSpacing = 1.2.sp,
                modifier = Modifier
                    .align(Alignment.Center)
                    .zIndex(2f)
                    .graphicsLayer {
                        val t = clockSec.floatValue
                        if (t < 2.20f || t >= IntroCurtainSwap) { alpha = 0f; return@graphicsLayer }
                        val p = easePower3Out(introProgress(t, 2.20f, 0.38f))
                        alpha = 0.85f * p
                        translationY = (-76).dp.toPx() + 12.dp.toPx() * (1f - p)
                    },
            )

            Row(
                modifier = Modifier
                    .align(Alignment.Center)
                    .zIndex(2f)
                    .clearAndSetSemantics { contentDescription = IntroTitleWord },
                horizontalArrangement = Arrangement.Center,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                val center = (IntroTitleWord.length - 1) / 2f
                val fontSize = if (isWide) 92.sp else 58.sp
                IntroTitleWord.forEachIndexed { index, ch ->
                    val enterStart = 1.75f + abs(index - center) * 0.036f
                    val waveStart = 3.05f + index * 0.04f
                    val targetCol = hueWheel8[index % hueWheel8.size]
                    Box(
                        modifier = Modifier
                            .onGloballyPositioned { coords ->
                                val pos = coords.positionInRoot()
                                letterCenters[index] = Offset(
                                    pos.x - rootOrigin[0] + coords.size.width / 2f,
                                    pos.y - rootOrigin[1] + coords.size.height / 2f,
                                )
                            }
                            .graphicsLayer {
                                val t = clockSec.floatValue
                                if (t < enterStart || t >= IntroCurtainSwap) { alpha = 0f; return@graphicsLayer }
                                val p = introProgress(t, enterStart, 0.76f)
                                val back = easeBackOut(p, 1.6f)
                                val signY = if (index % 2 == 0) 1f else -1f
                                val bounceUp = easeSineInOut(introProgress(t, waveStart, 0.18f))
                                val bounceDn = easeSineInOut(introProgress(t, waveStart + 0.18f, 0.18f))
                                val bounce = (bounceUp - bounceDn).coerceIn(0f, 1f)
                                alpha = easePower3Out(introProgress(t, enterStart, 0.38f))
                                cameraDistance = perspectiveCamera
                                translationX = (index - center) * 14.dp.toPx() * (1f - back)
                                translationY = signY * 92.dp.toPx() * (1f - back) - 16.dp.toPx() * bounce
                                rotationX = -100f * (1f - back)
                                rotationY = (index - center) * 10f * (1f - back)
                                val sc = lerpFloat(0.6f, 1f, back) * (1f + 0.12f * bounce)
                                scaleX = sc
                                scaleY = sc
                            },
                    ) {
                        Text(
                            text = ch.toString(),
                            fontSize = fontSize,
                            fontWeight = FontWeight.ExtraBold,
                            color = Color.White,
                            modifier = Modifier.graphicsLayer {
                                val t = clockSec.floatValue
                                alpha = 1f - easePower2Out(introProgress(t, waveStart, 0.40f))
                            },
                        )
                        Text(
                            text = ch.toString(),
                            fontSize = fontSize,
                            fontWeight = FontWeight.ExtraBold,
                            color = targetCol,
                            modifier = Modifier.graphicsLayer {
                                val t = clockSec.floatValue
                                alpha = easePower2Out(introProgress(t, waveStart, 0.40f))
                            },
                        )
                    }
                }
            }

            // Subtitle directly beneath «Colorful»: «Actualización» (ES) / «Update» (EN)
            Text(
                text = strings.t("colorfulIntro.subtitle").uppercase(),
                color = IntroSubtitleInk,
                fontSize = if (isWide) 18.sp else 15.sp,
                fontWeight = FontWeight.SemiBold,
                letterSpacing = 3.2.sp,
                modifier = Modifier
                    .align(Alignment.Center)
                    .zIndex(2f)
                    .graphicsLayer {
                        val t = clockSec.floatValue
                        if (t < 2.30f || t >= IntroCurtainSwap) { alpha = 0f; return@graphicsLayer }
                        val p = easePower3Out(introProgress(t, 2.30f, 0.40f))
                        alpha = 0.88f * p
                        translationY = (if (isWide) 78.dp else 58.dp).toPx() + 10.dp.toPx() * (1f - p)
                    },
            )
        }

        // =========================================================================================
        // FAITHFUL MOBILE OPENFY SHOWCASE (Glass -> Clay -> Minimal -> Material, 3 presets x 0.75 s)
        // =========================================================================================
        if (!reducedMotion) {
            val showcaseVisible by remember {
                derivedStateOf {
                    val t = clockSec.floatValue
                    t >= IntroShowIn - 0.05f && t <= IntroShowExit + 0.55f
                }
            }
            if (showcaseVisible) {
                val pal = blendShowcase(showcaseEvents, clockSec.floatValue)
                val isClay = pal.styleId == ThemeClay
                val isMinimal = pal.styleId == ThemeMinimal
                val isMaterial = pal.styleId == ThemeMaterial

                Column(
                    modifier = Modifier
                        .align(Alignment.Center)
                        .fillMaxSize()
                        .statusBarsPadding()
                        .navigationBarsPadding()
                        .padding(horizontal = 16.dp, vertical = 14.dp)
                        .zIndex(2f)
                        .graphicsLayer {
                            val t = clockSec.floatValue
                            val enter = introProgress(t, IntroShowIn, 0.52f)
                            val exit = introProgress(t, IntroShowExit, 0.45f)
                            val enterBack = easeBackOut(enter, 1.25f)
                            var morphDip = 0f
                            for (mb in IntroMorphBeats) {
                                if (t in mb..(mb + 0.48f)) {
                                    morphDip = if (t < mb + 0.12f) easePower2In(introProgress(t, mb, 0.12f))
                                    else 1f - easeBackOut(introProgress(t, mb + 0.12f, 0.36f), 1.8f).coerceAtMost(1f)
                                }
                            }
                            alpha = (easePower3Out(introProgress(t, IntroShowIn, 0.38f)) * (1f - easePower2In(exit))).coerceIn(0f, 1f)
                            translationY = 32.dp.toPx() * (1f - enterBack) - 38.dp.toPx() * easePower2In(exit)
                            val sc = lerpFloat(0.93f, 1f, enterBack) * (1f - 0.06f * easePower2In(exit)) * (1f - 0.036f * morphDip)
                            scaleX = sc
                            scaleY = sc
                        },
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    // Top HUD bar: 4 Android styles + active color badge
                    Surface(
                        shape = RoundedCornerShape(999.dp),
                        color = Color(0xC214111C),
                        border = BorderStroke(1.dp, Color(0x26FFFFFF)),
                        modifier = Modifier.widthIn(max = 376.dp).fillMaxWidth(),
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                                listOf(ThemeGlass, ThemeClay, ThemeMinimal, ThemeMaterial).forEach { sid ->
                                    val active = sid == pal.styleId
                                    val label = strings.t("settings.personalization.themes.$sid.name")
                                    Box(
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(999.dp))
                                            .background(if (active) pal.accent else Color.Transparent)
                                            .padding(horizontal = 8.dp, vertical = 4.dp),
                                    ) {
                                        Text(
                                            text = label,
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            color = if (active) pal.onAccent else Color(0x90F4F0FB),
                                            maxLines = 1,
                                        )
                                    }
                                }
                            }
                            Row(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(999.dp))
                                    .background(Color(0x14FFFFFF))
                                    .padding(horizontal = 9.dp, vertical = 4.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Box(modifier = Modifier.size(8.dp).clip(CircleShape).background(pal.accent))
                                Text(
                                    text = pal.colorName,
                                    fontSize = 11.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = Color(0xFFF4F0FB),
                                    maxLines = 1,
                                )
                            }
                        }
                    }

                    Spacer(Modifier.height(12.dp))

                    // Sleek Mobile Phone Frame containing faithful Openfy Inicio UI
                    Box(
                        modifier = Modifier
                            .widthIn(max = 356.dp)
                            .fillMaxWidth()
                            .weight(1f, fill = false)
                            .aspectRatio(0.54f, matchHeightConstraintsFirst = true)
                            .clip(RoundedCornerShape(36.dp))
                            .background(Color(0xFF17151F))
                            .border(1.5.dp, Color(0x2AFFFFFF), RoundedCornerShape(36.dp))
                            .padding(8.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .clip(RoundedCornerShape(29.dp))
                                .background(pal.bg)
                                .drawWithContent {
                                    if (!isMinimal) {
                                        val ambientA = if (isClay) 0.08f else 0.22f
                                        drawCircle(
                                            brush = Brush.radialGradient(
                                                0f to pal.accent.copy(alpha = ambientA),
                                                1f to Color.Transparent,
                                                center = Offset(size.width * 0.5f, size.height * 0.16f),
                                                radius = size.width * 0.85f,
                                            ),
                                        )
                                    }
                                    drawContent()
                                    // Diagonal sheen on style morphs
                                    val t = clockSec.floatValue
                                    for (mb in IntroMorphBeats) {
                                        val mp = introProgress(t, mb + 0.04f, 0.44f)
                                        if (mp > 0f && mp < 1f) {
                                            val x = lerpFloat(-size.width * 0.4f, size.width * 1.4f, mp)
                                            drawRect(
                                                brush = Brush.linearGradient(
                                                    colors = listOf(Color.Transparent, Color.White.copy(alpha = 0.22f * sin(mp * PI).toFloat()), Color.Transparent),
                                                    start = Offset(x - size.width * 0.25f, 0f),
                                                    end = Offset(x + size.width * 0.25f, size.height * 0.35f),
                                                ),
                                            )
                                        }
                                    }
                                },
                        ) {
                            Column(
                                modifier = Modifier
                                    .fillMaxSize()
                                    .padding(top = 10.dp),
                            ) {
                                // Top bar: openfy. + settings icon
                                Row(
                                    modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 4.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    Row(verticalAlignment = Alignment.Bottom) {
                                        Text("openfy", fontSize = 18.sp, fontWeight = FontWeight.Black, color = pal.textStrong, letterSpacing = (-0.6).sp)
                                        Text(".", fontSize = 18.sp, fontWeight = FontWeight.Black, color = pal.accent)
                                    }
                                    Box(
                                        modifier = Modifier
                                            .size(28.dp)
                                            .clip(RoundedCornerShape(if (isMinimal) 6.dp else 999.dp))
                                            .background(if (isMinimal) Color.Transparent else pal.raised)
                                            .border(1.dp, if (isClay) pal.clayBoundary else pal.border, RoundedCornerShape(if (isMinimal) 6.dp else 999.dp)),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Icon(Icons.Filled.Settings, contentDescription = null, tint = pal.text, modifier = Modifier.size(14.dp))
                                    }
                                }

                                // Search bar
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 14.dp, vertical = 6.dp)
                                        .height(34.dp)
                                        .clip(RoundedCornerShape(if (isMinimal) 6.dp else 999.dp))
                                        .background(if (isClay) pal.well else if (isMinimal) Color.Transparent else pal.surface)
                                        .border(1.dp, if (isClay) pal.clayBoundary else pal.border, RoundedCornerShape(if (isMinimal) 6.dp else 999.dp))
                                        .padding(horizontal = 11.dp),
                                    contentAlignment = Alignment.CenterStart,
                                ) {
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                                        Icon(Icons.Filled.Search, contentDescription = null, tint = pal.textMuted, modifier = Modifier.size(14.dp))
                                        Text(strings.t("home.welcomeTitle"), fontSize = 11.sp, color = pal.textMuted, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                }

                                // Real Inicio content
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 14.dp, vertical = 4.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Text(strings.t("home.title"), fontSize = 18.sp, fontWeight = FontWeight.ExtraBold, color = pal.textStrong)

                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Text(strings.t("home.suggestionsTitle"), fontSize = 12.5.sp, fontWeight = FontWeight.Bold, color = pal.textStrong)
                                        Icon(Icons.Filled.Refresh, contentDescription = null, tint = pal.textMuted, modifier = Modifier.size(15.dp))
                                    }

                                    // Real peeking 4:5 featured HomeSongCards
                                    val cardCorner = when {
                                        isClay -> 18.dp
                                        isMinimal -> 6.dp
                                        isMaterial -> 16.dp
                                        else -> 11.dp
                                    }
                                    Row(horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                                        listOf(
                                            Triple("Ondas de Verano", "Openfy Sessions", Pair(Color(0xFF3B5998), Color(0xFF6D59A8))) to Color(0xFF1F2338),
                                            Triple("Sol de Medianoche", "Alba Norte", Pair(Color(0xFFA8523E), Color(0xFFD88F52))) to Color(0xFF361E17),
                                        ).forEachIndexed { ci, (meta, band) ->
                                            Box(
                                                modifier = Modifier
                                                    .width(if (ci == 0) 176.dp else 130.dp)
                                                    .height(198.dp)
                                                    .clip(RoundedCornerShape(cardCorner))
                                                    .background(band)
                                                    .border(1.dp, if (isMinimal) pal.line else pal.border, RoundedCornerShape(cardCorner)),
                                            ) {
                                                Box(
                                                    modifier = Modifier
                                                        .fillMaxWidth()
                                                        .height(144.dp)
                                                        .background(Brush.linearGradient(listOf(meta.third.first, meta.third.second))),
                                                ) {
                                                    if (ci == 0) {
                                                        Box(
                                                            modifier = Modifier
                                                                .align(Alignment.TopEnd)
                                                                .padding(8.dp)
                                                                .size(26.dp)
                                                                .clip(RoundedCornerShape(if (isMinimal) 6.dp else 999.dp))
                                                                .background(if (isClay) pal.pebble else pal.accent),
                                                            contentAlignment = Alignment.Center,
                                                        ) {
                                                            Icon(Icons.Filled.PlayArrow, contentDescription = null, tint = pal.onAccent, modifier = Modifier.size(15.dp))
                                                        }
                                                    }
                                                }
                                                Column(
                                                    modifier = Modifier
                                                        .align(Alignment.BottomStart)
                                                        .fillMaxWidth()
                                                        .padding(horizontal = 10.dp, vertical = 8.dp),
                                                ) {
                                                    Text(meta.first, fontSize = 11.5.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                    Text(meta.second, fontSize = 9.5.sp, color = Color(0xCCFFFFFF), maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                }
                                            }
                                        }
                                    }

                                    Text(
                                        text = strings.t("home.releasesOfYear", "year" to releaseYear),
                                        fontSize = 12.5.sp,
                                        fontWeight = FontWeight.Bold,
                                        color = pal.textStrong,
                                    )

                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        listOf(
                                            Color(0xFF3B5284) to Color(0xFF7C93C3),
                                            Color(0xFF7C3F58) to Color(0xFFD17A88),
                                            Color(0xFF2D6A4F) to Color(0xFF74C69D),
                                        ).forEach { (a, b) ->
                                            Box(
                                                modifier = Modifier
                                                    .size(width = 92.dp, height = 64.dp)
                                                    .clip(RoundedCornerShape(if (isClay) 14.dp else if (isMinimal) 6.dp else 9.dp))
                                                    .background(if (isMinimal) Color.Transparent else pal.surface)
                                                    .border(1.dp, pal.line, RoundedCornerShape(if (isClay) 14.dp else if (isMinimal) 6.dp else 9.dp))
                                                    .padding(5.dp),
                                            ) {
                                                Box(
                                                    modifier = Modifier
                                                        .fillMaxSize()
                                                        .clip(RoundedCornerShape(if (isMinimal) 4.dp else 7.dp))
                                                        .background(Brush.linearGradient(listOf(a, b))),
                                                )
                                            }
                                        }
                                    }
                                }
                            }

                            // Bottom Mini-Player + MobileTabBar (morphs by style!)
                            val dockPad = if (isMinimal || isMaterial) 0.dp else 10.dp
                            Column(
                                modifier = Modifier
                                    .align(Alignment.BottomCenter)
                                    .fillMaxWidth()
                                    .padding(start = dockPad, end = dockPad, bottom = dockPad),
                                verticalArrangement = Arrangement.spacedBy(if (isMinimal || isMaterial) 0.dp else 6.dp),
                            ) {
                                // Mini-player
                                val miniCorner = if (isMinimal || isMaterial) 0.dp else 16.dp
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .height(46.dp)
                                        .clip(RoundedCornerShape(miniCorner))
                                        .background(if (isClay || isMinimal) pal.surface else pal.player)
                                        .border(1.dp, if (isMinimal) pal.line else pal.border, RoundedCornerShape(miniCorner)),
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxSize().padding(horizontal = 10.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Box(
                                            modifier = Modifier
                                                .size(30.dp)
                                                .clip(RoundedCornerShape(if (isMinimal) 4.dp else 7.dp))
                                                .background(Brush.linearGradient(listOf(Color(0xFF3B5998), Color(0xFF6D59A8)))),
                                        )
                                        Column(modifier = Modifier.weight(1f)) {
                                            Text("Ondas de Verano", fontSize = 11.sp, fontWeight = FontWeight.Bold, color = pal.textStrong, maxLines = 1)
                                            Text("Openfy Sessions", fontSize = 9.5.sp, color = pal.textMuted, maxLines = 1)
                                        }
                                        Box(
                                            modifier = Modifier
                                                .size(28.dp)
                                                .clip(RoundedCornerShape(if (isMinimal) 6.dp else 999.dp))
                                                .background(if (isClay) pal.pebble else pal.accent),
                                            contentAlignment = Alignment.Center,
                                        ) {
                                            Icon(Icons.Filled.Pause, contentDescription = null, tint = pal.onAccent, modifier = Modifier.size(15.dp))
                                        }
                                        Icon(Icons.Filled.SkipNext, contentDescription = null, tint = pal.text, modifier = Modifier.size(16.dp))
                                    }
                                    val prog = (0.28f + (clockSec.floatValue - 4.6f).coerceAtLeast(0f) * 0.042f).coerceIn(0.28f, 0.88f)
                                    Box(
                                        modifier = Modifier
                                            .align(Alignment.BottomStart)
                                            .fillMaxWidth(prog)
                                            .height(2.dp)
                                            .background(pal.accent),
                                    )
                                }

                                // 4-tab bottom navigation bar
                                val navCorner = if (isMinimal || isMaterial) 0.dp else 999.dp
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .height(52.dp)
                                        .clip(RoundedCornerShape(navCorner))
                                        .background(if (isMinimal) pal.bg else if (isClay) pal.surface else pal.player)
                                        .border(1.dp, if (isMinimal) pal.line else pal.border, RoundedCornerShape(navCorner))
                                        .padding(horizontal = 4.dp, vertical = 4.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    listOf(
                                        Icons.Filled.Home to strings.t("nav.home"),
                                        Icons.Filled.Search to strings.t("nav.search"),
                                        Icons.Filled.LibraryMusic to strings.t("nav.library"),
                                        Icons.Filled.Download to strings.t("nav.downloads"),
                                    ).forEachIndexed { ti, (icon, label) ->
                                        val active = ti == 0
                                        Box(
                                            modifier = Modifier
                                                .weight(1f)
                                                .fillMaxHeight()
                                                .clip(RoundedCornerShape(if (isMinimal) 0.dp else 999.dp))
                                                .background(
                                                    when {
                                                        !active || isMinimal -> Color.Transparent
                                                        isClay -> pal.well
                                                        else -> pal.navIndicator
                                                    },
                                                )
                                                .then(
                                                    if (active && isClay) Modifier.border(1.dp, pal.clayBoundary, RoundedCornerShape(999.dp))
                                                    else Modifier,
                                                ),
                                            contentAlignment = Alignment.Center,
                                        ) {
                                            if (active && isMinimal) {
                                                Box(
                                                    modifier = Modifier
                                                        .align(Alignment.TopCenter)
                                                        .fillMaxWidth(0.55f)
                                                        .height(2.dp)
                                                        .background(pal.accent),
                                                )
                                            }
                                            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                                Icon(
                                                    icon,
                                                    contentDescription = null,
                                                    tint = if (active) (if (isMinimal || isClay) pal.accent else pal.textStrong) else pal.textMuted,
                                                    modifier = Modifier.size(15.dp),
                                                )
                                                Text(
                                                    text = label,
                                                    fontSize = 8.5.sp,
                                                    fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
                                                    color = if (active) (if (isMinimal || isClay) pal.accent else pal.textStrong) else pal.textMuted,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Final Stage: Novedades + CTA + Credit (14.68 - 18.00 s)
        Column(
            modifier = Modifier
                .align(Alignment.Center)
                .widthIn(max = 540.dp)
                .fillMaxWidth()
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = 20.dp, vertical = 68.dp)
                .verticalScroll(rememberScrollState())
                .zIndex(2f),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            highlightTexts.forEachIndexed { index, text ->
                val baseColor = spectrum[(index * 4 + 1) % spectrum.size]
                val altColor = spectrum[(index * 4 + 3) % spectrum.size]
                val cardStart = IntroFeatures + index * 0.12f
                val cardColor = if (reducedMotion) baseColor else run {
                    val t = clockSec.floatValue
                    when {
                        t < IntroFeatureSteps[0] -> baseColor
                        t < IntroFeatureSteps[1] -> lerpColor(baseColor, altColor, introFade(IntroFeatureSteps[0], t, 0.35f))
                        else -> lerpColor(altColor, baseColor, introFade(IntroFeatureSteps[1], t, 0.35f))
                    }
                }
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .graphicsLayer {
                            if (reducedMotion) {
                                alpha = 1f
                                translationX = 0f
                            } else {
                                val p = easePower3Out(introProgress(clockSec.floatValue, cardStart, 0.42f))
                                alpha = p
                                translationX = (-36).dp.toPx() * (1f - p)
                            }
                        }
                        .clip(RoundedCornerShape(18.dp))
                        .background(IntroCardBg)
                        .border(1.dp, IntroCardBorder, RoundedCornerShape(18.dp)),
                ) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.CenterStart)
                            .width(2.5.dp)
                            .fillMaxHeight()
                            .background(cardColor),
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalAlignment = Alignment.Top,
                    ) {
                        Box(
                            modifier = Modifier
                                .padding(top = 4.dp)
                                .size(14.dp)
                                .graphicsLayer {
                                    if (!reducedMotion) {
                                        val s = easeBackOut(introProgress(clockSec.floatValue, cardStart + 0.10f, 0.42f), 3f)
                                        scaleX = s
                                        scaleY = s
                                    }
                                }
                                .clip(RoundedCornerShape(4.dp))
                                .background(cardColor),
                        )
                        Text(
                            text = text,
                            color = IntroBodyInk,
                            fontSize = 14.sp,
                            lineHeight = 20.sp,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }

            Spacer(Modifier.height(4.dp))

            Box(
                modifier = Modifier
                    .onGloballyPositioned { coords ->
                        val pos = coords.positionInRoot()
                        ctaCenter[0] = pos.x - rootOrigin[0] + coords.size.width / 2f
                        ctaCenter[1] = pos.y - rootOrigin[1] + coords.size.height / 2f
                    }
                    .graphicsLayer {
                        if (reducedMotion) {
                            alpha = 1f
                        } else {
                            val p = introProgress(clockSec.floatValue, IntroCta, 0.44f)
                            val back = easeBackOut(p, 2f)
                            alpha = easePower3Out(introProgress(clockSec.floatValue, IntroCta, 0.30f))
                            translationY = 18.dp.toPx() * (1f - back)
                            val sc = lerpFloat(0.9f, 1f, back)
                            scaleX = sc
                            scaleY = sc
                        }
                    },
            ) {
                Button(
                    onClick = { if (finalStageInteractive) finishOnce() },
                    enabled = finalStageInteractive,
                    shape = RoundedCornerShape(999.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = spectrum[0],
                        contentColor = IntroCtaInk,
                        disabledContainerColor = spectrum[0],
                        disabledContentColor = IntroCtaInk,
                    ),
                    contentPadding = PaddingValues(horizontal = 30.dp, vertical = 12.dp),
                    modifier = Modifier
                        .defaultMinSize(minWidth = 44.dp, minHeight = 44.dp)
                        .drawWithContent {
                            drawContent()
                            if (!reducedMotion) {
                                val t = clockSec.floatValue
                                if (t >= IntroCtaSheen) {
                                    val cycle = (t - IntroCtaSheen) % 2.4f
                                    if (cycle < 0.68f) {
                                        val p = easePower2InOut(cycle / 0.68f)
                                        val sx = lerpFloat(-size.width * 0.5f, size.width * 1.5f, p)
                                        drawRoundRect(
                                            brush = Brush.linearGradient(
                                                colors = listOf(Color.Transparent, Color.White.copy(alpha = 0.55f), Color.Transparent),
                                                start = Offset(sx - size.width * 0.22f, 0f),
                                                end = Offset(sx + size.width * 0.22f, size.height),
                                            ),
                                            cornerRadius = CornerRadius(size.height / 2f),
                                        )
                                    }
                                }
                            }
                        },
                ) {
                    Text(
                        text = strings.t("colorfulIntro.explore"),
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }

            Text(
                text = strings.t("colorfulIntro.credit"),
                color = IntroCreditInk,
                fontSize = 12.sp,
                textAlign = TextAlign.Center,
                modifier = Modifier.graphicsLayer {
                    if (reducedMotion) {
                        alpha = 1f
                    } else {
                        val p = easePower3Out(introProgress(clockSec.floatValue, IntroCredit, 0.40f))
                        alpha = p
                        translationY = 8.dp.toPx() * (1f - p)
                    }
                },
            )
        }

        // 8-stripe diagonal curtain (4.05 - 4.85 s)
        if (!reducedMotion) {
            Canvas(modifier = Modifier.fillMaxSize().zIndex(4f)) {
                val t = clockSec.floatValue
                if (t < IntroCurtain || t > IntroCurtainSwap + 0.52f) return@Canvas
                val stripeCount = hueWheel8.size
                val skewPad = size.height * CurtainSkewTan
                val totalW = size.width + skewPad * 2f
                val stripeW = totalW / stripeCount
                val center = (stripeCount - 1) / 2f
                for (i in 0 until stripeCount) {
                    val stagger = abs(i - center) * 0.032f
                    val sy = if (t < IntroCurtainSwap) {
                        easePower3In(introProgress(t, IntroCurtain + stagger, 0.32f))
                    } else {
                        1f - easePower3Out(introProgress(t, IntroCurtainSwap + stagger, 0.34f))
                    }
                    if (sy <= 0.002f) continue
                    val topY = if (t < IntroCurtainSwap) size.height * (1f - sy) else 0f
                    val botY = if (t < IntroCurtainSwap) size.height else size.height * sy
                    val x0 = -skewPad + i * stripeW - 1f
                    val x1 = x0 + stripeW + 2f
                    val topShift = (size.height - topY) * CurtainSkewTan
                    val botShift = (size.height - botY) * CurtainSkewTan
                    stripePath.reset()
                    stripePath.moveTo(x0 + topShift, topY)
                    stripePath.lineTo(x1 + topShift, topY)
                    stripePath.lineTo(x1 + botShift, botY)
                    stripePath.lineTo(x0 + botShift, botY)
                    stripePath.close()
                    drawPath(stripePath, color = hueWheel8[i])
                }
            }
        }

        // Touch-revealed top-right controls (Mute + Skip): hidden until user taps the screen!
        AnimatedVisibility(
            visible = controlsVisible,
            enter = fadeIn(),
            exit = fadeOut(),
            modifier = Modifier
                .align(Alignment.TopEnd)
                .statusBarsPadding()
                .padding(top = 12.dp, end = 16.dp)
                .zIndex(10f),
        ) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (!reducedMotion && mediaPlayer != null) {
                    Surface(
                        onClick = {
                            audioMuted = !audioMuted
                            controlsBump++
                            runCatching {
                                if (audioMuted) {
                                    mediaPlayer.setVolume(0f, 0f)
                                    if (mediaPlayer.isPlaying) mediaPlayer.pause()
                                } else {
                                    val ms = (clockSec.floatValue * 1000f).toInt().coerceIn(0, 17500)
                                    mediaPlayer.seekTo(ms)
                                    mediaPlayer.setVolume(0.85f, 0.85f)
                                    mediaPlayer.start()
                                }
                            }
                        },
                        shape = CircleShape,
                        color = IntroSkipBg,
                        border = BorderStroke(1.dp, IntroSkipBorder),
                        modifier = Modifier
                            .size(44.dp)
                            .semantics {
                                contentDescription = strings.t(if (audioMuted) "colorfulIntro.unmute" else "colorfulIntro.mute")
                            },
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            Icon(
                                imageVector = if (audioMuted) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp,
                                contentDescription = null,
                                tint = Color.White,
                                modifier = Modifier.size(18.dp),
                            )
                        }
                    }
                }
                Surface(
                    onClick = finishOnce,
                    shape = RoundedCornerShape(999.dp),
                    color = IntroSkipBg,
                    border = BorderStroke(1.dp, IntroSkipBorder),
                    modifier = Modifier.defaultMinSize(minWidth = 44.dp, minHeight = 44.dp),
                ) {
                    Box(
                        modifier = Modifier.padding(horizontal = 18.dp, vertical = 10.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = strings.t("colorfulIntro.skip"),
                            color = Color.White,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.Medium,
                        )
                    }
                }
            }
        }
    }
}

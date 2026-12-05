package app.openfy.android.ui

import android.os.Build
import androidx.activity.compose.BackHandler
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
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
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
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.ColorLens
import androidx.compose.material.icons.filled.Palette
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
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
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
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
import kotlinx.coroutines.isActive
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

private val IntroStageBg = Color(0xFF0B0A10)
private val IntroKickerInk = Color(0xFFC8C4D4)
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
private const val IntroCreditLine = "Colorful nació de una idea de mile.rodrizz"

private const val TwoPi = (2.0 * PI).toFloat()
private const val CurtainSkewTan = 0.21255656f // tan(12 deg)
private const val SheenCos20 = 0.9396926f // cos(20 deg)
private const val SheenSin20 = 0.34202015f // sin(20 deg)
private const val FinalInteractiveSec = 29.5f

// --- 30 s schedule (seconds), the same on web and Windows ----------------------------------------
private val IntroLetterSteps = floatArrayOf(6.0f, 7.0f, 8.0f)
private const val IntroCurtain = 8.60f
private const val IntroCurtainSwap = IntroCurtain + 0.55f
private const val IntroCardsIn = 9.50f
private const val IntroShowStart = 10.50f
private const val IntroShowSeconds = 12 // one preset per second across every style
private val IntroChorusSteps = floatArrayOf(22.5f, 23.5f)
private const val IntroSettle = 24.50f
private const val IntroHighlight = 24.60f
private const val IntroCardsExit = 25.40f
private const val IntroFeatures = 25.90f
private val IntroFeatureSteps = floatArrayOf(26.9f, 27.9f, 28.9f)
private const val IntroCta = 27.20f
private const val IntroCtaBurst = 27.75f
private const val IntroCtaSheen = 28.30f
private const val IntroCredit = 28.80f
private const val IntroColorFade = 0.4f

// --- Pure GSAP-equivalent easing functions (zero allocations per frame) -------------------------

private fun progress(t: Float, start: Float, end: Float): Float {
    if (end <= start) return if (t >= start) 1f else 0f
    return ((t - start) / (end - start)).coerceIn(0f, 1f)
}

private fun lerpF(start: Float, end: Float, fraction: Float): Float =
    start + (end - start) * fraction

private fun easePower2In(p: Float): Float = p * p

private fun easePower2Out(p: Float): Float = 1f - (1f - p) * (1f - p)

private fun easePower2InOut(p: Float): Float =
    if (p < 0.5f) {
        2f * p * p
    } else {
        val inv = -2f * p + 2f
        1f - (inv * inv) / 2f
    }

private fun easePower3In(p: Float): Float = p * p * p

private fun easePower3Out(p: Float): Float {
    val inv = 1f - p
    return 1f - inv * inv * inv
}

private fun easePower4Out(p: Float): Float {
    val inv = 1f - p
    return 1f - inv * inv * inv * inv
}

private fun easeExpoOut(p: Float): Float = when {
    p <= 0f -> 0f
    p >= 1f -> 1f
    else -> 1f - 2f.pow(-10f * p)
}

private fun easeSineInOut(p: Float): Float =
    -(cos(PI.toFloat() * p) - 1f) / 2f

private fun easeBackOut(p: Float, overshoot: Float): Float {
    val t = p - 1f
    return t * t * ((overshoot + 1f) * t + overshoot) + 1f
}

private data class IntroColorEvent<T>(val at: Float, val value: T)

private fun introFade(at: Float, t: Float): Float = easeSineInOut(progress(t, at, at + IntroColorFade))

/** Index of the last event that has started, or -1. */
private fun <T> List<IntroColorEvent<T>>.currentIndex(t: Float): Int {
    var current = -1
    for (i in indices) if (this[i].at <= t) current = i
    return current
}

/** A colour that changes at fixed times, cross-fading from the previous value. */
private fun introColorAt(events: List<IntroColorEvent<Color>>, base: Color, t: Float): Color {
    val current = events.currentIndex(t)
    if (current < 0) return base
    val from = if (current > 0) events[current - 1].value else base
    return lerpColor(from, events[current].value, introFade(events[current].at, t))
}

private fun introCardColorsAt(events: List<IntroColorEvent<IntroCardColors>>, base: IntroCardColors, t: Float): IntroCardColors {
    val current = events.currentIndex(t)
    if (current < 0) return base
    val to = events[current].value
    val from = if (current > 0) events[current - 1].value else base
    val p = introFade(events[current].at, t)
    return IntroCardColors(
        accent = lerpColor(from.accent, to.accent, p),
        bg = lerpColor(from.bg, to.bg, p),
        text = lerpColor(from.text, to.text, p),
        border = lerpColor(from.border, to.border, p),
        label = to.label,
    )
}

/** Spotlight presets, chorus and return to the user's colour of every style card. */
private fun introCardEvents(cards: List<IntroStyleCardData>): List<List<IntroColorEvent<IntroCardColors>>> {
    val slot = IntroShowSeconds.toFloat() / cards.size.coerceAtLeast(1)
    return cards.mapIndexed { index, card ->
        val events = ArrayList<IntroColorEvent<IntroCardColors>>()
        for (k in 0 until IntroShowSeconds) {
            if ((k / slot).toInt() == index) events += IntroColorEvent(IntroShowStart + k, card.presets[k % card.presets.size])
        }
        if (index < cards.size - 1) events += IntroColorEvent(IntroShowStart + (index + 1) * slot, card.base)
        IntroChorusSteps.forEachIndexed { step, at ->
            events += IntroColorEvent(at, card.presets[(2 + step * 5 + index * 3) % card.presets.size])
        }
        events += IntroColorEvent(IntroSettle, card.base)
        events.sortedBy { it.at }
    }
}

private data class IntroBlobSpec(
    val color: Color,
    val alignment: Alignment,
    val size: Dp,
    val driftX: Dp,
    val driftY: Dp,
    val loopPeriodSec: Float,
    val loopSignX: Float,
    val loopSignY: Float,
    val loopSignRot: Float,
)

private data class IntroLetterScatter(
    val initXdp: Float,
    val initYdp: Float,
    val initRotateY: Float,
    val centerRank: Int,
)

private data class IntroCardColors(
    val accent: Color,
    val bg: Color,
    val text: Color,
    val border: Color,
    val label: String,
)

private data class IntroStyleCardData(
    val id: String,
    val name: String,
    val base: IntroCardColors,
    val presets: List<IntroCardColors>,
)

private val LetterScatterSpecs = listOf(
    IntroLetterScatter(initXdp = -58f, initYdp = -112f, initRotateY = -40f, centerRank = 3),
    IntroLetterScatter(initXdp = -42f, initYdp = 116f, initRotateY = 34f, centerRank = 2),
    IntroLetterScatter(initXdp = -28f, initYdp = -96f, initRotateY = -30f, centerRank = 1),
    IntroLetterScatter(initXdp = -16f, initYdp = 120f, initRotateY = 24f, centerRank = 0),
    IntroLetterScatter(initXdp = 16f, initYdp = -118f, initRotateY = -24f, centerRank = 0),
    IntroLetterScatter(initXdp = 28f, initYdp = 102f, initRotateY = 30f, centerRank = 1),
    IntroLetterScatter(initXdp = 42f, initYdp = -108f, initRotateY = -34f, centerRank = 2),
    IntroLetterScatter(initXdp = 58f, initYdp = 112f, initRotateY = 40f, centerRank = 3),
)

private fun buildIntroStyleCards(
    themeColors: ThemeColors,
    strings: OpenfyStrings,
): List<IntroStyleCardData> = PaletteStyles.map { styleId ->
    val choice = colorChoiceFor(themeColors, styleId)
    fun colorsFor(seed: String, label: String): IntroCardColors = if (styleId == ThemeMaterial) {
        val scheme = materialColorSchemeFromSeed(seed, dark = true)
        IntroCardColors(scheme.primary, scheme.surface, scheme.onSurface, scheme.outlineVariant, label)
    } else {
        val derived = Palette.derive(styleId, ModeDark, seed)
        IntroCardColors(
            accent = parsePaletteColor(derived.tokens.getValue("accent")),
            bg = parsePaletteColor(derived.tokens.getValue("bg")),
            text = parsePaletteColor(derived.tokens.getValue("text")),
            border = parsePaletteColor(
                derived.tokens["glassBorder"] ?: derived.tokens.getValue("line"),
                Color(0x33FFFFFF),
            ),
            label = label,
        )
    }
    val baseLabel = when (choice) {
        is ColorChoice.Custom -> "Personalizado"
        is ColorChoice.Preset -> (Palette.presets.firstOrNull { it.id == choice.preset } ?: Palette.presets.first()).nameEs
    }
    IntroStyleCardData(
        id = styleId,
        name = themeDisplayName(styleId, strings),
        base = colorsFor(colorSeed(choice), baseLabel),
        presets = Palette.presets.map { colorsFor(it.seed, it.nameEs) },
    )
}

/**
 * Full-screen animated presentation for Openfy 0.9.0 («Colorful»), implementing the 30 s, 17-phase (every style shows a new preset each second)
 * choreography driven by a single monotonic frame clock to avoid per-frame recompositions.
 *
 * Skips directly to the static final frame (no particles, no ambient loops, no sheen) when system
 * reduced motion or Openfy's UI motion preference is disabled. Tap anywhere, press Back, «Saltar»,
 * or «Explorar Colorful» to finish.
 */
@Composable
internal fun ColorfulIntroOverlay(
    release: ReleaseNote,
    activeThemeId: String,
    themeColors: ThemeColors,
    onFinish: () -> Unit,
) {
    val strings = LocalStrings.current
    val density = LocalDensity.current
    val reducedMotion = LocalReducedMotion.current || !OpenfyTheme.motionUi

    var finished by remember { mutableStateOf(false) }
    val finishOnce: () -> Unit = {
        if (!finished) {
            finished = true
            onFinish()
        }
    }

    BackHandler(enabled = true) { finishOnce() }
    SystemBarAppearance(dark = true, bg = IntroStageBg)

    val spectrum = remember { Palette.presets.map { parsePaletteColor(it.seed) } }
    val highlightedStyle = remember(activeThemeId) {
        if (isPaletteStyle(activeThemeId)) activeThemeId else ThemeGlass
    }
    val styleCards = remember(themeColors, strings) { buildIntroStyleCards(themeColors, strings) }
    val cardEvents = remember(styleCards) { introCardEvents(styleCards) }
    val newItems = remember(release) { release.items.filter { it.type == "new" }.take(3) }

    // 8 hues evenly distributed across the spectrum wheel for letter paint and diagonal curtain.
    val hueWheel8 = remember(spectrum) {
        listOf(
            spectrum[9],
            spectrum[8],
            spectrum[6],
            spectrum[5],
            spectrum[3],
            spectrum[2],
            spectrum[1],
            spectrum[0],
        )
    }
    val blobs = remember(spectrum) {
        listOf(
            IntroBlobSpec(spectrum[9], Alignment.TopStart, 340.dp, 72.dp, 56.dp, 5.2f, 1f, 1f, 1f),
            IntroBlobSpec(spectrum[6], Alignment.TopEnd, 300.dp, (-72).dp, 56.dp, 5.9f, -1f, 1f, -1f),
            IntroBlobSpec(spectrum[2], Alignment.BottomStart, 310.dp, 72.dp, (-56).dp, 6.4f, 1f, -1f, -1f),
            IntroBlobSpec(spectrum[0], Alignment.BottomEnd, 350.dp, (-72).dp, (-56).dp, 7.0f, -1f, -1f, 1f),
        )
    }

    // Single monotonic timeline clock (seconds since start). Read only inside graphicsLayer / draw
    // lambdas so frames update on the render pass without recomposing UI subtrees.
    val clockSec = remember(reducedMotion) {
        mutableFloatStateOf(if (reducedMotion) FinalInteractiveSec else 0f)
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

    // Flips once when the main choreography completes so TalkBack sees final actions only on arrival.
    val finalStageInteractive by remember(reducedMotion) {
        derivedStateOf { reducedMotion || clockSec.floatValue >= FinalInteractiveSec }
    }

    // Non-state anchor coordinates (stage-local px) captured on layout for exact particle origins.
    val rootOrigin = remember { floatArrayOf(0f, 0f) }
    val letterCenters = remember { Array(IntroTitleWord.length) { Offset.Zero } }
    val ctaCenter = remember { floatArrayOf(0f, 0f) }
    val stripePath = remember { Path() }

    BoxWithConstraints(
        modifier = Modifier
            .fillMaxSize()
            .background(IntroStageBg)
            .onGloballyPositioned { coords ->
                val pos = coords.positionInRoot()
                rootOrigin[0] = pos.x
                rootOrigin[1] = pos.y
            }
            .semantics { contentDescription = "Novedades: Colorful" }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClickLabel = "Saltar",
            ) { finishOnce() },
    ) {
        val stageWidth = maxWidth
        val stageWidthPx = with(density) { maxWidth.toPx().coerceAtLeast(320f) }
        val stageHeightPx = with(density) { maxHeight.toPx().coerceAtLeast(600f) }
        val isWide = stageWidth >= 560.dp
        val logoSize = if (isWide) 128.dp else 108.dp
        val logoSizePx = with(density) { logoSize.toPx() }
        val perspectiveCamera = 12f * density.density

        // Layer 1: Ambient soft colour blobs (Phase 4: spread at 1.40s, then sine.inOut drift loop).
        Box(
            modifier = Modifier
                .fillMaxSize()
                .clearAndSetSemantics {},
        ) {
            blobs.forEachIndexed { index, blob ->
                val insetOffsetX = when (blob.alignment) {
                    Alignment.TopStart, Alignment.BottomStart -> -blob.size / 4
                    else -> blob.size / 4
                }
                val insetOffsetY = when (blob.alignment) {
                    Alignment.TopStart, Alignment.TopEnd -> -blob.size / 4
                    else -> blob.size / 4
                }
                val blurMod = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    Modifier.blur(24.dp, BlurredEdgeTreatment.Unbounded)
                } else {
                    Modifier
                }
                Box(
                    modifier = Modifier
                        .align(blob.alignment)
                        .offset(x = insetOffsetX, y = insetOffsetY)
                        .size(blob.size)
                        .graphicsLayer {
                            if (reducedMotion) {
                                alpha = 0.72f
                                translationX = 0f
                                translationY = 0f
                                rotationZ = 0f
                            } else {
                                val t = clockSec.floatValue
                                val start = 1.40f + index * 0.10f
                                val spread = easePower3Out(progress(t, start, start + 1.40f))
                                alpha = spread
                                val loopDt = (t - start).coerceAtLeast(0f)
                                val loopRamp = easeSineInOut(progress(t, start, start + 1.60f))
                                val phaseX = (loopDt / blob.loopPeriodSec) * TwoPi
                                val phaseY = (loopDt / (blob.loopPeriodSec * 1.12f)) * TwoPi
                                val loopX = sin(phaseX) * stageWidthPx * 0.06f * blob.loopSignX * loopRamp
                                val loopY = sin(phaseY) * stageHeightPx * 0.06f * blob.loopSignY * loopRamp
                                translationX = blob.driftX.toPx() * spread + loopX
                                translationY = blob.driftY.toPx() * spread + loopY
                                rotationZ = sin(phaseX) * 8f * blob.loopSignRot * loopRamp
                            }
                        }
                        .then(blurMod)
                        .drawBehind {
                            drawCircle(
                                brush = Brush.radialGradient(
                                    0f to blob.color.copy(alpha = 0.58f),
                                    0.55f to blob.color.copy(alpha = 0.22f),
                                    1f to Color.Transparent,
                                    center = Offset(size.width / 2f, size.height / 2f),
                                    radius = size.minDimension / 2f,
                                ),
                            )
                        },
                )
            }
        }

        // Layer 2: Shockwave rings + logo halo (Phase 3), logo (Phases 2, 5), kicker & 3D title
        // (Phases 6, 7, 8). Hidden cleanly under the diagonal curtain at 6.55 s (Phase 9).
        if (!reducedMotion) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        alpha = if (clockSec.floatValue < IntroCurtainSwap) 1f else 0f
                    },
                contentAlignment = Alignment.Center,
            ) {
                // Phase 3: Two shockwave rings (spectrum[9] & spectrum[3]) + logo brightness halo.
                Canvas(
                    modifier = Modifier
                        .fillMaxSize()
                        .clearAndSetSemantics {},
                ) {
                    val t = clockSec.floatValue
                    if (t in 1.50f..2.35f) {
                        val center = Offset(size.width / 2f, size.height / 2f)
                        val baseRadius = logoSizePx * 0.5f
                        val ringStroke = Stroke(width = 2.dp.toPx())

                        // Ring 1: spectrum[9], 1.50..2.18 s.
                        val p1 = progress(t, 1.50f, 2.18f)
                        if (p1 > 0f && p1 < 1f) {
                            val e1 = easeExpoOut(p1)
                            val r1 = baseRadius * lerpF(0.3f, 3.2f, e1)
                            val a1 = lerpF(0.9f, 0f, e1)
                            drawCircle(
                                color = spectrum[9].copy(alpha = a1),
                                radius = r1,
                                center = center,
                                style = ringStroke,
                            )
                        }

                        // Ring 2: spectrum[3], 0.12 s later (1.62..2.30 s).
                        val p2 = progress(t, 1.62f, 2.30f)
                        if (p2 > 0f && p2 < 1f) {
                            val e2 = easeExpoOut(p2)
                            val r2 = baseRadius * lerpF(0.3f, 3.2f, e2)
                            val a2 = lerpF(0.9f, 0f, e2)
                            drawCircle(
                                color = spectrum[3].copy(alpha = a2),
                                radius = r2,
                                center = center,
                                style = ringStroke,
                            )
                        }

                        // Radial halo pulse behind the logo (0 -> 0.8 -> 0).
                        val haloAlpha = if (t < 1.78f) {
                            easePower3Out(progress(t, 1.50f, 1.78f)) * 0.8f
                        } else {
                            (1f - easePower2InOut(progress(t, 1.78f, 2.30f))) * 0.8f
                        }
                        if (haloAlpha > 0.002f) {
                            val haloRadius = logoSizePx * 1.45f
                            drawCircle(
                                brush = Brush.radialGradient(
                                    0f to Color.White.copy(alpha = haloAlpha * 0.65f),
                                    0.42f to IntroLogoAccent.copy(alpha = haloAlpha),
                                    1f to Color.Transparent,
                                    center = center,
                                    radius = haloRadius,
                                ),
                                radius = haloRadius,
                                center = center,
                            )
                        }
                    }
                }

                // Phase 2 (1.50s bounce-in) & Phase 5 (2.40..3.10s rise to -28vh, scale 0.4).
                Box(
                    modifier = Modifier
                        .size(logoSize)
                        .graphicsLayer {
                            val t = clockSec.floatValue
                            if (t < 1.50f) {
                                alpha = 0f
                                scaleX = 0f
                                scaleY = 0f
                                rotationZ = -120f
                                translationY = 0f
                            } else {
                                val pEnter = progress(t, 1.50f, 2.15f)
                                val eEnter = easeBackOut(pEnter, 2.2f)
                                val pMove = easePower2InOut(progress(t, 2.40f, 3.10f))
                                val scale = if (t < 2.40f) {
                                    eEnter.coerceAtLeast(0f)
                                } else {
                                    lerpF(1f, 0.4f, pMove)
                                }
                                alpha = progress(t, 1.50f, 1.58f)
                                scaleX = scale
                                scaleY = scale
                                rotationZ = lerpF(-120f, 0f, eEnter)
                                translationY = lerpF(0f, -stageHeightPx * 0.28f, pMove)
                            }
                        }
                        .clip(RoundedCornerShape(30.dp))
                        .background(IntroLogoBg)
                        .border(1.5.dp, IntroLogoAccent.copy(alpha = 0.42f), RoundedCornerShape(30.dp))
                        .clearAndSetSemantics {},
                    contentAlignment = Alignment.Center,
                ) {
                    OpenfyGlyphMark(
                        bg = IntroLogoBg,
                        accent = IntroLogoAccent,
                        modifier = Modifier.size(if (isWide) 84.dp else 72.dp),
                    )
                }

                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier.padding(horizontal = 24.dp),
                ) {
                    // Phase 6 kicker enters at 3.40..3.90 s.
                    Text(
                        text = "Novedades · Openfy ${release.version}",
                        color = IntroKickerInk,
                        style = MaterialTheme.typography.labelLarge.copy(
                            fontSize = 14.sp,
                            letterSpacing = 1.2.sp,
                            fontWeight = FontWeight.Medium,
                        ),
                        modifier = Modifier.graphicsLayer {
                            val p = easePower3Out(progress(clockSec.floatValue, 3.40f, 3.90f))
                            alpha = p * 0.85f
                            translationY = lerpF(12.dp.toPx(), 0f, p)
                        },
                    )

                    val wordFontSize = when {
                        stageWidth >= 600.dp -> 82.sp
                        stageWidth >= 380.dp -> 60.sp
                        else -> 50.sp
                    }
                    Row(
                        modifier = Modifier.clearAndSetSemantics { contentDescription = IntroTitleWord },
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        IntroTitleWord.forEachIndexed { index, ch ->
                            val scatter = LetterScatterSpecs[index]
                            val letterPaintColor = hueWheel8[index % hueWheel8.size]
                            val enterStart = 2.70f + scatter.centerRank * 0.05f
                            val enterEnd = enterStart + 1.00f
                            val waveStart = 4.60f + index * 0.06f
                            val waveEnd = waveStart + 0.45f
                            val letterEvents = remember(letterPaintColor) {
                                IntroLetterSteps.mapIndexed { step, at ->
                                    IntroColorEvent(at, hueWheel8[(index + step + 1) % hueWheel8.size])
                                }
                            }
                            val letterNow by remember(letterEvents) {
                                derivedStateOf { introColorAt(letterEvents, letterPaintColor, clockSec.floatValue) }
                            }

                            Box(
                                modifier = Modifier
                                    .onGloballyPositioned { coords ->
                                        val pos = coords.positionInRoot()
                                        letterCenters[index] = Offset(
                                            x = pos.x - rootOrigin[0] + coords.size.width / 2f,
                                            y = pos.y - rootOrigin[1] + coords.size.height / 2f,
                                        )
                                    }
                                    .graphicsLayer {
                                        val t = clockSec.floatValue
                                        val pIn = progress(t, enterStart, enterEnd)
                                        val eIn = easeBackOut(pIn, 1.6f)
                                        val pWave = progress(t, waveStart, waveEnd)
                                        val bell = if (pWave <= 0.5f) {
                                            easeSineInOut(pWave * 2f)
                                        } else {
                                            easeSineInOut((1f - pWave) * 2f)
                                        }
                                        val enterScale = lerpF(0.6f, 1f, eIn)
                                        val waveScale = 1f + 0.12f * bell
                                        val totalScale = (enterScale * waveScale).coerceAtLeast(0.01f)
                                        val scatterScale = if (isWide) 1f else 0.78f

                                        cameraDistance = perspectiveCamera
                                        alpha = easePower3Out(progress(t, enterStart, enterStart + 0.35f))
                                        translationX = lerpF(scatter.initXdp.dp.toPx() * scatterScale, 0f, eIn)
                                        translationY = lerpF(scatter.initYdp.dp.toPx() * scatterScale, 0f, eIn) -
                                            18.dp.toPx() * bell
                                        rotationX = lerpF(-100f, 0f, eIn)
                                        rotationY = lerpF(scatter.initRotateY, 0f, eIn)
                                        scaleX = totalScale
                                        scaleY = totalScale
                                    },
                            ) {
                                val letterStyle = MaterialTheme.typography.displayLarge.copy(
                                    fontSize = wordFontSize,
                                    fontWeight = FontWeight.Bold,
                                    letterSpacing = (-1.5).sp,
                                    lineHeight = wordFontSize * 1.05f,
                                )

                                // Base letter layer with Phase 7 diagonal white gleam (-20 deg, 4.00..4.70s).
                                Text(
                                    text = ch.toString(),
                                    color = IntroKickerInk,
                                    style = letterStyle,
                                    modifier = Modifier
                                        .graphicsLayer {
                                            compositingStrategy = CompositingStrategy.Offscreen
                                            val pPaint = easeSineInOut(
                                                progress(clockSec.floatValue, waveStart, waveEnd),
                                            )
                                            alpha = 1f - pPaint
                                        }
                                        .drawWithContent {
                                            drawContent()
                                            val t = clockSec.floatValue
                                            if (t in 4.00f..4.70f) {
                                                val pBeam = easePower2InOut(progress(t, 4.00f, 4.70f))
                                                val beamSlot = lerpF(-1.6f, IntroTitleWord.length + 0.6f, pBeam)
                                                val localCenterX = (beamSlot - index) * size.width
                                                val halfBand = size.width * 1.35f
                                                if (abs(localCenterX) < halfBand + size.width) {
                                                    val cy = size.height / 2f
                                                    val dx = halfBand * SheenCos20
                                                    val dy = halfBand * SheenSin20
                                                    drawRect(
                                                        brush = Brush.linearGradient(
                                                            0f to Color.Transparent,
                                                            0.5f to Color.White.copy(alpha = 0.85f),
                                                            1f to Color.Transparent,
                                                            start = Offset(localCenterX - dx, cy - dy),
                                                            end = Offset(localCenterX + dx, cy + dy),
                                                        ),
                                                        blendMode = BlendMode.SrcAtop,
                                                    )
                                                }
                                            }
                                        },
                                )

                                // Phase 8 painted letter layer (crossfades cleanly via alpha only).
                                Text(
                                    text = ch.toString(),
                                    color = letterNow,
                                    style = letterStyle,
                                    modifier = Modifier.graphicsLayer {
                                        alpha = easeSineInOut(
                                            progress(clockSec.floatValue, waveStart, waveEnd),
                                        )
                                    },
                                )
                            }
                        }
                    }
                }
            }
        }

        // Layer 3: Coloured style cards (Phase 10 hand-of-cards deal & highlight; Phase 11 sweep out).
        if (!reducedMotion) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(horizontal = 20.dp)
                    .clearAndSetSemantics {},
                contentAlignment = Alignment.Center,
            ) {
                val cardCenterIndex = (styleCards.size - 1) / 2f
                if (isWide) {
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(18.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        styleCards.forEachIndexed { index, card ->
                            IntroStyleCard(
                                card = card,
                                events = cardEvents[index],
                                count = styleCards.size,
                                index = index,
                                centerIndex = cardCenterIndex,
                                highlighted = card.id == highlightedStyle,
                                width = 138.dp,
                                height = 188.dp,
                                stageHeightPx = stageHeightPx,
                                cameraDistancePx = perspectiveCamera,
                                clockProvider = { clockSec.floatValue },
                            )
                        }
                    }
                } else {
                    val cardWidth = ((stageWidth - 56.dp) / 2f).coerceIn(124.dp, 168.dp)
                    Column(
                        verticalArrangement = Arrangement.spacedBy(14.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        for (rowIndex in 0 until 2) {
                            Row(
                                horizontalArrangement = Arrangement.spacedBy(14.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                for (colIndex in 0 until 2) {
                                    val index = rowIndex * 2 + colIndex
                                    if (index < styleCards.size) {
                                        val card = styleCards[index]
                                        IntroStyleCard(
                                            card = card,
                                            events = cardEvents[index],
                                            count = styleCards.size,
                                            index = index,
                                            centerIndex = cardCenterIndex,
                                            highlighted = card.id == highlightedStyle,
                                            width = cardWidth,
                                            height = 132.dp,
                                            stageHeightPx = stageHeightPx,
                                            cameraDistancePx = perspectiveCamera,
                                            clockProvider = { clockSec.floatValue },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Layer 4: Final frame — 3 «Nuevo» items (Phase 12), CTA (Phase 13), and credit (Phase 14).
        Box(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(top = 64.dp, bottom = 24.dp, start = 20.dp, end = 20.dp),
            contentAlignment = Alignment.Center,
        ) {
            val finalSemanticsMod = if (finalStageInteractive) {
                Modifier
            } else {
                Modifier.clearAndSetSemantics {}
            }
            Column(
                modifier = Modifier
                    .widthIn(max = 480.dp)
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .then(finalSemanticsMod),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                val cardIcons = listOf(
                    Icons.Default.Palette,
                    Icons.Default.AutoAwesome,
                    Icons.Default.ColorLens,
                )
                newItems.forEachIndexed { index, item ->
                    val swatch = spectrum[(index * 4 + 1) % spectrum.size]
                    val featureEvents = remember(index, swatch) {
                        IntroFeatureSteps.mapIndexed { step, at ->
                            IntroColorEvent(
                                at,
                                if (step == IntroFeatureSteps.lastIndex) swatch else spectrum[(index * 4 + step * 3 + 3) % spectrum.size],
                            )
                        }
                    }
                    val swatchNow by remember(featureEvents, reducedMotion) {
                        derivedStateOf { if (reducedMotion) swatch else introColorAt(featureEvents, swatch, clockSec.floatValue) }
                    }
                    val iconTint = if (swatchNow.luminance() > 0.36f) IntroCtaInk else Color.White
                    val cardStart = IntroFeatures + index * 0.18f
                    val iconStart = cardStart + 0.15f
                    val barStart = cardStart + 0.10f

                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .graphicsLayer {
                                if (reducedMotion) {
                                    translationX = 0f
                                    alpha = 1f
                                } else {
                                    val p = easePower3Out(
                                        progress(clockSec.floatValue, cardStart, cardStart + 0.55f),
                                    )
                                    translationX = lerpF(-40.dp.toPx(), 0f, p)
                                    alpha = p
                                }
                            }
                            .clip(RoundedCornerShape(16.dp))
                            .background(IntroCardBg)
                            .border(1.dp, IntroCardBorder, RoundedCornerShape(16.dp))
                            .drawWithContent {
                                drawContent()
                                val barScale = if (reducedMotion) {
                                    1f
                                } else {
                                    easePower3Out(
                                        progress(clockSec.floatValue, barStart, barStart + 0.55f),
                                    )
                                }
                                if (barScale > 0.001f) {
                                    val barW = 2.dp.toPx()
                                    drawRect(
                                        color = swatchNow,
                                        topLeft = Offset.Zero,
                                        size = Size(barW, size.height * barScale),
                                    )
                                }
                            }
                            .padding(16.dp),
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                        verticalAlignment = Alignment.Top,
                    ) {
                        Box(
                            modifier = Modifier
                                .size(40.dp)
                                .graphicsLayer {
                                    if (reducedMotion) {
                                        scaleX = 1f
                                        scaleY = 1f
                                        alpha = 1f
                                    } else {
                                        val t = clockSec.floatValue
                                        val pIcon = progress(t, iconStart, iconStart + 0.55f)
                                        var pulse = 1f
                                        for (step in IntroFeatureSteps) {
                                            if (t >= step) pulse = 1f + 0.25f * (1f - easePower2Out(progress(t, step, step + 0.45f)))
                                        }
                                        val s = easeBackOut(pIcon, 3.0f).coerceAtLeast(0f) * pulse
                                        scaleX = s
                                        scaleY = s
                                        alpha = progress(t, iconStart, iconStart + 0.12f)
                                    }
                                }
                                .clip(RoundedCornerShape(12.dp))
                                .background(swatchNow),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                imageVector = cardIcons[index % cardIcons.size],
                                contentDescription = null,
                                tint = iconTint,
                                modifier = Modifier.size(20.dp),
                            )
                        }
                        Text(
                            text = item.text,
                            color = IntroBodyInk,
                            style = MaterialTheme.typography.bodyMedium.copy(
                                fontSize = 14.sp,
                                lineHeight = 20.sp,
                            ),
                            maxLines = 4,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }

                Spacer(Modifier.height(6.dp))

                // Phase 13: «Explorar Colorful» CTA entrance + 2.5 s periodic diagonal sheen loop.
                Button(
                    onClick = finishOnce,
                    shape = CircleShape,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = spectrum[0],
                        contentColor = IntroCtaInk,
                    ),
                    contentPadding = PaddingValues(horizontal = 28.dp, vertical = 14.dp),
                    modifier = Modifier
                        .heightIn(min = 48.dp)
                        .onGloballyPositioned { coords ->
                            val pos = coords.positionInRoot()
                            ctaCenter[0] = pos.x - rootOrigin[0] + coords.size.width / 2f
                            ctaCenter[1] = pos.y - rootOrigin[1] + coords.size.height / 2f
                        }
                        .graphicsLayer {
                            if (reducedMotion) {
                                translationY = 0f
                                scaleX = 1f
                                scaleY = 1f
                                alpha = 1f
                            } else {
                                val t = clockSec.floatValue
                                val pCta = progress(t, IntroCta, IntroCta + 0.70f)
                                val eCta = easeBackOut(pCta, 2.0f)
                                val s = lerpF(0.9f, 1f, eCta).coerceAtLeast(0.01f)
                                translationY = lerpF(20.dp.toPx(), 0f, eCta)
                                scaleX = s
                                scaleY = s
                                alpha = easePower3Out(progress(t, IntroCta, IntroCta + 0.35f))
                            }
                        }
                        .clip(CircleShape)
                        .drawWithContent {
                            drawContent()
                            if (!reducedMotion) {
                                val loopDt = clockSec.floatValue - IntroCtaSheen
                                if (loopDt >= 0f) {
                                    val cycle = loopDt % 2.50f
                                    if (cycle < 0.65f) {
                                        val pSheen = easePower2InOut(cycle / 0.65f)
                                        val cx = lerpF(-size.width * 0.45f, size.width * 1.45f, pSheen)
                                        val cy = size.height / 2f
                                        val halfBand = size.height * 0.85f
                                        val dx = halfBand * SheenCos20
                                        val dy = halfBand * SheenSin20
                                        drawRect(
                                            brush = Brush.linearGradient(
                                                0f to Color.Transparent,
                                                0.5f to Color.White.copy(alpha = 0.55f),
                                                1f to Color.Transparent,
                                                start = Offset(cx - dx, cy - dy),
                                                end = Offset(cx + dx, cy + dy),
                                            ),
                                        )
                                    }
                                }
                            }
                        },
                ) {
                    Text(
                        text = "Explorar Colorful",
                        style = MaterialTheme.typography.labelLarge.copy(
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                        ),
                    )
                }

                // Phase 17: Credit line enters at 28.80..29.30 s.
                Text(
                    text = IntroCreditLine,
                    color = IntroCreditInk,
                    style = MaterialTheme.typography.bodySmall.copy(
                        fontSize = 12.sp,
                        lineHeight = 16.sp,
                    ),
                    textAlign = TextAlign.Center,
                    modifier = Modifier
                        .padding(top = 2.dp)
                        .graphicsLayer {
                            if (reducedMotion) {
                                alpha = 1f
                                translationY = 0f
                            } else {
                                val p = easePower3Out(progress(clockSec.floatValue, IntroCredit, IntroCredit + 0.50f))
                                alpha = p
                                translationY = lerpF(8.dp.toPx(), 0f, p)
                            }
                        },
                )
            }
        }

        // Layer 5: Single unified Particle Canvas (max 16 simultaneous particles <= 24 cap).
        // Renders Phase 1-2 ignition + orbit/fusion (12), Phase 8 letter sparks (16), and Phase 13
        // CTA radial burst (16). Omitted completely under reduced motion.
        if (!reducedMotion) {
            Canvas(
                modifier = Modifier
                    .fillMaxSize()
                    .clearAndSetSemantics {},
            ) {
                val t = clockSec.floatValue
                val center = Offset(size.width / 2f, size.height / 2f)
                val vmin = min(size.width, size.height)

                // Phases 1 & 2: White ignition light point + 12 spectrum particles orbiting & fusing.
                if (t in 0.0f..1.65f) {
                    val coreGrow = easePower4Out(progress(t, 0.00f, 0.50f))
                    val coreFade = 1f - easePower3In(progress(t, 1.38f, 1.56f))
                    val coreScale = coreGrow * coreFade
                    if (coreScale > 0.002f) {
                        val glowR = 26.dp.toPx() * coreScale
                        drawCircle(
                            brush = Brush.radialGradient(
                                0f to Color.White.copy(alpha = 0.95f * coreFade),
                                0.35f to Color.White.copy(alpha = 0.45f * coreFade),
                                1f to Color.Transparent,
                                center = center,
                                radius = glowR,
                            ),
                            radius = glowR,
                            center = center,
                        )
                        drawCircle(
                            color = Color.White.copy(alpha = coreFade),
                            radius = 4.5.dp.toPx() * coreScale,
                            center = center,
                        )
                    }

                    val maxRingRadius = vmin * 0.22f
                    val orbitAngle = lerpF(
                        0f,
                        (120.0 * PI / 180.0).toFloat(),
                        easePower2InOut(progress(t, 0.60f, 1.50f)),
                    )
                    val converge = easePower3In(progress(t, 0.78f, 1.50f))
                    val fuseAlpha = 1f - progress(t, 1.44f, 1.56f)

                    for (i in 0 until 12) {
                        val launchStart = 0.05f + i * 0.03f
                        val pLaunch = progress(t, launchStart, launchStart + 0.52f)
                        if (pLaunch <= 0f) continue
                        val eLaunch = easeExpoOut(pLaunch)
                        val r = maxRingRadius * eLaunch * (1f - converge)
                        val baseAngle = (i / 12f) * TwoPi - (PI / 2.0).toFloat()
                        val angle = baseAngle + orbitAngle
                        val px = center.x + cos(angle) * r
                        val py = center.y + sin(angle) * r
                        val pScale = lerpF(0.35f, 1f, eLaunch) * lerpF(1f, 0.4f, converge)
                        val pAlpha = (pLaunch / 0.15f).coerceIn(0f, 1f) * fuseAlpha
                        if (pAlpha > 0.005f) {
                            drawCircle(
                                color = spectrum[i % spectrum.size].copy(alpha = pAlpha),
                                radius = 3.8.dp.toPx() * pScale,
                                center = Offset(px, py),
                            )
                        }
                    }
                }

                // Phase 8: 2 coloured particles popping upward from each letter as it paints (16 total).
                if (t in 4.60f..5.75f) {
                    val fallbackSpread = (size.width * 0.62f) / IntroTitleWord.length
                    val fallbackStartX = center.x - (IntroTitleWord.length - 1) * fallbackSpread * 0.5f
                    for (i in IntroTitleWord.indices) {
                        val sparkStart = 4.60f + i * 0.06f + 0.04f
                        val pSpark = progress(t, sparkStart, sparkStart + 0.60f)
                        if (pSpark <= 0f || pSpark >= 1f) continue
                        val eMove = easePower3Out(pSpark)
                        val alpha = 1f - easePower2In(pSpark)
                        val origin = if (letterCenters[i] != Offset.Zero) {
                            letterCenters[i]
                        } else {
                            Offset(fallbackStartX + i * fallbackSpread, center.y)
                        }
                        val color = hueWheel8[i % hueWheel8.size].copy(alpha = alpha)
                        for (k in 0 until 2) {
                            val dir = if (k == 0) -1f else 1f
                            val dx = dir * (14f + (i % 3) * 3f).dp.toPx() * eMove
                            val dy = -(36f + k * 8f).dp.toPx() * eMove
                            val radius = (3.0f + k * 0.6f).dp.toPx() * (1f - 0.35f * pSpark)
                            drawCircle(
                                color = color,
                                radius = radius,
                                center = Offset(origin.x + dx, origin.y + dy),
                            )
                        }
                    }
                }

                // Phase 13: 16-particle radial spectrum burst from the «Explorar» button (0.8 s, expo.out).
                if (t in IntroCtaBurst..(IntroCtaBurst + 0.85f)) {
                    val pBurst = progress(t, IntroCtaBurst, IntroCtaBurst + 0.80f)
                    if (pBurst > 0f && pBurst < 1f) {
                        val ePos = easeExpoOut(pBurst)
                        val alpha = 1f - easeExpoOut(pBurst) * 0.85f - pBurst * 0.15f
                        val origin = if (ctaCenter[0] > 0f || ctaCenter[1] > 0f) {
                            Offset(ctaCenter[0], ctaCenter[1])
                        } else {
                            Offset(center.x, size.height * 0.72f)
                        }
                        if (alpha > 0.005f) {
                            for (k in 0 until 16) {
                                val angle = (k / 16f) * TwoPi + ((k % 3) - 1) * 0.08f
                                val distance = (60f + ((k * 37) % 61)).dp.toPx() * ePos
                                val px = origin.x + cos(angle) * distance
                                val py = origin.y + sin(angle) * distance
                                val dotR = (2.6f + (k % 3) * 0.8f).dp.toPx() * (1f - 0.3f * pBurst)
                                drawCircle(
                                    color = spectrum[k % spectrum.size].copy(alpha = alpha.coerceIn(0f, 1f)),
                                    radius = dotR,
                                    center = Offset(px, py),
                                )
                            }
                        }
                    }
                }
            }
        }

        // Layer 6: Phase 9 diagonal 8-stripe colour curtain (-12 deg, centre-out stagger 0.05s).
        if (!reducedMotion) {
            Canvas(
                modifier = Modifier
                    .fillMaxSize()
                    .clearAndSetSemantics {},
            ) {
                val t = clockSec.floatValue
                if (t in IntroCurtain..(IntroCurtain + 1.12f)) {
                    val w = size.width
                    val h = size.height
                    val skewShift = h * CurtainSkewTan
                    val xLeft = -skewShift - 16f
                    val totalSpan = w + 2f * skewShift + 32f
                    val stripeW = totalSpan / hueWheel8.size

                    for (i in hueWheel8.indices) {
                        val centerRank = (abs(i - 3.5f) - 0.5f).toInt().coerceAtLeast(0)
                        val offset = centerRank * 0.05f
                        val yTop: Float
                        val yBottom: Float
                        if (t < IntroCurtainSwap) {
                            val s = easePower3In(progress(t, IntroCurtain + offset, IntroCurtain + 0.38f + offset))
                            if (s <= 0.001f) continue
                            yBottom = h
                            yTop = h * (1f - s)
                        } else {
                            val s = 1f - easePower3Out(progress(t, IntroCurtainSwap + offset, IntroCurtainSwap + 0.40f + offset))
                            if (s <= 0.001f) continue
                            yTop = 0f
                            yBottom = h * s
                        }

                        val u0 = xLeft + i * stripeW
                        val u1 = u0 + stripeW + 1.5f
                        val dxTop = -(yTop - h * 0.5f) * CurtainSkewTan
                        val dxBottom = -(yBottom - h * 0.5f) * CurtainSkewTan

                        stripePath.reset()
                        stripePath.moveTo(u0 + dxTop, yTop)
                        stripePath.lineTo(u1 + dxTop, yTop)
                        stripePath.lineTo(u1 + dxBottom, yBottom)
                        stripePath.lineTo(u0 + dxBottom, yBottom)
                        stripePath.close()
                        drawPath(path = stripePath, color = hueWheel8[i])
                    }
                }
            }
        }

        // Layer 7: Top-end «Saltar» button (48 dp minimum target).
        Surface(
            onClick = finishOnce,
            shape = CircleShape,
            color = IntroSkipBg,
            contentColor = Color.White,
            border = BorderStroke(1.dp, IntroSkipBorder),
            modifier = Modifier
                .align(Alignment.TopEnd)
                .statusBarsPadding()
                .padding(top = 12.dp, end = 16.dp)
                .defaultMinSize(minWidth = 48.dp, minHeight = 48.dp)
                .semantics { contentDescription = "Saltar" },
        ) {
            Box(
                modifier = Modifier.padding(horizontal = 18.dp, vertical = 12.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = "Saltar",
                    color = Color.White,
                    style = MaterialTheme.typography.labelLarge.copy(
                        fontSize = 14.sp,
                        fontWeight = FontWeight.Medium,
                    ),
                )
            }
        }
    }
}

/** One step of a style card's spotlight choreography: target translation (dp), scale and alpha. */
private data class IntroCardMove(
    val at: Float,
    val duration: Float,
    val yDp: Float,
    val scale: Float?,
    val alpha: Float,
    val easeIn: Boolean = false,
)

private fun introCardMoves(index: Int, count: Int, highlighted: Boolean): List<IntroCardMove> {
    val slot = IntroShowSeconds.toFloat() / count.coerceAtLeast(1)
    val moves = ArrayList<IntroCardMove>()
    for (s in 0 until count) {
        val spot = s == index
        moves += IntroCardMove(IntroShowStart + s * slot, 0.35f, if (spot) -18f else 0f, if (spot) 1.14f else 0.9f, if (spot) 1f else 0.45f)
    }
    moves += IntroCardMove(IntroChorusSteps[0], 0.35f, 0f, 1f, 1f)
    moves += if (highlighted) {
        IntroCardMove(IntroHighlight, 0.45f, -24f, 1.12f, 1f)
    } else {
        IntroCardMove(IntroHighlight, 0.45f, 0f, 0.94f, 0.7f)
    }
    moves += IntroCardMove(IntroCardsExit + index * 0.05f, 0.40f, -80f, null, 0f, easeIn = true)
    return moves
}

@Composable
private fun IntroStyleCard(
    card: IntroStyleCardData,
    events: List<IntroColorEvent<IntroCardColors>>,
    count: Int,
    index: Int,
    centerIndex: Float,
    highlighted: Boolean,
    width: Dp,
    height: Dp,
    stageHeightPx: Float,
    cameraDistancePx: Float,
    clockProvider: () -> Float,
) {
    val shape = RoundedCornerShape(22.dp)
    val enterStart = IntroCardsIn + index * 0.12f
    val enterEnd = enterStart + 0.62f
    val exitStart = IntroCardsExit + index * 0.05f
    val exitEnd = exitStart + 0.40f
    val fanAngle = (index - centerIndex) * 6f
    val moves = remember(index, count, highlighted) { introCardMoves(index, count, highlighted) }
    // Recomposes only while a colour is fading; constant colours keep the same value.
    val look by remember(events, card) { derivedStateOf { introCardColorsAt(events, card.base, clockProvider()) } }

    Box(
        modifier = Modifier
            .zIndex(if (highlighted) 2f else 1f)
            .width(width)
            .height(height)
            .graphicsLayer {
                val t = clockProvider()
                if (t < enterStart || t > exitEnd) {
                    alpha = 0f
                    return@graphicsLayer
                }
                val pIn = progress(t, enterStart, enterEnd)
                val eIn = easeBackOut(pIn, 1.3f)
                val rotY = lerpF(180f, 0f, eIn)
                val frontAlpha = if (abs(rotY) >= 90f) {
                    0f
                } else {
                    ((90f - abs(rotY)) / 18f).coerceIn(0f, 1f)
                }

                // Spotlight, chorus, highlight and exit: each move starts from where the previous one ended.
                var y = 0f
                var scale = 1f
                var moveAlpha = 1f
                for (move in moves) {
                    if (t < move.at) break
                    val raw = progress(t, move.at, move.at + move.duration)
                    val p = if (move.easeIn) easePower2In(raw) else easePower3Out(raw)
                    y = lerpF(y, move.yDp, p)
                    scale = lerpF(scale, move.scale ?: scale, p)
                    moveAlpha = lerpF(moveAlpha, move.alpha, p)
                }
                // A quick pulse every time the card changes colour.
                var pulse = 1f
                for (event in events) {
                    if (t >= event.at) pulse = 1f + 0.07f * (1f - easePower2Out(progress(t, event.at, event.at + 0.45f)))
                }

                cameraDistance = cameraDistancePx
                alpha = frontAlpha * moveAlpha
                translationY = lerpF(stageHeightPx * 0.60f, 0f, eIn) + y.dp.toPx()
                rotationY = rotY
                rotationZ = fanAngle
                scaleX = scale * pulse
                scaleY = scale * pulse
            }
            .drawBehind {
                // Accent halo behind the highlighted style card (0 -> 0.6) once the colour settles.
                if (!highlighted) return@drawBehind
                val t = clockProvider()
                if (t < IntroHighlight || t > exitEnd) return@drawBehind
                val pHi = easePower3Out(progress(t, IntroHighlight, IntroHighlight + 0.45f))
                val pOut = easePower2In(progress(t, exitStart, exitEnd))
                val haloAlpha = 0.6f * pHi * (1f - pOut)
                if (haloAlpha > 0.002f) {
                    val radius = size.maxDimension * 0.85f
                    val center = Offset(size.width / 2f, size.height / 2f)
                    drawCircle(
                        brush = Brush.radialGradient(
                            0f to look.accent.copy(alpha = haloAlpha),
                            0.55f to look.accent.copy(alpha = haloAlpha * 0.35f),
                            1f to Color.Transparent,
                            center = center,
                            radius = radius,
                        ),
                        radius = radius,
                        center = center,
                    )
                }
            }
            .clip(shape)
            .background(
                Brush.linearGradient(
                    0f to look.accent.copy(alpha = 0.65f),
                    0.52f to look.bg,
                    1f to look.bg,
                ),
            )
            .drawWithContent {
                drawContent()
                val t = clockProvider()
                val pHi = easePower3Out(progress(t, IntroHighlight, IntroHighlight + 0.45f))
                val borderColor = if (highlighted && t >= IntroHighlight) {
                    look.accent.copy(alpha = lerpF(0.45f, 1f, pHi))
                } else {
                    look.border
                }
                val strokePx = (if (highlighted && t >= IntroHighlight) 1.5.dp else 1.dp).toPx()
                val cornerPx = 22.dp.toPx()
                drawRoundRect(
                    color = borderColor,
                    topLeft = Offset(strokePx / 2f, strokePx / 2f),
                    size = Size(size.width - strokePx, size.height - strokePx),
                    cornerRadius = CornerRadius(cornerPx, cornerPx),
                    style = Stroke(width = strokePx),
                )
            }
            .padding(16.dp),
    ) {
        Box(
            modifier = Modifier
                .align(Alignment.TopStart)
                .size(14.dp)
                .clip(CircleShape)
                .background(look.accent),
        )
        Column(modifier = Modifier.align(Alignment.BottomStart)) {
            Text(
                text = look.label,
                color = look.text.copy(alpha = 0.8f),
                style = MaterialTheme.typography.labelMedium.copy(
                    fontSize = 12.sp,
                    letterSpacing = 0.5.sp,
                ),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = card.name,
                color = look.text,
                style = MaterialTheme.typography.titleMedium.copy(
                    fontSize = 18.sp,
                    fontWeight = FontWeight.SemiBold,
                ),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

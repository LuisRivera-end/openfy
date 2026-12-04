package app.openfy.android.ui

import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.compose.animation.Animatable as ColorAnimatable
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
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
import androidx.compose.foundation.layout.fillMaxHeight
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.BlurredEdgeTreatment
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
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
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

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

private val Power3Out = CubicBezierEasing(0.215f, 0.61f, 0.355f, 1f)
private val BackOut = CubicBezierEasing(0.34f, 1.56f, 0.64f, 1f)
private val InOutCubic = CubicBezierEasing(0.645f, 0.045f, 0.355f, 1f)
private val EaseInCubic = CubicBezierEasing(0.55f, 0.055f, 0.675f, 0.19f)

private data class IntroBlobSpec(
    val color: Color,
    val alignment: Alignment,
    val size: Dp,
    val driftX: Dp,
    val driftY: Dp,
)

private data class IntroStyleCardData(
    val id: String,
    val name: String,
    val accent: Color,
    val bg: Color,
    val text: Color,
    val border: Color,
)

private fun buildIntroStyleCards(
    themeColors: ThemeColors,
    strings: OpenfyStrings,
): List<IntroStyleCardData> = PaletteStyles.map { styleId ->
    val choice = colorChoiceFor(themeColors, styleId)
    val seed = colorSeed(choice)
    val name = themeDisplayName(styleId, strings)
    if (styleId == ThemeMaterial) {
        val scheme = materialColorSchemeFromSeed(seed, dark = true)
        IntroStyleCardData(
            id = styleId,
            name = name,
            accent = scheme.primary,
            bg = scheme.surface,
            text = scheme.onSurface,
            border = scheme.outlineVariant,
        )
    } else {
        val derived = Palette.derive(styleId, ModeDark, seed)
        IntroStyleCardData(
            id = styleId,
            name = name,
            accent = parsePaletteColor(derived.tokens.getValue("accent")),
            bg = parsePaletteColor(derived.tokens.getValue("bg")),
            text = parsePaletteColor(derived.tokens.getValue("text")),
            border = parsePaletteColor(
                derived.tokens["glassBorder"] ?: derived.tokens.getValue("line"),
                Color(0x33FFFFFF),
            ),
        )
    }
}

/**
 * Full-screen animated presentation for Openfy 0.9.0 («Colorful»), matching the choreography and
 * timings of `MainWindow.ColorfulIntro.cs` and `colorful-intro-demo.html`.
 *
 * Skips directly to the static final frame when system reduced motion or Openfy's UI motion
 * preference is disabled. Tap anywhere, press Back, «Saltar», or «Explorar Colorful» to finish.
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
    val newItems = remember(release) { release.items.filter { it.type == "new" }.take(3) }
    val wipeColors = remember(spectrum) { listOf(spectrum[9], spectrum[6], spectrum[3], spectrum[0]) }
    val blobs = remember(spectrum) {
        listOf(
            IntroBlobSpec(spectrum[9], Alignment.TopStart, 340.dp, 72.dp, 56.dp),
            IntroBlobSpec(spectrum[6], Alignment.TopEnd, 300.dp, (-72).dp, 56.dp),
            IntroBlobSpec(spectrum[2], Alignment.BottomStart, 310.dp, 72.dp, (-56).dp),
            IntroBlobSpec(spectrum[0], Alignment.BottomEnd, 350.dp, (-72).dp, (-56).dp),
        )
    }

    // --- Animation state -----------------------------------------------------------------------
    val blobAlpha = remember { Animatable(if (reducedMotion) 0.72f else 0f) }
    val blobDrift = remember { Animatable(0f) }

    val logoScale = remember { Animatable(0f) }
    val logoRotation = remember { Animatable(-180f) }
    val logoOffsetY = remember { Animatable(0f) }
    val kickerAlpha = remember { Animatable(0f) }
    val introGroupAlpha = remember { Animatable(if (reducedMotion) 0f else 1f) }

    val letterOffsetY = remember { List(IntroTitleWord.length) { Animatable(80f) } }
    val letterAlpha = remember { List(IntroTitleWord.length) { Animatable(0f) } }
    val letterColor = remember { List(IntroTitleWord.length) { ColorAnimatable(Color.White) } }

    val stripeScaleY = remember { List(wipeColors.size) { Animatable(0f) } }
    val stripeOriginBottom = remember { List(wipeColors.size) { mutableStateOf(true) } }

    val styleOffsetY = remember { List(styleCards.size) { Animatable(120f) } }
    val styleAlpha = remember { List(styleCards.size) { Animatable(0f) } }
    val styleRotation = remember {
        List(styleCards.size) { idx ->
            Animatable((idx - (styleCards.size - 1) / 2f) * 8f)
        }
    }
    val styleScale = remember { List(styleCards.size) { Animatable(1f) } }

    val newsOffsetX = remember(newItems.size) {
        List(newItems.size) { Animatable(if (reducedMotion) 0f else -40f) }
    }
    val newsAlpha = remember(newItems.size) {
        List(newItems.size) { Animatable(if (reducedMotion) 1f else 0f) }
    }
    val ctaOffsetY = remember { Animatable(if (reducedMotion) 0f else 20f) }
    val ctaAlpha = remember { Animatable(if (reducedMotion) 1f else 0f) }
    val creditAlpha = remember { Animatable(if (reducedMotion) 1f else 0f) }

    BoxWithConstraints(
        modifier = Modifier
            .fillMaxSize()
            .background(IntroStageBg)
            .semantics { contentDescription = "Novedades: Colorful" }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClickLabel = "Saltar",
            ) { finishOnce() },
    ) {
        val stageWidth = maxWidth
        val stageHeightPx = with(density) { maxHeight.toPx().coerceAtLeast(600f) }
        val isWide = stageWidth >= 560.dp

        LaunchedEffect(reducedMotion, stageHeightPx, newItems.size) {
            if (reducedMotion) {
                blobAlpha.snapTo(0.72f)
                blobDrift.snapTo(0f)
                introGroupAlpha.snapTo(0f)
                stripeScaleY.forEach { it.snapTo(0f) }
                styleAlpha.forEach { it.snapTo(0f) }
                newsOffsetX.forEach { it.snapTo(0f) }
                newsAlpha.forEach { it.snapTo(1f) }
                ctaOffsetY.snapTo(0f)
                ctaAlpha.snapTo(1f)
                creditAlpha.snapTo(1f)
                return@LaunchedEffect
            }

            // 1. Logo spins in with a bounce while the blobs fade in and drift (0.0 s).
            launch { logoScale.animateTo(1f, tween(900, easing = BackOut)) }
            launch { logoRotation.animateTo(0f, tween(900, easing = BackOut)) }
            launch {
                delay(200)
                launch { blobAlpha.animateTo(1f, tween(1400, easing = Power3Out)) }
                launch { blobDrift.animateTo(1f, tween(11_000, easing = InOutCubic)) }
            }

            // 2. Logo rises (1.9 s); «Colorful» enters letter by letter (2.3 s) and paints (3.4 s).
            launch {
                delay(1900)
                launch { logoOffsetY.animateTo(-stageHeightPx * 0.28f, tween(700, easing = InOutCubic)) }
                launch { logoScale.animateTo(0.45f, tween(700, easing = InOutCubic)) }
            }
            for (i in IntroTitleWord.indices) {
                launch {
                    delay(2300L + i * 60L)
                    launch { letterOffsetY[i].animateTo(0f, tween(600, easing = BackOut)) }
                    launch { letterAlpha[i].animateTo(1f, tween(600, easing = Power3Out)) }
                }
                launch {
                    delay(3400L + i * 80L)
                    letterColor[i].animateTo(spectrum[(i * 3) % spectrum.size], tween(350))
                }
            }
            launch {
                delay(2800)
                kickerAlpha.animateTo(0.85f, tween(500, easing = Power3Out))
            }

            // 3. Colour wipe of 4 vertical stripes (4.6 s); intro group exits at 5.2 s underneath.
            for (i in wipeColors.indices) {
                launch {
                    delay(4600L + i * 70L)
                    stripeOriginBottom[i].value = true
                    stripeScaleY[i].animateTo(1f, tween(495, easing = EaseInCubic))
                    delay(110)
                    stripeOriginBottom[i].value = false
                    stripeScaleY[i].animateTo(0f, tween(495, easing = Power3Out))
                }
            }
            launch {
                delay(5200)
                introGroupAlpha.animateTo(0f, tween(50, easing = Power3Out))
            }

            // 4. Coloured style cards fan in (6.0 s), highlight active style (7.6 s), exit (8.5 s).
            for (i in styleCards.indices) {
                val cardId = styleCards[i].id
                launch {
                    delay(6000L + i * 100L)
                    launch { styleOffsetY[i].animateTo(0f, tween(800, easing = BackOut)) }
                    launch { styleAlpha[i].animateTo(1f, tween(500, easing = Power3Out)) }
                    launch { styleRotation[i].animateTo(0f, tween(800, easing = BackOut)) }
                }
                launch {
                    delay(7600)
                    val targetScale = if (cardId == highlightedStyle) 1.12f else 0.92f
                    styleScale[i].animateTo(targetScale, tween(400, easing = Power3Out))
                }
                launch {
                    delay(8500L + i * 60L)
                    launch { styleOffsetY[i].animateTo(-60f, tween(500, easing = EaseInCubic)) }
                    launch { styleAlpha[i].animateTo(0f, tween(500, easing = EaseInCubic)) }
                }
            }

            // 5. Release highlights enter with a stagger (9.2 s), then CTA and credit appear.
            for (i in newItems.indices) {
                launch {
                    delay(9200L + i * 150L)
                    launch { newsOffsetX[i].animateTo(0f, tween(600, easing = Power3Out)) }
                    launch { newsAlpha[i].animateTo(1f, tween(600, easing = Power3Out)) }
                }
            }
            val ctaDelay = 9900L + newItems.size * 150L
            launch {
                delay(ctaDelay)
                launch { ctaOffsetY.animateTo(0f, tween(500, easing = BackOut)) }
                launch { ctaAlpha.animateTo(1f, tween(500, easing = Power3Out)) }
            }
            launch {
                delay(10_400L + newItems.size * 150L)
                creditAlpha.animateTo(1f, tween(500, easing = Power3Out))
            }
        }

        // Layer 1: Drifting soft colour blobs.
        Box(
            modifier = Modifier
                .fillMaxSize()
                .clearAndSetSemantics {},
        ) {
            blobs.forEach { blob ->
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
                            alpha = blobAlpha.value
                            val p = blobDrift.value
                            translationX = blob.driftX.toPx() * p
                            translationY = blob.driftY.toPx() * p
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

        // Layer 2: Logo, kicker, and «Colorful» wordmark.
        Box(
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer { alpha = introGroupAlpha.value },
            contentAlignment = Alignment.Center,
        ) {
            Box(
                modifier = Modifier
                    .size(if (isWide) 128.dp else 108.dp)
                    .graphicsLayer {
                        val s = logoScale.value
                        scaleX = s
                        scaleY = s
                        rotationZ = logoRotation.value
                        translationY = logoOffsetY.value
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
                Text(
                    text = "Novedades · Openfy ${release.version}",
                    color = IntroKickerInk,
                    style = MaterialTheme.typography.labelLarge.copy(
                        fontSize = 14.sp,
                        letterSpacing = 1.2.sp,
                        fontWeight = FontWeight.Medium,
                    ),
                    modifier = Modifier.graphicsLayer { alpha = kickerAlpha.value },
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
                        Text(
                            text = ch.toString(),
                            color = letterColor[index].value,
                            style = MaterialTheme.typography.displayLarge.copy(
                                fontSize = wordFontSize,
                                fontWeight = FontWeight.Bold,
                                letterSpacing = (-1.5).sp,
                                lineHeight = wordFontSize * 1.05f,
                            ),
                            modifier = Modifier.graphicsLayer {
                                translationY = letterOffsetY[index].value.dp.toPx()
                                alpha = letterAlpha[index].value
                            },
                        )
                    }
                }
            }
        }

        // Layer 3: Coloured style cards (Glass, Clay, Minimal, Material 3).
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 20.dp),
            contentAlignment = Alignment.Center,
        ) {
            if (isWide) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(18.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    styleCards.forEachIndexed { index, card ->
                        IntroStyleCard(
                            card = card,
                            highlighted = card.id == highlightedStyle,
                            width = 138.dp,
                            height = 188.dp,
                            offsetY = { styleOffsetY[index].value },
                            alphaProvider = { styleAlpha[index].value },
                            rotationProvider = { styleRotation[index].value },
                            scaleProvider = { styleScale[index].value },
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
                                        highlighted = card.id == highlightedStyle,
                                        width = cardWidth,
                                        height = 132.dp,
                                        offsetY = { styleOffsetY[index].value },
                                        alphaProvider = { styleAlpha[index].value },
                                        rotationProvider = { styleRotation[index].value },
                                        scaleProvider = { styleScale[index].value },
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }

        // Layer 4: Final frame — 3 «Nuevo» items, «Explorar Colorful» CTA, and credit line.
        Box(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(top = 64.dp, bottom = 24.dp, start = 20.dp, end = 20.dp),
            contentAlignment = Alignment.Center,
        ) {
            Column(
                modifier = Modifier
                    .widthIn(max = 480.dp)
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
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
                    val iconTint = if (swatch.luminance() > 0.36f) IntroCtaInk else Color.White
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .graphicsLayer {
                                translationX = newsOffsetX[index].value.dp.toPx()
                                alpha = newsAlpha[index].value
                            }
                            .clip(RoundedCornerShape(16.dp))
                            .background(IntroCardBg)
                            .border(1.dp, IntroCardBorder, RoundedCornerShape(16.dp))
                            .padding(16.dp),
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                        verticalAlignment = Alignment.Top,
                    ) {
                        Box(
                            modifier = Modifier
                                .size(40.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(swatch),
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
                        .graphicsLayer {
                            translationY = ctaOffsetY.value.dp.toPx()
                            alpha = ctaAlpha.value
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
                        .graphicsLayer { alpha = creditAlpha.value },
                )
            }
        }

        // Layer 5: 4-stripe colour wipe transition.
        Row(
            modifier = Modifier
                .fillMaxSize()
                .clearAndSetSemantics {},
        ) {
            wipeColors.forEachIndexed { index, stripeColor ->
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxHeight()
                        .graphicsLayer {
                            scaleY = stripeScaleY[index].value
                            transformOrigin = if (stripeOriginBottom[index].value) {
                                TransformOrigin(0.5f, 1f)
                            } else {
                                TransformOrigin(0.5f, 0f)
                            }
                        }
                        .background(stripeColor),
                )
            }
        }

        // Layer 6: Top-end «Saltar» button (48 dp minimum target).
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

@Composable
private fun IntroStyleCard(
    card: IntroStyleCardData,
    highlighted: Boolean,
    width: Dp,
    height: Dp,
    offsetY: () -> Float,
    alphaProvider: () -> Float,
    rotationProvider: () -> Float,
    scaleProvider: () -> Float,
) {
    val shape = RoundedCornerShape(22.dp)
    val borderStroke = if (highlighted) {
        BorderStroke(1.5.dp, card.accent.copy(alpha = 0.85f))
    } else {
        BorderStroke(1.dp, card.border)
    }
    Box(
        modifier = Modifier
            .width(width)
            .height(height)
            .graphicsLayer {
                translationY = offsetY().dp.toPx()
                alpha = alphaProvider()
                rotationZ = rotationProvider()
                val s = scaleProvider()
                scaleX = s
                scaleY = s
            }
            .clip(shape)
            .background(
                Brush.linearGradient(
                    0f to card.accent.copy(alpha = 0.65f),
                    0.52f to card.bg,
                    1f to card.bg,
                ),
            )
            .border(borderStroke, shape)
            .padding(16.dp),
    ) {
        Box(
            modifier = Modifier
                .align(Alignment.TopStart)
                .size(14.dp)
                .clip(CircleShape)
                .background(card.accent),
        )
        Text(
            text = card.name,
            color = card.text,
            style = MaterialTheme.typography.titleMedium.copy(
                fontSize = 18.sp,
                fontWeight = FontWeight.SemiBold,
            ),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.align(Alignment.BottomStart),
        )
    }
}

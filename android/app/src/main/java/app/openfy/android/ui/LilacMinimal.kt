package app.openfy.android.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.IndicationNodeFactory
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CheckboxColors
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextFieldColors
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorProducer
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.node.CompositionLocalConsumerModifierNode
import androidx.compose.ui.node.DelegatableNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.currentValueOf
import androidx.compose.ui.node.invalidateDraw
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.intl.Locale
import androidx.compose.ui.text.intl.LocaleList
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

// Companion Lila Minimal tokens and helpers matching shared/themes/lilac-minimal.json and the F1 spec
// without modifying ThemesGenerated.kt or fixed tinted-page constants.
internal val MinimalControlRadius = 4.dp
internal val MinimalPanelRadius = 8.dp
internal val MinimalControlShape = RoundedCornerShape(MinimalControlRadius)
internal val MinimalPanelShape = RoundedCornerShape(MinimalPanelRadius)
internal val MinimalSheetShape = RoundedCornerShape(topStart = MinimalPanelRadius, topEnd = MinimalPanelRadius)
internal val MinimalDialogShape = RoundedCornerShape(MinimalPanelRadius)

// Fixed constants for tinted album/artist pages (spec principles 7 & 9).
internal val MinimalTintedLine = Color(0x1fffffff)
internal val MinimalTintedControlBorder = Color(0x73ffffff)
internal val MinimalTintedPressedBorder = TintedPageText
internal val MinimalTintedPressedFill = Color(0x24ffffff)

internal const val MinimalQuietMotionMs = 140

internal enum class HairlineEdge { Top, Bottom, Start, End }

internal val lilacMinimalDarkTheme by lazy {
    val derived = Palette.derive(ThemeMinimal, ModeDark, Palette.LILAC_SEED)
    val tokens = openfyStyleTokensFromPalette(OpenfyThemeStyle.Minimal, dark = true, derived.tokens)
    ResolvedTheme(
        colors = LilacMinimalDark,
        scheme = openfyColorScheme(LilacMinimalDark, dark = true, style = OpenfyThemeStyle.Minimal, tokens = tokens),
        dark = true,
        material = false,
        liquid = false,
        style = OpenfyThemeStyle.Minimal,
        tokens = tokens,
        darkColors = LilacMinimalDark,
        darkTokens = tokens,
    )
}

internal fun isMinimal(style: OpenfyThemeStyle): Boolean = style == OpenfyThemeStyle.Minimal

internal fun isMinimalTheme(style: OpenfyThemeStyle): Boolean = isMinimal(style)

/**
 * >= 3:1 boundary colour for interactive controls in Minimal.
 * Selected state uses ink (`chipSelected` == `colors.text`) strictly as a border colour, never as a fill.
 * On tinted pages, pressed controls step up to `#F4F4F5` so contrast stays >= 3:1 over the pressed fill.
 */
internal fun minimalControlBorder(
    colors: OpenfyColors,
    tokens: OpenfyStyleTokens,
    tinted: Boolean = false,
    pressed: Boolean = false,
    selected: Boolean = false
): Color = when {
    tinted && (pressed || selected) -> MinimalTintedPressedBorder
    tinted -> MinimalTintedControlBorder
    selected -> colors.text
    else -> minimalControlBorderColor(tokens)
}

/** Decorative region separator colour (never used as the sole boundary of a control, never placed on raised). */
internal fun minimalRegionLineColor(colors: OpenfyColors, tinted: Boolean = false): Color =
    if (tinted) MinimalTintedLine else colors.line

internal fun minimalAccentColor(
    colors: OpenfyColors,
    darkColors: OpenfyColors = LilacMinimalDark,
    tinted: Boolean = false
): Color = if (tinted) darkColors.accent else colors.accent

internal fun minimalOnAccentColor(
    colors: OpenfyColors,
    darkColors: OpenfyColors = LilacMinimalDark,
    tinted: Boolean = false
): Color = if (tinted) darkColors.onAccent else colors.onAccent

internal fun minimalAccentPressedColor(
    tokens: OpenfyStyleTokens,
    darkTokens: OpenfyStyleTokens = defaultStyleTokens(OpenfyThemeStyle.Minimal, dark = true, LilacMinimalDark),
    tinted: Boolean = false
): Color = if (tinted) darkTokens.accentPressed else tokens.accentPressed

internal fun minimalFocusColor(
    colors: OpenfyColors,
    darkColors: OpenfyColors = LilacMinimalDark,
    tinted: Boolean = false
): Color = if (tinted) darkColors.focus else colors.focus

internal fun minimalArtworkFallbackColor(tokens: OpenfyStyleTokens): Color = tokens.artworkFallback

internal fun minimalPressedBackground(colors: OpenfyColors, tinted: Boolean = false): Color =
    if (tinted) MinimalTintedPressedFill else colors.raised

internal fun minimalScrimColor(colors: OpenfyColors): Color = colors.scrim

/**
 * Minimal responsive grid rule (spec & F1 critique #17):
 * 2x2 only when each card is at least 160 dp wide and fontScale <= 1.3; otherwise single column.
 */
internal fun minimalSingleColumn(
    availableWidth: Dp,
    fontScale: Float,
    spacing: Dp = 12.dp
): Boolean = fontScale > 1.3f || (availableWidth - spacing) / 2 < 160.dp

internal fun minimalLocaleTag(locale: String): String =
    if (locale.startsWith("en", ignoreCase = true)) "en" else "es"

internal fun TextStyle.minimalWrapping(locale: String = "es"): TextStyle =
    copy(hyphens = Hyphens.Auto, localeList = LocaleList(Locale(minimalLocaleTag(locale))))

/** Exact 1 physical pixel expressed as Dp (never 0.5.dp, and never 0-height Dp.Hairline in layout). */
@Composable
internal fun minimalHairlineDp(): Dp = with(LocalDensity.current) { 1.toDp() }

/**
 * Draws crisp 1 physical pixel region hairlines along the requested [edges] without adding elevation
 * or blurring at fractional DPI scales.
 */
internal fun Modifier.openfyHairline(
    color: Color,
    vararg edges: HairlineEdge = arrayOf(HairlineEdge.Bottom)
): Modifier = this.drawWithContent {
    drawContent()
    if (edges.isEmpty() || size.width <= 0f || size.height <= 0f) return@drawWithContent
    val strokePx = 1f
    val half = 0.5f
    val rtl = layoutDirection == LayoutDirection.Rtl
    for (edge in edges) {
        when (edge) {
            HairlineEdge.Top -> drawLine(color, Offset(0f, half), Offset(size.width, half), strokeWidth = strokePx)
            HairlineEdge.Bottom -> drawLine(color, Offset(0f, size.height - half), Offset(size.width, size.height - half), strokeWidth = strokePx)
            HairlineEdge.Start -> {
                val x = if (rtl) size.width - half else half
                drawLine(color, Offset(x, 0f), Offset(x, size.height), strokeWidth = strokePx)
            }
            HairlineEdge.End -> {
                val x = if (rtl) half else size.width - half
                drawLine(color, Offset(x, 0f), Offset(x, size.height), strokeWidth = strokePx)
            }
        }
    }
}

/** 1 physical pixel horizontal region separator for flat Minimal layouts. */
@Composable
internal fun MinimalHairlineDivider(
    color: Color = OpenfyTheme.colors.line,
    modifier: Modifier = Modifier
) {
    Box(
        modifier
            .fillMaxWidth()
            .height(minimalHairlineDp())
            .background(color)
    )
}

/** Draws a >= 3:1 control outline along the rounded top edge of a Minimal bottom sheet. */
internal fun Modifier.minimalSheetTopBorder(
    color: Color,
    cornerRadius: Dp = MinimalPanelRadius,
    strokeWidth: Dp = 1.dp
): Modifier = this.drawWithContent {
    drawContent()
    val w = size.width
    val h = size.height
    if (w <= 0f || h <= 0f) return@drawWithContent
    val strokePx = strokeWidth.toPx().coerceAtLeast(1f)
    val half = strokePx / 2f
    val r = cornerRadius.toPx().coerceAtMost(minOf(w / 2f, h))
    val path = Path().apply {
        moveTo(half, r)
        if (r > 0f) {
            arcTo(
                rect = androidx.compose.ui.geometry.Rect(half, half, r * 2f - half, r * 2f - half),
                startAngleDegrees = 180f,
                sweepAngleDegrees = 90f,
                forceMoveTo = false
            )
            lineTo(w - r, half)
            arcTo(
                rect = androidx.compose.ui.geometry.Rect(w - r * 2f + half, half, w - half, r * 2f - half),
                startAngleDegrees = 270f,
                sweepAngleDegrees = 90f,
                forceMoveTo = false
            )
        } else {
            lineTo(w - half, half)
        }
    }
    drawPath(path, color = color, style = Stroke(width = strokePx))
}

/** >= 3:1 control outline helper for Lila Minimal interactive controls. */
internal fun Modifier.minimalOutline(
    shape: Shape = MinimalControlShape,
    color: Color,
    width: Dp = 1.dp
): Modifier = this.border(width, color, shape)

/**
 * Solid 2 dp keyboard focus ring with zero shadow.
 * [inward] = true draws inside bounds (`-2.dp`) for rows, grid cells and navigation items so LazyColumn
 * and clipped containers never clip the ring; [inward] = false draws outward (`+2.dp`) for standalone controls.
 */
internal fun Modifier.minimalFocusRing(
    shape: Shape = MinimalControlShape,
    inward: Boolean = false,
    tinted: Boolean = false,
    colorOverride: Color? = null
): Modifier = composed {
    val colors = OpenfyTheme.colors
    val ringColor = colorOverride ?: minimalFocusColor(colors, OpenfyTheme.darkColors, tinted)
    var focused by remember { mutableStateOf(false) }
    this
        .onFocusChanged { focused = it.isFocused }
        .drawWithContent {
            drawContent()
            if (focused && size.width > 0f && size.height > 0f) {
                val strokePx = 2.dp.toPx()
                val offsetPx = if (inward) -(strokePx / 2f) else 2.dp.toPx() + strokePx / 2f
                val outlineW = (size.width + offsetPx * 2f).coerceAtLeast(0f)
                val outlineH = (size.height + offsetPx * 2f).coerceAtLeast(0f)
                if (outlineW > 0f && outlineH > 0f) {
                    val outline = shape.createOutline(Size(outlineW, outlineH), layoutDirection, this)
                    translate(left = -offsetPx, top = -offsetPx) {
                        drawOutline(outline, color = ringColor, style = Stroke(width = strokePx))
                    }
                }
            }
        }
}

/** Static crisp 3-bar equalizer cue for active rows in Lila Minimal when motion is off or paused. */
@Composable
internal fun MinimalEqualizerStatic(
    color: Color,
    modifier: Modifier = Modifier
) {
    androidx.compose.foundation.Canvas(modifier) {
        val barW = (size.width * 0.22f).coerceAtLeast(1.5f)
        val gap = (size.width - barW * 3f) / 2f
        val heights = floatArrayOf(0.55f, 1.0f, 0.72f)
        for (i in 0..2) {
            val h = (size.height * heights[i]).coerceAtLeast(barW)
            drawRect(
                color = color,
                topLeft = Offset(i * (barW + gap), size.height - h),
                size = Size(barW, h)
            )
        }
    }
}

/**
 * Flat 2 dp start-edge vertical accent bar for active track rows in Lila Minimal (zero fill/elevation).
 */
internal fun Modifier.minimalActiveBar(
    color: Color,
    active: Boolean,
    width: Dp = 2.dp,
    verticalInset: Dp = 6.dp
): Modifier = if (!active) this else this.drawWithContent {
    drawContent()
    val barW = width.toPx()
    val inset = verticalInset.toPx().coerceAtMost(size.height / 3f)
    val barH = (size.height - inset * 2f).coerceAtLeast(0f)
    val x = if (layoutDirection == LayoutDirection.Rtl) size.width - barW else 0f
    if (barH > 0f) {
        drawRect(color, topLeft = Offset(x, inset), size = Size(barW, barH))
    }
}

/**
 * Quiet draw-phase flat pressed indication driven by the clickable's [InteractionSource]:
 * swaps background to `raised` (or +14% white on tints) over 140 ms with zero scale and zero shadow.
 * When [outlined] and [tinted] are true, the outline steps up to `#F4F4F5` while pressed to stay >= 3:1.
 * Observing [PressInteraction] natively respects scrollable tap delays and child button consumption,
 * and detaching/recycling a row resets press progress to 0.
 */
internal fun minimalPressIndication(
    shape: Shape = MinimalControlShape,
    tinted: Boolean = false,
    outlined: Boolean = false
): IndicationNodeFactory = MinimalPressIndication(shape, tinted, outlined)

private data class MinimalPressIndication(
    private val shape: Shape,
    private val tinted: Boolean,
    private val outlined: Boolean
) : IndicationNodeFactory {
    override fun create(interactionSource: InteractionSource): DelegatableNode =
        MinimalPressNode(interactionSource, shape, tinted, outlined)
}

private class MinimalPressNode(
    private val interactionSource: InteractionSource,
    private val shape: Shape,
    private val tinted: Boolean,
    private val outlined: Boolean
) : Modifier.Node(),
    CompositionLocalConsumerModifierNode,
    DrawModifierNode {

    private var pressProgress = Animatable(0f)
    private var collectJob: Job? = null
    private var pressJob: Job? = null
    private var pressCount = 0
    private var isPressed = false
    private var cachedSize = Size.Unspecified
    private var cachedDir = LayoutDirection.Ltr
    private var cachedOutline: Outline? = null

    override fun onAttach() {
        resetState(invalidate = false)
        collectJob = coroutineScope.launch {
            interactionSource.interactions.collect { interaction ->
                when (interaction) {
                    is PressInteraction.Press -> pressCount++
                    is PressInteraction.Release, is PressInteraction.Cancel ->
                        pressCount = (pressCount - 1).coerceAtLeast(0)
                }
                val nowPressed = pressCount > 0
                if (nowPressed != isPressed) {
                    isPressed = nowPressed
                    animateTo(if (isPressed) 1f else 0f)
                }
            }
        }
    }

    override fun onDetach() {
        resetState(invalidate = false)
    }

    override fun onReset() {
        resetState(invalidate = isAttached)
    }

    private fun resetState(invalidate: Boolean) {
        collectJob?.cancel()
        collectJob = null
        pressJob?.cancel()
        pressJob = null
        pressCount = 0
        isPressed = false
        pressProgress = Animatable(0f)
        cachedSize = Size.Unspecified
        cachedOutline = null
        if (invalidate) invalidateDraw()
    }

    private fun animateTo(target: Float) {
        if (!isAttached) return
        val reduced = currentValueOf(LocalReducedMotion) || !currentValueOf(LocalMotionUiConfig).active
        pressJob?.cancel()
        pressJob = coroutineScope.launch {
            if (reduced) {
                pressProgress.snapTo(target)
            } else {
                pressProgress.animateTo(target, tween(MinimalQuietMotionMs))
            }
            invalidateDraw()
        }
    }

    override fun ContentDrawScope.draw() {
        val p = pressProgress.value.coerceIn(0f, 1f)
        if (p > 0.01f && size.width > 0f && size.height > 0f) {
            if (cachedSize != size || cachedDir != layoutDirection) {
                cachedSize = size
                cachedDir = layoutDirection
                cachedOutline = shape.createOutline(size, layoutDirection, this)
            }
            val outline = cachedOutline
            if (outline != null) {
                val colors = currentValueOf(LocalOpenfyColors)
                val fill = minimalPressedBackground(colors, tinted)
                drawOutline(outline, color = fill, alpha = p)
                drawContent()
                if (outlined && tinted) {
                    drawOutline(
                        outline,
                        color = MinimalTintedPressedBorder,
                        style = Stroke(width = 1.dp.toPx()),
                        alpha = p
                    )
                }
                return
            }
        }
        drawContent()
    }
}

@Composable
internal fun MinimalPrimaryButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    tinted: Boolean = false,
    contentPadding: PaddingValues = PaddingValues(horizontal = 20.dp, vertical = 12.dp),
    content: @Composable RowScope.() -> Unit
) {
    val colors = OpenfyTheme.colors
    val tokens = OpenfyTheme.tokens
    val darkColors = OpenfyTheme.darkColors
    val darkTokens = OpenfyTheme.darkTokens
    val reduced = LocalReducedMotion.current || !LocalMotionUiConfig.current.active
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()
    val targetBg = when {
        !enabled -> if (tinted) MinimalTintedLine else colors.raised
        pressed -> minimalAccentPressedColor(tokens, darkTokens, tinted)
        else -> minimalAccentColor(colors, darkColors, tinted)
    }
    val containerColor by animateColorAsState(
        targetBg,
        if (reduced) snap() else tween(MinimalQuietMotionMs),
        label = "minimalPrimaryBg"
    )
    val contentColor = when {
        !enabled -> if (tinted) TintedPageText.copy(alpha = 0.50f) else colors.textMuted
        else -> minimalOnAccentColor(colors, darkColors, tinted)
    }
    Button(
        onClick = onClick,
        enabled = enabled,
        shape = MinimalControlShape,
        elevation = ButtonDefaults.buttonElevation(0.dp, 0.dp, 0.dp, 0.dp, 0.dp),
        interactionSource = interactionSource,
        colors = ButtonDefaults.buttonColors(
            containerColor = containerColor,
            contentColor = contentColor,
            disabledContainerColor = if (tinted) MinimalTintedLine else colors.raised,
            disabledContentColor = if (tinted) TintedPageText.copy(alpha = 0.50f) else colors.textMuted
        ),
        contentPadding = contentPadding,
        modifier = modifier
            .heightIn(min = 48.dp)
            .minimalFocusRing(MinimalControlShape, inward = false, tinted = tinted),
        content = content
    )
}

@Composable
internal fun MinimalSecondaryButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    tinted: Boolean = false,
    selected: Boolean = false,
    contentPadding: PaddingValues = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
    content: @Composable RowScope.() -> Unit
) {
    val colors = OpenfyTheme.colors
    val tokens = OpenfyTheme.tokens
    val reduced = LocalReducedMotion.current || !LocalMotionUiConfig.current.active
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()
    val targetBg = if (pressed && enabled) minimalPressedBackground(colors, tinted) else Color.Transparent
    val bg by animateColorAsState(
        targetBg,
        if (reduced) snap() else tween(MinimalQuietMotionMs),
        label = "minimalSecondaryBg"
    )
    val borderColor = if (enabled) {
        minimalControlBorder(colors, tokens, tinted = tinted, pressed = pressed, selected = selected)
    } else {
        if (tinted) MinimalTintedLine else colors.line
    }
    val textColor = when {
        !enabled -> if (tinted) TintedPageText.copy(alpha = 0.45f) else colors.textMuted
        tinted -> TintedPageText
        else -> colors.text
    }
    Button(
        onClick = onClick,
        enabled = enabled,
        shape = MinimalControlShape,
        elevation = ButtonDefaults.buttonElevation(0.dp, 0.dp, 0.dp, 0.dp, 0.dp),
        border = BorderStroke(1.dp, borderColor),
        interactionSource = interactionSource,
        colors = ButtonDefaults.buttonColors(
            containerColor = bg,
            contentColor = textColor,
            disabledContainerColor = Color.Transparent,
            disabledContentColor = textColor
        ),
        contentPadding = contentPadding,
        modifier = modifier
            .heightIn(min = 48.dp)
            .minimalFocusRing(MinimalControlShape, inward = false, tinted = tinted),
        content = content
    )
}

@Composable
internal fun MinimalIconButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    tinted: Boolean = false,
    outlined: Boolean = true,
    boxSize: Dp = 40.dp,
    iconSize: Dp = 20.dp,
    tintOverride: Color? = null
) {
    val colors = OpenfyTheme.colors
    val tokens = OpenfyTheme.tokens
    val reduced = LocalReducedMotion.current || !LocalMotionUiConfig.current.active
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()
    val bg by animateColorAsState(
        if (pressed && enabled) minimalPressedBackground(colors, tinted) else Color.Transparent,
        if (reduced) snap() else tween(MinimalQuietMotionMs),
        label = "minimalIconBg"
    )
    val borderColor = when {
        !outlined -> Color.Transparent
        !enabled -> if (tinted) MinimalTintedLine else colors.line
        else -> minimalControlBorder(colors, tokens, tinted = tinted, pressed = pressed)
    }
    val iconTint = when {
        tintOverride != null && enabled -> tintOverride
        !enabled -> if (tinted) TintedPageText.copy(alpha = 0.45f) else colors.textMuted
        tinted -> TintedPageText
        else -> colors.text
    }
    Box(
        modifier = modifier
            .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
            .minimalFocusRing(MinimalControlShape, inward = false, tinted = tinted)
            .clickable(
                interactionSource = interactionSource,
                indication = null,
                enabled = enabled,
                role = Role.Button,
                onClick = onClick
            )
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center
    ) {
        Box(
            Modifier
                .size(boxSize)
                .clip(MinimalControlShape)
                .background(bg, MinimalControlShape)
                .then(if (outlined) Modifier.border(1.dp, borderColor, MinimalControlShape) else Modifier),
            contentAlignment = Alignment.Center
        ) {
            Icon(icon, contentDescription = null, tint = iconTint, modifier = Modifier.size(iconSize))
        }
    }
}

@Composable
internal fun MinimalChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = OpenfyTheme.colors
    val tokens = OpenfyTheme.tokens
    val strings = LocalStrings.current
    val reduced = LocalReducedMotion.current || !LocalMotionUiConfig.current.active
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()
    val bg by animateColorAsState(
        if (pressed) colors.raised else Color.Transparent,
        if (reduced) snap() else tween(MinimalQuietMotionMs),
        label = "minimalChipBg"
    )
    // Spec & F1 critique #13: chipSelected (`colors.text`) is strictly a BORDER colour, never a fill.
    val borderColor = minimalControlBorder(colors, tokens, selected = selected)
    val borderWidth = if (selected) 1.5.dp else 1.dp
    Box(
        modifier
            .heightIn(min = 48.dp)
            .widthIn(min = 48.dp)
            .minimalFocusRing(MinimalControlShape, inward = false)
            .selectable(
                selected = selected,
                interactionSource = interactionSource,
                indication = null,
                role = Role.Tab,
                onClick = onClick
            ),
        contentAlignment = Alignment.Center
    ) {
        Row(
            Modifier
                .heightIn(min = 38.dp)
                .clip(MinimalControlShape)
                .background(bg, MinimalControlShape)
                .border(borderWidth, borderColor, MinimalControlShape)
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            if (selected) {
                Box(Modifier.size(5.dp).background(colors.text))
            }
            Text(
                label,
                color = colors.text,
                style = MaterialTheme.typography.labelMedium.copy(
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal
                ).minimalWrapping(strings.locale),
            )
        }
    }
}

@Composable
internal fun MinimalSwitchRow(
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    subtitle: String? = null,
    modifier: Modifier = Modifier
) {
    val colors = OpenfyTheme.colors
    val tokens = OpenfyTheme.tokens
    val strings = LocalStrings.current
    val reduced = LocalReducedMotion.current || !LocalMotionUiConfig.current.active
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()
    val rowBg by animateColorAsState(
        if (pressed) colors.raised else Color.Transparent,
        if (reduced) snap() else tween(MinimalQuietMotionMs),
        label = "minimalSwitchRowBg"
    )
    val trackBg by animateColorAsState(
        if (checked) colors.text else colors.surface,
        if (reduced) snap() else tween(MinimalQuietMotionMs),
        label = "minimalSwitchTrack"
    )
    val trackBorder = if (checked) colors.text else minimalControlBorderColor(tokens)
    val thumbColor = if (checked) colors.surface else colors.textMuted
    Row(
        modifier
            .fillMaxWidth()
            .heightIn(min = 52.dp)
            .clip(MinimalControlShape)
            .background(rowBg)
            .minimalFocusRing(MinimalControlShape, inward = true)
            .toggleable(
                value = checked,
                interactionSource = interactionSource,
                indication = null,
                role = Role.Switch,
                onValueChange = onCheckedChange
            )
            .padding(vertical = 8.dp, horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                title,
                color = colors.text,
                style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Normal)
                    .minimalWrapping(strings.locale)
            )
            if (subtitle != null) {
                Text(
                    subtitle,
                    color = colors.textMuted,
                    style = MaterialTheme.typography.bodySmall.minimalWrapping(strings.locale)
                )
            }
        }
        // Flat rectangular 4 dp switch with >= 3:1 off-state outline and ink active fill (no decorative lilac).
        Box(
            Modifier
                .size(width = 44.dp, height = 24.dp)
                .clip(MinimalControlShape)
                .background(trackBg, MinimalControlShape)
                .border(1.dp, trackBorder, MinimalControlShape)
                .padding(3.dp),
            contentAlignment = if (checked) Alignment.CenterEnd else Alignment.CenterStart
        ) {
            Box(
                Modifier
                    .size(16.dp)
                    .background(thumbColor, RoundedCornerShape(2.dp))
            )
        }
    }
}

@Composable
internal fun minimalTextFieldColors(
    colors: OpenfyColors,
    tokens: OpenfyStyleTokens = OpenfyTheme.tokens
): TextFieldColors =
    OutlinedTextFieldDefaults.colors(
        focusedTextColor = colors.text,
        unfocusedTextColor = colors.text,
        focusedContainerColor = colors.surface,
        unfocusedContainerColor = colors.surface,
        focusedBorderColor = colors.focus,
        unfocusedBorderColor = minimalControlBorderColor(tokens),
        focusedLabelColor = colors.text,
        unfocusedLabelColor = colors.textMuted,
        cursorColor = colors.accent
    )

@Composable
internal fun minimalCheckboxColors(
    colors: OpenfyColors,
    tokens: OpenfyStyleTokens = OpenfyTheme.tokens
): CheckboxColors =
    CheckboxDefaults.colors(
        checkedColor = colors.text,
        checkmarkColor = colors.surface,
        uncheckedColor = minimalControlBorderColor(tokens)
    )

/**
 * Full-width docked Minimal bottom navigation bar (zero margin, radius, elevation or pill indicator).
 * Takes the tinted chrome surface flat on album/artist pages.
 */
@Composable
internal fun MinimalBottomBar(
    tab: Int,
    selectTab: (Int) -> Unit,
    chromeSurface: State<Color>,
    chromeMuted: State<Color>,
    isTintedPage: Boolean
) {
    val destinations = DockTab.entries
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val darkColors = OpenfyTheme.darkColors
    val motion = LocalMotionUiConfig.current
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val layoutDirection = LocalLayoutDirection.current
    val topLine = minimalRegionLineColor(colors, isTintedPage)
    val accent = minimalAccentColor(colors, darkColors, isTintedPage)
    val activeInk = if (isTintedPage) TintedPageText else colors.text
    val baseTextStyle = LocalTextStyle.current
    val slidingIndicator = motion.indicatorVariant == MotionIndicatorVariant.Minimal
    val barPosition = remember { Animatable(tab.toFloat()) }
    var isDragging by remember { mutableStateOf(false) }

    LaunchedEffect(tab, slidingIndicator) {
        if (isDragging) return@LaunchedEffect
        if (slidingIndicator) {
            barPosition.animateTo(tab.toFloat(), motion.specs.defaultSpatial<Float>())
        } else {
            barPosition.snapTo(tab.toFloat())
        }
    }

    val dragModifier = Modifier.motionDockTabDrag(
        enabled = slidingIndicator,
        tab = tab,
        tabCount = destinations.size,
        horizontalPadding = 0.dp,
        layoutDirection = layoutDirection,
        position = barPosition,
        motion = motion,
        view = view,
        scope = scope,
        onDraggingChange = { isDragging = it },
        onSelectTab = selectTab
    )

    val slidingBarModifier = if (slidingIndicator && destinations.isNotEmpty()) {
        Modifier.drawWithContent {
            drawContent()
            val count = destinations.size
            val slotWidth = size.width / count.toFloat()
            val pos = barPosition.value.coerceIn(0f, (count - 1).toFloat())
            val visualPos = if (this.layoutDirection == LayoutDirection.Rtl) (count - 1).toFloat() - pos else pos
            val barWidth = slotWidth * 0.72f
            val leftX = visualPos * slotWidth + (slotWidth - barWidth) / 2f
            drawRect(
                color = accent,
                topLeft = Offset(leftX, 0f),
                size = Size(barWidth, 2.dp.toPx())
            )
        }
    } else Modifier

    Box(
        Modifier
            .fillMaxWidth()
            .drawBehind {
                drawRect(if (isTintedPage) chromeSurface.value else colors.surface)
            }
            .openfyHairline(topLine, HairlineEdge.Top)
            .navigationBarsPadding()
    ) {
        Row(
            Modifier
                .fillMaxWidth()
                .heightIn(min = 56.dp)
                .then(dragModifier)
                .selectableGroup()
                .then(slidingBarModifier),
            verticalAlignment = Alignment.CenterVertically
        ) {
            destinations.forEachIndexed { index, destination ->
                val label = strings.t(destination.labelKey)
                val selected = tab == index
                val itemColor = remember(selected, isTintedPage, activeInk, chromeMuted, colors.textMuted) {
                    ColorProducer {
                        when {
                            selected -> activeInk
                            isTintedPage -> chromeMuted.value
                            else -> colors.textMuted
                        }
                    }
                }
                val iconPainter = rememberVectorPainter(destination.icon(selected))
                Box(
                    Modifier
                        .weight(1f)
                        .heightIn(min = 56.dp)
                        .minimalFocusRing(RectangleShape, inward = true, tinted = isTintedPage)
                        .selectable(
                            selected = selected,
                            interactionSource = null,
                            indication = minimalPressIndication(RectangleShape, tinted = isTintedPage),
                            role = Role.Tab,
                            onClick = {
                                MotionHaptics.tick(view, motion)
                                selectTab(index)
                            }
                        ),
                    contentAlignment = Alignment.Center
                ) {
                    if (selected && !slidingIndicator) {
                        Box(
                            Modifier
                                .align(Alignment.TopCenter)
                                .fillMaxWidth(0.72f)
                                .height(2.dp)
                                .background(accent)
                        )
                    }
                    Column(
                        Modifier.padding(horizontal = 2.dp, vertical = 6.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(3.dp, Alignment.CenterVertically)
                    ) {
                        Box(
                            Modifier
                                .size(21.dp)
                                .drawBehind {
                                    with(iconPainter) {
                                        draw(size, colorFilter = ColorFilter.tint(itemColor()))
                                    }
                                }
                        )
                        BasicText(
                            text = label,
                            style = baseTextStyle.copy(
                                fontSize = 10.sp,
                                lineHeight = 13.sp,
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal
                            ),
                            color = itemColor,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }
        }
    }
}

package app.openfy.android.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextFieldColors
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEvent
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.node.CompositionLocalConsumerModifierNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.LayoutModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.PointerInputModifierNode
import androidx.compose.ui.node.currentValueOf
import androidx.compose.ui.node.invalidateDraw
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

// Companion Lila Clay tokens matching shared/themes/lilac-clay.json without modifying ThemesGenerated.kt.
internal val ClaySurfaceRadius = 22.dp
internal val ClayLargeRadius = 24.dp
internal val ClayInnerArtRadius = 14.dp

internal val LilacClayDarkBorder = Color(0x6effffff)
// The colours below that equal a token take the token's value (shared/themes/lilac-clay.json, adjusted v2).
internal val LilacClayLightBorder = Color(0x99271e3d) // glassBorder, light
internal val LilacClayLightPreviewBorder = Color(0x4d2a2140)
internal val LilacClayDarkPlayerSurface = Color(0xff342b4c) // playerGlass, dark
internal val LilacClayLightPlayerSurface = Color(0xfffaf7fe) // playerGlass, light
internal val LilacClayChipSelectedDark = Color(0xffeae3f7) // chipSelected, dark
internal val LilacClayChipSelectedLight = Color(0xff271e3d) // chipSelected, light
internal val LilacClayDarkSwitchOffTrack = Color(0xff3a2f55) // raised, dark
internal val LilacClayLightSwitchOffTrack = Color(0xffe1d8f0)
internal val LilacClayDarkFaintText = Color(0xffa99ec0) // textFaint, dark
internal val LilacClayLightFaintText = Color(0xff51466a) // textFaint, light

internal val lilacClayDarkTheme by lazy {
    ResolvedTheme(
        colors = LilacClayDark,
        scheme = openfyColorScheme(LilacClayDark, dark = true),
        dark = true,
        material = false,
        liquid = false,
        style = OpenfyThemeStyle.Clay,
        clay = LilacClayClayDark
    )
}

internal fun isClayTheme(style: OpenfyThemeStyle): Boolean = style == OpenfyThemeStyle.Clay

internal fun isLilacClayColors(colors: OpenfyColors): Boolean = colors == LilacClayDark || colors == LilacClayLight

/** Lila Glass or Lila Clay: the two themes that draw their own card surfaces. */
internal fun isLilacSurface(colors: OpenfyColors): Boolean = isLilacGlass(colors) || isLilacClayColors(colors)

internal fun clayTokensFor(colors: OpenfyColors): OpenfyClayTokens =
    if (colors == LilacClayLight) LilacClayClayLight else LilacClayClayDark

internal fun clayFaintTextColor(colors: OpenfyColors): Color =
    if (colors == LilacClayLight) LilacClayLightFaintText else LilacClayDarkFaintText

/** Clay accent used where Clasico would paint its green (player and tinted pages). */
@Composable
internal fun playerAccent(): Color =
    if (OpenfyTheme.style == OpenfyThemeStyle.Clay) OpenfyTheme.colors.accent else PlayerAccent

@Composable
internal fun playerPrimaryContainer(): Color =
    if (OpenfyTheme.style == OpenfyThemeStyle.Clay) OpenfyTheme.colors.accent else Color.White

@Composable
internal fun playerPrimaryContent(): Color =
    if (OpenfyTheme.style == OpenfyThemeStyle.Clay) OpenfyTheme.colors.onAccent else Color.Black

/** Border for cards that already own a glass border; clay cards use the explicit 3:1 control border. */
internal fun cardBorderColor(colors: OpenfyColors): Color =
    if (isLilacClayColors(colors)) clayBorderColor(colors) else lilacCardBorderColor(colors)

/**
 * Glass surface for Lila Glass, opaque clay for Lila Clay and a no-op for every other theme.
 * Clay replaces the caller's corner radius with the 22/24 dp clay radii (circles stay circles).
 */
internal fun Modifier.openfySurface(
    shape: Shape,
    colors: OpenfyColors,
    level: GlassLevel = GlassLevel.Surface,
    translucent: Boolean = isGlassTranslucent(),
    interactive: Boolean = false
): Modifier {
    if (!isLilacClayColors(colors)) return openfyGlass(shape, colors, level, translucent)
    val tokens = clayTokensFor(colors)
    val large = level == GlassLevel.Dock || level == GlassLevel.MiniPlayer
    val clayShape: Shape = if (shape === CircleShape) shape
        else RoundedCornerShape(if (large) ClayLargeRadius else ClaySurfaceRadius)
    val base = when (level) {
        GlassLevel.Surface -> clay(clayShape, colors, tokens, colors.surface, colors.line, elevation = 6.dp)
        GlassLevel.Control -> clay(clayShape, colors, tokens, tokens.fill, clayBorderColor(colors), elevation = 4.dp)
        GlassLevel.Dock, GlassLevel.MiniPlayer ->
            clay(clayShape, colors, tokens, clayPlayerSurfaceColor(colors), colors.line, elevation = 10.dp)
    }
    return if (interactive) base.clayPressFeedback(tokens, clayShape, scaleTarget = 1f) else base
}

internal fun isLightClay(colors: OpenfyColors): Boolean = colors == LilacClayLight

/** Explicit >= 3:1 control border token (`--glass-border` in shared/themes/lilac-clay.json). */
internal fun clayControlBorderColor(dark: Boolean): Color =
    if (dark) LilacClayDarkBorder else LilacClayLightBorder

internal fun clayBorderColor(colors: OpenfyColors): Color =
    clayControlBorderColor(!isLightClay(colors))

internal fun clayPreviewBorderColor(isLightClay: Boolean, clayTokens: OpenfyClayTokens): Color =
    if (isLightClay) LilacClayLightPreviewBorder else clayTokens.highlight

internal fun clayPlayerSurfaceColor(colors: OpenfyColors): Color =
    if (isLightClay(colors)) LilacClayLightPlayerSurface else LilacClayDarkPlayerSurface

internal fun clayDockFillColor(colors: OpenfyColors): Color =
    clayPlayerSurfaceColor(colors)

internal fun clayShadowColor(
    colors: OpenfyColors,
    clayTokens: OpenfyClayTokens,
    tinted: Boolean = false
): Color = if (tinted) colors.scrim.copy(alpha = 0.55f) else clayTokens.drop

internal fun claySelectedChipBackground(colors: OpenfyColors): Color =
    if (isLightClay(colors)) LilacClayChipSelectedLight else LilacClayChipSelectedDark

internal fun claySelectedChipContent(colors: OpenfyColors): Color = colors.onAccent

internal fun claySwitchOffTrackColor(colors: OpenfyColors): Color =
    if (isLightClay(colors)) LilacClayLightSwitchOffTrack else LilacClayDarkSwitchOffTrack

internal fun clayDialogShape(): Shape = RoundedCornerShape(ClayLargeRadius)

internal fun claySheetShape(): Shape = RoundedCornerShape(topStart = ClayLargeRadius, topEnd = ClayLargeRadius)

/**
 * Opaque tactile clay surface with RenderNode elevation shadow, clipped background fill,
 * inner top-left highlight gradient border cached via `drawWithCache`, and optional draw-phase press feedback.
 */
internal fun Modifier.clay(
    shape: Shape = RoundedCornerShape(ClaySurfaceRadius),
    colors: OpenfyColors,
    clay: OpenfyClayTokens,
    backgroundColor: Color = colors.surface,
    borderColor: Color = colors.line,
    borderWidth: Dp = 1.dp,
    elevation: Dp = 6.dp,
    tinted: Boolean = false,
    yOffsetPx: (() -> Float)? = null,
    pressProgress: (() -> Float)? = null
): Modifier {
    val dropColor = clayShadowColor(colors, clay, tinted = tinted)
    val shadowMod = if (elevation > 0.dp) {
        Modifier.shadow(elevation, shape, ambientColor = dropColor, spotColor = dropColor)
    } else {
        Modifier
    }
    val fillMod = if (backgroundColor.alpha > 0f) Modifier.background(backgroundColor, shape) else Modifier
    return this
        .then(shadowMod)
        .clip(shape)
        .then(fillMod)
        .clayHighlightOverlay(
            shape = shape,
            clay = clay,
            borderColor = borderColor,
            borderWidth = borderWidth,
            yOffsetPx = yOffsetPx,
            pressProgress = pressProgress
        )
}

/**
 * Cached inner top-left highlight gradient border and optional draw-phase press/scroll offset shader.
 */
internal fun Modifier.clayHighlightOverlay(
    shape: Shape,
    clay: OpenfyClayTokens,
    borderColor: Color = Color.Transparent,
    borderWidth: Dp = 1.dp,
    yOffsetPx: (() -> Float)? = null,
    pressProgress: (() -> Float)? = null
): Modifier = this.drawWithCache {
    val outline = shape.createOutline(size, layoutDirection, this)
    val strokePx = borderWidth.toPx().coerceAtLeast(1.dp.toPx())
    val highlightStrokePx = 2.dp.toPx()
    val insetStrokePx = 4.dp.toPx()
    val highlightBrush = Brush.linearGradient(
        0f to clay.highlight,
        0.48f to clay.highlight.copy(alpha = clay.highlight.alpha * 0.28f),
        1f to Color.Transparent,
        start = Offset.Zero,
        end = Offset(size.width, size.height)
    )
    val insetBrush = Brush.linearGradient(
        0f to clay.pressed.copy(alpha = clay.pressed.alpha * 0.72f),
        0.55f to clay.pressed.copy(alpha = clay.pressed.alpha * 0.16f),
        1f to Color.Transparent,
        start = Offset.Zero,
        end = Offset(size.width, size.height)
    )
    val insetBorderColor = clay.pressed.copy(alpha = clay.pressed.alpha * 0.85f)
    onDrawWithContent {
        drawContent()
        val p = pressProgress?.invoke()?.coerceIn(0f, 1f) ?: 0f
        if (p > 0.01f) {
            drawOutline(outline, brush = insetBrush, alpha = p)
            drawOutline(outline, color = insetBorderColor, style = Stroke(width = insetStrokePx), alpha = p)
        } else {
            val scrollShift = yOffsetPx?.invoke() ?: 0f
            val rimAlpha = (1f - (kotlin.math.abs(scrollShift) / 600f).coerceIn(0f, 0.25f))
            drawOutline(outline, brush = highlightBrush, style = Stroke(width = highlightStrokePx), alpha = rimAlpha)
        }
        if (borderColor.alpha > 0f) {
            drawOutline(outline, color = borderColor, style = Stroke(width = strokePx))
        }
    }
}

/**
 * Draw-phase tactile recessed clay press feedback. Animates scale + inset shading smoothly when motion
 * is active, and snaps pure recessed shading (zero squish/bounce) when reduced motion is enabled.
 */
internal fun Modifier.clayPressFeedback(
    clay: OpenfyClayTokens,
    shape: Shape = RoundedCornerShape(ClaySurfaceRadius),
    enabled: Boolean = true,
    scaleTarget: Float = 0.98f
): Modifier = this.then(ClayPressElement(clay, shape, enabled, scaleTarget))

private data class ClayPressElement(
    private val clay: OpenfyClayTokens,
    private val shape: Shape,
    private val enabled: Boolean,
    private val scaleTarget: Float
) : ModifierNodeElement<ClayPressNode>() {
    override fun create(): ClayPressNode = ClayPressNode(clay, shape, enabled, scaleTarget)

    override fun update(node: ClayPressNode) {
        node.updateParams(clay, shape, enabled, scaleTarget)
    }

    override fun InspectorInfo.inspectableProperties() {
        name = "clayPressFeedback"
        properties["clay"] = clay
        properties["shape"] = shape
        properties["enabled"] = enabled
        properties["scaleTarget"] = scaleTarget
    }
}

private class ClayPressNode(
    private var clay: OpenfyClayTokens,
    private var shape: Shape,
    private var enabled: Boolean,
    private var scaleTarget: Float
) : Modifier.Node(),
    CompositionLocalConsumerModifierNode,
    PointerInputModifierNode,
    LayoutModifierNode,
    DrawModifierNode {

    private val pressProgress = Animatable(0f)
    private var pressJob: Job? = null
    private var isPressed = false

    private var cachedSize = Size.Unspecified
    private var cachedDirection = LayoutDirection.Ltr
    private var cachedShape: Shape? = null
    private var cachedClay: OpenfyClayTokens? = null
    private var cachedOutline: Outline? = null
    private var cachedInsetBrush: Brush? = null

    fun updateParams(clay: OpenfyClayTokens, shape: Shape, enabled: Boolean, scaleTarget: Float) {
        val invalidateVisuals = this.clay != clay || this.shape != shape
        this.clay = clay
        this.shape = shape
        this.enabled = enabled
        this.scaleTarget = scaleTarget
        if (!enabled && isPressed) {
            isPressed = false
            animateTo(0f)
        }
        if (invalidateVisuals) {
            cachedSize = Size.Unspecified
            invalidateDraw()
        }
    }

    override fun onDetach() {
        isPressed = false
        pressJob?.cancel()
        pressJob = null
    }

    private fun animateTo(target: Float) {
        if (!isAttached) return
        val config = currentValueOf(LocalMotionUiConfig)
        pressJob?.cancel()
        pressJob = coroutineScope.launch {
            if (!config.active) {
                pressProgress.snapTo(target)
            } else {
                pressProgress.animateTo(target, config.specs.fastSpatial())
            }
            invalidateDraw()
        }
    }

    override fun onPointerEvent(pointerEvent: PointerEvent, pass: PointerEventPass, bounds: IntSize) {
        if (pass != PointerEventPass.Initial) return
        if (!enabled) {
            if (isPressed) {
                isPressed = false
                animateTo(0f)
            }
            return
        }
        val anyPressed = pointerEvent.changes.any { it.pressed }
        when (pointerEvent.type) {
            PointerEventType.Press -> if (anyPressed && !isPressed) {
                isPressed = true
                animateTo(1f)
            }
            PointerEventType.Release, PointerEventType.Exit -> if (!anyPressed && isPressed) {
                isPressed = false
                animateTo(0f)
            }
            else -> if (!anyPressed && isPressed) {
                isPressed = false
                animateTo(0f)
            }
        }
    }

    override fun onCancelPointerInput() {
        if (isPressed) {
            isPressed = false
            animateTo(0f)
        }
    }

    override fun MeasureScope.measure(measurable: Measurable, constraints: Constraints): MeasureResult {
        val placeable = measurable.measure(constraints)
        val config = currentValueOf(LocalMotionUiConfig)
        return layout(placeable.width, placeable.height) {
            placeable.placeWithLayer(0, 0) {
                val p = pressProgress.value
                if (config.active && p > 0.0005f) {
                    val scale = 1f + (scaleTarget - 1f) * p
                    scaleX = scale
                    scaleY = scale
                }
            }
        }
    }

    override fun ContentDrawScope.draw() {
        drawContent()
        val p = pressProgress.value.coerceIn(0f, 1f)
        if (p <= 0.01f || size.width <= 0f || size.height <= 0f) return
        if (cachedSize != size || cachedDirection != layoutDirection || cachedShape !== shape || cachedClay != clay) {
            cachedSize = size
            cachedDirection = layoutDirection
            cachedShape = shape
            cachedClay = clay
            cachedOutline = shape.createOutline(size, layoutDirection, this)
            cachedInsetBrush = Brush.linearGradient(
                0f to clay.pressed.copy(alpha = clay.pressed.alpha * 0.68f),
                0.55f to clay.pressed.copy(alpha = clay.pressed.alpha * 0.14f),
                1f to Color.Transparent,
                start = Offset.Zero,
                end = Offset(size.width, size.height)
            )
        }
        val outline = cachedOutline ?: return
        val insetBrush = cachedInsetBrush ?: return
        drawOutline(outline, brush = insetBrush, alpha = p)
        drawOutline(
            outline,
            color = clay.pressed.copy(alpha = clay.pressed.alpha * 0.85f),
            style = Stroke(width = 4.dp.toPx()),
            alpha = p
        )
    }
}

/**
 * Flat `3.dp` start-edge vertical accent bar for active song/queue rows (no elevation or row clay).
 */
internal fun Modifier.activeTrackAccentBar(color: Color, active: Boolean, width: Dp = 3.dp): Modifier =
    if (!active) this else this.drawWithContent {
        drawContent()
        val barW = width.toPx()
        val x = if (layoutDirection == LayoutDirection.Rtl) size.width - barW else 0f
        drawRect(color, topLeft = Offset(x, 0f), size = Size(barW, size.height))
    }

@Composable
internal fun TopBarClayAction(
    icon: ImageVector,
    label: String,
    tinted: Boolean = false,
    onClick: () -> Unit
) {
    ClayIconPillButton(icon = icon, label = label, tinted = tinted, onClick = onClick)
}

@Composable
internal fun ClayIconPillButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    enabled: Boolean = true,
    tinted: Boolean = false,
    pillSize: Dp = 42.dp,
    iconSize: Dp = 21.dp,
    modifier: Modifier = Modifier
) {
    // Tinted pages stay dark: use the dark clay family and scrim shadows there.
    val colors = if (tinted) LilacClayDark else OpenfyTheme.colors
    val clay = if (tinted) LilacClayClayDark else OpenfyTheme.clay
    val iconTint = if (tinted) TintedPageText else colors.text
    IconButton(
        onClick = onClick,
        enabled = enabled,
        modifier = modifier
            .size(48.dp)
            .openfyFocusRing(CircleShape, offset = (-1).dp)
    ) {
        val fill = if (enabled) clay.fill else colors.raised
        val border = clayBorderColor(colors)
        Box(
            Modifier
                .size(pillSize)
                .clay(
                    shape = CircleShape,
                    colors = colors,
                    clay = clay,
                    backgroundColor = fill,
                    borderColor = border,
                    borderWidth = 1.dp,
                    elevation = if (enabled) 4.dp else 0.dp,
                    tinted = tinted
                )
                .clayPressFeedback(clay, CircleShape, enabled = enabled, scaleTarget = 0.96f),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                icon,
                contentDescription = label,
                tint = if (enabled) iconTint else colors.textMuted,
                modifier = Modifier.size(iconSize)
            )
        }
    }
}

@Composable
internal fun ClayPrimaryButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit
) {
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.clay
    Button(
        onClick = onClick,
        enabled = enabled,
        shape = CircleShape,
        colors = ButtonDefaults.buttonColors(
            containerColor = colors.accent,
            contentColor = colors.onAccent,
            disabledContainerColor = colors.raised,
            disabledContentColor = colors.textMuted
        ),
        contentPadding = PaddingValues(horizontal = 20.dp, vertical = 12.dp),
        modifier = modifier
            .heightIn(min = 48.dp)
            .openfyFocusRing(CircleShape)
            .then(
                if (enabled) Modifier.shadow(6.dp, CircleShape, ambientColor = clay.drop, spotColor = clay.drop)
                else Modifier
            )
            .clayPressFeedback(clay, CircleShape, enabled = enabled),
        content = content
    )
}

@Composable
internal fun ClaySecondaryButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    tinted: Boolean = false,
    content: @Composable RowScope.() -> Unit
) {
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.clay
    val border = clayBorderColor(colors)
    val drop = clayShadowColor(colors, clay, tinted = tinted)
    Button(
        onClick = onClick,
        enabled = enabled,
        shape = CircleShape,
        border = BorderStroke(1.dp, border),
        colors = ButtonDefaults.buttonColors(
            containerColor = clay.fill,
            contentColor = if (tinted) TintedPageText else colors.text,
            disabledContainerColor = colors.raised,
            disabledContentColor = colors.textMuted
        ),
        contentPadding = PaddingValues(horizontal = 18.dp, vertical = 12.dp),
        modifier = modifier
            .heightIn(min = 48.dp)
            .openfyFocusRing(CircleShape)
            .then(
                if (enabled) Modifier.shadow(4.dp, CircleShape, ambientColor = drop, spotColor = drop)
                else Modifier
            )
            .clayHighlightOverlay(CircleShape, clay, borderColor = Color.Transparent)
            .clayPressFeedback(clay, CircleShape, enabled = enabled),
        content = content
    )
}

@Composable
internal fun ClaySwitchRow(
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    subtitle: String? = null
) {
    val colors = OpenfyTheme.colors
    val border = clayBorderColor(colors)
    val offTrack = claySwitchOffTrackColor(colors)
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .openfyFocusRing(RoundedCornerShape(14.dp), offset = (-2).dp)
            .clip(RoundedCornerShape(14.dp))
            .toggleable(value = checked, role = Role.Switch, onValueChange = onCheckedChange)
            .padding(vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = colors.text, style = MaterialTheme.typography.bodyMedium)
            if (subtitle != null) {
                Text(subtitle, color = colors.textMuted, style = MaterialTheme.typography.bodySmall)
            }
        }
        Switch(
            checked = checked,
            onCheckedChange = null,
            colors = SwitchDefaults.colors(
                checkedThumbColor = colors.onAccent,
                checkedTrackColor = colors.accent,
                checkedBorderColor = colors.accent,
                uncheckedThumbColor = colors.textMuted,
                uncheckedTrackColor = offTrack,
                uncheckedBorderColor = border
            )
        )
    }
}

@Composable
internal fun clayTextFieldColors(colors: OpenfyColors): TextFieldColors =
    OutlinedTextFieldDefaults.colors(
        focusedTextColor = colors.text,
        unfocusedTextColor = colors.text,
        focusedContainerColor = colors.surface,
        unfocusedContainerColor = colors.surface,
        focusedBorderColor = colors.focus,
        unfocusedBorderColor = clayBorderColor(colors),
        focusedLabelColor = colors.accent,
        unfocusedLabelColor = colors.textMuted,
        cursorColor = colors.accent
    )

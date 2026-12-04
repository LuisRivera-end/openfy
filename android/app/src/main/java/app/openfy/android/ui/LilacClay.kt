package app.openfy.android.ui

import android.graphics.BlurMaskFilter
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.AnimationSpec
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.foundation.gestures.ScrollableState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.ProvideTextStyle
import androidx.compose.material3.Text
import androidx.compose.material3.TextFieldColors
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusEventModifierNode
import androidx.compose.ui.focus.FocusState
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.addOutline
import androidx.compose.ui.graphics.asAndroidPath
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * Four volume tiers of Lila Clay v2 ("Arcilla modelada"):
 * - [Slab]: flat page canvas, song rows, section headers (zero shadow or rim).
 * - [Molded]: embossed opaque clay for chrome, cards, panels, sheets, dialogs, and secondary/accent pills.
 * - [Pebble]: glossy saturated play/pause button (ONLY player play/pause in MiniPlayer and FullPlayer).
 * - [Well]: debossed cavity with inner cast shadow, catch light, and 1.5 dp 3:1 inset boundary rim.
 */
internal enum class ClayTier {
    Slab,
    Molded,
    Pebble,
    Well
}

/** Relief intensity and fill role for [ClayTier.Molded] surfaces, ported from mockups/lib/styles.mjs. */
internal enum class ClayMoldedVariant {
    /** Cards, panels, sheets, dialogs (`colors.surface`, medium relief). */
    Surface,
    /** Home quick tiles and horizontal shelf cards (`colors.surface`, lighter relief so covers and pebble lead). */
    CardLight,
    /** Secondary buttons, unselected chips, icon pills, raised mode segment (`colors.raised`, lighter neutral relief). */
    Control,
    /** Floating shell chrome: dock shell and mini player (deeper drop + brighter dark lit top rim). */
    Shell,
    /** Page-level primary "Reproducir" pill/circle (`colors.accent`, normal molded depth, NO gloss and NO bounce glow). */
    Accent
}

internal data class ClayResolvedPalette(
    val colors: OpenfyColors,
    val clay: OpenfyClayTokens,
    val dark: Boolean,
    val dropContact: Color,
    val dropAmbient: Color
)

/** Pure black scrim drops over tinted album/artist zones (matching styles.mjs --tinted-scrim-contact/ambient). */
internal val ClayTintedDropContact: Color = Color.Black.copy(alpha = 0.60f)
internal val ClayTintedDropAmbient: Color = Color.Black.copy(alpha = 0.40f)

/**
 * Fallback [ClayResolvedPalette] for tinted album/artist zones before artwork tint resolves (or
 * when no artwork exists), derived from the active dark Clay family for [seed].
 */
internal fun clayUnresolvedTintedPalette(seed: String = Palette.LILAC_SEED): ClayResolvedPalette {
    val derived = Palette.derive(ThemeClay, ModeDark, seed)
    return clayUnresolvedTintedPalette(
        darkColors = openfyColorsFromTokens(derived.tokens),
        darkClay = openfyClayTokensFromPalette(derived.tokens, derived.clay!!),
    )
}

/**
 * Fallback [ClayResolvedPalette] built from an already-resolved active dark Clay family
 * (avoiding an extra [Palette.derive] pass when [ResolvedTheme] is in hand).
 */
internal fun clayUnresolvedTintedPalette(
    darkColors: OpenfyColors,
    darkClay: OpenfyClayTokens,
): ClayResolvedPalette = ClayResolvedPalette(
    colors = darkColors,
    clay = darkClay,
    dark = true,
    dropContact = ClayTintedDropContact,
    dropAmbient = ClayTintedDropAmbient,
)

internal val LocalClayTintedPalette = staticCompositionLocalOf<ClayResolvedPalette?> { null }

internal fun clayTintedPalette(tint: ClayTint): ClayResolvedPalette {
    val slab = tint.slabColor
    val surface = tint.surfaceColor
    val raised = tint.raisedColor
    val well = tint.wellColor
    val boundary = tint.boundaryColor
    val text = tint.textColor
    val textMuted = tint.textMutedColor
    val accent = tint.accentColor
    val onAccent = tint.onAccentColor
    val dropContact = tint.dropContactColor
    val dropAmbient = tint.dropAmbientColor
    val highlight = tint.highlightColor
    val shade = tint.shadeColor
    // Focus matches web lilac-clay.css: color-mix(in srgb, white 25%, var(--_ct-text))
    val focus = Color(
        red = text.red * 0.75f + 0.25f,
        green = text.green * 0.75f + 0.25f,
        blue = text.blue * 0.75f + 0.25f,
        alpha = 1f
    )
    val colors = OpenfyColors(
        bg = slab,
        surface = surface,
        raised = raised,
        line = Color.White.copy(alpha = 0.15f),
        text = text,
        textMuted = textMuted,
        accent = accent,
        onAccent = onAccent,
        focus = focus,
        overlay = text,
        scrim = Color.Black,
        glass = surface,
        glassSolid = surface
    )
    val clay = OpenfyClayTokens(
        radiusShell = LilacClayClayDark.radiusShell,
        radiusCard = LilacClayClayDark.radiusCard,
        radiusArt = LilacClayClayDark.radiusArt,
        radiusControl = LilacClayClayDark.radiusControl,
        well = well,
        raised = raised,
        boundary = boundary,
        dropContact = dropContact,
        dropAmbient = dropAmbient,
        highlight = highlight,
        shade = shade,
        pressed = Color.Black.copy(alpha = 0.55f),
        pebbleFill = accent,
        pebbleGloss = Color.White.copy(alpha = 0.25f),
        pebbleBounce = accent.copy(alpha = 0.25f)
    )
    return ClayResolvedPalette(
        colors = colors,
        clay = clay,
        dark = true,
        dropContact = dropContact,
        dropAmbient = dropAmbient
    )
}

internal fun clayTintedTheme(
    palette: ClayResolvedPalette,
    tokens: OpenfyStyleTokens = defaultStyleTokens(OpenfyThemeStyle.Clay, dark = true, palette.colors),
    seed: String = Palette.LILAC_SEED,
): ResolvedTheme = ResolvedTheme(
    colors = palette.colors,
    scheme = openfyColorScheme(palette.colors, dark = true, style = OpenfyThemeStyle.Clay, tokens = tokens),
    dark = true,
    material = false,
    liquid = false,
    style = OpenfyThemeStyle.Clay,
    clay = palette.clay,
    tokens = tokens,
    darkColors = palette.colors,
    darkTokens = tokens,
    darkClay = palette.clay,
    seed = seed,
)

@Composable
internal fun rememberAnimatedClayPalette(
    target: ClayResolvedPalette,
    spec: AnimationSpec<Color>
): ClayResolvedPalette {
    val bg by animateColorAsState(target.colors.bg, spec, label = "clayBg")
    val surface by animateColorAsState(target.colors.surface, spec, label = "claySurface")
    val raised by animateColorAsState(target.colors.raised, spec, label = "clayRaised")
    val line by animateColorAsState(target.colors.line, spec, label = "clayLine")
    val text by animateColorAsState(target.colors.text, spec, label = "clayText")
    val textMuted by animateColorAsState(target.colors.textMuted, spec, label = "clayTextMuted")
    val accent by animateColorAsState(target.colors.accent, spec, label = "clayAccent")
    val onAccent by animateColorAsState(target.colors.onAccent, spec, label = "clayOnAccent")
    val focus by animateColorAsState(target.colors.focus, spec, label = "clayFocus")
    val overlay by animateColorAsState(target.colors.overlay, spec, label = "clayOverlay")
    val scrim by animateColorAsState(target.colors.scrim, spec, label = "clayScrim")
    val well by animateColorAsState(target.clay.well, spec, label = "clayWell")
    val boundary by animateColorAsState(target.clay.boundary, spec, label = "clayBoundary")
    val dropContact by animateColorAsState(target.dropContact, spec, label = "clayDropContact")
    val dropAmbient by animateColorAsState(target.dropAmbient, spec, label = "clayDropAmbient")
    val highlight by animateColorAsState(target.clay.highlight, spec, label = "clayHighlight")
    val shade by animateColorAsState(target.clay.shade, spec, label = "clayShade")
    val pressed by animateColorAsState(target.clay.pressed, spec, label = "clayPressed")
    val pebbleGloss by animateColorAsState(target.clay.pebbleGloss, spec, label = "clayPebbleGloss")
    val pebbleBounce by animateColorAsState(target.clay.pebbleBounce, spec, label = "clayPebbleBounce")

    return remember(
        bg, surface, raised, line, text, textMuted, accent, onAccent, focus, overlay, scrim,
        well, boundary, dropContact, dropAmbient, highlight, shade, pressed, pebbleGloss, pebbleBounce,
        target.dark, target.clay.radiusShell, target.clay.radiusCard, target.clay.radiusArt, target.clay.radiusControl
    ) {
        val colors = OpenfyColors(
            bg = bg,
            surface = surface,
            raised = raised,
            line = line,
            text = text,
            textMuted = textMuted,
            accent = accent,
            onAccent = onAccent,
            focus = focus,
            overlay = overlay,
            scrim = scrim,
            glass = surface,
            glassSolid = surface
        )
        val clay = OpenfyClayTokens(
            radiusShell = target.clay.radiusShell,
            radiusCard = target.clay.radiusCard,
            radiusArt = target.clay.radiusArt,
            radiusControl = target.clay.radiusControl,
            well = well,
            raised = raised,
            boundary = boundary,
            dropContact = dropContact,
            dropAmbient = dropAmbient,
            highlight = highlight,
            shade = shade,
            pressed = pressed,
            pebbleFill = accent,
            pebbleGloss = pebbleGloss,
            pebbleBounce = pebbleBounce
        )
        ClayResolvedPalette(
            colors = colors,
            clay = clay,
            dark = target.dark,
            dropContact = dropContact,
            dropAmbient = dropAmbient
        )
    }
}

// Compatibility alias for screens outside the current migration scope (SpotifyImportScreen, WallpaperSettings).
internal val ClaySurfaceRadius: Dp get() = LilacClayClayDark.radiusCard.dp

internal fun clayShellShape(clay: OpenfyClayTokens = LilacClayClayDark): Shape =
    RoundedCornerShape(clay.radiusShell.dp)

internal fun clayCardShape(clay: OpenfyClayTokens = LilacClayClayDark): Shape =
    RoundedCornerShape(clay.radiusCard.dp)

internal fun clayArtShape(clay: OpenfyClayTokens = LilacClayClayDark): Shape =
    RoundedCornerShape(clay.radiusArt.dp)

internal fun clayInputShape(clay: OpenfyClayTokens = LilacClayClayDark): Shape =
    RoundedCornerShape(clay.radiusArt.dp)

internal fun clayControlShape(clay: OpenfyClayTokens = LilacClayClayDark): Shape =
    RoundedCornerShape(clay.radiusControl.dp)

internal fun clayPebbleShape(): Shape = CircleShape

internal fun clayDialogShape(clay: OpenfyClayTokens = LilacClayClayDark): Shape =
    RoundedCornerShape(clay.radiusCard.dp)

internal fun claySheetShape(clay: OpenfyClayTokens = LilacClayClayDark): Shape =
    RoundedCornerShape(topStart = clay.radiusCard.dp, topEnd = clay.radiusCard.dp)

internal val lilacClayDarkTheme by lazy {
    ResolvedTheme(
        colors = LilacClayDark,
        scheme = openfyColorScheme(LilacClayDark, dark = true, style = OpenfyThemeStyle.Clay),
        dark = true,
        material = false,
        liquid = false,
        style = OpenfyThemeStyle.Clay,
        clay = LilacClayClayDark,
        darkColors = LilacClayDark,
        darkClay = LilacClayClayDark,
    )
}

internal fun isClay(style: OpenfyThemeStyle): Boolean = style == OpenfyThemeStyle.Clay

internal fun isClayTheme(style: OpenfyThemeStyle): Boolean = isClay(style)

internal fun isLightClay(style: OpenfyThemeStyle, dark: Boolean): Boolean = isClay(style) && !dark

/** Glass or Clay: the two themes that draw their own card surfaces. */
internal fun isSurfaceStyle(style: OpenfyThemeStyle): Boolean = isGlass(style) || isClay(style)

/**
 * Resolves the effective clay palette for a surface.
 * Over tinted album/artist pages (`tinted = true` with [tintedPalette] supplied), uses the derived
 * clay tint family; when no tint is provided (`tintedPalette == null`, e.g. unresolved fallback or
 * fixed-dark zones such as FullPlayer), falls back to the active dark clay family with black-scrim drops.
 */
internal fun clayEffectivePalette(
    colors: OpenfyColors,
    clay: OpenfyClayTokens,
    dark: Boolean = true,
    tinted: Boolean = false,
    tintedPalette: ClayResolvedPalette? = null,
    darkFallbackColors: OpenfyColors = LilacClayDark,
    darkFallbackClay: OpenfyClayTokens = LilacClayClayDark,
): ClayResolvedPalette {
    if (tinted && tintedPalette != null) return tintedPalette
    val effColors = if (tinted) darkFallbackColors else colors
    val effClay = if (tinted) darkFallbackClay else clay
    val effDark = if (tinted) true else dark
    val contact = if (tinted) ClayTintedDropContact else effClay.dropContact
    val ambient = if (tinted) ClayTintedDropAmbient else effClay.dropAmbient
    return ClayResolvedPalette(effColors, effClay, effDark, contact, ambient)
}

/** Explicit >= 3:1 control/well boundary token from OpenfyClayTokens. */
internal fun clayControlBorderColor(clay: OpenfyClayTokens): Color = clay.boundary

internal fun clayBorderColor(clay: OpenfyClayTokens): Color = clay.boundary

internal fun clayPreviewBorderColor(isLightClay: Boolean, clayTokens: OpenfyClayTokens): Color =
    if (isLightClay) clayTokens.boundary.copy(alpha = 0.55f) else clayTokens.highlight

/** Mini player chrome fill: `raised` in light, dark, and tinted modes. */
internal fun clayPlayerSurfaceColor(
    colors: OpenfyColors,
    tinted: Boolean = false,
    tintedPalette: ClayResolvedPalette? = null,
    darkFallbackColors: OpenfyColors = LilacClayDark,
): Color = when {
    tinted && tintedPalette != null -> tintedPalette.colors.raised
    tinted -> darkFallbackColors.raised
    else -> colors.raised
}

/** Dock shell chrome fill: `surface` in light, `raised` in dark/tinted. */
internal fun clayDockFillColor(
    colors: OpenfyColors,
    dark: Boolean,
    tinted: Boolean = false,
    tintedPalette: ClayResolvedPalette? = null,
    darkFallbackColors: OpenfyColors = LilacClayDark,
): Color = when {
    tinted && tintedPalette != null -> tintedPalette.colors.raised
    tinted -> darkFallbackColors.raised
    !dark -> colors.surface
    else -> colors.raised
}

/** Opaque artwork fallback tile that stays distinct from `colors.surface` cards in both modes. */
internal fun clayArtworkFallbackColor(colors: OpenfyColors, clay: OpenfyClayTokens, dark: Boolean): Color =
    if (!dark) clay.well else colors.raised

/** Selected chip fill is the carved well token, never a near-black or near-white pill. */
internal fun claySelectedChipBackground(clay: OpenfyClayTokens): Color = clay.well

/** Selected chip ink is the accent token (verified >= 4.5:1 on `well` in both light and dark modes). */
internal fun claySelectedChipContent(colors: OpenfyColors): Color = colors.accent

/** Switch track uses the carved well token. */
internal fun claySwitchOffTrackColor(clay: OpenfyClayTokens): Color = clay.well

/** Clay accent used where Clásico would paint its green (player and tinted pages). */
@Composable
internal fun playerAccent(): Color =
    if (OpenfyTheme.isClay) OpenfyTheme.darkColors.accent else PlayerAccent

@Composable
internal fun playerPrimaryContainer(): Color =
    if (OpenfyTheme.isClay) OpenfyTheme.darkColors.accent else Color.White

@Composable
internal fun playerPrimaryContent(): Color =
    if (OpenfyTheme.isClay) OpenfyTheme.darkColors.onAccent else Color.Black

/** Border for cards that already own a glass border; clay cards use the token boundary. */
internal fun cardBorderColor(
    style: OpenfyThemeStyle,
    clay: OpenfyClayTokens,
    tokens: OpenfyStyleTokens,
): Color = if (isClay(style)) clayBorderColor(clay) else glassCardBorderColor(style, tokens)

/**
 * Glass surface for Glass, opaque v2 clay for Clay and a no-op for every other theme.
 */
@Composable
internal fun Modifier.openfySurface(
    shape: Shape,
    level: GlassLevel = GlassLevel.Surface,
    translucent: Boolean = isGlassTranslucent(),
    interactive: Boolean = false
): Modifier = openfySurface(
    shape = shape,
    colors = OpenfyTheme.colors,
    style = OpenfyTheme.style,
    dark = OpenfyTheme.isDark,
    tokens = OpenfyTheme.tokens,
    clay = OpenfyTheme.clay,
    level = level,
    translucent = translucent,
    interactive = interactive,
)

@Composable
internal fun Modifier.openfySurface(
    shape: Shape,
    colors: OpenfyColors,
    style: OpenfyThemeStyle,
    dark: Boolean,
    tokens: OpenfyStyleTokens,
    clay: OpenfyClayTokens,
    level: GlassLevel = GlassLevel.Surface,
    translucent: Boolean = isGlassTranslucent(),
    interactive: Boolean = false
): Modifier {
    if (!isClay(style)) return openfyGlass(shape, colors, style, dark, tokens, level, translucent)
    val clayShape: Shape = when {
        shape === CircleShape -> shape
        level == GlassLevel.Dock -> clayShellShape(clay)
        level == GlassLevel.Control -> clayControlShape(clay)
        else -> clayCardShape(clay)
    }
    val variant = when (level) {
        GlassLevel.Surface -> ClayMoldedVariant.Surface
        GlassLevel.Control -> ClayMoldedVariant.Control
        GlassLevel.Dock, GlassLevel.MiniPlayer -> ClayMoldedVariant.Shell
    }
    val bg = when (level) {
        GlassLevel.Dock -> clayDockFillColor(colors, dark)
        GlassLevel.MiniPlayer -> clayPlayerSurfaceColor(colors)
        else -> null
    }
    val pressMod = if (interactive) clayPressFeedback(clay, clayShape, scaleTarget = 0.97f) else this
    return pressMod.clay(
        tier = ClayTier.Molded,
        shape = clayShape,
        colors = colors,
        clay = clay,
        dark = dark,
        moldedVariant = variant,
        backgroundColor = bg
    )
}

/**
 * 2 dp focus ring in the palette's `focus` token, offset 3 dp OUTSIDE the shape.
 * Implemented as a [Modifier.Node] with cached outline so it never uses `composed {}` or recomposes on focus.
 * Applied outside `.clip(shape)` so it is never clipped and never alters the surface shadow.
 */
internal fun Modifier.clayFocusRing(
    shape: Shape,
    focusColor: Color? = null,
    tinted: Boolean = false,
    offset: Dp = 3.dp
): Modifier = this.then(ClayFocusRingElement(shape, focusColor, tinted, offset))

private data class ClayFocusRingElement(
    private val shape: Shape,
    private val focusColor: Color?,
    private val tinted: Boolean,
    private val offset: Dp
) : ModifierNodeElement<ClayFocusRingNode>() {
    override fun create(): ClayFocusRingNode = ClayFocusRingNode(shape, focusColor, tinted, offset)

    override fun update(node: ClayFocusRingNode) {
        node.updateParams(shape, focusColor, tinted, offset)
    }

    override fun InspectorInfo.inspectableProperties() {
        name = "clayFocusRing"
        properties["shape"] = shape
        properties["focusColor"] = focusColor
        properties["tinted"] = tinted
        properties["offset"] = offset
    }
}

private class ClayFocusRingNode(
    private var shape: Shape,
    private var focusColor: Color?,
    private var tinted: Boolean,
    private var offset: Dp
) : Modifier.Node(),
    CompositionLocalConsumerModifierNode,
    FocusEventModifierNode,
    DrawModifierNode {

    private var focused = false
    private var cachedSize = Size.Unspecified
    private var cachedDirection = LayoutDirection.Ltr
    private var cachedDensity = Float.NaN
    private var cachedShape: Shape? = null
    private var cachedOffset = Dp.Unspecified
    private var cachedStrokePx = 0f
    private var cachedOutPx = 0f
    private var cachedOutline: Outline? = null

    fun updateParams(shape: Shape, focusColor: Color?, tinted: Boolean, offset: Dp) {
        val invalidateGeometry = this.shape != shape || this.offset != offset
        val invalidateColor = this.focusColor != focusColor || this.tinted != tinted
        this.shape = shape
        this.focusColor = focusColor
        this.tinted = tinted
        this.offset = offset
        if (invalidateGeometry) {
            cachedSize = Size.Unspecified
        }
        if (focused && (invalidateGeometry || invalidateColor)) {
            invalidateDraw()
        }
    }

    override fun onFocusEvent(focusState: FocusState) {
        val nowFocused = focusState.isFocused
        if (focused != nowFocused) {
            focused = nowFocused
            invalidateDraw()
        }
    }

    override fun ContentDrawScope.draw() {
        drawContent()
        if (!focused || size.width <= 0f || size.height <= 0f) return
        val ringColor = focusColor ?: (
            if (tinted) (currentValueOf(LocalClayTintedPalette)?.colors ?: currentValueOf(LocalOpenfyDarkColors))
            else currentValueOf(LocalOpenfyColors)
        ).focus
        if (
            cachedSize != size ||
            cachedDirection != layoutDirection ||
            cachedDensity != density ||
            cachedShape != shape ||
            cachedOffset != offset
        ) {
            cachedSize = size
            cachedDirection = layoutDirection
            cachedDensity = density
            cachedShape = shape
            cachedOffset = offset
            cachedStrokePx = 2.dp.toPx()
            cachedOutPx = offset.toPx() + cachedStrokePx / 2f
            val expanded = Size(size.width + cachedOutPx * 2f, size.height + cachedOutPx * 2f)
            cachedOutline = shape.createOutline(expanded, layoutDirection, this)
        }
        val outline = cachedOutline ?: return
        translate(left = -cachedOutPx, top = -cachedOutPx) {
            drawOutline(outline, color = ringColor, style = Stroke(width = cachedStrokePx))
        }
    }
}

/**
 * Composable shorthand for the four-tier Lila Clay v2 modifier reading the active [OpenfyTheme].
 */
@Composable
internal fun Modifier.clay(
    tier: ClayTier,
    shape: Shape = clayCardShape(OpenfyTheme.clay),
    moldedVariant: ClayMoldedVariant = ClayMoldedVariant.Surface,
    backgroundColor: Color? = null,
    backgroundBrush: (() -> Brush)? = null,
    slimWell: Boolean = false,
    accentRim: Boolean = false,
    tinted: Boolean = false,
    enabled: Boolean = true,
    selected: Boolean = false,
    pressed: Boolean = false,
    focusable: Boolean = false,
    focusOffset: Dp = 3.dp,
    clipContent: Boolean = true
): Modifier = clay(
    tier = tier,
    shape = shape,
    colors = OpenfyTheme.colors,
    clay = OpenfyTheme.clay,
    dark = OpenfyTheme.isDark,
    moldedVariant = moldedVariant,
    backgroundColor = backgroundColor,
    backgroundBrush = backgroundBrush,
    slimWell = slimWell,
    accentRim = accentRim,
    tinted = tinted,
    tintedPalette = if (tinted) LocalClayTintedPalette.current else null,
    darkFallbackColors = OpenfyTheme.darkColors,
    darkFallbackClay = OpenfyTheme.darkClay,
    enabled = enabled,
    selected = selected,
    pressed = pressed,
    focusable = focusable,
    focusOffset = focusOffset,
    clipContent = clipContent
)

/**
 * Clay v2 four-tier surface modifier ported from `mockups/lib/styles.mjs`:
 * - [ClayTier.Slab]: flat canvas with zero shadow or rim.
 * - [ClayTier.Molded]: two-layer outer drop (contact + ambient RenderNode `.shadow()` pair) + cached clipped
 *   inner top-left highlight, dark lit top rim, and bottom-right shade.
 * - [ClayTier.Pebble]: deeper x1.6 outer drop + colored `pebbleBounce` glow + top-left radial `pebbleGloss`.
 *   Used ONLY for player play/pause in MiniPlayer and FullPlayer.
 * - [ClayTier.Well]: `well` fill + carved inner top-left cast shadow + bottom-right catch light + 1.5 dp
 *   `boundary` inset rim (or 2 dp `accent` rim when [accentRim] is true).
 */
@Composable
internal fun Modifier.clay(
    tier: ClayTier,
    shape: Shape,
    colors: OpenfyColors,
    clay: OpenfyClayTokens,
    dark: Boolean = OpenfyTheme.isDark,
    moldedVariant: ClayMoldedVariant = ClayMoldedVariant.Surface,
    backgroundColor: Color? = null,
    backgroundBrush: (() -> Brush)? = null,
    slimWell: Boolean = false,
    accentRim: Boolean = false,
    tinted: Boolean = false,
    tintedPalette: ClayResolvedPalette? = if (tinted) LocalClayTintedPalette.current else null,
    darkFallbackColors: OpenfyColors = OpenfyTheme.darkColors,
    darkFallbackClay: OpenfyClayTokens = OpenfyTheme.darkClay,
    enabled: Boolean = true,
    selected: Boolean = false,
    pressed: Boolean = false,
    focusable: Boolean = false,
    focusOffset: Dp = 3.dp,
    clipContent: Boolean = true
): Modifier {
    val resolved = clayEffectivePalette(colors, clay, dark, tinted, tintedPalette, darkFallbackColors, darkFallbackClay)
    val effColors = resolved.colors
    val effClay = resolved.clay
    val dark = resolved.dark
    val effectiveTier = when {
        pressed && tier == ClayTier.Molded && moldedVariant != ClayMoldedVariant.Accent -> ClayTier.Well
        selected && tier == ClayTier.Molded -> ClayTier.Well
        else -> tier
    }
    val focusMod = if (focusable) {
        Modifier.clayFocusRing(shape = shape, focusColor = effColors.focus, tinted = tinted, offset = focusOffset)
    } else Modifier

    if (effectiveTier == ClayTier.Slab) {
        val fillMod = if (backgroundColor != null && backgroundColor.alpha > 0f) {
            Modifier.then(if (clipContent) Modifier.clip(shape) else Modifier).background(backgroundColor, shape)
        } else Modifier
        return this.then(focusMod).then(fillMod)
    }

    val spec = clayTierSpec(
        tier = effectiveTier,
        variant = moldedVariant,
        enabled = enabled,
        pressed = pressed
    )

    val resolvedFill = backgroundColor ?: when (effectiveTier) {
        ClayTier.Pebble -> if (enabled) effClay.pebbleFill else effColors.surface
        ClayTier.Well -> effClay.well
        ClayTier.Molded -> when (moldedVariant) {
            ClayMoldedVariant.Surface, ClayMoldedVariant.CardLight -> effColors.surface
            ClayMoldedVariant.Control -> if (enabled) effColors.raised else effColors.surface
            ClayMoldedVariant.Shell -> if (dark) effColors.raised else effColors.surface
            ClayMoldedVariant.Accent -> if (enabled) effColors.accent else effColors.surface
        }
        ClayTier.Slab -> Color.Transparent
    }

    // Single outer-drop shadow system: two RenderNode `.shadow()` layers (ambient + contact).
    val twoLayerShadow = if (enabled && !pressed && spec.ambientElevation > 0.dp) {
        Modifier
            .shadow(
                elevation = spec.ambientElevation,
                shape = shape,
                clip = false,
                ambientColor = resolved.dropAmbient,
                spotColor = resolved.dropAmbient
            )
            .shadow(
                elevation = spec.contactElevation,
                shape = shape,
                clip = false,
                ambientColor = resolved.dropContact,
                spotColor = resolved.dropContact
            )
    } else Modifier

    // Blur outer paint is reserved ONLY for the Pebble bounce glow; Wells get a crisp zero-blur bottom-right catch lip.
    val outerAccentGlow = when {
        effectiveTier == ClayTier.Pebble && enabled && !pressed -> Modifier.drawWithCache {
            if (size.width <= 0f || size.height <= 0f) {
                return@drawWithCache onDrawBehind {}
            }
            val outline = shape.createOutline(size, layoutDirection, this)
            val composePath = Path().apply { addOutline(outline) }
            val androidPath = android.graphics.Path(composePath.asAndroidPath())
            val bouncePaint = clayBlurPaint(effClay.pebbleBounce, 14.dp.toPx())
            val bounceDyPx = 7.dp.toPx()
            onDrawBehind {
                drawIntoCanvas { canvas ->
                    val native = canvas.nativeCanvas
                    native.save()
                    native.translate(0f, bounceDyPx)
                    native.drawPath(androidPath, bouncePaint)
                    native.restore()
                }
            }
        }
        effectiveTier == ClayTier.Well && enabled -> Modifier.drawWithCache {
            if (size.width <= 0f || size.height <= 0f) {
                return@drawWithCache onDrawBehind {}
            }
            val outline = shape.createOutline(size, layoutDirection, this)
            val lipColor = if (dark) Color.White.copy(alpha = 0.08f) else Color.White.copy(alpha = 0.65f)
            val lipDxPx = 1.dp.toPx()
            val lipDyPx = 1.5.dp.toPx()
            val lipStroke = Stroke(width = 1.dp.toPx())
            onDrawBehind {
                translate(left = lipDxPx, top = lipDyPx) {
                    drawOutline(outline, color = lipColor, style = lipStroke)
                }
            }
        }
        else -> Modifier
    }

    val innerSculpt = Modifier.drawWithCache {
        if (size.width <= 0f || size.height <= 0f) {
            return@drawWithCache onDrawWithContent { drawContent() }
        }
        val outline = shape.createOutline(size, layoutDirection, this)
        val composePath = Path().apply { addOutline(outline) }
        val androidShape = android.graphics.Path(composePath.asAndroidPath())
        val margin = 48.dp.toPx()
        val inversePath = android.graphics.Path().apply {
            fillType = android.graphics.Path.FillType.EVEN_ODD
            addRect(-margin, -margin, size.width + margin, size.height + margin, android.graphics.Path.Direction.CW)
            addPath(androidShape)
        }

        val glossBrush = if (effectiveTier == ClayTier.Pebble && enabled && !pressed) {
            Brush.radialGradient(
                colors = listOf(effClay.pebbleGloss, Color.Transparent),
                center = Offset(size.width * 0.28f, size.height * 0.14f),
                radius = maxOf(size.width, size.height) * 0.78f
            )
        } else null

        val isAccentMolded = effectiveTier == ClayTier.Molded && moldedVariant == ClayMoldedVariant.Accent
        val topLightColor = when {
            effectiveTier == ClayTier.Pebble -> effClay.pebbleGloss
            isAccentMolded -> Color.White.copy(alpha = if (dark) 0.20f else 0.24f)
            else -> effClay.highlight
        }
        val bottomShadeColor = when {
            effectiveTier == ClayTier.Pebble -> if (dark) effClay.shade else effClay.pressed
            isAccentMolded -> effColors.scrim.copy(alpha = if (dark) 0.34f else 0.30f)
            else -> effClay.shade
        }

        val moldedHighlightPaint = if ((effectiveTier == ClayTier.Molded || effectiveTier == ClayTier.Pebble) && enabled && !pressed) {
            clayBlurPaint(topLightColor, spec.innerHighlightBlur.toPx())
        } else null
        val moldedShadePaint = if ((effectiveTier == ClayTier.Molded || effectiveTier == ClayTier.Pebble) && enabled && !pressed) {
            clayBlurPaint(bottomShadeColor, spec.innerShadeBlur.toPx())
        } else null
        val darkTopRimPaint = if (effectiveTier == ClayTier.Molded && dark && enabled && !pressed && !isAccentMolded) {
            val rimAlpha = if (moldedVariant == ClayMoldedVariant.Shell) 0.22f else 0.15f
            clayBlurPaint(Color.White.copy(alpha = rimAlpha), 0.75.dp.toPx())
        } else null

        val wellCastWidePaint = if (effectiveTier == ClayTier.Well && enabled) {
            val castColor = when {
                pressed && dark -> effColors.scrim.copy(alpha = 0.96f)
                pressed -> effClay.pressed
                dark -> effColors.scrim.copy(alpha = 0.90f)
                else -> effClay.dropContact.copy(alpha = (effClay.dropContact.alpha * 0.95f).coerceIn(0f, 1f))
            }
            clayBlurPaint(castColor, if (slimWell) 6.dp.toPx() else 9.dp.toPx())
        } else null
        val wellCastTightPaint = if (effectiveTier == ClayTier.Well && enabled) {
            val tightColor = if (dark) effColors.scrim.copy(alpha = 0.85f) else effClay.dropContact.copy(alpha = 0.22f)
            clayBlurPaint(tightColor, if (slimWell) 2.5.dp.toPx() else 3.5.dp.toPx())
        } else null
        val wellCatchLightPaint = if (effectiveTier == ClayTier.Well && enabled) {
            val catchColor = if (dark) effColors.accent.copy(alpha = 0.16f) else effClay.highlight
            clayBlurPaint(catchColor, if (slimWell) 4.dp.toPx() else 5.5.dp.toPx())
        } else null

        val rimStrokeWidthPx = when {
            effectiveTier == ClayTier.Well && !enabled -> (1.dp * 2f).toPx()
            effectiveTier == ClayTier.Well && accentRim -> (2.dp * 2f).toPx()
            effectiveTier == ClayTier.Well -> (1.5.dp * 2f).toPx()
            effectiveTier == ClayTier.Molded && !enabled -> (1.dp * 2f).toPx()
            else -> 0f
        }
        val rimColor = when {
            effectiveTier == ClayTier.Well && !enabled -> effColors.line
            effectiveTier == ClayTier.Well && accentRim -> effColors.accent
            effectiveTier == ClayTier.Well -> effClay.boundary
            effectiveTier == ClayTier.Molded && !enabled -> effClay.boundary.copy(alpha = 0.50f)
            else -> Color.Transparent
        }

        val hlOffPx = spec.innerHighlightOffset.toPx()
        val shOffPx = spec.innerShadeOffset.toPx()
        val topRimDyPx = if (moldedVariant == ClayMoldedVariant.Shell) 1.5.dp.toPx() else 1.dp.toPx()
        val wellCastDxPx = (if (slimWell) 3.dp else 4.5.dp).toPx()
        val wellCastDyPx = (if (slimWell) 4.dp else 6.dp).toPx()
        val wellTightDxPx = (if (slimWell) 1.5.dp else 2.dp).toPx()
        val wellTightDyPx = (if (slimWell) 2.dp else 2.5.dp).toPx()
        val wellCatchDxPx = -(if (slimWell) 2.dp else 2.5.dp).toPx()
        val wellCatchDyPx = -(if (slimWell) 2.5.dp else 3.5.dp).toPx()

        onDrawWithContent {
            // 1. Opaque clay fill, optional dynamic gradient brush, and optional Pebble radial gloss
            if (resolvedFill.alpha > 0f) {
                drawOutline(outline, color = resolvedFill)
            }
            if (backgroundBrush != null) {
                drawOutline(outline, brush = backgroundBrush())
            }
            if (glossBrush != null) {
                drawOutline(outline, brush = glossBrush)
            }

            // 2. Sculptural inset lighting (above fill, below content — matching CSS box-shadow: inset)
            drawIntoCanvas { canvas ->
                val native = canvas.nativeCanvas
                native.save()
                native.clipPath(androidShape)
                if (moldedShadePaint != null) {
                    native.save()
                    native.translate(-shOffPx, -shOffPx)
                    native.drawPath(inversePath, moldedShadePaint)
                    native.restore()
                }
                if (moldedHighlightPaint != null) {
                    native.save()
                    native.translate(hlOffPx, hlOffPx)
                    native.drawPath(inversePath, moldedHighlightPaint)
                    native.restore()
                }
                if (darkTopRimPaint != null) {
                    native.save()
                    native.translate(0f, topRimDyPx)
                    native.drawPath(inversePath, darkTopRimPaint)
                    native.restore()
                }
                if (wellCastWidePaint != null) {
                    native.save()
                    native.translate(wellCastDxPx, wellCastDyPx)
                    native.drawPath(inversePath, wellCastWidePaint)
                    native.restore()
                }
                if (wellCastTightPaint != null) {
                    native.save()
                    native.translate(wellTightDxPx, wellTightDyPx)
                    native.drawPath(inversePath, wellCastTightPaint)
                    native.restore()
                }
                if (wellCatchLightPaint != null) {
                    native.save()
                    native.translate(wellCatchDxPx, wellCatchDyPx)
                    native.drawPath(inversePath, wellCatchLightPaint)
                    native.restore()
                }
                native.restore()
            }

            // 3. Child content
            drawContent()

            // 4. Crisp 1.5 dp inset boundary rim (or 2 dp accent rim), clipped to shape even when clipContent is false
            if (rimStrokeWidthPx > 0f && rimColor.alpha > 0f) {
                clipPath(composePath) {
                    drawOutline(outline, color = rimColor, style = Stroke(width = rimStrokeWidthPx))
                }
            }
        }
    }

    return this
        .then(focusMod)
        .then(outerAccentGlow)
        .then(twoLayerShadow)
        .then(if (clipContent) Modifier.clip(shape) else Modifier)
        .then(innerSculpt)
}

private data class ClayTierSpec(
    val contactElevation: Dp,
    val ambientElevation: Dp,
    val innerHighlightOffset: Dp,
    val innerHighlightBlur: Dp,
    val innerShadeOffset: Dp,
    val innerShadeBlur: Dp
)

private fun clayTierSpec(
    tier: ClayTier,
    variant: ClayMoldedVariant,
    enabled: Boolean,
    pressed: Boolean
): ClayTierSpec {
    if (!enabled || pressed || tier == ClayTier.Well || tier == ClayTier.Slab) {
        return ClayTierSpec(0.dp, 0.dp, 0.dp, 0.dp, 0.dp, 0.dp)
    }
    if (tier == ClayTier.Pebble) {
        return ClayTierSpec(
            contactElevation = 4.dp,
            ambientElevation = 16.dp,
            innerHighlightOffset = 3.dp,
            innerHighlightBlur = 4.dp,
            innerShadeOffset = 3.5.dp,
            innerShadeBlur = 6.dp
        )
    }
    return when (variant) {
        ClayMoldedVariant.Shell -> ClayTierSpec(
            contactElevation = 3.dp,
            ambientElevation = 14.dp,
            innerHighlightOffset = 2.5.dp,
            innerHighlightBlur = 3.5.dp,
            innerShadeOffset = 3.5.dp,
            innerShadeBlur = 6.dp
        )
        ClayMoldedVariant.Surface -> ClayTierSpec(
            contactElevation = 2.dp,
            ambientElevation = 10.dp,
            innerHighlightOffset = 2.dp,
            innerHighlightBlur = 3.dp,
            innerShadeOffset = 3.dp,
            innerShadeBlur = 5.dp
        )
        ClayMoldedVariant.CardLight -> ClayTierSpec(
            contactElevation = 1.5.dp,
            ambientElevation = 6.dp,
            innerHighlightOffset = 2.dp,
            innerHighlightBlur = 2.5.dp,
            innerShadeOffset = 2.5.dp,
            innerShadeBlur = 4.5.dp
        )
        ClayMoldedVariant.Control -> ClayTierSpec(
            contactElevation = 1.5.dp,
            ambientElevation = 6.dp,
            innerHighlightOffset = 2.dp,
            innerHighlightBlur = 2.5.dp,
            innerShadeOffset = 2.5.dp,
            innerShadeBlur = 4.5.dp
        )
        ClayMoldedVariant.Accent -> ClayTierSpec(
            contactElevation = 2.dp,
            ambientElevation = 8.dp,
            innerHighlightOffset = 2.dp,
            innerHighlightBlur = 3.dp,
            innerShadeOffset = 2.5.dp,
            innerShadeBlur = 4.5.dp
        )
    }
}

private fun clayBlurPaint(color: Color, blurPx: Float): android.graphics.Paint =
    android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
        style = android.graphics.Paint.Style.FILL
        this.color = color.toArgb()
        if (blurPx > 0.5f) {
            maskFilter = BlurMaskFilter(blurPx, BlurMaskFilter.Blur.NORMAL)
        }
    }

/**
 * Backward-compatible overload used by screens outside the I3 write list (WallpaperSettings, SpotifyImportScreen).
 * Delegates cleanly to the v2 [ClayTier.Molded] engine without reading animated lambdas during composition.
 */
@Composable
@Suppress("UNUSED_PARAMETER")
internal fun Modifier.clay(
    shape: Shape = clayCardShape(),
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
    val variant = when {
        elevation >= 10.dp -> ClayMoldedVariant.Shell
        elevation <= 4.dp -> ClayMoldedVariant.Control
        else -> ClayMoldedVariant.Surface
    }
    val pressScaleMod = if (pressProgress != null) {
        Modifier.graphicsLayer {
            val p = pressProgress().coerceIn(0f, 1f)
            if (p > 0.0005f) {
                val scale = 1f - 0.03f * p
                scaleX = scale
                scaleY = scale
            }
        }
    } else Modifier
    val drawDeferredMod = if (pressProgress != null || yOffsetPx != null) {
        Modifier.drawWithCache {
            if (size.width <= 0f || size.height <= 0f) {
                return@drawWithCache onDrawWithContent { drawContent() }
            }
            val outline = shape.createOutline(size, layoutDirection, this)
            val path = Path().apply { addOutline(outline) }
            val insetStrokePx = 3.dp.toPx()
            val insetBrush = Brush.linearGradient(
                0f to clay.pressed.copy(alpha = (clay.pressed.alpha * 0.72f).coerceIn(0f, 1f)),
                0.55f to clay.pressed.copy(alpha = (clay.pressed.alpha * 0.16f).coerceIn(0f, 1f)),
                1f to Color.Transparent,
                start = Offset.Zero,
                end = Offset(size.width, size.height)
            )
            onDrawWithContent {
                drawContent()
                val p = pressProgress?.invoke()?.coerceIn(0f, 1f) ?: 0f
                if (p > 0.01f) {
                    clipPath(path) {
                        drawOutline(outline, brush = insetBrush, alpha = p)
                        drawOutline(outline, color = clay.boundary, style = Stroke(width = insetStrokePx), alpha = p * 0.9f)
                    }
                } else {
                    yOffsetPx?.invoke()
                }
            }
        }
    } else Modifier
    return this
        .then(pressScaleMod)
        .clay(
            tier = ClayTier.Molded,
            shape = shape,
            colors = colors,
            clay = clay,
            moldedVariant = variant,
            backgroundColor = backgroundColor,
            tinted = tinted,
            enabled = elevation > 0.dp
        )
        .then(drawDeferredMod)
}

/**
 * Reusable selectable clay card modifier (deduplicating ThemePicker and BrandingPicker):
 * unselected cards are molded neutral; selected cards carve into a well with an accent rim.
 * Press feedback wraps `.clay(...)` so the entire clay surface and shadow squash together.
 */
@Composable
internal fun Modifier.claySelectableCard(
    selected: Boolean,
    shape: Shape,
    colors: OpenfyColors,
    clay: OpenfyClayTokens,
    dark: Boolean = OpenfyTheme.isDark,
    enabled: Boolean = true,
    moldedVariant: ClayMoldedVariant = ClayMoldedVariant.Control
): Modifier = this
    .clayPressFeedback(clay, shape, enabled = enabled, scaleTarget = 0.97f)
    .clay(
        tier = if (selected) ClayTier.Well else ClayTier.Molded,
        shape = shape,
        colors = colors,
        clay = clay,
        dark = dark,
        moldedVariant = moldedVariant,
        accentRim = selected,
        enabled = enabled,
        focusable = true
    )

/**
 * Draw-phase transient deboss press feedback: deeper inner deboss + scale 0.97 when motion is active,
 * and pure recessed shading with ZERO squash when reduced motion / animator duration scale 0 is active.
 * Apply BEFORE `.clay(...)` so the entire surface, shadow, and content squash together.
 */
internal fun Modifier.clayPressFeedback(
    clay: OpenfyClayTokens,
    shape: Shape = clayCardShape(clay),
    enabled: Boolean = true,
    scaleTarget: Float = 0.97f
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
    private var cachedPath: Path? = null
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

    private fun motionAllowed(): Boolean =
        currentValueOf(LocalMotionUiConfig).active && !currentValueOf(LocalReducedMotion)

    private fun animateTo(target: Float) {
        if (!isAttached) return
        val allowMotion = motionAllowed()
        val config = currentValueOf(LocalMotionUiConfig)
        pressJob?.cancel()
        pressJob = coroutineScope.launch {
            if (!allowMotion) {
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
        val allowMotion = motionAllowed()
        return layout(placeable.width, placeable.height) {
            placeable.placeWithLayer(0, 0) {
                val p = pressProgress.value
                if (allowMotion && p > 0.0005f) {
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
            val outline = shape.createOutline(size, layoutDirection, this)
            cachedOutline = outline
            cachedPath = Path().apply { addOutline(outline) }
            cachedInsetBrush = Brush.linearGradient(
                0f to clay.pressed.copy(alpha = (clay.pressed.alpha * 0.78f).coerceIn(0f, 1f)),
                0.55f to clay.pressed.copy(alpha = (clay.pressed.alpha * 0.18f).coerceIn(0f, 1f)),
                1f to Color.Transparent,
                start = Offset.Zero,
                end = Offset(size.width, size.height)
            )
        }
        val outline = cachedOutline ?: return
        val path = cachedPath ?: return
        val insetBrush = cachedInsetBrush ?: return
        clipPath(path) {
            drawOutline(outline, brush = insetBrush, alpha = p)
            drawOutline(
                outline,
                color = clay.boundary,
                style = Stroke(width = 3.dp.toPx()),
                alpha = p * 0.9f
            )
        }
    }
}

/**
 * Flat `3.dp` start-edge rounded vertical accent bar for active song/queue rows (zero row shadow).
 */
internal fun Modifier.activeTrackAccentBar(
    color: Color,
    active: Boolean,
    width: Dp = 3.dp,
    verticalInset: Dp = 0.dp
): Modifier = if (!active) this else this.drawWithContent {
    drawContent()
    val barW = width.toPx()
    val insetY = verticalInset.toPx().coerceAtMost(size.height * 0.35f)
    val barH = (size.height - insetY * 2f).coerceAtLeast(barW)
    val x = if (layoutDirection == LayoutDirection.Rtl) size.width - barW - 2.dp.toPx() else 2.dp.toPx()
    if (verticalInset > 0.dp) {
        drawRoundRect(
            color = color,
            topLeft = Offset(x, insetY),
            size = Size(barW, barH),
            cornerRadius = CornerRadius(barW / 2f, barW / 2f)
        )
    } else {
        val rawX = if (layoutDirection == LayoutDirection.Rtl) size.width - barW else 0f
        drawRect(color, topLeft = Offset(rawX, 0f), size = Size(barW, size.height))
    }
}

/**
 * Smooth opaque scroll-edge fade into `bgColor` whenever content scrolls past top or bottom edges.
 * Caches both vertical gradients in `drawWithCache` so scrolling performs zero per-frame allocations.
 */
internal fun Modifier.clayScrollEdgeFade(
    scrollState: ScrollableState,
    bgColor: Color,
    fadeHeight: Dp = 28.dp
): Modifier = this.drawWithCache {
    val h = fadeHeight.toPx().coerceAtMost(size.height * 0.25f)
    val topBrush = if (h > 0f) {
        Brush.verticalGradient(
            0f to bgColor,
            1f to bgColor.copy(alpha = 0f),
            startY = 0f,
            endY = h
        )
    } else null
    val bottomBrush = if (h > 0f) {
        Brush.verticalGradient(
            0f to bgColor.copy(alpha = 0f),
            1f to bgColor,
            startY = size.height - h,
            endY = size.height
        )
    } else null
    val fadeSize = Size(size.width, h)
    val bottomTopLeft = Offset(0f, size.height - h)
    onDrawWithContent {
        drawContent()
        if (topBrush != null && scrollState.canScrollBackward) {
            drawRect(brush = topBrush, topLeft = Offset.Zero, size = fadeSize)
        }
        if (bottomBrush != null && scrollState.canScrollForward) {
            drawRect(brush = bottomBrush, topLeft = bottomTopLeft, size = fadeSize)
        }
    }
}

/**
 * Crisp 3-bar staggered equalizer for Clay active song rows.
 * Keeps staggered bar heights (50%/100%/70%) even when paused so it never collapses to a leading ellipsis (`...`).
 */
@Composable
internal fun ClayEqualizerBars(
    playing: Boolean,
    color: Color,
    modifier: Modifier = Modifier
) {
    val motion = LocalMotionUiConfig.current
    if (playing && motion.active) {
        MotionEqualizer(playing = true, color = color, modifier = modifier)
    } else {
        Box(
            modifier.drawWithCache {
                val barW = (size.width * 0.22f).coerceAtLeast(2.dp.toPx())
                val gap = ((size.width - barW * 3f) / 2f).coerceAtLeast(1.dp.toPx())
                val corner = CornerRadius(barW / 2f, barW / 2f)
                val heights = floatArrayOf(0.50f, 1.0f, 0.70f)
                onDrawBehind {
                    for (i in 0..2) {
                        val h = (size.height * heights[i]).coerceAtLeast(barW)
                        val x = i * (barW + gap)
                        drawRoundRect(
                            color = color,
                            topLeft = Offset(x, size.height - h),
                            size = Size(barW, h),
                            cornerRadius = corner
                        )
                    }
                }
            }
        )
    }
}

@Composable
internal fun TopBarClayAction(
    icon: ImageVector,
    label: String,
    tinted: Boolean = false,
    tintedPalette: ClayResolvedPalette? = LocalClayTintedPalette.current,
    onClick: () -> Unit
) {
    ClayIconPillButton(icon = icon, label = label, tinted = tinted, tintedPalette = tintedPalette, onClick = onClick)
}

@Composable
internal fun ClayIconPillButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    enabled: Boolean = true,
    selected: Boolean = false,
    tinted: Boolean = false,
    tintedPalette: ClayResolvedPalette? = LocalClayTintedPalette.current,
    pillSize: Dp = 42.dp,
    iconSize: Dp = 21.dp,
    modifier: Modifier = Modifier
) {
    val resolved = clayEffectivePalette(
        OpenfyTheme.colors,
        OpenfyTheme.clay,
        OpenfyTheme.isDark,
        tinted,
        tintedPalette,
        OpenfyTheme.darkColors,
        OpenfyTheme.darkClay
    )
    val colors = resolved.colors
    val clay = resolved.clay
    val iconTint = when {
        !enabled -> colors.textMuted
        selected -> colors.accent
        else -> colors.text
    }
    Box(
        modifier = modifier
            .size(48.dp)
            .clayFocusRing(CircleShape, focusColor = colors.focus, tinted = tinted, offset = 3.dp)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                enabled = enabled,
                role = Role.Button,
                onClick = onClick
            ),
        contentAlignment = Alignment.Center
    ) {
        Box(
            Modifier
                .size(pillSize)
                .clayPressFeedback(clay, CircleShape, enabled = enabled, scaleTarget = 0.97f)
                .clay(
                    tier = if (selected) ClayTier.Well else ClayTier.Molded,
                    shape = CircleShape,
                    colors = colors,
                    clay = clay,
                    dark = resolved.dark,
                    moldedVariant = ClayMoldedVariant.Control,
                    slimWell = selected,
                    tinted = tinted,
                    tintedPalette = resolved,
                    enabled = enabled
                ),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                icon,
                contentDescription = label,
                tint = iconTint,
                modifier = Modifier.size(iconSize)
            )
        }
    }
}

/**
 * Page-level primary action ("Reproducir"): accent-filled molded pill with NO gloss and NO bounce glow.
 */
@Composable
internal fun ClayPrimaryButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    tinted: Boolean = false,
    tintedPalette: ClayResolvedPalette? = LocalClayTintedPalette.current,
    content: @Composable RowScope.() -> Unit
) {
    val resolved = clayEffectivePalette(
        OpenfyTheme.colors,
        OpenfyTheme.clay,
        OpenfyTheme.isDark,
        tinted,
        tintedPalette,
        OpenfyTheme.darkColors,
        OpenfyTheme.darkClay
    )
    val colors = resolved.colors
    val clay = resolved.clay
    val shape = clayControlShape(clay)
    val contentColor = if (enabled) colors.onAccent else colors.textMuted
    Box(
        modifier = modifier
            .defaultMinSize(minHeight = 48.dp)
            .alpha(if (enabled) 1f else 0.46f)
            .clayPressFeedback(clay, shape, enabled = enabled, scaleTarget = 0.97f)
            .clay(
                tier = ClayTier.Molded,
                shape = shape,
                colors = colors,
                clay = clay,
                dark = resolved.dark,
                moldedVariant = ClayMoldedVariant.Accent,
                tinted = tinted,
                tintedPalette = resolved,
                enabled = enabled,
                focusable = true
            )
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 12.dp),
        contentAlignment = Alignment.Center
    ) {
        CompositionLocalProvider(LocalContentColor provides contentColor) {
            ProvideTextStyle(MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.Center,
                    content = content
                )
            }
        }
    }
}

/**
 * Secondary button ("Aleatorio", "Importar", "Crear playlist"): lighter molded neutral clay pill.
 */
@Composable
internal fun ClaySecondaryButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    tinted: Boolean = false,
    tintedPalette: ClayResolvedPalette? = LocalClayTintedPalette.current,
    content: @Composable RowScope.() -> Unit
) {
    val resolved = clayEffectivePalette(
        OpenfyTheme.colors,
        OpenfyTheme.clay,
        OpenfyTheme.isDark,
        tinted,
        tintedPalette,
        OpenfyTheme.darkColors,
        OpenfyTheme.darkClay
    )
    val colors = resolved.colors
    val clay = resolved.clay
    val shape = clayControlShape(clay)
    val contentColor = if (!enabled) colors.textMuted else colors.text
    Box(
        modifier = modifier
            .defaultMinSize(minHeight = 48.dp)
            .alpha(if (enabled) 1f else 0.46f)
            .clayPressFeedback(clay, shape, enabled = enabled, scaleTarget = 0.97f)
            .clay(
                tier = ClayTier.Molded,
                shape = shape,
                colors = colors,
                clay = clay,
                dark = resolved.dark,
                moldedVariant = ClayMoldedVariant.Control,
                tinted = tinted,
                tintedPalette = resolved,
                enabled = enabled,
                focusable = true
            )
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .padding(horizontal = 18.dp, vertical = 12.dp),
        contentAlignment = Alignment.Center
    ) {
        CompositionLocalProvider(LocalContentColor provides contentColor) {
            ProvideTextStyle(MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.Center,
                    content = content
                )
            }
        }
    }
}

private fun Modifier.claySwitchOnTrack(
    shape: Shape,
    accentColor: Color,
    scrimColor: Color
): Modifier = this
    .clip(shape)
    .drawWithCache {
        if (size.width <= 0f || size.height <= 0f) {
            return@drawWithCache onDrawWithContent { drawContent() }
        }
        val outline = shape.createOutline(size, layoutDirection, this)
        val composePath = Path().apply { addOutline(outline) }
        val androidShape = android.graphics.Path(composePath.asAndroidPath())
        val margin = 24.dp.toPx()
        val inversePath = android.graphics.Path().apply {
            fillType = android.graphics.Path.FillType.EVEN_ODD
            addRect(-margin, -margin, size.width + margin, size.height + margin, android.graphics.Path.Direction.CW)
            addPath(androidShape)
        }
        val innerShadowPaint = clayBlurPaint(scrimColor.copy(alpha = 0.24f), 3.dp.toPx())
        val shadowDxPx = 1.5.dp.toPx()
        val shadowDyPx = 2.dp.toPx()
        onDrawWithContent {
            drawOutline(outline, color = accentColor)
            drawIntoCanvas { canvas ->
                val native = canvas.nativeCanvas
                native.save()
                native.clipPath(androidShape)
                native.translate(shadowDxPx, shadowDyPx)
                native.drawPath(inversePath, innerShadowPaint)
                native.restore()
            }
            drawContent()
        }
    }

/**
 * Carved well switch track + molded ceramic bead thumb, matching `mockups/lib/styles.mjs` `.clay-switch`.
 */
@Composable
internal fun ClaySwitch(
    checked: Boolean,
    enabled: Boolean = true,
    modifier: Modifier = Modifier
) {
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.clay
    val reduced = LocalReducedMotion.current || !LocalMotionUiConfig.current.active
    val thumbOffset by animateDpAsState(
        targetValue = if (checked) 28.dp else 4.dp,
        animationSpec = if (reduced) snap() else tween(140),
        label = "claySwitchThumb"
    )
    val trackShape = clayControlShape(clay)
    val trackModifier = if (checked) {
        Modifier.claySwitchOnTrack(
            shape = trackShape,
            accentColor = colors.accent,
            scrimColor = colors.scrim
        )
    } else {
        Modifier.clay(
            tier = ClayTier.Well,
            shape = trackShape,
            colors = colors,
            clay = clay,
            slimWell = true,
            accentRim = false,
            enabled = enabled
        )
    }
    Box(
        modifier = modifier
            .size(width = 54.dp, height = 30.dp)
            .alpha(if (enabled) 1f else 0.45f)
            .then(trackModifier),
        contentAlignment = Alignment.CenterStart
    ) {
        val offRimMod = if (!checked) {
            Modifier.drawWithContent {
                drawContent()
                val rimWidth = 1.5.dp.toPx()
                drawCircle(
                    color = clay.boundary,
                    radius = size.minDimension / 2f - rimWidth / 2f,
                    style = Stroke(width = rimWidth)
                )
            }
        } else Modifier
        Box(
            Modifier
                .offset(x = thumbOffset)
                .size(22.dp)
                .clay(
                    tier = ClayTier.Molded,
                    shape = CircleShape,
                    colors = colors,
                    clay = clay,
                    moldedVariant = ClayMoldedVariant.Control,
                    backgroundColor = colors.raised,
                    enabled = enabled
                )
                .then(offRimMod)
        )
    }
}

@Composable
internal fun ClaySwitchRow(
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    subtitle: String? = null
) {
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.clay
    val rowShape = clayInputShape(clay)
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clayFocusRing(rowShape, focusColor = colors.focus, offset = 3.dp)
            .clip(rowShape)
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
        ClaySwitch(checked = checked)
    }
}

@Composable
internal fun clayTextFieldColors(
    colors: OpenfyColors,
    clay: OpenfyClayTokens = OpenfyTheme.clay
): TextFieldColors {
    return OutlinedTextFieldDefaults.colors(
        focusedTextColor = colors.text,
        unfocusedTextColor = colors.text,
        focusedContainerColor = clay.well,
        unfocusedContainerColor = clay.well,
        focusedBorderColor = colors.focus,
        unfocusedBorderColor = clay.boundary,
        focusedLabelColor = colors.accent,
        unfocusedLabelColor = colors.textMuted,
        cursorColor = colors.accent
    )
}

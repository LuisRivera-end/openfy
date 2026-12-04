package app.openfy.android.ui

import android.graphics.RenderEffect
import android.graphics.Shader
import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.asComposeRenderEffect
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

internal val ClassicDockBackground = Color(0xff1f1f23).copy(alpha = 0.96f)
internal val ClassicLightDockBackground = Color(0xffffffff).copy(alpha = 0.96f)

internal enum class GlassLevel {
    Dock,
    MiniPlayer,
    Control,
    Surface
}

internal fun isGlass(style: OpenfyThemeStyle): Boolean = style == OpenfyThemeStyle.Glass

internal fun isLightGlass(style: OpenfyThemeStyle, dark: Boolean): Boolean =
    style == OpenfyThemeStyle.Glass && !dark

// API 31+ supports RenderEffect and live translucency; API 29-30 falls back to solid surfaces.
// App surfaces omit effectsEnabled so turning off Ambient Motion keeps Glass translucent.
internal fun isGlassTranslucent(
    effectsEnabled: Boolean = true,
    sdkInt: Int = Build.VERSION.SDK_INT
): Boolean = effectsEnabled && sdkInt >= Build.VERSION_CODES.S

internal fun glassFillColor(
    colors: OpenfyColors,
    blurCapable: Boolean = isGlassTranslucent()
): Color = if (blurCapable) colors.glass else colors.glassSolid

internal fun dockFillColor(
    colors: OpenfyColors,
    style: OpenfyThemeStyle,
    dark: Boolean,
    isTintedPage: Boolean,
    tintedGlassBg: Color,
    blurCapable: Boolean = isGlassTranslucent()
): Color = when {
    isTintedPage -> tintedGlassBg
    style == OpenfyThemeStyle.Plain && !dark -> ClassicLightDockBackground
    style == OpenfyThemeStyle.Minimal -> colors.surface
    !isGlass(style) -> ClassicDockBackground
    else -> glassFillColor(colors, blurCapable)
}

internal fun glassBorderColor(
    style: OpenfyThemeStyle,
    tokens: OpenfyStyleTokens,
    fallbackLine: Color
): Color = if (isGlass(style)) tokens.glassBorder else fallbackLine

internal fun glassCardBorderColor(
    style: OpenfyThemeStyle,
    tokens: OpenfyStyleTokens
): Color = if (isGlass(style)) tokens.cardBorder else Color.Transparent

internal fun glassShadowColor(
    style: OpenfyThemeStyle,
    tokens: OpenfyStyleTokens
): Color = if (isGlass(style)) tokens.glassShadow else Color.Black

internal fun glassTileColor(
    style: OpenfyThemeStyle,
    tokens: OpenfyStyleTokens,
    fallbackRaised: Color
): Color = if (isGlass(style)) tokens.tile else fallbackRaised

internal fun glassAccentSoft(
    style: OpenfyThemeStyle,
    tokens: OpenfyStyleTokens,
    fallbackAccent: Color
): Color = if (isGlass(style)) tokens.accentSoft else fallbackAccent

// Higher-contrast accent ink for compact labels over tinted glass pills in light mode.
internal fun glassAccentInk(
    style: OpenfyThemeStyle,
    dark: Boolean,
    tokens: OpenfyStyleTokens,
    fallbackAccent: Color
): Color = if (isLightGlass(style, dark)) tokens.accentHover else fallbackAccent

internal fun glassFavoritesBackdropTint(
    style: OpenfyThemeStyle,
    dark: Boolean,
    tokens: OpenfyStyleTokens,
    accent: Color
): Color = when {
    style == OpenfyThemeStyle.Plain && dark -> FavoriteArtworkColor
    style == OpenfyThemeStyle.Glass && dark -> tokens.favoritesTint
    else -> accent
}

@Composable
internal fun Modifier.openfyGlass(
    shape: Shape,
    level: GlassLevel = GlassLevel.Surface,
    translucent: Boolean = isGlassTranslucent()
): Modifier = openfyGlass(
    shape = shape,
    colors = OpenfyTheme.colors,
    style = OpenfyTheme.style,
    dark = OpenfyTheme.isDark,
    tokens = OpenfyTheme.tokens,
    level = level,
    translucent = translucent
)

internal fun Modifier.openfyGlass(
    shape: Shape,
    colors: OpenfyColors,
    style: OpenfyThemeStyle,
    dark: Boolean,
    tokens: OpenfyStyleTokens,
    level: GlassLevel = GlassLevel.Surface,
    translucent: Boolean = isGlassTranslucent()
): Modifier {
    if (!isGlass(style)) return this
    val light = !dark
    val shadowTint = glassShadowColor(style, tokens)
    val fill = glassFillColor(colors, translucent)

    return when (level) {
        GlassLevel.Dock -> {
            // Protective underlayer reaches ~98 % effective opacity over unblurred
            // scroll content so sharp list text never muddies dock labels while keeping a soft glass tint.
            val protectiveFill = if (translucent) {
                Modifier
                    .background(colors.glassSolid.copy(alpha = 0.90f))
                    .background(fill)
                    .background(glassSpecularSheen(light))
            } else {
                Modifier.background(fill)
            }
            this
                .shadow(if (light) 14.dp else 12.dp, shape, ambientColor = shadowTint, spotColor = shadowTint)
                .clip(shape)
                .then(protectiveFill)
                .border(1.dp, glassBorderColor(style, tokens, colors.line), shape)
        }
        GlassLevel.MiniPlayer -> {
            this
                .shadow(if (light) 12.dp else 10.dp, shape, ambientColor = shadowTint, spotColor = shadowTint)
                .clip(shape)
                .border(1.dp, glassBorderColor(style, tokens, colors.line), shape)
        }
        GlassLevel.Control -> {
            val shadowMod = if (light) {
                Modifier.shadow(5.dp, shape, ambientColor = shadowTint, spotColor = shadowTint)
            } else Modifier
            val sheenMod = if (translucent) Modifier.background(glassSpecularSheen(light)) else Modifier
            this
                .then(shadowMod)
                .clip(shape)
                .background(fill)
                .then(sheenMod)
                .border(1.dp, glassBorderColor(style, tokens, colors.line), shape)
        }
        GlassLevel.Surface -> {
            val shadowMod = if (light) {
                Modifier.shadow(4.dp, shape, ambientColor = shadowTint, spotColor = shadowTint)
            } else Modifier
            this
                .then(shadowMod)
                .clip(shape)
                .background(colors.surface)
                .border(1.dp, glassCardBorderColor(style, tokens), shape)
        }
    }
}

internal fun glassSpecularSheen(light: Boolean): Brush = Brush.verticalGradient(
    0f to Color.White.copy(alpha = if (light) 0.34f else 0.10f),
    0.45f to Color.White.copy(alpha = if (light) 0.08f else 0.02f),
    1f to Color.Transparent
)

// Subtle radial atmosphere behind plain-page content in Glass, tinted from the derived palette.
internal fun Modifier.glassAtmosphere(
    style: OpenfyThemeStyle,
    tokens: OpenfyStyleTokens,
    active: Boolean = true,
    yOffsetPx: () -> Float = { 0f }
): Modifier {
    if (!active || !isGlass(style)) return this
    val glow = tokens.atmosphereGlow
    // The offset is read at draw time, so a moving sticky header redraws without recomposing; the brush is cached
    // per size and offset.
    return this.drawWithCache {
        val offset = yOffsetPx()
        val radius = maxOf(size.width * 0.95f, 360.dp.toPx())
        val brush = Brush.radialGradient(0f to glow, 1f to Color.Transparent, center = Offset(size.width * 0.25f, -offset), radius = radius)
        onDrawBehind { if (size.width > 0f && size.height > 0f) drawRect(brush) }
    }
}

// Blurs content drawn inside the same composable on API 31+ (e.g. cover backdrop inside MiniPlayer).
internal fun Modifier.glassArtworkBlur(radius: Dp = 24.dp): Modifier =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        this.graphicsLayer {
            val px = radius.toPx()
            renderEffect = RenderEffect
                .createBlurEffect(px, px, Shader.TileMode.CLAMP)
                .asComposeRenderEffect()
        }
    } else this

// 2 dp keyboard focus ring in the palette's focus token (offset outside when space allows, inset on tight rows).
internal fun Modifier.openfyFocusRing(shape: Shape, offset: Dp = 2.dp): Modifier = composed {
    val colors = OpenfyTheme.colors
    if (OpenfyTheme.isClassic && OpenfyTheme.isDark) return@composed this
    var focused by remember { mutableStateOf(false) }
    this
        .onFocusChanged { focused = it.isFocused }
        .drawWithContent {
            drawContent()
            if (focused) {
                val strokePx = 2.dp.toPx()
                val outPx = offset.toPx() + strokePx / 2f
                val outlineSize = Size(size.width + outPx * 2f, size.height + outPx * 2f)
                val outline = shape.createOutline(outlineSize, layoutDirection, this)
                translate(left = -outPx, top = -outPx) {
                    drawOutline(outline, color = colors.focus, style = Stroke(width = strokePx))
                }
            }
        }
}

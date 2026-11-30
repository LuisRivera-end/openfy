package app.openfy.android.ui

import android.graphics.RenderEffect
import android.graphics.Shader
import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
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

// Companion Lila Glass tokens matching shared/themes/lilac-glass.json without modifying ThemesGenerated.kt.
private val LilacDarkGlassBorder = Color(0x1fffffff)
private val LilacLightGlassBorder = Color(0x38443264)
private val LilacDarkCardBorder = Color(0x1affffff)
private val LilacLightCardBorder = Color(0x26443264)
private val LilacDarkGlassShadow = Color(0x9905030a)
private val LilacLightGlassShadow = Color(0x2e271941)
private val LilacDarkTile = Color(0xff2a2438)
private val LilacLightTile = Color(0xffe6dff2)
private val LilacDarkAccentSoft = Color(0xffb5a6d6)
private val LilacLightAccentSoft = Color(0xff8c74cc)
private val LilacLightAccentStrong = Color(0xff5e46a3)
private val LilacDarkFavoritesTint = Color(0xff523b8a)
internal val ClassicDockBackground = Color(0xff1f1f23).copy(alpha = 0.96f)
internal val ClassicLightDockBackground = Color(0xffffffff).copy(alpha = 0.96f)

internal enum class GlassLevel {
    Dock,
    MiniPlayer,
    Control,
    Surface
}

internal fun isLilacGlass(colors: OpenfyColors): Boolean = colors == LilacGlassDark || colors == LilacGlassLight

internal fun isLightGlass(colors: OpenfyColors): Boolean = colors == LilacGlassLight

// API 31+ supports RenderEffect and live translucency; API 29-30 falls back to solid surfaces.
// App surfaces omit effectsEnabled so turning off Ambient Motion keeps Lila Glass translucent.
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
    isTintedPage: Boolean,
    tintedGlassBg: Color,
    blurCapable: Boolean = isGlassTranslucent()
): Color = when {
    isTintedPage -> tintedGlassBg
    colors == ClassicLight -> ClassicLightDockBackground
    colors == LilacMinimalDark || colors == LilacMinimalLight -> colors.surface
    !isLilacGlass(colors) -> ClassicDockBackground
    else -> glassFillColor(colors, blurCapable)
}

internal fun glassBorderColor(colors: OpenfyColors): Color = when {
    !isLilacGlass(colors) -> colors.line
    isLightGlass(colors) -> LilacLightGlassBorder
    else -> LilacDarkGlassBorder
}

internal fun lilacCardBorderColor(colors: OpenfyColors): Color = when {
    !isLilacGlass(colors) -> Color.Transparent
    isLightGlass(colors) -> LilacLightCardBorder
    else -> LilacDarkCardBorder
}

internal fun glassShadowColor(colors: OpenfyColors): Color = when {
    !isLilacGlass(colors) -> Color.Black
    isLightGlass(colors) -> LilacLightGlassShadow
    else -> LilacDarkGlassShadow
}

internal fun lilacTileColor(colors: OpenfyColors): Color = when {
    !isLilacGlass(colors) -> colors.raised
    isLightGlass(colors) -> LilacLightTile
    else -> LilacDarkTile
}

internal fun lilacAccentSoft(colors: OpenfyColors): Color = when {
    !isLilacGlass(colors) -> colors.accent
    isLightGlass(colors) -> LilacLightAccentSoft
    else -> LilacDarkAccentSoft
}

// Higher-contrast lilac ink for compact labels over tinted glass pills in light mode.
internal fun lilacAccentInk(colors: OpenfyColors): Color = when {
    isLightGlass(colors) -> LilacLightAccentStrong
    else -> colors.accent
}

internal fun lilacFavoritesBackdropTint(colors: OpenfyColors): Color = when (colors) {
    ClassicColors -> FavoriteArtworkColor
    LilacGlassDark -> LilacDarkFavoritesTint
    else -> colors.accent
}

internal fun Modifier.openfyGlass(
    shape: Shape,
    colors: OpenfyColors,
    level: GlassLevel = GlassLevel.Surface,
    translucent: Boolean = isGlassTranslucent()
): Modifier {
    if (!isLilacGlass(colors)) return this
    val light = isLightGlass(colors)
    val shadowTint = glassShadowColor(colors)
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
                .border(1.dp, glassBorderColor(colors), shape)
        }
        GlassLevel.MiniPlayer -> {
            this
                .shadow(if (light) 12.dp else 10.dp, shape, ambientColor = shadowTint, spotColor = shadowTint)
                .clip(shape)
                .border(1.dp, glassBorderColor(colors), shape)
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
                .border(1.dp, glassBorderColor(colors), shape)
        }
        GlassLevel.Surface -> {
            val shadowMod = if (light) {
                Modifier.shadow(4.dp, shape, ambientColor = shadowTint, spotColor = shadowTint)
            } else Modifier
            this
                .then(shadowMod)
                .clip(shape)
                .background(colors.surface)
                .border(1.dp, lilacCardBorderColor(colors), shape)
        }
    }
}

internal fun glassSpecularSheen(light: Boolean): Brush = Brush.verticalGradient(
    0f to Color.White.copy(alpha = if (light) 0.34f else 0.10f),
    0.45f to Color.White.copy(alpha = if (light) 0.08f else 0.02f),
    1f to Color.Transparent
)

// Subtle radial lilac atmosphere behind plain-page content, matching the approved mockups.
internal fun Modifier.lilacAtmosphere(
    colors: OpenfyColors,
    active: Boolean = true,
    yOffsetPx: () -> Float = { 0f }
): Modifier {
    if (!active || !isLilacGlass(colors)) return this
    val light = isLightGlass(colors)
    val glow = if (light) colors.accent.copy(alpha = 0.06f) else Color(0xff7d5cc6).copy(alpha = 0.16f)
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
internal fun Modifier.lilacArtworkBlur(radius: Dp = 24.dp): Modifier =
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
    if (colors == ClassicColors) return@composed this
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

package app.openfy.android.ui

import androidx.compose.animation.ExperimentalSharedTransitionApi
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material3.IconButton
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorProducer
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.lerp
import androidx.compose.ui.unit.offset
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import app.openfy.android.data.Song
import coil3.compose.AsyncImage
import java.io.File

private class InterpolatedRoundedShape(
    private val from: Dp,
    private val to: Dp,
    private val fraction: () -> Float
) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val radiusPx = with(density) { lerp(from, to, fraction()).toPx() }
        return Outline.Rounded(RoundRect(0f, 0f, size.width, size.height, CornerRadius(radiusPx, radiusPx)))
    }
}

/** Quick favourite toggle shown beside the title in every mini player variant. */
@Composable
private fun MiniFavoriteButton(
    favorite: Boolean,
    onFavorite: () -> Unit,
    title: String,
    activeTint: Color,
    inactiveTint: Color
) {
    val label = if (favorite) "${uiText("player.unfavorite")}: $title" else "${uiText("player.favorite")}: $title"
    IconButton(
        onClick = onFavorite,
        modifier = Modifier
            .sizeIn(minWidth = 44.dp, minHeight = 48.dp)
            .motionPressScale(MotionPressTier.Row)
            .semantics { contentDescription = label }
    ) {
        MotionFavoriteIcon(
            favorite = favorite,
            activeTint = activeTint,
            inactiveTint = inactiveTint,
            modifier = Modifier.size(22.dp)
        )
    }
}

@OptIn(ExperimentalSharedTransitionApi::class)
@Composable
internal fun MiniPlayer(
    song: Song,
    state: PlayerState,
    toggle: () -> Unit,
    next: () -> Unit,
    modifier: Modifier = Modifier,
    shape: Shape = RoundedCornerShape(16.dp),
    startPadding: Dp = 6.dp,
    glassColor: Color? = null,
    cornerFraction: (() -> Float)? = null,
    glassColorProvider: (() -> Color)? = null,
    tintedClay: Boolean = false,
    tintedClayPalette: ClayResolvedPalette? = null,
    minimalChromeSurface: State<Color>? = null,
    minimalChromeMuted: State<Color>? = null,
    isTintedMinimal: Boolean = false,
    sharedTransition: PlayerSharedTransition? = null,
    onFavorite: (() -> Unit)? = null,
    expand: () -> Unit
) {
    val colors = OpenfyTheme.colors
    if (OpenfyTheme.isMinimal) {
        MinimalMiniPlayer(
            song = song,
            state = state,
            toggle = toggle,
            next = next,
            onFavorite = onFavorite,
            modifier = modifier,
            chromeSurface = minimalChromeSurface,
            chromeMuted = minimalChromeMuted,
            isTintedPage = isTintedMinimal,
            sharedTransition = sharedTransition,
            expand = expand
        )
        return
    }
    val motion = LocalMotionUiConfig.current
    val lilacGlass = glassColor == null && glassColorProvider == null && OpenfyTheme.isGlass
    val clay = glassColor == null && glassColorProvider == null && OpenfyTheme.isClay
    val clayResolved = if (clay) clayEffectivePalette(colors, OpenfyTheme.clay, OpenfyTheme.isDark, tintedClay, tintedClayPalette, OpenfyTheme.darkColors, OpenfyTheme.darkClay) else null
    val clayColors = clayResolved?.colors ?: colors
    val clayTokens = clayResolved?.clay ?: OpenfyTheme.clay
    val material = glassColor == null && glassColorProvider == null && OpenfyTheme.material
    val artTint = !lilacGlass && !material && !clay
    val translucent = isGlassTranslucent()
    val context = LocalContext.current
    val reduced = LocalReducedMotion.current
    val dominant by produceState<Int?>(null, song.artwork, artTint) {
        value = if (artTint) CoverPalette.dominant(context, song.artwork) else null
    }
    val surfaceState = animateColorAsState(Color(CoverPalette.surface(dominant)),
        if (reduced) snap() else tween(300), label = "miniplayer cover tint")
    val size = 44.dp
    val activeShape = remember(shape, cornerFraction, clay, clayTokens) {
        val baseRadius = if (clay) clayTokens.radiusCard.dp else 16.dp
        when {
            cornerFraction != null -> InterpolatedRoundedShape(baseRadius, 31.dp, cornerFraction)
            clay -> clayCardShape(clayTokens)
            else -> shape
        }
    }
    val swipeOffset = remember { Animatable(0f) }
    val swipeShiftModifier = Modifier.graphicsLayer {
        val y = swipeOffset.value
        translationY = y
        if (motion.active && y < 0f) {
            val lift = (-y / 96.dp.toPx()).coerceIn(0f, 1f)
            val s = 1f + lift * 0.02f
            scaleX = s
            scaleY = s
        }
    }
    val sharedBoundsModifier = if (sharedTransition != null && motion.active) {
        with(sharedTransition.scope) {
            Modifier.sharedBounds(
                rememberSharedContentState("player-container"),
                animatedVisibilityScope = sharedTransition.visibility,
                boundsTransform = { _, _ -> motion.specs.defaultSpatial() }
            )
        }
    } else Modifier
    val sharedCoverModifier = if (sharedTransition != null && motion.active) {
        with(sharedTransition.scope) {
            Modifier.sharedElement(
                rememberSharedContentState("player-cover-${song.id}"),
                animatedVisibilityScope = sharedTransition.visibility,
                boundsTransform = { _, _ -> motion.specs.defaultSpatial() }
            )
        }
    } else Modifier
    val lightGlass = lilacGlass && isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark)
    val containerModifier = if (lilacGlass) {
        modifier
            .then(sharedBoundsModifier)
            .then(swipeShiftModifier)
            .openfyFocusRing(activeShape)
            .openfyGlass(activeShape, GlassLevel.MiniPlayer, translucent)
    } else if (clay) {
        modifier
            .then(sharedBoundsModifier)
            .then(swipeShiftModifier)
            .clayPressFeedback(clayTokens, activeShape, scaleTarget = 0.99f)
            .clay(
                tier = ClayTier.Molded,
                shape = activeShape,
                colors = clayColors,
                clay = clayTokens,
                dark = clayResolved?.dark ?: OpenfyTheme.isDark,
                moldedVariant = ClayMoldedVariant.Shell,
                backgroundColor = clayPlayerSurfaceColor(clayColors, tintedClay, clayResolved, OpenfyTheme.darkColors),
                tinted = tintedClay,
                tintedPalette = clayResolved,
                darkFallbackColors = OpenfyTheme.darkColors,
                darkFallbackClay = OpenfyTheme.darkClay,
                focusable = true,
                clipContent = false
            )
    } else if (material) {
        Modifier.fillMaxSize().openfyFocusRing(activeShape, offset = (-2).dp) // inside the Card clip
    } else {
        modifier
            .then(sharedBoundsModifier)
            .then(swipeShiftModifier)
            .shadow(10.dp, activeShape)
            .clip(activeShape)
            // Glass edge, matching the web and Windows pill: a hairline over the cover or page tint.
            .border(0.5.dp, Color.White.copy(alpha = 0.16f), activeShape)
    }
    val titleColor = when {
        clay -> clayColors.text
        lilacGlass || material -> colors.text
        else -> Color.White
    }
    val artistColor = when {
        clay -> clayColors.textMuted
        lilacGlass || material -> colors.textMuted
        else -> Color.White.copy(alpha = 0.7f)
    }
    val coverBg = when {
        lilacGlass -> glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, colors.raised)
        clay -> clayArtworkFallbackColor(clayColors, clayTokens, clayResolved?.dark ?: OpenfyTheme.isDark)
        material -> colors.surface
        else -> PlayerSurface
    }
    val blurredArtworkUrl = remember(song.artwork, lilacGlass, translucent) {
        if (lilacGlass && translucent) ArtworkUrls.sized(song.artwork, 160) else null
    }
    val startPadModifier = if (cornerFraction != null) {
        Modifier.layout { measurable, constraints ->
            val padPx = lerp(6.dp, 10.dp, cornerFraction()).roundToPx()
            val placeable = measurable.measure(constraints.offset(horizontal = -padPx))
            layout((placeable.width + padPx).coerceIn(constraints.minWidth, constraints.maxWidth), placeable.height) {
                placeable.placeRelative(padPx, 0)
            }
        }
    } else {
        Modifier.padding(start = startPadding)
    }
    val isPlayingOrBuffering = state.playing || state.buffering
    val playPauseLabel = if (isPlayingOrBuffering) uiText("player.pause") else uiText("player.play")
    val playerContent: @Composable () -> Unit = {
        val containerClick = if (clay) {
            Modifier.clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                role = Role.Button,
                onClick = expand
            )
        } else {
            Modifier.clickable(role = Role.Button, onClick = expand)
        }
        Box(
            containerModifier
                .semantics { contentDescription = uiText("player.openExpanded") }
                .then(containerClick)
                .playerSwipe(down = false, onSwipe = expand, offset = swipeOffset), contentAlignment = Alignment.CenterStart
        ) {
            if (lilacGlass) {
                // Solid base prevents sharp unblurred list text from bleeding through; on API 31+ a blurred copy
                // of the current artwork adds soft colour behind the protective glass fill without losing contrast.
                Box(Modifier.matchParentSize().background(colors.glassSolid))
                if (blurredArtworkUrl != null) {
                    AsyncImage(
                        model = if (blurredArtworkUrl.startsWith("https:")) blurredArtworkUrl else File(blurredArtworkUrl),
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier
                            .matchParentSize()
                            .glassArtworkBlur(24.dp)
                            .alpha(if (lightGlass) 0.22f else 0.24f)
                    )
                }
                if (translucent) {
                    Box(Modifier.matchParentSize().background(glassFillColor(colors, true)))
                    Box(Modifier.matchParentSize().background(glassSpecularSheen(lightGlass)))
                }
            } else if (!material && !clay) {
                Box(Modifier.matchParentSize().drawBehind {
                    drawRect(glassColorProvider?.invoke() ?: glassColor ?: surfaceState.value)
                })
            }
            Row(
                Modifier.fillMaxWidth().then(startPadModifier).padding(top = 4.dp, bottom = if (clay) 9.dp else 4.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Cover(
                    song.artwork,
                    Modifier.size(size).then(sharedCoverModifier).clip(if (clay) clayArtShape(clayTokens) else RoundedCornerShape(if (lilacGlass) 10.dp else Radii.tile)),
                    size,
                    background = coverBg
                )
                Column(Modifier.weight(1f).padding(start = 10.dp)) {
                    Text(song.title, maxLines = 1, overflow = TextOverflow.Ellipsis, color = titleColor,
                        fontSize = 14.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold)
                    Text(song.artist, maxLines = 1, overflow = TextOverflow.Ellipsis, color = artistColor,
                        fontSize = 12.sp, lineHeight = 16.sp)
                }
                if (onFavorite != null) {
                    MiniFavoriteButton(
                        favorite = song.favorite,
                        onFavorite = onFavorite,
                        title = song.title,
                        activeTint = when {
                            clay -> clayColors.accent
                            lilacGlass || material -> colors.accent
                            else -> PlayerAccent
                        },
                        inactiveTint = artistColor
                    )
                }
                if (material) {
                    Box(Modifier.minimumInteractiveComponentSize(), contentAlignment = Alignment.Center) {
                        Box(Modifier.size(34.dp), contentAlignment = Alignment.Center) {
                            PlayLoadingRing(
                                active = state.buffering,
                                color = colors.accent,
                                modifier = Modifier.matchParentSize(),
                                strokeWidth = 2.dp,
                                outset = 3.dp,
                            )
                            FilledIconButton(
                                onClick = toggle,
                                modifier = Modifier
                                    .matchParentSize()
                                    .motionPressScale(MotionPressTier.Row)
                                    .semantics { contentDescription = playPauseLabel }
                                    .openfyFocusRing(CircleShape, offset = (-1).dp)
                            ) {
                                MotionPlayPauseIcon(isPlayingOrBuffering, LocalContentColor.current, Modifier.size(20.dp))
                            }
                        }
                    }
                    ActionIcon(Icons.Default.SkipNext, uiText("player.next"), tint = colors.text,
                        modifier = Modifier.motionPressScale(MotionPressTier.Row).openfyFocusRing(CircleShape, offset = (-1).dp), action = next)
                } else if (lilacGlass) {
                    IconButton(
                        onClick = toggle,
                        modifier = Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                            .motionPressScale(MotionPressTier.Row)
                            .semantics { contentDescription = playPauseLabel }
                            .openfyFocusRing(CircleShape, offset = (-1).dp)
                    ) {
                        Box(Modifier.size(34.dp), contentAlignment = Alignment.Center) {
                            PlayLoadingRing(
                                active = state.buffering,
                                color = colors.accent,
                                modifier = Modifier.matchParentSize(),
                                strokeWidth = 2.dp,
                                outset = 3.dp,
                            )
                            Box(Modifier.matchParentSize().background(colors.accent, CircleShape), contentAlignment = Alignment.Center) {
                                MotionPlayPauseIcon(isPlayingOrBuffering, colors.onAccent, Modifier.size(20.dp))
                            }
                        }
                    }
                    ActionIcon(
                        Icons.Default.SkipNext, uiText("player.next"), tint = colors.text,
                        modifier = Modifier.motionPressScale(MotionPressTier.Row).openfyFocusRing(CircleShape, offset = (-1).dp), action = next
                    )
                } else if (clay) {
                    Box(
                        Modifier
                            .size(48.dp)
                            .clayFocusRing(CircleShape, focusColor = clayColors.focus, tinted = tintedClay, offset = 3.dp)
                            .clickable(
                                interactionSource = remember { MutableInteractionSource() },
                                indication = null,
                                role = Role.Button,
                                onClick = toggle
                            )
                            .semantics { contentDescription = playPauseLabel },
                        contentAlignment = Alignment.Center
                    ) {
                        Box(Modifier.size(40.dp), contentAlignment = Alignment.Center) {
                            PlayLoadingRing(
                                active = state.buffering,
                                color = clayColors.accent,
                                modifier = Modifier.matchParentSize(),
                                strokeWidth = 2.dp,
                                outset = 3.dp,
                            )
                            Box(
                                Modifier
                                    .matchParentSize()
                                    .clayPressFeedback(clayTokens, CircleShape, scaleTarget = 0.97f)
                                    .clay(
                                        tier = ClayTier.Pebble,
                                        shape = CircleShape,
                                        colors = clayColors,
                                        clay = clayTokens,
                                        tinted = tintedClay,
                                        tintedPalette = clayResolved
                                    ),
                                contentAlignment = Alignment.Center
                            ) {
                                MotionPlayPauseIcon(isPlayingOrBuffering, clayColors.onAccent, Modifier.size(20.dp))
                            }
                        }
                    }
                    ActionIcon(
                        Icons.Default.SkipNext, uiText("player.next"), tint = clayColors.text,
                        modifier = Modifier.clayPressFeedback(clayTokens, CircleShape, scaleTarget = 0.97f),
                        action = next
                    )
                } else {
                    IconButton(
                        onClick = toggle,
                        modifier = Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                            .motionPressScale(MotionPressTier.Row)
                            .semantics { contentDescription = playPauseLabel }
                    ) {
                        Box(Modifier.size(34.dp), contentAlignment = Alignment.Center) {
                            PlayLoadingRing(
                                active = state.buffering,
                                color = Color.White,
                                modifier = Modifier.matchParentSize(),
                                strokeWidth = 2.dp,
                                outset = 2.dp,
                            )
                            MotionPlayPauseIcon(isPlayingOrBuffering, PlayerText, Modifier.size(24.dp))
                        }
                    }
                    ActionIcon(Icons.Default.SkipNext, uiText("player.next"), tint = PlayerText,
                        modifier = Modifier.motionPressScale(MotionPressTier.Row), action = next)
                }
            }
            val progressTrack = when {
                material -> MaterialTheme.colorScheme.surfaceContainerHighest
                clay -> clayTokens.well
                lilacGlass -> colors.overlay.copy(alpha = 0.14f)
                else -> Color.White.copy(alpha = 0.2f)
            }
            val progressFill = when {
                clay -> clayColors.accent
                lilacGlass || material -> colors.accent
                else -> Color.White
            }
            MiniProgress(
                state.duration,
                progressTrack,
                progressFill,
                Modifier.align(Alignment.BottomCenter).fillMaxWidth()
                    .padding(bottom = if (clay) 2.dp else 0.dp)
                    .height(if (clay) 3.dp else 2.dp),
                horizontalPadding = if (cornerFraction != null) {
                    { lerp(if (clay) 22.dp else 14.dp, if (clay) 30.dp else 28.dp, cornerFraction()) }
                } else {
                    { if (clay) 22.dp else 14.dp }
                },
                trackBorderColor = if (clay) clayTokens.boundary.copy(alpha = 0.55f) else Color.Transparent
            )
        }
    }
    if (material) {
        // Elevation and an outline keep the floating card apart from the tonal content scrolling under it.
        Card(
            modifier.then(sharedBoundsModifier).then(swipeShiftModifier),
            shape = activeShape,
            colors = CardDefaults.cardColors(containerColor = colors.raised),
            elevation = CardDefaults.cardElevation(defaultElevation = 3.dp),
            border = BorderStroke(1.dp, colors.line)
        ) { playerContent() }
    } else playerContent()
}

@Composable
private fun MiniProgress(
    duration: Long,
    trackColor: Color,
    fillColor: Color,
    modifier: Modifier,
    horizontalPadding: () -> Dp = { 14.dp },
    flatCaps: Boolean = false,
    trackBorderColor: Color = Color.Transparent
) {
    val vm: OpenfyViewModel = viewModel()
    val position = vm.position.collectAsStateWithLifecycle()
    Canvas(modifier) {
        val padPx = horizontalPadding().toPx().coerceAtMost(size.width / 2f)
        val barWidth = (size.width - padPx * 2f).coerceAtLeast(0f)
        if (barWidth <= 0f) return@Canvas
        val cornerRadius = if (flatCaps) CornerRadius.Zero else CornerRadius(size.height / 2f, size.height / 2f)
        val fraction = if (duration > 0) (position.value.toFloat() / duration).coerceIn(0f, 1f) else 0f
        val progress = barWidth * fraction
        val from = if (layoutDirection == LayoutDirection.Rtl) padPx + barWidth - progress else padPx
        drawRoundRect(trackColor, topLeft = Offset(padPx, 0f), size = Size(barWidth, size.height), cornerRadius = cornerRadius)
        if (trackBorderColor.alpha > 0f) {
            drawRoundRect(
                trackBorderColor,
                topLeft = Offset(padPx, 0f),
                size = Size(barWidth, size.height),
                cornerRadius = cornerRadius,
                style = androidx.compose.ui.graphics.drawscope.Stroke(width = 0.75.dp.toPx())
            )
        }
        if (progress > 0f) {
            drawRoundRect(fillColor, topLeft = Offset(from, 0f), size = Size(progress, size.height), cornerRadius = cornerRadius)
        }
    }
}

/**
 * Full-width docked Lila Minimal mini player: zero radius, margin, shadow or cover tinting;
 * 2 dp progress rail sits on the TOP edge in glassBorder (or #FFFFFF73 on tints) with accent fill.
 */
@OptIn(ExperimentalSharedTransitionApi::class)
@Composable
private fun MinimalMiniPlayer(
    song: Song,
    state: PlayerState,
    toggle: () -> Unit,
    next: () -> Unit,
    onFavorite: (() -> Unit)?,
    modifier: Modifier,
    chromeSurface: State<Color>?,
    chromeMuted: State<Color>?,
    isTintedPage: Boolean,
    sharedTransition: PlayerSharedTransition?,
    expand: () -> Unit
) {
    val colors = OpenfyTheme.colors
    val motion = LocalMotionUiConfig.current
    val swipeOffset = remember { Animatable(0f) }
    val swipeShiftModifier = Modifier.graphicsLayer {
        translationY = swipeOffset.value
    }
    val sharedCoverModifier = if (sharedTransition != null && motion.active) {
        with(sharedTransition.scope) {
            Modifier.sharedElement(
                rememberSharedContentState("player-cover-${song.id}"),
                animatedVisibilityScope = sharedTransition.visibility,
                boundsTransform = { _, _ -> motion.specs.defaultSpatial() }
            )
        }
    } else Modifier
    val titleColor = if (isTintedPage) TintedPageText else colors.text
    val artistColorProducer = remember(isTintedPage, chromeMuted, colors.textMuted) {
        ColorProducer {
            if (isTintedPage && chromeMuted != null) chromeMuted.value else colors.textMuted
        }
    }
    val artistStyle = LocalTextStyle.current.copy(
        fontSize = 12.sp,
        lineHeight = 16.sp,
        fontWeight = FontWeight.Normal
    )
    val coverBg = if (isTintedPage) MinimalTintedLine else minimalArtworkFallbackColor(OpenfyTheme.tokens)
    val isPlayingOrBuffering = state.playing || state.buffering
    val playPauseLabel = if (isPlayingOrBuffering) uiText("player.pause") else uiText("player.play")
    val progressTrack = if (isTintedPage) MinimalTintedControlBorder else minimalControlBorderColor(OpenfyTheme.tokens)
    val progressFill = minimalAccentColor(colors, OpenfyTheme.darkColors, isTintedPage)

    Box(
        modifier
            .fillMaxWidth()
            .then(swipeShiftModifier)
            .drawBehind {
                drawRect(if (isTintedPage && chromeSurface != null) chromeSurface.value else colors.surface)
            }
            .minimalFocusRing(RectangleShape, inward = true, tinted = isTintedPage)
            .semantics { contentDescription = uiText("player.openExpanded") }
            .clickable(
                interactionSource = null,
                indication = minimalPressIndication(RectangleShape, tinted = isTintedPage),
                role = Role.Button,
                onClick = expand
            )
            .playerSwipe(down = false, onSwipe = expand, offset = swipeOffset)
    ) {
        MiniProgress(
            duration = state.duration,
            trackColor = progressTrack,
            fillColor = progressFill,
            modifier = Modifier.align(Alignment.TopCenter).fillMaxWidth().height(2.dp),
            horizontalPadding = { 0.dp },
            flatCaps = true
        )
        Row(
            Modifier
                .fillMaxWidth()
                .padding(start = 16.dp, end = 8.dp, top = 8.dp, bottom = 6.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Cover(
                song.artwork,
                Modifier.size(42.dp).then(sharedCoverModifier).clip(MinimalPanelShape),
                42.dp,
                background = coverBg
            )
            Column(Modifier.weight(1f).padding(start = 12.dp, end = 4.dp)) {
                Text(
                    song.title,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    color = titleColor,
                    fontSize = 14.sp,
                    lineHeight = 18.sp,
                    fontWeight = FontWeight.SemiBold
                )
                BasicText(
                    text = song.artist,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    style = artistStyle,
                    color = artistColorProducer
                )
            }
            if (onFavorite != null) {
                MiniFavoriteButton(
                    favorite = song.favorite,
                    onFavorite = onFavorite,
                    title = song.title,
                    activeTint = progressFill,
                    inactiveTint = titleColor
                )
            }
            MinimalIconButton(
                icon = Icons.Default.SkipNext,
                label = uiText("player.next"),
                onClick = next,
                tinted = isTintedPage,
                outlined = false
            )
            val playInteraction = remember { MutableInteractionSource() }
            val playPressed by playInteraction.collectIsPressedAsState()
            val reduced = LocalReducedMotion.current
            val playBg by animateColorAsState(
                if (playPressed) minimalPressedBackground(colors, isTintedPage) else Color.Transparent,
                if (reduced) snap() else tween(MinimalQuietMotionMs),
                label = "minimalMiniPlayBg"
            )
            Box(
                Modifier
                    .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                    .minimalFocusRing(MinimalControlShape, inward = false, tinted = isTintedPage)
                    .semantics { contentDescription = playPauseLabel }
                    .clickable(
                        interactionSource = playInteraction,
                        indication = null,
                        role = Role.Button,
                        onClick = toggle
                    ),
                contentAlignment = Alignment.Center
            ) {
                Box(Modifier.size(40.dp), contentAlignment = Alignment.Center) {
                    PlayLoadingRing(
                        active = state.buffering,
                        color = progressFill,
                        modifier = Modifier.matchParentSize(),
                        strokeWidth = 2.dp,
                        outset = 2.5.dp,
                        cornerRadius = 6.dp,
                    )
                    Box(
                        Modifier
                            .matchParentSize()
                            .clip(MinimalControlShape)
                            .background(playBg, MinimalControlShape)
                            .border(1.dp, minimalControlBorder(colors, OpenfyTheme.tokens, tinted = isTintedPage, pressed = playPressed), MinimalControlShape),
                        contentAlignment = Alignment.Center
                    ) {
                        MotionPlayPauseIcon(isPlayingOrBuffering, titleColor, Modifier.size(20.dp))
                    }
                }
            }
        }
    }
}

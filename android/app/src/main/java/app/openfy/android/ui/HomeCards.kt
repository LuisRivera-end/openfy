@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)

package app.openfy.android.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.snapping.SnapPosition
import androidx.compose.foundation.gestures.snapping.rememberSnapFlingBehavior
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.openfy.android.data.RecentContext
import app.openfy.android.data.Song
import kotlinx.coroutines.CancellationException

private val quickTileSize = 56.dp
private val featureWidth = 260.dp
private val featureHeight = 325.dp
private val collectionSize = 156.dp
private val secondaryTextColor = Color(0xffd4d4d8)

@Composable
internal fun HomeRail(content: LazyListScope.() -> Unit) {
    val state = rememberLazyListState()
    val verticalPad = if (OpenfyTheme.style == OpenfyThemeStyle.Clay) 8.dp else 0.dp
    LazyRow(
        state = state,
        contentPadding = PaddingValues(horizontal = Gutter, vertical = verticalPad),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        flingBehavior = rememberSnapFlingBehavior(state, snapPosition = SnapPosition.Start),
        content = content,
    )
}

@Composable
internal fun HomeQuickAccess(tiles: List<RecentContext>, open: (RecentContext) -> Unit) {
    val colors = OpenfyTheme.colors
    val lilac = OpenfyTheme.isGlass
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val clayTokens = OpenfyTheme.clay
    val material = OpenfyTheme.material
    val locale = LocalStrings.current.locale
    val tileShape = when {
        minimal -> MinimalPanelShape
        material -> MaterialTheme.shapes.medium
        clay -> clayCardShape(clayTokens)
        lilac -> RoundedCornerShape(Radii.card)
        else -> RoundedCornerShape(Radii.tile)
    }
    Column(
        Modifier.padding(start = Gutter, end = Gutter, top = 8.dp),
        verticalArrangement = Arrangement.spacedBy(if (minimal || clay) 10.dp else 8.dp),
    ) {
        tiles.chunked(2).forEachIndexed { pairIndex, pair ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(if (minimal) 12.dp else if (clay) 10.dp else 8.dp)) {
                pair.forEachIndexed { colIndex, tile ->
                    val tileIndex = pairIndex * 2 + colIndex
                    key(tile.homeKey) {
                        val entranceMod = Modifier
                            .weight(1f)
                            .height(quickTileSize)
                            .then(if (minimal) Modifier else Modifier.motionStaggeredEntrance(tileIndex, "home:quick"))
                        val tileSurface = when {
                            minimal -> entranceMod
                                .minimalFocusRing(tileShape, inward = true)
                            clay -> {
                                entranceMod
                                    .clayPressFeedback(clayTokens, tileShape, scaleTarget = 0.97f)
                                    .clay(
                                        tier = ClayTier.Molded,
                                        shape = tileShape,
                                        colors = colors,
                                        clay = clayTokens,
                                        moldedVariant = ClayMoldedVariant.CardLight,
                                        focusable = true
                                    )
                            }
                            lilac -> entranceMod
                                .motionPressScale(MotionPressTier.Row)
                                .openfyFocusRing(tileShape)
                                .openfyGlass(tileShape, GlassLevel.Surface)
                            else -> entranceMod
                                .motionPressScale(MotionPressTier.Row)
                                .then(if (material) Modifier.openfyFocusRing(tileShape) else Modifier)
                                .clip(tileShape)
                                .background(if (material) colors.surface else colors.raised)
                        }
                        val clickMod = if (minimal) {
                            Modifier.clickable(
                                interactionSource = null,
                                indication = minimalPressIndication(tileShape),
                                role = Role.Button,
                                onClick = { open(tile) }
                            )
                        } else Modifier.clickable(role = Role.Button) { open(tile) }
                        Row(
                            tileSurface.then(clickMod),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            val cover = when {
                                minimal -> Modifier.size(48.dp).clip(MinimalPanelShape)
                                clay -> Modifier.padding(start = 6.dp).size(44.dp).clip(clayArtShape(clayTokens))
                                lilac -> Modifier.padding(start = 6.dp).size(44.dp).clip(RoundedCornerShape(8.dp))
                                else -> Modifier.size(quickTileSize)
                            }
                            val coverSize = if (minimal) 48.dp else if (lilac || clay) 44.dp else quickTileSize
                            val coverBg = when {
                                minimal -> minimalArtworkFallbackColor(OpenfyTheme.tokens)
                                clay -> clayArtworkFallbackColor(colors, clayTokens, OpenfyTheme.isDark)
                                lilac -> glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, colors.raised)
                                else -> colors.raised
                            }
                            if (tile.kind == "favorites") FavoritesCover(cover, coverSize)
                            else Cover(tile.artwork, cover, coverSize, background = coverBg)
                            val titleStyle = MaterialTheme.typography.bodySmall.copy(fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                            Text(
                                tile.title,
                                Modifier.weight(1f).padding(start = 10.dp, end = if (minimal) 4.dp else 10.dp),
                                color = colors.text,
                                style = if (minimal) titleStyle.minimalWrapping(locale) else titleStyle,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
                if (pair.size == 1) Spacer(Modifier.weight(1f))
            }
        }
    }
}

@Composable
internal fun HomeSuggestionsLoading() {
    Row(
        Modifier.fillMaxWidth().height(56.dp).padding(horizontal = Gutter)
            .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
        val loadingText = if (OpenfyTheme.isClassic && OpenfyTheme.isDark) secondaryTextColor else OpenfyTheme.colors.textMuted
        Text(uiText("common.searching"), color = loadingText, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
internal fun HomeSuggestionCard(song: Song, current: Boolean, play: () -> Unit, more: () -> Unit) {
    val colors = OpenfyTheme.colors
    val minimal = OpenfyTheme.isMinimal
    val motion = LocalMotionUiConfig.current
    val view = LocalView.current
    if (minimal) {
        val coverPixels = with(LocalDensity.current) { featureWidth.roundToPx().coerceAtLeast(780) }
        val locale = LocalStrings.current.locale
        Column(
            Modifier
                .width(featureWidth)
                .minimalFocusRing(MinimalPanelShape, inward = true)
                .combinedClickable(
                    interactionSource = null,
                    indication = minimalPressIndication(MinimalPanelShape),
                    role = Role.Button,
                    onClick = play,
                    onLongClick = { MotionHaptics.longPress(view, motion); more() },
                    onLongClickLabel = uiText("player.songOptions")
                )
                .semantics { if (current) stateDescription = uiText("player.nowPlaying") },
        ) {
            Box(Modifier.size(featureWidth)) {
                Cover(
                    song.artwork,
                    Modifier.matchParentSize().clip(MinimalPanelShape),
                    coverPixels,
                    background = minimalArtworkFallbackColor(OpenfyTheme.tokens)
                )
                if (current) {
                    Box(
                        Modifier
                            .align(Alignment.TopEnd)
                            .padding(8.dp)
                            .background(colors.accent, MinimalControlShape)
                            .padding(horizontal = 6.dp, vertical = 4.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        MinimalEqualizerStatic(color = colors.onAccent, modifier = Modifier.size(10.dp))
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
            Text(
                song.title,
                color = if (current) colors.accent else colors.text,
                style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).minimalWrapping(locale),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Spacer(Modifier.height(2.dp))
            Text(
                song.artist,
                color = colors.textMuted,
                style = MaterialTheme.typography.bodySmall,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
        return
    }
    val material = OpenfyTheme.material
    val context = LocalContext.current
    val coverPixels = with(LocalDensity.current) { featureWidth.roundToPx().coerceAtLeast(780) }
    val dominant by key(song.artwork) {
        produceState<Int?>(null, context, song.artwork, material) {
            value = if (material) null else try {
                CoverPalette.dominant(context, song.artwork)
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                null
            }
        }
    }
    val lilac = OpenfyTheme.isGlass
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val clayTokens = OpenfyTheme.clay
    val cardShape = when {
        material -> MaterialTheme.shapes.large
        clay -> clayCardShape(clayTokens)
        else -> RoundedCornerShape(Radii.feature)
    }
    val cardFrame = when {
        clay -> Modifier
            .size(featureWidth, featureHeight)
            .clayPressFeedback(clayTokens, cardShape, scaleTarget = 0.97f)
            .clay(
                tier = ClayTier.Molded,
                shape = cardShape,
                colors = colors,
                clay = clayTokens,
                moldedVariant = ClayMoldedVariant.CardLight,
                focusable = true
            )
        lilac -> {
            val shadowMod = if (isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark)) {
                val shadowTint = glassShadowColor(OpenfyTheme.style, OpenfyTheme.tokens)
                Modifier.shadow(6.dp, cardShape, ambientColor = shadowTint, spotColor = shadowTint)
            } else Modifier
            Modifier
                .size(featureWidth, featureHeight)
                .openfyFocusRing(cardShape)
                .then(shadowMod)
                .clip(cardShape)
                .border(1.dp, glassCardBorderColor(OpenfyTheme.style, OpenfyTheme.tokens), cardShape)
        }
        else -> Modifier.size(featureWidth, featureHeight)
            .then(if (material) Modifier.openfyFocusRing(cardShape) else Modifier).clip(cardShape)
    }
    Column(
        cardFrame
            .then(if (clay) Modifier else Modifier.motionPressScale(MotionPressTier.Card))
            .combinedClickable(
                role = Role.Button,
                onClick = play,
                onLongClick = { MotionHaptics.longPress(view, motion); more() },
                onLongClickLabel = uiText("player.songOptions")
            )
            .semantics { if (current) stateDescription = uiText("player.nowPlaying") },
    ) {
        if (clay) {
            val insetArtSize = featureWidth - 20.dp
            Box(Modifier.padding(start = 10.dp, end = 10.dp, top = 10.dp).size(insetArtSize)) {
                Cover(
                    song.artwork,
                    Modifier.matchParentSize().clip(clayArtShape(clayTokens)),
                    coverPixels,
                    background = clayArtworkFallbackColor(colors, clayTokens, OpenfyTheme.isDark)
                )
                if (current) {
                    Box(
                        Modifier.align(Alignment.TopEnd).padding(8.dp).size(20.dp)
                            .background(colors.accent, CircleShape),
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(Modifier.size(8.dp).background(colors.onAccent, CircleShape))
                    }
                }
            }
            Column(
                Modifier.fillMaxWidth().weight(1f).padding(horizontal = 12.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.Center,
            ) {
                Text(
                    song.title,
                    color = colors.text,
                    style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Text(song.artist, color = colors.textMuted, style = MaterialTheme.typography.bodySmall,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        } else {
            Box(Modifier.size(featureWidth)) {
                val coverBg = when {
                    lilac -> glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, colors.raised)
                    else -> colors.raised
                }
                Cover(song.artwork, Modifier.matchParentSize(), coverPixels, background = coverBg)
                if (current) {
                    Box(
                        Modifier.align(Alignment.TopEnd).padding(10.dp).size(20.dp)
                            .background(if (lilac || material) colors.accent else AmbientVeil, CircleShape),
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(Modifier.size(8.dp).background(if (lilac || material) colors.onAccent else PlayerAccent, CircleShape))
                    }
                }
            }
            val reduced = LocalReducedMotion.current
            val targetSurface = if (material) colors.surface else Color(CoverPalette.surface(dominant))
            val animatedSurface = animateColorAsState(
                targetSurface,
                if (reduced || material) snap() else tween(280),
                label = "suggestionCardSurface"
            )
            Column(
                Modifier.fillMaxWidth().height(featureHeight - featureWidth)
                    .drawBehind { drawRect(animatedSurface.value) }.padding(12.dp),
                verticalArrangement = Arrangement.Center,
            ) {
                Text(song.title, color = if (material) colors.text else PlayerText, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(song.artist, color = if (material) colors.textMuted else secondaryTextColor, style = MaterialTheme.typography.bodySmall,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
internal fun HomeContextCard(context: RecentContext, open: () -> Unit) {
    val subtitle = when (context.kind) {
        "playlist" -> uiText("common.playlist")
        "album" -> uiText("common.album")
        "artist" -> uiText("common.artist")
        "favorites" -> uiText("nav.favorites")
        else -> context.subtitle
    }
    HomeCollectionCard(contextTitle(context.kind, context.title), subtitle, context.artwork,
        favorite = context.kind == "favorites", artist = context.kind == "artist", open = open)
}

@Composable
internal fun HomeCollectionCard(
    title: String,
    subtitle: String,
    artwork: String?,
    favorite: Boolean = false,
    artist: Boolean = false,
    open: () -> Unit,
    more: (() -> Unit)? = null,
) {
    val colors = OpenfyTheme.colors
    val motion = LocalMotionUiConfig.current
    val view = LocalView.current
    val lilac = OpenfyTheme.isGlass
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val shape = if (artist) CircleShape else RoundedCornerShape(if (minimal) MinimalPanelRadius else Radii.card)
    val interaction = if (minimal) {
        if (more == null) Modifier.clickable(
            interactionSource = null,
            indication = minimalPressIndication(MinimalPanelShape),
            role = Role.Button,
            onClick = open
        ) else Modifier.combinedClickable(
            interactionSource = null,
            indication = minimalPressIndication(MinimalPanelShape),
            role = Role.Button,
            onClick = open,
            onLongClick = { MotionHaptics.longPress(view, motion); more() },
            onLongClickLabel = uiText("player.songOptions")
        )
    } else if (more == null) Modifier.clickable(role = Role.Button, onClick = open)
        else Modifier.combinedClickable(
            role = Role.Button,
            onClick = open,
            onLongClick = { MotionHaptics.longPress(view, motion); more() },
            onLongClickLabel = uiText("player.songOptions")
        )
    if (minimal) {
        val locale = LocalStrings.current.locale
        Column(
            Modifier
                .width(collectionSize)
                .minimalFocusRing(MinimalPanelShape, inward = true)
                .then(interaction)
        ) {
            val cover = Modifier.size(collectionSize).clip(shape)
            if (favorite) FavoritesCover(cover, collectionSize)
            else Cover(artwork, cover, collectionSize, background = minimalArtworkFallbackColor(OpenfyTheme.tokens))
            Spacer(Modifier.height(8.dp))
            Text(
                title,
                color = colors.text,
                style = MaterialTheme.typography.titleSmall.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold).minimalWrapping(locale),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            if (subtitle.isNotEmpty()) {
                Text(subtitle, color = colors.textMuted, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        return
    }
    if (clay) {
        val clayTokens = OpenfyTheme.clay
        val cardShape = clayCardShape(clayTokens)
        val artShape = if (artist) CircleShape else clayArtShape(clayTokens)
        val innerCoverSize = collectionSize - 16.dp
        Column(
            Modifier
                .width(collectionSize)
                .clayPressFeedback(clayTokens, cardShape, scaleTarget = 0.97f)
                .clay(
                    tier = ClayTier.Molded,
                    shape = cardShape,
                    colors = colors,
                    clay = clayTokens,
                    moldedVariant = ClayMoldedVariant.CardLight,
                    focusable = true
                )
                .then(interaction)
                .padding(8.dp)
        ) {
            val cover = Modifier.size(innerCoverSize).clip(artShape)
            if (favorite) FavoritesCover(cover, innerCoverSize)
            else Cover(artwork, cover, innerCoverSize, background = clayArtworkFallbackColor(colors, clayTokens, OpenfyTheme.isDark))
            Spacer(Modifier.height(8.dp))
            Text(
                title,
                color = colors.text,
                style = MaterialTheme.typography.bodyMedium.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            if (subtitle.isNotEmpty()) {
                Text(subtitle, color = colors.textMuted, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        return
    }
    if (lilac) {
        val cardShape = RoundedCornerShape(Radii.feature)
        val innerCoverSize = collectionSize - 16.dp
        Column(
            Modifier
                .width(collectionSize)
                .motionPressScale(MotionPressTier.Card)
                .openfyFocusRing(cardShape)
                .openfyGlass(cardShape, GlassLevel.Surface)
                .then(interaction)
                .padding(8.dp)
        ) {
            val cover = Modifier.size(innerCoverSize).clip(shape)
            if (favorite) FavoritesCover(cover, innerCoverSize)
            else Cover(artwork, cover, innerCoverSize, background = glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, colors.raised))
            Spacer(Modifier.height(8.dp))
            Text(title, color = colors.text, style = MaterialTheme.typography.titleSmall.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold), maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (subtitle.isNotEmpty()) {
                Text(subtitle, color = colors.textMuted, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        return
    }
    Column(Modifier.width(collectionSize).motionPressScale(MotionPressTier.Card).then(interaction)) {
        val cover = Modifier.size(collectionSize).clip(shape)
        if (favorite) FavoritesCover(cover, collectionSize)
        else Cover(artwork, cover, collectionSize, background = colors.raised)
        Spacer(Modifier.height(8.dp))
        Text(title, style = MaterialTheme.typography.titleSmall.copy(fontSize = 14.sp), maxLines = 2, overflow = TextOverflow.Ellipsis)
        if (subtitle.isNotEmpty()) {
            Text(subtitle, color = colors.textMuted, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

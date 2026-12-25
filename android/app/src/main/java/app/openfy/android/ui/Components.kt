@file:OptIn(
    androidx.compose.foundation.ExperimentalFoundationApi::class,
    androidx.compose.foundation.layout.ExperimentalLayoutApi::class
)
package app.openfy.android.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.snapping.SnapPosition
import androidx.compose.foundation.gestures.snapping.rememberSnapFlingBehavior
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.intl.Locale
import androidx.compose.ui.text.intl.LocaleList
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.openfy.android.data.ListeningRow
import app.openfy.android.data.Song
import coil3.compose.AsyncImage
import coil3.request.ImageRequest
import coil3.request.crossfade
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.first
import kotlinx.serialization.json.*
import java.io.File

/**
 * Prevents pointer hit-testing from reaching siblings behind a full-screen overlay without
 * consuming child pointer changes on Main/Final passes (which would cancel child taps and
 * sub-slop drags).
 */
internal fun Modifier.blockUnderlyingTouches(): Modifier = pointerInput(Unit) {}

private fun Modifier.withGutter()=padding(horizontal=Gutter)

internal fun songCount(count: Int) = uiStrings.tp("counts.song",count)

internal fun LazyListScope.gutterItem(key: String? = null,content: @Composable ()->Unit) {
    item(key=key) { Column(Modifier.fillMaxWidth().withGutter()) { content() } }
}

internal fun <T> LazyListScope.gutterItems(values: List<T>,key: (T)->Any,content: @Composable (T)->Unit) {
    items(values,key=key) { value -> Column(Modifier.fillMaxWidth().withGutter()) { content(value) } }
}

@Composable internal fun CardRow(content: LazyListScope.()->Unit) {
    val state=rememberLazyListState()
    val verticalPad = if (OpenfyTheme.style == OpenfyThemeStyle.Clay) 8.dp else 0.dp
    LazyRow(state=state,contentPadding=PaddingValues(horizontal=Gutter,vertical=verticalPad),horizontalArrangement=Arrangement.spacedBy(16.dp),
        flingBehavior=rememberSnapFlingBehavior(state,snapPosition=SnapPosition.Start),content=content)
}

@Composable internal fun SectionTitle(title: String) {
    val style = if (OpenfyTheme.isMinimal) {
        MaterialTheme.typography.titleLarge.minimalWrapping(LocalStrings.current.locale)
    } else MaterialTheme.typography.titleLarge
    Text(title,style=style,modifier=Modifier.padding(top=SectionGap,bottom=12.dp))
}
@Composable internal fun Stat(value: String,label: String) {
    val valueWeight = if (OpenfyTheme.isMinimal) FontWeight.SemiBold else FontWeight.Bold
    Column(verticalArrangement=Arrangement.spacedBy(2.dp)) {
        Text(value,style=MaterialTheme.typography.headlineMedium.copy(fontSize=28.sp,fontWeight=valueWeight))
        Text(label,color=OpenfyTheme.colors.textMuted,style=MaterialTheme.typography.bodySmall)
    }
}
@Composable internal fun Periods(current: String,select: (String)->Unit) {
    val options = listOf("7d" to uiText("android.ui.days7"),"30d" to uiText("android.ui.days30"),"year" to uiText("mostPlayed.period.year"),"all" to uiText("mostPlayed.period.allShort"))
    if (OpenfyTheme.style == OpenfyThemeStyle.Clay) {
        FlowRow(
            Modifier.fillMaxWidth().padding(vertical = 4.dp).selectableGroup(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            options.forEach { (id, label) ->
                PillChip(label, current == id) { select(id) }
            }
        }
    } else {
        Row(Modifier.horizontalScroll(rememberScrollState()).selectableGroup(),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
            options.forEach { (id,label) ->
                PillChip(label,current==id) { select(id) }
            }
        }
    }
}
@Composable internal fun Empty(title: String,body: String) {
    val isMinimal = OpenfyTheme.isMinimal
    val locale = LocalStrings.current.locale
    Column(Modifier.padding(vertical=SectionGap),verticalArrangement=Arrangement.spacedBy(12.dp)) {
        Text(title,style=if (isMinimal) MaterialTheme.typography.titleLarge.minimalWrapping(locale) else MaterialTheme.typography.titleLarge)
        Text(body,color=OpenfyTheme.colors.textMuted,style=if (isMinimal) MaterialTheme.typography.bodyMedium.minimalWrapping(locale) else MaterialTheme.typography.bodyMedium)
    }
}
@Composable internal fun Retry(message: String,retry: ()->Unit) = Retry(message, uiText("common.retry"), retry)

@Composable internal fun Retry(message: String,actionLabel: String,retry: ()->Unit) {
    if (OpenfyTheme.isMinimal) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(message, color = OpenfyTheme.colors.textMuted, style = MaterialTheme.typography.bodyMedium.minimalWrapping(LocalStrings.current.locale))
            MinimalSecondaryButton(onClick = retry) { Text(actionLabel) }
        }
        return
    }
    val clayFocus = if (OpenfyTheme.style == OpenfyThemeStyle.Clay) Modifier.clayFocusRing(CircleShape) else Modifier
    Column { Text(message,color=OpenfyTheme.colors.textMuted,style=MaterialTheme.typography.bodyMedium); TextButton(onClick=retry,modifier=clayFocus.heightIn(min=48.dp)) { Text(actionLabel) } }
}
internal fun LazyListScope.skeletons(keyPrefix: String = "loading") {
    repeat(7) { index ->
        gutterItem("$keyPrefix:$index") {
            val colors=OpenfyTheme.colors
            val isMinimal = OpenfyTheme.isMinimal
            val motion = LocalMotionUiConfig.current
            val shimmer = Modifier.motionShimmer(
                active = motion.active,
                baseColor = colors.raised,
                highlightColor = colors.overlay.copy(alpha = 0.08f)
            )
            val barShape = if (isMinimal) MinimalControlShape else CircleShape
            Row(
                Modifier.fillMaxWidth().heightIn(min=64.dp),
                horizontalArrangement=Arrangement.spacedBy(12.dp),
                verticalAlignment=Alignment.CenterVertically
            ) {
                Box(Modifier.size(48.dp).clip(RoundedCornerShape(Radii.row)).background(colors.raised).then(shimmer))
                Column(verticalArrangement=Arrangement.spacedBy(8.dp)) {
                    Box(Modifier.width(148.dp).height(14.dp).clip(barShape).background(colors.raised).then(shimmer))
                    Box(Modifier.width(88.dp).height(10.dp).clip(barShape).background(colors.raised).then(shimmer))
                }
            }
        }
    }
}

// Only failed requests observe the existing app-wide connectivity signal.
internal val LocalArtworkNetwork = staticCompositionLocalOf<StateFlow<Boolean>?> { null }

@Composable internal fun Cover(source: String?,modifier: Modifier,size: Dp,background: Color = OpenfyTheme.colors.surface) {
    Cover(source,modifier,with(LocalDensity.current) { size.roundToPx() },background)
}

@Composable internal fun Cover(source: String?,modifier: Modifier,sizePx: Int,background: Color = OpenfyTheme.colors.surface) {
    val url=remember(source,sizePx) { ArtworkUrls.sized(source,sizePx) }
    var fallback by remember(source,url) { mutableStateOf<String?>(null) }
    val request=fallback ?: url
    var loaded by remember(request) { mutableStateOf(false) }
    var attempt by remember(request) { mutableIntStateOf(0) }
    var retryDelay by remember(request) { mutableStateOf<Long?>(null) }
    retryDelay?.let { wait ->
        val network = LocalArtworkNetwork.current
        LaunchedEffect(request, attempt, network) {
            delay(wait)
            network?.first { it }
            retryDelay = null
            attempt++
        }
    }
    val context = LocalContext.current
    val reduced = LocalReducedMotion.current
    val model = remember(context, request, reduced) {
        request?.let {
            val data: Any = if (it.startsWith("https:")) it else File(it)
            ImageRequest.Builder(context)
                .data(data)
                .crossfade(if (reduced) 0 else 220)
                .build()
        }
    }
    Box(modifier.background(background),contentAlignment=Alignment.Center) {
        if(!loaded) {
            Icon(Icons.Default.MusicNote,null,Modifier.size(28.dp),tint=OpenfyTheme.colors.textMuted)
        }
        // Recreate only the failed painter, retaining Coil's original cache keys.
        if (model != null && request != null) key(request, attempt) {
            AsyncImage(
                model = model,
                contentDescription = null,
                modifier = Modifier.matchParentSize(),
                contentScale = ContentScale.Crop,
                onSuccess = { loaded = true; retryDelay = null },
                onError = { error ->
                    loaded = false
                    val next = if (fallback == null) ArtworkUrls.fallback(request) else null
                    if (next != null) fallback = next
                    else retryDelay = artworkRetryDelay(request, error.result.throwable, attempt)
                }
            )
        }
    }
}

@Composable internal fun ActionIcon(icon: ImageVector,label: String,tint: Color = OpenfyTheme.colors.text,modifier: Modifier = Modifier,action: ()->Unit) {
    if (OpenfyTheme.isMinimal) {
        MinimalIconButton(icon = icon, label = label, onClick = action, modifier = modifier, outlined = false, tintOverride = tint)
        return
    }
    val clayFocus = if (OpenfyTheme.style == OpenfyThemeStyle.Clay) Modifier.clayFocusRing(CircleShape, offset = 3.dp) else Modifier
    IconButton(onClick=action,modifier=modifier.sizeIn(minWidth=48.dp,minHeight=48.dp).then(clayFocus)) { Icon(icon,label,tint=tint) }
}
@Composable internal fun Confirm(title: String,body: String,dismiss: ()->Unit,confirmLabel: String = uiText("common.delete"),confirm: ()->Unit) {
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    AlertDialog(
        onDismissRequest=dismiss,
        modifier=if (isMinimal) Modifier.border(1.dp, minimalControlBorderColor(OpenfyTheme.tokens), MinimalDialogShape) else Modifier,
        shape=when {
            isMinimal -> MinimalDialogShape
            isClay -> clayDialogShape(OpenfyTheme.clay)
            else -> AlertDialogDefaults.shape
        },
        tonalElevation=if (isMinimal) 0.dp else AlertDialogDefaults.TonalElevation,
        containerColor=when {
            isMinimal -> colors.surface
            isClay -> colors.surface
            OpenfyTheme.isGlass -> colors.glassSolid
            else -> AlertDialogDefaults.containerColor
        },
        titleContentColor=if (isClay || isMinimal) colors.text else AlertDialogDefaults.titleContentColor,
        textContentColor=if (isClay || isMinimal) colors.textMuted else AlertDialogDefaults.textContentColor,
        title={ Text(title) },
        text={ Text(body) },
        confirmButton={ TextButton(onClick=confirm) { Text(confirmLabel) } },
        dismissButton={ TextButton(onClick=dismiss) { Text(uiText("common.cancel")) } }
    )
}

private val PlayCountEndPadding=4.dp

@Composable internal fun PlayCountHeading() {
    Text(uiText("android.ui.playsShort"),Modifier.padding(end=PlayCountEndPadding),color=OpenfyTheme.colors.textMuted,style=MaterialTheme.typography.labelSmall)
}

internal fun formatTrackDuration(durationMs: Long): String {
    if (durationMs <= 0) return ""
    val totalSeconds = durationMs / 1000
    val minutes = totalSeconds / 60
    val seconds = totalSeconds % 60
    return String.format("%d:%02d", minutes, seconds)
}

@Composable internal fun SongRow(
    song: Song,
    current: String?,
    play: ()->Unit,
    more: ()->Unit,
    plays: Int? = null,
    trackNumber: Int? = null,
    showFavorite: Boolean = true,
    artworkSize: Dp = 48.dp,
    status: (@Composable ()->Unit)? = null,
    actions: (@Composable ()->Unit)? = null,
    menu: (@Composable ()->Unit)? = null,
    artistColors: ArtistPageColors? = null,
    albumTint: AlbumTintColors? = null,
    albumArtist: String? = null,
    subtitleOverride: String? = null,
    isPlaying: Boolean = false,
    onFavorite: (()->Unit)? = null
) {
    val colors=OpenfyTheme.colors
    val motion=LocalMotionUiConfig.current
    val view=LocalView.current
    val isCurrent=current==song.id
    val rowShape = RoundedCornerShape(Radii.row)
    var focused by remember { mutableStateOf(false) }
    val isTinted = albumTint != null || artistColors != null
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val clayResolved = if (isClay) clayEffectivePalette(colors, OpenfyTheme.clay, OpenfyTheme.isDark, isTinted, LocalClayTintedPalette.current, OpenfyTheme.darkColors, OpenfyTheme.darkClay) else null
    val lilacPlain = !isTinted && OpenfyTheme.isGlass
    val primaryText = when {
        isClay && isTinted -> clayResolved!!.colors.text
        isTinted -> TintedPageText
        else -> colors.text
    }
    val accent = when {
        isMinimal -> minimalAccentColor(colors, OpenfyTheme.darkColors, isTinted)
        isClay -> clayResolved!!.colors.accent
        artistColors != null -> Color.White
        albumTint != null -> TintedPageAccent
        else -> colors.accent
    }
    val secondary = when {
        isClay && isTinted -> clayResolved!!.colors.textMuted
        albumTint != null -> albumTint.mutedColor
        artistColors != null -> ArtistSecondaryText
        else -> colors.textMuted
    }
    val rowFocusMod = if (isClay) {
        Modifier.clayFocusRing(rowShape, focusColor = clayResolved!!.colors.focus, tinted = isTinted, offset = 3.dp)
    } else Modifier
    val rowModifier = when {
        isMinimal -> Modifier
            .minimalActiveBar(accent, isCurrent, width = 2.dp)
            .minimalFocusRing(RectangleShape, inward = true, tinted = isTinted)
        isClay -> {
            // Song rows sit flat on the slab in Clay (zero per-row shadows) with a 3 dp active accent bar.
            val activeBg = when {
                !isCurrent -> Color.Transparent
                isTinted -> Color.White.copy(alpha = 0.08f)
                else -> clayResolved!!.colors.surface
            }
            Modifier
                .background(activeBg)
                .activeTrackAccentBar(accent, isCurrent, verticalInset = 8.dp)
        }
        albumTint != null -> Modifier
            .background(if (isCurrent) albumTint.surfaceColor else Color.Transparent)
            .border(2.dp, if (focused) Color(0xFF6DED9A) else Color.Transparent, rowShape)
            .onFocusChanged { focused = it.isFocused }
        artistColors != null -> Modifier
            .background(if (isCurrent) artistColors.surface else Color.Transparent)
            .border(2.dp, if (focused) Color.White else Color.Transparent, rowShape)
            .onFocusChanged { focused = it.isFocused }
        lilacPlain -> {
            val activeBg = if (isCurrent) colors.accent.copy(alpha = if (isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark)) 0.10f else 0.14f) else Color.Transparent
            val activeBorder = when {
                focused -> Modifier.border(2.dp, colors.focus, rowShape)
                isCurrent -> Modifier.border(1.dp, colors.accent.copy(alpha = if (isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark)) 0.24f else 0.28f), rowShape)
                else -> Modifier
            }
            Modifier
                .background(activeBg)
                .activeTrackAccentBar(colors.accent, isCurrent)
                .then(activeBorder)
                .onFocusChanged { focused = it.isFocused }
        }
        else -> Modifier
    }
    val pressMod = Modifier.motionPressScale(MotionPressTier.Row)
    val clickMod = if (isMinimal) {
        Modifier.combinedClickable(
            interactionSource = null,
            indication = minimalPressIndication(RectangleShape, tinted = isTinted),
            onClickLabel = uiText("player.play"),
            onLongClickLabel = uiText("player.songOptions"),
            onClick = play,
            onLongClick = { MotionHaptics.longPress(view, motion); more() }
        )
    } else {
        Modifier.combinedClickable(
            onClickLabel = uiText("player.play"),
            onLongClickLabel = uiText("player.songOptions"),
            onClick = play,
            onLongClick = { MotionHaptics.longPress(view, motion); more() }
        )
    }
    val padMod = when {
        isMinimal -> Modifier.padding(start = 10.dp, top = 6.dp, bottom = 6.dp, end = 2.dp)
        isClay -> Modifier.padding(start = 10.dp, top = 4.dp, bottom = 4.dp, end = 4.dp)
        lilacPlain -> Modifier.padding(start = 8.dp, top = 4.dp, bottom = 4.dp, end = 4.dp)
        else -> Modifier
    }
    Row(
        Modifier.fillMaxWidth().heightIn(min=56.dp).then(pressMod).then(rowFocusMod)
            .then(if (isMinimal) Modifier else Modifier.clip(rowShape))
            .then(rowModifier)
            .then(clickMod)
            .then(padMod)
            .semantics { if(isCurrent) stateDescription=uiText("player.nowPlaying") },
        verticalAlignment=Alignment.CenterVertically
    ) {
        if(trackNumber==null) {
            val coverBg = when {
                isMinimal -> if (isTinted) MinimalTintedLine else minimalArtworkFallbackColor(OpenfyTheme.tokens)
                artistColors != null -> artistColors.surface
                isClay -> clayArtworkFallbackColor(clayResolved!!.colors, clayResolved.clay, clayResolved.dark)
                lilacPlain -> glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, colors.raised)
                else -> colors.surface
            }
            val thumbShape = RoundedCornerShape(if (isClay) 10.dp else Radii.row)
            Cover(song.artwork,Modifier.size(artworkSize).clip(thumbShape),artworkSize,coverBg)
        } else if (isClay && isCurrent) {
            Box(Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                ClayEqualizerBars(playing = isPlaying, color = accent, modifier = Modifier.size(14.dp))
            }
        } else {
            if (isMinimal && isCurrent) {
                Box(Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                    if (motion.active && isPlaying) MotionEqualizer(playing = true, color = accent, modifier = Modifier.size(12.dp))
                    else MinimalEqualizerStatic(color = accent, modifier = Modifier.size(12.dp))
                }
            } else {
                Text("$trackNumber",Modifier.width(24.dp),color=secondary,style=MaterialTheme.typography.bodySmall,
                    textAlign=TextAlign.Center,maxLines=1)
            }
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f).padding(vertical=6.dp),verticalArrangement=Arrangement.spacedBy(2.dp)) {
            Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(6.dp)) {
                if(isCurrent && !isClay && !(isMinimal && trackNumber != null)) {
                    if (isMinimal) {
                        if (motion.active && isPlaying) MotionEqualizer(playing = true, color = accent, modifier = Modifier.size(12.dp))
                        else MinimalEqualizerStatic(color = accent, modifier = Modifier.size(12.dp))
                    } else if (motion.active) MotionEqualizer(playing = isPlaying, color = accent, modifier = Modifier.size(10.dp))
                    else Box(Modifier.size(5.dp).background(accent,CircleShape))
                }
                val titleStyle = if (isMinimal) {
                    MaterialTheme.typography.titleSmall.copy(
                        fontWeight = if (isCurrent) FontWeight.SemiBold else FontWeight.Normal
                    )
                } else if (isClay) {
                    MaterialTheme.typography.bodyMedium.copy(
                        fontWeight = if (isCurrent) FontWeight.SemiBold else FontWeight.Medium
                    )
                } else {
                    MaterialTheme.typography.titleSmall
                }
                Text(song.title,color=if(isCurrent) accent else primaryText,style=titleStyle,
                    maxLines=1,overflow=TextOverflow.Ellipsis)
            }
            Row(verticalAlignment=Alignment.CenterVertically) {
                if(song.offlineReady) {
                    Icon(Icons.Default.Download,uiText("downloads.availableOffline"),Modifier.size(12.dp),tint=if (isMinimal) secondary else accent)
                    Spacer(Modifier.width(4.dp))
                }
                val subtitleText = subtitleOverride?.takeIf(String::isNotBlank)
                    ?: song.artist.takeIf { it.isNotBlank() && (albumArtist.isNullOrBlank() || !it.equals(albumArtist, ignoreCase = true)) }
                if(subtitleText != null) {
                    Text(subtitleText,color=secondary,style=MaterialTheme.typography.bodySmall,maxLines=1,
                        overflow=TextOverflow.Ellipsis)
                }
            }
            status?.invoke()
        }
        if (isClay && isCurrent && trackNumber == null) {
            Spacer(Modifier.width(8.dp))
            ClayEqualizerBars(playing = isPlaying, color = accent, modifier = Modifier.size(14.dp))
        }
        if(onFavorite!=null) {
            IconButton(
                onClick=onFavorite,
                modifier=Modifier.sizeIn(minWidth=44.dp,minHeight=48.dp)
                    .semantics { contentDescription=if(song.favorite) "${uiText("player.unfavorite")}: ${song.title}" else "${uiText("player.favorite")}: ${song.title}" }
            ) {
                MotionFavoriteIcon(favorite=song.favorite,activeTint=accent,inactiveTint=secondary,modifier=Modifier.size(20.dp))
            }
        } else if(showFavorite && song.favorite) {
            Spacer(Modifier.width(8.dp))
            Icon(Icons.Default.Favorite,uiText("android.ui.favorite"),Modifier.size(14.dp),tint=if (isMinimal) primaryText else accent)
        }
        if(song.duration > 0 && albumTint != null) {
            Text(
                formatTrackDuration(song.duration),
                color = secondary,
                style = MaterialTheme.typography.bodySmall,
                maxLines = 1,
                modifier = Modifier.padding(end = 4.dp)
            )
        }
        actions?.invoke()
        Box {
            ActionIcon(Icons.Default.MoreVert,uiText("player.itemOptions", "title" to song.title),tint=primaryText,action=more)
            menu?.invoke()
        }
        if(plays!=null) {
            Text(
                "$plays",
                Modifier.width(48.dp).padding(end=PlayCountEndPadding).clearAndSetSemantics {
                    contentDescription=uiStrings.tp("counts.play",plays)
                },
                textAlign=TextAlign.End,color=secondary,style=MaterialTheme.typography.bodySmall,maxLines=1
            )
        }
    }
}
@Composable internal fun SongCard(song: Song,play: ()->Unit,more: ()->Unit) {
    val colors=OpenfyTheme.colors
    val motion=LocalMotionUiConfig.current
    val view=LocalView.current
    val size=144.dp
    if (OpenfyTheme.isMinimal) {
        val locale = LocalStrings.current.locale
        Column(
            Modifier.width(size)
                .minimalFocusRing(MinimalPanelShape, inward = true)
                .combinedClickable(
                    interactionSource = null,
                    indication = minimalPressIndication(MinimalPanelShape),
                    onClick = play,
                    onLongClick = { MotionHaptics.longPress(view, motion); more() }
                ),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Cover(song.artwork, Modifier.size(size).clip(MinimalPanelShape), size, background = minimalArtworkFallbackColor(OpenfyTheme.tokens))
            Text(song.title, maxLines = 1, overflow = TextOverflow.Ellipsis, color = colors.text,
                style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).minimalWrapping(locale))
            Text(song.artist, maxLines = 1, overflow = TextOverflow.Ellipsis, color = colors.textMuted, style = MaterialTheme.typography.bodySmall)
        }
        return
    }
    if (OpenfyTheme.style == OpenfyThemeStyle.Clay) {
        val clay = OpenfyTheme.clay
        val cardShape = clayCardShape(clay)
        val innerSize = size - 16.dp
        Column(
            Modifier.width(size)
                .clayPressFeedback(clay, cardShape, scaleTarget = 0.97f)
                .clay(
                    tier = ClayTier.Molded,
                    shape = cardShape,
                    colors = colors,
                    clay = clay,
                    moldedVariant = ClayMoldedVariant.CardLight,
                    focusable = true
                )
                .combinedClickable(onClick = play, onLongClick = { MotionHaptics.longPress(view, motion); more() })
                .padding(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Cover(
                song.artwork,
                Modifier.size(innerSize).clip(clayArtShape(clay)),
                innerSize,
                background = clayArtworkFallbackColor(colors, clay, OpenfyTheme.isDark)
            )
            Text(
                song.title,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                color = colors.text,
                style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold)
            )
            Text(song.artist, maxLines = 1, overflow = TextOverflow.Ellipsis, color = colors.textMuted, style = MaterialTheme.typography.bodySmall)
        }
        return
    }
    if (OpenfyTheme.isGlass) {
        val cardShape = RoundedCornerShape(Radii.feature)
        val innerSize = size - 16.dp
        Column(
            Modifier.width(size).motionPressScale(MotionPressTier.Card).openfyFocusRing(cardShape).openfyGlass(cardShape, GlassLevel.Surface)
                .combinedClickable(onClick=play,onLongClick={ MotionHaptics.longPress(view, motion); more() }).padding(8.dp),
            verticalArrangement=Arrangement.spacedBy(8.dp)
        ) {
            Cover(song.artwork,Modifier.size(innerSize).clip(RoundedCornerShape(Radii.card)),innerSize,background=glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, colors.raised))
            Text(song.title,maxLines=1,overflow=TextOverflow.Ellipsis,color=colors.text,style=MaterialTheme.typography.titleSmall)
            Text(song.artist,maxLines=1,overflow=TextOverflow.Ellipsis,color=colors.textMuted,style=MaterialTheme.typography.bodySmall)
        }
        return
    }
    Column(Modifier.width(size).motionPressScale(MotionPressTier.Card).combinedClickable(onClick=play,onLongClick={ MotionHaptics.longPress(view, motion); more() }),verticalArrangement=Arrangement.spacedBy(8.dp)) {
        Cover(song.artwork,Modifier.size(size).clip(RoundedCornerShape(Radii.card)),size,background=colors.raised)
        Text(song.title,maxLines=1,overflow=TextOverflow.Ellipsis,style=MaterialTheme.typography.titleSmall)
        Text(song.artist,maxLines=1,overflow=TextOverflow.Ellipsis,color=colors.textMuted,style=MaterialTheme.typography.bodySmall)
    }
}
@Composable internal fun Cards(
    cards: List<JsonObject>,
    kind: String,
    open: (String,String,String)->Unit,
    showYear: Boolean = false,
    centerArtistLabel: Boolean = false,
    artistSurface: Color? = null
) {
    val colors=OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val clay = OpenfyTheme.clay
    val lilac=artistSurface == null && OpenfyTheme.isGlass
    val size=if (kind == "artist" && centerArtistLabel) 124.dp else 144.dp
    val shape=if(kind=="artist") CircleShape else RoundedCornerShape(if (isMinimal) MinimalPanelRadius else Radii.card)
    val coverBg = artistSurface ?: if (isMinimal) minimalArtworkFallbackColor(OpenfyTheme.tokens) else colors.raised
    val locale = LocalStrings.current.locale
    CardRow {
        items(cards,key={ it.getValue("id").jsonPrimitive.content }) { card ->
            val name=(card["title"] ?: card["name"])?.jsonPrimitive?.content.orEmpty()
            val year=if (showYear) card["year"]?.jsonPrimitive?.intOrNull?.takeIf { it > 0 }?.toString() else null
            val centered = kind == "artist" && centerArtistLabel
            if (isMinimal) {
                val tinted = artistSurface != null
                Column(
                    Modifier.width(size)
                        .minimalFocusRing(MinimalPanelShape, inward = true, tinted = tinted)
                        .clickable(
                            interactionSource = null,
                            indication = minimalPressIndication(MinimalPanelShape, tinted = tinted),
                            onClick = { open(kind, card.getValue("id").jsonPrimitive.content, name) }
                        ),
                    horizontalAlignment = if (centered) Alignment.CenterHorizontally else Alignment.Start,
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Cover(card["artwork"]?.jsonPrimitive?.contentOrNull, Modifier.size(size).clip(shape), size, background = coverBg)
                    Text(
                        name,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        color = if (tinted) TintedPageText else colors.text,
                        textAlign = if (centered) TextAlign.Center else TextAlign.Start,
                        style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).minimalWrapping(locale)
                    )
                    if (year != null) {
                        Text(year, maxLines = 1, overflow = TextOverflow.Ellipsis,
                            color = if (tinted) ArtistSecondaryText else colors.textMuted, style = MaterialTheme.typography.bodySmall)
                    }
                }
            } else if (isClay) {
                val tintedClay = artistSurface != null
                val eff = clayEffectivePalette(colors, clay, OpenfyTheme.isDark, tintedClay, LocalClayTintedPalette.current, OpenfyTheme.darkColors, OpenfyTheme.darkClay)
                val cardShape = clayCardShape(eff.clay)
                val artShape = if (kind == "artist") CircleShape else clayArtShape(eff.clay)
                val innerSize = size - 16.dp
                Column(
                    Modifier.width(size)
                        .clayPressFeedback(eff.clay, cardShape, scaleTarget = 0.97f)
                        .clay(
                            tier = ClayTier.Molded,
                            shape = cardShape,
                            colors = eff.colors,
                            clay = eff.clay,
                            moldedVariant = ClayMoldedVariant.CardLight,
                            tinted = tintedClay,
                            tintedPalette = eff,
                            focusable = true
                        )
                        .clickable { open(kind, card.getValue("id").jsonPrimitive.content, name) }
                        .padding(8.dp),
                    horizontalAlignment = if (centered) Alignment.CenterHorizontally else Alignment.Start,
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Cover(
                        card["artwork"]?.jsonPrimitive?.contentOrNull,
                        Modifier.size(innerSize).clip(artShape),
                        innerSize,
                        background = clayArtworkFallbackColor(eff.colors, eff.clay, eff.dark)
                    )
                    Text(
                        name,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        color = eff.colors.text,
                        textAlign = if (centered) TextAlign.Center else TextAlign.Start,
                        style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold)
                    )
                    if (year != null) {
                        Text(year, maxLines = 1, overflow = TextOverflow.Ellipsis, color = eff.colors.textMuted, style = MaterialTheme.typography.bodySmall)
                    }
                }
            } else if (lilac) {
                val cardShape = RoundedCornerShape(Radii.feature)
                val innerSize = size - 16.dp
                Column(
                    Modifier.width(size).motionPressScale(MotionPressTier.Card).openfyFocusRing(cardShape).openfyGlass(cardShape, GlassLevel.Surface)
                        .clickable { open(kind,card.getValue("id").jsonPrimitive.content,name) }.padding(8.dp),
                    verticalArrangement=Arrangement.spacedBy(8.dp)
                ) {
                    Cover(card["artwork"]?.jsonPrimitive?.contentOrNull,Modifier.size(innerSize).clip(shape),innerSize,background=glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, colors.raised))
                    Text(name,maxLines=2,overflow=TextOverflow.Ellipsis,color=colors.text,style=MaterialTheme.typography.titleSmall)
                }
            } else {
                Column(
                    Modifier.width(size).motionPressScale(MotionPressTier.Card).clickable { open(kind,card.getValue("id").jsonPrimitive.content,name) },
                    horizontalAlignment = if (centered) Alignment.CenterHorizontally else Alignment.Start,
                    verticalArrangement = Arrangement.spacedBy(if (centered) 8.dp else 6.dp)
                ) {
                    Cover(card["artwork"]?.jsonPrimitive?.contentOrNull,Modifier.size(size).clip(shape),size,background=coverBg)
                    Text(
                        name,
                        maxLines=2,
                        overflow=TextOverflow.Ellipsis,
                        color=if (artistSurface != null) Color.White else LocalContentColor.current,
                        textAlign=if (centered) TextAlign.Center else TextAlign.Start,
                        style=MaterialTheme.typography.titleSmall
                    )
                    if (year != null) {
                        Text(year, maxLines=1, overflow=TextOverflow.Ellipsis, color=ArtistSecondaryText, style=MaterialTheme.typography.bodySmall)
                    }
                }
            }
        }
    }
}

internal val FavoriteArtworkColor=Color(0xff1c3528)
internal val FavoriteArtworkColorLight=Color(0xffdff4e7)

@Composable internal fun FavoritesCover(modifier: Modifier,size: Dp) {
    val colors = OpenfyTheme.colors
    if (OpenfyTheme.material) {
        val scheme = MaterialTheme.colorScheme
        Box(modifier.background(scheme.secondaryContainer),contentAlignment=Alignment.Center) {
            Icon(Icons.Default.Favorite,null,Modifier.size(size*0.42f),tint=scheme.onSecondaryContainer)
        }
        return
    }
    if (OpenfyTheme.isMinimal) {
        Box(
            modifier
                .background(colors.surface)
                .border(1.dp, minimalControlBorderColor(OpenfyTheme.tokens), MinimalPanelShape),
            contentAlignment = Alignment.Center
        ) {
            Icon(Icons.Default.FavoriteBorder, null, Modifier.size(size * 0.44f), tint = colors.text)
        }
        return
    }
    if (OpenfyTheme.isClay) {
        val bg = clayArtworkFallbackColor(colors, OpenfyTheme.clay, OpenfyTheme.isDark)
        Box(modifier.background(bg), contentAlignment = Alignment.Center) {
            Icon(Icons.Default.Favorite, null, Modifier.size(size * 0.42f), tint = colors.accent)
        }
        return
    }
    if (OpenfyTheme.isClassic && OpenfyTheme.isDark) {
        Box(modifier.background(FavoriteArtworkColor),contentAlignment=Alignment.Center) {
            Icon(Icons.Default.Favorite,null,Modifier.size(size*0.42f),tint=PlayerAccent)
        }
        return
    }
    if (OpenfyTheme.isClassic && !OpenfyTheme.isDark) {
        Box(modifier.background(FavoriteArtworkColorLight),contentAlignment=Alignment.Center) {
            Icon(Icons.Default.Favorite,null,Modifier.size(size*0.42f),tint=colors.accent)
        }
        return
    }
    val light = isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark)
    val bgModifier = if (light) {
        Modifier.background(glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, colors.raised))
    } else {
        Modifier.background(Brush.linearGradient(listOf(glassAccentSoft(OpenfyTheme.style, OpenfyTheme.tokens, colors.accent), colors.accent)))
    }
    val heartTint = if (light) colors.accent else colors.onAccent
    Box(modifier.then(bgModifier),contentAlignment=Alignment.Center) {
        Icon(Icons.Default.Favorite,null,Modifier.size(size*0.42f),tint=heartTint)
    }
}

@Composable internal fun ArtworkMosaic(artwork: List<String>,modifier: Modifier,size: Dp) {
    val colors=OpenfyTheme.colors
    val isClay = OpenfyTheme.isClay
    val isMinimal = OpenfyTheme.isMinimal
    val isGlassStyle = OpenfyTheme.isGlass
    val tileFill = when {
        isMinimal -> colors.surface
        isClay -> clayArtworkFallbackColor(colors, OpenfyTheme.clay, OpenfyTheme.isDark)
        isGlassStyle -> glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, colors.raised)
        else -> colors.raised
    }
    if(artwork.isEmpty()) {
        Box(
            modifier.background(tileFill).then(if (isMinimal) Modifier.border(1.dp, minimalControlBorderColor(OpenfyTheme.tokens), MinimalPanelShape) else Modifier),
            contentAlignment=Alignment.Center
        ) {
            val iconTint = when {
                isMinimal -> colors.text
                isClay -> colors.accent
                isGlassStyle -> colors.accent
                else -> colors.textMuted
            }
            Icon(Icons.Default.BarChart,null,Modifier.size(size*0.55f),tint=iconTint)
        }
        return
    }
    Column(modifier.background(colors.bg),verticalArrangement=Arrangement.spacedBy(1.dp)) {
        repeat(2) { row ->
            Row(Modifier.weight(1f),horizontalArrangement=Arrangement.spacedBy(1.dp)) {
                repeat(2) { column ->
                    val index=row*2+column
                    val source=artwork.getOrNull(index)
                    val tile=Modifier.weight(1f).fillMaxHeight()
                    if(source!=null) Cover(source,tile,size/2,background=if(isMinimal) minimalArtworkFallbackColor(OpenfyTheme.tokens) else if(isGlassStyle || isClay) tileFill else colors.surface)
                    else Box(tile.background(if (isMinimal) minimalArtworkFallbackColor(OpenfyTheme.tokens) else tileFill))
                }
            }
        }
    }
}

@Composable internal fun PillChip(label: String,selected: Boolean,greenSelection: Boolean = false,onClick: ()->Unit) {
    val motion = LocalMotionUiConfig.current
    val view = LocalView.current
    val hapticClick = { MotionHaptics.tick(view, motion); onClick() }
    if (OpenfyTheme.material) {
        MaterialFilterChip(label, selected, hapticClick)
        return
    }
    if (OpenfyTheme.isMinimal) {
        MinimalChip(label, selected, hapticClick)
        return
    }
    val colors=OpenfyTheme.colors
    if (OpenfyTheme.style == OpenfyThemeStyle.Clay) {
        val clay = OpenfyTheme.clay
        val chipShape = clayControlShape(clay)
        val foreground = if (selected) claySelectedChipContent(colors) else colors.text
        Box(
            Modifier
                .heightIn(min = 48.dp)
                .widthIn(min = 48.dp)
                .clayPressFeedback(clay, chipShape, scaleTarget = 0.97f)
                .clay(
                    tier = if (selected) ClayTier.Well else ClayTier.Molded,
                    shape = chipShape,
                    colors = colors,
                    clay = clay,
                    moldedVariant = ClayMoldedVariant.Control,
                    slimWell = selected,
                    focusable = true
                )
                .selectable(selected = selected, onClick = hapticClick, role = Role.Tab)
                .padding(horizontal = 10.dp, vertical = 10.dp),
            contentAlignment = Alignment.Center
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                if (selected) {
                    Icon(Icons.Default.Check, contentDescription = null, tint = foreground, modifier = Modifier.size(14.dp))
                }
                Text(
                    label,
                    color = foreground,
                    style = MaterialTheme.typography.labelMedium.copy(
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium
                    ),
                )
            }
        }
        return
    }
    val classic = !OpenfyTheme.isGlass
    val lightClassic = OpenfyTheme.isClassic && !OpenfyTheme.isDark
    val background=when {
        !selected && !classic -> colors.surface
        !selected -> colors.raised
        !classic -> colors.accent
        greenSelection -> if (lightClassic) FavoriteArtworkColorLight else FavoriteArtworkColor
        lightClassic -> colors.text
        else -> Color.White
    }
    val foreground=when {
        !selected -> colors.text
        !classic -> colors.onAccent
        greenSelection -> colors.accent
        lightClassic -> colors.surface
        else -> Color.Black
    }
    val pillModifier = if (!classic) {
        val shadowMod = if (!selected && isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark)) {
            val shadowTint = glassShadowColor(OpenfyTheme.style, OpenfyTheme.tokens)
            Modifier.shadow(2.dp, CircleShape, ambientColor = shadowTint, spotColor = shadowTint)
        } else Modifier
        val borderMod = if (!selected) Modifier.border(1.dp, glassCardBorderColor(OpenfyTheme.style, OpenfyTheme.tokens), CircleShape) else Modifier
        Modifier.heightIn(min=32.dp).then(shadowMod).background(background,CircleShape).then(borderMod)
            .padding(horizontal=12.dp,vertical=7.dp)
    } else {
        Modifier.heightIn(min=32.dp).background(background,CircleShape).padding(horizontal=12.dp,vertical=7.dp)
    }
    Box(
        Modifier.heightIn(min=48.dp).widthIn(min=48.dp).motionPressScale(MotionPressTier.Row).openfyFocusRing(CircleShape, offset = (-1).dp).clip(CircleShape)
            .selectable(selected=selected,onClick=hapticClick,role=Role.Tab),
        contentAlignment=Alignment.Center
    ) {
        Text(label,pillModifier,color=foreground,style=MaterialTheme.typography.labelMedium)
    }
}

internal data class ClaySearchFieldMetrics(
    val largeFont: Boolean,
    val fontSize: TextUnit,
    val lineHeight: TextUnit,
    val letterSpacing: TextUnit,
    val startPadding: Dp,
    val emptyEndPadding: Dp,
    val iconGap: Dp,
    val placeholderMaxLines: Int
)

internal fun claySearchFieldMetrics(fontScale: Float): ClaySearchFieldMetrics =
    if (fontScale >= 1.3f) {
        ClaySearchFieldMetrics(
            largeFont = true,
            fontSize = 14.sp,
            lineHeight = 18.sp,
            letterSpacing = 0.sp,
            startPadding = 12.dp,
            emptyEndPadding = 12.dp,
            iconGap = 8.dp,
            placeholderMaxLines = 2
        )
    } else {
        ClaySearchFieldMetrics(
            largeFont = false,
            fontSize = 16.sp,
            lineHeight = TextUnit.Unspecified,
            letterSpacing = TextUnit.Unspecified,
            startPadding = 14.dp,
            emptyEndPadding = 14.dp,
            iconGap = 10.dp,
            placeholderMaxLines = 1
        )
    }

@Composable internal fun SearchPill(
    query: String,
    onQuery: (String)->Unit,
    placeholder: String,
    modifier: Modifier = Modifier,
    height: Dp = 48.dp,
    clearLabel: String = uiText("search.clear"),
    artistColors: ArtistPageColors? = null,
    surfaceColor: Color? = null,
    onSubmit: (() -> Unit)? = null
) {
    val colors=OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val clay = OpenfyTheme.clay
    val isTinted = artistColors != null || surfaceColor != null
    val lilacPlain = !isTinted && OpenfyTheme.isGlass
    val keyboard=LocalSoftwareKeyboardController.current
    val reduced = LocalReducedMotion.current
    val endPadding by animateDpAsState(if (query.isEmpty()) 14.dp else 0.dp, if (reduced) snap() else tween(150), label = "searchPillEnd")
    if (isClay) {
        val eff = clayEffectivePalette(colors, clay, OpenfyTheme.isDark, isTinted, LocalClayTintedPalette.current, OpenfyTheme.darkColors, OpenfyTheme.darkClay)
        val inputShape = clayInputShape(eff.clay)
        val textColor = eff.colors.text
        val hintColor = eff.colors.textMuted
        val searchMetrics = claySearchFieldMetrics(LocalDensity.current.fontScale)
        val clayFieldStyle = if (searchMetrics.largeFont) {
            val localeTag = if (LocalStrings.current.locale.startsWith("en", ignoreCase = true)) "en" else "es"
            MaterialTheme.typography.bodyLarge.copy(
                color = textColor,
                fontSize = searchMetrics.fontSize,
                lineHeight = searchMetrics.lineHeight,
                letterSpacing = searchMetrics.letterSpacing,
                hyphens = Hyphens.Auto,
                localeList = LocaleList(Locale(localeTag))
            )
        } else {
            MaterialTheme.typography.bodyLarge.copy(color = textColor, fontSize = searchMetrics.fontSize)
        }
        val clayEndPadding = if (query.isEmpty() && searchMetrics.largeFont) searchMetrics.emptyEndPadding else endPadding
        BasicTextField(
            value = query,
            onValueChange = onQuery,
            modifier = modifier
                .heightIn(min = height)
                .clay(
                    tier = ClayTier.Well,
                    shape = inputShape,
                    colors = eff.colors,
                    clay = eff.clay,
                    tinted = isTinted,
                    tintedPalette = eff,
                    focusable = true
                )
                .semantics { contentDescription = placeholder },
            textStyle = clayFieldStyle,
            singleLine = true,
            cursorBrush = SolidColor(eff.colors.accent),
            keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Search),
            keyboardActions = KeyboardActions(onSearch = { keyboard?.hide(); onSubmit?.invoke() }),
            decorationBox = { input ->
                Row(
                    Modifier.padding(start = searchMetrics.startPadding, end = clayEndPadding),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(Icons.Default.Search, null, Modifier.size(20.dp), tint = hintColor)
                    Spacer(Modifier.width(searchMetrics.iconGap))
                    Box(Modifier.weight(1f).padding(vertical = 8.dp)) {
                        if (query.isEmpty()) Text(
                            placeholder,
                            style = clayFieldStyle,
                            color = hintColor,
                            maxLines = searchMetrics.placeholderMaxLines,
                            overflow = TextOverflow.Ellipsis
                        )
                        input()
                    }
                    AnimatedVisibility(
                        visible = query.isNotEmpty(),
                        enter = if (reduced) fadeIn(snap()) else fadeIn(tween(150)) + scaleIn(tween(150), initialScale = 0.8f),
                        exit = if (reduced) fadeOut(snap()) else fadeOut(tween(120)) + scaleOut(tween(120), targetScale = 0.8f)
                    ) {
                        ActionIcon(Icons.Default.Close, clearLabel, tint = hintColor) { onQuery("") }
                    }
                }
            }
        )
        return
    }
    val fieldStyle=MaterialTheme.typography.bodyLarge.copy(color=if (isTinted) TintedPageText else colors.text,fontSize=16.sp)
    var focused by remember { mutableStateOf(false) }
    val fieldShape = if (isMinimal) MinimalControlShape else CircleShape
    val accent = when {
        isMinimal -> minimalAccentColor(colors, OpenfyTheme.darkColors, isTinted)
        !isTinted -> colors.accent
        else -> Color.White
    }
    val secondary = if (isTinted) ArtistSecondaryText else colors.textMuted
    val focusRingColor = when {
        isMinimal -> minimalFocusColor(colors, OpenfyTheme.darkColors, isTinted)
        lilacPlain -> colors.focus
        else -> accent
    }
    val borderMod = when {
        isMinimal && focused -> Modifier.border(2.dp, focusRingColor, fieldShape)
        isMinimal -> Modifier.border(1.dp, minimalControlBorder(colors, OpenfyTheme.tokens, tinted = isTinted), fieldShape)
        focused -> Modifier.border(2.dp, focusRingColor, fieldShape)
        lilacPlain -> Modifier.border(1.dp, glassCardBorderColor(OpenfyTheme.style, OpenfyTheme.tokens), fieldShape)
        else -> Modifier
    }
    val shadowMod = when {
        isMinimal -> Modifier
        lilacPlain && isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark) -> {
            val shadowTint = glassShadowColor(OpenfyTheme.style, OpenfyTheme.tokens)
            Modifier.shadow(3.dp, fieldShape, ambientColor = shadowTint, spotColor = shadowTint)
        }
        else -> Modifier
    }
    val pillBg = when {
        isMinimal -> if (isTinted) Color.Transparent else colors.surface
        else -> surfaceColor ?: artistColors?.deep ?: if (lilacPlain) colors.surface else colors.raised
    }
    BasicTextField(
        value=query,onValueChange=onQuery,
        modifier=modifier.heightIn(min=height).then(shadowMod).clip(fieldShape).background(pillBg).then(borderMod)
            .onFocusChanged { focused=it.isFocused }.semantics { contentDescription=placeholder },
        textStyle=fieldStyle,singleLine=true,cursorBrush=SolidColor(accent),
        keyboardOptions=KeyboardOptions(autoCorrectEnabled=false,imeAction=ImeAction.Search),
        keyboardActions=KeyboardActions(onSearch={ keyboard?.hide(); onSubmit?.invoke() }),
        decorationBox={ input ->
            Row(Modifier.padding(start=14.dp,end=endPadding),
                verticalAlignment=Alignment.CenterVertically) {
                Icon(Icons.Default.Search,null,Modifier.size(20.dp),tint=secondary)
                Spacer(Modifier.width(10.dp))
                Box(Modifier.weight(1f).padding(vertical=8.dp)) {
                    if(query.isEmpty()) Text(placeholder,style=fieldStyle,color=secondary,maxLines=1,
                        overflow=TextOverflow.Ellipsis)
                    input()
                }
                AnimatedVisibility(
                    visible = query.isNotEmpty(),
                    enter = if (reduced) fadeIn(snap()) else fadeIn(tween(150)) + scaleIn(tween(150), initialScale = 0.8f),
                    exit = if (reduced) fadeOut(snap()) else fadeOut(tween(120)) + scaleOut(tween(120), targetScale = 0.8f)
                ) {
                    ActionIcon(Icons.Default.Close,clearLabel,tint=secondary) { onQuery("") }
                }
            }
        }
    )
}

internal fun LazyListScope.collectionFilterItem(
    key: String,query: String,onQuery: (String)->Unit,onFilters: ()->Unit,
    filtersActive: Boolean,filteredCount: Int? = null,placeholder: String = uiText("library.filters.searchPlaceholder"),
    artistColors: ArtistPageColors? = null,surfaceColor: Color? = null,countLabel: String? = "counts.song"
) {
    gutterItem(key) {
        val colors=OpenfyTheme.colors
        val reduced = LocalReducedMotion.current
        val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
        val isTinted = artistColors != null || surfaceColor != null
        Row(
            Modifier.then(if (isClay) Modifier.padding(vertical = 4.dp) else Modifier),
            verticalAlignment=Alignment.CenterVertically
        ) {
            SearchPill(query,onQuery,placeholder,Modifier.weight(1f),artistColors=artistColors,surfaceColor=surfaceColor)
            Spacer(Modifier.width(if (isClay) 6.dp else 4.dp))
            val isMinimal = OpenfyTheme.isMinimal
            val lilacFilter = !isTinted && OpenfyTheme.isGlass
            if (isMinimal) {
                Box(contentAlignment = Alignment.Center) {
                    MinimalIconButton(
                        icon = Icons.Default.Tune,
                        label = if (filtersActive) uiText("android.ui.filtersOn") else uiText("library.filters.showFilters"),
                        onClick = onFilters,
                        tinted = isTinted,
                        outlined = true
                    )
                    if (filtersActive) {
                        Box(
                            Modifier
                                .align(Alignment.TopEnd)
                                .padding(top = 8.dp, end = 8.dp)
                                .size(6.dp)
                                .background(minimalAccentColor(colors, OpenfyTheme.darkColors, isTinted))
                        )
                    }
                }
            } else if (isClay) {
                ClayIconPillButton(
                    icon = Icons.Default.Tune,
                    label = if (filtersActive) uiText("android.ui.filtersOn") else uiText("library.filters.showFilters"),
                    selected = filtersActive,
                    tinted = isTinted,
                    tintedPalette = LocalClayTintedPalette.current,
                    onClick = onFilters
                )
            } else IconButton(
                onClick=onFilters,
                modifier=Modifier.size(48.dp).then(if (lilacFilter) Modifier.openfyFocusRing(CircleShape, offset = (-1).dp) else Modifier)
            ) {
                val pillMod = when {
                    lilacFilter -> Modifier.size(42.dp).openfyGlass(CircleShape, GlassLevel.Control, isGlassTranslucent())
                    else -> Modifier
                }
                Box(pillMod, contentAlignment = Alignment.Center) {
                    Box {
                        Icon(Icons.Default.Tune,if(filtersActive) uiText("android.ui.filtersOn") else uiText("library.filters.showFilters"),
                            tint = when {
                                isTinted -> Color.White
                                lilacFilter -> colors.text
                                else -> LocalContentColor.current
                            })
                        androidx.compose.animation.AnimatedVisibility(
                            visible = filtersActive,
                            modifier = Modifier.align(Alignment.TopEnd),
                            enter = if (reduced) fadeIn(snap()) else fadeIn(tween(150)) + scaleIn(tween(150)),
                            exit = if (reduced) fadeOut(snap()) else fadeOut(tween(120)) + scaleOut(tween(120))
                        ) {
                            Box(Modifier.size(7.dp)
                                .background(if (!isTinted) colors.accent else Color.White,CircleShape))
                        }
                    }
                }
            }
        }
        var lastCount by remember { mutableStateOf(filteredCount) }
        if (filteredCount != null) lastCount = filteredCount
        AnimatedVisibility(
            visible = filteredCount != null,
            enter = if (reduced) fadeIn(snap()) else fadeIn(tween(180)) + expandVertically(tween(180)),
            exit = if (reduced) fadeOut(snap()) else fadeOut(tween(150)) + shrinkVertically(tween(150))
        ) {
            val count = lastCount ?: 0
            Text(LocalStrings.current.tp(countLabel ?: "counts.match",count),
                Modifier.padding(start=14.dp,top=8.dp,bottom=4.dp),
                color=if (isClay && isTinted) colors.textMuted else if (artistColors == null && surfaceColor == null) colors.textMuted else ArtistSecondaryText,
                style=MaterialTheme.typography.bodySmall)
        }
    }
}

internal fun LazyListScope.songItems(tracks: List<Song>,songMap: Map<String,Song>,currentId: String?,play: (Song)->Unit,
    onSongActions: (Song)->Unit,stats: Map<String,List<ListeningRow>> = emptyMap(),
    keyPrefix: String = "songs",trackNumbers: Map<String,Int> = emptyMap(),showFavorite: Boolean = true,
    artworkSize: Dp = 48.dp,artistColors: ArtistPageColors? = null,
    albumTint: AlbumTintColors? = null,albumArtist: String? = null,
    subtitleOverride: ((Song)->String?)? = null,isPlaying: Boolean = false,
    onFavorite: ((Song)->Unit)? = null,
    swipe: SongSwipe? = null, uniqueIds: Boolean = false) {
    // Library rows come from the songs primary key. Only playlists and other sources
    // that can repeat a song need a full pass to disambiguate occurrences.
    val occurrences = if (uniqueIds) null else {
        val counts = mutableMapOf<String, Int>()
        IntArray(tracks.size) { index ->
            val id = tracks[index].id
            ((counts[id] ?: 0) + 1).also { counts[id] = it }
        }
    }
    itemsIndexed(tracks,key={ index, song -> "$keyPrefix:${song.id}:${occurrences?.get(index) ?: 1}" }) { index, song ->
        val saved=songMap[song.id]
        val effectiveSong = if (saved == null || (saved.favorite == song.favorite && saved.offlineReady == song.offlineReady)) song
            else song.copy(favorite=saved.favorite, offlineReady=saved.offlineReady)
        val isMinimal = OpenfyTheme.isMinimal
        val isTinted = albumTint != null || artistColors != null
        val entranceMod = Modifier.motionStaggeredEntrance(index, keyPrefix)
        Column(Modifier.fillMaxWidth().withGutter().then(entranceMod)) {
            val rowContent: @Composable () -> Unit = {
                SongRow(
                    effectiveSong,
                    currentId,{ play(song) },{ onSongActions(song) },stats[song.id]?.sumOf { it.plays },
                    trackNumber=trackNumbers[song.id],showFavorite=showFavorite,artworkSize=artworkSize,artistColors=artistColors,
                    albumTint=albumTint,albumArtist=albumArtist,subtitleOverride=subtitleOverride?.invoke(song),isPlaying=isPlaying,
                    onFavorite=onFavorite?.let { toggle -> { toggle(song) } }
                )
            }
            if (swipe != null) {
                SwipeActionRow(song = effectiveSong, swipe = swipe, isTinted = isTinted, content = rowContent)
            } else {
                rowContent()
            }
            if (isMinimal) {
                if (index < tracks.lastIndex) {
                    MinimalHairlineDivider(minimalRegionLineColor(OpenfyTheme.colors, isTinted))
                }
            } else if(albumTint != null) {
                Box(
                    Modifier.fillMaxWidth().height(1.dp)
                        .background(if (OpenfyTheme.style == OpenfyThemeStyle.Clay) OpenfyTheme.colors.surface else albumTint.surfaceColor)
                )
            } else if(artistColors != null && index < tracks.lastIndex) {
                Box(Modifier.fillMaxWidth().padding(start = artworkSize + 12.dp).height(1.dp).background(ArtistHairline))
            }
        }
    }
}

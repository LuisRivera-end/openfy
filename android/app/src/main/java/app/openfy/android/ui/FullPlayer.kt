@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package app.openfy.android.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.basicMarquee
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import androidx.media3.common.Player
import app.openfy.android.data.Song
import app.openfy.android.lyrics.LyricsLine
import app.openfy.android.lyrics.activeLyricsWord
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.serialization.json.Json
import kotlin.math.abs
import kotlin.math.roundToLong

private val playerModes = listOf("Portada", "Letras", "Cola")
private val playerListFade = 32.dp
private val upcomingLyricsOpacity = floatArrayOf(1f, .52f, .33f, .21f, .11f, .06f)
private const val ModePillAlpha = 0.12f
private const val SelectedModeAlpha = 0.20f
private val lyricsJson = Json { ignoreUnknownKeys = true }
internal fun decodePlayerLyrics(lines: String): List<LyricsLine> =
    runCatching { lyricsJson.decodeFromString<List<LyricsLine>>(lines) }.getOrDefault(emptyList())

@Composable
internal fun FullPlayer(
    vm: OpenfyViewModel,
    song: Song,
    state: PlayerState,
    library: LibraryState,
    effects: Boolean,
    motion: Boolean,
    dismiss: () -> Unit,
    actions: () -> Unit,
    contextTitle: String? = null,
    upcomingIndices: List<Int>? = null,
    queueOccurrenceKeys: List<String>? = null,
    overlayOpen: Boolean = false
) {
    var mode by rememberSaveable { mutableStateOf("Portada") }
    val picture = rememberMobilePicture()
    var pictureQueue by rememberSaveable { mutableStateOf(false) }
    fun back() {
        when {
            pictureQueue -> pictureQueue = false
            picture.active -> picture.leave()
            else -> dismiss()
        }
    }
    LaunchedEffect(picture.active) { if (!picture.active) pictureQueue = false }
    Dialog(::back, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        SystemBarAppearance(dark = true, bg = AmbientVeil, transparentDialogBars = true)
        ExpandedMotionArtworkScope {
            if (picture.active) {
                MobilePictureWindow(state.playing)
                if (pictureQueue) Box(Modifier.fillMaxSize().background(AmbientVeil)) {
                    // The queue keeps the cover's tint, as in the portrait player, instead of a flat panel.
                    AmbientBackground(song.artwork, state.playing, Modifier.matchParentSize(), enabled = effects)
                    Column(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 24.dp)) {
                        PlayerHeader("Cola de reproducción", ::back, actions)
                        PlayerQueue(vm, song, state, library, upcomingIndices, queueOccurrenceKeys,
                            Modifier.weight(1f).fillMaxWidth())
                    }
                } else MobileBigPicture(vm, song, state, library, effects, motion, overlayOpen,
                    picture.leave, actions) { pictureQueue = true }
            } else Box(Modifier.fillMaxSize().background(AmbientVeil)) {
                AmbientBackground(song.artwork, state.playing, Modifier.matchParentSize(), enabled = effects)
                val reduced = rememberReducedMotion()
                Column(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 24.dp)) {
                    PlayerHeader(contextTitle, dismiss, actions, openPicture = picture.enter.takeIf { picture.available })
                    ModeSelector(mode, onSelect = { mode = it }, Modifier.align(Alignment.CenterHorizontally))
                    if (mode != "Letras") Spacer(Modifier.height(12.dp))
                    BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
                        val wide = maxWidth > maxHeight * 1.2f
                        val content: @Composable (Modifier) -> Unit = { modifier ->
                            when (mode) {
                                "Portada" -> PlayerArtwork(song, state.playing, effects && motion, dismiss, modifier,
                                    if (wide) Alignment.Center else Alignment.BottomCenter, reduced)
                                "Letras" -> PlayerLyrics(vm, song.id, state.playing, modifier, reduced)
                                "Cola" -> PlayerQueue(vm, song, state, library, upcomingIndices, queueOccurrenceKeys, modifier)
                            }
                        }
                        if (wide) {
                            Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                                content(Modifier.weight(1f).fillMaxHeight())
                                Column(Modifier.weight(1f)) {
                                    PlayerMetadata(vm, song, reduced)
                                    PlayerTransport(vm, song, state)
                                }
                            }
                        } else {
                            Column(Modifier.fillMaxSize()) {
                                if (mode == "Portada") {
                                    Column(Modifier.weight(1f).fillMaxWidth(), verticalArrangement = Arrangement.Center) {
                                        content(Modifier.weight(1f, fill = false).fillMaxWidth())
                                        Spacer(Modifier.height(24.dp))
                                        PlayerMetadata(vm, song, reduced)
                                    }
                                } else {
                                    content(Modifier.weight(1f).fillMaxWidth())
                                    Spacer(Modifier.height(10.dp))
                                    PlayerMetadata(vm, song, reduced)
                                }
                                PlayerTransport(vm, song, state)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PlayerHeader(context: String?, dismiss: () -> Unit, actions: () -> Unit, openPicture: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().playerSwipe(down = true, onSwipe = dismiss), verticalAlignment = Alignment.CenterVertically) {
        ActionIcon(Icons.Default.KeyboardArrowDown, "Cerrar reproductor", tint = PlayerText, action = dismiss)
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            Text("Sonando ahora", color = PlayerSecondaryText, fontSize = 11.sp, lineHeight = 14.sp)
            if (!context.isNullOrBlank()) {
                Text(context, color = PlayerText, fontSize = 13.sp, lineHeight = 17.sp,
                    fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        if (openPicture != null) ActionIcon(Icons.Default.Fullscreen, "Abrir Big Picture", tint = PlayerText, action = openPicture)
        ActionIcon(Icons.Default.MoreVert, "Opciones de la canción", tint = PlayerText, action = actions)
    }
}

@Composable
private fun ModeSelector(mode: String, onSelect: (String) -> Unit, modifier: Modifier = Modifier) {
    val selectedOverlay = (SelectedModeAlpha - ModePillAlpha) / (1f - ModePillAlpha)
    Row(modifier.selectableGroup().clip(CircleShape).background(Color.White.copy(alpha = ModePillAlpha)).padding(3.dp),
        verticalAlignment = Alignment.CenterVertically) {
        for (label in playerModes) {
            val selected = mode == label
            Box(
                Modifier.widthIn(min = 70.dp).heightIn(min = 48.dp).clip(CircleShape)
                    .background(if (selected) Color.White.copy(alpha = selectedOverlay) else Color.Transparent)
                    .selectable(selected = selected, role = Role.Tab, onClick = { onSelect(label) })
                    .padding(horizontal = 12.dp),
                contentAlignment = Alignment.Center
            ) {
                Text(label, color = if (selected) PlayerText else PlayerSecondaryText,
                    fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

@Composable
internal fun PlayerArtwork(
    song: Song,
    playing: Boolean,
    motion: Boolean,
    dismiss: (() -> Unit)?,
    modifier: Modifier,
    alignment: Alignment,
    reduced: Boolean,
    onArtworkPositioned: ((Rect) -> Unit)? = null
) {
    val scale by animateFloatAsState(if (playing || reduced) 1f else 0.92f,
        if (reduced) snap() else tween(300), label = "player artwork scale")
    val shape = RoundedCornerShape(Radii.player)
    val shadow = Color.Black.copy(alpha = 0.5f)
    val mainArtist = remember(song.metadata, song.artist) { song.motionArtist() }
    BoxWithConstraints(modifier, contentAlignment = alignment) {
        val side = minOf(maxWidth, maxHeight)
        val artwork = Modifier.size(side)
            .then(if (dismiss != null) Modifier.playerSwipe(down = true, onSwipe = dismiss) else Modifier)
            .then(if (onArtworkPositioned != null) Modifier.onGloballyPositioned { onArtworkPositioned(it.boundsInRoot()) } else Modifier)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
                if (alignment == Alignment.BottomCenter) translationY = size.height * (1f - scale) / 2f
            }
            .shadow(24.dp, shape, ambientColor = shadow, spotColor = shadow)
        if (motion && !reduced) MotionArtwork(mainArtist, song.album, song.artwork, playing, artwork, shape)
        else Cover(song.artwork, artwork.clip(shape), sizePx = 1024, background = PlayerSurface)
    }
}

@Composable
internal fun PlayerMetadata(vm: OpenfyViewModel, song: Song, reduced: Boolean, compact: Boolean = false) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            val marquee = if (reduced) Modifier else Modifier.basicMarquee()
            Text(song.title, Modifier.fillMaxWidth().then(marquee), color = PlayerText, fontSize = if (compact) 18.sp else 22.sp,
                lineHeight = if (compact) 21.sp else 27.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(song.artist, color = PlayerSecondaryText, fontSize = if (compact) 13.sp else 15.sp, lineHeight = if (compact) 16.sp else 21.sp,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        ActionIcon(if (song.favorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
            if (song.favorite) "Quitar de favoritas" else "Añadir a favoritas",
            if (song.favorite) PlayerAccent else PlayerText) { vm.favorite(song) }
    }
}

@Composable
internal fun PlayerTransport(vm: OpenfyViewModel, song: Song, state: PlayerState, compact: Boolean = false) {
    Column(Modifier.fillMaxWidth()) {
        PlayerProgress(vm, song.id, state.duration, compact)
        Row(Modifier.fillMaxWidth().padding(top = if (compact) 0.dp else 8.dp, bottom = if (compact) 0.dp else 12.dp), horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically) {
            TransportMode(Icons.Default.Shuffle, "Aleatorio", state.shuffle, vm::shuffle)
            TransportSkip(Icons.Default.SkipPrevious, "Anterior", vm::previous)
            FilledIconButton(onClick = vm::toggle, modifier = Modifier.size(if (compact) 48.dp else 72.dp), shape = CircleShape,
                colors = IconButtonDefaults.filledIconButtonColors(containerColor = Color.White, contentColor = Color.Black)) {
                Icon(if (state.playing) Icons.Default.Pause else Icons.Default.PlayArrow,
                    if (state.playing) "Pausar" else "Reproducir", Modifier.size(if (compact) 27.dp else 38.dp))
            }
            TransportSkip(Icons.Default.SkipNext, "Siguiente", vm::next)
            TransportMode(if (state.repeat == Player.REPEAT_MODE_ONE) Icons.Default.RepeatOne else Icons.Default.Repeat,
                "Repetición", state.repeat != Player.REPEAT_MODE_OFF, vm::repeat)
        }
    }
}

@Composable
private fun TransportSkip(icon: ImageVector, label: String, action: () -> Unit) {
    IconButton(onClick = action, modifier = Modifier.size(48.dp)) {
        Icon(icon, label, Modifier.size(40.dp), tint = Color.White)
    }
}

@Composable
private fun TransportMode(icon: ImageVector, label: String, active: Boolean, action: () -> Unit) {
    IconButton(onClick = action, modifier = Modifier.size(48.dp).semantics {
        stateDescription = if (active) "Activado" else "Desactivado"
    }) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Icon(icon, label, Modifier.size(24.dp), tint = if (active) PlayerAccent else Color.White)
            if (active) Box(Modifier.align(Alignment.BottomCenter).padding(bottom = 3.dp).size(4.dp).background(PlayerAccent, CircleShape))
        }
    }
}

@Composable
private fun PlayerProgress(vm: OpenfyViewModel, songId: String, duration: Long, compact: Boolean) {
    val position by vm.position.collectAsStateWithLifecycle()
    val end = duration.coerceAtLeast(1L).toFloat()
    var provisional by remember(songId) { mutableStateOf<Float?>(null) }
    val shown = (provisional ?: position.toFloat()).coerceIn(0f, end)
    val interaction = remember { MutableInteractionSource() }
    val dragged by interaction.collectIsDraggedAsState()
    var focused by remember { mutableStateOf(false) }
    val engaged = duration > 0 && (dragged || focused)
    Column {
        Slider(value = shown, onValueChange = { provisional = it }, onValueChangeFinished = {
            provisional?.let { vm.seek(it.roundToLong()) }
            provisional = null
        }, valueRange = 0f..end, enabled = duration > 0, interactionSource = interaction,
            modifier = Modifier.fillMaxWidth().height(if (compact) 28.dp else 48.dp).onFocusChanged { focused = it.isFocused }
                .semantics { contentDescription = "Posición de reproducción" },
            thumb = {
                Box(Modifier.size(12.dp).then(if (engaged) Modifier.background(Color.White, CircleShape) else Modifier))
            },
            track = {
                Canvas(Modifier.fillMaxWidth().height(8.dp)) {
                    val thickness = (if (dragged) 8.dp else 3.dp).toPx()
                    val top = (size.height - thickness) / 2f
                    val corner = CornerRadius(thickness / 2f)
                    val marker = size.width * (shown / end)
                    val from = if (layoutDirection == LayoutDirection.Rtl) size.width - marker else 0f
                    drawRoundRect(PlayerProgressTrack, Offset(0f, top), Size(size.width, thickness), corner)
                    if (marker > 0f) drawRoundRect(Color.White, Offset(from, top), Size(marker, thickness), corner)
                }
            })
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(playerTime(shown.roundToLong()), color = PlayerSecondaryText, fontSize = 11.sp, lineHeight = 14.sp)
            Text(playerTime(duration), color = PlayerSecondaryText, fontSize = 11.sp, lineHeight = 14.sp)
        }
    }
}

internal fun playerTime(ms: Long): String {
    val seconds = ms.coerceAtLeast(0) / 1000
    return "${seconds / 60}:${(seconds % 60).toString().padStart(2, '0')}"
}

@Composable
private fun PlayerLyrics(vm: OpenfyViewModel, songId: String, playing: Boolean, modifier: Modifier, reduced: Boolean) {
    val row by vm.lyrics.collectAsStateWithLifecycle()
    Box(modifier, contentAlignment = Alignment.Center) {
        val lyrics = row
        if (lyrics == null) {
            CircularProgressIndicator(color = PlayerAccent)
        } else {
            val lines = remember(lyrics.lines) { decodePlayerLyrics(lyrics.lines) }
            if (lines.isNotEmpty()) {
                key(songId) { TimedLyrics(vm, lines, reduced, playing = playing) }
            } else {
                Column(Modifier.fillMaxSize().playerListEdges().verticalScroll(rememberScrollState())
                    .padding(top = 24.dp, bottom = playerListFade),
                    verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    val text = when (lyrics.status) {
                        "instrumental" -> "Instrumental"
                        "not_found" -> "No encontramos letras para esta canción."
                        else -> lyrics.plainText
                    }
                    Text(text, color = PlayerText, fontSize = 26.sp, lineHeight = 34.sp, fontWeight = FontWeight.Bold)
                    if (lyrics.status == "error" || lyrics.status == "not_found") {
                        TextButton(onClick = { vm.loadLyrics(true) }) { Text("Reintentar", color = PlayerSecondaryText) }
                    }
                    if (lyrics.source.isNotEmpty()) Text("Fuente: ${lyrics.source}", color = PlayerSecondaryText, fontSize = 12.sp)
                }
            }
        }
    }
}

@Composable
internal fun TimedLyrics(
    vm: OpenfyViewModel,
    lines: List<LyricsLine>,
    reduced: Boolean,
    bigPicture: Boolean = false,
    playing: Boolean = false
) {
    val position = vm.position.collectAsStateWithLifecycle()
    val active by remember(lines) {
        derivedStateOf { lines.indexOfLast { it.time * 1000 <= position.value } }
    }
    val list = rememberLazyListState()
    var follow by remember { mutableStateOf(true) }
    var aligned by remember { mutableStateOf(false) }
    val dragged by list.interactionSource.collectIsDraggedAsState()
    LaunchedEffect(dragged) { if (dragged) follow = false }
    LaunchedEffect(active, follow, reduced) {
        if (follow) {
            val target = active.coerceAtLeast(0)
            if (reduced || active < 0 || bigPicture && !aligned) list.scrollToItem(target) else list.animateScrollToItem(target)
            aligned = true
        }
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val anchor = if (bigPicture) maxHeight * .28f else if (active >= 0) (maxHeight / 3f).coerceAtLeast(24.dp) else 24.dp
        LazyColumn(
            Modifier.fillMaxSize().playerListEdges(if (bigPicture) maxHeight * .18f else playerListFade),
            state = list,
            contentPadding = PaddingValues(
                top = anchor,
                bottom = if (bigPicture || active >= 0) (maxHeight - anchor - 48.dp).coerceAtLeast(playerListFade) else playerListFade
            ),
            verticalArrangement = Arrangement.spacedBy(if (bigPicture) 4.dp else 14.dp)
        ) {
            itemsIndexed(lines) { index, line ->
                if (bigPicture) {
                    val distance = index - active
                    val strength = when {
                        distance == 0 -> 1f
                        !follow -> .72f
                        distance < 0 -> .08f
                        else -> upcomingLyricsOpacity[distance.coerceAtMost(upcomingLyricsOpacity.lastIndex)]
                    }
                    val opacity by animateFloatAsState(strength, if (reduced) snap() else tween(220), label = "Lyric line")
                    Box(Modifier.fillMaxWidth().heightIn(min = 48.dp).semantics { selected = index == active }
                        .clickable { vm.seek((line.time * 1000).toLong()); follow = true }, contentAlignment = Alignment.CenterStart) {
                        Text(line.text.ifBlank { "···" }, color = PlayerText.copy(alpha = opacity), fontSize = 21.sp,
                            lineHeight = 26.sp, fontWeight = FontWeight.Bold)
                    }
                } else {
                    val nextLineTime = remember(lines, index) {
                        lines.drop(index + 1).firstOrNull { it.time > line.time }?.time
                    }
                    LyricVerse(line, nextLineTime, index == active, playing, reduced, position, vm::livePositionMs, vm::seek)
                }
            }
        }
        if (!follow) {
            FilledTonalButton(
                onClick = { follow = true },
                modifier = Modifier.align(Alignment.BottomCenter),
                colors = ButtonDefaults.filledTonalButtonColors(containerColor = FavoriteArtworkColor, contentColor = PlayerAccent)
            ) {
                Text("Seguir reproducción")
            }
        }
    }
}

@Composable
private fun LyricVerse(
    line: LyricsLine,
    nextLineTime: Double?,
    active: Boolean,
    playing: Boolean,
    reduced: Boolean,
    position: State<Long>,
    livePositionMs: () -> Long,
    seek: (Long) -> Unit
) {
    val modifier = Modifier
        .fillMaxWidth()
        .heightIn(min = 48.dp)
        .semantics { selected = active }
        .clickable { seek((line.time * 1000).toLong()) }
    val style = LocalTextStyle.current.copy(fontSize = 26.sp, lineHeight = 34.sp, fontWeight = FontWeight.Bold)
    if (active && line.words.isNotEmpty()) {
        val baseAt = position.value
        var liveAt by remember(line) { mutableLongStateOf(baseAt) }
        LaunchedEffect(line, baseAt, playing, reduced) {
            if (!playing || reduced || abs(liveAt - baseAt) > 500L) {
                liveAt = baseAt
            }
        }
        val lifecycle = LocalLifecycleOwner.current.lifecycle
        LaunchedEffect(line, playing, reduced, lifecycle) {
            if (!playing || reduced) return@LaunchedEffect
            lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
                while (isActive) {
                    liveAt = livePositionMs()
                    delay(33L)
                }
            }
        }
        val at = if (playing && !reduced) liveAt else baseAt
        val wordState = remember(line, nextLineTime, at) {
            activeLyricsWord(line, nextLineTime, at / 1000.0)
        }
        val wordRanges = remember(line) {
            var offset = 0
            line.words.map { word ->
                val start = offset
                offset += word.text.length
                val visibleEnd = (start + word.text.trimEnd().length).coerceAtLeast(start)
                start to visibleEnd
            }
        }
        var layoutSnapshot by remember(line) { mutableStateOf<TextLayoutResult?>(null) }
        val text = remember(line, wordState, reduced, layoutSnapshot) {
            buildAnnotatedString {
                val currentIndex = wordState?.first ?: -1
                val progress = wordState?.second ?: 0f
                line.words.forEachIndexed { index, word ->
                    when {
                        index < currentIndex -> withStyle(SpanStyle(color = PlayerText)) { append(word.text) }
                        index > currentIndex -> withStyle(SpanStyle(color = InactiveLyricsColor)) { append(word.text) }
                        reduced || progress >= 0.999f -> withStyle(SpanStyle(color = PlayerText)) { append(word.text) }
                        progress <= 0.001f -> withStyle(SpanStyle(color = InactiveLyricsColor)) { append(word.text) }
                        else -> {
                            val (charStart, charEnd) = wordRanges[index]
                            val layout = layoutSnapshot
                            val sweepBrush = if (
                                layout != null &&
                                charStart < charEnd &&
                                charEnd <= layout.layoutInput.text.length &&
                                layout.getLineForOffset(charStart) == layout.getLineForOffset(charEnd - 1)
                            ) {
                                val x0 = layout.getHorizontalPosition(charStart, usePrimaryDirection = true)
                                val x1 = layout.getHorizontalPosition(charEnd, usePrimaryDirection = true)
                                if (abs(x1 - x0) > 1f) {
                                    val litStop = (progress - 0.06f).coerceIn(0f, 1f)
                                    val dimStop = (progress + 0.06f).coerceIn(0f, 1f)
                                    Brush.horizontalGradient(
                                        colorStops = arrayOf(litStop to PlayerText, dimStop to InactiveLyricsColor),
                                        startX = x0,
                                        endX = x1
                                    )
                                } else null
                            } else null
                            val styleSpan = if (sweepBrush != null) {
                                SpanStyle(brush = sweepBrush)
                            } else {
                                SpanStyle(color = androidx.compose.ui.graphics.lerp(InactiveLyricsColor, PlayerText, progress))
                            }
                            withStyle(styleSpan) { append(word.text) }
                        }
                    }
                }
            }
        }
        Text(
            text = text,
            modifier = modifier,
            style = style,
            onTextLayout = { result ->
                val prev = layoutSnapshot
                if (prev == null || prev.size != result.size || prev.lineCount != result.lineCount) {
                    layoutSnapshot = result
                }
            }
        )
    } else {
        Text(line.text, modifier, color = if (active) PlayerText else InactiveLyricsColor, style = style)
    }
}

private fun Modifier.playerListEdges(fade: androidx.compose.ui.unit.Dp = playerListFade): Modifier = graphicsLayer {
    compositingStrategy = CompositingStrategy.Offscreen
}.drawWithCache {
    val edge = (fade.toPx() / size.height.coerceAtLeast(1f)).coerceIn(0f, .5f)
    val mask = Brush.verticalGradient(0f to Color.Transparent, edge to Color.White,
        1f - edge to Color.White, 1f to Color.Transparent)
    onDrawWithContent {
        drawContent()
        drawRect(mask, blendMode = BlendMode.DstIn)
    }
}

private data class QueueOccurrence(val index: Int, val id: String, val key: String)

@Composable
private fun PlayerQueue(
    vm: OpenfyViewModel,
    song: Song,
    state: PlayerState,
    library: LibraryState,
    upcomingIndices: List<Int>?,
    occurrenceKeys: List<String>?,
    modifier: Modifier
) {
    val rows = remember(state.queue, occurrenceKeys) {
        val counts = mutableMapOf<String, Int>()
        state.queue.mapIndexed { index, id ->
            val occurrence = counts.getOrDefault(id, 0)
            counts[id] = occurrence + 1
            QueueOccurrence(index, id, occurrenceKeys?.getOrNull(index) ?: "$id#$occurrence")
        }
    }
    val upcoming = remember(rows, state.index, state.shuffle, upcomingIndices) {
        val indices = upcomingIndices.takeIf { state.shuffle } ?: ((state.index + 1) until rows.size).toList()
        indices.distinct().filter { it != state.index }.mapNotNull { rows.getOrNull(it) }
    }
    val songs = remember(library.songs) { library.songs.associateBy { it.id } }
    val current = rows.getOrNull(state.index)
    val displayed = listOfNotNull(current) + upcoming
    LazyColumn(modifier.fillMaxWidth().playerListEdges(),
        contentPadding = PaddingValues(top = playerListFade - 12.dp, bottom = playerListFade)) {
        if (current != null) {
            item("now-heading") { QueueHeading("Ahora suena") }
            item(current.key, contentType = "track") { QueueRow(vm, current, song, displayed, active = true) }
        }
        item("next-heading") { QueueHeading("A continuación") }
        items(upcoming, key = { it.key }, contentType = { "track" }) { row ->
            QueueRow(vm, row, songs[row.id], displayed, active = false)
        }
    }
}

@Composable
private fun QueueHeading(text: String) {
    Text(text, Modifier.padding(top = 12.dp, bottom = 4.dp),
        color = PlayerSecondaryText, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold)
}

@Composable
private fun QueueRow(vm: OpenfyViewModel, row: QueueOccurrence, song: Song?, displayed: List<QueueOccurrence>, active: Boolean) {
    var menu by remember { mutableStateOf(false) }
    val at = displayed.indexOf(row)
    val previous = displayed.getOrNull(at - 1)
    val next = displayed.getOrNull(at + 1)
    val status = if (active) Modifier.semantics { stateDescription = "Sonando" } else Modifier
    Row(Modifier.fillMaxWidth().height(56.dp).then(status).clickable { vm.jump(row.index) }, verticalAlignment = Alignment.CenterVertically) {
        Cover(song?.artwork, Modifier.size(36.dp).clip(RoundedCornerShape(Radii.tile)), 36.dp, background = PlayerSurface)
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (active) Box(Modifier.padding(end = 6.dp).size(6.dp).background(PlayerAccent, CircleShape))
                Text(song?.title ?: "Canción", color = PlayerText, fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text(song?.artist.orEmpty(), color = PlayerSecondaryText, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Box {
            ActionIcon(Icons.Default.MoreVert, "Opciones de la pista", tint = PlayerText) { menu = true }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text("Subir") }, enabled = previous != null, onClick = {
                    menu = false
                    previous?.let { vm.moveQueue(row.index, it.index) }
                })
                DropdownMenuItem(text = { Text("Bajar") }, enabled = next != null, onClick = {
                    menu = false
                    next?.let { vm.moveQueue(row.index, it.index) }
                })
                DropdownMenuItem(text = { Text("Quitar de la cola") }, onClick = {
                    menu = false
                    vm.removeQueue(row.index)
                })
            }
        }
    }
}

@Composable
internal fun Modifier.playerSwipe(down: Boolean, onSwipe: () -> Unit): Modifier {
    val latestSwipe by rememberUpdatedState(onSwipe)
    return pointerInput(down) {
        var distance = 0f
        detectVerticalDragGestures(
            onDragStart = { distance = 0f },
            onVerticalDrag = { change, amount ->
                change.consume()
                distance += amount
            },
            onDragEnd = {
                val signed = if (down) distance else -distance
                if (signed >= 60.dp.toPx()) latestSwipe()
            }
        )
    }
}

@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package app.openfy.android.ui

import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.ExperimentalSharedTransitionApi
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationVector1D
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.basicMarquee
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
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
import androidx.compose.ui.draw.drawBehind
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
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.asComposeRenderEffect
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp as lerpColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.node.CompositionLocalConsumerModifierNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.currentValueOf
import androidx.compose.ui.node.invalidateDraw
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.intl.LocaleList
import androidx.compose.ui.text.style.BaselineShift
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.lerp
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
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.roundToLong
import kotlin.math.sin

private val playerModes = listOf("Portada", "Letras", "Cola")
private val playerListFade = 32.dp
private val upcomingLyricsOpacity = floatArrayOf(1f, .52f, .33f, .21f, .11f, .06f)
private val BigPictureInactiveWordColor = Color.White.copy(alpha = 0.60f)
private const val ModePillAlpha = 0.12f
private const val SelectedModeAlpha = 0.20f
private val lyricsJson = Json { ignoreUnknownKeys = true }
internal fun decodePlayerLyrics(lines: String): List<LyricsLine> =
    runCatching { lyricsJson.decodeFromString<List<LyricsLine>>(lines) }.getOrDefault(emptyList())

@OptIn(ExperimentalSharedTransitionApi::class)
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
    overlayOpen: Boolean = false,
    sharedTransition: PlayerSharedTransition? = null,
    onOpenEqualizer: (() -> Unit)? = null
) {
    var mode by rememberSaveable { mutableStateOf("Portada") }
    val picture = rememberMobilePicture()
    var pictureQueue by rememberSaveable { mutableStateOf(false) }
    val reduced = LocalReducedMotion.current
    val motionUi = LocalMotionUiConfig.current
    val swipeOffset = remember { Animatable(0f) }
    var backProgress by remember { mutableFloatStateOf(0f) }
    var skipDirection by remember { mutableIntStateOf(0) }
    fun back() {
        when {
            pictureQueue -> pictureQueue = false
            picture.active -> picture.leave()
            else -> dismiss()
        }
    }
    LaunchedEffect(picture.active) { if (!picture.active) pictureQueue = false }
    PredictiveBackHandler(enabled = !overlayOpen && !picture.active) { progress ->
        try {
            progress.collect { event -> backProgress = event.progress }
            backProgress = 0f
            dismiss()
        } catch (_: CancellationException) {
            backProgress = 0f
        }
    }
    BackHandler(enabled = !overlayOpen && picture.active && !pictureQueue) { picture.leave() }
    BackHandler(enabled = !overlayOpen && picture.active && pictureQueue) { pictureQueue = false }
    val sharedBoundsMod = if (sharedTransition != null && motionUi.active && !picture.active) {
        with(sharedTransition.scope) {
            Modifier.sharedBounds(
                rememberSharedContentState("player-container"),
                animatedVisibilityScope = sharedTransition.visibility,
                boundsTransform = { _, _ -> motionUi.specs.defaultSpatial() }
            )
        }
    } else Modifier
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val colors = OpenfyTheme.colors
    val playerBg = if (isClay) colors.bg else AmbientVeil
    Box(
        Modifier
            .fillMaxSize()
            .drawBehind {
                val dragP = (swipeOffset.value / 280.dp.toPx()).coerceIn(0f, 1f)
                val p = maxOf(dragP, backProgress)
                if (p > 0.001f) {
                    drawRect(Color.Black.copy(alpha = ((1f - p * 0.65f) * 0.55f).coerceIn(0f, 1f)))
                }
            }
            .pointerInput(Unit) {
                awaitPointerEventScope {
                    while (true) {
                        awaitPointerEvent().changes.forEach { it.consume() }
                    }
                }
            }
    ) {
        SystemBarAppearance(dark = if (isClay) OpenfyTheme.isDark else true, bg = playerBg, transparentDialogBars = !isClay)
        ExpandedMotionArtworkScope {
            if (picture.active) {
                MobilePictureWindow(state.playing)
                AnimatedContent(
                    targetState = pictureQueue,
                    transitionSpec = {
                        if (reduced) fadeIn(snap()) togetherWith fadeOut(snap())
                        else fadeIn(tween(240)) togetherWith fadeOut(tween(180))
                    },
                    label = "bigPictureQueue"
                ) { showQueue ->
                    if (showQueue) Box(Modifier.fillMaxSize().background(playerBg)) {
                        // The queue keeps the cover's tint, as in the portrait player, instead of a flat panel.
                        if (!isClay) AmbientBackground(song.artwork, state.playing, Modifier.matchParentSize(), enabled = effects)
                        Column(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 24.dp)) {
                            PlayerHeader("Cola de reproducción", ::back, actions, songTitle = song.title, onOpenEqualizer = onOpenEqualizer)
                            PlayerQueue(vm, song, state, library, upcomingIndices, queueOccurrenceKeys,
                                Modifier.weight(1f).fillMaxWidth())
                        }
                    } else MobileBigPicture(vm, song, state, library, effects, motion, overlayOpen,
                        picture.leave, actions) { pictureQueue = true }
                }
            } else Box(
                Modifier
                    .fillMaxSize()
                    .then(sharedBoundsMod)
                    .graphicsLayer {
                        val dragY = swipeOffset.value
                        val dragP = (dragY / 280.dp.toPx()).coerceIn(0f, 1f)
                        val p = backProgress
                        val backY = if (!reduced && p > 0f) p * 64.dp.toPx() else 0f
                        translationY = dragY + backY
                        val activeP = maxOf(dragP, if (reduced) 0f else p)
                        if (activeP > 0.001f) {
                            val scaleTarget = if (dragP >= p) 1f - dragP * 0.12f else 1f - p * 0.08f
                            scaleX = scaleTarget
                            scaleY = scaleTarget
                            val corner = activeP * 28.dp.toPx()
                            if (corner > 0.5f) {
                                shape = RoundedCornerShape(corner)
                                clip = true
                            }
                            if (!reduced && p > 0f) alpha = 1f - p * 0.18f
                        }
                    }
                    .background(playerBg)
            ) {
                if (!isClay) AmbientBackground(song.artwork, state.playing, Modifier.matchParentSize(), enabled = effects)
                Column(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 24.dp)) {
                    PlayerHeader(contextTitle, dismiss, actions, openPicture = picture.enter.takeIf { picture.available }, swipeOffset = swipeOffset, songTitle = song.title, onOpenEqualizer = onOpenEqualizer)
                    ModeSelector(mode, onSelect = { mode = it }, reduced = reduced, Modifier.align(Alignment.CenterHorizontally))
                    Spacer(Modifier.height(12.dp))
                    BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
                        val wide = maxWidth > maxHeight * 1.2f
                        val content: @Composable (String, Modifier) -> Unit = { activeMode, modifier ->
                            when (activeMode) {
                                "Portada" -> PlayerArtwork(
                                    song = song,
                                    playing = state.playing,
                                    motion = effects && motion,
                                    dismiss = dismiss,
                                    modifier = modifier,
                                    alignment = if (wide) Alignment.Center else Alignment.BottomCenter,
                                    reduced = reduced,
                                    swipeOffset = swipeOffset,
                                    onNext = { skipDirection = 1; vm.next() },
                                    onPrevious = { skipDirection = -1; vm.previous() },
                                    skipDirection = skipDirection,
                                    sharedTransition = sharedTransition
                                )
                                "Letras" -> PlayerLyrics(vm, song.id, state.playing, modifier, reduced)
                                "Cola" -> PlayerQueue(vm, song, state, library, upcomingIndices, queueOccurrenceKeys, modifier)
                            }
                        }
                        if (wide) {
                            Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                                AnimatedContent(
                                    targetState = mode,
                                    modifier = Modifier.weight(1f).fillMaxHeight(),
                                    transitionSpec = {
                                        if (reduced) fadeIn(snap()) togetherWith fadeOut(snap())
                                        else fadeIn(tween(220)) togetherWith fadeOut(tween(160))
                                    },
                                    label = "playerWideMode"
                                ) { activeMode ->
                                    content(activeMode, Modifier.fillMaxSize())
                                }
                                Column(Modifier.weight(1f)) {
                                    PlayerMetadata(vm, song, reduced)
                                    PlayerTransport(vm, song, state, onPreviousClick = { skipDirection = -1; vm.previous() }, onNextClick = { skipDirection = 1; vm.next() })
                                }
                            }
                        } else {
                            Column(Modifier.fillMaxSize()) {
                                AnimatedContent(
                                    targetState = mode,
                                    modifier = Modifier.weight(1f).fillMaxWidth(),
                                    transitionSpec = {
                                        if (reduced) fadeIn(snap()) togetherWith fadeOut(snap())
                                        else fadeIn(tween(220)) togetherWith fadeOut(tween(160))
                                    },
                                    label = "playerPortraitMode"
                                ) { activeMode ->
                                    if (activeMode == "Portada") {
                                        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.Center) {
                                            content(activeMode, Modifier.weight(1f, fill = false).fillMaxWidth())
                                            Spacer(Modifier.height(24.dp))
                                            PlayerMetadata(vm, song, reduced)
                                        }
                                    } else {
                                        Column(Modifier.fillMaxSize()) {
                                            content(activeMode, Modifier.weight(1f).fillMaxWidth())
                                            Spacer(Modifier.height(10.dp))
                                            PlayerMetadata(vm, song, reduced)
                                        }
                                    }
                                }
                                PlayerTransport(vm, song, state, onPreviousClick = { skipDirection = -1; vm.previous() }, onNextClick = { skipDirection = 1; vm.next() })
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PlayerHeader(
    context: String?,
    dismiss: () -> Unit,
    actions: () -> Unit,
    openPicture: (() -> Unit)? = null,
    swipeOffset: Animatable<Float, AnimationVector1D>? = null,
    songTitle: String? = null,
    onOpenEqualizer: (() -> Unit)? = null
) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val colors = OpenfyTheme.colors
    val strings = LocalStrings.current
    val primaryTint = if (isClay) colors.text else PlayerText
    val secondaryTint = if (isClay) colors.textMuted else PlayerSecondaryText
    var overflowMenu by remember { mutableStateOf(false) }
    Row(
        Modifier.fillMaxWidth().playerSwipe(down = true, onSwipe = dismiss, offset = swipeOffset),
        verticalAlignment = Alignment.CenterVertically
    ) {
        if (isClay) ClayIconPillButton(Icons.Default.KeyboardArrowDown, "Cerrar reproductor", onClick = dismiss)
        else ActionIcon(Icons.Default.KeyboardArrowDown, "Cerrar reproductor", tint = PlayerText, action = dismiss)
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            Text("Sonando ahora", color = secondaryTint, fontSize = 11.sp, lineHeight = 14.sp)
            if (!context.isNullOrBlank()) {
                Text(context, color = primaryTint, fontSize = 13.sp, lineHeight = 17.sp,
                    fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        if (openPicture != null) {
            if (isClay) ClayIconPillButton(Icons.Default.Fullscreen, "Abrir Big Picture", onClick = openPicture)
            else ActionIcon(Icons.Default.Fullscreen, "Abrir Big Picture", tint = PlayerText, action = openPicture)
        }
        if (onOpenEqualizer != null) {
            Box {
                val overflowLabel = strings.t("player.moreOptions")
                if (isClay) ClayIconPillButton(Icons.Default.MoreVert, overflowLabel, onClick = { overflowMenu = true })
                else ActionIcon(Icons.Default.MoreVert, overflowLabel, tint = PlayerText, action = { overflowMenu = true })
                DropdownMenu(
                    expanded = overflowMenu,
                    onDismissRequest = { overflowMenu = false },
                    containerColor = if (isClay) colors.glassSolid else MenuDefaults.containerColor
                ) {
                    DropdownMenuItem(
                        text = { Text(strings.t("settings.equalizer.open")) },
                        onClick = {
                            overflowMenu = false
                            onOpenEqualizer()
                        }
                    )
                    DropdownMenuItem(
                        text = {
                            val songLabel = if (!songTitle.isNullOrBlank()) {
                                strings.t("player.itemOptions", "title" to songTitle)
                            } else {
                                strings.t("player.moreOptions")
                            }
                            Text(songLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        },
                        onClick = {
                            overflowMenu = false
                            actions()
                        }
                    )
                }
            }
        } else {
            if (isClay) ClayIconPillButton(Icons.Default.MoreVert, "Opciones de la canción", onClick = actions)
            else ActionIcon(Icons.Default.MoreVert, "Opciones de la canción", tint = PlayerText, action = actions)
        }
    }
}

@Composable
private fun ModeSelector(mode: String, onSelect: (String) -> Unit, reduced: Boolean, modifier: Modifier = Modifier) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.clay
    val selectedOverlay = (SelectedModeAlpha - ModePillAlpha) / (1f - ModePillAlpha)
    val motionUi = LocalMotionUiConfig.current
    val view = LocalView.current
    val selectedIndex = playerModes.indexOf(mode).coerceAtLeast(0)
    val indicatorPos = remember { Animatable(selectedIndex.toFloat()) }
    LaunchedEffect(selectedIndex, motionUi.active, reduced) {
        if (motionUi.active && !reduced) {
            indicatorPos.animateTo(selectedIndex.toFloat(), motionUi.specs.defaultSpatial())
        } else {
            indicatorPos.snapTo(selectedIndex.toFloat())
        }
    }
    val containerMod = if (isClay) {
        modifier
            .openfyFocusRing(CircleShape)
            .clay(
                shape = CircleShape,
                colors = colors,
                clay = clay,
                backgroundColor = colors.raised,
                borderColor = clayBorderColor(colors),
                borderWidth = 1.dp,
                elevation = 4.dp
            )
    } else {
        modifier
            .clip(CircleShape)
            .background(Color.White.copy(alpha = ModePillAlpha))
    }
    val indicatorColor = if (isClay) colors.accent else Color.White.copy(alpha = selectedOverlay)
    val largeModeLabels = isClay && LocalDensity.current.fontScale >= 1.2f
    val rowWidthMod = if (isClay) {
        if (largeModeLabels) Modifier.fillMaxWidth().widthIn(max = 324.dp) else Modifier.widthIn(max = 258.dp)
    } else {
        Modifier
    }
    Row(
        containerMod
            .then(rowWidthMod)
            .selectableGroup()
            .padding(3.dp)
            .drawBehind {
                val slotWidth = size.width / playerModes.size.toFloat()
                val x = indicatorPos.value.coerceIn(0f, (playerModes.size - 1).toFloat()) * slotWidth
                drawRoundRect(
                    color = indicatorColor,
                    topLeft = Offset(x, 0f),
                    size = Size(slotWidth, size.height),
                    cornerRadius = CornerRadius(size.height / 2f, size.height / 2f)
                )
            },
        verticalAlignment = Alignment.CenterVertically
    ) {
        for (label in playerModes) {
            val selected = mode == label
            val targetText = when {
                isClay && selected -> colors.onAccent
                isClay -> colors.text
                selected -> PlayerText
                else -> PlayerSecondaryText
            }
            val textColor by animateColorAsState(
                targetText,
                if (reduced) snap() else tween(180),
                label = "modePillText"
            )
            val tabWidthMod = if (isClay) {
                Modifier.weight(1f).widthIn(min = if (largeModeLabels) 72.dp else 78.dp)
            } else {
                Modifier.width(78.dp)
            }
            Box(
                tabWidthMod.heightIn(min = 48.dp)
                    .then(if (isClay) Modifier.openfyFocusRing(CircleShape, offset = (-1).dp) else Modifier)
                    .clip(CircleShape)
                    .then(if (isClay) Modifier.clayPressFeedback(clay, CircleShape) else Modifier)
                    .selectable(selected = selected, role = Role.Tab, onClick = {
                        MotionHaptics.tick(view, motionUi)
                        onSelect(label)
                    })
                    .padding(horizontal = 8.dp),
                contentAlignment = Alignment.Center
            ) {
                if (isClay) {
                    Text(
                        label,
                        color = textColor,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        textAlign = TextAlign.Center,
                        maxLines = 2,
                        style = LocalTextStyle.current.copy(
                            hyphens = Hyphens.Auto,
                            localeList = LocaleList("es")
                        )
                    )
                } else {
                    Text(label, color = textColor, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                }
            }
        }
    }
}

@OptIn(ExperimentalSharedTransitionApi::class)
@Composable
internal fun PlayerArtwork(
    song: Song,
    playing: Boolean,
    motion: Boolean,
    dismiss: (() -> Unit)?,
    modifier: Modifier,
    alignment: Alignment,
    reduced: Boolean,
    onArtworkPositioned: ((Rect) -> Unit)? = null,
    swipeOffset: Animatable<Float, AnimationVector1D>? = null,
    onNext: (() -> Unit)? = null,
    onPrevious: (() -> Unit)? = null,
    skipDirection: Int = 0,
    sharedTransition: PlayerSharedTransition? = null
) {
    val motionUi = LocalMotionUiConfig.current
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val dragX = remember { Animatable(0f) }
    val scale by animateFloatAsState(if (playing || reduced) 1f else 0.92f,
        if (reduced) snap() else tween(300), label = "player artwork scale")
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.clay
    val shape = RoundedCornerShape(if (isClay) ClayLargeRadius else Radii.player)
    val shadow = if (isClay) clay.drop else Color.Black.copy(alpha = 0.5f)
    val mainArtist = remember(song.metadata, song.artist) { song.motionArtist() }
    val sharedCoverMod = if (sharedTransition != null && motionUi.active) {
        with(sharedTransition.scope) {
            Modifier.sharedElement(
                rememberSharedContentState("player-cover-${song.id}"),
                animatedVisibilityScope = sharedTransition.visibility,
                boundsTransform = { _, _ -> motionUi.specs.defaultSpatial() }
            )
        }
    } else Modifier
    val gestureMod = if (dismiss != null || onNext != null || onPrevious != null) {
        val latestDismiss by rememberUpdatedState(dismiss)
        val latestNext by rememberUpdatedState(onNext)
        val latestPrev by rememberUpdatedState(onPrevious)
        Modifier.pointerInput(dismiss != null, onNext != null, onPrevious != null, reduced, motionUi.active) {
            val touchSlop = viewConfiguration.touchSlop
            val vertThreshold = 60.dp.toPx()
            val horizThreshold = 72.dp.toPx()
            val maxResist = 14.dp.toPx()
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                var totalDx = 0f
                var totalDy = 0f
                var lockedAxis = 0 // 0 = undecided, 1 = horizontal, 2 = vertical
                var crossedThreshold = false
                while (true) {
                    val event = awaitPointerEvent()
                    val change = event.changes.firstOrNull { it.id == down.id } ?: event.changes.firstOrNull() ?: break
                    if (!change.pressed) {
                        if (lockedAxis == 1) {
                            if (totalDx <= -horizThreshold) {
                                latestNext?.invoke()
                            } else if (totalDx >= horizThreshold) {
                                latestPrev?.invoke()
                            }
                            scope.launch {
                                dragX.animateTo(0f, if (motionUi.active) motionUi.specs.defaultSpatial() else snap())
                            }
                        } else if (lockedAxis == 2) {
                            if (totalDy >= vertThreshold) {
                                latestDismiss?.invoke()
                            }
                            swipeOffset?.let { anim ->
                                scope.launch {
                                    anim.animateTo(0f, if (reduced) snap() else spring(stiffness = Spring.StiffnessMediumLow))
                                }
                            }
                        }
                        break
                    }
                    val delta = change.position - change.previousPosition
                    totalDx += delta.x
                    totalDy += delta.y
                    if (lockedAxis == 0) {
                        val absX = abs(totalDx)
                        val absY = abs(totalDy)
                        if (absX > touchSlop || absY > touchSlop) {
                            lockedAxis = if (absX > absY && (latestNext != null || latestPrev != null)) 1
                            else if (latestDismiss != null) 2
                            else 0
                        }
                    }
                    if (lockedAxis == 1) {
                        change.consume()
                        val over = (abs(totalDx) - horizThreshold).coerceAtLeast(0f)
                        val damped = if (totalDx >= 0f) {
                            minOf(totalDx, horizThreshold) + over * 0.35f
                        } else {
                            -(minOf(-totalDx, horizThreshold) + over * 0.35f)
                        }
                        if (abs(totalDx) >= horizThreshold && !crossedThreshold) {
                            crossedThreshold = true
                            MotionHaptics.threshold(view, motionUi)
                        } else if (abs(totalDx) < horizThreshold) {
                            crossedThreshold = false
                        }
                        scope.launch { dragX.snapTo(damped) }
                    } else if (lockedAxis == 2) {
                        change.consume()
                        val visualY = if (totalDy >= 0f) totalDy else (totalDy * 0.15f).coerceAtLeast(-maxResist)
                        if (totalDy >= vertThreshold && !crossedThreshold) {
                            crossedThreshold = true
                            MotionHaptics.threshold(view, motionUi)
                        } else if (totalDy < vertThreshold) {
                            crossedThreshold = false
                        }
                        swipeOffset?.let { anim -> scope.launch { anim.snapTo(visualY) } }
                    }
                }
            }
        }
    } else Modifier
    BoxWithConstraints(modifier, contentAlignment = alignment) {
        val side = minOf(maxWidth, maxHeight)
        val artwork = Modifier.size(side)
            .then(gestureMod)
            .then(if (onArtworkPositioned != null) Modifier.onGloballyPositioned { onArtworkPositioned(it.boundsInRoot()) } else Modifier)
            .then(sharedCoverMod)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
                if (alignment == Alignment.BottomCenter) translationY = size.height * (1f - scale) / 2f
                val dx = dragX.value
                if (dx != 0f) {
                    translationX = dx
                    val w = size.width.coerceAtLeast(1f)
                    rotationZ = (dx / w) * 4f
                    alpha = (1f - abs(dx) / w * 0.35f).coerceIn(0.45f, 1f)
                }
            }
            .shadow(24.dp, shape, ambientColor = shadow, spotColor = shadow)
        AnimatedContent(
            targetState = song,
            contentKey = { it.id },
            transitionSpec = {
                if (!motionUi.active) {
                    fadeIn(snap()) togetherWith fadeOut(snap())
                } else {
                    val dir = if (skipDirection == 0) 1 else skipDirection
                    val inSlide = slideInHorizontally(motionUi.specs.defaultSpatial()) { width -> dir * (width / 4) }
                    val outSlide = slideOutHorizontally(motionUi.specs.fastSpatial()) { width -> -dir * (width / 4) }
                    (inSlide + fadeIn(motionUi.specs.fastEffects())) togetherWith (outSlide + fadeOut(motionUi.specs.fastEffects()))
                }
            },
            label = "artworkTrackSlide"
        ) { targetSong ->
            val targetArtist = remember(targetSong.metadata, targetSong.artist) { targetSong.motionArtist() }
            val artMod = if (isClay) artwork.clayHighlightOverlay(shape, clay, borderColor = clayBorderColor(colors)) else artwork
            if (motion && !reduced) MotionArtwork(targetArtist, targetSong.album, targetSong.artwork, playing, artMod, shape)
            else Cover(targetSong.artwork, artMod.clip(shape), sizePx = 1024, background = if (isClay) colors.raised else PlayerSurface)
        }
    }
}

@Composable
internal fun PlayerMetadata(vm: OpenfyViewModel, song: Song, reduced: Boolean, compact: Boolean = false) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.clay
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            val marquee = if (reduced) Modifier else Modifier.basicMarquee()
            Text(song.title, Modifier.fillMaxWidth().then(marquee), color = if (isClay) colors.text else PlayerText, fontSize = if (compact) 18.sp else 22.sp,
                lineHeight = if (compact) 21.sp else 27.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(song.artist, color = if (isClay) colors.textMuted else PlayerSecondaryText, fontSize = if (compact) 13.sp else 15.sp, lineHeight = if (compact) 16.sp else 21.sp,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        val favLabel = if (song.favorite) "Quitar de favoritas" else "Añadir a favoritas"
        IconButton(
            onClick = { vm.favorite(song) },
            modifier = Modifier
                .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                .then(if (isClay) Modifier.openfyFocusRing(CircleShape, offset = (-1).dp) else Modifier.motionPressScale(MotionPressTier.Row))
                .semantics { contentDescription = favLabel }
        ) {
            if (isClay) {
                Box(
                    Modifier
                        .size(42.dp)
                        .clay(
                            shape = CircleShape,
                            colors = colors,
                            clay = clay,
                            backgroundColor = if (song.favorite) colors.raised else clay.fill,
                            borderColor = if (song.favorite) colors.accent else clayBorderColor(colors),
                            elevation = 4.dp
                        )
                        .clayPressFeedback(clay, CircleShape, scaleTarget = 0.94f),
                    contentAlignment = Alignment.Center
                ) {
                    MotionFavoriteIcon(
                        favorite = song.favorite,
                        activeTint = colors.accent,
                        inactiveTint = colors.text,
                        modifier = Modifier.size(22.dp)
                    )
                }
            } else {
                MotionFavoriteIcon(
                    favorite = song.favorite,
                    activeTint = PlayerAccent,
                    inactiveTint = PlayerText,
                    modifier = Modifier.size(24.dp)
                )
            }
        }
    }
}

@Composable
internal fun PlayerTransport(
    vm: OpenfyViewModel,
    song: Song,
    state: PlayerState,
    compact: Boolean = false,
    onPreviousClick: () -> Unit = vm::previous,
    onNextClick: () -> Unit = vm::next
) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.clay
    val playPauseLabel = if (state.playing) "Pausar" else "Reproducir"
    Column(Modifier.fillMaxWidth()) {
        PlayerProgress(vm, song.id, state.duration, state.playing, compact)
        Row(Modifier.fillMaxWidth().padding(top = if (compact) 0.dp else 8.dp, bottom = if (compact) 0.dp else 12.dp), horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically) {
            TransportMode(Icons.Default.Shuffle, "Aleatorio", state.shuffle, vm::shuffle)
            TransportSkip(Icons.Default.SkipPrevious, "Anterior", onPreviousClick)
            val ctaContainer = playerPrimaryContainer()
            val ctaContent = playerPrimaryContent()
            val ctaModifier = if (isClay) {
                Modifier
                    .size(if (compact) 48.dp else 72.dp)
                    .openfyFocusRing(CircleShape)
                    .shadow(8.dp, CircleShape, ambientColor = clay.drop, spotColor = clay.drop)
                    .clayHighlightOverlay(CircleShape, clay)
                    .clayPressFeedback(clay, CircleShape, scaleTarget = 0.95f)
            } else {
                Modifier
                    .size(if (compact) 48.dp else 72.dp)
                    .motionPressScale(MotionPressTier.PrimaryFab, squircleInMaterial = true)
            }
            FilledIconButton(
                onClick = vm::toggle,
                modifier = ctaModifier.semantics { contentDescription = playPauseLabel },
                shape = CircleShape,
                colors = IconButtonDefaults.filledIconButtonColors(containerColor = ctaContainer, contentColor = ctaContent)
            ) {
                MotionPlayPauseIcon(state.playing, ctaContent, Modifier.size(if (compact) 27.dp else 38.dp))
            }
            TransportSkip(Icons.Default.SkipNext, "Siguiente", onNextClick)
            TransportMode(if (state.repeat == Player.REPEAT_MODE_ONE) Icons.Default.RepeatOne else Icons.Default.Repeat,
                "Repetición", state.repeat != Player.REPEAT_MODE_OFF, vm::repeat)
        }
    }
}

@Composable
private fun TransportSkip(icon: ImageVector, label: String, action: () -> Unit) {
    if (OpenfyTheme.style == OpenfyThemeStyle.Clay) {
        ClayIconPillButton(icon, label, onClick = action, pillSize = 46.dp, iconSize = 28.dp)
    } else {
        IconButton(onClick = action, modifier = Modifier.size(48.dp).motionPressScale(MotionPressTier.Row)) {
            Icon(icon, label, Modifier.size(40.dp), tint = Color.White)
        }
    }
}

@Composable
private fun TransportMode(icon: ImageVector, label: String, active: Boolean, action: () -> Unit) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.clay
    val reduced = LocalReducedMotion.current
    val motionUi = LocalMotionUiConfig.current
    val view = LocalView.current
    val specFloat = if (reduced) snap<Float>() else tween<Float>(200)
    val specColor = if (reduced) snap<Color>() else tween<Color>(200)
    val activeColor = playerAccent()
    val inactiveColor = if (isClay) colors.text else Color.White
    val tint by animateColorAsState(if (active) activeColor else inactiveColor, specColor, label = "transportModeTint")
    val dotProgress = animateFloatAsState(if (active) 1f else 0f, specFloat, label = "transportModeDot")
    IconButton(
        onClick = { MotionHaptics.tick(view, motionUi); action() },
        modifier = Modifier
            .size(48.dp)
            .then(if (isClay) Modifier.openfyFocusRing(CircleShape, offset = (-1).dp) else Modifier.motionPressScale(MotionPressTier.Row))
            .semantics { stateDescription = if (active) "Activado" else "Desactivado" }
    ) {
        val pillMod = if (isClay) {
            Modifier
                .size(42.dp)
                .clay(
                    shape = CircleShape,
                    colors = colors,
                    clay = clay,
                    backgroundColor = if (active) colors.raised else colors.surface,
                    borderColor = if (active) colors.accent else clayBorderColor(colors),
                    elevation = 4.dp
                )
                .clayPressFeedback(clay, CircleShape, scaleTarget = 0.94f)
        } else Modifier.fillMaxSize()
        Box(pillMod, contentAlignment = Alignment.Center) {
            Icon(icon, label, Modifier.size(if (isClay) 21.dp else 24.dp), tint = tint)
            Box(
                Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 3.dp)
                    .size(4.dp)
                    .graphicsLayer {
                        val p = dotProgress.value
                        scaleX = p
                        scaleY = p
                        alpha = p
                    }
                    .background(activeColor, CircleShape)
            )
        }
    }
}

@Composable
private fun PlayerProgress(vm: OpenfyViewModel, songId: String, duration: Long, playing: Boolean, compact: Boolean) {
    val position by vm.position.collectAsStateWithLifecycle()
    val end = duration.coerceAtLeast(1L).toFloat()
    var provisional by remember(songId) { mutableStateOf<Float?>(null) }
    val shown = (provisional ?: position.toFloat()).coerceIn(0f, end)
    val interaction = remember { MutableInteractionSource() }
    val dragged by interaction.collectIsDraggedAsState()
    var focused by remember { mutableStateOf(false) }
    val engaged = duration > 0 && (dragged || focused)
    val reduced = LocalReducedMotion.current
    val motionUi = LocalMotionUiConfig.current
    val progressSpec = if (reduced) snap<Float>() else tween<Float>(160)
    val engageProgress = animateFloatAsState(if (engaged) 1f else 0f, progressSpec, label = "progressEngage")
    val dragProgress = animateFloatAsState(
        if (dragged) 1f else 0f,
        if (motionUi.active) motionUi.specs.fastSpatial() else snap(),
        label = "progressDrag"
    )
    val waveActive = playing && !dragged && duration > 0 && motionUi.active
    val waveAmplitude = animateFloatAsState(
        if (waveActive) 1f else 0f,
        if (motionUi.active) motionUi.specs.defaultEffects() else snap(),
        label = "waveAmplitude"
    )
    var trackWidthPx by remember { mutableIntStateOf(0) }
    val density = LocalDensity.current
    val progressFraction = (shown / end).coerceIn(0f, 1f)
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.clay
    val trackFillColor = if (isClay) colors.accent else Color.White
    val trackBgColor = if (isClay) colors.raised else PlayerProgressTrack
    val trackBorderColor = if (isClay) clayBorderColor(colors) else Color.Transparent

    Column {
        Box(Modifier.fillMaxWidth().onSizeChanged { trackWidthPx = it.width }) {
            Slider(
                value = shown,
                onValueChange = { provisional = it },
                onValueChangeFinished = {
                    provisional?.let { vm.seek(it.roundToLong()) }
                    provisional = null
                },
                valueRange = 0f..end,
                enabled = duration > 0,
                interactionSource = interaction,
                modifier = Modifier.fillMaxWidth().height(if (compact && !isClay) 28.dp else 48.dp)
                    .then(if (isClay) Modifier.openfyFocusRing(RoundedCornerShape(12.dp)) else Modifier)
                    .onFocusChanged { focused = it.isFocused }
                    .semantics { contentDescription = "Posición de reproducción" },
                thumb = {
                    Box(
                        Modifier
                            .size(if (isClay) 16.dp else 12.dp)
                            .graphicsLayer {
                                val p = engageProgress.value
                                scaleX = p
                                scaleY = p
                                alpha = p
                            }
                            .then(
                                if (isClay) Modifier.shadow(4.dp, CircleShape, ambientColor = clay.drop, spotColor = clay.drop)
                                    .background(colors.surface, CircleShape)
                                    .border(2.5.dp, colors.accent, CircleShape)
                                else Modifier.background(Color.White, CircleShape)
                            )
                    )
                },
                track = {
                    Box(
                        Modifier
                            .fillMaxWidth()
                            .height(10.dp)
                            .then(
                                MotionWavyTrackElement(
                                    fraction = progressFraction,
                                    waveActive = waveActive,
                                    waveAmplitude = waveAmplitude,
                                    dragProgress = dragProgress,
                                    trackColor = trackBgColor,
                                    fillColor = trackFillColor,
                                    borderColor = trackBorderColor
                                )
                            )
                    )
                }
            )
            androidx.compose.animation.AnimatedVisibility(
                visible = dragged && duration > 0 && motionUi.active,
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .offset(y = (-26).dp)
                    .graphicsLayer {
                        val fraction = (shown / end).coerceIn(0f, 1f)
                        val pillW = with(density) { 48.dp.toPx() }
                        val usable = (trackWidthPx.toFloat() - pillW).coerceAtLeast(0f)
                        translationX = (fraction * trackWidthPx - pillW / 2f).coerceIn(0f, usable)
                    },
                enter = fadeIn(motionUi.specs.fastEffects()) + scaleIn(motionUi.specs.fastSpatial(), initialScale = 0.85f),
                exit = fadeOut(motionUi.specs.fastEffects()) + scaleOut(motionUi.specs.fastEffects(), targetScale = 0.85f)
            ) {
                Box(
                    Modifier
                        .clip(CircleShape)
                        .background(if (isClay) colors.accent else Color.White)
                        .padding(horizontal = 10.dp, vertical = 3.dp)
                ) {
                    Text(
                        playerTime(shown.roundToLong()),
                        color = if (isClay) colors.onAccent else Color.Black,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1
                    )
                }
            }
        }
        val timeColor = if (isClay) colors.textMuted else PlayerSecondaryText
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(playerTime(shown.roundToLong()), color = timeColor, fontSize = 11.sp, lineHeight = 14.sp)
            Text(playerTime(duration), color = timeColor, fontSize = 11.sp, lineHeight = 14.sp)
        }
    }
}

internal fun playerTime(ms: Long): String {
    val seconds = ms.coerceAtLeast(0) / 1000
    return "${seconds / 60}:${(seconds % 60).toString().padStart(2, '0')}"
}

private data class MotionWavyTrackElement(
    private val fraction: Float,
    private val waveActive: Boolean,
    private val waveAmplitude: State<Float>,
    private val dragProgress: State<Float>,
    private val trackColor: Color,
    private val fillColor: Color,
    private val borderColor: Color
) : ModifierNodeElement<MotionWavyTrackNode>() {
    override fun create(): MotionWavyTrackNode =
        MotionWavyTrackNode(fraction, waveActive, waveAmplitude, dragProgress, trackColor, fillColor, borderColor)

    override fun update(node: MotionWavyTrackNode) {
        node.updateParams(fraction, waveActive, waveAmplitude, dragProgress, trackColor, fillColor, borderColor)
    }

    override fun InspectorInfo.inspectableProperties() {
        name = "motionWavyTrack"
        properties["fraction"] = fraction
        properties["waveActive"] = waveActive
    }
}

private class MotionWavyTrackNode(
    private var fraction: Float,
    private var waveActive: Boolean,
    private var waveAmplitude: State<Float>,
    private var dragProgress: State<Float>,
    private var trackColor: Color,
    private var fillColor: Color,
    private var borderColor: Color
) : Modifier.Node(),
    CompositionLocalConsumerModifierNode,
    DrawModifierNode {

    private var phase = 0f
    private val wavePath = Path()
    private val ticker = ChoreographerFrameTicker { dt ->
        phase += dt * 4.5f
        invalidateDraw()
    }

    override fun onAttach() {
        ticker.onAttach()
    }

    override fun onDetach() {
        ticker.detach()
    }

    fun updateParams(
        fraction: Float,
        waveActive: Boolean,
        waveAmplitude: State<Float>,
        dragProgress: State<Float>,
        trackColor: Color,
        fillColor: Color,
        borderColor: Color
    ) {
        this.fraction = fraction
        this.waveActive = waveActive
        this.waveAmplitude = waveAmplitude
        this.dragProgress = dragProgress
        this.trackColor = trackColor
        this.fillColor = fillColor
        this.borderColor = borderColor
        ticker.setActive(waveActive)
        invalidateDraw()
    }

    override fun ContentDrawScope.draw() {
        ticker.syncLifecycle(currentValueOf(LocalLifecycleOwner).lifecycle, waveActive)
        drawContent()
        val baseThickness = if (borderColor.alpha > 0f) 5.dp else 3.dp
        val thickness = lerp(baseThickness, 8.dp, dragProgress.value.coerceIn(0f, 1.15f)).toPx()
        val centerY = size.height / 2f
        val top = centerY - thickness / 2f
        val corner = CornerRadius(thickness / 2f)
        val marker = size.width * fraction.coerceIn(0f, 1f)
        val isRtl = layoutDirection == LayoutDirection.Rtl
        val from = if (isRtl) size.width - marker else 0f
        drawRoundRect(trackColor, Offset(0f, top), Size(size.width, thickness), corner)
        if (borderColor.alpha > 0f) {
            drawRoundRect(borderColor, Offset(0f, top), Size(size.width, thickness), corner, style = Stroke(width = 1.dp.toPx()))
        }
        if (marker > 0f) {
            val amp = waveAmplitude.value
            if (amp > 0.02f && marker > 6.dp.toPx()) {
                val ampPx = 2.0.dp.toPx() * amp
                val wavelengthPx = 22.dp.toPx()
                val stepPx = 3.dp.toPx()
                wavePath.reset()
                val startX = if (isRtl) size.width else 0f
                val dir = if (isRtl) -1f else 1f
                var dist = 0f
                wavePath.moveTo(startX, centerY + ampPx * sin(phase))
                while (dist < marker) {
                    dist = (dist + stepPx).coerceAtMost(marker)
                    val x = startX + dir * dist
                    val taper = ((marker - dist) / 8.dp.toPx()).coerceIn(0f, 1f)
                    val y = centerY + ampPx * taper * sin(phase + (dist / wavelengthPx) * (2f * PI.toFloat()))
                    wavePath.lineTo(x, y)
                }
                drawPath(
                    path = wavePath,
                    color = fillColor,
                    style = Stroke(width = thickness, cap = StrokeCap.Round)
                )
            } else {
                drawRoundRect(fillColor, Offset(from, top), Size(marker, thickness), corner)
            }
        }
    }
}

@Composable
private fun PlayerLyrics(vm: OpenfyViewModel, songId: String, playing: Boolean, modifier: Modifier, reduced: Boolean) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val colors = OpenfyTheme.colors
    val row by vm.lyrics.collectAsStateWithLifecycle()
    Box(modifier, contentAlignment = Alignment.Center) {
        val lyrics = row
        if (lyrics == null) {
            CircularProgressIndicator(color = playerAccent())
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
                    Text(text, color = if (isClay) colors.text else PlayerText, fontSize = 26.sp, lineHeight = 34.sp, fontWeight = FontWeight.Bold)
                    if (lyrics.status == "error" || lyrics.status == "not_found") {
                        TextButton(
                            onClick = { vm.loadLyrics(true) },
                            modifier = Modifier.heightIn(min = 48.dp).then(if (isClay) Modifier.openfyFocusRing(CircleShape) else Modifier)
                        ) { Text("Reintentar", color = if (isClay) colors.accent else PlayerSecondaryText) }
                    }
                    if (lyrics.source.isNotEmpty()) Text("Fuente: ${lyrics.source}", color = if (isClay) colors.textMuted else PlayerSecondaryText, fontSize = 12.sp)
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
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.clay
    val motionUi = LocalMotionUiConfig.current
    val blurEnabled = !isClay && follow && !dragged && OpenfyTheme.effects && motionUi.active && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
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
                val nextLineTime = remember(lines, index) {
                    lines.drop(index + 1).firstOrNull { it.time > line.time }?.time
                }
                if (bigPicture) {
                    val distance = index - active
                    val strength = when {
                        distance == 0 -> 1f
                        !follow -> .72f
                        distance < 0 -> .08f
                        else -> upcomingLyricsOpacity[distance.coerceAtMost(upcomingLyricsOpacity.lastIndex)]
                    }
                    val opacityState = animateFloatAsState(strength, if (reduced) snap() else tween(220), label = "Lyric line")
                    val scaleState = animateFloatAsState(
                        if (index == active || !motionUi.active) 1f else 0.94f,
                        if (motionUi.active) motionUi.specs.defaultSpatial() else snap(),
                        label = "Lyric scale"
                    )
                    val targetBlur = if (blurEnabled && abs(distance) >= 2) {
                        ((abs(distance) - 1) * 1.6f).coerceAtMost(4.5f)
                    } else 0f
                    val blurState = animateFloatAsState(
                        targetBlur,
                        if (motionUi.active) motionUi.specs.fastEffects() else snap(),
                        label = "Lyric blur"
                    )
                    Box(
                        Modifier
                            .fillMaxWidth()
                            .heightIn(min = 48.dp)
                            .semantics { selected = index == active }
                            .clickable { vm.seek((line.time * 1000).toLong()); follow = true },
                        contentAlignment = Alignment.CenterStart
                    ) {
                        LyricVerse(
                            line = line,
                            nextLineTime = nextLineTime,
                            active = index == active,
                            playing = playing,
                            motionUi = motionUi,
                            reduced = reduced,
                            position = position,
                            livePositionMs = vm::livePositionMs,
                            seek = vm::seek,
                            bigPicture = true,
                            textModifier = Modifier.graphicsLayer {
                                alpha = opacityState.value
                                val s = scaleState.value
                                scaleX = s
                                scaleY = s
                                transformOrigin = TransformOrigin(0f, 0.5f)
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                    val px = blurState.value.dp.toPx()
                                    renderEffect = if (px > 0.5f) {
                                        android.graphics.RenderEffect
                                            .createBlurEffect(px, px, android.graphics.Shader.TileMode.CLAMP)
                                            .asComposeRenderEffect()
                                    } else null
                                }
                            }
                        )
                    }
                } else {
                    LyricVerse(
                        line = line,
                        nextLineTime = nextLineTime,
                        active = index == active,
                        playing = playing,
                        motionUi = motionUi,
                        reduced = reduced,
                        position = position,
                        livePositionMs = vm::livePositionMs,
                        seek = vm::seek
                    )
                }
            }
        }
        AnimatedVisibility(
            visible = !follow,
            modifier = Modifier.align(Alignment.BottomCenter),
            enter = if (reduced) fadeIn(snap()) else fadeIn(tween(200)) + slideInVertically(tween(200)) { it / 2 },
            exit = if (reduced) fadeOut(snap()) else fadeOut(tween(150)) + slideOutVertically(tween(150)) { it / 2 }
        ) {
            FilledTonalButton(
                onClick = { follow = true },
                shape = CircleShape,
                border = if (isClay) BorderStroke(1.dp, clayBorderColor(colors)) else null,
                colors = ButtonDefaults.filledTonalButtonColors(
                    containerColor = if (isClay) clay.fill else FavoriteArtworkColor,
                    contentColor = if (isClay) colors.accent else PlayerAccent
                )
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
    motionUi: MotionUiConfig,
    reduced: Boolean,
    position: State<Long>,
    livePositionMs: () -> Long,
    seek: (Long) -> Unit,
    bigPicture: Boolean = false,
    textModifier: Modifier = Modifier
) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val appColors = OpenfyTheme.colors
    val animateWords = motionUi.active && !reduced
    val modifier = if (bigPicture) {
        textModifier
    } else {
        val scaleState = animateFloatAsState(
            targetValue = if (active || !motionUi.active) 1f else 0.95f,
            animationSpec = if (motionUi.active) motionUi.specs.defaultSpatial() else snap(),
            label = "lyricVerseScale"
        )
        Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .semantics { selected = active }
            .graphicsLayer {
                val s = scaleState.value
                scaleX = s
                scaleY = s
                transformOrigin = TransformOrigin(0f, 0.5f)
            }
            .clickable { seek((line.time * 1000).toLong()) }
    }
    val style = if (bigPicture) {
        LocalTextStyle.current.copy(fontSize = 21.sp, lineHeight = 26.sp, fontWeight = FontWeight.Bold)
    } else {
        LocalTextStyle.current.copy(fontSize = 26.sp, lineHeight = 34.sp, fontWeight = FontWeight.Bold)
    }
    if (active && line.words.isNotEmpty()) {
        val baseAt = position.value
        var liveAt by remember(line) { mutableLongStateOf(baseAt) }
        LaunchedEffect(line, baseAt, playing, animateWords) {
            if (!playing || !animateWords || abs(liveAt - baseAt) > 500L) {
                liveAt = baseAt
            }
        }
        val lifecycle = LocalLifecycleOwner.current.lifecycle
        LaunchedEffect(line, playing, animateWords, lifecycle) {
            if (!playing || !animateWords) return@LaunchedEffect
            lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
                while (isActive) {
                    liveAt = livePositionMs()
                    delay(33L)
                }
            }
        }
        val at = if (playing && animateWords) liveAt else baseAt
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
        val wordGroups = remember(line) {
            var group = 0
            IntArray(line.words.size) { index ->
                val current = group
                if (line.words[index].text.lastOrNull()?.isWhitespace() == true) group++
                current
            }
        }
        val groupRanges = remember(line, nextLineTime, wordGroups) {
            val count = (wordGroups.maxOrNull() ?: -1) + 1
            Array(count) { g ->
                val firstIndex = wordGroups.indexOfFirst { it == g }
                val lastIndex = wordGroups.indexOfLast { it == g }
                val start = line.words[firstIndex].time
                val lastWord = line.words[lastIndex]
                val nextStart = line.words.getOrNull(lastIndex + 1)?.time
                val end = lastWord.end?.let { if (nextStart != null) minOf(it, nextStart) else it }
                    ?: nextStart ?: line.end ?: nextLineTime ?: (start + 1.0)
                start to end
            }
        }
        var layoutSnapshot by remember(line) { mutableStateOf<TextLayoutResult?>(null) }
        val activeWordText = if (isClay) appColors.text else PlayerText
        val inactiveWordColor = when {
            bigPicture -> BigPictureInactiveWordColor
            isClay -> clayFaintTextColor(appColors)
            else -> InactiveLyricsColor
        }
        val showGlow = !reduced && !isClay
        val activeWordGroup = if (wordState != null && wordState.first in wordGroups.indices) {
            wordGroups[wordState.first]
        } else -1
        val activeShift = if (bigPicture && animateWords && activeWordGroup in groupRanges.indices) {
            val (gStart, gEnd) = groupRanges[activeWordGroup]
            val gp = if (gEnd <= gStart) 1f else ((at / 1000.0 - gStart) / (gEnd - gStart)).toFloat().coerceIn(0f, 1f)
            val envelope = minOf(gp / 0.22f, (1f - gp) / 0.22f, 1f).coerceIn(0f, 1f)
            if (envelope > 0.01f) BaselineShift(0.055f * envelope) else null
        } else null
        val text = remember(line, wordState, animateWords, layoutSnapshot, bigPicture, showGlow, activeWordGroup, activeShift, activeWordText, inactiveWordColor) {
            buildAnnotatedString {
                val currentIndex = wordState?.first ?: -1
                val progress = wordState?.second ?: 0f
                val sungShadow = if (showGlow) {
                    Shadow(Color.White.copy(alpha = if (bigPicture) 0.30f else 0.24f), Offset.Zero, blurRadius = if (bigPicture) 16f else 13f)
                } else null
                val activeSungShadow = if (showGlow) {
                    Shadow(Color.White.copy(alpha = if (bigPicture) 0.72f else 0.64f), Offset.Zero, blurRadius = if (bigPicture) 22f else 18f)
                } else null
                line.words.forEachIndexed { index, word ->
                    val inActiveGroup = activeWordGroup >= 0 && wordGroups[index] == activeWordGroup
                    val wordShift = if (bigPicture && animateWords && inActiveGroup) activeShift else null
                    val wordSungShadow = if (inActiveGroup) activeSungShadow else sungShadow
                    when {
                        index < currentIndex -> withStyle(
                            SpanStyle(color = activeWordText, shadow = wordSungShadow, baselineShift = wordShift)
                        ) { append(word.text) }
                        index > currentIndex -> withStyle(
                            SpanStyle(color = inactiveWordColor, baselineShift = wordShift)
                        ) { append(word.text) }
                        !animateWords || progress >= 0.999f -> withStyle(
                            SpanStyle(color = activeWordText, shadow = activeSungShadow ?: sungShadow, baselineShift = wordShift)
                        ) { append(word.text) }
                        progress <= 0.001f -> withStyle(
                            SpanStyle(color = inactiveWordColor, baselineShift = wordShift)
                        ) { append(word.text) }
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
                                    val center = -0.12f + progress * 1.24f
                                    val litStop = (center - 0.12f).coerceIn(0f, 1f)
                                    val crestStop = (center - 0.02f).coerceIn(0f, 1f)
                                    val midStop = (center + 0.06f).coerceIn(0f, 1f)
                                    val dimStop = (center + 0.12f).coerceIn(0f, 1f)
                                    Brush.horizontalGradient(
                                        colorStops = arrayOf(
                                            litStop to activeWordText,
                                            crestStop to Color.White.copy(alpha = if (bigPicture) 0.96f else 0.92f),
                                            midStop to Color.White.copy(alpha = if (bigPicture) 0.58f else 0.44f),
                                            dimStop to inactiveWordColor
                                        ),
                                        startX = x0,
                                        endX = x1
                                    )
                                } else null
                            } else null
                            val singingShadow = if (showGlow) {
                                val intensity = 0.45f + 0.55f * progress.coerceIn(0f, 1f)
                                Shadow(
                                    Color.White.copy(alpha = (if (bigPicture) 0.80f else 0.72f) * intensity),
                                    Offset.Zero,
                                    blurRadius = if (bigPicture) 24f else 20f
                                )
                            } else null
                            val styleSpan = if (sweepBrush != null) {
                                SpanStyle(brush = sweepBrush, shadow = singingShadow, baselineShift = wordShift)
                            } else {
                                SpanStyle(
                                    color = androidx.compose.ui.graphics.lerp(inactiveWordColor, activeWordText, progress),
                                    shadow = singingShadow,
                                    baselineShift = wordShift
                                )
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
        val displayText = if (bigPicture) line.text.ifBlank { "···" } else line.text
        val color = when {
            bigPicture -> PlayerText
            isClay && active -> appColors.text
            isClay -> clayFaintTextColor(appColors)
            active -> PlayerText
            else -> InactiveLyricsColor
        }
        val lineStyle = if (!reduced && !isClay && active && line.text.isNotBlank()) {
            style.copy(
                shadow = Shadow(
                    Color.White.copy(alpha = if (bigPicture) 0.28f else 0.22f),
                    Offset.Zero,
                    blurRadius = if (bigPicture) 14f else 12f
                )
            )
        } else style
        Text(displayText, modifier, color = color, style = lineStyle)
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
    val motionUi = LocalMotionUiConfig.current
    val placementSpec = if (motionUi.active) motionUi.specs.defaultSpatial<androidx.compose.ui.unit.IntOffset>() else null
    LazyColumn(modifier.fillMaxWidth().playerListEdges(),
        contentPadding = PaddingValues(top = playerListFade - 12.dp, bottom = playerListFade)) {
        if (current != null) {
            item("now-heading") { QueueHeading("Ahora suena") }
            item(current.key, contentType = "track") {
                QueueRow(vm, current, song, displayed, active = true, playing = state.playing,
                    modifier = Modifier.animateItem(placementSpec = placementSpec))
            }
        }
        item("next-heading") { QueueHeading("A continuación") }
        items(upcoming, key = { it.key }, contentType = { "track" }) { row ->
            QueueRow(vm, row, songs[row.id], displayed, active = false, playing = false,
                modifier = Modifier.animateItem(placementSpec = placementSpec))
        }
    }
}

@Composable
private fun QueueHeading(text: String) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    Text(text, Modifier.padding(top = 12.dp, bottom = 4.dp),
        color = if (isClay) OpenfyTheme.colors.textMuted else PlayerSecondaryText, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold)
}

@Composable
private fun QueueRow(
    vm: OpenfyViewModel,
    row: QueueOccurrence,
    song: Song?,
    displayed: List<QueueOccurrence>,
    active: Boolean,
    playing: Boolean = false,
    modifier: Modifier = Modifier
) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val colors = OpenfyTheme.colors
    var menu by remember { mutableStateOf(false) }
    val motionUi = LocalMotionUiConfig.current
    val at = displayed.indexOf(row)
    val previous = displayed.getOrNull(at - 1)
    val next = displayed.getOrNull(at + 1)
    val status = if (active) Modifier.semantics { stateDescription = "Sonando" } else Modifier
    val rowShape = RoundedCornerShape(Radii.row)
    // Queue song rows stay flat (no per-row shadows or clay relief) with the 3 dp active accent bar.
    val flatActiveMod = if (isClay) {
        Modifier
            .clip(rowShape)
            .background(if (active) colors.accent.copy(alpha = 0.14f) else Color.Transparent)
            .activeTrackAccentBar(colors.accent, active)
            .openfyFocusRing(rowShape, offset = (-2).dp)
            .padding(start = 8.dp)
    } else Modifier
    val accentColor = playerAccent()
    Row(
        modifier.fillMaxWidth().height(56.dp).motionPressScale(MotionPressTier.Row).then(status)
            .then(flatActiveMod).clickable { vm.jump(row.index) },
        verticalAlignment = Alignment.CenterVertically
    ) {
        Cover(song?.artwork, Modifier.size(36.dp).clip(RoundedCornerShape(Radii.tile)), 36.dp, background = if (isClay) colors.raised else PlayerSurface)
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (active) {
                    if (motionUi.active) MotionEqualizer(playing, accentColor, Modifier.padding(end = 6.dp).size(10.dp))
                    else Box(Modifier.padding(end = 6.dp).size(6.dp).background(accentColor, CircleShape))
                }
                Text(song?.title ?: "Canción", color = if (isClay && active) colors.accent else if (isClay) colors.text else PlayerText, fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text(song?.artist.orEmpty(), color = if (isClay) colors.textMuted else PlayerSecondaryText, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Box {
            ActionIcon(Icons.Default.MoreVert, "Opciones de la pista", tint = if (isClay) colors.text else PlayerText) { menu = true }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, containerColor = if (isClay) colors.glassSolid else MenuDefaults.containerColor) {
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
internal fun Modifier.playerSwipe(
    down: Boolean,
    onSwipe: () -> Unit,
    offset: Animatable<Float, AnimationVector1D>? = null
): Modifier {
    val latestSwipe by rememberUpdatedState(onSwipe)
    val reduced = LocalReducedMotion.current
    val motionUi = LocalMotionUiConfig.current
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val localOffset = if (offset == null) remember { Animatable(0f) } else null
    val activeOffset = offset ?: localOffset!!
    val base = if (localOffset != null) {
        this.graphicsLayer { translationY = localOffset.value }
    } else this
    return base.pointerInput(down, reduced, motionUi.active) {
        var distance = 0f
        var crossed = false
        val thresholdPx = 60.dp.toPx()
        val maxPullUpPx = 96.dp.toPx()
        val maxResistPx = 14.dp.toPx()
        fun snapBack() {
            crossed = false
            scope.launch {
                activeOffset.animateTo(0f, if (reduced) snap() else spring(stiffness = Spring.StiffnessMediumLow))
            }
        }
        detectVerticalDragGestures(
            onDragStart = { distance = 0f; crossed = false },
            onVerticalDrag = { change, amount ->
                change.consume()
                distance += amount
                val signed = if (down) distance else -distance
                if (signed >= thresholdPx && !crossed) {
                    crossed = true
                    MotionHaptics.threshold(view, motionUi)
                } else if (signed < thresholdPx) {
                    crossed = false
                }
                val visual = if (down) {
                    if (distance >= 0f) distance else (distance * 0.15f).coerceAtLeast(-maxResistPx)
                } else {
                    if (distance <= 0f) distance.coerceAtLeast(-maxPullUpPx) else (distance * 0.15f).coerceAtMost(maxResistPx)
                }
                scope.launch { activeOffset.snapTo(visual) }
            },
            onDragEnd = {
                val signed = if (down) distance else -distance
                if (signed >= thresholdPx) latestSwipe()
                snapBack()
            },
            onDragCancel = { snapBack() }
        )
    }
}

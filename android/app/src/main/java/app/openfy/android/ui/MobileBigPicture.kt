package app.openfy.android.ui

import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.view.WindowManager
import androidx.activity.compose.LocalActivity
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.Transition
import androidx.compose.animation.core.animateDp
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.updateTransition
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.basicMarquee
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.FullscreenExit
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconToggleButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.emptyPreferences
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.compose.currentStateAsState
import app.openfy.android.data.Song
import app.openfy.android.lyrics.BigPictureStyle
import app.openfy.android.lyrics.LyricsLine
import app.openfy.android.lyrics.bigPictureStyle
import app.openfy.android.playback.MixSceneStore
import app.openfy.android.preferences
import kotlinx.coroutines.delay

internal data class MobilePictureMode(
    val available: Boolean,
    val active: Boolean,
    val enter: () -> Unit,
    val leave: () -> Unit
)

@Composable
internal fun rememberMobilePicture(): MobilePictureMode {
    val activity = LocalActivity.current
    val configuration = LocalConfiguration.current
    val available = activity != null && !activity.isInMultiWindowMode && configuration.smallestScreenWidthDp in 1..599
    val landscape = configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
    var previousOrientation by rememberSaveable { mutableStateOf<Int?>(null) }
    var dismissed by rememberSaveable { mutableStateOf(false) }
    val active = available && (previousOrientation != null || landscape && !dismissed)

    fun restoreOrientation() {
        previousOrientation?.let { activity?.requestedOrientation = it }
        previousOrientation = null
    }
    LaunchedEffect(landscape) { if (!landscape) dismissed = false }
    LaunchedEffect(available) { if (!available) restoreOrientation() }
    DisposableEffect(activity) {
        onDispose { if (activity?.isChangingConfigurations == false) restoreOrientation() }
    }
    return MobilePictureMode(
        available, active,
        enter = {
            if (available && previousOrientation == null) {
                previousOrientation = activity.requestedOrientation
                activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            }
        },
        leave = {
            dismissed = landscape
            restoreOrientation()
        }
    )
}

@Composable
internal fun MobilePictureWindow(playing: Boolean) {
    val window = LocalActivity.current?.window ?: return
    val resumed = LocalLifecycleOwner.current.lifecycle.currentStateAsState().value == Lifecycle.State.RESUMED
    DisposableEffect(window) {
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        val previousBehavior = controller.systemBarsBehavior
        val bars = WindowInsetsCompat.Type.systemBars()
        controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        controller.hide(bars)
        onDispose {
            controller.show(bars)
            controller.systemBarsBehavior = previousBehavior
        }
    }
    DisposableEffect(window, playing, resumed) {
        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        val alreadySet = window.attributes.flags and flag != 0
        if (playing && resumed) window.addFlags(flag)
        onDispose { if (!alreadySet) window.clearFlags(flag) }
    }
}

private const val IdleMillis = 4_000L
private const val PreviewMillis = 10_000L
private const val TransitionMillis = 1_200
private const val CompactMillis = 320

private data class Occurrence(val index: Int, val id: String)
private data class Preview(val occurrence: Occurrence, val song: Song)
private data class PictureReveal(val song: Song, val from: Rect, val to: Rect)

@Composable
internal fun MobileBigPicture(
    vm: OpenfyViewModel,
    song: Song,
    state: PlayerState,
    library: LibraryState,
    effects: Boolean,
    motion: Boolean,
    overlayOpen: Boolean,
    exit: () -> Unit,
    actions: () -> Unit,
    queue: () -> Unit,
    onOpenArtist: () -> Unit = exit,
    showVideoSwitch: Boolean = false,
    onSelectVideoMode: (Boolean) -> Unit = {},
) {
    val reduced = LocalReducedMotion.current
    val animate = effects && !reduced
    val resumed = LocalLifecycleOwner.current.lifecycle.currentStateAsState().value == Lifecycle.State.RESUMED
    var idle by remember { mutableStateOf(false) }
    var pressed by remember { mutableStateOf(false) }
    var lastKey by remember { mutableIntStateOf(0) }
    var editingScenes by remember { mutableStateOf(false) }
    LaunchedEffect(resumed, overlayOpen, pressed, lastKey, editingScenes) {
        idle = false
        if (resumed && !overlayOpen && !pressed && !editingScenes) {
            delay(IdleMillis)
            idle = true
        }
    }
    val scale by animateFloatAsState(if (idle) 1.08f else 1f,
        if (animate) tween(CompactMillis) else snap(), label = "Big Picture artwork")

    val positionState = vm.position.collectAsStateWithLifecycle()
    val mixScene by MixSceneStore.scene.collectAsStateWithLifecycle()
    val mixesTransitions by MixSceneStore.mixesTransitions.collectAsStateWithLifecycle()
    val inPreviewWindow by remember(state.duration) {
        derivedStateOf {
            state.duration > 0 && (state.duration - positionState.value) in 0..PreviewMillis
        }
    }
    val occurrence = Occurrence(state.index, song.id)
    val nextSong = remember(state.nextIndex, state.queue, library.songs) {
        val id = state.nextIndex?.let(state.queue::getOrNull)
        library.songs.firstOrNull { it.id == id }
    }
    val next = if (!mixesTransitions && inPreviewWindow && nextSong != null && !state.failed)
        Preview(Occurrence(state.nextIndex!!, nextSong.id), nextSong) else null
    var displayed by remember { mutableStateOf(song) }
    var displayedOccurrence by remember { mutableStateOf(occurrence) }
    var announced by remember { mutableStateOf<Preview?>(null) }
    var previewCover by remember { mutableStateOf<Rect?>(null) }
    var artwork by remember { mutableStateOf<Rect?>(null) }
    var reveal by remember { mutableStateOf<PictureReveal?>(null) }
    val progress = remember { Animatable(0f) }
    SideEffect {
        if (displayedOccurrence == occurrence) {
            displayed = song
            announced = next
        }
    }
    LaunchedEffect(occurrence, state.playing, state.buffering, state.failed, animate, resumed) {
        if (displayedOccurrence == occurrence) return@LaunchedEffect
        val match = announced?.takeIf { it.occurrence == occurrence }
        if (match != null && animate && resumed && state.buffering && !state.failed) return@LaunchedEffect
        val from = previewCover
        val to = artwork
        if (match != null && animate && resumed && state.playing && !state.failed && from != null && to != null) {
            progress.snapTo(0f)
            reveal = PictureReveal(match.song, from, to)
            progress.animateTo(1f, tween(TransitionMillis))
        }
        displayed = song
        displayedOccurrence = occurrence
        announced = null
        reveal = null
    }
    val card = if (mixesTransitions) null else if (displayedOccurrence == occurrence) next else announced

    val row by vm.lyrics.collectAsStateWithLifecycle()
    var lines by remember { mutableStateOf<List<LyricsLine>?>(null) }
    var lyricsSong by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(row, displayedOccurrence) {
        val lyrics = row?.takeIf { it.id == displayedOccurrence.id } ?: return@LaunchedEffect
        lines = if (lyrics.status == "synced") decodePlayerLyrics(lyrics.lines) else emptyList()
        lyricsSong = lyrics.id
    }

    val strings = LocalStrings.current
    val preferences by vm.app.preferences.data.collectAsStateWithLifecycle(initialValue = emptyPreferences())
    val isScenes = bigPictureStyle(preferences[BigPictureStylePref]) == BigPictureStyle.Scenes
    var studioFailed by remember(isScenes) { mutableStateOf(false) }
    val studio = isScenes && !studioFailed
    val toggleStyle: () -> Unit = {
        editingScenes = false
        val nextStyle = if (isScenes) BigPictureStyle.Classic else BigPictureStyle.Scenes
        vm.run { vm.app.preferences.edit { it[BigPictureStylePref] = nextStyle.value } }
    }

    var rootOrigin by remember { mutableStateOf(Offset.Zero) }
    var rootSize by remember { mutableStateOf(IntSize.Zero) }
    val fadeSpec = if (reduced) snap<Float>() else tween<Float>(CompactMillis)
    val slideSpec = if (reduced) snap<IntOffset>() else tween<IntOffset>(CompactMillis)
    val expandSpec = if (reduced) snap<IntSize>() else tween<IntSize>(CompactMillis)
    var lastCard by remember { mutableStateOf(card) }
    if (card != null) lastCard = card

    val synced = lines
    val lyricsLoaded = synced != null && lyricsSong == displayedOccurrence.id
    val scenesLines = if (isScenes && lyricsLoaded && !synced.isNullOrEmpty()) synced else null
    val scenesController = if (isScenes && !studio) {
        rememberBigPictureScenesController(
            vm = vm,
            trackId = displayedOccurrence.id,
            artwork = reveal?.song?.artwork ?: displayed.artwork,
            lines = scenesLines,
            playing = state.playing,
            effects = effects
        )
    } else null

    val mixLayout by vm.mixLayout.collectAsStateWithLifecycle()
    val mixController = rememberMixCrossSceneController(
        scene = mixScene,
        currentSongId = song.id,
        portrait = false,
        effects = effects,
        reduced = reduced,
        blocked = isScenes || reveal != null,
        arrangement = mixLayout
    )

    Box(Modifier.fillMaxSize().background(AmbientVeil)
        .onGloballyPositioned {
            rootOrigin = it.positionInRoot()
            rootSize = it.size
            mixController.updateRoot(it)
        }
        .semantics { testTag = "mobile-big-picture" }
        .onPreviewKeyEvent { lastKey++; false }
        .pointerInput(Unit) {
            awaitEachGesture {
                awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                pressed = true
                idle = false
                do { val event = awaitPointerEvent(PointerEventPass.Initial) } while (event.changes.any { it.pressed })
                pressed = false
            }
        }) {
        if (studio) {
            SceneStudio(vm, displayed, Modifier.matchParentSize(), effects, preferences[MotionUi] != false,
                lines = scenesLines, idle = idle, editing = editingScenes,
                onMenu = { editingScenes = it },
                onFailure = { editingScenes = false; studioFailed = true })
        } else if (scenesController != null) {
            BigPictureScenesBackground(
                artwork = reveal?.song?.artwork ?: displayed.artwork,
                controller = scenesController,
                effects = effects,
                modifier = Modifier.matchParentSize()
            )
        } else {
            AmbientBackground(reveal?.song?.artwork ?: displayed.artwork, state.playing,
                Modifier.matchParentSize(), enabled = effects)
        }
        MixCrossSceneBackdrop(mixController, Modifier.matchParentSize())
        val safe = WindowInsets.displayCutout.union(WindowInsets.mandatorySystemGestures)
        if (!editingScenes) Column(Modifier.fillMaxSize().windowInsetsPadding(safe).padding(horizontal = 20.dp, vertical = 4.dp)) {
            Box(Modifier.fillMaxWidth().height(54.dp), contentAlignment = Alignment.Center) {
                androidx.compose.animation.AnimatedVisibility(
                    visible = !idle,
                    enter = fadeIn(fadeSpec) + slideInVertically(slideSpec) { -it / 2 },
                    exit = fadeOut(fadeSpec) + slideOutVertically(slideSpec) { -it / 2 }
                ) {
                    Box(Modifier.fillMaxWidth()) {
                        ActionIcon(
                            Icons.Default.FullscreenExit,
                            uiText("player.exitBigPicture"),
                            tint = PlayerText,
                            modifier = Modifier.align(Alignment.CenterStart),
                            action = exit,
                        )
                        if (showVideoSwitch) {
                            PlaybackModeSwitch(
                                videoMode = false,
                                onSelectVideoMode = onSelectVideoMode,
                                modifier = if (studio) Modifier.align(Alignment.CenterStart).padding(start = 48.dp) else Modifier.align(Alignment.Center),
                            )
                        }
                        Row(
                            modifier = Modifier.align(Alignment.CenterEnd),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            if (studio) {
                                ActionIcon(Icons.Rounded.Tune, strings.t("player.chooseScene"), tint = PlayerText,
                                    action = { editingScenes = true })
                            }
                            val toggleLabel = strings.t("player.toggleBigPictureStyle")
                            val stateLabel = strings.t(
                                if (isScenes) "settings.playbackAndAppearance.bigPictureStyleScenes"
                                else "settings.playbackAndAppearance.bigPictureStyleClassic"
                            )
                            IconToggleButton(
                                checked = isScenes,
                                onCheckedChange = { toggleStyle() },
                                modifier = Modifier
                                    .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                                    .semantics {
                                        testTag = "big-picture-style-toggle"
                                        contentDescription = toggleLabel
                                        stateDescription = stateLabel
                                    }
                            ) {
                                Box(
                                    Modifier
                                        .size(38.dp)
                                        .clip(CircleShape)
                                        .then(
                                            if (isScenes) {
                                                Modifier
                                                    .background(PlayerAccent.copy(alpha = 0.18f))
                                                    .border(1.dp, PlayerAccent, CircleShape)
                                            } else {
                                                Modifier
                                            }
                                        ),
                                    contentAlignment = Alignment.Center
                                ) {
                                    Icon(
                                        Icons.Default.AutoAwesome,
                                        contentDescription = null,
                                        tint = if (isScenes) PlayerAccent else PlayerText
                                    )
                                }
                            }
                            ActionIcon(Icons.AutoMirrored.Filled.QueueMusic, uiText("player.queue"), tint = PlayerText, action = queue)
                            ActionIcon(Icons.Default.MoreVert, uiText("player.songOptions"), tint = PlayerText, action = actions)
                        }
                    }
                }
            }
            val scenesWithLyrics = isScenes && (scenesLines != null || !lyricsLoaded)
            if (studio && scenesWithLyrics) {
                Spacer(Modifier.weight(1f).fillMaxWidth())
            } else if (scenesWithLyrics && scenesController != null) {
                Column(Modifier.weight(1f).fillMaxWidth()) {
                    Box(Modifier.weight(1f).fillMaxWidth()) {
                        if (scenesLines != null) {
                            BigPictureScenesStack(
                                controller = scenesController,
                                stageHeightPx = rootSize.height.toFloat(),
                                rootOrigin = rootOrigin,
                                rootWidthPx = rootSize.width.toFloat(),
                                rootHeightPx = rootSize.height.toFloat(),
                                modifier = Modifier.fillMaxSize()
                            )
                        }
                    }
                    ScenesCompactSongBlock(
                        vm = vm,
                        song = displayed,
                        duration = state.duration,
                        idle = idle,
                        reduced = reduced,
                        fadeSpec = fadeSpec,
                        slideSpec = slideSpec,
                        expandSpec = expandSpec,
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(bottom = if (idle) 0.dp else 2.dp)
                    )
                }
            } else {
                val split = !isScenes && (synced == null || synced.isNotEmpty())
                Row(
                    Modifier
                        .weight(1f)
                        .fillMaxWidth()
                        .onGloballyPositioned { mixController.updateStage(it) }
                        .then(
                            if (isScenes) {
                                Modifier.drawBehind {
                                    // Keep centered cover metadata legible over bright contour/aurora highlights.
                                    drawRect(
                                        Brush.radialGradient(
                                            0.0f to Color(0xFF050508).copy(alpha = 0.68f),
                                            0.55f to Color(0xFF050508).copy(alpha = 0.42f),
                                            1.0f to Color.Transparent,
                                            center = Offset(size.width * 0.5f, size.height * 0.62f),
                                            radius = maxOf(size.width, size.height) * 0.55f
                                        )
                                    )
                                }
                            } else Modifier
                        ),
                    horizontalArrangement = Arrangement.spacedBy(20.dp, Alignment.CenterHorizontally)
                ) {
                    Column(Modifier.weight(1f, fill = split).widthIn(max = 290.dp).fillMaxHeight(),
                        horizontalAlignment = Alignment.CenterHorizontally) {
                        PlayerArtwork(displayed, state.playing, animate && motion, dismiss = null,
                            Modifier.weight(1f).fillMaxWidth().graphicsLayer {
                                scaleX = scale
                                scaleY = scale
                                transformOrigin = TransformOrigin(.5f, 1f)
                                alpha = if (reveal == null) mixController.coverAlpha else 0f
                            }.hiddenForMix(mixController.coverHidden), Alignment.Center, reduced,
                            onArtworkPositioned = { artwork = it },
                            onArtworkCoordinates = { mixController.updateSlot(it) })
                        Spacer(Modifier.height(16.dp))
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .graphicsLayer { alpha = mixController.infoAlpha }
                                .hiddenForMix(mixController.infoHidden)
                        ) {
                            PlayerMetadata(vm, displayed, reduced, compact = true, onNavigateToArtist = onOpenArtist)
                        }
                        AnimatedVisibility(
                            visible = idle,
                            enter = fadeIn(fadeSpec) + slideInVertically(slideSpec) { it / 2 } + expandVertically(expandSpec),
                            exit = fadeOut(fadeSpec) + slideOutVertically(slideSpec) { it / 2 } + shrinkVertically(expandSpec)
                        ) {
                            PictureProgress(
                                vm = vm,
                                duration = state.duration,
                                modifier = Modifier.graphicsLayer { alpha = mixController.infoAlpha }
                            )
                        }
                    }
                    if (split) Box(
                        Modifier
                            .weight(1.2f)
                            .fillMaxHeight()
                            .padding(bottom = if (card != null && !idle) 76.dp else 0.dp)
                            .graphicsLayer { alpha = mixController.lyricsAlpha }
                            .hiddenForMix(mixController.lyricsHidden)
                    ) {
                        if (synced != null && lyricsSong == displayedOccurrence.id) key(displayedOccurrence) {
                            TimedLyrics(vm, synced, reduced = !animate, bigPicture = true, playing = state.playing)
                        }
                    }
                }
            }
            val dockHeight by animateDpAsState(
                if (!idle) (if (OpenfyTheme.style == OpenfyThemeStyle.Clay) 114.dp else 91.dp)
                else if (scenesWithLyrics) 12.dp
                else if (card == null) 24.dp
                else 58.dp,
                if (animate) tween(CompactMillis) else snap(),
                label = "Big Picture controls"
            )
            Box(Modifier.fillMaxWidth().height(dockHeight).clipToBounds(), contentAlignment = Alignment.Center) {
                androidx.compose.animation.AnimatedVisibility(
                    visible = !idle,
                    enter = fadeIn(fadeSpec) + slideInVertically(slideSpec) { it / 2 },
                    exit = fadeOut(fadeSpec) + slideOutVertically(slideSpec) { it / 2 }
                ) {
                    Box(Modifier.widthIn(max = 500.dp)) {
                        PlayerTransport(vm, song, state, compact = true)
                    }
                }
            }
        }
        MixCrossScene(
            controller = mixController,
            modifier = Modifier.matchParentSize(),
            coverBackground = if (effects && motion && !reduced) OpenfyTheme.colors.surface else PlayerSurface
        )
        val bottom by animateDpAsState(if (idle) 8.dp else 95.dp,
            if (animate) tween(CompactMillis) else snap(), label = "Big Picture next card")
        AnimatedVisibility(
            visible = !editingScenes && !mixesTransitions && card != null && reveal == null,
            modifier = Modifier.align(Alignment.BottomEnd).windowInsetsPadding(safe).padding(end = 20.dp, bottom = bottom),
            enter = fadeIn(fadeSpec) + slideInVertically(slideSpec) { it / 2 },
            exit = if (reveal != null) fadeOut(snap()) else fadeOut(fadeSpec) + slideOutVertically(slideSpec) { it / 2 }
        ) {
            lastCard?.let { shown ->
                PictureNextCard(vm, shown.song, state.duration, state.playing, state.buffering, idle, animate) { previewCover = it }
            }
        }
        reveal?.let { transition ->
            val density = LocalDensity.current
            val toWidthDp = with(density) { transition.to.width.toDp() }
            val toHeightDp = with(density) { transition.to.height.toDp() }
            Cover(
                transition.song.artwork,
                Modifier
                    .size(toWidthDp, toHeightDp)
                    .graphicsLayer {
                        val t = progress.value
                        val left = transition.from.left + (transition.to.left - transition.from.left) * t
                        val top = transition.from.top + (transition.to.top - transition.from.top) * t
                        val width = transition.from.width + (transition.to.width - transition.from.width) * t
                        val height = transition.from.height + (transition.to.height - transition.from.height) * t
                        transformOrigin = TransformOrigin(0f, 0f)
                        translationX = left - rootOrigin.x
                        translationY = top - rootOrigin.y
                        scaleX = if (transition.to.width > 0f) width / transition.to.width else 1f
                        scaleY = if (transition.to.height > 0f) height / transition.to.height else 1f
                    }
                    .clip(RoundedCornerShape(Radii.player)),
                sizePx = 1024,
                background = PlayerSurface
            )
        }
    }
}

@Composable
private fun ScenesCompactSongBlock(
    vm: OpenfyViewModel,
    song: Song,
    duration: Long,
    idle: Boolean,
    reduced: Boolean,
    fadeSpec: FiniteAnimationSpec<Float>,
    slideSpec: FiniteAnimationSpec<IntOffset>,
    expandSpec: FiniteAnimationSpec<IntSize>,
    modifier: Modifier = Modifier
) {
    val strings = LocalStrings.current
    // Puerta 2: the block is centred over the dock on every platform (web and Windows align it with the cover slot).
    BoxWithConstraints(modifier, contentAlignment = Alignment.BottomCenter) {
        val available = (maxWidth - ScenesBoxInset).coerceAtLeast(0.dp)
        val blockWidth = minOf(available * 0.48f, 460.dp)
            .coerceAtLeast(minOf(available, 240.dp))
        Column(
            Modifier
                .padding(horizontal = ScenesBoxInset)
                .width(blockWidth)
                .drawBehind {
                    // Soft elliptical backdrop keeping title, artist, heart, and idle mini timeline legible over bright scenes.
                    val padX = 32.dp.toPx()
                    val padY = 18.dp.toPx()
                    val w = size.width + padX * 2f
                    val h = (size.height + padY * 2f).coerceAtLeast(1f)
                    val center = Offset(size.width * 0.5f, size.height * 0.5f)
                    val radiusY = h * 0.5f
                    scale(scaleX = (w / h).coerceAtLeast(1f), scaleY = 1f, pivot = center) {
                        drawCircle(
                            brush = Brush.radialGradient(
                                0.0f to ScenesVoid.copy(alpha = 0.74f),
                                0.68f to ScenesVoid.copy(alpha = 0.50f),
                                1.0f to Color.Transparent,
                                center = center,
                                radius = radiusY
                            ),
                            radius = radiusY,
                            center = center
                        )
                    }
                }
                .semantics { testTag = "scenes-song-info" }
        ) {
            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(
                    Modifier
                        .weight(1f)
                        .padding(end = 4.dp)
                ) {
                    val marquee = if (reduced) Modifier else Modifier.basicMarquee()
                    Text(
                        text = song.title,
                        modifier = Modifier
                            .fillMaxWidth()
                            .then(marquee)
                            .semantics { testTag = "scenes-song-title" },
                        color = PlayerText,
                        fontSize = 17.sp,
                        lineHeight = 21.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = song.artist,
                        modifier = Modifier
                            .fillMaxWidth()
                            .semantics { testTag = "scenes-song-artist" },
                        color = PlayerSecondaryText,
                        fontSize = 13.sp,
                        lineHeight = 16.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                val favLabel = strings.t(if (song.favorite) "player.unfavorite" else "player.favorite")
                IconButton(
                    onClick = { vm.favorite(song) },
                    modifier = Modifier
                        .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                        .motionPressScale(MotionPressTier.Row)
                        .semantics {
                            testTag = "scenes-song-favorite"
                            contentDescription = favLabel
                        }
                ) {
                    MotionFavoriteIcon(
                        favorite = song.favorite,
                        activeTint = PlayerAccent,
                        inactiveTint = PlayerText,
                        modifier = Modifier.size(22.dp)
                    )
                }
            }
            AnimatedVisibility(
                visible = idle,
                enter = fadeIn(fadeSpec) + slideInVertically(slideSpec) { it / 2 } + expandVertically(expandSpec),
                exit = fadeOut(fadeSpec) + slideOutVertically(slideSpec) { it / 2 } + shrinkVertically(expandSpec)
            ) {
                PictureProgress(vm, duration, Modifier.semantics { testTag = "scenes-mini-progress" })
            }
        }
    }
}

@Composable
private fun PictureProgress(
    vm: OpenfyViewModel,
    duration: Long,
    modifier: Modifier = Modifier
) {
    val positionState = vm.position.collectAsStateWithLifecycle()
    Column(modifier.fillMaxWidth().padding(top = 4.dp)) {
        Canvas(Modifier.fillMaxWidth().height(2.dp)) {
            drawRect(Color.White.copy(alpha = .22f))
            val fraction = if (duration > 0) (positionState.value.toFloat() / duration).coerceIn(0f, 1f) else 0f
            val fillWidth = size.width * fraction
            val from = if (layoutDirection == LayoutDirection.Rtl) size.width - fillWidth else 0f
            if (fillWidth > 0f) {
                drawRect(Color.White, topLeft = Offset(from, 0f), size = Size(fillWidth, size.height))
            }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            PictureProgressTime(positionState)
            Text(playerTime(duration), color = PlayerSecondaryText, fontSize = 11.sp)
        }
    }
}

@Composable
private fun PictureProgressTime(positionState: State<Long>) {
    val formatted by remember { derivedStateOf { playerTime(positionState.value) } }
    Text(formatted, color = PlayerSecondaryText, fontSize = 11.sp)
}

@Composable
private fun PictureCountdownText(
    vm: OpenfyViewModel,
    duration: Long,
    playing: Boolean,
    buffering: Boolean,
    modifier: Modifier = Modifier
) {
    val positionState = vm.position.collectAsStateWithLifecycle()
    val countdown by remember(duration, playing, buffering) {
        derivedStateOf {
            val remaining = (duration - positionState.value).takeIf { duration > 0 && it in 0..PreviewMillis }
            when {
                buffering || remaining == null || remaining == 0L -> uiText("android.ui.preparingPlayback")
                !playing -> "${uiText("player.pausedStatus")} · ${(remaining + 999) / 1000} s"
                else -> uiText("android.ui.startsIn", "seconds" to (remaining + 999) / 1000)
            }
        }
    }
    Text(countdown, modifier, color = PlayerSecondaryText, fontSize = 10.sp, lineHeight = 11.sp, maxLines = 1)
}

@Composable
private fun PictureNextCard(
    vm: OpenfyViewModel,
    song: Song,
    duration: Long,
    playing: Boolean,
    buffering: Boolean,
    idle: Boolean,
    animate: Boolean,
    position: (Rect) -> Unit
) {
    val cardShape = RoundedCornerShape(12.dp)
    val transition = updateTransition(idle, label = "Big Picture next card")
    val cardSpec: @Composable Transition.Segment<Boolean>.() -> FiniteAnimationSpec<Dp> = {
        if (animate) tween(CompactMillis) else snap()
    }
    val width by transition.animateDp(transitionSpec = cardSpec, label = "width") { if (it) 220.dp else 194.dp }
    val height by transition.animateDp(transitionSpec = cardSpec, label = "height") { if (it) 72.dp else 68.dp }
    val coverSize by transition.animateDp(transitionSpec = cardSpec, label = "coverSize") { if (it) 48.dp else 42.dp }
    Box(Modifier.width(width).height(height).clip(cardShape).background(AmbientVeil)) {
        AmbientBackground(song.artwork, playing = false, Modifier.matchParentSize(), enabled = false, playerBands = false)
        Row(Modifier.fillMaxSize().padding(8.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Cover(song.artwork, Modifier.size(coverSize).clip(RoundedCornerShape(6.dp))
                .onGloballyPositioned { position(it.boundsInRoot()) }, sizePx = 128, background = PlayerSurface)
            Column(Modifier.weight(1f)) {
                Text(uiText("player.upNext"), color = PlayerSecondaryText, fontSize = 10.sp, lineHeight = 12.sp)
                Text(song.title, Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                    color = PlayerText, fontSize = 13.sp, lineHeight = 15.sp,
                    fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(song.artist, color = PlayerSecondaryText, fontSize = 10.sp, lineHeight = 11.sp,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    PictureCountdownText(vm, duration, playing, buffering, Modifier.weight(1f))
                    if (song.duration > 0) Text(playerTime(song.duration), color = PlayerSecondaryText, fontSize = 10.sp, lineHeight = 11.sp)
                }
            }
        }
    }
}

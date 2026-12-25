@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package app.openfy.android.ui

import app.openfy.android.playback.sanitizeTransitionMode
import app.openfy.android.playback.TransitionMode
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.heading
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.gestures.draggable
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.os.Build
import android.view.OrientationEventListener
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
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
import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.Lyrics
import androidx.compose.material.icons.outlined.SmartDisplay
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
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.asComposeRenderEffect
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.zIndex
import androidx.compose.ui.graphics.lerp as lerpColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.node.CompositionLocalConsumerModifierNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.currentValueOf
import androidx.compose.ui.node.invalidateDraw
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTag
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
import androidx.compose.ui.unit.IntSize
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
import app.openfy.android.playback.MixSceneStore
import app.openfy.android.playback.ShuffleMode
import app.openfy.android.playback.VideoModeStore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.roundToLong
import kotlin.math.sin

// Portrait player modes: the cover is the resting state; lyrics and queue are toggled from the action row.
private const val ModeCover = "Portada"
private const val ModeLyrics = "Letras"
private const val ModeQueue = "Cola"
private val playerListFade = 32.dp
private val upcomingLyricsOpacity = floatArrayOf(1f, .52f, .33f, .21f, .11f, .06f)
private val BigPictureInactiveWordColor = Color.White.copy(alpha = 0.60f)
private const val VideoChipAlpha = 0.12f
private const val PortraitLockReleaseMs = 4_000L
private const val PortraitAngleToleranceDeg = 35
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
    onOpenMixup: () -> Unit = {},
) {
    var mode by rememberSaveable { mutableStateOf(ModeCover) }
    val picture = rememberMobilePicture()
    var pictureQueue by rememberSaveable { mutableStateOf(false) }
    var videoQueueOpen by rememberSaveable { mutableStateOf(false) }
    var portraitLockPrev by rememberSaveable { mutableStateOf<Int?>(null) }
    val activity = LocalActivity.current
    val configuration = LocalConfiguration.current
    val context = LocalContext.current
    val reduced = LocalReducedMotion.current
    val motionUi = LocalMotionUiConfig.current
    val swipeOffset = remember { Animatable(0f) }
    var backProgress by remember { mutableFloatStateOf(0f) }
    var skipDirection by remember { mutableIntStateOf(0) }

    val videoMode by VideoModeStore.videoMode.collectAsStateWithLifecycle()
    val mixScene by MixSceneStore.scene.collectAsStateWithLifecycle()
    val loadedVideo by VideoModeStore.loadedVideo.collectAsStateWithLifecycle()
    val resolvingVideos by VideoModeStore.resolving.collectAsStateWithLifecycle()
    val failedVideoIds by VideoModeStore.failedVideoIds.collectAsStateWithLifecycle()
    val videoAccess by VideoModeStore.access.collectAsStateWithLifecycle()
    val showVideoSwitch = remember(
        song.id,
        song.source,
        song.metadata,
        videoMode,
        loadedVideo,
        resolvingVideos,
        failedVideoIds,
        videoAccess,
    ) {
        videoMode || VideoModeStore.isVideoOptionAvailable(song)
    }

    LaunchedEffect(song.id, videoMode) {
        VideoModeStore.ensureInitialized(context)
        // When not in Video mode, defer counterpart probing so booting the catalog QuickJS VM
        // and querying artist videos never competes with uncached audio resolution on slower devices.
        if (!videoMode) delay(1_500L)
        vm.resolveCurrentVideo(song)
    }

    fun releasePortraitLock() {
        portraitLockPrev?.let { prev ->
            activity?.requestedOrientation = prev
            portraitLockPrev = null
        }
    }

    fun enterVideoFullscreen() {
        releasePortraitLock()
        picture.enter()
    }

    fun exitVideoFullscreen() {
        val wasLandscape = configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        picture.leave()
        // Returning from landscape uses a temporary portrait lock until the sensor returns upright or timeout elapses.
        if (wasLandscape && activity != null && !activity.isInMultiWindowMode) {
            if (portraitLockPrev == null) {
                val current = activity.requestedOrientation
                portraitLockPrev = if (
                    current == ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE ||
                    current == ActivityInfo.SCREEN_ORIENTATION_REVERSE_LANDSCAPE ||
                    current == ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE ||
                    current == ActivityInfo.SCREEN_ORIENTATION_USER_LANDSCAPE
                ) {
                    ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                } else {
                    current
                }
            }
            activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        }
    }

    val portraitLockActive = portraitLockPrev != null
    LaunchedEffect(portraitLockActive) {
        if (!portraitLockActive) return@LaunchedEffect
        delay(PortraitLockReleaseMs)
        releasePortraitLock()
    }
    DisposableEffect(activity, context, portraitLockActive, configuration.orientation) {
        if (!portraitLockActive || configuration.orientation == Configuration.ORIENTATION_LANDSCAPE) {
            return@DisposableEffect onDispose {}
        }
        val listener = object : OrientationEventListener(context) {
            override fun onOrientationChanged(orientation: Int) {
                if (orientation == ORIENTATION_UNKNOWN) return
                val upright = orientation <= PortraitAngleToleranceDeg ||
                    orientation >= 360 - PortraitAngleToleranceDeg
                if (upright) {
                    disable()
                    releasePortraitLock()
                }
            }
        }
        if (listener.canDetectOrientation()) {
            listener.enable()
        }
        onDispose { listener.disable() }
    }

    LaunchedEffect(videoMode) {
        if (!videoMode) {
            videoQueueOpen = false
            releasePortraitLock()
            vm.app.playbackCommands?.setVideoSurfaceVisible(false)
        }
    }
    DisposableEffect(activity) {
        onDispose {
            if (activity?.isChangingConfigurations != true) {
                releasePortraitLock()
                vm.app.playbackCommands?.setVideoSurfaceVisible(false)
            }
        }
    }

    val openArtistFromPlayer: () -> Unit = {
        if (picture.active) picture.leave()
        dismiss()
    }
    fun back() {
        when {
            videoMode && videoQueueOpen -> videoQueueOpen = false
            videoMode && picture.active -> exitVideoFullscreen()
            pictureQueue -> pictureQueue = false
            picture.active -> picture.leave()
            else -> dismiss()
        }
    }
    LaunchedEffect(picture.active) { if (!picture.active) pictureQueue = false }
    PredictiveBackHandler(enabled = !overlayOpen && !picture.active && !(videoMode && videoQueueOpen)) { progress ->
        try {
            progress.collect { event -> backProgress = event.progress }
            backProgress = 0f
            dismiss()
        } catch (_: CancellationException) {
            backProgress = 0f
        }
    }
    BackHandler(enabled = !overlayOpen && videoMode && videoQueueOpen) { videoQueueOpen = false }
    BackHandler(enabled = !overlayOpen && videoMode && picture.active && !videoQueueOpen) { exitVideoFullscreen() }
    BackHandler(enabled = !overlayOpen && !videoMode && picture.active && !pictureQueue) { picture.leave() }
    BackHandler(enabled = !overlayOpen && !videoMode && picture.active && pictureQueue) { pictureQueue = false }
    val sharedBoundsMod = if (sharedTransition != null && motionUi.active && !picture.active) {
        with(sharedTransition.scope) {
            Modifier.sharedBounds(
                rememberSharedContentState("player-container"),
                animatedVisibilityScope = sharedTransition.visibility,
                boundsTransform = { _, _ -> motionUi.specs.defaultSpatial() }
            )
        }
    } else Modifier
    // FullPlayer is a fixed-colour zone: it keeps its cover-derived dark ambient canvas and colours;
    // in Lila Clay ONLY the play/pause button becomes the Clay Pebble.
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
            .blockUnderlyingTouches()
    ) {
        SystemBarAppearance(dark = true, bg = if (videoMode) Color.Black else AmbientVeil, transparentDialogBars = true)
        ExpandedMotionArtworkScope {
            if (videoMode) {
                if (picture.active) {
                    MobilePictureWindow(state.playing)
                }
                val videoDismissMod = if (picture.active) {
                    Modifier.fillMaxSize()
                } else {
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
                }
                Box(videoDismissMod) {
                    MusicVideoStage(
                        vm = vm,
                        song = song,
                        state = state,
                        library = library,
                        immersive = picture.active,
                        canFullscreen = picture.available,
                        queueOpen = videoQueueOpen,
                        onToggleQueue = { videoQueueOpen = !videoQueueOpen },
                        onCloseQueue = { videoQueueOpen = false },
                        onSetVideoMode = vm::setVideoMode,
                        onEnterFullscreen = ::enterVideoFullscreen,
                        onExitFullscreen = ::exitVideoFullscreen,
                        dismiss = dismiss,
                        actions = actions,
                        upcomingIndices = upcomingIndices,
                        queueOccurrenceKeys = queueOccurrenceKeys,
                        swipeOffset = swipeOffset,
                        contextTitle = contextTitle,
                        onNavigateToArtist = openArtistFromPlayer,
                    )
                }
            } else if (picture.active) {
                MobilePictureWindow(state.playing)
                AnimatedContent(
                    targetState = pictureQueue,
                    transitionSpec = {
                        if (reduced) fadeIn(snap()) togetherWith fadeOut(snap())
                        else fadeIn(tween(240)) togetherWith fadeOut(tween(180))
                    },
                    label = "bigPictureQueue"
                ) { showQueue ->
                    if (showQueue) Box(Modifier.fillMaxSize().background(AmbientVeil)) {
                        // The queue keeps the cover's tint, as in the portrait player, instead of a flat panel.
                        AmbientBackground(song.artwork, state.playing, Modifier.matchParentSize(), enabled = effects)
                        Column(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 24.dp)) {
                            PlayerHeader(uiText("player.queue"), ::back, actions)
                            PlayerQueue(vm, song, state, library, upcomingIndices, queueOccurrenceKeys,
                                Modifier.weight(1f).fillMaxWidth(), onOpenMixup)
                        }
                    } else MobileBigPicture(
                        vm, song, state, library, effects, motion, overlayOpen,
                        picture.leave, actions, { pictureQueue = true }, openArtistFromPlayer,
                        showVideoSwitch = showVideoSwitch,
                        onSelectVideoMode = vm::setVideoMode,
                    )
                }
            } else {
                var isWide by remember { mutableStateOf(false) }
                val mixLayout by vm.mixLayout.collectAsStateWithLifecycle()
                val mixController = rememberMixCrossSceneController(
                    scene = mixScene,
                    currentSongId = song.id,
                    portrait = !isWide,
                    effects = effects,
                    reduced = reduced,
                    blocked = videoMode || picture.active || mode != ModeCover,
                    arrangement = mixLayout
                )
                Box(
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
                        .background(AmbientVeil)
                ) {
                    AmbientBackground(
                        song.artwork,
                        state.playing,
                        Modifier.matchParentSize().onGloballyPositioned { mixController.updateRoot(it) },
                        enabled = effects
                    )
                    MixCrossSceneBackdrop(mixController, Modifier.matchParentSize())
                    Column(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 24.dp)) {
                        PlayerHeader(contextTitle, dismiss, actions, swipeOffset = swipeOffset)
                        Spacer(Modifier.height(8.dp))
                        BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
                            val wide = maxWidth > maxHeight * 1.2f
                            SideEffect { isWide = wide }
                            val actionRow: @Composable () -> Unit = {
                                PlayerActionRow(
                                    mode = mode,
                                    onSelectMode = { mode = it },
                                    showVideoSwitch = showVideoSwitch,
                                    onSwitchToVideo = { vm.setVideoMode(true) },
                                    openPicture = picture.enter.takeIf { picture.available },
                                )
                            }
                            val content: @Composable (String, Modifier) -> Unit = { activeMode, modifier ->
                                when (activeMode) {
                                    ModeCover -> PlayerArtwork(
                                        song = song,
                                        playing = state.playing,
                                        motion = effects && motion,
                                        dismiss = dismiss,
                                        modifier = modifier
                                            .graphicsLayer { alpha = mixController.coverAlpha }
                                            .hiddenForMix(mixController.coverHidden),
                                        alignment = Alignment.Center,
                                        reduced = reduced,
                                        onArtworkCoordinates = { mixController.updateSlot(it) },
                                        swipeOffset = swipeOffset,
                                        onNext = { skipDirection = 1; vm.next() },
                                        onPrevious = { skipDirection = -1; vm.previous() },
                                        skipDirection = skipDirection,
                                        sharedTransition = sharedTransition
                                    )
                                    ModeLyrics -> PlayerLyrics(vm, song.id, state.playing, modifier, reduced)
                                    ModeQueue -> PlayerQueue(vm, song, state, library, upcomingIndices, queueOccurrenceKeys, modifier, onOpenMixup)
                                }
                            }
                            if (wide) {
                                Row(
                                    Modifier
                                        .fillMaxSize()
                                        .onGloballyPositioned { mixController.updateStage(it) },
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(24.dp)
                                ) {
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
                                        Box(
                                            Modifier
                                                .fillMaxWidth()
                                                .graphicsLayer { alpha = mixController.infoAlpha }
                                                .hiddenForMix(mixController.infoHidden)
                                        ) {
                                            PlayerMetadata(vm, song, reduced, onNavigateToArtist = openArtistFromPlayer)
                                        }
                                        PlayerTransport(vm, song, state, onPreviousClick = { skipDirection = -1; vm.previous() }, onNextClick = { skipDirection = 1; vm.next() })
                                        actionRow()
                                    }
                                }
                            } else {
                                Column(Modifier.fillMaxSize()) {
                                    AnimatedContent(
                                        targetState = mode,
                                        modifier = Modifier
                                            .weight(1f)
                                            .fillMaxWidth()
                                            .onGloballyPositioned { mixController.updateStage(it) },
                                        transitionSpec = {
                                            if (reduced) fadeIn(snap()) togetherWith fadeOut(snap())
                                            else fadeIn(tween(220)) togetherWith fadeOut(tween(160))
                                        },
                                        label = "playerPortraitMode"
                                    ) { activeMode ->
                                        if (activeMode == ModeCover) {
                                            // The cover is centred in the free space; the title stays anchored above the progress bar.
                                            Column(Modifier.fillMaxSize()) {
                                                content(activeMode, Modifier.weight(1f).fillMaxWidth())
                                                Spacer(Modifier.height(20.dp))
                                                Box(
                                                    Modifier
                                                        .fillMaxWidth()
                                                        .graphicsLayer { alpha = mixController.infoAlpha }
                                                        .hiddenForMix(mixController.infoHidden)
                                                ) {
                                                    PlayerMetadata(vm, song, reduced, onNavigateToArtist = openArtistFromPlayer)
                                                }
                                                Spacer(Modifier.height(8.dp))
                                            }
                                        } else {
                                            Column(Modifier.fillMaxSize()) {
                                                content(activeMode, Modifier.weight(1f).fillMaxWidth())
                                                Spacer(Modifier.height(10.dp))
                                                PlayerMetadata(vm, song, reduced, onNavigateToArtist = openArtistFromPlayer)
                                            }
                                        }
                                    }
                                    PlayerTransport(vm, song, state, onPreviousClick = { skipDirection = -1; vm.previous() }, onNextClick = { skipDirection = 1; vm.next() })
                                    actionRow()
                                }
                            }
                        }
                    }
                    MixCrossScene(
                        controller = mixController,
                        modifier = Modifier.matchParentSize(),
                        coverBackground = if (effects && motion && !reduced) OpenfyTheme.colors.surface else PlayerSurface
                    )
                }
            }
        }
    }
}

@Composable
internal fun PlayerHeader(
    context: String?,
    dismiss: () -> Unit,
    actions: () -> Unit,
    swipeOffset: Animatable<Float, AnimationVector1D>? = null,
    swipeEnabled: Boolean = true,
) {
    val strings = LocalStrings.current
    Row(
        Modifier.fillMaxWidth().then(
            if (swipeEnabled) Modifier.playerSwipe(down = true, onSwipe = dismiss, offset = swipeOffset) else Modifier
        ),
        verticalAlignment = Alignment.CenterVertically
    ) {
        ActionIcon(Icons.Default.KeyboardArrowDown, uiText("player.closeExpanded"), tint = PlayerText, action = dismiss)
        Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}, horizontalAlignment = Alignment.CenterHorizontally) {
            if (context.isNullOrBlank()) {
                Text(strings.t("player.nowPlaying"), color = PlayerText, fontSize = 13.sp, lineHeight = 17.sp,
                    fontWeight = FontWeight.SemiBold, maxLines = 1)
            } else {
                Text(strings.t("player.playingFrom").uppercase(), color = PlayerSecondaryText, fontSize = 10.sp,
                    lineHeight = 13.sp, letterSpacing = 1.sp, fontWeight = FontWeight.Medium, maxLines = 1)
                Text(context, color = PlayerText, fontSize = 13.sp, lineHeight = 17.sp,
                    fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        ActionIcon(Icons.Default.MoreVert, uiText("player.songOptions"), tint = PlayerText, action = actions)
    }
}

/**
 * Quiet row under the transport: the «switch to video» chip on the left and the secondary
 * destinations (lyrics, Big Picture, queue) as plain icons on the right. Lyrics and queue toggle
 * against the cover, so tapping the active one returns to it.
 */
@Composable
private fun PlayerActionRow(
    mode: String,
    onSelectMode: (String) -> Unit,
    showVideoSwitch: Boolean,
    onSwitchToVideo: () -> Unit,
    openPicture: (() -> Unit)?,
) {
    val strings = LocalStrings.current
    Row(Modifier.fillMaxWidth().padding(bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        if (showVideoSwitch) {
            PlayerModeChip(
                icon = Icons.Outlined.SmartDisplay,
                label = strings.t("player.switchToVideo"),
                tag = "player-switch-to-video",
                onClick = onSwitchToVideo,
            )
        }
        Spacer(Modifier.weight(1f))
        val lyricsOpen = mode == ModeLyrics
        PlayerToggleIcon(
            icon = Icons.Outlined.Lyrics,
            label = strings.t(if (lyricsOpen) "player.hideLyrics" else "player.showLyrics"),
            active = lyricsOpen,
        ) { onSelectMode(if (lyricsOpen) ModeCover else ModeLyrics) }
        if (openPicture != null) {
            PlayerToggleIcon(
                icon = Icons.Default.OpenInFull,
                label = strings.t("player.enterBigPicture"),
                active = false,
                iconSize = 20.dp,
                action = openPicture,
            )
        }
        val queueOpen = mode == ModeQueue
        PlayerToggleIcon(
            icon = Icons.AutoMirrored.Filled.QueueMusic,
            label = strings.t(if (queueOpen) "player.closeQueue" else "player.showQueue"),
            active = queueOpen,
        ) { onSelectMode(if (queueOpen) ModeCover else ModeQueue) }
    }
}

/**
 * Quiet tinted chip that switches between song and video playback. Shared by the song action
 * row («Cambiar a vídeo») and the video stage («Cambiar a canción») so both modes read alike.
 */
@Composable
internal fun PlayerModeChip(
    icon: ImageVector,
    label: String,
    tag: String,
    onClick: () -> Unit,
) {
    val motionUi = LocalMotionUiConfig.current
    val view = LocalView.current
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    Box(
        Modifier
            .heightIn(min = 48.dp)
            .then(if (isClay) Modifier.clayFocusRing(CircleShape, focusColor = Color.White, tinted = true, offset = 3.dp) else Modifier.motionPressScale(MotionPressTier.Row))
            .clip(CircleShape)
            .clickable(role = Role.Button, onClickLabel = label) {
                MotionHaptics.tick(view, motionUi)
                onClick()
            }
            .semantics { testTag = tag },
        contentAlignment = Alignment.CenterStart
    ) {
        Row(
            Modifier
                .background(Color.White.copy(alpha = VideoChipAlpha), CircleShape)
                .padding(start = 10.dp, end = 14.dp, top = 7.dp, bottom = 7.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Icon(icon, contentDescription = null, tint = PlayerText, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(6.dp))
            Text(label, color = PlayerText, fontSize = 13.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
internal fun PlayerToggleIcon(
    icon: ImageVector,
    label: String,
    active: Boolean,
    iconSize: androidx.compose.ui.unit.Dp = 22.dp,
    stateLabel: String? = null,
    action: () -> Unit,
) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val reduced = LocalReducedMotion.current
    val motionUi = LocalMotionUiConfig.current
    val view = LocalView.current
    val activeColor = if (isClay) OpenfyTheme.darkColors.accent else PlayerAccent
    val tint by animateColorAsState(if (active) activeColor else PlayerText,
        if (reduced) snap() else tween(200), label = "playerToggleTint")
    val dot by animateFloatAsState(if (active) 1f else 0f,
        if (reduced) snap() else tween(200), label = "playerToggleDot")
    IconButton(
        onClick = { MotionHaptics.tick(view, motionUi); action() },
        modifier = Modifier
            .size(48.dp)
            .then(if (isClay) Modifier.clayFocusRing(CircleShape, focusColor = Color.White, tinted = true, offset = 3.dp) else Modifier.motionPressScale(MotionPressTier.Row))
            .semantics {
                selected = active
                if (stateLabel != null) stateDescription = stateLabel
            }
    ) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Icon(icon, label, Modifier.size(iconSize), tint = tint)
            Box(
                Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 5.dp)
                    .size(4.dp)
                    .graphicsLayer { scaleX = dot; scaleY = dot; alpha = dot }
                    .background(activeColor, CircleShape)
            )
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
    onArtworkCoordinates: ((LayoutCoordinates) -> Unit)? = null,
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
    val shape = RoundedCornerShape(Radii.player)
    val shadow = Color.Black.copy(alpha = 0.5f)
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
        val slotModifier = if (onArtworkPositioned != null || onArtworkCoordinates != null) {
            Modifier.size(side).onGloballyPositioned { coords ->
                onArtworkPositioned?.invoke(coords.boundsInRoot())
                onArtworkCoordinates?.invoke(coords)
            }
        } else {
            Modifier.size(side)
        }
        val artwork = Modifier.size(side)
            .then(gestureMod)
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
        Box(slotModifier) {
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
                if (motion && !reduced) MotionArtwork(targetArtist, targetSong.album, targetSong.artwork, playing, artwork, shape)
                else Cover(targetSong.artwork, artwork.clip(shape), sizePx = 1024, background = PlayerSurface)
            }
        }
    }
}

@Composable
internal fun PlayerMetadata(
    vm: OpenfyViewModel,
    song: Song,
    reduced: Boolean,
    compact: Boolean = false,
    onNavigateToArtist: (() -> Unit)? = null,
) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val library by vm.library.collectAsStateWithLifecycle()
    val artistLinks = remember(song.id, song.artist, song.artistId, song.metadata) {
        song.artistRefs().ifEmpty {
            song.artist.takeIf { it.isNotBlank() }?.let { listOf(ArtistLinkRef(null, it)) }.orEmpty()
        }
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            val marquee = if (reduced) Modifier else Modifier.basicMarquee()
            val titleFont = if (isClay) MaterialTheme.typography.headlineSmall.fontFamily else null
            Text(song.title, Modifier.fillMaxWidth().then(marquee), color = PlayerText, fontSize = if (compact) 18.sp else 22.sp,
                lineHeight = if (compact) 21.sp else 27.sp, fontWeight = FontWeight.Bold, fontFamily = titleFont,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            val artistFontSize = if (compact) 13.sp else 15.sp
            val artistLineHeight = if (compact) 16.sp else 21.sp
            if (artistLinks.size <= 1) {
                val single = artistLinks.firstOrNull()
                val canOpen = single != null && onNavigateToArtist != null && vm.canOpenArtistLink(single, library.songs)
                if (canOpen) {
                    val shape = RoundedCornerShape(6.dp)
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier
                            .clip(shape)
                            .clickable(role = Role.Button) {
                                vm.openArtistLink(single, song.artwork)
                                onNavigateToArtist()
                            }
                            .padding(vertical = 2.dp)
                    ) {
                        Text(
                            single.name,
                            modifier = Modifier.weight(1f, fill = false),
                            color = PlayerSecondaryText,
                            fontSize = artistFontSize,
                            lineHeight = artistLineHeight,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Icon(
                            Icons.AutoMirrored.Filled.KeyboardArrowRight,
                            contentDescription = null,
                            tint = PlayerSecondaryText,
                            modifier = Modifier.size(if (compact) 16.dp else 18.dp)
                        )
                    }
                } else {
                    Text(
                        song.artist,
                        color = PlayerSecondaryText,
                        fontSize = artistFontSize,
                        lineHeight = artistLineHeight,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            } else {
                Row(
                    Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    artistLinks.forEachIndexed { index, ref ->
                        val canOpen = onNavigateToArtist != null && vm.canOpenArtistLink(ref, library.songs)
                        val shape = RoundedCornerShape(6.dp)
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = if (canOpen) {
                                Modifier
                                    .clip(shape)
                                    .clickable(role = Role.Button) {
                                        vm.openArtistLink(ref, song.artwork)
                                        onNavigateToArtist()
                                    }
                                    .padding(vertical = 2.dp)
                            } else {
                                Modifier.padding(vertical = 2.dp)
                            }
                        ) {
                            Text(
                                ref.name,
                                color = PlayerSecondaryText,
                                fontSize = artistFontSize,
                                lineHeight = artistLineHeight,
                                maxLines = 1
                            )
                            if (canOpen) {
                                Icon(
                                    Icons.AutoMirrored.Filled.KeyboardArrowRight,
                                    contentDescription = null,
                                    tint = PlayerSecondaryText,
                                    modifier = Modifier.size(if (compact) 15.dp else 17.dp)
                                )
                            }
                        }
                        if (index < artistLinks.lastIndex) {
                            Text(
                                ", ",
                                color = PlayerSecondaryText,
                                fontSize = artistFontSize,
                                lineHeight = artistLineHeight,
                                maxLines = 1
                            )
                        }
                    }
                }
            }
        }
        val favLabel = if (song.favorite) uiText("player.unfavorite") else uiText("player.favorite")
        IconButton(
            onClick = { vm.favorite(song) },
            modifier = Modifier
                .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                .then(if (isClay) Modifier.clayFocusRing(CircleShape, focusColor = Color.White, tinted = true, offset = 3.dp) else Modifier.motionPressScale(MotionPressTier.Row))
                .semantics { contentDescription = favLabel }
        ) {
            MotionFavoriteIcon(
                favorite = song.favorite,
                activeTint = if (isClay) OpenfyTheme.darkColors.accent else PlayerAccent,
                inactiveTint = PlayerText,
                modifier = Modifier.size(24.dp)
            )
        }
    }
}

/** Lucide shuffle glyph paired with a 4-point Smart Shuffle sparkle (matching desktop Ui.Icons.cs). */
internal val ShuffleSmartIcon: ImageVector by lazy {
    ImageVector.Builder(
        name = "ShuffleSmart",
        defaultWidth = 24.dp,
        defaultHeight = 24.dp,
        viewportWidth = 24f,
        viewportHeight = 24f,
    ).apply {
        val strokeBrush = SolidColor(Color.Black)
        path(
            stroke = strokeBrush,
            strokeLineWidth = 2f,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(18f, 14f)
            lineToRelative(4f, 4f)
            lineToRelative(-4f, 4f)
        }
        path(
            stroke = strokeBrush,
            strokeLineWidth = 2f,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(18f, 2f)
            lineToRelative(4f, 4f)
            lineToRelative(-4f, 4f)
        }
        path(
            stroke = strokeBrush,
            strokeLineWidth = 2f,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(2f, 18f)
            horizontalLineToRelative(1.973f)
            arcToRelative(4f, 4f, 0f, isMoreThanHalf = false, isPositiveArc = false, dx1 = 3.3f, dy1 = -1.7f)
            lineToRelative(5.454f, -8.6f)
            arcToRelative(4f, 4f, 0f, isMoreThanHalf = false, isPositiveArc = true, dx1 = 3.3f, dy1 = -1.7f)
            horizontalLineTo(22f)
        }
        path(
            stroke = strokeBrush,
            strokeLineWidth = 2f,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(2f, 6f)
            horizontalLineToRelative(1.972f)
            arcToRelative(4f, 4f, 0f, isMoreThanHalf = false, isPositiveArc = true, dx1 = 3.6f, dy1 = 2.2f)
        }
        path(
            stroke = strokeBrush,
            strokeLineWidth = 2f,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(22f, 18f)
            horizontalLineToRelative(-6.041f)
            arcToRelative(4f, 4f, 0f, isMoreThanHalf = false, isPositiveArc = true, dx1 = -3.3f, dy1 = -1.8f)
            lineToRelative(-0.359f, -0.45f)
        }
        path(fill = SolidColor(Color.Black)) {
            moveTo(10f, 1.2f)
            lineTo(10.9f, 3.1f)
            lineTo(12.8f, 4f)
            lineTo(10.9f, 4.9f)
            lineTo(10f, 6.8f)
            lineTo(9.1f, 4.9f)
            lineTo(7.2f, 4f)
            lineTo(9.1f, 3.1f)
            close()
        }
    }.build()
}

@Composable
internal fun PlayerTransport(
    vm: OpenfyViewModel,
    song: Song,
    state: PlayerState,
    compact: Boolean = false,
    onPreviousClick: () -> Unit = vm::previous,
    onNextClick: () -> Unit = vm::next,
) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val strings = LocalStrings.current
    val effectiveShuffleMode = if (state.shuffleMode == ShuffleMode.Off && state.shuffle) ShuffleMode.Shuffle else state.shuffleMode
    val shuffleModeText = when (effectiveShuffleMode) {
        ShuffleMode.Smart -> strings.t("player.shuffleSmart")
        ShuffleMode.Shuffle -> strings.t("player.shuffleOn")
        ShuffleMode.Off -> strings.t("player.shuffleOff")
    }
    val shuffleLabel = strings.t("player.shuffleControl")
    val shuffleIcon = if (effectiveShuffleMode == ShuffleMode.Smart) ShuffleSmartIcon else Icons.Default.Shuffle
    val shuffleActive = effectiveShuffleMode != ShuffleMode.Off
    val isPlayingOrBuffering = state.playing || state.buffering
    val playPauseLabel = if (isPlayingOrBuffering) uiText("player.pause") else uiText("player.play")
    Column(Modifier.fillMaxWidth()) {
        PlayerProgress(vm, song.id, state.duration, state.playing, compact)
        Row(Modifier.fillMaxWidth().padding(top = if (compact) 0.dp else 8.dp, bottom = if (compact) 0.dp else 12.dp), horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically) {
            TransportMode(
                icon = shuffleIcon,
                label = shuffleLabel,
                active = shuffleActive,
                action = vm::shuffle,
                stateLabel = shuffleModeText,
            )
            TransportSkip(Icons.Default.SkipPrevious, strings.t("player.previous"), onPreviousClick)
            val buttonSize = if (compact) 48.dp else 72.dp
            val ringStroke = if (compact) 2.5.dp else 3.dp
            val ringOutset = if (compact) 3.5.dp else 4.5.dp
            if (isClay) {
                // ONLY the play/pause button becomes the Clay Pebble inside the fixed-colour expanded player.
                val darkClayColors = OpenfyTheme.darkColors
                val darkClayTokens = OpenfyTheme.darkClay
                Box(Modifier.size(buttonSize), contentAlignment = Alignment.Center) {
                    PlayLoadingRing(
                        active = state.buffering,
                        color = Color.White,
                        modifier = Modifier.matchParentSize(),
                        strokeWidth = ringStroke,
                        outset = ringOutset,
                    )
                    Box(
                        Modifier
                            .matchParentSize()
                            .clayPressFeedback(darkClayTokens, CircleShape, scaleTarget = 0.97f)
                            .clay(
                                tier = ClayTier.Pebble,
                                shape = CircleShape,
                                colors = darkClayColors,
                                clay = darkClayTokens,
                                dark = true,
                                tinted = true,
                                darkFallbackColors = darkClayColors,
                                darkFallbackClay = darkClayTokens,
                                focusable = true
                            )
                            .clickable(role = Role.Button, onClick = vm::toggle)
                            .semantics { contentDescription = playPauseLabel },
                        contentAlignment = Alignment.Center
                    ) {
                        MotionPlayPauseIcon(isPlayingOrBuffering, darkClayColors.onAccent, Modifier.size(if (compact) 27.dp else 38.dp))
                    }
                }
            } else {
                val ctaContainer = playerPrimaryContainer()
                val ctaContent = playerPrimaryContent()
                Box(Modifier.size(buttonSize), contentAlignment = Alignment.Center) {
                    PlayLoadingRing(
                        active = state.buffering,
                        color = Color.White,
                        modifier = Modifier.matchParentSize(),
                        strokeWidth = ringStroke,
                        outset = ringOutset,
                    )
                    FilledIconButton(
                        onClick = vm::toggle,
                        modifier = Modifier
                            .matchParentSize()
                            .motionPressScale(MotionPressTier.PrimaryFab, squircleInMaterial = true)
                            .semantics { contentDescription = playPauseLabel },
                        shape = CircleShape,
                        colors = IconButtonDefaults.filledIconButtonColors(containerColor = ctaContainer, contentColor = ctaContent)
                    ) {
                        MotionPlayPauseIcon(isPlayingOrBuffering, ctaContent, Modifier.size(if (compact) 27.dp else 38.dp))
                    }
                }
            }
            // Repeat-one reports no next index, but the button still leaves the repeated song.
            val hasNext = state.nextIndex != null || state.repeat == Player.REPEAT_MODE_ALL || state.repeat == Player.REPEAT_MODE_ONE &&
                (state.upcoming?.isNotEmpty() ?: (state.index < state.queue.lastIndex))
            TransportSkip(Icons.Default.SkipNext, strings.t("player.next"), onNextClick, enabled = hasNext)
            TransportMode(
                icon = if (state.repeat == Player.REPEAT_MODE_ONE) Icons.Default.RepeatOne else Icons.Default.Repeat,
                label = strings.t("player.expandedRepeat"),
                active = state.repeat != Player.REPEAT_MODE_OFF,
                action = vm::repeat,
                stateLabel = repeatStateDescription(strings, state.repeat),
            )
        }
    }
}

@Composable
private fun TransportSkip(icon: ImageVector, label: String, action: () -> Unit, enabled: Boolean = true) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    IconButton(
        onClick = action,
        enabled = enabled,
        modifier = Modifier.size(48.dp)
            .then(if (isClay) Modifier.clayFocusRing(CircleShape, focusColor = Color.White, tinted = true, offset = 3.dp) else Modifier.motionPressScale(MotionPressTier.Row))
    ) {
        Icon(icon, label, Modifier.size(40.dp), tint = Color.White.copy(alpha = if (enabled) 1f else 0.38f))
    }
}

@Composable
private fun TransportMode(
    icon: ImageVector,
    label: String,
    active: Boolean,
    action: () -> Unit,
    stateLabel: String = if (active) uiText("common.on") else uiText("common.off"),
) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val reduced = LocalReducedMotion.current
    val motionUi = LocalMotionUiConfig.current
    val view = LocalView.current
    val specFloat = if (reduced) snap<Float>() else tween<Float>(200)
    val specColor = if (reduced) snap<Color>() else tween<Color>(200)
    val activeColor = if (isClay) OpenfyTheme.darkColors.accent else PlayerAccent
    val tint by animateColorAsState(if (active) activeColor else Color.White, specColor, label = "transportModeTint")
    val dotProgress = animateFloatAsState(if (active) 1f else 0f, specFloat, label = "transportModeDot")
    IconButton(
        onClick = { MotionHaptics.tick(view, motionUi); action() },
        modifier = Modifier
            .size(48.dp)
            .then(if (isClay) Modifier.clayFocusRing(CircleShape, focusColor = Color.White, tinted = true, offset = 3.dp) else Modifier.motionPressScale(MotionPressTier.Row))
            .semantics { stateDescription = stateLabel }
    ) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Icon(icon, label, Modifier.size(24.dp), tint = tint)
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
internal fun PlayerProgress(
    vm: OpenfyViewModel,
    songId: String,
    duration: Long,
    playing: Boolean,
    compact: Boolean,
    showTimestamps: Boolean = true,
    onUserActivity: (() -> Unit)? = null,
) {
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
    val trackFillColor = Color.White
    val trackBgColor = PlayerProgressTrack
    val trackBorderColor = Color.Transparent

    Column {
        Box(Modifier.fillMaxWidth().onSizeChanged { trackWidthPx = it.width }) {
            Slider(
                value = shown,
                onValueChange = {
                    onUserActivity?.invoke()
                    provisional = it
                },
                onValueChangeFinished = {
                    onUserActivity?.invoke()
                    provisional?.let { vm.seek(it.roundToLong()) }
                    provisional = null
                },
                valueRange = 0f..end,
                enabled = duration > 0,
                interactionSource = interaction,
                modifier = Modifier.fillMaxWidth().height(if (compact) 28.dp else 48.dp)
                    .then(if (isClay) Modifier.clayFocusRing(RoundedCornerShape(12.dp), focusColor = Color.White, tinted = true, offset = 3.dp) else Modifier)
                    .onFocusChanged { focused = it.isFocused }
                    .semantics { contentDescription = uiText("player.seekLabel") },
                thumb = {
                    Box(
                        Modifier
                            .size(12.dp)
                            .graphicsLayer {
                                val p = engageProgress.value
                                scaleX = p
                                scaleY = p
                                alpha = p
                            }
                            .background(Color.White, CircleShape)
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
                        .background(Color.White)
                        .padding(horizontal = 10.dp, vertical = 3.dp)
                ) {
                    Text(
                        playerTime(shown.roundToLong()),
                        color = Color.Black,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1
                    )
                }
            }
        }
        if (showTimestamps) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text(playerTime(shown.roundToLong()), color = PlayerSecondaryText, fontSize = 11.sp, lineHeight = 14.sp)
                Text(playerTime(duration), color = PlayerSecondaryText, fontSize = 11.sp, lineHeight = 14.sp)
            }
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
    val row by vm.lyrics.collectAsStateWithLifecycle()
    Box(modifier, contentAlignment = Alignment.Center) {
        val lyrics = row
        if (lyrics == null) {
            CircularProgressIndicator(color = if (isClay) OpenfyTheme.darkColors.accent else PlayerAccent)
        } else {
            val lines = remember(lyrics.lines) { decodePlayerLyrics(lyrics.lines) }
            if (lines.isNotEmpty()) {
                key(songId) { TimedLyrics(vm, lines, reduced, playing = playing) }
            } else {
                Column(Modifier.fillMaxSize().playerListEdges().verticalScroll(rememberScrollState())
                    .padding(top = 24.dp, bottom = playerListFade),
                    verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    val text = when (lyrics.status) {
                        "instrumental" -> uiText("lyrics.instrumental")
                        "not_found" -> uiText("lyrics.empty")
                        else -> lyrics.plainText
                    }
                    Text(text, color = PlayerText, fontSize = 26.sp, lineHeight = 34.sp, fontWeight = FontWeight.Bold)
                    if (lyrics.status == "error" || lyrics.status == "not_found") {
                        TextButton(
                            onClick = { vm.loadLyrics(true) },
                            modifier = Modifier.heightIn(min = 48.dp).then(if (isClay) Modifier.clayFocusRing(CircleShape, focusColor = Color.White, tinted = true) else Modifier)
                        ) { Text(uiText("common.retry"), color = if (isClay) OpenfyTheme.darkColors.accent else PlayerSecondaryText) }
                    }
                    if (lyrics.source.isNotEmpty()) Text(uiText("android.ui.lyricsSource", "source" to lyrics.source), color = PlayerSecondaryText, fontSize = 12.sp)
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
    val motionUi = LocalMotionUiConfig.current
    val blurEnabled = follow && !dragged && OpenfyTheme.effects && motionUi.active && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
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
                colors = ButtonDefaults.filledTonalButtonColors(
                    containerColor = FavoriteArtworkColor,
                    contentColor = PlayerAccent
                )
            ) {
                Text(uiText("lyrics.followPlayback"))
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
        val activeWordText = PlayerText
        val inactiveWordColor = if (bigPicture) BigPictureInactiveWordColor else InactiveLyricsColor
        val showGlow = !reduced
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
            active -> PlayerText
            else -> InactiveLyricsColor
        }
        val lineStyle = if (!reduced && active && line.text.isNotBlank()) {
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
internal fun PlayerQueue(
    vm: OpenfyViewModel,
    song: Song,
    state: PlayerState,
    library: LibraryState,
    upcomingIndices: List<Int>?,
    occurrenceKeys: List<String>?,
    modifier: Modifier,
    onOpenMixup: () -> Unit,
) {
    val strings = LocalStrings.current
    val rows = remember(state.queue, occurrenceKeys) {
        val counts = mutableMapOf<String, Int>()
        state.queue.mapIndexed { index, id ->
            val occurrence = counts.getOrDefault(id, 0)
            counts[id] = occurrence + 1
            QueueOccurrence(index, id, occurrenceKeys?.getOrNull(index) ?: "$id#$occurrence")
        }
    }
    val activeShuffle = state.shuffle || state.shuffleMode != ShuffleMode.Off
    val upcoming = remember(rows, state.index, activeShuffle, upcomingIndices) {
        val indices = upcomingIndices.takeIf { activeShuffle } ?: ((state.index + 1) until rows.size).toList()
        indices.distinct().filter { it != state.index }.mapNotNull { rows.getOrNull(it) }
    }
    val songs = remember(library.songs) { library.songs.associateBy { it.id } }
    // Repeat-all: the round after this one, in the order the service will play it.
    val nextRound by vm.nextRound.collectAsState()
    val current = rows.getOrNull(state.index)
    val motionUi = LocalMotionUiConfig.current
    val placementSpec = if (motionUi.active) motionUi.specs.defaultSpatial<androidx.compose.ui.unit.IntOffset>() else null
    val listState = rememberLazyListState()
    // The upcoming rows are listed in play order, shuffled or not: PlaybackService keeps the pending items
    // physically in the order they play, so a move here changes what plays next in every mode.
    val canReorder = upcoming.size > 1
    val latestUpcoming by rememberUpdatedState(upcoming)
    val reorder = rememberQueueReorderState(listState, queueVersion = state.queue to state.index) { key, position ->
        val from = latestUpcoming.indexOfFirst { it.key == key }
        queueMoveCall(latestUpcoming.map { it.index }, from, position)?.let { (fromIndex, toIndex) ->
            vm.moveQueue(fromIndex, toIndex)
        }
    }
    // Remembered so the gesture modifiers below keep the same pointerInput block across the frequent
    // recompositions driven by playback position; a new block would restart the detector mid-drag.
    val upcomingKeys = remember { { latestUpcoming.map { it.key } } }
    val orderedUpcoming = reorder.order?.let { keys ->
        val byKey = upcoming.associateBy { it.key }
        keys.mapNotNull { byKey[it] }.takeIf { it.size == upcoming.size }
    } ?: upcoming
    val displayed = listOfNotNull(current) + orderedUpcoming
    LazyColumn(modifier.fillMaxWidth().playerListEdges(), state = listState,
        contentPadding = PaddingValues(top = playerListFade - 12.dp, bottom = playerListFade)) {
        if (current != null) {
            item("queue-modes") { QueueModes(vm, state, onOpenMixup) }
            item("now-heading") { QueueHeading(strings.t("player.nowPlaying")) }
            item(current.key, contentType = "track") {
                QueueRow(vm, current, song, displayed, active = true, playing = state.playing,
                    modifier = Modifier.animateItem(placementSpec = placementSpec))
            }
        }
        item("next-heading") {
            QueueHeading(strings.t("player.upNext"), state.context?.let { "${strings.t("player.playingFrom")} $it" })
        }
        if (orderedUpcoming.isEmpty() && nextRound.isEmpty()) item("queue-empty") {
            Text(strings.t("player.queueEmptyHint"), Modifier.padding(vertical = 12.dp), color = PlayerSecondaryText,
                style = MaterialTheme.typography.bodyMedium)
        }
        items(orderedUpcoming, key = { it.key }, contentType = { "track" }) { row ->
            val dragging = reorder.isDragging(row.key)
            val rowModifier = if (dragging) {
                Modifier.zIndex(1f).graphicsLayer {
                    translationY = reorder.offset
                    shadowElevation = 12.dp.toPx()
                    shape = RoundedCornerShape(Radii.row)
                    clip = true
                    if (motionUi.active) { scaleX = 1.02f; scaleY = 1.02f }
                }.background(PlayerSurface)
            } else Modifier.animateItem(placementSpec = placementSpec)
            val longPress = remember(reorder, row.key) { Modifier.queueLongPressDrag(reorder, row.key, upcomingKeys) }
            val handle = remember(reorder, row.key) { Modifier.queueDragHandle(reorder, row.key, upcomingKeys) }
            QueueSwipeToRemove(row.key to state.queue.size, enabled = !dragging, onRemove = { vm.removeQueue(row.index) }, modifier = rowModifier) {
                QueueRow(vm, row, songs[row.id], orderedUpcoming, active = false, playing = false,
                    modifier = if (canReorder) longPress else Modifier,
                    dragHandle = if (canReorder) handle else null,
                    swallowClick = reorder::swallowsClick)
            }
        }
        if (nextRound.isNotEmpty()) {
            item("next-round-heading") {
                QueueHeading(strings.tp("player.nextRound", nextRound.size))
            }
            items(nextRound, key = { "next:${it.queueId}" }, contentType = { "track" }) { entry ->
                NextRoundRow(songs[entry.songId], Modifier.animateItem(placementSpec = placementSpec)) {
                    if (!reorder.swallowsClick()) vm.jumpToNextRound(entry.queueId)
                }
            }
        }
    }
}

/** Read-only row of the repeat-all next round; aligned with [QueueRow] (cover, titles, options column). */
@Composable
private fun NextRoundRow(song: Song?, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    Row(
        modifier.fillMaxWidth().height(56.dp).motionPressScale(MotionPressTier.Row)
            .then(if (isClay) Modifier.clip(RoundedCornerShape(Radii.row)).padding(start = 10.dp) else Modifier)
            .clickable(onClickLabel = uiText("player.listenItem", "title" to song?.title.orEmpty()), onClick = onClick),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Cover(song?.artwork, Modifier.size(36.dp).clip(RoundedCornerShape(Radii.tile)), 36.dp, background = PlayerSurface)
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(song?.title ?: uiText("common.song"), color = PlayerText, fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(song?.artist.orEmpty(), color = PlayerSecondaryText, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Spacer(Modifier.width(48.dp))
    }
}

@Composable
private fun QueueHeading(text: String, detail: String? = null) {
    Column(Modifier.padding(top = 12.dp, bottom = 4.dp)) {
        Text(text, Modifier.semantics { heading() },
            color = PlayerSecondaryText, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold)
        if (detail != null) Text(detail, color = PlayerSecondaryText, fontSize = 12.sp, lineHeight = 16.sp,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** Shuffle, repeat and Mixup, as in the queue of the iPhone app. */
@Composable
private fun QueueModes(vm: OpenfyViewModel, state: PlayerState, onOpenMixup: () -> Unit) {
    val strings = LocalStrings.current
    val effects by vm.audioEffects.collectAsStateWithLifecycle()
    val shuffle = if (state.shuffleMode == ShuffleMode.Off && state.shuffle) ShuffleMode.Shuffle else state.shuffleMode
    val mixup = sanitizeTransitionMode(effects.transitionMode) != TransitionMode.Off
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        QueueModeButton(strings.t("collection.shuffle"), if (shuffle == ShuffleMode.Smart) ShuffleSmartIcon else Icons.Default.Shuffle,
            shuffle != ShuffleMode.Off, strings.t(when (shuffle) {
                ShuffleMode.Smart -> "player.shuffleSmart"
                ShuffleMode.Shuffle -> "player.shuffleOn"
                ShuffleMode.Off -> "player.shuffleOff"
            }), Modifier.weight(1f), vm::shuffle)
        QueueModeButton(strings.t("player.repeat"), if (state.repeat == Player.REPEAT_MODE_ONE) Icons.Default.RepeatOne else Icons.Default.Repeat,
            state.repeat != Player.REPEAT_MODE_OFF, repeatStateDescription(strings, state.repeat), Modifier.weight(1f), vm::repeat)
        QueueModeButton("Mixup", Icons.Default.AutoAwesome, mixup, strings.t(if (mixup) "common.on" else "common.off"),
            Modifier.weight(1f), onOpenMixup)
    }
}

@Composable
private fun QueueModeButton(label: String, icon: ImageVector, active: Boolean, state: String, modifier: Modifier, action: () -> Unit) {
    val accent = if (OpenfyTheme.isClay) OpenfyTheme.darkColors.accent else PlayerAccent
    val shape = if (OpenfyTheme.isMinimal) MinimalControlShape else RoundedCornerShape(Radii.row)
    val tint = if (active) accent else PlayerText
    val view = LocalView.current
    val motion = LocalMotionUiConfig.current
    Column(
        modifier.motionPressScale(MotionPressTier.Row).clip(shape)
            .background(Color.White.copy(alpha = if (active) 0.14f else 0.08f))
            .then(if (OpenfyTheme.isMinimal) Modifier.border(1.dp, tint.copy(alpha = if (active) 0.6f else 0.18f), shape) else Modifier)
            .clickable(role = Role.Button) { MotionHaptics.tick(view, motion); action() }
            .semantics { stateDescription = state }
            .heightIn(min = 56.dp).padding(horizontal = 4.dp, vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically),
    ) {
        Icon(icon, null, Modifier.size(20.dp), tint = tint)
        Text(label, color = tint, fontSize = 12.sp, lineHeight = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** Swiping towards the start removes a pending song. The row menu keeps the same action for TalkBack. */
@Composable
private fun QueueSwipeToRemove(key: Any, enabled: Boolean, onRemove: () -> Unit, modifier: Modifier, content: @Composable () -> Unit) {
    val offset = remember(key) { Animatable(0f) }
    var width by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()
    val view = LocalView.current
    val motion = LocalMotionUiConfig.current
    val reduced = LocalReducedMotion.current
    val remove by rememberUpdatedState(onRemove)
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val direction = if (rtl) 1f else -1f
    val threshold = with(LocalDensity.current) { SwipeMaxThresholdDp.toPx() }
    val drag = rememberDraggableState { delta ->
        val before = abs(offset.value) >= threshold
        val next = (offset.value + delta).let { if (rtl) it.coerceIn(0f, width.toFloat()) else it.coerceIn(-width.toFloat(), 0f) }
        if (!before && abs(next) >= threshold) MotionHaptics.threshold(view, motion)
        scope.launch { offset.snapTo(next) }
    }
    Box(modifier.fillMaxWidth().onSizeChanged { width = it.width }.draggable(drag, Orientation.Horizontal, enabled = enabled,
        onDragStopped = {
            if (abs(offset.value) >= threshold) {
                if (!reduced) offset.animateTo(direction * width, tween(140))
                remove()
            } else if (reduced) offset.snapTo(0f) else offset.animateTo(0f, tween(180))
        })) {
        if (offset.value != 0f) Box(Modifier.matchParentSize().clip(RoundedCornerShape(Radii.row)).background(MaterialTheme.colorScheme.errorContainer),
            contentAlignment = Alignment.CenterEnd) {
            Icon(Icons.Default.RemoveCircleOutline, null, Modifier.padding(end = 20.dp).size(24.dp), tint = MaterialTheme.colorScheme.onErrorContainer)
        }
        Box(Modifier.graphicsLayer { translationX = offset.value }
            .then(if (offset.value != 0f) Modifier.background(PlayerSurface) else Modifier)) { content() }
    }
}

@Composable
private fun QueueRow(
    vm: OpenfyViewModel,
    row: QueueOccurrence,
    song: Song?,
    /** Rows that "Subir"/"Bajar" move within: the whole list for the playing row, the pending rows otherwise. */
    moveOrder: List<QueueOccurrence>,
    active: Boolean,
    playing: Boolean = false,
    modifier: Modifier = Modifier,
    dragHandle: Modifier? = null,
    swallowClick: () -> Boolean = { false }
) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    var menu by remember { mutableStateOf(false) }
    val motionUi = LocalMotionUiConfig.current
    // Same rule as drag and drop: a pending row never moves in front of the song that is playing.
    val at = moveOrder.indexOf(row)
    val playOrder = moveOrder.map { it.index }
    val moveUp = queueMoveCall(playOrder, at, at - 1)
    val moveDown = queueMoveCall(playOrder, at, at + 1)
    val status = if (active) Modifier.semantics { stateDescription = uiText("player.nowPlaying") } else Modifier
    val rowShape = RoundedCornerShape(Radii.row)
    val accentColor = if (isClay) OpenfyTheme.darkColors.accent else PlayerAccent
    val flatActiveMod = if (isClay) {
        Modifier
            .clayFocusRing(rowShape, focusColor = Color.White, tinted = true, offset = 3.dp)
            .clip(rowShape)
            .background(if (active) Color.White.copy(alpha = 0.08f) else Color.Transparent)
            .activeTrackAccentBar(accentColor, active, verticalInset = 6.dp)
            .padding(start = 10.dp)
    } else Modifier
    Row(
        modifier.fillMaxWidth().height(56.dp).motionPressScale(MotionPressTier.Row).then(status)
            .then(flatActiveMod).clickable { if (!swallowClick()) vm.jump(row.index) },
        verticalAlignment = Alignment.CenterVertically
    ) {
        Cover(song?.artwork, Modifier.size(36.dp).clip(RoundedCornerShape(Radii.tile)), 36.dp, background = PlayerSurface)
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (active && !isClay) {
                    if (motionUi.active) MotionEqualizer(playing, accentColor, Modifier.padding(end = 6.dp).size(10.dp))
                    else Box(Modifier.padding(end = 6.dp).size(6.dp).background(accentColor, CircleShape))
                }
                Text(song?.title ?: uiText("common.song"), color = if (isClay && active) accentColor else PlayerText, fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text(song?.artist.orEmpty(), color = PlayerSecondaryText, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (isClay && active) {
            ClayEqualizerBars(playing = playing, color = accentColor, modifier = Modifier.size(14.dp))
            Spacer(Modifier.width(4.dp))
        }
        if (dragHandle != null) {
            Box(
                dragHandle.size(48.dp).semantics { contentDescription = uiText("player.moveItem", "title" to song?.title.orEmpty()) },
                contentAlignment = Alignment.Center
            ) {
                Icon(Icons.Default.DragHandle, contentDescription = null, tint = PlayerSecondaryText, modifier = Modifier.size(22.dp))
            }
        }
        Box {
            ActionIcon(Icons.Default.MoreVert, uiText("player.songOptions"), tint = PlayerText) { menu = true }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text(uiText("player.moveUp")) }, enabled = moveUp != null, onClick = {
                    menu = false
                    moveUp?.let { vm.moveQueue(it.first, it.second) }
                })
                DropdownMenuItem(text = { Text(uiText("player.moveDown")) }, enabled = moveDown != null, onClick = {
                    menu = false
                    moveDown?.let { vm.moveQueue(it.first, it.second) }
                })
                DropdownMenuItem(text = { Text(uiText("player.removeFromQueue")) }, onClick = {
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

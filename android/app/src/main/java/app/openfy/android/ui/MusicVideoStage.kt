@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package app.openfy.android.ui

import android.content.Context
import android.view.TextureView
import android.view.View
import android.view.accessibility.AccessibilityManager
import android.widget.FrameLayout
import androidx.annotation.OptIn
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationVector1D
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.basicMarquee
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeGestures
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.Fullscreen
import androidx.compose.material.icons.filled.FullscreenExit
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.RepeatOne
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.outlined.ClosedCaption
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import app.openfy.android.data.Song
import app.openfy.android.playback.MusicVideoSync
import app.openfy.android.playback.QueueCardKind
import app.openfy.android.playback.ShuffleMode
import app.openfy.android.playback.VideoModeStore
import app.openfy.android.playback.VideoScroll
import app.openfy.android.provider.MusicVideoMatch
import coil3.compose.AsyncImage
import coil3.request.ImageRequest
import coil3.request.crossfade
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kotlin.math.roundToInt
import kotlin.math.roundToLong

private const val StageAnimMs = 200
private val CaptionPillBackground = Color.Black.copy(alpha = 0.78f)
private val StageNoticeBackground = Color.Black.copy(alpha = 0.84f)
private val ModeContainerBg = Color.White.copy(alpha = 0.14f)
private val ModeSelectedBg = Color.White.copy(alpha = 0.26f)

/** Tracks whether Android TalkBack / touch exploration is currently active. */
@Composable
internal fun rememberTalkBackEnabled(): Boolean {
    val context = LocalContext.current
    val manager = remember(context) {
        context.getSystemService(Context.ACCESSIBILITY_SERVICE) as? AccessibilityManager
    }
    var enabled by remember(manager) { mutableStateOf(manager?.isTouchExplorationEnabled == true) }
    DisposableEffect(manager) {
        if (manager == null) return@DisposableEffect onDispose {}
        val listener = AccessibilityManager.TouchExplorationStateChangeListener { active ->
            enabled = active
        }
        manager.addTouchExplorationStateChangeListener(listener)
        enabled = manager.isTouchExplorationEnabled
        onDispose { manager.removeTouchExplorationStateChangeListener(listener) }
    }
    return enabled
}

/** Formats the 3-state repeat status string for TalkBack `stateDescription`. */
internal fun repeatStateDescription(strings: OpenfyStrings, repeatMode: Int): String {
    val modeText = when (repeatMode) {
        Player.REPEAT_MODE_ONE -> strings.t("player.repeatModeOne")
        Player.REPEAT_MODE_ALL -> strings.t("player.repeatModeAll")
        else -> strings.t("player.repeatModeOff")
    }
    return strings.t("player.repeatStatus", "mode" to modeText)
}

/** Formats the 3-state shuffle status string for TalkBack `stateDescription`. */
internal fun shuffleStateDescription(strings: OpenfyStrings, state: PlayerState): String {
    val effective = if (state.shuffleMode == ShuffleMode.Off && state.shuffle) ShuffleMode.Shuffle else state.shuffleMode
    return when (effective) {
        ShuffleMode.Smart -> strings.t("player.shuffleSmart")
        ShuffleMode.Shuffle -> strings.t("player.shuffleOn")
        ShuffleMode.Off -> strings.t("player.shuffleOff")
    }
}

/**
 * Segmented «Canción | Vídeo» radio switch shared between the standard FullPlayer header
 * and the MusicVideoStage header. Every option meets the 48 dp touch target requirement.
 */
@Composable
internal fun PlaybackModeSwitch(
    videoMode: Boolean,
    onSelectVideoMode: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
) {
    val strings = LocalStrings.current
    val reduced = LocalReducedMotion.current
    val motionUi = LocalMotionUiConfig.current
    val view = LocalView.current
    val groupLabel = strings.t("player.playbackMode")
    val songLabel = strings.t("player.modeSong")
    val videoLabel = strings.t("player.modeVideo")
    val colorSpec = if (reduced) snap<Color>() else tween<Color>(StageAnimMs)

    Row(
        modifier = modifier
            .selectableGroup()
            .semantics {
                contentDescription = groupLabel
                testTag = "playback-mode-switch"
            },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .clip(CircleShape)
                .background(ModeContainerBg)
                .padding(3.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                PlaybackModeSegment(
                    label = songLabel,
                    selected = !videoMode,
                    colorSpec = colorSpec,
                    onClick = {
                        if (videoMode) {
                            MotionHaptics.tick(view, motionUi)
                            onSelectVideoMode(false)
                        }
                    },
                )
                PlaybackModeSegment(
                    label = videoLabel,
                    selected = videoMode,
                    colorSpec = colorSpec,
                    onClick = {
                        if (!videoMode) {
                            MotionHaptics.tick(view, motionUi)
                            onSelectVideoMode(true)
                        }
                    },
                )
            }
        }
    }
}

@Composable
private fun PlaybackModeSegment(
    label: String,
    selected: Boolean,
    colorSpec: androidx.compose.animation.core.FiniteAnimationSpec<Color>,
    onClick: () -> Unit,
) {
    val bg by animateColorAsState(
        if (selected) ModeSelectedBg else Color.Transparent,
        colorSpec,
        label = "playbackModeSegmentBg",
    )
    val fg by animateColorAsState(
        if (selected) PlayerText else PlayerSecondaryText,
        colorSpec,
        label = "playbackModeSegmentFg",
    )
    Box(
        Modifier
            .minimumInteractiveComponentSize()
            .heightIn(min = 48.dp)
            .clip(CircleShape)
            .background(bg, CircleShape)
            .selectable(
                selected = selected,
                role = Role.RadioButton,
                onClick = onClick,
            )
            .padding(horizontal = 16.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            color = fg,
            fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            softWrap = false,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * Full-screen music video player stage.
 * - Portrait: uniform black stage across all themes with a vertically centered 16:9 video and controls
 *   block in the hero viewport, followed by a continuous 1:1 scrollable 16:9 queue grid below.
 * - Immersive landscape: edge-to-edge video on black in the hero viewport with floating controls that
 *   auto-hide via [MusicVideoSync.controlsHidden] (pinned while scrolled into the queue or TalkBack is
 *   enabled), followed by a responsive 1/2/3-column 16:9 video queue grid below.
 */
@OptIn(UnstableApi::class)
@Composable
internal fun MusicVideoStage(
    vm: OpenfyViewModel,
    song: Song,
    state: PlayerState,
    library: LibraryState,
    immersive: Boolean,
    canFullscreen: Boolean,
    queueOpen: Boolean,
    onToggleQueue: () -> Unit,
    onCloseQueue: () -> Unit,
    onSetVideoMode: (Boolean) -> Unit,
    onEnterFullscreen: () -> Unit,
    onExitFullscreen: () -> Unit,
    dismiss: () -> Unit,
    actions: () -> Unit,
    upcomingIndices: List<Int>? = null,
    queueOccurrenceKeys: List<String>? = null,
    swipeOffset: Animatable<Float, AnimationVector1D>? = null,
) {
    val activity = LocalActivity.current
    val strings = LocalStrings.current
    val reduced = LocalReducedMotion.current
    val talkBack = rememberTalkBackEnabled()

    val commands = vm.app.playbackCommands
    val videoController = commands?.videoController
    val emptyBoolFlow = remember { MutableStateFlow(false) }
    val emptySizeFlow = remember { MutableStateFlow(0 to 0) }
    val videoReady by (videoController?.videoReady ?: emptyBoolFlow).collectAsStateWithLifecycle()
    val videoSize by (videoController?.videoSize ?: emptySizeFlow).collectAsStateWithLifecycle()

    val videoMode by VideoModeStore.videoMode.collectAsStateWithLifecycle()
    val loadedVideo by VideoModeStore.loadedVideo.collectAsStateWithLifecycle()
    val videoCaptions by VideoModeStore.videoCaptions.collectAsStateWithLifecycle()
    val videoFailed by VideoModeStore.videoFailed.collectAsStateWithLifecycle()
    val resolvingIds by VideoModeStore.resolving.collectAsStateWithLifecycle()
    val networkOnline by vm.networkOnline.collectAsStateWithLifecycle()
    val isResolving = remember(song.id, resolvingIds) { VideoModeStore.isResolving(song) }

    val lyricsRow by vm.lyrics.collectAsStateWithLifecycle()
    val positionMs by vm.position.collectAsStateWithLifecycle()
    val syncedLines = remember(lyricsRow?.id, lyricsRow?.status, lyricsRow?.lines, song.id) {
        val row = lyricsRow
        if (row != null && row.id == song.id && row.status == "synced") {
            decodePlayerLyrics(row.lines)
        } else {
            emptyList()
        }
    }
    val captionsAvailable = syncedLines.isNotEmpty()
    val captionText = remember(videoCaptions, captionsAvailable, syncedLines, positionMs, loadedVideo, song.duration, song.source) {
        if (!videoCaptions || !captionsAvailable) {
            ""
        } else {
            computeActiveCaption(syncedLines, positionMs, loadedVideo, song)
        }
    }

    var attachedTexture by remember { mutableStateOf<TextureView?>(null) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var isStarted by remember(lifecycle) {
        mutableStateOf(lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED))
    }
    var announcedFailureSongId by rememberSaveable { mutableStateOf<String?>(null) }

    LaunchedEffect(videoFailed) {
        if (videoFailed) {
            attachedTexture = null
        } else {
            announcedFailureSongId = null
        }
    }

    // Keep surface visibility tied to stage composition; preserve across rotation config changes.
    DisposableEffect(commands) {
        commands?.setVideoSurfaceVisible(true)
        onDispose {
            if (activity?.isChangingConfigurations != true) {
                commands?.setVideoSurfaceVisible(false)
            }
        }
    }

    // Bind/unbind TextureView solely here so swapping TextureViews never restarts playback.
    DisposableEffect(commands, attachedTexture, isStarted) {
        val tv = attachedTexture
        if (commands != null && isStarted && tv != null) {
            commands.attachVideoTexture(tv)
        }
        onDispose {
            if (tv != null) {
                commands?.detachVideoTexture(tv)
            }
        }
    }

    // Notify service on STARTED/STOP; preserve player across rotation configuration changes.
    LifecycleStartEffect(commands) {
        isStarted = true
        commands?.onVideoUiStart()
        onStopOrDispose {
            isStarted = false
            if (activity?.isChangingConfigurations != true) {
                commands?.onVideoUiStop()
            }
        }
    }

    val stageModifier = Modifier
        .fillMaxSize()
        .background(Color.Black)
        .semantics { testTag = "music-video-stage" }
    val failureAlreadyAnnounced = announcedFailureSongId == song.id
    val queueResolveActive = isStarted && videoMode && networkOnline

    if (immersive) {
        ImmersiveLandscapeVideoStage(
            vm = vm,
            song = song,
            state = state,
            library = library,
            strings = strings,
            reduced = reduced,
            talkBack = talkBack,
            videoReady = videoReady,
            videoSize = videoSize,
            loadedVideo = loadedVideo,
            isResolving = isResolving,
            videoFailed = videoFailed,
            failureAlreadyAnnounced = failureAlreadyAnnounced,
            onFailureAnnounced = { announcedFailureSongId = it },
            captionsAvailable = captionsAvailable,
            videoCaptions = videoCaptions,
            captionText = captionText,
            queueResolveActive = queueResolveActive,
            onTextureReady = { attachedTexture = it },
            onTextureReleased = { tv -> if (attachedTexture === tv) attachedTexture = null },
            onCloseExternalQueue = { if (queueOpen) onCloseQueue() },
            onSetVideoMode = onSetVideoMode,
            onExitFullscreen = onExitFullscreen,
            dismiss = dismiss,
            actions = actions,
            upcomingIndices = upcomingIndices,
            queueOccurrenceKeys = queueOccurrenceKeys,
            modifier = stageModifier,
        )
    } else {
        PortraitVideoStage(
            vm = vm,
            song = song,
            state = state,
            library = library,
            strings = strings,
            reduced = reduced,
            videoReady = videoReady,
            videoSize = videoSize,
            loadedVideo = loadedVideo,
            isResolving = isResolving,
            videoFailed = videoFailed,
            failureAlreadyAnnounced = failureAlreadyAnnounced,
            onFailureAnnounced = { announcedFailureSongId = it },
            captionsAvailable = captionsAvailable,
            videoCaptions = videoCaptions,
            captionText = captionText,
            canFullscreen = canFullscreen,
            queueResolveActive = queueResolveActive,
            onTextureReady = { attachedTexture = it },
            onTextureReleased = { tv -> if (attachedTexture === tv) attachedTexture = null },
            onCloseExternalQueue = { if (queueOpen) onCloseQueue() },
            onSetVideoMode = onSetVideoMode,
            onEnterFullscreen = onEnterFullscreen,
            dismiss = dismiss,
            actions = actions,
            upcomingIndices = upcomingIndices,
            queueOccurrenceKeys = queueOccurrenceKeys,
            swipeOffset = swipeOffset,
            modifier = stageModifier,
        )
    }
}

private fun computeActiveCaption(
    lines: List<app.openfy.android.lyrics.LyricsLine>,
    positionMs: Long,
    loadedVideo: MusicVideoMatch?,
    song: Song,
): String {
    if (lines.isEmpty()) return ""
    val mappedMs = if (loadedVideo?.kind == "counterpart" && song.source == "youtube") {
        val songDurationSec = song.duration.takeIf { it > 0L }?.let { it / 1000.0 }
        val posSec = positionMs.coerceAtLeast(0L) / 1000.0
        (MusicVideoSync.mapPosition(posSec, loadedVideo.duration, songDurationSec) * 1000.0).roundToLong()
    } else {
        positionMs
    }
    val activeIndex = lines.indexOfLast { it.time * 1000.0 <= mappedMs }
    return lines.getOrNull(activeIndex)?.text?.trim().orEmpty()
}

private data class VideoQueueOccurrence(val index: Int, val id: String, val key: String)

private val QueueSurfaceBg = Color(0xFF101014)

@Composable
private fun rememberUpcomingVideoQueue(
    state: PlayerState,
    upcomingIndices: List<Int>?,
    occurrenceKeys: List<String>?,
): List<VideoQueueOccurrence> {
    val rows = remember(state.queue, occurrenceKeys) {
        val counts = mutableMapOf<String, Int>()
        state.queue.mapIndexed { index, id ->
            val occurrence = counts.getOrDefault(id, 0)
            counts[id] = occurrence + 1
            VideoQueueOccurrence(index, id, occurrenceKeys?.getOrNull(index) ?: "$id#$occurrence")
        }
    }
    val activeShuffle = state.shuffle || state.shuffleMode != ShuffleMode.Off
    return remember(rows, state.index, activeShuffle, upcomingIndices) {
        val indices = upcomingIndices.takeIf { activeShuffle } ?: ((state.index + 1) until rows.size).toList()
        indices.distinct().filter { it != state.index }.mapNotNull { rows.getOrNull(it) }
    }
}

private fun scrollVideoStageToTop(
    scope: CoroutineScope,
    gridState: LazyGridState,
    reduced: Boolean,
    onDone: () -> Unit = {},
) {
    onDone()
    scope.launch {
        if (reduced) {
            gridState.scrollToItem(0, 0)
        } else {
            gridState.animateScrollToItem(0, 0)
        }
    }
}

private fun toggleVideoQueueScroll(
    scope: CoroutineScope,
    gridState: LazyGridState,
    viewportHeightPx: Double,
    reduced: Boolean,
    onAction: () -> Unit = {},
) {
    onAction()
    scope.launch {
        val currentOffset = if (gridState.firstVisibleItemIndex > 0) {
            viewportHeightPx
        } else {
            gridState.firstVisibleItemScrollOffset.toDouble()
        }
        val target = VideoScroll.toggleTarget(currentOffset, viewportHeightPx)
        if (target <= 0) {
            if (reduced) {
                gridState.scrollToItem(0, 0)
            } else {
                gridState.animateScrollToItem(0, 0)
            }
        } else {
            val heroPx = viewportHeightPx.roundToInt().coerceAtLeast(1)
            if (target >= heroPx) {
                if (reduced) {
                    gridState.scrollToItem(1, 0)
                } else {
                    gridState.animateScrollToItem(1, 0)
                }
            } else {
                if (reduced) {
                    gridState.scrollToItem(0, target)
                } else {
                    gridState.animateScrollToItem(0, target)
                }
            }
        }
    }
}

private const val QueueFirstGridIndex = 2
private const val QueueResolveDebounceMs = 120L

internal fun isVideoThumbnailArtwork(artwork: String?): Boolean {
    val art = artwork?.trim()?.takeIf { it.isNotEmpty() } ?: return false
    val host = runCatching { java.net.URI(art).host }.getOrNull() ?: return false
    return host.equals("i.ytimg.com", ignoreCase = true)
}

@Composable
private fun ObserveVisibleQueueVideoResolution(
    vm: OpenfyViewModel,
    gridState: LazyGridState,
    upcoming: List<VideoQueueOccurrence>,
    songsById: Map<String, Song>,
    columns: Int,
    active: Boolean,
) {
    val currentColumns by rememberUpdatedState(columns)

    DisposableEffect(vm) {
        onDispose {
            vm.resolveQueueVideos(emptyList())
        }
    }

    LaunchedEffect(vm, gridState, active, upcoming, songsById) {
        if (!active) {
            vm.resolveQueueVideos(emptyList())
            return@LaunchedEffect
        }
        val visibleRangeFlow = snapshotFlow {
            val itemCount = upcoming.size
            if (itemCount == 0) return@snapshotFlow null
            val visibleIndices = gridState.layoutInfo.visibleItemsInfo
                .filter { it.contentType == "video-queue-card" }
                .mapNotNull { info -> (info.index - QueueFirstGridIndex).takeIf { it in 0 until itemCount } }
            if (visibleIndices.isEmpty()) return@snapshotFlow null
            val cols = currentColumns.coerceAtLeast(1)
            val firstIdx = visibleIndices.min()
            val maxIdx = visibleIndices.max()
            val lastIdx = minOf(itemCount - 1, ((maxIdx / cols) + 2) * cols - 1)
            firstIdx..lastIdx
        }.distinctUntilChanged()

        combine(
            visibleRangeFlow,
            vm.resolvedVideoIds,
            VideoModeStore.resolving,
            VideoModeStore.failedVideoIds,
        ) { range, _, _, failed ->
            if (range == null) return@combine emptyList<String>()
            val ids = ArrayList<String>(range.last - range.first + 1)
            for (i in range) {
                val id = upcoming[i].id
                val song = songsById[id] ?: continue
                if (song.source != "youtube") continue
                val songVideoId = song.id.removePrefix("youtube:").takeIf { it.isNotBlank() } ?: continue
                val videoType = VideoModeStore.videoTypeOf(song)
                val isNonFailedSelf = MusicVideoSync.isSelfVideo(videoType) && songVideoId !in failed
                if (!isNonFailedSelf && VideoModeStore.needsResolution(songVideoId)) {
                    ids.add(id)
                }
            }
            ids
        }
            .distinctUntilChanged()
            .collectLatest { ids ->
                if (ids.isEmpty()) {
                    vm.resolveQueueVideos(emptyList())
                } else {
                    delay(QueueResolveDebounceMs)
                    vm.resolveQueueVideos(ids)
                }
            }
    }
}

@Composable
private fun PortraitVideoStage(
    vm: OpenfyViewModel,
    song: Song,
    state: PlayerState,
    library: LibraryState,
    strings: OpenfyStrings,
    reduced: Boolean,
    videoReady: Boolean,
    videoSize: Pair<Int, Int>,
    loadedVideo: MusicVideoMatch?,
    isResolving: Boolean,
    videoFailed: Boolean,
    failureAlreadyAnnounced: Boolean,
    onFailureAnnounced: (String) -> Unit,
    captionsAvailable: Boolean,
    videoCaptions: Boolean,
    captionText: String,
    canFullscreen: Boolean,
    queueResolveActive: Boolean,
    onTextureReady: (TextureView) -> Unit,
    onTextureReleased: (TextureView) -> Unit,
    onCloseExternalQueue: () -> Unit,
    onSetVideoMode: (Boolean) -> Unit,
    onEnterFullscreen: () -> Unit,
    dismiss: () -> Unit,
    actions: () -> Unit,
    upcomingIndices: List<Int>?,
    queueOccurrenceKeys: List<String>?,
    swipeOffset: Animatable<Float, AnimationVector1D>?,
    modifier: Modifier = Modifier,
) {
    val upcoming = rememberUpcomingVideoQueue(state, upcomingIndices, queueOccurrenceKeys)
    val songsById = remember(library.songs) { library.songs.associateBy { it.id } }
    val gridState = rememberLazyGridState()
    val coroutineScope = rememberCoroutineScope()
    val density = LocalDensity.current

    ObserveVisibleQueueVideoResolution(
        vm = vm,
        gridState = gridState,
        upcoming = upcoming,
        songsById = songsById,
        columns = 1,
        active = queueResolveActive,
    )

    BoxWithConstraints(modifier = modifier) {
        val viewportHeightDp = maxHeight
        val viewportHeightPx = with(density) { viewportHeightDp.toPx() }.toDouble()
        val queueRevealed by remember(gridState, viewportHeightPx) {
            derivedStateOf {
                if (gridState.firstVisibleItemIndex > 0) {
                    true
                } else {
                    VideoScroll.isRevealed(
                        scrollOffset = gridState.firstVisibleItemScrollOffset.toDouble(),
                        viewportHeight = viewportHeightPx,
                    )
                }
            }
        }

        BackHandler(enabled = queueRevealed) {
            scrollVideoStageToTop(coroutineScope, gridState, reduced, onCloseExternalQueue)
        }

        LazyVerticalGrid(
            columns = GridCells.Fixed(1),
            state = gridState,
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black)
                .semantics { testTag = "video-scroll-grid" },
        ) {
            item(key = "video-hero", span = { GridItemSpan(maxLineSpan) }) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(viewportHeightDp)
                        .statusBarsPadding()
                        .displayCutoutPadding(),
                ) {
                    // Portrait top bar: close, Canción | Vídeo switch, options
                    val topBarSwipe = if (!queueRevealed) {
                        Modifier.playerSwipe(down = true, onSwipe = dismiss, offset = swipeOffset)
                    } else {
                        Modifier
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .then(topBarSwipe)
                            .padding(horizontal = 8.dp, vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        StageIconButton(
                            icon = Icons.Default.KeyboardArrowDown,
                            label = strings.t("player.closeExpanded"),
                            onClick = dismiss,
                            iconSize = 28.dp,
                        )
                        PlaybackModeSwitch(
                            videoMode = true,
                            onSelectVideoMode = onSetVideoMode,
                        )
                        StageIconButton(
                            icon = Icons.Default.MoreVert,
                            label = strings.t("player.expandedSongOptions"),
                            onClick = actions,
                        )
                    }

                    // Vertically centered hero block: 16:9 video + metadata + controls (no dead black void)
                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxWidth(),
                        verticalArrangement = Arrangement.Center,
                    ) {
                        // Full-width 16:9 video frame
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .aspectRatio(16f / 9f)
                                .background(Color.Black)
                                .semantics { contentDescription = strings.t("player.videoPlayer") },
                            contentAlignment = Alignment.Center,
                        ) {
                            VideoSurfaceCanvas(
                                song = song,
                                videoReady = videoReady,
                                videoSize = videoSize,
                                loadedVideo = loadedVideo,
                                isResolving = isResolving,
                                videoFailed = videoFailed,
                                reduced = reduced,
                                strings = strings,
                                onTextureReady = onTextureReady,
                                onTextureReleased = onTextureReleased,
                                modifier = Modifier.fillMaxSize(),
                            )
                            if (!videoFailed && captionText.isNotBlank()) {
                                CaptionPill(
                                    text = captionText,
                                    modifier = Modifier
                                        .align(Alignment.BottomCenter)
                                        .padding(horizontal = 16.dp, vertical = 10.dp),
                                )
                            }
                            if (videoFailed) {
                                VideoFailureNotice(
                                    songId = song.id,
                                    text = strings.t("player.videoFailed"),
                                    alreadyAnnounced = failureAlreadyAnnounced,
                                    onAnnounced = onFailureAnnounced,
                                    modifier = Modifier
                                        .align(Alignment.BottomCenter)
                                        .padding(horizontal = 14.dp, vertical = 10.dp),
                                )
                            }
                        }

                        // Controls below the video
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 20.dp)
                                .padding(top = 16.dp),
                        ) {
                            // Title, artist, favorite
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column(Modifier.weight(1f).padding(end = 8.dp)) {
                                    val marquee = if (reduced) Modifier else Modifier.basicMarquee()
                                    Text(
                                        text = song.title,
                                        modifier = Modifier.fillMaxWidth().then(marquee),
                                        color = PlayerText,
                                        fontSize = 20.sp,
                                        lineHeight = 25.sp,
                                        fontWeight = FontWeight.Bold,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Text(
                                        text = song.artist,
                                        color = PlayerSecondaryText,
                                        fontSize = 14.sp,
                                        lineHeight = 18.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                val favLabel = strings.t(if (song.favorite) "player.unfavorite" else "player.favorite")
                                IconButton(
                                    onClick = { vm.favorite(song) },
                                    modifier = Modifier
                                        .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                                        .semantics { contentDescription = favLabel },
                                ) {
                                    MotionFavoriteIcon(
                                        favorite = song.favorite,
                                        activeTint = PlayerAccent,
                                        inactiveTint = PlayerText,
                                        modifier = Modifier.size(24.dp),
                                    )
                                }
                            }

                            // Progress Slider (48 dp touch height) + timestamps
                            VideoProgressBar(
                                vm = vm,
                                songId = song.id,
                                duration = state.duration,
                                strings = strings,
                                showTimestampsRow = true,
                            )

                            // Transport: Shuffle / Previous / Play-Pause / Next / Repeat
                            val effectiveShuffle = if (state.shuffleMode == ShuffleMode.Off && state.shuffle) {
                                ShuffleMode.Shuffle
                            } else {
                                state.shuffleMode
                            }
                            val shuffleActive = effectiveShuffle != ShuffleMode.Off
                            val shuffleIcon = if (effectiveShuffle == ShuffleMode.Smart) {
                                ShuffleSmartIcon
                            } else {
                                Icons.Default.Shuffle
                            }
                            val repeatActive = state.repeat != Player.REPEAT_MODE_OFF
                            val repeatIcon = if (state.repeat == Player.REPEAT_MODE_ONE) {
                                Icons.Default.RepeatOne
                            } else {
                                Icons.Default.Repeat
                            }

                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(top = 8.dp),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                StageToggleButton(
                                    icon = shuffleIcon,
                                    label = strings.t("player.shuffleControl"),
                                    stateDesc = shuffleStateDescription(strings, state),
                                    active = shuffleActive,
                                    onClick = vm::shuffle,
                                )
                                StageIconButton(
                                    icon = Icons.Default.SkipPrevious,
                                    label = strings.t("player.expandedPrevious"),
                                    onClick = vm::previous,
                                    iconSize = 34.dp,
                                )
                                val isPlayingOrBuffering = state.playing || state.buffering
                                Box(Modifier.size(64.dp), contentAlignment = Alignment.Center) {
                                    PlayLoadingRing(
                                        active = state.buffering,
                                        color = Color.White,
                                        modifier = Modifier.matchParentSize(),
                                        strokeWidth = 3.dp,
                                        outset = 4.dp,
                                    )
                                    FilledIconButton(
                                        onClick = vm::toggle,
                                        modifier = Modifier
                                            .matchParentSize()
                                            .semantics {
                                                contentDescription = strings.t(
                                                    if (isPlayingOrBuffering) "player.expandedPause" else "player.expandedPlay"
                                                )
                                            },
                                        shape = CircleShape,
                                        colors = IconButtonDefaults.filledIconButtonColors(
                                            containerColor = PlayerText,
                                            contentColor = Color.Black,
                                        ),
                                    ) {
                                        MotionPlayPauseIcon(
                                            playing = isPlayingOrBuffering,
                                            tint = Color.Black,
                                            modifier = Modifier.size(34.dp),
                                        )
                                    }
                                }
                                StageIconButton(
                                    icon = Icons.Default.SkipNext,
                                    label = strings.t("player.expandedNext"),
                                    onClick = vm::next,
                                    iconSize = 34.dp,
                                )
                                StageToggleButton(
                                    icon = repeatIcon,
                                    label = strings.t("player.expandedRepeat"),
                                    stateDesc = repeatStateDescription(strings, state.repeat),
                                    active = repeatActive,
                                    onClick = vm::repeat,
                                )
                            }

                            // Tools row: Captions (only when synced lyrics exist) / Queue switch / Fullscreen
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(top = 6.dp),
                                horizontalArrangement = Arrangement.SpaceEvenly,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                if (captionsAvailable) {
                                    StageToggleButton(
                                        icon = if (videoCaptions) Icons.Filled.ClosedCaption else Icons.Outlined.ClosedCaption,
                                        label = strings.t("player.captions"),
                                        stateDesc = strings.t(if (videoCaptions) "common.on" else "common.off"),
                                        active = videoCaptions,
                                        onClick = vm::toggleVideoCaptions,
                                        isSwitch = true,
                                    )
                                }
                                QueueSwitchButton(
                                    queueOpen = queueRevealed,
                                    strings = strings,
                                    onToggle = {
                                        toggleVideoQueueScroll(
                                            scope = coroutineScope,
                                            gridState = gridState,
                                            viewportHeightPx = viewportHeightPx,
                                            reduced = reduced,
                                            onAction = onCloseExternalQueue,
                                        )
                                    },
                                )
                                if (canFullscreen) {
                                    StageIconButton(
                                        icon = Icons.Default.Fullscreen,
                                        label = strings.t("player.fullscreen"),
                                        onClick = onEnterFullscreen,
                                    )
                                }
                            }
                        }
                    }

                    // Bottom chevron inviting the user to scroll up or tap to reveal the queue below
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .navigationBarsPadding()
                            .padding(bottom = 4.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        QueueChevronButton(
                            queueOpen = queueRevealed,
                            reduced = reduced,
                            strings = strings,
                            onClick = {
                                toggleVideoQueueScroll(
                                    scope = coroutineScope,
                                    gridState = gridState,
                                    viewportHeightPx = viewportHeightPx,
                                    reduced = reduced,
                                    onAction = onCloseExternalQueue,
                                )
                            },
                        )
                    }
                }
            }

            videoQueueSection(
                vm = vm,
                upcoming = upcoming,
                songsById = songsById,
                columns = 1,
                strings = strings,
                reduced = reduced,
                safeInsets = null,
                onScrollToTop = {
                    scrollVideoStageToTop(coroutineScope, gridState, reduced, onCloseExternalQueue)
                },
            )
        }
    }
}

@Composable
private fun ImmersiveLandscapeVideoStage(
    vm: OpenfyViewModel,
    song: Song,
    state: PlayerState,
    library: LibraryState,
    strings: OpenfyStrings,
    reduced: Boolean,
    talkBack: Boolean,
    videoReady: Boolean,
    videoSize: Pair<Int, Int>,
    loadedVideo: MusicVideoMatch?,
    isResolving: Boolean,
    videoFailed: Boolean,
    failureAlreadyAnnounced: Boolean,
    onFailureAnnounced: (String) -> Unit,
    captionsAvailable: Boolean,
    videoCaptions: Boolean,
    captionText: String,
    queueResolveActive: Boolean,
    onTextureReady: (TextureView) -> Unit,
    onTextureReleased: (TextureView) -> Unit,
    onCloseExternalQueue: () -> Unit,
    onSetVideoMode: (Boolean) -> Unit,
    onExitFullscreen: () -> Unit,
    dismiss: () -> Unit,
    actions: () -> Unit,
    upcomingIndices: List<Int>?,
    queueOccurrenceKeys: List<String>?,
    modifier: Modifier = Modifier,
) {
    val upcoming = rememberUpcomingVideoQueue(state, upcomingIndices, queueOccurrenceKeys)
    val songsById = remember(library.songs) { library.songs.associateBy { it.id } }
    val gridState = rememberLazyGridState()
    val coroutineScope = rememberCoroutineScope()
    val density = LocalDensity.current

    var idle by remember { mutableStateOf(false) }
    var wakeTick by remember { mutableIntStateOf(0) }

    fun wakeControls() {
        idle = false
        wakeTick++
    }

    val fadeSpec = if (reduced) snap<Float>() else tween<Float>(StageAnimMs)
    val safeInsets = WindowInsets.safeGestures.union(WindowInsets.displayCutout)

    BoxWithConstraints(modifier = modifier) {
        val viewportWidthDp = maxWidth
        val viewportHeightDp = maxHeight
        val viewportHeightPx = with(density) { viewportHeightDp.toPx() }.toDouble()
        val columns = remember(viewportWidthDp) { VideoScroll.gridColumns(viewportWidthDp.value.toDouble()) }

        ObserveVisibleQueueVideoResolution(
            vm = vm,
            gridState = gridState,
            upcoming = upcoming,
            songsById = songsById,
            columns = columns,
            active = queueResolveActive,
        )

        val queueRevealed by remember(gridState, viewportHeightPx) {
            derivedStateOf {
                if (gridState.firstVisibleItemIndex > 0) {
                    true
                } else {
                    VideoScroll.isRevealed(
                        scrollOffset = gridState.firstVisibleItemScrollOffset.toDouble(),
                        viewportHeight = viewportHeightPx,
                    )
                }
            }
        }

        // Wake controls whenever playing state, queue reveal state, TalkBack state, or user activity changes.
        LaunchedEffect(state.playing, queueRevealed, talkBack, wakeTick) {
            idle = false
            if (state.playing && !queueRevealed && !talkBack) {
                delay(MusicVideoSync.HIDE_CONTROLS_MS.toLong())
                idle = true
            }
        }

        val controlsHidden = !talkBack && MusicVideoSync.controlsHidden(
            overlay = true,
            idle = idle,
            playing = state.playing,
            queueOpen = queueRevealed,
        )

        BackHandler(enabled = queueRevealed) {
            wakeControls()
            scrollVideoStageToTop(coroutineScope, gridState, reduced, onCloseExternalQueue)
        }

        LazyVerticalGrid(
            columns = GridCells.Fixed(columns),
            state = gridState,
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black)
                .semantics { testTag = "video-scroll-grid" },
        ) {
            item(key = "video-hero", span = { GridItemSpan(maxLineSpan) }) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(viewportHeightDp),
                ) {
                    // Full-screen letterboxed video with single-tap toggle and explicit double-tap no-op.
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .pointerInput(state.playing, queueRevealed, talkBack, controlsHidden) {
                                detectTapGestures(
                                    onTap = {
                                        if (controlsHidden) {
                                            wakeControls()
                                        } else if (state.playing && !queueRevealed && !talkBack) {
                                            idle = true
                                        } else {
                                            wakeControls()
                                        }
                                    },
                                    onDoubleTap = {
                                        // Double-tap on the video surface intentionally does nothing.
                                    },
                                )
                            }
                            .semantics { contentDescription = strings.t("player.videoPlayer") },
                        contentAlignment = Alignment.Center,
                    ) {
                        VideoSurfaceCanvas(
                            song = song,
                            videoReady = videoReady,
                            videoSize = videoSize,
                            loadedVideo = loadedVideo,
                            isResolving = isResolving,
                            videoFailed = videoFailed,
                            reduced = reduced,
                            strings = strings,
                            onTextureReady = onTextureReady,
                                onTextureReleased = onTextureReleased,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }

                    // Floating controls + middle caption/failure region
                    Column(modifier = Modifier.fillMaxSize()) {
                        // Top floating bar with dark scrim (>= 0.62 under text/icons)
                        AnimatedVisibility(
                            visible = !controlsHidden,
                            enter = fadeIn(fadeSpec),
                            exit = fadeOut(fadeSpec),
                        ) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .background(
                                        Brush.verticalGradient(
                                            0f to Color.Black.copy(alpha = 0.78f),
                                            0.72f to Color.Black.copy(alpha = 0.62f),
                                            1f to Color.Transparent,
                                        )
                                    )
                                    .windowInsetsPadding(safeInsets.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
                                    .padding(horizontal = 12.dp, vertical = 6.dp),
                            ) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    StageIconButton(
                                        icon = Icons.Default.KeyboardArrowDown,
                                        label = strings.t("player.closeExpanded"),
                                        onClick = { wakeControls(); dismiss() },
                                        iconSize = 26.dp,
                                    )
                                    Column(Modifier.weight(1f)) {
                                        val marquee = if (reduced) Modifier else Modifier.basicMarquee()
                                        Text(
                                            text = song.title,
                                            modifier = Modifier.fillMaxWidth().then(marquee),
                                            color = PlayerText,
                                            fontSize = 15.sp,
                                            lineHeight = 19.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            text = song.artist,
                                            color = PlayerSecondaryText,
                                            fontSize = 12.sp,
                                            lineHeight = 16.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    PlaybackModeSwitch(
                                        videoMode = true,
                                        onSelectVideoMode = { enabled ->
                                            wakeControls()
                                            onSetVideoMode(enabled)
                                        },
                                    )
                                    StageIconButton(
                                        icon = Icons.Default.MoreVert,
                                        label = strings.t("player.expandedSongOptions"),
                                        onClick = { wakeControls(); actions() },
                                    )
                                }
                            }
                        }

                        // Flexible middle area for captions and failure notice
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .fillMaxWidth(),
                        ) {
                            if (!videoFailed && captionText.isNotBlank()) {
                                CaptionPill(
                                    text = captionText,
                                    modifier = Modifier
                                        .align(Alignment.BottomCenter)
                                        .windowInsetsPadding(safeInsets.only(WindowInsetsSides.Horizontal))
                                        .padding(
                                            start = 20.dp,
                                            end = 20.dp,
                                            bottom = if (controlsHidden) 20.dp else 8.dp,
                                        ),
                                )
                            }
                            if (videoFailed) {
                                VideoFailureNotice(
                                    songId = song.id,
                                    text = strings.t("player.videoFailed"),
                                    alreadyAnnounced = failureAlreadyAnnounced,
                                    onAnnounced = onFailureAnnounced,
                                    modifier = Modifier
                                        .align(Alignment.BottomCenter)
                                        .windowInsetsPadding(safeInsets.only(WindowInsetsSides.Horizontal))
                                        .padding(horizontal = 20.dp, vertical = 8.dp),
                                )
                            }
                        }

                        // Bottom floating bar with dark scrim (>= 0.62 under controls/text)
                        AnimatedVisibility(
                            visible = !controlsHidden,
                            enter = fadeIn(fadeSpec),
                            exit = fadeOut(fadeSpec),
                        ) {
                            val positionState by vm.position.collectAsStateWithLifecycle()
                            val repeatActive = state.repeat != Player.REPEAT_MODE_OFF
                            val repeatIcon = if (state.repeat == Player.REPEAT_MODE_ONE) {
                                Icons.Default.RepeatOne
                            } else {
                                Icons.Default.Repeat
                            }

                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .background(
                                        Brush.verticalGradient(
                                            0f to Color.Transparent,
                                            0.25f to Color.Black.copy(alpha = 0.64f),
                                            1f to Color.Black.copy(alpha = 0.84f),
                                        )
                                    )
                                    .windowInsetsPadding(safeInsets.only(WindowInsetsSides.Bottom + WindowInsetsSides.Horizontal))
                                    .padding(horizontal = 16.dp, vertical = 4.dp),
                            ) {
                                VideoProgressBar(
                                    vm = vm,
                                    songId = song.id,
                                    duration = state.duration,
                                    strings = strings,
                                    showTimestampsRow = false,
                                    onUserActivity = ::wakeControls,
                                )
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .horizontalScroll(rememberScrollState()),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    // Left transport + time readout
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(2.dp),
                                    ) {
                                        StageIconButton(
                                            icon = Icons.Default.SkipPrevious,
                                            label = strings.t("player.expandedPrevious"),
                                            onClick = { wakeControls(); vm.previous() },
                                            iconSize = 26.dp,
                                        )
                                        val isPlayingOrBuffering = state.playing || state.buffering
                                        IconButton(
                                            onClick = { wakeControls(); vm.toggle() },
                                            modifier = Modifier
                                                .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                                                .semantics {
                                                    contentDescription = strings.t(
                                                        if (isPlayingOrBuffering) "player.expandedPause" else "player.expandedPlay"
                                                    )
                                                },
                                        ) {
                                            Box(Modifier.size(38.dp), contentAlignment = Alignment.Center) {
                                                PlayLoadingRing(
                                                    active = state.buffering,
                                                    color = Color.White,
                                                    modifier = Modifier.matchParentSize(),
                                                    strokeWidth = 2.dp,
                                                    outset = 2.dp,
                                                )
                                                MotionPlayPauseIcon(
                                                    playing = isPlayingOrBuffering,
                                                    tint = PlayerText,
                                                    modifier = Modifier.size(30.dp),
                                                )
                                            }
                                        }
                                        StageIconButton(
                                            icon = Icons.Default.SkipNext,
                                            label = strings.t("player.expandedNext"),
                                            onClick = { wakeControls(); vm.next() },
                                            iconSize = 26.dp,
                                        )
                                        Text(
                                            text = "${playerTime(positionState)} / ${playerTime(state.duration)}",
                                            color = PlayerText,
                                            fontSize = 12.sp,
                                            fontWeight = FontWeight.Medium,
                                            maxLines = 1,
                                            modifier = Modifier.padding(horizontal = 6.dp),
                                        )
                                    }

                                    // Centered chevron button revealing the queue grid below
                                    QueueChevronButton(
                                        queueOpen = queueRevealed,
                                        reduced = reduced,
                                        strings = strings,
                                        onClick = {
                                            toggleVideoQueueScroll(
                                                scope = coroutineScope,
                                                gridState = gridState,
                                                viewportHeightPx = viewportHeightPx,
                                                reduced = reduced,
                                                onAction = {
                                                    wakeControls()
                                                    onCloseExternalQueue()
                                                },
                                            )
                                        },
                                    )

                                    // Right tools: Repeat / Captions / Queue switch / Favorite / Exit fullscreen
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(2.dp),
                                    ) {
                                        StageToggleButton(
                                            icon = repeatIcon,
                                            label = strings.t("player.expandedRepeat"),
                                            stateDesc = repeatStateDescription(strings, state.repeat),
                                            active = repeatActive,
                                            onClick = { wakeControls(); vm.repeat() },
                                        )
                                        if (captionsAvailable) {
                                            StageToggleButton(
                                                icon = if (videoCaptions) Icons.Filled.ClosedCaption else Icons.Outlined.ClosedCaption,
                                                label = strings.t("player.captions"),
                                                stateDesc = strings.t(if (videoCaptions) "common.on" else "common.off"),
                                                active = videoCaptions,
                                                onClick = { wakeControls(); vm.toggleVideoCaptions() },
                                                isSwitch = true,
                                            )
                                        }
                                        QueueSwitchButton(
                                            queueOpen = queueRevealed,
                                            strings = strings,
                                            onToggle = {
                                                toggleVideoQueueScroll(
                                                    scope = coroutineScope,
                                                    gridState = gridState,
                                                    viewportHeightPx = viewportHeightPx,
                                                    reduced = reduced,
                                                    onAction = {
                                                        wakeControls()
                                                        onCloseExternalQueue()
                                                    },
                                                )
                                            },
                                        )
                                        val favLabel = strings.t(if (song.favorite) "player.unfavorite" else "player.favorite")
                                        IconButton(
                                            onClick = { wakeControls(); vm.favorite(song) },
                                            modifier = Modifier
                                                .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                                                .semantics { contentDescription = favLabel },
                                        ) {
                                            MotionFavoriteIcon(
                                                favorite = song.favorite,
                                                activeTint = PlayerAccent,
                                                inactiveTint = PlayerText,
                                                modifier = Modifier.size(22.dp),
                                            )
                                        }
                                        StageIconButton(
                                            icon = Icons.Default.FullscreenExit,
                                            label = strings.t("player.exitFullscreen"),
                                            onClick = { wakeControls(); onExitFullscreen() },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            videoQueueSection(
                vm = vm,
                upcoming = upcoming,
                songsById = songsById,
                columns = columns,
                strings = strings,
                reduced = reduced,
                safeInsets = safeInsets,
                onScrollToTop = {
                    wakeControls()
                    scrollVideoStageToTop(coroutineScope, gridState, reduced, onCloseExternalQueue)
                },
            )
        }
    }
}

private fun LazyGridScope.videoQueueSection(
    vm: OpenfyViewModel,
    upcoming: List<VideoQueueOccurrence>,
    songsById: Map<String, Song>,
    columns: Int,
    strings: OpenfyStrings,
    reduced: Boolean,
    safeInsets: WindowInsets?,
    onScrollToTop: () -> Unit,
) {
    // Item 1: Dark surface header for the queue section
    item(key = "video-queue-header", span = { GridItemSpan(maxLineSpan) }) {
        val horizontalInsetsMod = if (safeInsets != null) {
            Modifier.windowInsetsPadding(safeInsets.only(WindowInsetsSides.Horizontal))
        } else {
            Modifier.displayCutoutPadding()
        }
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(QueueSurfaceBg)
                .semantics { testTag = "video-queue-header" },
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(1.dp)
                    .background(Color.White.copy(alpha = 0.08f)),
            )
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .then(horizontalInsetsMod)
                    .padding(start = 16.dp, end = 8.dp, top = 14.dp, bottom = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        text = strings.t("player.upNext"),
                        color = PlayerText,
                        fontSize = 17.sp,
                        lineHeight = 22.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (upcoming.isNotEmpty()) {
                        Text(
                            text = strings.tp("player.pendingSongs", upcoming.size),
                            color = PlayerSecondaryText,
                            fontSize = 12.sp,
                            lineHeight = 16.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                StageIconButton(
                    icon = Icons.Default.Close,
                    label = strings.t("player.closeQueue"),
                    onClick = onScrollToTop,
                    iconSize = 20.dp,
                )
            }
        }
    }

    if (upcoming.isEmpty()) {
        item(key = "video-queue-empty", span = { GridItemSpan(maxLineSpan) }) {
            val horizontalInsetsMod = if (safeInsets != null) {
                Modifier.windowInsetsPadding(safeInsets.only(WindowInsetsSides.Horizontal))
            } else {
                Modifier.displayCutoutPadding()
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(QueueSurfaceBg)
                    .then(horizontalInsetsMod)
                    .padding(horizontal = 16.dp, vertical = 24.dp),
            ) {
                Text(
                    text = strings.t("player.queueEmptyHint"),
                    color = PlayerSecondaryText,
                    fontSize = 14.sp,
                    lineHeight = 20.sp,
                )
            }
        }
    } else {
        itemsIndexed(
            items = upcoming,
            key = { _, row -> row.key },
            contentType = { _, _ -> "video-queue-card" },
        ) { idx, row ->
            val col = idx % columns
            val isFirstCol = col == 0
            val isLastCol = col == columns - 1
            val sideInsetsMod = when {
                safeInsets != null && isFirstCol && isLastCol ->
                    Modifier.windowInsetsPadding(safeInsets.only(WindowInsetsSides.Horizontal))
                safeInsets != null && isFirstCol ->
                    Modifier.windowInsetsPadding(safeInsets.only(WindowInsetsSides.Start))
                safeInsets != null && isLastCol ->
                    Modifier.windowInsetsPadding(safeInsets.only(WindowInsetsSides.End))
                safeInsets == null -> Modifier.displayCutoutPadding()
                else -> Modifier
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(QueueSurfaceBg)
                    .then(sideInsetsMod)
                    .padding(
                        start = if (isFirstCol) 16.dp else 6.dp,
                        end = if (isLastCol) 16.dp else 6.dp,
                        bottom = 16.dp,
                    ),
            ) {
                VideoQueueCard(
                    vm = vm,
                    row = row,
                    song = songsById[row.id],
                    previousIndex = upcoming.getOrNull(idx - 1)?.index,
                    nextIndex = upcoming.getOrNull(idx + 1)?.index,
                    strings = strings,
                    reduced = reduced,
                    onSelect = {
                        vm.jump(row.index)
                        onScrollToTop()
                    },
                )
            }
        }
    }

    // Bottom safe padding so the last row clears the system navigation bar
    item(key = "video-queue-bottom-spacer", span = { GridItemSpan(maxLineSpan) }) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .background(QueueSurfaceBg)
                .navigationBarsPadding()
                .height(24.dp),
        )
    }
}

@Composable
private fun VideoQueueCard(
    vm: OpenfyViewModel,
    row: VideoQueueOccurrence,
    song: Song?,
    previousIndex: Int?,
    nextIndex: Int?,
    strings: OpenfyStrings,
    reduced: Boolean,
    onSelect: () -> Unit,
) {
    val context = LocalContext.current
    val songVideoId = remember(song?.id, song?.source) {
        song?.takeIf { it.source == "youtube" }?.id?.removePrefix("youtube:")?.takeIf { it.isNotBlank() }
    }
    val videoType = remember(song?.id, song?.metadata) {
        VideoModeStore.videoTypeOf(song)
    }
    val artworkIsVideoThumbnail = remember(song?.artwork) {
        isVideoThumbnailArtwork(song?.artwork)
    }
    val initialCardState = remember(song?.id, song?.source, videoType, songVideoId, artworkIsVideoThumbnail) {
        MusicVideoSync.queueCardState(
            source = song?.source,
            videoType = videoType,
            songVideoId = songVideoId,
            artworkIsVideoThumbnail = artworkIsVideoThumbnail,
            resolved = VideoModeStore.isResolvedVideoId(songVideoId),
            matchVideoId = VideoModeStore.rawMatchVideoId(songVideoId),
            failedVideoIds = VideoModeStore.failedVideoIds.value,
        )
    }
    val cardState by remember(song?.id, song?.source, videoType, songVideoId, artworkIsVideoThumbnail) {
        combine(
            vm.resolvedVideoIds,
            VideoModeStore.resolving,
            VideoModeStore.failedVideoIds,
        ) { _, _, failed ->
            MusicVideoSync.queueCardState(
                source = song?.source,
                videoType = videoType,
                songVideoId = songVideoId,
                artworkIsVideoThumbnail = artworkIsVideoThumbnail,
                resolved = VideoModeStore.isResolvedVideoId(songVideoId),
                matchVideoId = VideoModeStore.rawMatchVideoId(songVideoId),
                failedVideoIds = failed,
            )
        }.distinctUntilChanged()
    }.collectAsStateWithLifecycle(initialValue = initialCardState)
    val videoThumbUrl = remember(cardState) {
        if (cardState.kind == QueueCardKind.Video && !cardState.videoId.isNullOrBlank()) {
            "https://i.ytimg.com/vi/${cardState.videoId}/hqdefault.jpg"
        } else {
            null
        }
    }
    val titleText = song?.title?.takeIf { it.isNotBlank() } ?: strings.t("player.modeSong")
    val artistText = song?.artist.orEmpty()
    val durationMs = song?.duration ?: 0L
    var menuExpanded by remember { mutableStateOf(false) }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .clickable(
                onClickLabel = strings.t("player.listenItem", "title" to titleText),
                onClick = onSelect,
            )
            .semantics { testTag = "video-queue-card-${row.index}" },
    ) {
        // 16:9 media frame: either YouTube video thumbnail or "Solo audio" fallback
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(16f / 9f)
                .clip(RoundedCornerShape(12.dp))
                .background(PlayerSurface),
            contentAlignment = Alignment.Center,
        ) {
            val fullBleedArtworkUrl = videoThumbUrl ?: song?.artwork?.takeIf { artworkIsVideoThumbnail && it.isNotBlank() }
            if (fullBleedArtworkUrl != null) {
                var thumbFallback by remember(fullBleedArtworkUrl) { mutableStateOf<String?>(null) }
                val activeUrl = thumbFallback ?: fullBleedArtworkUrl
                val model = remember(context, activeUrl, reduced) {
                    ImageRequest.Builder(context)
                        .data(activeUrl)
                        .crossfade(if (reduced) 0 else 180)
                        .build()
                }
                AsyncImage(
                    model = model,
                    contentDescription = null,
                    modifier = Modifier.fillMaxSize(),
                    contentScale = ContentScale.Crop,
                    onError = {
                        if (thumbFallback == null) {
                            thumbFallback = ArtworkUrls.fallback(activeUrl)?.takeUnless { it == activeUrl }
                        }
                    },
                )
            } else {
                // "Solo audio" fallback inside the exact same 16:9 frame
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(
                            Brush.linearGradient(
                                listOf(
                                    PlayerAccent.copy(alpha = 0.22f),
                                    PlayerSurface,
                                    Color(0xFF0A0A0D),
                                )
                            )
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    Cover(
                        source = song?.artwork,
                        modifier = Modifier
                            .fillMaxHeight(0.74f)
                            .aspectRatio(1f)
                            .clip(RoundedCornerShape(8.dp)),
                        size = 96.dp,
                        background = PlayerSurface,
                    )
                }
            }

            // Subtle top-left "Solo audio" badge only for definitively audio-only cards
            if (cardState.kind == QueueCardKind.Audio) {
                Row(
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .padding(8.dp)
                        .clip(RoundedCornerShape(6.dp))
                        .background(Color.Black.copy(alpha = 0.72f))
                        .padding(horizontal = 7.dp, vertical = 3.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Icon(
                        imageVector = Icons.Default.MusicNote,
                        contentDescription = null,
                        tint = PlayerText,
                        modifier = Modifier.size(12.dp),
                    )
                    Text(
                        text = strings.t("player.audioOnly"),
                        color = PlayerText,
                        fontSize = 11.sp,
                        lineHeight = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                    )
                }
            }

            // Duration pill at bottom-right
            if (durationMs > 0L) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(8.dp)
                        .clip(RoundedCornerShape(6.dp))
                        .background(Color.Black.copy(alpha = 0.78f))
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                ) {
                    Text(
                        text = playerTime(durationMs),
                        color = PlayerText,
                        fontSize = 11.sp,
                        lineHeight = 14.sp,
                        fontWeight = FontWeight.Medium,
                        maxLines = 1,
                    )
                }
            }
        }

        // Metadata row + overflow menu below the 16:9 frame
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 6.dp),
            verticalAlignment = Alignment.Top,
        ) {
            Column(
                modifier = Modifier
                    .weight(1f)
                    .padding(end = 4.dp),
            ) {
                Text(
                    text = titleText,
                    color = PlayerText,
                    fontSize = 14.sp,
                    lineHeight = 18.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                if (artistText.isNotBlank()) {
                    Text(
                        text = artistText,
                        color = PlayerSecondaryText,
                        fontSize = 12.sp,
                        lineHeight = 16.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            Box {
                IconButton(
                    onClick = { menuExpanded = true },
                    modifier = Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp),
                ) {
                    Icon(
                        imageVector = Icons.Default.MoreVert,
                        contentDescription = strings.t("player.itemOptions", "title" to titleText),
                        tint = PlayerSecondaryText,
                        modifier = Modifier.size(20.dp),
                    )
                }
                DropdownMenu(
                    expanded = menuExpanded,
                    onDismissRequest = { menuExpanded = false },
                ) {
                    DropdownMenuItem(
                        text = { Text(strings.t("player.moveUp")) },
                        enabled = previousIndex != null,
                        onClick = {
                            menuExpanded = false
                            previousIndex?.let { vm.moveQueue(row.index, it) }
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(strings.t("player.moveDown")) },
                        enabled = nextIndex != null,
                        onClick = {
                            menuExpanded = false
                            nextIndex?.let { vm.moveQueue(row.index, it) }
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(strings.t("player.removeFromQueue")) },
                        onClick = {
                            menuExpanded = false
                            vm.removeQueue(row.index)
                        },
                    )
                }
            }
        }
    }
}

@Composable
private fun VideoSurfaceCanvas(
    song: Song,
    videoReady: Boolean,
    videoSize: Pair<Int, Int>,
    loadedVideo: MusicVideoMatch?,
    isResolving: Boolean,
    videoFailed: Boolean,
    reduced: Boolean,
    strings: OpenfyStrings,
    onTextureReady: (TextureView) -> Unit,
    onTextureReleased: (TextureView) -> Unit,
    modifier: Modifier = Modifier,
) {
    val showVideo = !videoFailed && loadedVideo != null && videoReady
    val videoAlpha by animateFloatAsState(
        targetValue = if (showVideo) 1f else 0f,
        animationSpec = if (reduced) snap() else tween(StageAnimMs),
        label = "musicVideoAlpha",
    )

    Box(modifier = modifier.background(Color.Black), contentAlignment = Alignment.Center) {
        // Keep the TextureView mounted while video mode is active so the service can render the first frame;
        // hide it completely on videoFailed so only cover art + notice are shown on black.
        if (!videoFailed) {
            AndroidView(
                factory = { context ->
                    MusicVideoSurfaceView(context).also { view ->
                        onTextureReady(view.texture)
                    }
                },
                update = { view ->
                    view.updateVideoSize(videoSize.first, videoSize.second)
                },
                onRelease = { view ->
                    onTextureReleased(view.texture)
                },
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer { alpha = videoAlpha },
            )
        }

        // Cover poster shown while video is not ready or after definitive failure
        if (!showVideo) {
            BoxWithConstraints(
                modifier = Modifier.fillMaxSize(),
                contentAlignment = Alignment.Center,
            ) {
                val side = (minOf(maxWidth, maxHeight) * if (videoFailed) 0.74f else 0.82f)
                    .coerceIn(96.dp, 260.dp)
                Cover(
                    source = song.artwork,
                    modifier = Modifier
                        .size(side)
                        .clip(RoundedCornerShape(Radii.card)),
                    size = side,
                    background = PlayerSurface,
                )
            }
        }

        // Loading indicator while resolving or waiting for first frame
        if (!videoFailed && !videoReady && (isResolving || loadedVideo != null)) {
            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(CaptionPillBackground)
                    .padding(horizontal = 14.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                CircularProgressIndicator(
                    modifier = Modifier.size(18.dp),
                    color = PlayerText,
                    strokeWidth = 2.dp,
                )
                if (isResolving) {
                    Text(
                        text = strings.t("player.videoLoading"),
                        color = PlayerText,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Medium,
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

/**
 * Container hosting a [TextureView] letterboxed inside its bounds using [videoWidth] x [videoHeight]
 * (scale-to-fit, centered on black, never cropping the video).
 */
private class MusicVideoSurfaceView(context: Context) : FrameLayout(context) {
    val texture = TextureView(context)
    private var videoWidth = 0
    private var videoHeight = 0

    init {
        isClickable = false
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        texture.isOpaque = false
        texture.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        addView(texture, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
    }

    fun updateVideoSize(width: Int, height: Int) {
        if (videoWidth == width && videoHeight == height) return
        videoWidth = width
        videoHeight = height
        requestLayout()
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        val containerW = (right - left).coerceAtLeast(0)
        val containerH = (bottom - top).coerceAtLeast(0)
        if (containerW == 0 || containerH == 0) return

        val aspect = if (videoWidth > 0 && videoHeight > 0) {
            videoWidth.toFloat() / videoHeight.toFloat()
        } else {
            16f / 9f
        }
        val containerAspect = containerW.toFloat() / containerH.toFloat()
        val targetW: Int
        val targetH: Int
        if (aspect > containerAspect) {
            targetW = containerW
            targetH = (containerW / aspect).roundToInt().coerceIn(1, containerH)
        } else {
            targetH = containerH
            targetW = (containerH * aspect).roundToInt().coerceIn(1, containerW)
        }
        val childLeft = (containerW - targetW) / 2
        val childTop = (containerH - targetH) / 2
        texture.measure(
            MeasureSpec.makeMeasureSpec(targetW, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(targetH, MeasureSpec.EXACTLY),
        )
        texture.layout(childLeft, childTop, childLeft + targetW, childTop + targetH)
    }
}

@Composable
private fun CaptionPill(text: String, modifier: Modifier = Modifier) {
    Box(
        modifier = modifier
            .clearAndSetSemantics { }
            .clip(RoundedCornerShape(8.dp))
            .background(CaptionPillBackground)
            .padding(horizontal = 12.dp, vertical = 6.dp),
    ) {
        Text(
            text = text,
            color = PlayerText,
            fontSize = 14.sp,
            lineHeight = 19.sp,
            fontWeight = FontWeight.Medium,
            textAlign = TextAlign.Center,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun VideoFailureNotice(
    songId: String,
    text: String,
    alreadyAnnounced: Boolean,
    onAnnounced: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    key(songId) {
        val announceLive = remember(songId) { !alreadyAnnounced }
        LaunchedEffect(songId, announceLive) {
            if (announceLive) {
                onAnnounced(songId)
            }
        }
        Row(
            modifier = modifier
                .clip(RoundedCornerShape(12.dp))
                .background(StageNoticeBackground)
                .border(1.dp, Color.White.copy(alpha = 0.22f), RoundedCornerShape(12.dp))
                .padding(horizontal = 14.dp, vertical = 10.dp)
                .semantics(mergeDescendants = true) {
                    if (announceLive) {
                        liveRegion = LiveRegionMode.Polite
                    }
                    testTag = "video-failure-notice"
                },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(
                imageVector = Icons.Outlined.ErrorOutline,
                contentDescription = null,
                tint = PlayerText,
                modifier = Modifier.size(18.dp),
            )
            Text(
                text = text,
                color = PlayerText,
                fontSize = 13.sp,
                lineHeight = 17.sp,
                fontWeight = FontWeight.Medium,
            )
        }
    }
}

@Composable
private fun VideoProgressBar(
    vm: OpenfyViewModel,
    songId: String,
    duration: Long,
    strings: OpenfyStrings,
    showTimestampsRow: Boolean,
    onUserActivity: (() -> Unit)? = null,
) {
    val position by vm.position.collectAsStateWithLifecycle()
    val end = duration.coerceAtLeast(1L).toFloat()
    var provisional by remember(songId) { mutableStateOf<Float?>(null) }
    val shown = (provisional ?: position.toFloat()).coerceIn(0f, end)
    val seekLabel = strings.t("player.expandedSeek")
    val seekValueText = strings.t(
        "player.seekValue",
        "current" to playerTime(shown.roundToLong()),
        "total" to playerTime(duration),
    )

    Column(Modifier.fillMaxWidth()) {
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
            colors = SliderDefaults.colors(
                thumbColor = PlayerText,
                activeTrackColor = PlayerText,
                inactiveTrackColor = PlayerProgressTrack.copy(alpha = 0.65f),
            ),
            modifier = Modifier
                .fillMaxWidth()
                .height(48.dp)
                .semantics {
                    contentDescription = seekLabel
                    stateDescription = seekValueText
                },
        )
        if (showTimestampsRow) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = playerTime(shown.roundToLong()),
                    color = PlayerSecondaryText,
                    fontSize = 11.sp,
                    lineHeight = 14.sp,
                )
                Text(
                    text = playerTime(duration),
                    color = PlayerSecondaryText,
                    fontSize = 11.sp,
                    lineHeight = 14.sp,
                )
            }
        }
    }
}

@Composable
private fun StageIconButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    tint: Color = PlayerText,
    iconSize: Dp = 24.dp,
    modifier: Modifier = Modifier,
) {
    IconButton(
        onClick = onClick,
        modifier = modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp),
    ) {
        Icon(
            imageVector = icon,
            contentDescription = label,
            tint = tint,
            modifier = Modifier.size(iconSize),
        )
    }
}

@Composable
private fun StageToggleButton(
    icon: ImageVector,
    label: String,
    stateDesc: String,
    active: Boolean,
    onClick: () -> Unit,
    isSwitch: Boolean = false,
) {
    val reduced = LocalReducedMotion.current
    val motionUi = LocalMotionUiConfig.current
    val view = LocalView.current
    val colorSpec = if (reduced) snap<Color>() else tween<Color>(StageAnimMs)
    val tint by animateColorAsState(if (active) PlayerAccent else PlayerText, colorSpec, label = "stageToggleTint")

    if (isSwitch) {
        Box(
            modifier = Modifier
                .minimumInteractiveComponentSize()
                .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                .clip(CircleShape)
                .toggleable(
                    value = active,
                    role = Role.Switch,
                    onValueChange = {
                        MotionHaptics.tick(view, motionUi)
                        onClick()
                    },
                )
                .semantics {
                    contentDescription = label
                    stateDescription = stateDesc
                },
            contentAlignment = Alignment.Center,
        ) {
            StageToggleIconContent(icon = icon, contentDescription = null, tint = tint, active = active)
        }
    } else {
        IconButton(
            onClick = {
                MotionHaptics.tick(view, motionUi)
                onClick()
            },
            modifier = Modifier
                .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                .semantics { stateDescription = stateDesc },
        ) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                StageToggleIconContent(icon = icon, contentDescription = label, tint = tint, active = active)
            }
        }
    }
}

@Composable
private fun BoxScope.StageToggleIconContent(
    icon: ImageVector,
    contentDescription: String?,
    tint: Color,
    active: Boolean,
) {
    Icon(
        imageVector = icon,
        contentDescription = contentDescription,
        tint = tint,
        modifier = Modifier.size(22.dp),
    )
    if (active) {
        Box(
            Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = 4.dp)
                .size(4.dp)
                .background(PlayerAccent, CircleShape)
        )
    }
}

/**
 * Queue button modeled as a semantic Switch (`Modifier.toggleable(role = Role.Switch)`)
 * with fixed label `player.expandedQueue` and dynamic `stateDescription`.
 */
@Composable
private fun QueueSwitchButton(
    queueOpen: Boolean,
    strings: OpenfyStrings,
    onToggle: () -> Unit,
) {
    StageToggleButton(
        icon = Icons.AutoMirrored.Filled.QueueMusic,
        label = strings.t("player.expandedQueue"),
        stateDesc = strings.t(if (queueOpen) "common.on" else "common.off"),
        active = queueOpen,
        onClick = onToggle,
        isSwitch = true,
    )
}

@Composable
private fun QueueChevronButton(
    queueOpen: Boolean,
    reduced: Boolean,
    strings: OpenfyStrings,
    onClick: () -> Unit,
) {
    val label = strings.t("player.showUpcoming")
    val stateText = strings.t(if (queueOpen) "common.expanded" else "common.collapsed")
    val rotation by animateFloatAsState(
        targetValue = if (queueOpen) 180f else 0f,
        animationSpec = if (reduced) snap() else tween(StageAnimMs),
        label = "queueChevronRotation",
    )
    IconButton(
        onClick = onClick,
        modifier = Modifier
            .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
            .semantics {
                contentDescription = label
                stateDescription = stateText
                if (queueOpen) {
                    collapse {
                        onClick()
                        true
                    }
                } else {
                    expand {
                        onClick()
                        true
                    }
                }
            },
    ) {
        Icon(
            imageVector = Icons.Default.KeyboardArrowUp,
            contentDescription = null,
            tint = PlayerText,
            modifier = Modifier
                .size(24.dp)
                .graphicsLayer { rotationZ = rotation },
        )
    }
}

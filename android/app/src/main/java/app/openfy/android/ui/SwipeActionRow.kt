package app.openfy.android.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.HeartBroken
import androidx.compose.material.icons.filled.RemoveCircleOutline
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import app.openfy.android.data.Song
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.sign

internal sealed interface SongSwipeLeft {
    data class Favorite(val toggle: (Song) -> Unit) : SongSwipeLeft
    data class RemoveFromPlaylist(val remove: (Song) -> Unit) : SongSwipeLeft
}

@Immutable
internal data class SongSwipe(
    val onQueue: (Song) -> Unit,
    val leading: SongSwipeLeft,
)

internal enum class SwipeDirection {
    None,
    Queue,
    Secondary,
}

internal const val SwipeThresholdRatio = 0.30f
internal const val SwipeMaxDragThresholdMultiplier = 1.35f

/**
 * Background sweep fill alphas behind the stationary row content.
 *
 * `SongRow` renders its own title and subtitle colours without an external colour-override hook,
 * so the armed fill stays at 0.22f to keep both primary (`text`) and secondary (`textMuted`)
 * contrast >= 4.5:1 across Classic, Glass, Clay, Minimal, and Material 3 light/dark (including
 * Material 3 error).
 */
internal const val SwipeMutedFillAlpha = 0.12f
internal const val SwipeArmedFillAlpha = 0.22f
internal const val SwipeChipMutedTintAlpha = 0.18f
internal const val SwipeChipBorderAlpha = 0.35f
internal const val SwipeChipVisibleProgress = 0.12f
internal const val SwipeChipEntranceInitialScale = 0.88f
internal const val SwipeChipArmedScale = 1.04f
internal const val SwipeFadeOutMs = 160
internal const val SwipeReducedFadeOutMs = 80
internal val SwipeMaxThresholdDp = 96.dp
internal val SwipeRowStartPrefixDp = 88.dp
internal val SwipeChipTextSafeGapDp = 12.dp
internal val SwipeMinTrailingSlotDp = 48.dp

/**
 * Computes the swipe activation threshold in pixels: `min(96.dp, 30% of row width)`.
 */
internal fun swipeThresholdPx(rowWidthPx: Float, maxThresholdPx: Float): Float {
    val safeMax = maxThresholdPx.coerceAtLeast(1f)
    if (rowWidthPx <= 0f) return safeMax
    return minOf(safeMax, rowWidthPx * SwipeThresholdRatio).coerceAtLeast(1f)
}

/**
 * Computes normalized swipe progress in `[0f, 1f]` from raw finger displacement and threshold.
 */
internal fun swipeProgress(dragPx: Float, thresholdPx: Float): Float {
    val safeThreshold = thresholdPx.coerceAtLeast(1f)
    return (abs(dragPx) / safeThreshold).coerceIn(0f, 1f)
}

/**
 * Resolves the active swipe direction from horizontal drag displacement, mirroring for RTL layouts.
 * In LTR, positive X (right swipe) triggers Queue; negative X triggers Secondary.
 * In RTL, negative X (left swipe) triggers Queue; positive X triggers Secondary.
 */
internal fun swipeDirectionForOffset(visualOffsetPx: Float, isRtl: Boolean): SwipeDirection {
    val logical = if (isRtl) -visualOffsetPx else visualOffsetPx
    return when {
        logical > 0.5f -> SwipeDirection.Queue
        logical < -0.5f -> SwipeDirection.Secondary
        else -> SwipeDirection.None
    }
}

/**
 * Resolves the triggered direction when the swipe displacement reaches or exceeds [thresholdPx].
 */
internal fun swipeCrossedDirection(
    visualOffsetPx: Float,
    thresholdPx: Float,
    isRtl: Boolean,
): SwipeDirection {
    if (abs(visualOffsetPx) < thresholdPx) return SwipeDirection.None
    return swipeDirectionForOffset(visualOffsetPx, isRtl)
}

/**
 * Returns `true` once horizontal swipe progress is large enough to display the opaque trailing
 * action chip without flickering on tiny drags.
 */
internal fun swipeChipVisible(progress: Float): Boolean =
    progress >= SwipeChipVisibleProgress

/**
 * Computes the maximum width available at the trailing end of the row for the action chip
 * without overlapping the measured title/subtitle text.
 */
internal fun swipeChipAvailableWidthPx(
    rowWidthPx: Float,
    contentTextEndPx: Float,
    minTrailingSlotPx: Float,
): Float {
    if (rowWidthPx <= 0f) return minTrailingSlotPx.coerceAtLeast(0f)
    val freeAfterText = (rowWidthPx - contentTextEndPx).coerceAtLeast(0f)
    return maxOf(minTrailingSlotPx.coerceAtLeast(0f), freeAfterText).coerceAtMost(rowWidthPx)
}

/**
 * Returns `true` when the full icon + label chip fits inside the non-overlapping trailing space.
 * Otherwise the chip falls back to icon-only so the label is never truncated and never covers text.
 */
internal fun swipeChipShowsLabel(
    fullChipWidthPx: Float,
    availableChipWidthPx: Float,
): Boolean = fullChipWidthPx > 0f && fullChipWidthPx <= availableChipWidthPx

/**
 * Pure state machine for tracking threshold crossings during a swipe drag so haptic feedback
 * fires once per crossing into an active threshold zone.
 */
internal class SwipeThresholdTracker {
    var crossed: SwipeDirection = SwipeDirection.None
        private set

    /**
     * Updates the crossed direction and returns `true` when the gesture newly crosses into a
     * non-None direction threshold.
     */
    fun update(nextCrossed: SwipeDirection): Boolean {
        val didCross = nextCrossed != SwipeDirection.None && nextCrossed != crossed
        crossed = nextCrossed
        return didCross
    }

    fun reset() {
        crossed = SwipeDirection.None
    }
}

@Immutable
private data class LatchedSwipeVisual(
    val direction: SwipeDirection,
    val label: String,
    val icon: ImageVector,
    val isDestructive: Boolean,
)

/**
 * Wraps a song row with horizontal swipe gestures (start-side queue, end-side favourite or
 * remove-from-playlist) and equivalent TalkBack custom accessibility actions.
 *
 * The foreground [content] never translates, scales, or resizes: artwork, title, and subtitle stay
 * stationary throughout the gesture. Visual feedback is rendered as a colour sweep behind the row
 * growing from the edge the finger moves away from, paired with a trailing action chip that covers
 * the row's trailing controls without overlapping the title.
 */
@Composable
internal fun SwipeActionRow(
    song: Song,
    swipe: SongSwipe,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    isTinted: Boolean = false,
    content: @Composable () -> Unit,
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val isMinimal = OpenfyTheme.isMinimal
    val isClay = OpenfyTheme.isClay
    val isMaterial = LocalOpenfyMaterial.current
    val reducedMotion = LocalReducedMotion.current
    val motionConfig = LocalMotionUiConfig.current
    val isRtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val density = LocalDensity.current
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val textMeasurer = rememberTextMeasurer()

    val currentSong by rememberUpdatedState(song)
    val currentSwipe by rememberUpdatedState(swipe)
    val currentMotion by rememberUpdatedState(motionConfig)
    val currentReduced by rememberUpdatedState(reducedMotion)

    val maxThresholdPx = with(density) { SwipeMaxThresholdDp.toPx() }
    var rowWidthPx by remember { mutableFloatStateOf(0f) }
    var dragPx by remember { mutableFloatStateOf(0f) }
    var swiping by remember { mutableStateOf(false) }
    var latchedVisual by remember { mutableStateOf<LatchedSwipeVisual?>(null) }
    val overlayAlphaAnim = remember { Animatable(0f) }
    var settleJob by remember { mutableStateOf<Job?>(null) }

    val queueLabel = strings.t("player.addToQueue")
    val secondaryLabel = when (swipe.leading) {
        is SongSwipeLeft.Favorite -> {
            if (song.favorite) strings.t("player.unfavorite") else strings.t("player.favorite")
        }
        is SongSwipeLeft.RemoveFromPlaylist -> strings.t("player.removeFromPlaylist")
    }
    val currentQueueLabel by rememberUpdatedState(queueLabel)
    val currentSecondaryLabel by rememberUpdatedState(secondaryLabel)

    val thresholdPx = swipeThresholdPx(rowWidthPx, maxThresholdPx)
    val liveDirection = swipeDirectionForOffset(dragPx, isRtl)
    val activeDirection = latchedVisual?.direction ?: liveDirection
    val progress = swipeProgress(dragPx, thresholdPx)
    val thresholdReached = swipeCrossedDirection(dragPx, thresholdPx, isRtl) != SwipeDirection.None
    val overlayAlpha = overlayAlphaAnim.value
    val showOverlay = progress > 0f && overlayAlpha > 0.001f && activeDirection != SwipeDirection.None
    val showChip = showOverlay && swipeChipVisible(progress)
    val contentMotionConfig = remember(motionConfig, swiping) {
        if (swiping) motionConfig.copy(userEnabled = false) else motionConfig
    }

    val actionShape = if (isMinimal) RectangleShape else RoundedCornerShape(Radii.row)
    val chipShape = if (isMinimal) RectangleShape else CircleShape
    val isDestructive = latchedVisual?.isDestructive
        ?: (activeDirection == SwipeDirection.Secondary && swipe.leading is SongSwipeLeft.RemoveFromPlaylist)

    val solidFill = if (isDestructive && isMaterial) {
        MaterialTheme.colorScheme.error
    } else {
        colors.accent
    }
    val solidContent = if (isDestructive && isMaterial) {
        MaterialTheme.colorScheme.onError
    } else {
        colors.onAccent
    }
    val sweepMutedFill = solidFill.copy(alpha = SwipeMutedFillAlpha)
    val sweepArmedFill = solidFill.copy(alpha = SwipeArmedFillAlpha)

    val opaqueBackground = colors.bg.copy(alpha = 1f)
    val chipSurfaceBase = (if (isTinted) colors.scrim else colors.surface).compositeOver(opaqueBackground)
    val chipMutedFill = solidFill.copy(alpha = SwipeChipMutedTintAlpha).compositeOver(chipSurfaceBase)
    val chipMutedContent = if (isTinted) TintedPageText else colors.text

    val sweepColor by animateColorAsState(
        targetValue = if (thresholdReached) sweepArmedFill else sweepMutedFill,
        animationSpec = if (reducedMotion) snap() else tween(durationMillis = 120),
        label = "swipeSweepColor",
    )
    val chipContainerColor by animateColorAsState(
        targetValue = if (thresholdReached) solidFill else chipMutedFill,
        animationSpec = if (reducedMotion) snap() else tween(durationMillis = 120),
        label = "swipeChipContainer",
    )
    val chipContentColor by animateColorAsState(
        targetValue = if (thresholdReached) solidContent else chipMutedContent,
        animationSpec = if (reducedMotion) snap() else tween(durationMillis = 120),
        label = "swipeChipContent",
    )
    val chipEntranceScale by animateFloatAsState(
        targetValue = if (showChip || reducedMotion) 1f else SwipeChipEntranceInitialScale,
        animationSpec = if (reducedMotion || !showChip) {
            snap()
        } else {
            spring(
                dampingRatio = 0.75f,
                stiffness = Spring.StiffnessMediumLow,
            )
        },
        label = "swipeChipEntranceScale",
    )
    val chipArmedScale by animateFloatAsState(
        targetValue = if (thresholdReached && !reducedMotion) SwipeChipArmedScale else 1f,
        animationSpec = if (reducedMotion) snap() else spring(
            dampingRatio = 0.7f,
            stiffness = Spring.StiffnessMedium,
        ),
        label = "swipeChipArmedScale",
    )

    fun resolveIcon(direction: SwipeDirection, targetSong: Song, targetSwipe: SongSwipe): ImageVector =
        when (direction) {
            SwipeDirection.Queue -> Icons.AutoMirrored.Filled.QueueMusic
            SwipeDirection.Secondary -> when (targetSwipe.leading) {
                is SongSwipeLeft.Favorite -> {
                    if (targetSong.favorite) Icons.Default.HeartBroken else Icons.Default.Favorite
                }
                is SongSwipeLeft.RemoveFromPlaylist -> Icons.Default.RemoveCircleOutline
            }
            SwipeDirection.None -> Icons.AutoMirrored.Filled.QueueMusic
        }

    val gestureModifier = if (enabled) {
        Modifier.pointerInput(enabled, isRtl, maxThresholdPx) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                val touchSlop = viewConfiguration.touchSlop
                var totalDx = 0f
                var totalDy = 0f
                var dragging = false

                while (true) {
                    val event = awaitPointerEvent()
                    val change = event.changes.firstOrNull { it.id == down.id } ?: return@awaitEachGesture
                    if (!change.pressed) return@awaitEachGesture
                    if (change.isConsumed) return@awaitEachGesture

                    val delta = change.positionChange()
                    totalDx += delta.x
                    totalDy += delta.y

                    if (abs(totalDx) > touchSlop && abs(totalDx) > abs(totalDy)) {
                        dragging = true
                        change.consume()
                        break
                    }
                    if (abs(totalDy) > touchSlop && abs(totalDy) >= abs(totalDx)) {
                        // Yield immediately to vertical list scrolling.
                        return@awaitEachGesture
                    }
                }

                if (!dragging) return@awaitEachGesture

                var rawDrag = 0f
                var completed = false
                val width = rowWidthPx
                val dragThreshold = swipeThresholdPx(width, maxThresholdPx)
                val maxRaw = dragThreshold * SwipeMaxDragThresholdMultiplier

                try {
                    swiping = true
                    settleJob?.cancel()
                    latchedVisual = null
                    val tracker = SwipeThresholdTracker()
                    rawDrag = (totalDx - sign(totalDx) * touchSlop).coerceIn(-maxRaw, maxRaw)

                    scope.launch { overlayAlphaAnim.snapTo(1f) }

                    fun applyDrag(raw: Float) {
                        dragPx = raw
                        val crossed = swipeCrossedDirection(raw, dragThreshold, isRtl)
                        if (tracker.update(crossed)) {
                            MotionHaptics.threshold(view, currentMotion)
                        }
                    }

                    applyDrag(rawDrag)

                    while (true) {
                        val event = awaitPointerEvent()
                        val change = event.changes.firstOrNull { it.id == down.id }
                        if (change == null) {
                            break
                        }
                        if (!change.pressed) {
                            completed = true
                            change.consume()
                            break
                        }
                        val dx = change.positionChange().x
                        change.consume()
                        if (dx != 0f) {
                            rawDrag = (rawDrag + dx).coerceIn(-maxRaw, maxRaw)
                            applyDrag(rawDrag)
                        }
                    }
                } finally {
                    swiping = false
                }

                val releaseDirection = swipeDirectionForOffset(rawDrag, isRtl)
                val triggered = if (completed) {
                    swipeCrossedDirection(rawDrag, dragThreshold, isRtl)
                } else {
                    SwipeDirection.None
                }

                // Latch visual label/icon so toggling favorite does not swap copy mid-fade-out.
                if (releaseDirection != SwipeDirection.None) {
                    val targetSong = currentSong
                    val targetSwipe = currentSwipe
                    latchedVisual = LatchedSwipeVisual(
                        direction = releaseDirection,
                        label = if (releaseDirection == SwipeDirection.Queue) currentQueueLabel else currentSecondaryLabel,
                        icon = resolveIcon(releaseDirection, targetSong, targetSwipe),
                        isDestructive = releaseDirection == SwipeDirection.Secondary &&
                            targetSwipe.leading is SongSwipeLeft.RemoveFromPlaylist,
                    )
                }

                if (triggered != SwipeDirection.None) {
                    MotionHaptics.confirm(view, currentMotion)
                    val targetSong = currentSong
                    when (triggered) {
                        SwipeDirection.Queue -> currentSwipe.onQueue(targetSong)
                        SwipeDirection.Secondary -> when (val leading = currentSwipe.leading) {
                            is SongSwipeLeft.Favorite -> leading.toggle(targetSong)
                            is SongSwipeLeft.RemoveFromPlaylist -> leading.remove(targetSong)
                        }
                        SwipeDirection.None -> Unit
                    }
                }

                settleJob = scope.launch {
                    val fadeDuration = if (currentReduced) SwipeReducedFadeOutMs else SwipeFadeOutMs
                    overlayAlphaAnim.animateTo(0f, tween(durationMillis = fadeDuration))
                    dragPx = 0f
                    latchedVisual = null
                }
            }
        }
    } else {
        Modifier
    }

    val semanticsModifier = if (enabled) {
        Modifier.semantics {
            customActions = listOf(
                CustomAccessibilityAction(queueLabel) {
                    currentSwipe.onQueue(currentSong)
                    true
                },
                CustomAccessibilityAction(secondaryLabel) {
                    val targetSong = currentSong
                    when (val leading = currentSwipe.leading) {
                        is SongSwipeLeft.Favorite -> leading.toggle(targetSong)
                        is SongSwipeLeft.RemoveFromPlaylist -> leading.remove(targetSong)
                    }
                    true
                },
            )
        }
    } else {
        Modifier
    }

    Box(
        modifier = modifier
            .fillMaxWidth()
            .onSizeChanged { rowWidthPx = it.width.toFloat() }
            .then(semanticsModifier)
            .then(gestureModifier),
    ) {
        // 1. Background colour sweep behind the stationary row content.
        if (showOverlay) {
            val sweepAlignment = if (activeDirection == SwipeDirection.Queue) {
                Alignment.CenterStart
            } else {
                Alignment.CenterEnd
            }
            val sweepFraction = if (thresholdReached) 1f else progress

            Box(
                modifier = Modifier
                    .matchParentSize()
                    .clip(actionShape)
                    .clearAndSetSemantics {},
            ) {
                Box(
                    modifier = Modifier
                        .align(sweepAlignment)
                        .fillMaxHeight()
                        .fillMaxWidth(fraction = sweepFraction)
                        .background(sweepColor.copy(alpha = sweepColor.alpha * overlayAlpha)),
                )
            }
        }

        // 2. Stationary row content: never translates, scales, or resizes.
        Box(modifier = Modifier.fillMaxWidth()) {
            CompositionLocalProvider(LocalMotionUiConfig provides contentMotionConfig) {
                content()
            }
        }

        // 3. Trailing action chip anchored at the end, never overlapping title or subtitle.
        if (showChip) {
            val actionIcon = latchedVisual?.icon ?: resolveIcon(activeDirection, song, swipe)
            val actionLabel = latchedVisual?.label
                ?: if (activeDirection == SwipeDirection.Queue) queueLabel else secondaryLabel

            val titleMeasureStyle = if (isClay) {
                MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold)
            } else {
                MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold)
            }
            val subtitleMeasureStyle = MaterialTheme.typography.bodySmall
            val chipLabelStyle = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold)

            val titleWidthPx = remember(song.title, titleMeasureStyle, textMeasurer) {
                textMeasurer.measure(song.title, style = titleMeasureStyle, maxLines = 1).size.width.toFloat()
            }
            val artistWidthPx = remember(song.artist, subtitleMeasureStyle, textMeasurer) {
                if (song.artist.isBlank()) {
                    0f
                } else {
                    textMeasurer.measure(song.artist, style = subtitleMeasureStyle, maxLines = 1).size.width.toFloat()
                }
            }
            val labelWidthPx = remember(actionLabel, chipLabelStyle, textMeasurer) {
                textMeasurer.measure(actionLabel, style = chipLabelStyle, maxLines = 1).size.width.toFloat()
            }

            val startPrefixPx = with(density) { SwipeRowStartPrefixDp.toPx() }
            val safeGapPx = with(density) { SwipeChipTextSafeGapDp.toPx() }
            val minTrailingSlotPx = with(density) { SwipeMinTrailingSlotDp.toPx() }
            val contentTextEndPx = startPrefixPx + maxOf(titleWidthPx, artistWidthPx) + safeGapPx
            val availableChipWidthPx = swipeChipAvailableWidthPx(
                rowWidthPx = rowWidthPx,
                contentTextEndPx = contentTextEndPx,
                minTrailingSlotPx = minTrailingSlotPx,
            )
            // Horizontal padding (10.dp * 2) + icon (18.dp) + spacing (6.dp) + end margin (6.dp) + label.
            val chipChromePx = with(density) { (20.dp + 18.dp + 6.dp + 6.dp).toPx() }
            val showChipLabel = swipeChipShowsLabel(
                fullChipWidthPx = chipChromePx + labelWidthPx,
                availableChipWidthPx = availableChipWidthPx,
            )

            val chipScale = if (reducedMotion) {
                1f
            } else {
                chipEntranceScale * chipArmedScale
            }
            val chipBorderColor = when {
                thresholdReached && isMinimal -> solidFill
                thresholdReached -> Color.Transparent
                else -> solidFill.copy(alpha = SwipeChipBorderAlpha)
            }

            Box(
                modifier = Modifier
                    .align(Alignment.CenterEnd)
                    .padding(end = 6.dp)
                    .clearAndSetSemantics {}
                    .graphicsLayer {
                        alpha = overlayAlpha
                        scaleX = chipScale
                        scaleY = chipScale
                    }
                    .heightIn(min = 36.dp)
                    .clip(chipShape)
                    .background(chipContainerColor)
                    .border(1.dp, chipBorderColor, chipShape),
                contentAlignment = Alignment.Center,
            ) {
                if (showChipLabel) {
                    Row(
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Icon(
                            imageVector = actionIcon,
                            contentDescription = null,
                            tint = chipContentColor,
                            modifier = Modifier.size(18.dp),
                        )
                        Text(
                            text = actionLabel,
                            color = chipContentColor,
                            style = chipLabelStyle,
                            maxLines = 1,
                            softWrap = false,
                            overflow = TextOverflow.Clip,
                        )
                    }
                } else {
                    Box(
                        modifier = Modifier.size(40.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = actionIcon,
                            contentDescription = null,
                            tint = chipContentColor,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                }
            }
        }
    }
}

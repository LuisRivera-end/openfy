package app.openfy.android.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentWidth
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
internal const val SwipeResistance = 0.35f
internal const val SwipeMaxWidthRatio = 0.45f
internal const val SwipeActionIconScale = 1.15f
internal const val SwipeReducedReturnMs = 100
internal val SwipeMaxThresholdDp = 96.dp

/**
 * Computes the swipe activation threshold in pixels: `min(96.dp, 30% of row width)`.
 */
internal fun swipeThresholdPx(rowWidthPx: Float, maxThresholdPx: Float): Float {
    val safeMax = maxThresholdPx.coerceAtLeast(1f)
    if (rowWidthPx <= 0f) return safeMax
    return minOf(safeMax, rowWidthPx * SwipeThresholdRatio).coerceAtLeast(1f)
}

/**
 * Computes the maximum visual horizontal displacement in pixels: `45% of row width`.
 */
internal fun swipeMaxOffsetPx(rowWidthPx: Float): Float =
    (rowWidthPx * SwipeMaxWidthRatio).coerceAtLeast(0f)

/**
 * Computes the raw finger displacement that maps to [swipeMaxOffsetPx] so reversing direction
 * past the cap responds immediately without a dead zone.
 */
internal fun swipeMaxRawDragPx(rowWidthPx: Float, maxThresholdPx: Float): Float {
    val threshold = swipeThresholdPx(rowWidthPx, maxThresholdPx)
    val maxOffset = swipeMaxOffsetPx(rowWidthPx)
    if (maxOffset <= threshold) return maxOffset
    return threshold + (maxOffset - threshold) / SwipeResistance
}

/**
 * Maps raw horizontal finger drag to visual translation:
 * 1:1 up to [thresholdPx], then with [SwipeResistance] (0.35x), capped at 45% of [rowWidthPx].
 */
internal fun mapSwipeOffsetPx(
    rawDragPx: Float,
    rowWidthPx: Float,
    maxThresholdPx: Float,
): Float {
    if (rawDragPx == 0f || rowWidthPx <= 0f) return 0f
    val threshold = swipeThresholdPx(rowWidthPx, maxThresholdPx)
    val maxOffset = swipeMaxOffsetPx(rowWidthPx)
    val absRaw = abs(rawDragPx)
    val mapped = if (absRaw <= threshold) {
        absRaw
    } else {
        threshold + (absRaw - threshold) * SwipeResistance
    }
    return sign(rawDragPx) * mapped.coerceAtMost(maxOffset)
}

/**
 * Resolves the active swipe direction from visual translation, mirroring for RTL layouts.
 * In LTR, positive X (right swipe) reveals the start edge for Queue; negative X reveals Secondary.
 * In RTL, negative X (left swipe) reveals the start edge for Queue; positive X reveals Secondary.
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

/**
 * Wraps a song row with horizontal swipe gestures (start-side queue, end-side favourite or
 * remove-from-playlist) and equivalent TalkBack custom accessibility actions.
 *
 * The foreground [content] is never resized or clipped; it translates as a rigid unit via
 * `graphicsLayer { translationX }` while the action backdrop fills only the revealed strip
 * behind it so transparent theme rows never show bleed-through and dividers stay stationary.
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
    val isMaterial = LocalOpenfyMaterial.current
    val reducedMotion = LocalReducedMotion.current
    val motionConfig = LocalMotionUiConfig.current
    val isRtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val density = LocalDensity.current
    val view = LocalView.current
    val scope = rememberCoroutineScope()

    val currentSong by rememberUpdatedState(song)
    val currentSwipe by rememberUpdatedState(swipe)
    val currentMotion by rememberUpdatedState(motionConfig)
    val currentReduced by rememberUpdatedState(reducedMotion)

    val maxThresholdPx = with(density) { SwipeMaxThresholdDp.toPx() }
    var rowWidthPx by remember { mutableFloatStateOf(0f) }
    val offsetAnim = remember { Animatable(0f) }
    var settleJob by remember { mutableStateOf<Job?>(null) }

    val queueLabel = strings.t("player.addToQueue")
    val secondaryLabel = when (swipe.leading) {
        is SongSwipeLeft.Favorite -> {
            if (song.favorite) strings.t("player.unfavorite") else strings.t("player.favorite")
        }
        is SongSwipeLeft.RemoveFromPlaylist -> strings.t("player.removeFromPlaylist")
    }

    val currentOffset = offsetAnim.value
    val thresholdPx = swipeThresholdPx(rowWidthPx, maxThresholdPx)
    val activeDirection = swipeDirectionForOffset(currentOffset, isRtl)
    val thresholdReached = swipeCrossedDirection(currentOffset, thresholdPx, isRtl) != SwipeDirection.None

    val actionShape = if (isMinimal) RectangleShape else RoundedCornerShape(Radii.row)
    val isDestructive = activeDirection == SwipeDirection.Secondary && swipe.leading is SongSwipeLeft.RemoveFromPlaylist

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
    val mutedFill = solidFill.copy(alpha = 0.35f)
    val mutedContent = if (isTinted) TintedPageText else colors.text

    val containerColor by animateColorAsState(
        targetValue = if (thresholdReached) solidFill else mutedFill,
        animationSpec = if (reducedMotion) snap() else tween(durationMillis = 120),
        label = "swipeActionContainer",
    )
    val contentColor by animateColorAsState(
        targetValue = if (thresholdReached) solidContent else mutedContent,
        animationSpec = if (reducedMotion) snap() else tween(durationMillis = 120),
        label = "swipeActionContent",
    )
    val iconScale by animateFloatAsState(
        targetValue = if (thresholdReached && !reducedMotion) SwipeActionIconScale else 1f,
        animationSpec = if (reducedMotion) snap() else spring(
            dampingRatio = 0.65f,
            stiffness = Spring.StiffnessMedium,
        ),
        label = "swipeActionIconScale",
    )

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

                settleJob?.cancel()
                val width = rowWidthPx
                val maxRaw = swipeMaxRawDragPx(width, maxThresholdPx)
                val dragThreshold = swipeThresholdPx(width, maxThresholdPx)
                val tracker = SwipeThresholdTracker()
                var rawDrag = (totalDx - sign(totalDx) * touchSlop).coerceIn(-maxRaw, maxRaw)
                var completed = false

                fun applyDrag(raw: Float) {
                    val mapped = mapSwipeOffsetPx(raw, width, maxThresholdPx)
                    scope.launch { offsetAnim.snapTo(mapped) }
                    val crossed = swipeCrossedDirection(mapped, dragThreshold, isRtl)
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

                val finalOffset = mapSwipeOffsetPx(rawDrag, width, maxThresholdPx)
                val triggered = if (completed) {
                    swipeCrossedDirection(finalOffset, dragThreshold, isRtl)
                } else {
                    SwipeDirection.None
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
                    if (currentReduced) {
                        offsetAnim.animateTo(0f, tween(durationMillis = SwipeReducedReturnMs))
                    } else {
                        offsetAnim.animateTo(
                            0f,
                            spring(
                                dampingRatio = 0.8f,
                                stiffness = Spring.StiffnessMediumLow,
                            ),
                        )
                    }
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
        val revealedWidthPx = abs(currentOffset)
        if (revealedWidthPx > 0.5f && activeDirection != SwipeDirection.None) {
            val revealedWidthDp = with(density) { revealedWidthPx.toDp() }
            val actionAlignment = if (activeDirection == SwipeDirection.Queue) {
                Alignment.CenterStart
            } else {
                Alignment.CenterEnd
            }
            val actionIcon: ImageVector = when (activeDirection) {
                SwipeDirection.Queue -> Icons.AutoMirrored.Filled.QueueMusic
                SwipeDirection.Secondary -> when (swipe.leading) {
                    is SongSwipeLeft.Favorite -> {
                        if (song.favorite) Icons.Default.HeartBroken else Icons.Default.Favorite
                    }
                    is SongSwipeLeft.RemoveFromPlaylist -> Icons.Default.RemoveCircleOutline
                }
                SwipeDirection.None -> Icons.AutoMirrored.Filled.QueueMusic
            }
            val actionLabel = if (activeDirection == SwipeDirection.Queue) queueLabel else secondaryLabel

            Box(
                modifier = Modifier
                    .matchParentSize()
                    .clearAndSetSemantics {},
            ) {
                Box(
                    modifier = Modifier
                        .align(actionAlignment)
                        .fillMaxHeight()
                        .width(revealedWidthDp)
                        .clip(actionShape)
                        .background(containerColor),
                    contentAlignment = actionAlignment,
                ) {
                    Row(
                        modifier = Modifier
                            .wrapContentWidth(
                                align = if (activeDirection == SwipeDirection.Queue) Alignment.Start else Alignment.End,
                                unbounded = true,
                            )
                            .padding(horizontal = 16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        if (activeDirection == SwipeDirection.Queue) {
                            Icon(
                                imageVector = actionIcon,
                                contentDescription = null,
                                tint = contentColor,
                                modifier = Modifier
                                    .size(22.dp)
                                    .graphicsLayer {
                                        scaleX = iconScale
                                        scaleY = iconScale
                                    },
                            )
                            Text(
                                text = actionLabel,
                                color = contentColor,
                                style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold),
                                maxLines = 1,
                                softWrap = false,
                                overflow = TextOverflow.Clip,
                            )
                        } else {
                            Text(
                                text = actionLabel,
                                color = contentColor,
                                style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold),
                                maxLines = 1,
                                softWrap = false,
                                overflow = TextOverflow.Clip,
                            )
                            Icon(
                                imageVector = actionIcon,
                                contentDescription = null,
                                tint = contentColor,
                                modifier = Modifier
                                    .size(22.dp)
                                    .graphicsLayer {
                                        scaleX = iconScale
                                        scaleY = iconScale
                                    },
                            )
                        }
                    }
                }
            }
        }

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .graphicsLayer {
                    translationX = offsetAnim.value
                },
        ) {
            content()
        }
    }
}

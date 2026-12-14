package app.openfy.android.ui

import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.lazy.LazyListItemInfo
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import kotlinx.coroutines.flow.collectLatest
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.unit.dp

/**
 * Drag-to-reorder state for the "A continuación" list of the player queue.
 *
 * While a drag is active the list renders [order] (a local copy of the upcoming keys) instead of the
 * player's order, so neighbours slide out of the way as the dragged row crosses their middle. Nothing
 * reaches the player until the drop: [onCommit] receives the dragged key and its final position in the
 * upcoming list, and the caller turns that into a single `moveMediaItem`. The local order is kept
 * until the player's queue changes, so the row does not jump back for a frame after the drop.
 */
private const val ClickGuardMs = 400L

@Stable
internal class QueueReorderState(
    private val listState: LazyListState,
    private val haptics: HapticFeedback,
    private val edgePx: Float,
) {
    var draggingKey by mutableStateOf<String?>(null)
        private set
    /** Translation of the dragged row relative to where the list currently lays it out. */
    var offset by mutableFloatStateOf(0f)
        private set
    /** Local upcoming order while dragging (and until the player confirms the move). */
    var order by mutableStateOf<List<String>?>(null)
        private set

    internal var onCommit: (key: String, position: Int) -> Unit = { _, _ -> }
    private var startPosition = -1
    /** Offsets of the dragged row and its swap partner when the last swap was made: until the list lays
     *  out again, layoutInfo still shows the old slots and another swap would be computed against them. */
    private var awaitingLayout: Pair<Int, Int>? = null
    private var awaitingTargetKey: Any? = null
    /** How far the dragged row presses past the top (negative) or bottom (positive) scroll zone. */
    private var pointerFromEdge by mutableFloatStateOf(0f)
    val pushingEdge: Boolean get() = draggingKey != null && pointerFromEdge != 0f

    private var settledAt = 0L

    fun isDragging(key: String) = draggingKey == key

    /** True while dragging and briefly after a drop: the release must not count as a tap on the row. */
    fun swallowsClick(): Boolean =
        draggingKey != null || android.os.SystemClock.uptimeMillis() - settledAt < ClickGuardMs

    fun start(key: String, upcoming: List<String>) {
        if (draggingKey != null || key !in upcoming) return
        order = upcoming
        startPosition = upcoming.indexOf(key)
        draggingKey = key
        offset = 0f
        awaitingLayout = null
        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
    }

    fun drag(dy: Float) {
        if (draggingKey == null) return
        offset += dy
        reorderUnderDraggedRow()
    }

    fun end() {
        val key = draggingKey ?: return
        val position = order?.indexOf(key) ?: -1
        settledAt = android.os.SystemClock.uptimeMillis()
        draggingKey = null
        offset = 0f
        pointerFromEdge = 0f
        if (position >= 0 && position != startPosition) onCommit(key, position) else order = null
        startPosition = -1
    }

    fun cancel() {
        if (draggingKey != null) settledAt = android.os.SystemClock.uptimeMillis()
        draggingKey = null
        offset = 0f
        pointerFromEdge = 0f
        order = null
        startPosition = -1
    }

    /** Called when the player's queue changes: the local order has either landed or is obsolete. */
    fun release() {
        if (draggingKey == null) order = null
    }

    private fun draggedInfo(): LazyListItemInfo? =
        listState.layoutInfo.visibleItemsInfo.firstOrNull { it.key == draggingKey }

    private fun reorderUnderDraggedRow() {
        val current = order ?: return
        val key = draggingKey ?: return
        val dragged = draggedInfo() ?: return
        awaitingLayout?.let { (draggedAt, targetAt) ->
            val targetNow = listState.layoutInfo.visibleItemsInfo.firstOrNull { it.key == awaitingTargetKey }?.offset
            if (dragged.offset == draggedAt && targetNow == targetAt) return
            awaitingLayout = null
        }
        val top = dragged.offset + offset
        val center = top + dragged.size / 2f
        val viewport = listState.layoutInfo
        pointerFromEdge = when {
            top < viewport.viewportStartOffset + edgePx -> top - (viewport.viewportStartOffset + edgePx)
            top + dragged.size > viewport.viewportEndOffset - edgePx -> top + dragged.size - (viewport.viewportEndOffset - edgePx)
            else -> 0f
        }
        val target = viewport.visibleItemsInfo.firstOrNull { item ->
            item.key != key && item.key in current && center > item.offset && center < item.offset + item.size
        } ?: return
        val from = current.indexOf(key)
        val to = current.indexOf(target.key as String)
        // Only swap once the dragged row's middle crosses the neighbour's middle in the direction of travel.
        val targetMiddle = target.offset + target.size / 2f
        if ((to > from && center < targetMiddle) || (to < from && center > targetMiddle)) return
        order = current.toMutableList().apply { add(to, removeAt(from)) }
        awaitingLayout = dragged.offset to target.offset
        awaitingTargetKey = target.key
        // The list will lay the dragged row out at the target's slot; keep it under the finger.
        offset += dragged.offset - target.offset
        haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
    }

    /** Scrolls the list while the dragged row is held against the top or bottom edge. */
    suspend fun autoScroll() {
        while (pushingEdge) {
            withFrameNanos { }
            val push = pointerFromEdge
            if (push != 0f) {
                val step = (push / 4f).coerceIn(-24f, 24f)
                val consumed = listState.scrollBy(step)
                if (consumed != 0f) {
                    offset += consumed
                    reorderUnderDraggedRow()
                }
            }
        }
    }
}

@Composable
internal fun rememberQueueReorderState(
    listState: LazyListState,
    queueVersion: Any?,
    onCommit: (key: String, position: Int) -> Unit,
): QueueReorderState {
    val haptics = LocalHapticFeedback.current
    val edgePx = with(LocalDensity.current) { 48.dp.toPx() }
    val state = remember(listState) { QueueReorderState(listState, haptics, edgePx) }
    val commit by rememberUpdatedState(onCommit)
    state.onCommit = { key, position -> commit(key, position) }
    LaunchedEffect(queueVersion) { state.release() }
    // Frames are requested only while the row presses an edge, so a held drag lets the UI go idle.
    LaunchedEffect(state) { snapshotFlow { state.pushingEdge }.collectLatest { if (it) state.autoScroll() } }
    return state
}

/**
 * The `moveMediaItem(from, newIndex)` call for a move inside the upcoming rows.
 *
 * [playOrder] holds the player index of each upcoming row in the order it plays, shuffled or not, and
 * [fromPosition] / [toPosition] are positions in that same list. Media3's `newIndex` is the index the moved
 * item has after the move, which in both directions is the index the row at [toPosition] has right now.
 * Returns null when the move is empty or out of range.
 */
internal fun queueMoveCall(playOrder: List<Int>, fromPosition: Int, toPosition: Int): Pair<Int, Int>? {
    if (fromPosition == toPosition) return null
    val from = playOrder.getOrNull(fromPosition) ?: return null
    val to = playOrder.getOrNull(toPosition) ?: return null
    return from to to
}

/** Immediate drag from the grip handle. */
internal fun Modifier.queueDragHandle(state: QueueReorderState, key: String, upcoming: () -> List<String>): Modifier =
    pointerInput(state, key) {
        detectDragGestures(
            onDragStart = { state.start(key, upcoming()) },
            onDrag = { change, amount -> change.consume(); state.drag(amount.y) },
            onDragEnd = { state.end() },
            onDragCancel = { state.cancel() },
        )
    }

/** Long-press anywhere on the row, then drag. */
internal fun Modifier.queueLongPressDrag(state: QueueReorderState, key: String, upcoming: () -> List<String>): Modifier =
    pointerInput(state, key) {
        detectDragGesturesAfterLongPress(
            onDragStart = { state.start(key, upcoming()) },
            onDrag = { change, amount -> change.consume(); state.drag(amount.y) },
            onDragEnd = { state.end() },
            onDragCancel = { state.cancel() },
        )
    }

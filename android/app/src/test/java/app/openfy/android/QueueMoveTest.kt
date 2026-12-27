package app.openfy.android

import app.openfy.android.ui.queueMoveCall
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * Drag and "Subir"/"Bajar" inside "A continuación" must land where the user put the row in the order that
 * actually plays, shuffled or not. The player's queue is the play order (PlaybackService shuffles the pending
 * items physically), so these tests model the player's timeline and Media3's `moveMediaItem(from, newIndex)`,
 * where `newIndex` is the index the moved item has after the move.
 */
class QueueMoveTest {
    /** Media3 semantics: remove the item at [from], insert it so it ends up at [newIndex]. */
    private fun List<String>.moveLikeMedia3(from: Int, newIndex: Int): List<String> {
        val out = toMutableList()
        val item = out.removeAt(from)
        out.add(newIndex, item)
        return out
    }

    /** The pending rows in play order, as the list shows them (the playing row is at [current]). */
    private fun List<String>.pending(current: Int): List<String> = subList(current + 1, size)

    /** Applies a Subir/Bajar or drop from [fromPosition] to [toPosition] in the pending list. */
    private fun applyMove(timeline: List<String>, current: Int, fromPosition: Int, toPosition: Int): List<String> {
        val playOrder = (current + 1 until timeline.size).toList()
        val (from, newIndex) = queueMoveCall(playOrder, fromPosition, toPosition)
            ?: return timeline
        return timeline.moveLikeMedia3(from, newIndex)
    }

    @Test fun shuffledDropLandsWhereTheUserPutItAndPlaysNext() {
        // Shuffled play order after the playing "A": D, B, E, C (not the queue order B, C, D, E).
        val timeline = listOf("A", "D", "B", "E", "C")
        // Drag "C" (position 3) to the top of the pending rows.
        val after = applyMove(timeline, current = 0, fromPosition = 3, toPosition = 0)
        assertEquals(listOf("C", "D", "B", "E"), after.pending(0))
        assertEquals("C", after[1])
    }

    @Test fun shuffledDropDownwardKeepsTheChosenPosition() {
        val timeline = listOf("A", "D", "B", "E", "C")
        // Drag "D" (position 0) to the bottom: pending becomes B, E, C, D.
        val after = applyMove(timeline, current = 0, fromPosition = 0, toPosition = 3)
        assertEquals(listOf("B", "E", "C", "D"), after.pending(0))
    }

    @Test fun shuffledDropUpwardKeepsTheChosenPosition() {
        val timeline = listOf("A", "D", "B", "E", "C")
        // Drag "E" (position 2) above "D": pending becomes E, D, B, C.
        val after = applyMove(timeline, current = 0, fromPosition = 2, toPosition = 0)
        assertEquals(listOf("E", "D", "B", "C"), after.pending(0))
    }

    @Test fun moveUpAndDownMatchTheDisplayedNeighbours() {
        val timeline = listOf("A", "D", "B", "E", "C")
        // Bajar "B" (position 1) swaps it with "E".
        assertEquals(listOf("D", "E", "B", "C"), applyMove(timeline, 0, 1, 2).pending(0))
        // Subir "E" (position 2) swaps it with "B".
        assertEquals(listOf("D", "E", "B", "C"), applyMove(timeline, 0, 2, 1).pending(0))
    }

    @Test fun firstPendingRowCannotMoveInFrontOfThePlayingSong() {
        val playOrder = listOf(1, 2, 3, 4)
        // Subir on the first pending row has no neighbour inside the pending list.
        assertNull(queueMoveCall(playOrder, fromPosition = 0, toPosition = -1))
        // Bajar on the last pending row has nothing below it.
        assertNull(queueMoveCall(playOrder, fromPosition = 3, toPosition = 4))
    }

    @Test fun dropOnItselfOrOutOfRangeDoesNothing() {
        val playOrder = listOf(1, 2, 3)
        assertNull(queueMoveCall(playOrder, 1, 1))
        assertNull(queueMoveCall(playOrder, -1, 0))
        assertNull(queueMoveCall(playOrder, 0, 3))
    }

    @Test fun playOrderIndicesAreNotAssumedContiguousOrSorted() {
        // Queue indices in play order need not be ascending: the mapping must use them as given.
        val playOrder = listOf(7, 3, 5)
        assertEquals(7 to 5, queueMoveCall(playOrder, 0, 2))
        assertEquals(5 to 3, queueMoveCall(playOrder, 2, 1))
    }
}

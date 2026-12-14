package app.openfy.android

import app.openfy.android.playback.QueuePosition
import app.openfy.android.playback.queueInsertIndex
import org.junit.Assert.assertEquals
import org.junit.Test

class QueuePositionTest {
    @Test fun parsesStoredValuesWithEndAsDefault() {
        assertEquals(QueuePosition.Next, QueuePosition.from("next"))
        assertEquals(QueuePosition.End, QueuePosition.from("end"))
        assertEquals(QueuePosition.End, QueuePosition.from(null))
        assertEquals(QueuePosition.End, QueuePosition.from("other"))
    }

    @Test fun endAppendsAfterEverything() {
        assertEquals(5, queueInsertIndex(QueuePosition.End, 1, 5) { false })
    }

    @Test fun nextGoesRightAfterTheCurrentSong() {
        assertEquals(2, queueInsertIndex(QueuePosition.Next, 1, 5) { false })
    }

    @Test fun nextKeepsTheOrderOfPreviousManualAdditions() {
        assertEquals(4, queueInsertIndex(QueuePosition.Next, 1, 6) { it == 2 || it == 3 })
    }

    @Test fun orderedBlocksUseOneInsertionPointAndKeepPreviousManualItemsAhead() {
        val queue = mutableListOf("current", "automatic")
        val manual = mutableSetOf<String>()
        fun insert(position: QueuePosition, vararg songs: String) {
            val at = queueInsertIndex(position, queue.indexOf("current"), queue.size) { queue[it] in manual }
            queue.addAll(at, songs.toList())
            if (position == QueuePosition.Next) manual.addAll(songs)
        }

        insert(QueuePosition.End, "a", "b")
        assertEquals(listOf("current", "automatic", "a", "b"), queue)
        insert(QueuePosition.Next, "c", "d")
        assertEquals(listOf("current", "c", "d", "automatic", "a", "b"), queue)
        insert(QueuePosition.Next, "e", "f")
        assertEquals(listOf("current", "c", "d", "e", "f", "automatic", "a", "b"), queue)
        queue.clear()
        insert(QueuePosition.Next, "g", "h")
        assertEquals(listOf("g", "h"), queue)
    }

    @Test fun nextFallsBackToTheEndWithoutACurrentSong() {
        assertEquals(0, queueInsertIndex(QueuePosition.Next, -1, 0) { false })
        assertEquals(3, queueInsertIndex(QueuePosition.Next, 7, 3) { false })
    }
}
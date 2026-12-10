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

    @Test fun nextFallsBackToTheEndWithoutACurrentSong() {
        assertEquals(0, queueInsertIndex(QueuePosition.Next, -1, 0) { false })
        assertEquals(3, queueInsertIndex(QueuePosition.Next, 7, 3) { false })
    }
}
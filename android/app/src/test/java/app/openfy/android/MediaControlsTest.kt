package app.openfy.android

import androidx.media3.common.Player
import app.openfy.android.playback.NotificationMode
import app.openfy.android.playback.ShuffleMode
import org.junit.Assert.assertEquals
import org.junit.Test

class MediaControlsTest {
    @Test fun modeButtonCyclesThroughEveryModeAndReturnsToOrder() {
        val modes = generateSequence(NotificationMode.Ordered) { it.next }.take(6).toList()
        assertEquals(listOf(NotificationMode.Ordered, NotificationMode.Random, NotificationMode.Smart,
            NotificationMode.RepeatAll, NotificationMode.RepeatOne, NotificationMode.Ordered), modes)
        assertEquals(5, modes.map { it.icon }.distinct().size)
        for (mode in modes) assertEquals(mode, NotificationMode.current(mode.shuffle, mode.repeat))
    }

    @Test fun repeatTakesPrecedenceWhenAppCombinesModes() {
        for (shuffle in ShuffleMode.entries) {
            assertEquals(NotificationMode.RepeatOne, NotificationMode.current(shuffle, Player.REPEAT_MODE_ONE))
            assertEquals(NotificationMode.RepeatAll, NotificationMode.current(shuffle, Player.REPEAT_MODE_ALL))
        }
    }
}

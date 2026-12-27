package app.openfy.android

import androidx.media3.common.Player
import app.openfy.android.ui.nextRepeatMode
import org.junit.Assert.assertEquals
import org.junit.Test

class RepeatModeTest {
    @Test fun cyclesOffToAllToOneToOff() {
        assertEquals(Player.REPEAT_MODE_ALL, nextRepeatMode(Player.REPEAT_MODE_OFF))
        assertEquals(Player.REPEAT_MODE_ONE, nextRepeatMode(Player.REPEAT_MODE_ALL))
        assertEquals(Player.REPEAT_MODE_OFF, nextRepeatMode(Player.REPEAT_MODE_ONE))
    }

    @Test fun unknownModeFallsBackToOff() {
        assertEquals(Player.REPEAT_MODE_OFF, nextRepeatMode(-1))
    }
}

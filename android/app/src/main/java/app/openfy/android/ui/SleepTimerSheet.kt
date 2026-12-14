@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.openfy.android.ui

import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Timer
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import app.openfy.android.playback.SleepTimer
import app.openfy.android.playback.SleepTimerState
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
internal fun sleepTimerLabel(timer: SleepTimerState): String? {
    val strings = LocalStrings.current
    return when (timer) {
        SleepTimerState.Off -> null
        SleepTimerState.EndOfTrack -> strings.t("player.sleepTimerRemainingEndOfTrack")
        is SleepTimerState.At -> {
            val now by produceState(System.currentTimeMillis(), timer) {
                while (true) {
                    value = System.currentTimeMillis()
                    delay(1000)
                }
            }
            strings.t("player.sleepTimerRemaining", "time" to SleepTimer.formatRemaining(timer.remaining(now)))
        }
    }
}

@Composable
internal fun SleepTimerSheet(vm: OpenfyViewModel, dismiss: () -> Unit) {
    val strings = LocalStrings.current
    val timer by vm.sleepTimer.collectAsState()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    fun close() {
        scope.launch { sheetState.hide() }.invokeOnCompletion { dismiss() }
    }

    PlayerActionSheet(strings.t("player.sleepTimer"), sheetState, dismiss) {
        sleepTimerLabel(timer)?.let { remaining ->
            Text(
                remaining,
                modifier = Modifier.padding(start = 24.dp, end = 24.dp, bottom = 8.dp),
                style = MaterialTheme.typography.bodySmall,
                color = OpenfyTheme.colors.textMuted,
            )
        }
        SleepTimer.options.forEach { minutes ->
            SheetAction(
                Icons.Rounded.Timer,
                strings.t("player.sleepTimerMinutes", "minutes" to minutes),
                checked = (timer as? SleepTimerState.At)?.minutes == minutes,
            ) {
                vm.setSleepTimer(minutes)
                close()
            }
        }
        SheetAction(
            Icons.Rounded.Bedtime,
            strings.t("player.sleepTimerEndOfTrack"),
            checked = timer == SleepTimerState.EndOfTrack,
        ) {
            vm.setSleepTimerEndOfTrack()
            close()
        }
        if (timer != SleepTimerState.Off) {
            SheetAction(Icons.Rounded.Close, strings.t("player.sleepTimerCancel")) {
                vm.cancelSleepTimer()
                close()
            }
        }
    }
}

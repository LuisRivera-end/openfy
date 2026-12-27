package app.openfy.android.playback

import android.content.Context
import android.os.Bundle
import androidx.media3.common.Player
import androidx.media3.session.CommandButton
import androidx.media3.session.SessionCommand
import app.openfy.android.R

// System UI has two overflow slots after play/pause, previous and next.
internal enum class NotificationMode(
    val shuffle: ShuffleMode,
    val repeat: Int,
    val icon: Int,
    val description: Int,
) {
    Ordered(ShuffleMode.Off, Player.REPEAT_MODE_OFF, CommandButton.ICON_SHUFFLE_OFF, R.string.media_ordered),
    Random(ShuffleMode.Shuffle, Player.REPEAT_MODE_OFF, CommandButton.ICON_SHUFFLE_ON, R.string.media_shuffle),
    Smart(ShuffleMode.Smart, Player.REPEAT_MODE_OFF, CommandButton.ICON_SHUFFLE_STAR, R.string.media_smart),
    RepeatAll(ShuffleMode.Off, Player.REPEAT_MODE_ALL, CommandButton.ICON_REPEAT_ALL, R.string.media_repeat_all),
    RepeatOne(ShuffleMode.Off, Player.REPEAT_MODE_ONE, CommandButton.ICON_REPEAT_ONE, R.string.media_repeat_one);

    val next get() = entries[(ordinal + 1) % entries.size]

    companion object {
        fun current(shuffle: ShuffleMode, repeat: Int) = when {
            repeat == Player.REPEAT_MODE_ONE -> RepeatOne
            repeat == Player.REPEAT_MODE_ALL -> RepeatAll
            shuffle == ShuffleMode.Smart -> Smart
            shuffle == ShuffleMode.Shuffle -> Random
            else -> Ordered
        }
    }
}

internal object MediaControls {
    val cycle = SessionCommand("app.openfy.android.CYCLE_PLAYBACK_MODE", Bundle.EMPTY)
    val favorite = SessionCommand("app.openfy.android.TOGGLE_FAVORITE", Bundle.EMPTY)

    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    fun buttons(context: Context, mode: NotificationMode, liked: Boolean?) = buildList {
        add(CommandButton.Builder(mode.icon)
            .setDisplayName(context.getString(mode.description))
            .setSessionCommand(cycle)
            .setSlots(CommandButton.SLOT_OVERFLOW)
            .build())
        if (liked != null) {
            add(CommandButton.Builder(if (liked) CommandButton.ICON_HEART_FILLED else CommandButton.ICON_HEART_UNFILLED)
                .setDisplayName(context.getString(if (liked) R.string.media_unfavorite else R.string.media_favorite))
                .setSessionCommand(favorite)
                .setSlots(CommandButton.SLOT_OVERFLOW)
                .build())
        }
    }
}

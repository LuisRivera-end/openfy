package app.openfy.android.playback

/** Where "Add to queue" places a song: after the current one or at the end of the queue. */
enum class QueuePosition(val value: String) {
    End("end"),
    Next("next");

    companion object {
        fun from(value: String?): QueuePosition = entries.firstOrNull { it.value == value } ?: End
    }
}

/**
 * Index at which a manually added song is inserted.
 *
 * For [QueuePosition.Next] it goes right after the current item and after songs previously added the same way,
 * so several additions play in the order they were added. [manualAhead] says whether the item at an index was
 * added manually. An empty queue or an invalid [currentIndex] falls back to the end.
 */
fun queueInsertIndex(position: QueuePosition, currentIndex: Int, size: Int, manualAhead: (Int) -> Boolean): Int {
    if (position == QueuePosition.End || currentIndex !in 0 until size) return size
    var at = currentIndex + 1
    while (at < size && manualAhead(at)) at++
    return at
}
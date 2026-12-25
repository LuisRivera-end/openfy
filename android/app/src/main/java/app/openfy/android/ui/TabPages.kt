package app.openfy.android.ui

/** Pages left open in the tabs that are not active, first opened first. */
internal class TabPages {
    private val saved = mutableMapOf<Int, List<DetailState>>()

    /** Keeps [pages] for [from] and returns the ones to show in [to]; the same tab goes back to its first page. */
    fun select(from: Int, to: Int, pages: List<DetailState>): List<DetailState> {
        if (from == to) return emptyList()
        saved[from] = pages
        return saved.remove(to).orEmpty()
    }

    fun all(): List<DetailState> = saved.values.flatten()

    fun remove(matches: (DetailState) -> Boolean) {
        saved.keys.toList().forEach { tab -> saved[tab] = saved.getValue(tab).filterNot(matches) }
    }
}

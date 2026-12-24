package app.openfy.android.ui

import java.text.Normalizer
import java.util.Locale

private val searchMarks = Regex("""\p{Mn}+""")

/** Case and accents never matter when searching or filtering. */
internal fun foldForSearch(value: String): String =
    Normalizer.normalize(value.trim().lowercase(Locale.ROOT), Normalizer.Form.NFD).replace(searchMarks, "")

/** Recent searches, newest first and stored per device. Pinned by tests/fixtures/recent-searches-contract.json. */
internal object RecentSearches {
    const val maxCount = 20

    fun remove(items: List<String>, query: String): List<String> {
        val key = foldForSearch(query)
        return items.filter { foldForSearch(it) != key }
    }

    fun record(items: List<String>, query: String): List<String> {
        val trimmed = query.trim()
        return if (trimmed.isEmpty()) items else (listOf(trimmed) + remove(items, trimmed)).take(maxCount)
    }

    /** Cleans a stored list. */
    fun restore(stored: List<String>): List<String> {
        val seen = hashSetOf("")
        return stored.map(String::trim).filter { seen.add(foldForSearch(it)) }.take(maxCount)
    }
}

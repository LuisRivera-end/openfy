package app.openfy.android.ui

import java.text.Normalizer

internal object SearchSuggestions {
    const val minChars = 2
    const val debounceMs = 300L
    const val maxVisible = 4

    private val whitespace = Regex("[\\s\\p{Z}]+")
    private val marks = Regex("\\p{M}+")

    fun normalize(value: String): String {
        val folded = value.trim().replace(whitespace, " ").lowercase()
        return Normalizer.normalize(folded, Normalizer.Form.NFD).replace(marks, "")
    }

    fun visible(query: String, suggestions: List<String>): List<String> {
        if (query.trim().length < minChars) return emptyList()
        val seen = hashSetOf("", normalize(query))
        return suggestions.asSequence().filter { seen.add(normalize(it)) }.take(maxVisible).toList()
    }
}

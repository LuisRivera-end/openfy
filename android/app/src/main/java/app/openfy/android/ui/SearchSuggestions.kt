package app.openfy.android.ui

import java.text.Normalizer
import java.util.Locale

internal object SearchSuggestions {
    const val minChars = 2
    const val debounceMs = 300L
    const val maxVisible = 4

    private const val whitespace = """[\t\n\u000B\f\r \u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]"""
    private val edges = Regex("""\A$whitespace+|$whitespace+\z""")
    private val runs = Regex("$whitespace+")
    private val marks = Regex("""\p{Mn}+""")

    fun trimQuery(value: String) = value.replace(edges, "")

    fun normalize(value: String): String {
        val folded = trimQuery(value).replace(runs, " ").lowercase(Locale.ROOT)
        return Normalizer.normalize(folded, Normalizer.Form.NFD).replace(marks, "")
    }

    fun visible(query: String, suggestions: List<String>): List<String> {
        if (trimQuery(query).length < minChars) return emptyList()
        val seen = hashSetOf("", normalize(query))
        return suggestions.asSequence().filter { seen.add(normalize(it)) }.take(maxVisible).toList()
    }
}

package app.openfy.android

import app.openfy.android.ui.SearchSuggestions
import kotlinx.serialization.json.*
import org.junit.Assert.assertEquals
import org.junit.Test

class SearchSuggestionsContractTest {
    private val fixture = Json.parseToJsonElement(
        javaClass.classLoader!!.getResourceAsStream("search-suggestions-contract.json")!!
            .bufferedReader().use { it.readText() }
    ).jsonObject

    @Test fun limitsMatchContract() {
        assertEquals(fixture.getValue("minChars").jsonPrimitive.int, SearchSuggestions.minChars)
        assertEquals(fixture.getValue("debounceMs").jsonPrimitive.long, SearchSuggestions.debounceMs)
        assertEquals(fixture.getValue("maxVisible").jsonPrimitive.int, SearchSuggestions.maxVisible)
    }

    @Test fun normalizationMatchesContract() {
        for (case in fixture.getValue("normalize").jsonArray) {
            val input = case.jsonObject.getValue("input").jsonPrimitive.content
            assertEquals(input, case.jsonObject.getValue("output").jsonPrimitive.content, SearchSuggestions.normalize(input))
        }
    }

    @Test fun visibleTermsMatchContract() {
        for (case in fixture.getValue("visible").jsonArray) {
            val row = case.jsonObject
            val query = row.getValue("query").jsonPrimitive.content
            val suggestions = row.getValue("suggestions").jsonArray.map { it.jsonPrimitive.content }
            val expected = row.getValue("visible").jsonArray.map { it.jsonPrimitive.content }
            assertEquals(row.getValue("name").jsonPrimitive.content, expected, SearchSuggestions.visible(query, suggestions))
        }
    }
}

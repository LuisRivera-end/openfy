package app.openfy.android

import app.openfy.android.ui.RecentSearches
import app.openfy.android.ui.foldForSearch
import kotlinx.serialization.json.*
import org.junit.Assert.assertEquals
import org.junit.Test

class RecentSearchesContractTest {
    private val fixture = Json.parseToJsonElement(
        javaClass.classLoader!!.getResourceAsStream("recent-searches-contract.json")!!.bufferedReader().use { it.readText() }
    ).jsonObject

    private fun check(group: String, apply: (List<String>, String) -> List<String>) {
        for (case in fixture.getValue(group).jsonArray.map { it.jsonObject }) {
            fun list(name: String) = case.getValue(name).jsonArray.map { it.jsonPrimitive.content }
            assertEquals(case.getValue("name").jsonPrimitive.content, list("result"),
                apply(list("items"), case["query"]?.jsonPrimitive?.content.orEmpty()))
        }
    }

    @Test fun matchesSharedContract() {
        assertEquals(fixture.getValue("maxCount").jsonPrimitive.int, RecentSearches.maxCount)
        for (case in fixture.getValue("key").jsonArray.map { it.jsonObject })
            assertEquals(case.getValue("output").jsonPrimitive.content, foldForSearch(case.getValue("input").jsonPrimitive.content))
        check("record", RecentSearches::record)
        check("remove", RecentSearches::remove)
        check("restore") { items, _ -> RecentSearches.restore(items) }
    }
}

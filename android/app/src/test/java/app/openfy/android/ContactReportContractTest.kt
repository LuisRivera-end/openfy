package app.openfy.android

import app.openfy.android.ui.ContactReport
import kotlinx.serialization.json.*
import org.junit.Assert.assertEquals
import org.junit.Test

class ContactReportContractTest {
    private val fixture = Json.parseToJsonElement(
        javaClass.classLoader!!.getResourceAsStream("contact-report-contract.json")!!.bufferedReader().use { it.readText() }
    ).jsonObject

    private fun rows(name: String) = fixture.getValue(name).jsonArray.map { it.jsonObject }
    private fun JsonObject.text(name: String) = getValue(name).jsonPrimitive.content
    private fun JsonObject.strings(name: String) = getValue(name).jsonArray.map { it.jsonPrimitive.content }
    private fun JsonObject.lines(name: String) = getValue(name).jsonArray.map { it.jsonArray[0].jsonPrimitive.content to it.jsonArray[1].jsonPrimitive.content }

    @Test fun matchesSharedContract() {
        assertEquals(fixture.text("address"), ContactReport.Address)
        assertEquals(fixture.getValue("maxLogChars").jsonPrimitive.int, ContactReport.MaxLogChars)
        assertEquals(fixture.strings("platforms"), ContactReport.platforms)
        assertEquals(true, "macOS" in ContactReport.platforms)
        assertEquals(fixture.strings("areas"), ContactReport.areas.keys.toList())
        assertEquals(fixture.strings("frequencies"), ContactReport.frequencies)
        for (row in rows("subject")) assertEquals(row.text("result"),
            ContactReport.subject(row.text("kind") == "bug", row.text("area"), row.text("platform"), row.text("version"), row.text("build")))
        for (row in rows("redact")) {
            assertEquals(row.text("output"), ContactReport.redact(row.text("input")))
            assertEquals(row.text("output"), ContactReport.redact(row.text("output")))
        }
        for (row in rows("message")) assertEquals(row.text("result"), ContactReport.message(row.lines("fields")))
        for (row in rows("errors")) assertEquals(row.strings("result"), ContactReport.recentErrors(row.text("input")))
        for (row in rows("tail")) assertEquals(row.text("result"), ContactReport.tail(row.text("input"), row.getValue("limit").jsonPrimitive.int))
        for (row in rows("report")) assertEquals(row.text("result"),
            ContactReport.report(row.text("subject"), row.text("message"), row.lines("technical"), row.lines("logs")))
    }

    @Test fun emailCarriesTheWholeMessage() {
        val message = "á".repeat(4000)
        assertEquals("$message\n\nOpenfy: 1\n\ne1\ne2", ContactReport.body(message, listOf("Openfy" to "1", "Vacío" to " "), listOf("e1", "e2")))
        assertEquals("idea", ContactReport.body("idea", emptyList(), emptyList()))
    }
}

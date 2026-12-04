package app.openfy.android

import app.openfy.android.ui.ColorfulIntroId
import app.openfy.android.ui.ReleaseNote
import app.openfy.android.ui.ReleaseNoteItem
import app.openfy.android.ui.ReleaseNotes
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ReleaseNotesTest {
    private fun loadContract() = javaClass.classLoader!!
        .getResourceAsStream("release-notes-contract.json")!!
        .bufferedReader()
        .use { Json.parseToJsonElement(it.readText()).jsonObject }

    @Test
    fun releasesSinceMatchesSharedContract() {
        val contract = loadContract()
        val releases = contract.getValue("releases").jsonArray.map { version ->
            ReleaseNote(version = version.jsonPrimitive.content, date = "2026-12-04")
        }
        val cases = contract.getValue("cases").jsonArray.map { it.jsonObject }
        assertTrue("Expected non-empty release-notes cases", cases.isNotEmpty())

        for (case in cases) {
            val name = case.getValue("name").jsonPrimitive.content
            val lastSeen = case["lastSeen"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull
            val current = case.getValue("current").jsonPrimitive.content
            val expected = case.getValue("expected").jsonArray.map { it.jsonPrimitive.content }

            val actual = ReleaseNotes.releasesSince(releases, lastSeen, current).map { it.version }
            assertEquals("releasesSince case '$name'", expected, actual)
        }
    }

    @Test
    fun introForMatchesSharedContract() {
        val contract = loadContract()
        val intros = contract.getValue("intros").jsonObject.mapValues { (_, v) -> v.jsonPrimitive.content }
        val releases = contract.getValue("releases").jsonArray.map { el ->
            val version = el.jsonPrimitive.content
            ReleaseNote(version = version, date = "2026-12-04", intro = intros[version])
        }
        val introCases = contract.getValue("introCases").jsonArray.map { it.jsonObject }
        assertTrue("Expected non-empty intro cases", introCases.isNotEmpty())

        for (case in introCases) {
            val name = case.getValue("name").jsonPrimitive.content
            val lastSeen = case["lastSeen"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull
            val current = case.getValue("current").jsonPrimitive.content
            val expected = case["expected"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull

            val actual = ReleaseNotes.introFor(releases, lastSeen, current)
            assertEquals("introFor case '$name'", expected, actual)
        }
    }

    @Test
    fun historyIntroForMatchesSharedContract() {
        val contract = loadContract()
        val intros = contract.getValue("intros").jsonObject.mapValues { (_, v) -> v.jsonPrimitive.content }
        val releases = contract.getValue("releases").jsonArray.map { el ->
            val version = el.jsonPrimitive.content
            ReleaseNote(version = version, date = "2026-12-04", intro = intros[version])
        }
        for (case in contract.getValue("historyIntroCases").jsonArray.map { it.jsonObject }) {
            val name = case.getValue("name").jsonPrimitive.content
            val current = case.getValue("current").jsonPrimitive.content
            val expected = case["expected"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull
            assertEquals("historyIntroFor case '$name'", expected, ReleaseNotes.historyIntroFor(releases, current))
        }
    }

    @Test
    fun resolvesFirstInstallDebugRunsAndUpgrades() {
        val catalog = listOf(
            ReleaseNote(
                version = "0.9.0",
                date = "2026-12-04",
                summary = "Colorful",
                intro = ColorfulIntroId,
                items = listOf(ReleaseNoteItem("new", "Colores por estilo")),
            ),
            ReleaseNote(
                version = "0.8.6",
                date = "2026-12-03",
                summary = "Corrección de arranque",
                items = listOf(ReleaseNoteItem("fixed", "Cola guardada")),
            ),
            ReleaseNote(
                version = "0.8.5",
                date = "2026-12-03",
                items = listOf(ReleaseNoteItem("new", "AutoMix")),
            ),
        )

        // First install on a version without intro: store silently, show nothing.
        val silentFirst = ReleaseNotes.resolvePending(
            releases = catalog,
            lastSeen = null,
            currentVersionName = "0.8.6-debug",
            hasPreviousInstall = false,
        )
        assertNotNull(silentFirst)
        assertTrue(silentFirst!!.persistSilently)
        assertEquals("0.8.6", silentFirst.currentVersion)
        assertTrue(silentFirst.releases.isEmpty())
        assertNull(silentFirst.intro)

        // First install on a version with intro: play intro and show notes sheet.
        val introFirst = ReleaseNotes.resolvePending(
            releases = catalog,
            lastSeen = null,
            currentVersionName = "0.9.0-debug",
            hasPreviousInstall = false,
        )
        assertNotNull(introFirst)
        assertFalse(introFirst!!.persistSilently)
        assertEquals("0.9.0", introFirst.currentVersion)
        assertEquals(ColorfulIntroId, introFirst.intro)
        assertEquals("0.9.0", introFirst.introRelease?.version)
        assertEquals(listOf("0.9.0"), introFirst.releases.map { it.version })
        assertNull(introFirst.sinceVersion)

        // Returning install without stored lastSeen on a non-intro version: show sheet only.
        val upgradingWithoutHistory = ReleaseNotes.resolvePending(
            releases = catalog,
            lastSeen = null,
            currentVersionName = "0.8.6",
            hasPreviousInstall = true,
        )
        assertNotNull(upgradingWithoutHistory)
        assertFalse(upgradingWithoutHistory!!.persistSilently)
        assertNull(upgradingWithoutHistory.intro)
        assertEquals(listOf("0.8.6"), upgradingWithoutHistory.releases.map { it.version })

        // Subsequent launch (or debug run) after dismissing: nothing to show or persist.
        val alreadySeen = ReleaseNotes.resolvePending(
            releases = catalog,
            lastSeen = "0.9.0",
            currentVersionName = "0.9.0-debug",
            hasPreviousInstall = true,
        )
        assertNull(alreadySeen)

        // Multi-version jump carries sinceVersion and newest intro.
        val multiJump = ReleaseNotes.resolvePending(
            releases = catalog,
            lastSeen = "0.8.5",
            currentVersionName = "0.9.0-debug",
            hasPreviousInstall = true,
        )
        assertNotNull(multiJump)
        assertFalse(multiJump!!.persistSilently)
        assertEquals("0.8.5", multiJump.sinceVersion)
        assertEquals(listOf("0.9.0", "0.8.6"), multiJump.releases.map { it.version })
        assertEquals(ColorfulIntroId, multiJump.intro)
        assertEquals("0.9.0", multiJump.introRelease?.version)
    }

    @Test
    fun parsesCatalogFormatsDatesAndLabels() {
        val raw = """
            {
              "releases": [
                {
                  "version": "0.9.0",
                  "date": "2026-12-04",
                  "intro": "colorful",
                  "summary": "Colorful: 12 colores.",
                  "items": [
                    { "type": "new", "text": "Fila Color" },
                    { "type": "improved", "text": "Nombres cortos" },
                    { "type": "fixed", "text": "Contraste" }
                  ]
                }
              ]
            }
        """.trimIndent()
        val parsed = ReleaseNotes.parseCatalog(raw)
        assertEquals(1, parsed.size)
        assertEquals("0.9.0", parsed[0].version)
        assertEquals("colorful", parsed[0].intro)
        assertEquals(3, parsed[0].items.size)

        assertEquals("Nuevo", ReleaseNotes.labelForType("new"))
        assertEquals("Mejora", ReleaseNotes.labelForType("improved"))
        assertEquals("Arreglo", ReleaseNotes.labelForType("fixed"))
        assertEquals("4 de diciembre de 2026", ReleaseNotes.formatDate("2026-12-04", "es-MX"))
        assertEquals("December 4, 2026", ReleaseNotes.formatDate("2026-12-04", "en-US"))
        assertEquals("not-a-date", ReleaseNotes.formatDate("not-a-date", "es-MX"))
        assertEquals("0.9.0", ReleaseNotes.normalizeAppVersion("0.9.0-debug"))
        assertEquals("0.9.0", ReleaseNotes.normalizeAppVersion(" 0.9.0 "))
    }
}

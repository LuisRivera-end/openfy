package app.openfy.android

import app.openfy.android.data.Song
import app.openfy.android.sync.ManualSyncAddress
import app.openfy.android.sync.PAIRING_CODE_ALPHABET
import app.openfy.android.sync.PAIRING_CODE_LENGTH
import app.openfy.android.sync.PATH_EVENTS
import app.openfy.android.sync.PATH_EXCHANGE
import app.openfy.android.sync.PATH_PAIR
import app.openfy.android.sync.PREFERRED_SYNC_PORT
import app.openfy.android.sync.SYNC_SERVICE_TYPE
import app.openfy.android.sync.SyncEvents
import app.openfy.android.sync.SyncPreferences
import app.openfy.android.sync.TelemetryCodec
import app.openfy.android.sync.formatPairingCode
import app.openfy.android.sync.isValidPairingCode
import app.openfy.android.sync.isValidSpkiPin
import app.openfy.android.sync.mergeSyncPreferences
import app.openfy.android.sync.normalizePairingCode
import app.openfy.android.sync.parseManualAddress
import app.openfy.android.sync.parsePairingPayload
import app.openfy.android.sync.spkiPin
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.longOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Base64

class LanSyncContractTest {
    private fun loadContract(): JsonObject =
        javaClass.classLoader!!.getResourceAsStream("lan-sync-contract.json")!!
            .bufferedReader().use { Json.parseToJsonElement(it.readText()).jsonObject }

    @Test
    fun constantsAndPathsMatchContract() {
        val contract = loadContract()
        assertEquals(1, contract.getValue("version").jsonPrimitive.int)
        assertEquals(contract.getValue("serviceType").jsonPrimitive.content, SYNC_SERVICE_TYPE)
        assertEquals(contract.getValue("preferredPort").jsonPrimitive.int, PREFERRED_SYNC_PORT)
        val paths = contract.getValue("paths").jsonObject
        assertEquals(paths.getValue("pair").jsonPrimitive.content, PATH_PAIR)
        assertEquals(paths.getValue("exchange").jsonPrimitive.content, PATH_EXCHANGE)
        assertEquals(paths.getValue("events").jsonPrimitive.content, PATH_EVENTS)
    }

    @Test
    fun pairingCodeRulesMatchAllContractCases() {
        val pairingCode = loadContract().getValue("pairingCode").jsonObject
        assertEquals(pairingCode.getValue("alphabet").jsonPrimitive.content, PAIRING_CODE_ALPHABET)
        assertEquals(pairingCode.getValue("length").jsonPrimitive.int, PAIRING_CODE_LENGTH)

        for (item in pairingCode.getValue("normalize").jsonArray.map { it.jsonObject }) {
            val input = item.getValue("input").jsonPrimitive.content
            val output = item.getValue("output").jsonPrimitive.content
            assertEquals(output, normalizePairingCode(input))
            assertTrue("Expected valid pairing code for $input", isValidPairingCode(input))
        }

        for (item in pairingCode.getValue("format").jsonArray.map { it.jsonObject }) {
            val input = item.getValue("input").jsonPrimitive.content
            val output = item.getValue("output").jsonPrimitive.content
            assertEquals(output, formatPairingCode(input))
        }

        for (invalid in pairingCode.getValue("invalid").jsonArray.map { it.jsonPrimitive.content }) {
            assertFalse("Expected invalid pairing code for $invalid", isValidPairingCode(invalid))
        }
    }

    @Test
    fun spkiPinMatchesAllContractCases() {
        val pinSection = loadContract().getValue("pin").jsonObject
        for (item in pinSection.getValue("cases").jsonArray.map { it.jsonObject }) {
            val spkiDer = Base64.getDecoder().decode(item.getValue("spkiDerBase64").jsonPrimitive.content)
            val expectedPin = item.getValue("pin").jsonPrimitive.content
            val computed = spkiPin(spkiDer)
            assertEquals(expectedPin, computed)
            assertTrue(isValidSpkiPin(computed))
        }
    }

    @Test
    fun qrPayloadParsingMatchesAllValidAndInvalidContractCases() {
        val qr = loadContract().getValue("qrPayload").jsonObject

        for (item in qr.getValue("valid").jsonArray.map { it.jsonObject }) {
            val text = item.getValue("text").jsonPrimitive.content
            val expected = item.getValue("parsed").jsonObject
            val parsed = parsePairingPayload(text)
            assertNotNull("Expected valid QR payload for $text", parsed)
            parsed!!
            assertEquals(expected.getValue("v").jsonPrimitive.int, parsed.v)
            assertEquals(expected.getValue("id").jsonPrimitive.content, parsed.id)
            assertEquals(expected.getValue("name").jsonPrimitive.content, parsed.name)
            assertEquals(
                expected.getValue("ips").jsonArray.map { it.jsonPrimitive.content },
                parsed.ips,
            )
            assertEquals(expected.getValue("port").jsonPrimitive.int, parsed.port)
            assertEquals(expected.getValue("pin").jsonPrimitive.content, parsed.pin)
            assertEquals(expected.getValue("code").jsonPrimitive.content, parsed.code)
        }

        for (item in qr.getValue("invalid").jsonArray.map { it.jsonObject }) {
            val reason = item.getValue("reason").jsonPrimitive.content
            val text = item.getValue("text").jsonPrimitive.content
            assertNull("Expected null for invalid QR ($reason)", parsePairingPayload(text))
        }
    }

    @Test
    fun manualAddressParsingMatchesAllContractCases() {
        val manual = loadContract().getValue("manualAddress").jsonObject

        for (item in manual.getValue("valid").jsonArray.map { it.jsonObject }) {
            val input = item.getValue("input").jsonPrimitive.content
            val expectedHost = item.getValue("host").jsonPrimitive.content
            val expectedPort = item.getValue("port").jsonPrimitive.int
            assertEquals(
                ManualSyncAddress(expectedHost, expectedPort),
                parseManualAddress(input),
            )
        }

        for (invalid in manual.getValue("invalid").jsonArray.map { it.jsonPrimitive.content }) {
            assertNull("Expected null for invalid manual address '$invalid'", parseManualAddress(invalid))
        }
    }

    @Test
    fun portableEntryMatchesAllContractCases() {
        val cases = loadContract().getValue("portableEntry").jsonObject.getValue("cases").jsonArray.map { it.jsonObject }
        for (item in cases) {
            val track = item.getValue("track").jsonObject
            val expectedPortable = item.getValue("portable").jsonObject
            val expectedKey = item.getValue("key").jsonPrimitive.content

            val song = Song(
                id = track.getValue("id").jsonPrimitive.content,
                source = "local",
                title = track.getValue("title").jsonPrimitive.content,
                artist = track.getValue("artist").jsonPrimitive.content,
                album = track["album"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                duration = track["durationMs"]?.jsonPrimitive?.longOrNull ?: 0L,
                path = track["path"]?.jsonPrimitive?.contentOrNull ?: track["uri"]?.jsonPrimitive?.contentOrNull,
                hash = track.getValue("hash").jsonPrimitive.content,
            )
            val result = TelemetryCodec.trackEntryForSong(song)
            assertNotNull(result)
            val (actualKey, actualEntry) = result!!
            assertEquals(expectedKey, actualKey)
            assertEquals(expectedPortable, actualEntry)
            assertFalse(actualEntry.containsKey("id"))
            assertFalse(actualEntry.containsKey("path"))
            assertFalse(actualEntry.containsKey("uri"))
        }
    }

    @Test
    fun preferenceMergingMatchesAllContractCases() {
        val cases = loadContract().getValue("preferences").jsonObject.getValue("cases").jsonArray.map { it.jsonObject }
        for (item in cases) {
            val stored = item.getValue("stored").jsonObject.toPreferences()
            val incoming = item.getValue("incoming").jsonObject.toPreferences()
            val expected = item.getValue("result").jsonObject.toPreferences()
            assertEquals(expected, mergeSyncPreferences(stored, incoming))
        }
    }

    @Test
    fun sseExampleMatchesParser() {
        val example = loadContract().getValue("events").jsonObject.getValue("example").jsonPrimitive.content
        val lines = example.trim().lines()
        val eventName = lines.first { it.startsWith("event:") }.substringAfter("event:").trim()
        val data = lines.first { it.startsWith("data:") }.substringAfter("data:").trimStart()
        assertTrue(SyncEvents.isSyncAvailableEvent(eventName, data))
    }

    private fun JsonObject.toPreferences(): SyncPreferences = SyncPreferences(
        syncLibrary = getValue("syncLibrary").jsonPrimitive.boolean,
        syncTelemetry = getValue("syncTelemetry").jsonPrimitive.boolean,
        telemetryConfirmedAt = getValue("telemetryConfirmedAt").jsonPrimitive.long,
        preferencesUpdatedAt = getValue("preferencesUpdatedAt").jsonPrimitive.long,
    )
}

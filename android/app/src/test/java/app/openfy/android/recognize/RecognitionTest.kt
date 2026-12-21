package app.openfy.android.recognize

import java.util.UUID
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class RecognitionTest {
    @Test fun recognitionParsesRedactedTrackAndRejectsMalformedResponses() {
        val fixture = javaClass.classLoader!!.getResourceAsStream("recognition-response.json")!!
            .bufferedReader().use { it.readText() }
        val track = parseIdentification(fixture)!!
        assertEquals(IdentifiedTrack("Horizonte", "Luna del Sur", "Mar", "MXABC2600001", null), track)
        assertEquals("Luna del Sur", track.params()["artists"]!!.jsonArray.single().jsonPrimitive.content)
        assertNull(parseIdentification("""{"matches":[]}"""))
        assertThrows(IllegalArgumentException::class.java) { parseIdentification("{}") }
        assertThrows(IllegalArgumentException::class.java) { parseIdentification("""{"track":{"title":" "}}""") }
    }

    @Test fun requestContainsFingerprintOnly() {
        val id = UUID.randomUUID()
        assertTrue(endpoint(id).startsWith("https://amp.shazam.com/discovery/v5/en/US/android/-/tag/$id/"))
        val body = signatureRequest("data:test", 48000, 123, "UTC")
        assertEquals(setOf("timestamp", "timezone", "signature"), body.keys)
        val sig = body.getValue("signature").jsonObject
        assertEquals(3000, sig.getValue("samplems").jsonPrimitive.int)
        assertEquals(setOf("uri", "samplems", "timestamp"), sig.keys)
    }

    @Test fun samplesStopOnFirstMatchOrAtTwelveSeconds() = runBlocking {
        val samples = (1..6).asFlow().map { ShortArray(CHUNK * it) }
        val requests = mutableListOf<Int>()
        val match = IdentifiedTrack("Horizonte", "Luna del Sur", null, null, null)
        assertEquals(match, identifyFirst(samples) {
            requests += it.size / SAMPLE_RATE
            if (requests.size == 2) match else null
        })
        assertEquals(listOf(2, 4), requests)
        requests.clear()
        assertNull(identifyFirst(samples) { requests += it.size / SAMPLE_RATE; null })
        assertEquals(listOf(2, 4, 6, 8, 10, 12), requests)
    }

    @Test fun finalWindowCanBeShortenedByInputLatency() = runBlocking {
        val snapshots = flowOf(ShortArray(160000), ShortArray(189200))
        val counts = mutableListOf<Int>()
        assertNull(identifyFirst(snapshots) { counts += it.size; null })
        assertEquals(listOf(160000, 189200), counts)
    }

    @Test fun cancellationReleasesProducer() = runBlocking {
        var released = false
        val waiting = CompletableDeferred<Unit>()
        val task = launch {
            identifyFirst(flow {
                try { emit(ShortArray(CHUNK)) } finally { released = true }
            }) { waiting.complete(Unit); awaitCancellation() }
        }
        waiting.await()
        task.cancelAndJoin()
        assertTrue(released)
    }
}

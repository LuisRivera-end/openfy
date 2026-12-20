package app.openfy.android

import app.openfy.android.data.ListeningRow
import app.openfy.android.data.ListeningSessionRow
import app.openfy.android.data.Song
import app.openfy.android.data.SyncMeta
import app.openfy.android.playback.ActiveSessionTracker
import app.openfy.android.playback.ListeningClock
import app.openfy.android.recap.buildRecapFromLibrary
import app.openfy.android.sync.TelemetryCodec
import app.openfy.android.sync.TelemetryStore
import app.openfy.android.sync.TelemetrySync
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.util.UUID

private class FakeTelemetryStore : TelemetryStore {
    val metaMap = linkedMapOf<String, String>()
    val sessions = linkedMapOf<String, ListeningSessionRow>()
    val listeningMap = linkedMapOf<String, ListeningRow>()
    val songsMap = linkedMapOf<String, Song>()

    override suspend fun <T> withTransaction(block: suspend () -> T): T = block()
    override suspend fun meta(key: String): String? = metaMap[key]
    override suspend fun putMeta(row: SyncMeta) { metaMap[row.key] = row.value }
    override suspend fun session(id: String): ListeningSessionRow? = sessions[id]
    override suspend fun upsertSession(row: ListeningSessionRow) { sessions[row.id] = row }
    override suspend fun pendingSessions(limit: Int): List<ListeningSessionRow> =
        sessions.values
            .filter { !it.remote && it.sequence > it.syncedSequence }
            .sortedWith(compareBy({ it.updatedAt }, { it.id }))
            .take(limit)
    override suspend fun remoteSessions(): List<ListeningSessionRow> = sessions.values.filter { it.remote }
    override suspend fun ownSessions(): List<ListeningSessionRow> = sessions.values.filter { !it.remote }
    override suspend fun deleteRemoteSessions() {
        sessions.entries.removeIf { it.value.remote }
    }
    override suspend fun resetSyncedSequences() {
        sessions.replaceAll { _, row -> if (!row.remote) row.copy(syncedSequence = 0) else row }
    }
    override suspend fun acknowledgeSession(id: String, sequence: Int) {
        val row = sessions[id] ?: return
        if (!row.remote && row.syncedSequence < sequence && row.sequence >= sequence) {
            sessions[id] = row.copy(syncedSequence = sequence)
        }
    }
    override suspend fun listening(id: String): ListeningRow? = listeningMap[id]
    override suspend fun listeningRows(): List<ListeningRow> = listeningMap.values.toList()
    override suspend fun putListening(row: ListeningRow) { listeningMap[row.id] = row }
    override suspend fun deleteListening(id: String) { listeningMap.remove(id) }
    override suspend fun songs(): List<Song> = songsMap.values.toList()
    override suspend fun songByHash(hash: String): Song? = songsMap.values.firstOrNull { it.hash == hash }
}

class TelemetrySyncTest {
    private fun loadLanContract(): JsonObject =
        javaClass.classLoader!!.getResourceAsStream("lan-sync-contract.json")!!
            .bufferedReader().use { Json.parseToJsonElement(it.readText()).jsonObject }

    private fun assertValidServerWireSession(wire: JsonObject) {
        val id = wire.getValue("id").jsonPrimitive.content
        val deviceId = wire.getValue("deviceId").jsonPrimitive.content
        UUID.fromString(id)
        UUID.fromString(deviceId)
        assertTrue(wire.getValue("sequence").jsonPrimitive.int >= 1)
        val startedAt = wire.getValue("startedAt").jsonPrimitive.long
        val updatedAt = wire.getValue("updatedAt").jsonPrimitive.long
        val listenedMs = wire.getValue("listenedMs").jsonPrimitive.long
        assertTrue("updatedAt >= startedAt", updatedAt >= startedAt)
        assertTrue("listenedMs <= updatedAt - startedAt + 1000", listenedMs <= updatedAt - startedAt + 1000L)

        val daysObj = wire.getValue("days").jsonObject
        val startDay = TelemetryCodec.listeningDay(startedAt)
        val endDay = TelemetryCodec.listeningDay(updatedAt)
        var sum = 0L
        for ((day, elem) in daysObj) {
            assertTrue("day format $day", Regex("^\\d{4}-\\d{2}-\\d{2}$").matches(day))
            assertTrue("day >= startDay ($day >= $startDay)", day >= startDay)
            assertTrue("day <= endDay ($day <= $endDay)", day <= endDay)
            val ms = elem.jsonPrimitive.long
            assertTrue("day ms in range", ms in 0L..86_400_000L)
            sum += ms
        }
        assertEquals("days sum == listenedMs", listenedMs, sum)

        val durationElem = wire.getValue("durationMs")
        val durationMs = if (durationElem is JsonNull) null else durationElem.jsonPrimitive.long
        if (durationMs != null) {
            assertTrue("durationMs in range", durationMs in 1L..86_400_000L)
        }

        val qualifiedElem = wire.getValue("qualifiedAt")
        val qualifiedAt = if (qualifiedElem is JsonNull) null else qualifiedElem.jsonPrimitive.long
        if (qualifiedAt != null) {
            assertNotNull("qualifiedAt requires durationMs", durationMs)
            assertTrue("listenedMs >= 0.9 * durationMs", listenedMs.toDouble() >= durationMs!! * 0.9)
            assertTrue("qualifiedAt in [startedAt, updatedAt]", qualifiedAt in startedAt..updatedAt)
        }

        assertFalse(wire.containsKey("synthetic"))
        assertFalse(wire.containsKey("remote"))
        assertFalse(wire.containsKey("syncedSequence"))
        assertFalse(wire.containsKey("trackKey"))
    }

    @Test
    fun portableEntriesMatchLanSyncContractFixture() {
        val contract = loadLanContract()
        val cases = contract.getValue("portableEntry").jsonObject.getValue("cases").jsonArray
        for (elem in cases) {
            val caseObj = elem.jsonObject
            val track = caseObj.getValue("track").jsonObject
            val expectedPortable = caseObj.getValue("portable").jsonObject
            val expectedKey = caseObj.getValue("key").jsonPrimitive.content

            val song = Song(
                id = track.getValue("id").jsonPrimitive.content,
                title = track.getValue("title").jsonPrimitive.content,
                artist = track.getValue("artist").jsonPrimitive.content,
                album = track["album"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull.orEmpty(),
                duration = track["durationMs"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.longOrNull ?: 0L,
                source = "local",
                path = track["path"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull,
                hash = track.getValue("hash").jsonPrimitive.content.lowercase(),
            )
            val (actualKey, actualPortable) = TelemetryCodec.trackEntryForSong(song)!!
            assertEquals(expectedKey, actualKey)
            assertEquals(expectedPortable, actualPortable)
            assertFalse(actualPortable.containsKey("id"))
            assertFalse(actualPortable.containsKey("path"))
            assertFalse(actualPortable.containsKey("uri"))
        }
    }

    @Test
    fun clockAndSessionTrackerSplitMexicoCityMidnightAndRespectWireRules() {
        val clock = ListeningClock()
        val tracker = ActiveSessionTracker(
            songId = "youtube:abc12345678",
            contextJson = TelemetryCodec.sanitizeWireContext("""{"kind":"album","id":"local:1","title":"Local"}"""),
            fallbackTitle = "Tema",
            fallbackArtist = "Artista",
            fallbackAlbum = null,
            fallbackArtwork = null,
        )
        // Local album/artist context must be dropped from wire context.
        val t0 = Instant.parse("2026-12-07T05:59:30Z").toEpochMilli() // 2026-12-06 23:59:30 MX
        clock.reset(0L, 1_000L, t0, true)

        val t1 = Instant.parse("2026-12-07T06:00:30Z").toEpochMilli() // 2026-12-07 00:00:30 MX
        val (days1, counted1) = clock.sample(60_000L, 100_000L, 61_000L, t1, true)
        assertEquals(mapOf("2026-12-06" to 30_000L, "2026-12-07" to 30_000L), days1)
        assertFalse(counted1)
        tracker.record(days1, counted1, t1, 100_000L)

        val t2 = Instant.parse("2026-12-07T06:01:05Z").toEpochMilli()
        val (days2, counted2) = clock.sample(95_000L, 100_000L, 96_000L, t2, true)
        assertTrue(counted2)
        tracker.record(days2, counted2, t2, 100_000L)

        val snap = tracker.drainSnapshot()!!
        assertEquals(1, snap.sequence)
        assertEquals(95_000L, snap.listenedMs)
        assertEquals(mapOf("2026-12-06" to 30_000L, "2026-12-07" to 65_000L), snap.days)
        assertEquals(t2, snap.qualifiedAt)
        assertNull(snap.contextJson)

        val wire = TelemetryCodec.toWireJson(
            ListeningSessionRow(
                id = snap.id,
                deviceId = UUID.randomUUID().toString(),
                sequence = snap.sequence,
                trackKey = "youtube:abc12345678",
                entryJson = """{"source":"youtube","song":{"videoId":"abc12345678","title":"Tema","artists":["Artista"],"album":null,"artwork":null,"duration":100}}""",
                startedAt = snap.startedAt,
                updatedAt = snap.updatedAt,
                durationMs = snap.durationMs,
                listenedMs = snap.listenedMs,
                daysJson = TelemetryCodec.encodeDays(snap.days),
                qualifiedAt = snap.qualifiedAt,
                contextJson = snap.contextJson,
            )
        )!!
        assertValidServerWireSession(wire)
        assertFalse(wire.containsKey("context"))
    }

    @Test
    fun applyRemoteIsIdempotentAppliesOnlyDeltasAndPurgeRemoteReversesCleanly() = runBlocking {
        val store = FakeTelemetryStore()
        val sync = TelemetrySync(store)
        val ownDeviceId = sync.listeningDeviceId()
        assertEquals(ownDeviceId, sync.listeningDeviceId())

        val localHash = "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
        val localSongId = "0b7f9d5e-3c1a-4e2b-8f6d-9a1c2e3f4b5d"
        store.songsMap[localSongId] = Song(
            id = localSongId,
            title = "Canción local",
            artist = "Artista",
            album = "Álbum",
            duration = 215_000L,
            source = "local",
            hash = localHash,
        )
        // Own pre-existing listening on 2026-12-07 for the same local song.
        val ownStartedAt = Instant.parse("2026-12-07T16:00:00Z").toEpochMilli()
        val ownUpdatedAt = ownStartedAt + 50_000L
        store.listeningMap["2026-12-07:$localSongId"] = ListeningRow(
            id = "2026-12-07:$localSongId",
            songId = localSongId,
            day = "2026-12-07",
            listenedMs = 50_000L,
            plays = 0,
            lastPlayedAt = ownUpdatedAt,
        )
        val ownSessionId = UUID.randomUUID().toString()
        store.sessions[ownSessionId] = ListeningSessionRow(
            id = ownSessionId,
            deviceId = ownDeviceId,
            sequence = 1,
            trackKey = "portable:$localHash",
            entryJson = TelemetryCodec.trackEntryForSong(store.songsMap[localSongId]!!)!!.second.toString(),
            startedAt = ownStartedAt,
            updatedAt = ownUpdatedAt,
            durationMs = 215_000L,
            listenedMs = 50_000L,
            daysJson = """{"2026-12-07":50000}""",
            qualifiedAt = null,
            synthetic = false,
            remote = false,
            syncedSequence = 0,
        )

        val remoteDeviceId = UUID.randomUUID().toString()
        val remoteSessionLocalId = UUID.randomUUID().toString()
        val remoteSessionUnmatchedId = UUID.randomUUID().toString()
        val unmatchedHash = "2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae"

        val remoteStart1 = Instant.parse("2026-12-07T18:00:00Z").toEpochMilli()
        val remoteV1 = buildJsonObject {
            put("id", remoteSessionLocalId)
            put("deviceId", remoteDeviceId)
            put("sequence", 1)
            put("entry", TelemetryCodec.portableEntry(localHash, "Canción local", "Artista", "Álbum", 215_000L))
            put("startedAt", remoteStart1)
            put("updatedAt", remoteStart1 + 100_000L)
            put("durationMs", 215_000L)
            put("listenedMs", 100_000L)
            put("days", buildJsonObject { put("2026-12-07", 100_000L) })
            put("qualifiedAt", JsonNull)
        }
        val remoteStart2 = Instant.parse("2026-12-07T19:00:00Z").toEpochMilli()
        val remoteUnmatched = buildJsonObject {
            put("id", remoteSessionUnmatchedId)
            put("deviceId", remoteDeviceId)
            put("sequence", 1)
            put("entry", TelemetryCodec.portableEntry(unmatchedHash, "Remota sin copia", "Artista R", null, 180_000L))
            put("startedAt", remoteStart2)
            put("updatedAt", remoteStart2 + 170_000L)
            put("durationMs", 180_000L)
            put("listenedMs", 170_000L)
            put("days", buildJsonObject { put("2026-12-07", 170_000L) })
            put("qualifiedAt", remoteStart2 + 170_000L)
        }

        sync.applyRemote(listOf(remoteV1, remoteUnmatched))
        assertEquals(150_000L, store.listeningMap["2026-12-07:$localSongId"]!!.listenedMs)
        assertEquals(0, store.listeningMap["2026-12-07:$localSongId"]!!.plays)
        assertEquals(170_000L, store.listeningMap["2026-12-07:portable:$unmatchedHash"]!!.listenedMs)
        assertEquals(1, store.listeningMap["2026-12-07:portable:$unmatchedHash"]!!.plays)

        // Repeating the exact same batch is a no-op.
        sync.applyRemote(listOf(remoteV1, remoteUnmatched))
        assertEquals(150_000L, store.listeningMap["2026-12-07:$localSongId"]!!.listenedMs)
        assertEquals(0, store.listeningMap["2026-12-07:$localSongId"]!!.plays)

        // Sequence 2 updates listenedMs and qualifies for the first time.
        val remoteV2 = buildJsonObject {
            put("id", remoteSessionLocalId)
            put("deviceId", remoteDeviceId)
            put("sequence", 2)
            put("entry", TelemetryCodec.portableEntry(localHash, "Canción local", "Artista", "Álbum", 215_000L))
            put("startedAt", remoteStart1)
            put("updatedAt", remoteStart1 + 200_000L)
            put("durationMs", 215_000L)
            put("listenedMs", 200_000L)
            put("days", buildJsonObject { put("2026-12-07", 200_000L) })
            put("qualifiedAt", remoteStart1 + 195_000L)
        }
        sync.applyRemote(listOf(remoteV2))
        assertEquals(250_000L, store.listeningMap["2026-12-07:$localSongId"]!!.listenedMs)
        assertEquals(1, store.listeningMap["2026-12-07:$localSongId"]!!.plays)

        // Sequence 3 adds 15s more while staying qualified -> plays does NOT increase again.
        val remoteV3 = buildJsonObject {
            put("id", remoteSessionLocalId)
            put("deviceId", remoteDeviceId)
            put("sequence", 3)
            put("entry", TelemetryCodec.portableEntry(localHash, "Canción local", "Artista", "Álbum", 215_000L))
            put("startedAt", remoteStart1)
            put("updatedAt", remoteStart1 + 215_000L)
            put("durationMs", 215_000L)
            put("listenedMs", 215_000L)
            put("days", buildJsonObject { put("2026-12-07", 215_000L) })
            put("qualifiedAt", remoteStart1 + 195_000L)
        }
        sync.applyRemote(listOf(remoteV3))
        assertEquals(265_000L, store.listeningMap["2026-12-07:$localSongId"]!!.listenedMs)
        assertEquals(1, store.listeningMap["2026-12-07:$localSongId"]!!.plays)

        // pending() only exposes own sessions, never remote sessions.
        val pendingBeforeAck = sync.pending()
        assertEquals(1, pendingBeforeAck.size)
        assertEquals(ownSessionId, pendingBeforeAck[0].getValue("id").jsonPrimitive.content)
        assertValidServerWireSession(pendingBeforeAck[0])

        sync.acknowledge(listOf(ownSessionId to 1))
        assertTrue(sync.pending().isEmpty())

        sync.resetSent()
        assertEquals(1, sync.pending().size)

        // purgeRemote removes remote sessions and restores ListeningRow exactly.
        sync.purgeRemote()
        assertTrue(store.remoteSessions().isEmpty())
        assertEquals(1, store.ownSessions().size)
        val restoredLocal = store.listeningMap["2026-12-07:$localSongId"]!!
        assertEquals(50_000L, restoredLocal.listenedMs)
        assertEquals(0, restoredLocal.plays)
        assertEquals(ownUpdatedAt, restoredLocal.lastPlayedAt)
        assertNull(store.listeningMap["2026-12-07:portable:$unmatchedHash"])
    }

    @Test
    fun historicalBackfillGeneratesDeterministicValidNonOverlappingSessionsOnce() = runBlocking {
        val store = FakeTelemetryStore()
        val sync = TelemetrySync(store)

        val ytId = "youtube:dQw4w9WgXcQ"
        store.songsMap[ytId] = Song(
            id = ytId,
            title = "Temazo",
            artist = "Rick",
            album = "Album",
            duration = 200_000L,
            source = "youtube",
            metadata = """{"videoId":"dQw4w9WgXcQ","title":"Temazo","artists":["Rick"],"album":"Album","artwork":null,"duration":200}""",
        )
        val unknownDurId = "local-no-dur"
        store.songsMap[unknownDurId] = Song(
            id = unknownDurId,
            title = "Sin duración",
            artist = "Alguien",
            duration = 0L,
            source = "local",
            hash = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        )

        store.listeningMap["2026-11-10:$ytId"] = ListeningRow(
            id = "2026-11-10:$ytId",
            songId = ytId,
            day = "2026-11-10",
            listenedMs = 390_000L,
            plays = 2,
            lastPlayedAt = 1_762_800_000_000L,
        )
        store.listeningMap["2026-11-10:$unknownDurId"] = ListeningRow(
            id = "2026-11-10:$unknownDurId",
            songId = unknownDurId,
            day = "2026-11-10",
            listenedMs = 120_000L,
            plays = 1,
            lastPlayedAt = 1_762_800_000_000L,
        )

        sync.ensureBackfill()
        assertNotNull(store.metaMap[TelemetrySync.BACKFILL_META_KEY])

        val ytSessions = store.ownSessions().filter { it.trackKey == ytId }.sortedBy { it.startedAt }
        assertEquals(2, ytSessions.size)
        assertTrue(ytSessions.all { it.synthetic })
        assertEquals(195_000L, ytSessions[0].listenedMs)
        assertEquals(195_000L, ytSessions[1].listenedMs)
        assertNotNull(ytSessions[0].qualifiedAt)
        assertNotNull(ytSessions[1].qualifiedAt)
        // Chained without overlapping and inside 2026-11-10 Mexico City.
        assertEquals(ytSessions[0].updatedAt, ytSessions[1].startedAt)
        assertEquals("2026-11-10", TelemetryCodec.listeningDay(ytSessions[0].startedAt))
        assertEquals("2026-11-10", TelemetryCodec.listeningDay(ytSessions[1].updatedAt))
        assertNotEquals(ytSessions[0].id, ytSessions[1].id)

        val unknownSessions = store.ownSessions().filter { it.trackKey == "portable:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" }
        assertEquals(1, unknownSessions.size)
        assertNotNull(unknownSessions[0].qualifiedAt)
        assertEquals(120_000L, unknownSessions[0].durationMs)
        assertEquals(120_000L, unknownSessions[0].listenedMs)

        // All backfilled sessions pass wire validation.
        val wireSessions = sync.pending()
        assertEquals(3, wireSessions.size)
        wireSessions.forEach(::assertValidServerWireSession)

        // Running ensureBackfill() a second time is a no-op, and deterministic IDs match a fresh store with same deviceId.
        val snapshotIds = ytSessions.map { it.id }
        store.listeningMap["2026-11-11:$ytId"] = ListeningRow("2026-11-11:$ytId", ytId, "2026-11-11", 50_000L, 0, 1L)
        sync.ensureBackfill()
        assertEquals(3, store.ownSessions().size)
        assertEquals(snapshotIds, store.ownSessions().filter { it.trackKey == ytId }.sortedBy { it.startedAt }.map { it.id })
    }

    @Test
    fun legacyPlayCountsSurviveRepairAndRelinkingWithoutExtraTime() = runBlocking {
        val store = FakeTelemetryStore()
        val sync = TelemetrySync(store)
        val day = "2026-11-10"
        val known = "youtube:dQw4w9WgXcQ"
        val deleted = "youtube:abcdefghijk"
        store.songsMap[known] = Song(id = known, title = "Known", duration = 200_000L)
        fun add(id: String, ms: Long, plays: Int) {
            store.listeningMap[id] = ListeningRow("$day:$id", id, day, ms, plays, 1L)
        }
        add(known, 44 * 150_000L, 44)
        add(deleted, 30 * 120_000L, 30)
        add("youtube:12345678901", 7_000L, 0)
        add("youtube:invalid", 7_000L, 1)
        sync.ensureBackfill()
        val expected = store.ownSessions().associateBy { it.id }
        assertEquals(74, expected.values.count { it.qualifiedAt != null })
        assertEquals(10_207_000L, expected.values.sumOf { it.listenedMs })
        assertEquals(1, store.songsMap.size)

        // Reproduce v1: known sessions were acknowledged but unqualified, deleted songs omitted.
        store.metaMap.remove(TelemetrySync.BACKFILL_META_KEY)
        store.metaMap["telemetry:backfill:v1"] = "1"
        store.sessions.entries.removeIf { it.value.trackKey != known }
        store.sessions.replaceAll { _, row -> row.copy(durationMs = 200_000L, qualifiedAt = null, syncedSequence = 1) }
        sync.ensureBackfill()
        assertEquals(expected.keys, store.sessions.keys)
        for ((id, row) in store.sessions) {
            val version = if (row.trackKey == known) 2 else 1
            assertEquals(expected.getValue(id).copy(sequence = version, syncedSequence = version - 1), row)
        }
        val pending = sync.pending()
        assertEquals(75, pending.size)
        pending.forEach(::assertValidServerWireSession)
        sync.acknowledge(store.ownSessions().map { it.id to it.sequence })
        sync.ensureBackfill()
        assertTrue(sync.pending().isEmpty())
        sync.resetSent()
        assertEquals(pending, sync.pending())
    }

    @Test
    fun recapUsesNonSyntheticSessionsForHoursAndResolvesPortableFallback() {
        val rows = (1..5).map { idx ->
            val songId = if (idx == 5) "portable:1111111111111111111111111111111111111111111111111111111111111111" else "youtube:track00000$idx"
            ListeningRow(
                id = "2026-11-0$idx:$songId",
                songId = songId,
                day = "2026-11-0$idx",
                listenedMs = 600_000L,
                plays = 2,
                lastPlayedAt = Instant.parse("2026-11-0${idx}T18:00:00Z").toEpochMilli(),
            )
        }
        val songMap = (1..4).associate { idx ->
            val id = "youtube:track00000$idx"
            id to Song(id = id, title = "Canción $idx", artist = "Artista $idx", album = "Álbum $idx", duration = 200_000L)
        }
        val deviceA = UUID.randomUUID().toString()
        val deviceB = UUID.randomUUID().toString()

        // 15:00 MX = 21:00 UTC; 00:00 MX = 06:00 UTC (synthetic must be ignored for hours).
        val realOwn = ListeningSessionRow(
            id = UUID.randomUUID().toString(),
            deviceId = deviceA,
            sequence = 1,
            trackKey = "youtube:track000001",
            entryJson = """{"source":"youtube","song":{"videoId":"track000001","title":"Canción 1","artists":["Artista 1"],"album":"Álbum 1","artwork":null,"duration":200}}""",
            startedAt = Instant.parse("2026-11-01T21:00:00Z").toEpochMilli(), // 15:00 MX
            updatedAt = Instant.parse("2026-11-01T21:10:00Z").toEpochMilli(),
            durationMs = 200_000L,
            listenedMs = 600_000L,
            daysJson = """{"2026-11-01":600000}""",
            synthetic = false,
            remote = false,
        )
        val realRemotePortable = ListeningSessionRow(
            id = UUID.randomUUID().toString(),
            deviceId = deviceB,
            sequence = 1,
            trackKey = "portable:1111111111111111111111111111111111111111111111111111111111111111",
            entryJson = TelemetryCodec.portableEntry(
                "1111111111111111111111111111111111111111111111111111111111111111",
                "Local del PC",
                "Artista PC",
                "Álbum PC",
                210_000L,
            ).toString(),
            startedAt = Instant.parse("2026-11-05T21:05:00Z").toEpochMilli(), // 15:05 MX
            updatedAt = Instant.parse("2026-11-05T21:15:00Z").toEpochMilli(),
            durationMs = 210_000L,
            listenedMs = 600_000L,
            daysJson = """{"2026-11-05":600000}""",
            synthetic = false,
            remote = true,
        )
        val syntheticMidnight = ListeningSessionRow(
            id = UUID.randomUUID().toString(),
            deviceId = deviceA,
            sequence = 1,
            trackKey = "youtube:track000002",
            entryJson = """{"source":"youtube","song":{"videoId":"track000002","title":"Canción 2","artists":["Artista 2"],"album":"Álbum 2","artwork":null,"duration":200}}""",
            startedAt = Instant.parse("2026-11-02T06:00:00Z").toEpochMilli(), // 00:00 MX
            updatedAt = Instant.parse("2026-11-02T06:30:00Z").toEpochMilli(),
            durationMs = 200_000L,
            listenedMs = 1_800_000L,
            daysJson = """{"2026-11-02":1800000}""",
            synthetic = true,
            remote = false,
        )

        val now = Instant.parse("2026-12-05T18:00:00Z").toEpochMilli()
        val summary = buildRecapFromLibrary(
            rows = rows,
            songMap = songMap,
            periodId = "2026-11",
            now = now,
            sessions = listOf(realOwn, realRemotePortable, syntheticMidnight),
        )!!

        assertEquals(3_000_000L, summary.totals.listenedMs)
        assertEquals(10, summary.totals.plays)
        assertEquals(5, summary.totals.distinctTracks)
        assertEquals(15, summary.habits.favoriteHour)
        assertEquals(20, summary.habits.hours[15])
        assertEquals(0, summary.habits.hours[0])
        val portableTrack = summary.top.tracks.firstOrNull {
            it.key == "portable:1111111111111111111111111111111111111111111111111111111111111111"
        }
        assertNotNull(portableTrack)
        assertEquals("Local del PC", portableTrack!!.title)
        assertEquals("Artista PC", portableTrack.artist)
        assertEquals("Álbum PC", portableTrack.album)
        assertEquals("portable", portableTrack.source)
    }

    @Test
    fun localChangesEmitsOnNotify() = runBlocking {
        val sync = TelemetrySync(FakeTelemetryStore())
        var received = false
        val job = launch {
            sync.localChanges.first()
            received = true
        }
        kotlinx.coroutines.yield()
        sync.notifyLocalChange()
        job.join()
        assertTrue(received)
    }
}

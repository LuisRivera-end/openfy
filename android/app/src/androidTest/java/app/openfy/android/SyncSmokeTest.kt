package app.openfy.android

import androidx.test.platform.app.InstrumentationRegistry
import androidx.work.WorkManager
import app.openfy.android.data.CollectionRules
import app.openfy.android.data.ListeningSessionRow
import app.openfy.android.sync.PATH_EXCHANGE
import app.openfy.android.sync.PATH_PAIR
import app.openfy.android.sync.PinnedTls
import app.openfy.android.sync.SyncErrorKind
import app.openfy.android.sync.SyncException
import app.openfy.android.sync.TelemetryCodec
import app.openfy.android.sync.parseManualAddress
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.util.UUID

class SyncSmokeTest {
    @Test
    fun realHttpsLanSyncQrTofuTelemetryIdempotencyAndSse(): Unit = runBlocking {
        val rawArg = InstrumentationRegistry.getArguments().getString("syncHost")
        assumeTrue(rawArg != null)
        val parsedHost = parseManualAddress(rawArg!!.trim().removePrefix("https://").trimEnd('/'))
        requireNotNull(parsedHost) { "Invalid syncHost instrumentation argument: $rawArg" }
        val host = parsedHost.host
        val port = parsedHost.port

        val testSecret = requireNotNull(InstrumentationRegistry.getArguments().getString("syncSecret")) {
            "Missing syncSecret instrumentation argument (scripts/android-sync-host.ts prints it)."
        }

        val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OpenfyApplication
        val tofuTls = PinnedTls.tofuClient(app.http)

        fun postJson(client: OkHttpClient, path: String, body: JsonObject = buildJsonObject {}, bearer: String? = null): JsonObject {
            val req = Request.Builder()
                .url("https://$host:$port$path")
                .post(body.toString().toRequestBody("application/json".toMediaType()))
            if (bearer != null) req.header("Authorization", "Bearer $bearer")
            // Only the /test/* control routes need the shared secret; /api/sync/v1/* does not.
            if (path.startsWith("/test/")) req.header("X-Openfy-Test-Secret", testSecret)
            return client.newCall(req.build()).execute().use { res ->
                check(res.isSuccessful) { "$path failed with HTTP ${res.code}" }
                Json.parseToJsonElement(res.body!!.string()).jsonObject
            }
        }

        val bootstrap = postJson(tofuTls.client, "/test/bootstrap")
        val pin = bootstrap.getValue("pin").jsonPrimitive.content
        val serviceId = bootstrap.getValue("serviceId").jsonPrimitive.content
        assertEquals(port, bootstrap.getValue("port").jsonPrimitive.int)
        assertTrue(bootstrap.containsKey("payload"))
        assertTrue(bootstrap.containsKey("qr"))
        val pinnedTls = PinnedTls.pinnedClient(app.http, pin)

        // Verify a wrong pin is rejected before sending credentials.
        val wrongTls = PinnedTls.pinnedClient(app.http, "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")
        val wrongResult = runCatching { postJson(wrongTls.client, "/test/state") }
        assertTrue(wrongResult.isFailure)
        assertTrue(wrongTls.isPinMismatch(wrongResult.exceptionOrNull()!!))

        // Unlinking on the phone is local; the PC owns revocation. The server keeps a non-revoked pairing bound to
        // the phone's listeningDeviceId, so the test revokes it (as the PC UI would) before re-pairing.
        fun revokeCurrentPairing() {
            val current = app.getSharedPreferences("sync", android.content.Context.MODE_PRIVATE)
                .getString("device", "").orEmpty()
            if (current.isNotEmpty()) postJson(pinnedTls.client, "/test/revoke", buildJsonObject { put("deviceId", current) })
        }
        revokeCurrentPairing()
        app.sync.unlink()
        val changed = app.repository.onChanged
        val work = WorkManager.getInstance(app)
        try {
            // 1. Pair using a valid QR payload referencing the host IP and SPKI pin.
            val qrPayload = buildJsonObject {
                put("v", 1)
                put("id", serviceId)
                put("name", "Openfy Test Host")
                put("ips", JsonArray(listOf(JsonPrimitive(host))))
                put("port", port)
                put("pin", pin)
                put("code", bootstrap.getValue("code").jsonPrimitive.content)
            }.toString()
            app.sync.pairWithQr(qrPayload)
            withTimeout(30_000) {
                while (work.getWorkInfosForUniqueWork("openfy-sync-now").get().any { !it.state.isFinished }) {
                    delay(100)
                }
            }
            work.cancelUniqueWork("openfy-sync-periodic").result.get()
            val dao = app.database.library()
            val qrPlaylist = dao.playlist(bootstrap.getValue("playlistId").jsonPrimitive.content)
            assertNotNull(qrPlaylist)
            assertEquals(listOf("youtube:abcdefghijk"), CollectionRules.entries(qrPlaylist!!.entries))
            assertTrue(dao.song("youtube:abcdefghijk")!!.favorite)

            // 2. Unlink and re-pair via short code with TOFU.
            revokeCurrentPairing()
            app.sync.unlink()
            val bootstrap2 = postJson(pinnedTls.client, "/test/bootstrap")
            app.sync.pairWithCode(host, port, bootstrap2.getValue("code").jsonPrimitive.content)
            withTimeout(30_000) {
                while (work.getWorkInfosForUniqueWork("openfy-sync-now").get().any { !it.state.isFinished }) {
                    delay(100)
                }
            }
            work.cancelUniqueWork("openfy-sync-periodic").result.get()
            app.repository.onChanged = {}
            assertEquals(pin, app.sync.state.value.let { if (it.linked) pin else "" })

            // Confirm Joint telemetry choice.
            app.sync.chooseTelemetryPreference(joint = true)
            assertTrue(app.sync.state.value.syncTelemetry)
            assertTrue(app.sync.state.value.telemetryConfirmedAt > 0L)

            // 3. Edit library + create a local listening session, then simulate mid-exchange socket drop.
            val playlist = dao.playlist(bootstrap2.getValue("playlistId").jsonPrimitive.content)!!
            val a = dao.song("youtube:abcdefghijk")!!
            val b = app.repository.saveRemote(bootstrap2.getValue("b").jsonObject)
            app.repository.savePlaylist(playlist.copy(entries = CollectionRules.encode(listOf(b.id, a.id))))
            app.repository.favorite(a)
            val local = dao.songs().firstOrNull { it.source == "local" }
            local?.let { song -> app.repository.favorite(song) }

            val now = System.currentTimeMillis()
            val startedAt = now - 110_000L
            val sessionId = UUID.randomUUID().toString()
            val ownListeningDeviceId = app.telemetry.listeningDeviceId()
            val (_, entryObj) = TelemetryCodec.trackEntryForSong(a)!!
            val day = TelemetryCodec.listeningDay(startedAt)
            dao.upsertSession(
                ListeningSessionRow(
                    id = sessionId,
                    deviceId = ownListeningDeviceId,
                    sequence = 1,
                    trackKey = a.id,
                    entryJson = entryObj.toString(),
                    startedAt = startedAt,
                    updatedAt = now,
                    durationMs = 120_000L,
                    listenedMs = 110_000L,
                    daysJson = TelemetryCodec.encodeDays(mapOf(day to 110_000L)),
                    qualifiedAt = now,
                    contextJson = null,
                    synthetic = false,
                    remote = false,
                    syncedSequence = 0,
                )
            )
            assertTrue(app.telemetry.pending().isNotEmpty())

            postJson(pinnedTls.client, "/test/drop-next")
            // A debounced background exchange (triggered by the edits above) may consume the drop instead of
            // this call, so only require that the drop was consumed by some exchange before retrying.
            runCatching { app.sync.exchange() }
            assertFalse(postJson(pinnedTls.client, "/test/state").getValue("dropPending").jsonPrimitive.content.toBoolean())
            // Retry must remain idempotent for both library operations and listening sessions.
            app.sync.exchange()

            assertTrue(dao.pending().isEmpty())
            assertTrue(app.telemetry.pending().isEmpty())
            val first = postJson(pinnedTls.client, "/test/state")
            assertEquals(0, first.getValue("favorite").jsonObject.getValue("favorite").jsonPrimitive.int)
            val ids = CollectionRules.entries(first.getValue("playlist").jsonObject.getValue("track_ids").jsonPrimitive.content)
            assertEquals(
                listOf(
                    bootstrap2.getValue("localA").jsonPrimitive.content,
                    b.id,
                    a.id,
                    bootstrap2.getValue("localB").jsonPrimitive.content,
                ),
                ids,
            )
            val opsCount = first.getValue("operations")
            app.sync.exchange()
            assertEquals(opsCount, postJson(pinnedTls.client, "/test/state").getValue("operations"))
            local?.let { assertEquals(!it.favorite, dao.song(it.id)!!.favorite) }

            // 4. Verify live SSE triggers automatic exchange when a peer changes data on the host.
            app.sync.setLiveActiveForTest(true)
            withTimeout(15_000) {
                app.sync.state.first { it.liveConnected }
            }

            val peerBootstrap = postJson(pinnedTls.client, "/test/bootstrap")
            val peerDeviceId = UUID.randomUUID().toString()
            val peerPair = postJson(
                pinnedTls.client,
                PATH_PAIR,
                buildJsonObject {
                    put("code", peerBootstrap.getValue("code").jsonPrimitive.content)
                    put("deviceId", peerDeviceId)
                    put("name", "Peer Device")
                },
            )
            val peerToken = peerPair.getValue("token").jsonPrimitive.content
            // Peer marks song b as favorite via exchange to emit libraryChanged SSE.
            postJson(
                pinnedTls.client,
                PATH_EXCHANGE,
                buildJsonObject {
                    put("deviceId", peerDeviceId)
                    put("cursor", 0)
                    put(
                        "operations",
                        JsonArray(
                            listOf(
                                buildJsonObject {
                                    put("operationId", UUID.randomUUID().toString())
                                    put("sequence", 1)
                                    put("kind", "favorite")
                                    put("entityId", "youtube:12345678901")
                                    put("baseRevision", 0)
                                    put(
                                        "payload",
                                        buildJsonObject {
                                            put("song", peerBootstrap.getValue("b").jsonObject)
                                            put("favorite", true)
                                        },
                                    )
                                }
                            )
                        ),
                    )
                },
                bearer = peerToken,
            )

            // Wait for SSE syncAvailable -> 1 s coalesced exchange() -> local b favorite updated to true.
            withTimeout(15_000) {
                while (dao.song("youtube:12345678901")?.favorite != true) {
                    delay(150)
                }
            }
            assertTrue(dao.song("youtube:12345678901")!!.favorite)
        } finally {
            app.sync.setLiveActiveForTest(null)
            runCatching { revokeCurrentPairing() }
            app.sync.unlink()
            app.repository.onChanged = changed
        }
    }
}

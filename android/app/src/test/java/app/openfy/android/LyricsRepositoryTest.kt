package app.openfy.android

import app.openfy.android.data.LyricsRow
import app.openfy.android.data.Song
import app.openfy.android.lyrics.LYRICS_FORMAT
import app.openfy.android.lyrics.LyricsLine
import app.openfy.android.lyrics.LyricsRepository
import app.openfy.android.lyrics.LyricsStore
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Timeout
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.util.concurrent.atomic.AtomicInteger

private class FakeLyricsStore(initial: LyricsRow? = null) : LyricsStore {
    val rows = mutableMapOf<String, LyricsRow>()
    init {
        if (initial != null) rows[initial.id] = initial
    }
    override suspend fun lyrics(id: String): LyricsRow? = rows[id]
    override suspend fun putLyrics(row: LyricsRow) { rows[row.id] = row }
}

private class ScriptedCallFactory(
    private val handler: (Request, Int) -> Response
) : Call.Factory {
    val calls = AtomicInteger(0)
    val requests = mutableListOf<Request>()

    override fun newCall(request: Request): Call = object : Call {
        private var executed = false
        private var canceled = false
        override fun request(): Request = request
        override fun execute(): Response {
            executed = true
            val index = calls.incrementAndGet()
            synchronized(requests) { requests.add(request) }
            return handler(request, index)
        }
        override fun enqueue(responseCallback: Callback) = throw UnsupportedOperationException()
        override fun cancel() { canceled = true }
        override fun isExecuted(): Boolean = executed
        override fun isCanceled(): Boolean = canceled
        override fun clone(): Call = this
        override fun timeout(): Timeout = Timeout.NONE
    }
}

private fun jsonResponse(request: Request, code: Int, body: String, headers: Map<String, String> = emptyMap()): Response {
    val builder = Response.Builder()
        .request(request)
        .protocol(Protocol.HTTP_1_1)
        .code(code)
        .message(if (code == 200) "OK" else "Error")
        .body(body.toResponseBody("application/json".toMediaType()))
    for ((k, v) in headers) builder.header(k, v)
    return builder.build()
}

class LyricsRepositoryTest {
    private val baseSong = Song(
        id = "youtube:AutoUpgr001",
        title = "Blinding Lights",
        artist = "The Weeknd",
        album = "After Hours",
        duration = 200_000L,
        source = "youtube",
        offlineReady = true
    )

    private fun contractYaml(): String {
        val text = javaClass.classLoader!!.getResourceAsStream("lyrics-contract.json")!!.bufferedReader().readText()
        return Json.parseToJsonElement(text).jsonObject
            .getValue("lyricsfile").jsonArray[0].jsonObject
            .getValue("yaml").jsonPrimitive.content
    }

    @Test fun prefersLyricsfileWhenHasWordSyncIsTrueAndFallsBackWhenFalse() = runBlocking {
        val yaml = contractYaml()
        val store = FakeLyricsStore()
        var currentNow = 1_000_000L
        val http = ScriptedCallFactory { request, index ->
            when (index) {
                1 -> jsonResponse(
                    request,
                    200,
                    """{"instrumental":false,"hasWordSync":true,"syncedLyrics":"[00:10.00]Fallback","lyricsfile":${Json.encodeToString(kotlinx.serialization.serializer<String>(), yaml)}}"""
                )
                2 -> jsonResponse(
                    request,
                    200,
                    """{"instrumental":false,"hasWordSync":false,"syncedLyrics":"[00:10.00]<00:10.00>A <00:11.00>B","lyricsfile":${Json.encodeToString(kotlinx.serialization.serializer<String>(), yaml)}}"""
                )
                else -> jsonResponse(
                    request,
                    200,
                    """{"instrumental":false,"hasWordSync":true,"syncedLyrics":"[00:10.00]Solo linea","lyricsfile":"version: '2.0'\nmetadata:\n  title: x\n  artist: y\n"}"""
                )
            }
        }
        val repo = LyricsRepository(
            store = store,
            http = http,
            hasInternet = { true },
            now = { currentNow },
            delayFn = {}
        )

        val first = repo.resolve(baseSong, refresh = true)
        assertEquals("synced", first.status)
        assertEquals(LYRICS_FORMAT, first.format)
        val firstLines = Json.decodeFromString<List<LyricsLine>>(first.lines)
        assertEquals(4, firstLines[0].words.size)
        assertEquals(10.5, firstLines[0].words[0].end!!, 0.00001)

        // Calling resolve without refresh on a format=3 downloaded song makes zero HTTP calls.
        assertEquals(first, repo.resolve(baseSong, refresh = false))
        assertEquals(1, http.calls.get())

        currentNow += 1000L
        val second = repo.resolve(baseSong, refresh = true)
        val secondLines = Json.decodeFromString<List<LyricsLine>>(second.lines)
        assertEquals(2, secondLines[0].words.size)
        assertEquals("A ", secondLines[0].words[0].text)

        currentNow += 1000L
        val third = repo.resolve(baseSong, refresh = true)
        val thirdLines = Json.decodeFromString<List<LyricsLine>>(third.lines)
        assertEquals("Solo linea", thirdLines[0].text)
        assertTrue(thirdLines[0].words.isEmpty())
    }

    @Test fun upgradesFormat2DownloadedLyricsAndPreservesOnOutageOr404() = runBlocking {
        val legacyRow = LyricsRow(
            id = baseSong.id,
            status = "synced",
            plainText = "Viejo verso",
            lines = """[{"time":1.0,"text":"Viejo verso"}]""",
            source = "lrclib",
            fetchedAt = 1000L,
            expiresAt = 999_999_999L,
            format = 2
        )
        val store = FakeLyricsStore(legacyRow)
        var online = false
        var mode = "error"
        val now = 50_000L
        val http = ScriptedCallFactory { request, _ ->
            when (mode) {
                "error" -> throw IOException("Network unreachable")
                "404" -> jsonResponse(request, 404, "{}")
                else -> jsonResponse(
                    request,
                    200,
                    """{"instrumental":false,"hasWordSync":true,"lyricsfile":${Json.encodeToString(kotlinx.serialization.serializer<String>(), contractYaml())}}"""
                )
            }
        }
        val repo = LyricsRepository(
            store = store,
            http = http,
            hasInternet = { online },
            youtubeFallback = { "Solo texto YouTube" },
            now = { now },
            delayFn = {}
        )

        // Offline: serves format 2 without hitting network.
        val offlineResult = repo.resolve(baseSong, refresh = false)
        assertEquals(legacyRow, offlineResult)
        assertEquals(0, http.calls.get())

        // Online + network outage: keeps format 2 unchanged and does not downgrade to YouTube plain text.
        online = true
        mode = "error"
        val outageResult = repo.resolve(baseSong, refresh = false)
        assertEquals(legacyRow, outageResult)
        assertEquals(1, http.calls.get())
        assertEquals(2, store.rows[baseSong.id]?.format)

        // Online + verified 404 (with YouTube plain fallback): keeps synced legacy lines and stamps format = 3.
        mode = "404"
        val preserved = repo.resolve(baseSong, refresh = false)
        assertEquals("synced", preserved.status)
        assertEquals("Viejo verso", preserved.plainText)
        assertEquals(LYRICS_FORMAT, preserved.format)
        assertEquals(2, http.calls.get())

        // Subsequent calls never hit network again once format = 3.
        assertEquals(preserved, repo.resolve(baseSong, refresh = false))
        assertEquals(2, http.calls.get())

        // Reset DB row to format 2 and simulate online lyricsfile upgrade: upgrades once, then caches at format 3.
        store.putLyrics(legacyRow)
        mode = "ok"
        val upgraded = repo.resolve(baseSong, refresh = false)
        assertEquals(LYRICS_FORMAT, upgraded.format)
        assertTrue(Json.decodeFromString<List<LyricsLine>>(upgraded.lines)[0].words.isNotEmpty())
        assertEquals(3, http.calls.get())
        assertEquals(upgraded, repo.resolve(baseSong, refresh = false))
        assertEquals(3, http.calls.get())
    }

    @Test fun honors429CooldownAndDeduplicatesConcurrentCalls() = runBlocking {
        var currentNow = 100_000L
        val http = ScriptedCallFactory { request, index ->
            if (index == 1) {
                jsonResponse(request, 429, "busy", mapOf("Retry-After" to "10"))
            } else {
                jsonResponse(request, 200, """{"instrumental":true,"plainLyrics":null,"syncedLyrics":null}""")
            }
        }
        val store = FakeLyricsStore()
        val repo = LyricsRepository(
            store = store,
            http = http,
            hasInternet = { true },
            now = { currentNow },
            delayFn = { ms -> currentNow += ms },
            jitter = { 0.0 }
        )

        val failed = repo.resolve(baseSong, refresh = false)
        assertEquals("error", failed.status)
        assertEquals(1, http.calls.get())
        assertTrue(LyricsRepository.needsRefresh(failed, baseSong, currentNow))

        // Inside cooldown window: must not make a second HTTP request.
        currentNow += 5_000L
        val stillBlocked = repo.resolve(baseSong, refresh = false)
        assertEquals("error", stillBlocked.status)
        assertEquals(1, http.calls.get())

        // After cooldown elapses: concurrent calls share a single GET /api/get.
        currentNow += 6_000L
        val results = listOf(
            async { repo.resolve(baseSong, refresh = false) },
            async { repo.resolve(baseSong, refresh = false) }
        ).awaitAll()
        assertEquals(2, http.calls.get())
        assertEquals("instrumental", results[0].status)
        assertEquals("instrumental", results[1].status)
        assertFalse(LyricsRepository.needsRefresh(results[0], baseSong, currentNow))
    }

    @Test fun needsRefreshDistinguishesNotFoundExpiryDownloadsAndLegacyFormats() {
        val song = baseSong.copy(offlineReady = true)
        val streamedSong = baseSong.copy(offlineReady = false)
        val now = 10_000L

        assertTrue(LyricsRepository.needsRefresh(null, song, now))
        assertTrue(LyricsRepository.needsRefresh(LyricsRow(song.id, "error", format = LYRICS_FORMAT), song, now))
        assertTrue(LyricsRepository.needsRefresh(LyricsRow(song.id, "synced", format = 2, expiresAt = now + 9999), song, now))
        assertFalse(LyricsRepository.needsRefresh(LyricsRow(song.id, "synced", format = 3, expiresAt = now - 1), song, now))
        assertTrue(LyricsRepository.needsRefresh(LyricsRow(song.id, "synced", format = 3, expiresAt = now - 1), streamedSong, now))
        assertFalse(LyricsRepository.needsRefresh(LyricsRow(song.id, "not_found", format = 3, expiresAt = now + 5000), song, now))
        assertTrue(LyricsRepository.needsRefresh(LyricsRow(song.id, "not_found", format = 3, expiresAt = now), song, now))
    }
}

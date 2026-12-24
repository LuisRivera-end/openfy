package app.openfy.android

import app.openfy.android.data.Song
import app.openfy.android.playback.MusicVideoSync
import app.openfy.android.playback.QueueCardKind
import app.openfy.android.playback.QueueCardState
import app.openfy.android.playback.VideoNetwork
import app.openfy.android.playback.VideoDrift
import app.openfy.android.playback.VideoFailureRecovery
import app.openfy.android.playback.VideoModeState
import app.openfy.android.playback.VideoPlaybackDelegate
import app.openfy.android.provider.MusicVideoMatch
import app.openfy.android.ui.isVideoThumbnailArtwork
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import kotlin.math.abs

class MusicVideoContractTest {
    private val tolerance = 1e-9

    private val json = Json { ignoreUnknownKeys = true }

    private fun fixture(): JsonObject =
        javaClass.classLoader!!.getResourceAsStream("music-video-contract.json")!!
            .bufferedReader()
            .use { json.parseToJsonElement(it.readText()).jsonObject }

    private fun optionalDouble(parent: JsonObject, key: String): Double? {
        val element = parent[key] ?: return null
        if (element is JsonNull) return null
        return element.jsonPrimitive.doubleOrNull
    }

    private fun readDoubleOrNaN(element: JsonElement): Double {
        val primitive = element.jsonPrimitive
        return if (primitive.isString && primitive.content == "NaN") {
            Double.NaN
        } else {
            primitive.double
        }
    }

    @Test
    fun matchesSharedAccess() {
        for (row in fixture().getValue("access").jsonArray.map { it.jsonObject }) {
            val network = VideoNetwork.entries.first { it.name.equals(row.getValue("network").jsonPrimitive.content, true) }
            assertEquals(row.getValue("access").jsonPrimitive.content, MusicVideoSync.access(network, row.getValue("consent").jsonPrimitive.content.toBoolean()).name.lowercase())
            assertEquals(row.getValue("quality").jsonPrimitive.int, MusicVideoSync.quality(network))
        }
    }

    @Test
    fun matchesPinnedConstants() {
        val constants = fixture().getValue("constants").jsonObject
        assertEquals(constants.getValue("retries").jsonPrimitive.int, MusicVideoSync.RETRIES)
        assertEquals(
            constants.getValue("retryDelaysMs").jsonArray.map { it.jsonPrimitive.int },
            MusicVideoSync.RETRY_DELAYS_MS,
        )
        assertEquals(constants.getValue("hideControlsMs").jsonPrimitive.int, MusicVideoSync.HIDE_CONTROLS_MS)
        assertTrue(
            "seekLeadSeconds",
            abs(MusicVideoSync.SEEK_LEAD_SECONDS - constants.getValue("seekLeadSeconds").jsonPrimitive.double) <= tolerance,
        )
        assertEquals(
            constants.getValue("firstFrameTimeoutMs").jsonPrimitive.int,
            MusicVideoSync.FIRST_FRAME_TIMEOUT_MS,
        )
        assertEquals(
            constants.getValue("retryFrameTimeoutMs").jsonPrimitive.int,
            MusicVideoSync.RETRY_FRAME_TIMEOUT_MS,
        )
        assertTrue(
            "lateSwitchSeconds",
            abs(MusicVideoSync.LATE_SWITCH_SECONDS - constants.getValue("lateSwitchSeconds").jsonPrimitive.double) <= tolerance,
        )
    }

    @Test
    fun mapsPlaybackPositionAcrossDurations() {
        for (item in fixture().getValue("mapPosition").jsonArray) {
            val entry = item.jsonObject
            val name = entry.getValue("name").jsonPrimitive.content
            val position = readDoubleOrNaN(entry.getValue("position"))
            val from = optionalDouble(entry, "from")
            val to = optionalDouble(entry, "to")
            val expected = entry.getValue("expected").jsonPrimitive.double

            val actual = MusicVideoSync.mapPosition(position, from, to)
            assertTrue("$name: expected $expected, got $actual", abs(actual - expected) <= tolerance)
        }
    }

    @Test
    fun evaluatesClockDriftThresholds() {
        for (item in fixture().getValue("drift").jsonArray) {
            val entry = item.jsonObject
            val audio = entry.getValue("audio").jsonPrimitive.double
            val video = entry.getValue("video").jsonPrimitive.double
            val expected = entry.getValue("expected").jsonObject
            val action = expected.getValue("action").jsonPrimitive.content
            val label = "audio=$audio, video=$video"

            val actual = MusicVideoSync.drift(audio, video)
            when (action) {
                "none" -> assertEquals(label, VideoDrift.None, actual)
                "nudge" -> {
                    assertTrue("$label: expected Nudge, got $actual", actual is VideoDrift.Nudge)
                    val nudge = actual as VideoDrift.Nudge
                    val expectedRate = expected.getValue("rate").jsonPrimitive.double
                    assertTrue(
                        "$label: expected rate $expectedRate, got ${nudge.rate}",
                        abs(nudge.rate - expectedRate) <= tolerance,
                    )
                }
                "seek" -> {
                    assertTrue("$label: expected Seek, got $actual", actual is VideoDrift.Seek)
                    val seek = actual as VideoDrift.Seek
                    val expectedTo = expected.getValue("to").jsonPrimitive.double
                    assertTrue(
                        "$label: expected to $expectedTo, got ${seek.to}",
                        abs(seek.to - expectedTo) <= tolerance,
                    )
                }
                else -> fail("Unexpected drift action '$action' in fixture")
            }
        }
    }

    @Test
    fun identifiesSelfVideoTypes() {
        for (item in fixture().getValue("selfVideo").jsonArray) {
            val entry = item.jsonObject
            val videoType = entry["videoType"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull
            val expected = entry.getValue("self").jsonPrimitive.boolean
            assertEquals("videoType=$videoType", expected, MusicVideoSync.isSelfVideo(videoType))
        }
    }

    @Test
    fun checksLateSwitchWindow() {
        for (item in fixture().getValue("lateSwitch").jsonArray) {
            val entry = item.jsonObject
            val position = entry.getValue("position").jsonPrimitive.double
            val expected = entry.getValue("switch").jsonPrimitive.boolean
            assertEquals("position=$position", expected, MusicVideoSync.shouldLateSwitch(position))
        }
    }

    @Test
    fun evaluatesControlsHiddenState() {
        for (item in fixture().getValue("controlsHidden").jsonArray) {
            val entry = item.jsonObject
            val overlay = entry.getValue("overlay").jsonPrimitive.boolean
            val idle = entry.getValue("idle").jsonPrimitive.boolean
            val playing = entry.getValue("playing").jsonPrimitive.boolean
            val queueOpen = entry.getValue("queueOpen").jsonPrimitive.boolean
            val expected = entry.getValue("hidden").jsonPrimitive.boolean
            assertEquals(
                "overlay=$overlay idle=$idle playing=$playing queueOpen=$queueOpen",
                expected,
                MusicVideoSync.controlsHidden(overlay, idle, playing, queueOpen),
            )
        }
    }

    @Test
    fun computesFailureRecoveryTarget() {
        for (item in fixture().getValue("failureRecovery").jsonArray) {
            val entry = item.jsonObject
            val name = entry.getValue("name").jsonPrimitive.content
            val songVideoId = entry.getValue("songVideoId").jsonPrimitive.content
            val songDuration = optionalDouble(entry, "songDuration")
            val audibleVideoId = entry.getValue("audibleVideoId").jsonPrimitive.content
            val audibleDuration = optionalDouble(entry, "audibleDuration")
            val position = entry.getValue("position").jsonPrimitive.double
            val expected = entry.getValue("expected")

            val actual = MusicVideoSync.failureRecovery(
                songVideoId = songVideoId,
                songDuration = songDuration,
                audibleVideoId = audibleVideoId,
                audibleDuration = audibleDuration,
                position = position,
            )

            if (expected is JsonNull) {
                assertNull(name, actual)
                continue
            }

            assertNotNull(name, actual)
            val expectedObj = expected.jsonObject
            val recovery = actual as VideoFailureRecovery
            assertEquals(name, expectedObj.getValue("videoId").jsonPrimitive.content, recovery.videoId)
            val expectedPosition = expectedObj.getValue("position").jsonPrimitive.double
            assertTrue(
                "$name: expected position $expectedPosition, got ${recovery.position}",
                abs(recovery.position - expectedPosition) <= tolerance,
            )
        }
    }

    @Test
    fun filtersFailedVideoMatches() {
        for (item in fixture().getValue("usableMatch").jsonArray) {
            val entry = item.jsonObject
            val name = entry.getValue("name").jsonPrimitive.content
            val matchElem = entry.getValue("match")
            val expectedElem = entry.getValue("expected")

            val match = if (matchElem is JsonNull) {
                null
            } else {
                json.decodeFromJsonElement(MusicVideoMatch.serializer(), matchElem)
            }
            val expected = if (expectedElem is JsonNull) {
                null
            } else {
                json.decodeFromJsonElement(MusicVideoMatch.serializer(), expectedElem)
            }
            val failed = entry.getValue("failed").jsonArray.map { it.jsonPrimitive.content }.toSet()

            val actual = MusicVideoSync.usableMatch(match, failed)
            assertEquals(name, expected, actual)
        }
    }

    @Test
    fun evaluatesQueueCardStates() {
        val cases = fixture().getValue("queueCard").jsonArray
        assertEquals("expected 13 queueCard cases in fixture", 13, cases.size)
        for (item in cases) {
            val entry = item.jsonObject
            val name = entry.getValue("name").jsonPrimitive.content
            val source = entry["source"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull
            val videoType = entry["videoType"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull
            val songVideoId = entry["songVideoId"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull
            val artworkIsVideoThumbnail = entry.getValue("artworkIsVideoThumbnail").jsonPrimitive.boolean
            val resolved = entry.getValue("resolved").jsonPrimitive.boolean
            val matchVideoId = entry["matchVideoId"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull
            val failed = entry.getValue("failed").jsonArray.map { it.jsonPrimitive.content }.toSet()

            val expectedObj = entry.getValue("expected").jsonObject
            val expectedKind = when (val kindStr = expectedObj.getValue("kind").jsonPrimitive.content) {
                "video" -> QueueCardKind.Video
                "pending" -> QueueCardKind.Pending
                "audio" -> QueueCardKind.Audio
                else -> fail("Unexpected queueCard kind '$kindStr' in fixture ($name)").let { QueueCardKind.Audio }
            }
            val expectedVideoId = expectedObj["videoId"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull
            val expected = QueueCardState(expectedKind, expectedVideoId)

            val actual = MusicVideoSync.queueCardState(
                source = source,
                videoType = videoType,
                songVideoId = songVideoId,
                artworkIsVideoThumbnail = artworkIsVideoThumbnail,
                resolved = resolved,
                matchVideoId = matchVideoId,
                failedVideoIds = failed,
            )
            assertEquals(name, expected, actual)
        }
    }

    @Test(timeout = 10_000)
    fun resolveQueueVideosEnforcesConcurrencyFifoDedupeAndDropsOffscreen() = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        var nowMs = 1_000_000L
        var online = true
        val startedOrder = mutableListOf<String>()
        val gates = mutableMapOf<String, CompletableDeferred<MusicVideoMatch>>()
        var activeCount = 0
        var maxConcurrent = 0
        val lock = Any()

        val store = VideoModeState(
            scopeProvider = { scope },
            // Preserve dispatch order while both suspended lookups are in flight.
            resolverDispatcher = Dispatchers.Unconfined,
            resolverProvider = {
                { ref ->
                    val gate = synchronized(lock) {
                        startedOrder.add(ref.videoId)
                        activeCount++
                        if (activeCount > maxConcurrent) maxConcurrent = activeCount
                        gates.getOrPut(ref.videoId) { CompletableDeferred() }
                    }
                    try {
                        gate.await()
                    } finally {
                        synchronized(lock) { activeCount-- }
                    }
                }
            },
            internetProvider = { online },
            clock = { nowMs },
        )

        fun atv(id: String) = Song(
            id = "youtube:$id",
            title = "Song $id",
            artist = "Artist",
            duration = 200_000L,
            source = "youtube",
            metadata = """{"videoId":"$id","title":"Song $id","artists":["Artist"],"duration":200,"videoType":"ATV"}""",
        )

        val s1 = atv("qsong000001")
        val s2 = atv("qsong000002")
        val s3 = atv("qsong000003")
        val s4 = atv("qsong000004")
        val s5 = atv("qsong000005")

        // Video mode off: nothing resolves.
        store.resolveQueueVideos(listOf(s1, s2, s3))
        assertTrue(startedOrder.isEmpty())

        // Video mode on, offline: nothing resolves.
        store.setVideoMode(true)
        online = false
        store.resolveQueueVideos(listOf(s1, s2, s3))
        assertTrue(startedOrder.isEmpty())

        // Online: starts at most 2 in FIFO order (s1, s2); s3 and s4 stay queued.
        online = true
        store.resolveQueueVideos(listOf(s1, s2, s3, s4))
        withTimeout(1000) {
            while (synchronized(lock) { startedOrder.size < 2 }) kotlinx.coroutines.delay(5)
        }
        assertEquals(listOf("qsong000001", "qsong000002"), synchronized(lock) { startedOrder.toList() })
        assertEquals(2, maxConcurrent)

        // Scroll: s4 leaves view, s5 enters view. s3 remains queued ahead of s5; s4 is dropped.
        store.resolveQueueVideos(listOf(s3, s5))

        // Complete s1 with a counterpart clip -> s3 starts next (FIFO).
        synchronized(lock) { gates.getValue("qsong000001") }
            .complete(MusicVideoMatch("clip0000001", 210.0, "counterpart"))
        withTimeout(1000) {
            while (synchronized(lock) { startedOrder.size < 3 }) kotlinx.coroutines.delay(5)
        }
        assertEquals(listOf("qsong000001", "qsong000002", "qsong000003"), synchronized(lock) { startedOrder.toList() })
        assertTrue(store.isResolved(s1))
        assertTrue("qsong000001" in store.resolvedVideoIds.value)
        assertEquals("clip0000001", store.rawMatchVideoId("qsong000001"))

        // Complete s2 with no clip -> s5 starts next; s4 was dropped and never starts.
        synchronized(lock) { gates.getValue("qsong000002") }
            .complete(MusicVideoMatch(null, null, null))
        withTimeout(1000) {
            while (synchronized(lock) { startedOrder.size < 4 }) kotlinx.coroutines.delay(5)
        }
        assertEquals(
            listOf("qsong000001", "qsong000002", "qsong000003", "qsong000005"),
            synchronized(lock) { startedOrder.toList() },
        )
        assertTrue(store.isResolved(s2))
        assertNull(store.rawMatchVideoId("qsong000002"))
        assertEquals(2, maxConcurrent)

        // Complete s3 with failure (miss) and s5 with match.
        synchronized(lock) { gates.getValue("qsong000003") }
            .completeExceptionally(IllegalStateException("network boom"))
        synchronized(lock) { gates.getValue("qsong000005") }
            .complete(MusicVideoMatch("clip0000005", 220.0, "counterpart"))
        withTimeout(1000) {
            while (!store.isResolved(s3) || !store.isResolved(s5)) kotlinx.coroutines.delay(5)
        }
        assertTrue("qsong000003" in store.resolvedVideoIds.value)
        assertTrue("qsong000005" in store.resolvedVideoIds.value)

        // Re-requesting known matches and recent misses does not trigger duplicate calls.
        val countBeforeDedupe = synchronized(lock) { startedOrder.size }
        store.resolveQueueVideos(listOf(s1, s2, s3, s5))
        kotlinx.coroutines.delay(30)
        assertEquals(countBeforeDedupe, synchronized(lock) { startedOrder.size })

        // Expired miss stays resolved for presentation (no audio->pending flicker),
        // is re-requested once per TTL, and keeps resolved state while in flight.
        nowMs += VideoModeState.MISS_TTL_MS
        assertTrue(store.isResolved(s3))
        assertTrue("qsong000003" in store.resolvedVideoIds.value)
        assertTrue(store.needsResolution("qsong000003"))
        assertFalse(store.needsResolution("qsong000001"))

        val retryGate = CompletableDeferred<MusicVideoMatch>()
        synchronized(lock) { gates["qsong000003"] = retryGate }
        store.resolveQueueVideos(listOf(s3))
        withTimeout(1000) {
            while (synchronized(lock) { startedOrder.size < countBeforeDedupe + 1 }) kotlinx.coroutines.delay(5)
        }
        // Still resolved while re-request is in flight; duplicate call while in flight is ignored.
        assertTrue(store.isResolved(s3))
        assertTrue("qsong000003" in store.resolvedVideoIds.value)
        store.resolveQueueVideos(listOf(s3))
        kotlinx.coroutines.delay(20)
        assertEquals(countBeforeDedupe + 1, synchronized(lock) { startedOrder.size })

        retryGate.complete(MusicVideoMatch("clip0000003", 205.0, "counterpart"))
        withTimeout(1000) {
            while (store.rawMatchVideoId("qsong000003") != "clip0000003") kotlinx.coroutines.delay(5)
        }
        assertFalse(store.needsResolution("qsong000003"))

        // Malformed metadata (e.g. non-array artists) never crashes or leaks concurrency slots.
        val malformed = Song(
            id = "youtube:qbad0000001",
            title = "Malformed",
            artist = "Artist Fallback",
            duration = 190_000L,
            source = "youtube",
            metadata = """{"artists":"not-an-array","videoType":123}""",
        )
        val parsedRef = store.songToYouTubeRef(malformed)
        assertNotNull(parsedRef)
        assertEquals(listOf("Artist Fallback"), parsedRef?.artists)
        val badGate = CompletableDeferred<MusicVideoMatch>()
        synchronized(lock) { gates["qbad0000001"] = badGate }
        store.resolveQueueVideos(listOf(malformed))
        withTimeout(1000) {
            while (synchronized(lock) { "qbad0000001" !in startedOrder }) kotlinx.coroutines.delay(5)
        }
        badGate.complete(MusicVideoMatch(null, null, null))
        withTimeout(1000) {
            while (!store.isResolved(malformed)) kotlinx.coroutines.delay(5)
        }

        scope.cancel()
    }

    @Test
    fun detectsVideoThumbnailArtworkByHostOnly() {
        assertTrue(isVideoThumbnailArtwork("https://i.ytimg.com/vi/abc12345678/hqdefault.jpg"))
        assertTrue(isVideoThumbnailArtwork("https://I.YTIMG.COM/vi_webp/abc12345678/mqdefault.webp"))
        assertFalse(isVideoThumbnailArtwork("https://lh3.googleusercontent.com/abc=w544-h306-l90-rj"))
        assertFalse(isVideoThumbnailArtwork("https://img.youtube.com/vi/abc12345678/hqdefault.jpg"))
        assertFalse(isVideoThumbnailArtwork("https://evil-i.ytimg.com/vi/abc12345678/hqdefault.jpg"))
        assertFalse(isVideoThumbnailArtwork("https://i.ytimg.com.evil.com/vi/abc12345678/hqdefault.jpg"))
        assertFalse(isVideoThumbnailArtwork(null))
        assertFalse(isVideoThumbnailArtwork(""))
    }

    @Test(timeout = 10_000)
    fun videoModeStoreEnforcesOmvOnlySelfAndSessionFailureMemory() = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        var nowMs = 1_000_000L
        var online = true
        var resolveCalls = 0
        var switchBackCalls = 0
        var activeAudible: String? = null
        val gate = CompletableDeferred<MusicVideoMatch>()

        val store = VideoModeState(
            scopeProvider = { scope },
            resolverProvider = {
                { ref ->
                    resolveCalls++
                    if (ref.videoId == "song0000001") {
                        gate.await()
                    } else {
                        throw IllegalStateException("offline failure")
                    }
                }
            },
            internetProvider = { online },
            clock = { nowMs },
        )
        store.attachDelegate(object : VideoPlaybackDelegate {
            override fun onVideoModeChanged(enabled: Boolean) = Unit
            override fun onVideoResolvedForActiveSong(videoId: String) {
                store.refreshLoadedVideo(activeAudible)
            }
            override fun onVideoFailureSwitchBack(song: Song) {
                switchBackCalls++
                activeAudible = song.id.removePrefix("youtube:")
            }
            override fun currentAudibleVideoId(): String? = activeAudible
        })

        val omvSong = Song(
            id = "youtube:omv00000001",
            title = "Clip Oficial",
            artist = "Artista A",
            duration = 200_000L,
            source = "youtube",
            metadata = """{"videoId":"omv00000001","title":"Clip Oficial","artists":["Artista A"],"duration":200,"videoType":"OMV"}""",
        )
        val ugcSong = Song(
            id = "youtube:ugc00000001",
            title = "Fan Upload",
            artist = "Artista B",
            duration = 180_000L,
            source = "youtube",
            metadata = """{"videoId":"ugc00000001","title":"Fan Upload","artists":["Artista B"],"duration":180,"videoType":"UGC"}""",
        )
        val atvSong = Song(
            id = "youtube:song0000001",
            title = "Canción Estudio",
            artist = "Artista C",
            duration = 200_000L,
            source = "youtube",
            metadata = """{"videoId":"song0000001","title":"Canción Estudio","artists":["Artista C"],"duration":200,"videoType":"ATV","artistRefs":[{"id":"UC123","name":"Artista C"}]}""",
        )

        val omvRef = store.songToYouTubeRef(omvSong)!!
        assertEquals("omv00000001", omvRef.videoId)
        assertEquals("OMV", omvRef.videoType)
        assertEquals(1, omvRef.artists.size)

        // OMV is pre-resolved synchronously as self; UGC is never self.
        val omvMatch = store.resolve(omvSong).await()
        assertEquals(MusicVideoMatch("omv00000001", 200.0, "self"), omvMatch)
        val ugcMatch = store.resolve(ugcSong).await()
        assertEquals(MusicVideoMatch(null, null, null), ugcMatch)
        assertNull(store.videoMatch(ugcSong))
        assertEquals(0, resolveCalls)

        // Deduplicated resolve for ATV song.
        store.setVideoMode(true)
        activeAudible = "song0000001"
        store.onCurrentSongChanged(atvSong, "q1", activeAudible)
        val d1 = store.resolve(atvSong)
        val d2 = store.resolve(atvSong)
        assertTrue(d1 === d2)
        gate.complete(MusicVideoMatch("clip0000001", 240.0, "counterpart"))
        assertEquals("clip0000001", withTimeout(1000) { d1.await() }?.videoId)
        assertEquals(1, resolveCalls)
        assertEquals("clip0000001", store.videoCounterpart(atvSong)?.videoId)
        assertEquals("clip0000001", store.audibleVideoId(atvSong))

        // In Video mode online, a downloaded song plays its counterpart clip even when advancing
        // from another song; Song mode and offline always fall back to its own local audio.
        val downloaded = atvSong.copy(offlineReady = true)
        store.onCurrentSongChanged(omvSong, "q-prev", "omv00000001")
        store.onCurrentSongChanged(downloaded, "q-next", "clip0000001")
        assertEquals("clip0000001", store.videoCounterpart(downloaded)?.videoId)
        assertEquals("clip0000001", store.audibleVideoId(downloaded))
        assertEquals("clip0000001", store.loadedVideo.value?.videoId)

        // Returning to Song mode reverts the downloaded song to its own local recording.
        store.setVideoMode(false)
        assertNull(store.videoCounterpart(downloaded))
        assertEquals("song0000001", store.audibleVideoId(downloaded))

        // Offline suppresses counterpart even while Video mode is active.
        store.setVideoMode(true)
        online = false
        assertNull(store.videoCounterpart(downloaded))
        assertEquals("song0000001", store.audibleVideoId(downloaded))
        assertNull(store.videoShownFor(downloaded))
        online = true
        store.onCurrentSongChanged(atvSong, "q1", "clip0000001")

        // Definitive counterpart failure switches audio back to song and remembers failed clip.
        activeAudible = "clip0000001"
        store.refreshLoadedVideo(activeAudible)
        assertEquals("clip0000001", store.loadedVideo.value?.videoId)
        store.markVideoFailed("clip0000001")
        assertEquals(1, switchBackCalls)
        assertTrue(store.videoFailed.value)
        assertNull(store.loadedVideo.value)
        assertNull(store.videoCounterpart(atvSong))
        assertNull(store.videoShownFor(atvSong))
        assertEquals("song0000001", store.audibleVideoId(atvSong))

        // Exiting video mode keeps failedVideoIds; returning to the song later shows cover with no notice.
        store.setVideoMode(false)
        assertTrue("clip0000001" in store.failedVideoIds.value)
        store.onCurrentSongChanged(omvSong, "q2", "omv00000001")
        assertFalse(store.videoFailed.value)
        store.setVideoMode(true)
        store.onCurrentSongChanged(atvSong, "q1", "song0000001")
        assertFalse(store.videoFailed.value)
        assertNull(store.videoShownFor(atvSong))

        // Self video failure leaves audio unchanged.
        activeAudible = "omv00000001"
        store.onCurrentSongChanged(omvSong, "q2", activeAudible)
        store.markVideoFailed("omv00000001")
        assertEquals(1, switchBackCalls)
        assertTrue(store.videoFailed.value)
        assertNull(store.videoShownFor(omvSong))

        // Miss cooldown (5 minutes).
        val missSong = Song(id = "youtube:miss0000001", title = "Missing", artist = "X", source = "youtube")
        assertNull(withTimeout(1000) { store.resolve(missSong).await() })
        val callsAfterMiss = resolveCalls
        nowMs += 60_000L
        assertNull(withTimeout(1000) { store.resolve(missSong).await() })
        assertEquals(callsAfterMiss, resolveCalls)
        nowMs += VideoModeState.MISS_TTL_MS
        assertNull(withTimeout(1000) { store.resolve(missSong).await() })
        assertTrue(resolveCalls > callsAfterMiss)

        // Offline suppresses counterpart and shown video.
        online = false
        assertNull(store.videoShownFor(omvSong))

        scope.cancel()
    }
}

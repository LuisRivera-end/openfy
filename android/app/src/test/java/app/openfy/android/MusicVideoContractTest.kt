package app.openfy.android

import app.openfy.android.data.Song
import app.openfy.android.playback.MusicVideoSync
import app.openfy.android.playback.VideoDrift
import app.openfy.android.playback.VideoFailureRecovery
import app.openfy.android.playback.VideoModeState
import app.openfy.android.playback.VideoPlaybackDelegate
import app.openfy.android.provider.MusicVideoMatch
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

        // Local first: a downloaded song keeps its own audio while Video mode carries over,
        // and only uses the clip's audio when the user switched that very song to video.
        val downloaded = atvSong.copy(offlineReady = true)
        assertNull(store.videoCounterpart(downloaded))
        assertEquals("song0000001", store.audibleVideoId(downloaded))
        store.setVideoMode(false)
        store.setVideoMode(true, explicitSongId = downloaded.id)
        assertEquals("clip0000001", store.videoCounterpart(downloaded)?.videoId)
        store.setVideoMode(false)
        store.setVideoMode(true)
        assertNull(store.videoCounterpart(downloaded))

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

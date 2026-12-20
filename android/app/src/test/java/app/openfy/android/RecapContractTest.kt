package app.openfy.android

import app.openfy.android.data.ListeningRow
import app.openfy.android.recap.RECAP_BRIDGE_PROTOCOL
import app.openfy.android.recap.RecapBridge
import app.openfy.android.recap.RecapCommand
import app.openfy.android.recap.RecapHostToPlayerMessage
import app.openfy.android.recap.RecapKind
import app.openfy.android.recap.RecapPeriod
import app.openfy.android.recap.RecapPlayerToHostMessage
import app.openfy.android.recap.RecapSessionInput
import app.openfy.android.recap.RecapShareSheet
import app.openfy.android.recap.RecapSlideKind
import app.openfy.android.recap.RecapTrackMeta
import app.openfy.android.recap.RecapWebAssetHandler
import app.openfy.android.recap.availablePeriods
import app.openfy.android.recap.buildRecap
import app.openfy.android.recap.buildStorySlides
import app.openfy.android.recap.clampGradientColor
import app.openfy.android.recap.contiguousTrackDwellMs
import app.openfy.android.recap.fromListeningRows
import app.openfy.android.recap.isHomePeriodEligible
import app.openfy.android.recap.isPeriodAvailable
import app.openfy.android.recap.listeningDay
import app.openfy.android.recap.normalizeTrackGradientColor
import app.openfy.android.recap.periodBounds
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant

class RecapContractTest {
    private fun fixture(name: String): JsonObject =
        Json.parseToJsonElement(
            javaClass.classLoader!!.getResourceAsStream(name)!!.bufferedReader().readText()
        ).jsonObject

    private fun parseEpochMs(iso: String): Long = Instant.parse(iso).toEpochMilli()

    private fun loadContractMeta(contract: JsonObject): Map<String, RecapTrackMeta> {
        val tracksObj = contract.getValue("tracks").jsonObject
        return tracksObj.entries.associate { (key, elem) ->
            val obj = elem.jsonObject
            val title = obj.getValue("title").jsonPrimitive.content
            val artists = obj.getValue("artists").jsonArray.map { it.jsonPrimitive.content }
            val artistIds = obj["artistIds"]?.jsonArray?.map {
                if (it is JsonNull) null else it.jsonPrimitive.contentOrNull
            }
            val album = obj["album"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull
            val albumId = obj["albumId"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull
            val genres = obj["genres"]?.jsonArray?.map { it.jsonPrimitive.content }.orEmpty()
            val source = obj.getValue("source").jsonPrimitive.content
            key to RecapTrackMeta(
                title = title,
                artists = artists,
                artistIds = artistIds,
                album = album,
                albumId = albumId,
                artwork = "/art/$title.jpg",
                genres = genres,
                source = source,
            )
        }
    }

    private fun loadContractSessions(contract: JsonObject): List<RecapSessionInput> =
        contract.getValue("sessions").jsonArray.map { elem ->
            val obj = elem.jsonObject
            val days = obj.getValue("days").jsonObject.entries.associate { (day, ms) ->
                day to ms.jsonPrimitive.long
            }
            val qualifiedAt = obj["qualifiedAt"]
                ?.takeUnless { it is JsonNull }
                ?.jsonPrimitive?.contentOrNull
                ?.let(::parseEpochMs)
            RecapSessionInput(
                trackKey = obj.getValue("track").jsonPrimitive.content,
                startedAt = parseEpochMs(obj.getValue("startedAt").jsonPrimitive.content),
                qualifiedAt = qualifiedAt,
                days = days,
            )
        }

    @Test
    fun sessionAggregationMatchesSharedRecapContract() {
        val contract = fixture("recap-contract.json")
        val now = parseEpochMs(contract.getValue("now").jsonPrimitive.content)
        val periodId = contract.getValue("periodId").jsonPrimitive.content
        val meta = loadContractMeta(contract)
        val sessions = loadContractSessions(contract)
        val expected = contract.getValue("expected").jsonObject

        val actual = buildRecap(sessions, periodId, { meta[it] }, now)

        assertEquals(expected.getValue("version").jsonPrimitive.int, actual.version)
        assertEquals(expected.getValue("periodId").jsonPrimitive.content, actual.periodId)
        assertEquals(expected.getValue("kind").jsonPrimitive.content, actual.kind.name.lowercase())
        assertEquals(expected.getValue("from").jsonPrimitive.content, actual.from)
        assertEquals(expected.getValue("to").jsonPrimitive.content, actual.to)
        assertEquals(expected.getValue("timezone").jsonPrimitive.content, actual.timezone)
        assertEquals(expected["partial"]!!.jsonPrimitive.content.toBooleanStrict(), actual.partial)
        assertEquals(expected["dataFrom"]?.jsonPrimitive?.contentOrNull, actual.dataFrom)

        val expectedTotals = expected.getValue("totals").jsonObject
        assertEquals(expectedTotals.getValue("listenedMs").jsonPrimitive.long, actual.totals.listenedMs)
        assertEquals(expectedTotals.getValue("plays").jsonPrimitive.int, actual.totals.plays)
        assertEquals(expectedTotals.getValue("distinctTracks").jsonPrimitive.int, actual.totals.distinctTracks)
        assertEquals(expectedTotals.getValue("distinctArtists").jsonPrimitive.int, actual.totals.distinctArtists)
        assertEquals(expectedTotals.getValue("activeDays").jsonPrimitive.int, actual.totals.activeDays)

        val expectedTop = expected.getValue("top").jsonObject
        val expectedTracks = expectedTop.getValue("tracks").jsonArray.map { it.jsonObject }
        assertEquals(expectedTracks.size, actual.top.tracks.size)
        expectedTracks.forEachIndexed { idx, want ->
            val got = actual.top.tracks[idx]
            assertEquals("track[$idx].key", want.getValue("key").jsonPrimitive.content, got.key)
            assertEquals("track[$idx].title", want.getValue("title").jsonPrimitive.content, got.title)
            assertEquals("track[$idx].artist", want.getValue("artist").jsonPrimitive.content, got.artist)
            assertEquals("track[$idx].album", want["album"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull, got.album)
            assertEquals("track[$idx].artwork", want["artwork"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull, got.artwork)
            assertEquals("track[$idx].source", want.getValue("source").jsonPrimitive.content, got.source)
            assertEquals("track[$idx].listenedMs", want.getValue("listenedMs").jsonPrimitive.long, got.listenedMs)
            assertEquals("track[$idx].plays", want.getValue("plays").jsonPrimitive.int, got.plays)
        }

        val expectedArtists = expectedTop.getValue("artists").jsonArray.map { it.jsonObject }
        assertEquals(expectedArtists.size, actual.top.artists.size)
        expectedArtists.forEachIndexed { idx, want ->
            val got = actual.top.artists[idx]
            assertEquals("artist[$idx].name", want.getValue("name").jsonPrimitive.content, got.name)
            assertEquals("artist[$idx].id", want["id"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull, got.id)
            assertNull("artist[$idx].artwork", got.artwork)
            assertEquals("artist[$idx].listenedMs", want.getValue("listenedMs").jsonPrimitive.long, got.listenedMs)
            assertEquals("artist[$idx].plays", want.getValue("plays").jsonPrimitive.int, got.plays)
            assertEquals("artist[$idx].trackKey", want.getValue("trackKey").jsonPrimitive.content, got.trackKey)
        }

        val expectedAlbums = expectedTop.getValue("albums").jsonArray.map { it.jsonObject }
        assertEquals(expectedAlbums.size, actual.top.albums.size)
        expectedAlbums.forEachIndexed { idx, want ->
            val got = actual.top.albums[idx]
            assertEquals("album[$idx].name", want.getValue("name").jsonPrimitive.content, got.name)
            assertEquals("album[$idx].subtitle", want.getValue("subtitle").jsonPrimitive.content, got.subtitle)
            assertEquals("album[$idx].id", want["id"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull, got.id)
            assertEquals("album[$idx].artwork", want["artwork"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull, got.artwork)
            assertEquals("album[$idx].listenedMs", want.getValue("listenedMs").jsonPrimitive.long, got.listenedMs)
            assertEquals("album[$idx].plays", want.getValue("plays").jsonPrimitive.int, got.plays)
            assertEquals("album[$idx].trackKey", want.getValue("trackKey").jsonPrimitive.content, got.trackKey)
        }

        val expectedGenres = expectedTop.getValue("genres").jsonArray.map { it.jsonObject }
        assertEquals(expectedGenres.size, actual.top.genres.size)
        expectedGenres.forEachIndexed { idx, want ->
            val got = actual.top.genres[idx]
            assertEquals("genre[$idx].name", want.getValue("name").jsonPrimitive.content, got.name)
            assertEquals("genre[$idx].listenedMs", want.getValue("listenedMs").jsonPrimitive.long, got.listenedMs)
        }

        val expectedHabits = expected.getValue("habits").jsonObject
        assertEquals(
            expectedHabits.getValue("hours").jsonArray.map { it.jsonPrimitive.int },
            actual.habits.hours,
        )
        assertEquals(
            expectedHabits.getValue("weekdays").jsonArray.map { it.jsonPrimitive.long },
            actual.habits.weekdays,
        )
        assertEquals(expectedHabits.getValue("favoriteHour").jsonPrimitive.int, actual.habits.favoriteHour)
        assertEquals(expectedHabits.getValue("favoriteWeekday").jsonPrimitive.int, actual.habits.favoriteWeekday)

        val expectedStreak = expectedHabits.getValue("longestStreak").jsonObject
        val actualStreak = actual.habits.longestStreak!!
        assertEquals(expectedStreak.getValue("days").jsonPrimitive.int, actualStreak.days)
        assertEquals(expectedStreak.getValue("from").jsonPrimitive.content, actualStreak.from)
        assertEquals(expectedStreak.getValue("to").jsonPrimitive.content, actualStreak.to)

        val expectedBiggest = expectedHabits.getValue("biggestDay").jsonObject
        val actualBiggest = actual.habits.biggestDay!!
        assertEquals(expectedBiggest.getValue("day").jsonPrimitive.content, actualBiggest.day)
        assertEquals(expectedBiggest.getValue("listenedMs").jsonPrimitive.long, actualBiggest.listenedMs)

        val expectedDiscoveries = expected.getValue("discoveries").jsonObject
        assertEquals(expectedDiscoveries.getValue("newTracks").jsonPrimitive.int, actual.discoveries.newTracks)
        assertEquals(expectedDiscoveries.getValue("newArtists").jsonPrimitive.int, actual.discoveries.newArtists)
        assertEquals(
            expectedDiscoveries.getValue("topNew").jsonArray.map { it.jsonObject.getValue("key").jsonPrimitive.content },
            actual.discoveries.topNew.map { it.key },
        )
    }

    @Test
    fun roomListeningRowsMatchContractExceptHourlyBreakdowns() {
        val contract = fixture("recap-contract.json")
        val now = parseEpochMs(contract.getValue("now").jsonPrimitive.content)
        val periodId = contract.getValue("periodId").jsonPrimitive.content
        val meta = loadContractMeta(contract)
        val sessions = loadContractSessions(contract)
        val expected = buildRecap(sessions, periodId, { meta[it] }, now)

        // Collapse contract sessions into Room ListeningRow(songId, day, listenedMs, plays, lastPlayedAt)
        // aggregates just as PlaybackService.flushListening writes them in America/Mexico_City.
        val rowsByKey = LinkedHashMap<String, ListeningRow>()
        for (session in sessions) {
            val qualifiedDay = session.qualifiedAt?.let(::listeningDay)
            for ((day, ms) in session.days) {
                val id = "$day:${session.trackKey}"
                val prior = rowsByKey[id] ?: ListeningRow(id = id, songId = session.trackKey, day = day)
                val addPlay = if (qualifiedDay == day) 1 else 0
                rowsByKey[id] = prior.copy(
                    listenedMs = prior.listenedMs + ms,
                    plays = prior.plays + addPlay,
                    lastPlayedAt = maxOf(prior.lastPlayedAt, session.qualifiedAt ?: session.startedAt ?: 0L),
                )
            }
        }

        val actual = buildRecap(fromListeningRows(rowsByKey.values.toList()), periodId, { meta[it] }, now)

        assertEquals(expected.totals, actual.totals)
        assertEquals(expected.top, actual.top)
        assertEquals(expected.habits.weekdays, actual.habits.weekdays)
        assertEquals(expected.habits.favoriteWeekday, actual.habits.favoriteWeekday)
        assertEquals(expected.habits.longestStreak, actual.habits.longestStreak)
        assertEquals(expected.habits.biggestDay, actual.habits.biggestDay)
        assertEquals(expected.discoveries, actual.discoveries)

        // Room `listening` aggregates per (songId, day) without session start timestamps,
        // so hourly distribution and favoriteHour cannot be derived and the `hour` slide is omitted.
        assertEquals(List(24) { 0 }, actual.habits.hours)
        assertNull(actual.habits.favoriteHour)
        val slides = buildStorySlides(actual)
        assertFalse(slides.any { it.id == RecapSlideKind.Hour })
        assertEquals(
            listOf(
                RecapSlideKind.Intro,
                RecapSlideKind.Minutes,
                RecapSlideKind.TopTrack,
                RecapSlideKind.TopTracks,
                RecapSlideKind.TopArtist,
                RecapSlideKind.TopArtists,
                RecapSlideKind.TopAlbum,
                RecapSlideKind.TopAlbums,
                RecapSlideKind.TopGenres,
                RecapSlideKind.Weekday,
                RecapSlideKind.Streak,
                RecapSlideKind.Discoveries,
                RecapSlideKind.Summary,
            ),
            slides.map { it.id },
        )
    }

    @Test
    fun selectWeeklyGainOrVerifiedRunAcrossDecemberCutoff() {
        val meta = loadContractMeta(fixture("recap-contract.json"))
        val keys = meta.keys.sorted()
        val now = parseEpochMs("2026-12-25T18:00:00Z")
        fun play(i: Int, day: String, qualified: Boolean = true): RecapSessionInput {
            val at = parseEpochMs(day + "T15:00:00Z")
            return RecapSessionInput(keys[i], at, if (qualified) at else null,
                mapOf(day to if (qualified) 180000L else 2035L))
        }
        val rows = mutableListOf(play(1, "2026-12-09"), play(0, "2026-12-10", false),
            play(0, "2026-12-17"), play(0, "2026-12-18"), play(1, "2026-12-19", false),
            play(0, "2026-12-23"), play(0, "2026-12-24"))
        fun build() = buildRecap(rows.reversed(), "2026", { meta[it] }, now)
        val gain = requireNotNull(build().highlight)
        assertEquals("obsession", gain.kind)
        assertEquals(2035L, gain.firstListenMs)
        assertEquals(3, gain.plays)
        assertEquals("2026-12-17", gain.from)
        assertEquals("2026-12-23", gain.to)
        rows.removeAt(4)
        val loop = build()
        assertEquals("loop", loop.highlight?.kind)
        assertEquals(3, loop.highlight?.plays)
        assertEquals(keys[0], buildStorySlides(loop).first { it.id == RecapSlideKind.Discoveries }.trackKey)
        assertEquals("loop", RecapBridge.toCanonicalSummaryJson(loop).getValue("highlight").jsonObject.getValue("kind").jsonPrimitive.content)
        val daily = rows.map { it.copy(startedAt = null, qualifiedAt = null,
            playsByDay = it.days.mapValues { _ -> if (it.qualifiedAt == null) 0 else 1 }) }
        val fallback = buildRecap(daily, "2026", { meta[it] }, now)
        assertEquals("obsession", fallback.highlight?.kind)
        assertEquals(null, fallback.highlight?.firstListenMs)
    }

    @Test
    fun annualSeasonBoundsHomeEligibilityAndSlideAudioContinuityMatchWeb() {
        val bounds = periodBounds("2026")
        assertEquals(RecapKind.Year, bounds.kind)
        assertEquals("2025-12-01", bounds.from)
        assertEquals("2026-12-23", bounds.to)
        assertEquals("2026-12-01", periodBounds("2027").from)
        assertEquals("2027-11-30", periodBounds("2027").to)

        // Opens on December 1 in America/Mexico_City (UTC-6).
        assertFalse(isPeriodAvailable("2026", parseEpochMs("2026-12-01T05:59:59Z")))
        assertTrue(isPeriodAvailable("2026", parseEpochMs("2026-12-01T06:00:00Z")))

        val period = RecapPeriod("2026", RecapKind.Year, partial = false, listenedMs = 1_800_000L, activeDays = 3)
        assertTrue(isHomePeriodEligible(period, parseEpochMs("2026-12-07T18:00:00Z")))
        assertTrue(isHomePeriodEligible(period, parseEpochMs("2027-01-01T05:59:59Z"))) // Dec 31 23:59:59 MX
        assertFalse(isHomePeriodEligible(period, parseEpochMs("2027-01-01T06:00:00Z"))) // Jan 1 00:00:00 MX
        assertFalse(isHomePeriodEligible(period.copy(kind = RecapKind.Month, id = "2026-11"), parseEpochMs("2026-12-07T18:00:00Z")))

        // Verify contract sessions qualify period 2026 as well (Nov 2026 falls inside 2026 season).
        val contract = fixture("recap-contract.json")
        val sessions = loadContractSessions(contract)
        val periods = availablePeriods(sessions, parseEpochMs("2026-12-05T18:00:00Z"))
        assertTrue(periods.any { it.id == "2026" && it.kind == RecapKind.Year })

        // Verify contiguousTrackDwellMs merges consecutive slides with the same trackKey.
        val meta = loadContractMeta(contract)
        val summary = buildRecap(sessions, "2026-11", { meta[it] }, parseEpochMs("2026-12-05T18:00:00Z"))
        val slides = buildStorySlides(summary)
        assertTrue(slides.any { it.id == RecapSlideKind.Hour })
        // intro (5200) + minutes (6000) + topTrack (6000) + topTracks (6000) + topArtist (9000) + topArtists (6000) + topAlbum (9000) + topAlbums (6000)
        // all share trackKey "youtube:ccccccccccc" in this fixture.
        assertEquals(5200L + 6000L + 6000L + 6000L + 9000L + 6000L + 9000L + 6000L, contiguousTrackDwellMs(slides, 0))

        // Verify gradient helpers match recap-format.ts rules.
        assertEquals("#1ed760", clampGradientColor("#1ed760", 0.7))
        assertTrue(clampGradientColor("#ffffff", 0.35) != "#ffffff")
        val monoNormalized = normalizeTrackGradientColor("#d0d0d0")
        assertFalse(monoNormalized.equals("#d0d0d0", ignoreCase = true))
    }

    @Test
    fun bridgeFixtureHostAndPlayerMessagesRoundTrip() {
        val bridgeFixture = fixture("recap-bridge-contract.json")
        assertEquals(RECAP_BRIDGE_PROTOCOL, bridgeFixture.getValue("protocolVersion").jsonPrimitive.int)

        val summaryJson = bridgeFixture.getValue("summary").jsonObject
        assertTrue(RecapBridge.isValidSummaryJson(summaryJson))

        val hostMessages = bridgeFixture.getValue("hostToPlayer").jsonArray.map { it.jsonObject }
        assertTrue(hostMessages.isNotEmpty())
        hostMessages.forEachIndexed { idx, expectedObj ->
            val decoded = RecapBridge.decodeHostMessage(expectedObj.toString())
            assertNotNull("hostToPlayer[$idx] should decode", decoded)
            val reencoded = RecapBridge.encodeHostMessageJson(decoded!!)
            assertEquals("hostToPlayer[$idx] round-trip mismatch", expectedObj, reencoded)
        }

        val playerMessages = bridgeFixture.getValue("playerToHost").jsonArray.map { it.jsonObject }
        assertTrue(playerMessages.isNotEmpty())
        playerMessages.forEachIndexed { idx, expectedObj ->
            val decoded = RecapBridge.decodePlayerMessage(expectedObj.toString())
            assertNotNull("playerToHost[$idx] should decode", decoded)
            val reencoded = RecapBridge.encodePlayerMessageJson(decoded!!)
            assertEquals("playerToHost[$idx] round-trip mismatch", expectedObj, reencoded)
        }
    }

    @Test
    fun bridgeCanonicalSummaryNormalizationAndEscapingWork() {
        val contract = fixture("recap-contract.json")
        val now = parseEpochMs(contract.getValue("now").jsonPrimitive.content)
        val periodId = contract.getValue("periodId").jsonPrimitive.content
        val baseMeta = loadContractMeta(contract)
        val portableMeta = baseMeta.mapValues { (key, value) ->
            if (key == baseMeta.keys.first()) value.copy(source = "portable") else value
        }
        val sessions = loadContractSessions(contract)
        val summary = buildRecap(sessions, periodId, { portableMeta[it] }, now)
        val topArtistName = summary.top.artists.first().name
        val portraitUrl = "https://lh3.googleusercontent.com/artist-portrait=w512-h512"

        val canonical = RecapBridge.toCanonicalSummaryJson(
            summary = summary,
            artistPortraits = mapOf(topArtistName to portraitUrl),
        )
        assertTrue(RecapBridge.isValidSummaryJson(canonical))
        assertEquals(summary.periodId, canonical.getValue("periodId").jsonPrimitive.content)
        assertEquals("month", canonical.getValue("kind").jsonPrimitive.content)

        val tracks = canonical.getValue("top").jsonObject.getValue("tracks").jsonArray
        assertTrue(tracks.all { it.jsonObject.getValue("item") === JsonNull })
        assertTrue(tracks.all {
            val source = it.jsonObject.getValue("source").jsonPrimitive.content
            source == "local" || source == "youtube"
        })

        val topArtistObj = canonical.getValue("top").jsonObject.getValue("artists").jsonArray.first().jsonObject
        assertEquals(portraitUrl, topArtistObj.getValue("artwork").jsonPrimitive.content)

        val dangerousMsg = RecapHostToPlayerMessage.ShareResult(
            requestId = "req\"'\\\u2028\u2029",
            ok = false,
            error = "Err</script>\nline2",
        )
        val script = RecapBridge.buildReceiveScript(dangerousMsg)
        assertTrue(script.startsWith("window.__OPENFY_RECAP__&&window.__OPENFY_RECAP__.receive(\""))
        assertTrue(script.endsWith("\");"))
        assertFalse(script.contains('\u2028'))
        assertFalse(script.contains('\u2029'))
    }

    @Test
    fun bridgeRejectsInvalidMessagesAndEnforcesSecurityRules() {
        assertNull(RecapBridge.decodePlayerMessage("""{"protocol":2,"type":"ready"}"""))
        assertNull(RecapBridge.decodePlayerMessage("""{"protocol":1,"type":"playbackPaused","paused":"true"}"""))
        assertNull(RecapBridge.decodePlayerMessage("""{"protocol":1,"type":"close","reason":"hacked"}"""))
        assertNull(RecapBridge.decodePlayerMessage("""{"protocol":1,"type":"sharePng","requestId":"1","slideId":"summary","filename":"a.png","title":"t","mime":"image/jpeg","base64":"AAAA"}"""))
        assertNull(RecapBridge.decodeHostMessage("""{"protocol":1,"type":"setPaused","paused":true,"reason":"unknown"}"""))
        assertNull(RecapBridge.decodeHostMessage("""{"protocol":1,"type":"command","command":{"type":"seekSlide","index":"1","settled":true}}"""))
        assertEquals(
            RecapCommand.SeekSlide(index = 2, settled = true, animateEntrance = false),
            (RecapBridge.decodeHostMessage("""{"protocol":1,"type":"command","command":{"type":"seekSlide","index":2,"settled":true,"animateEntrance":false}}""") as RecapHostToPlayerMessage.Command).command,
        )
        assertEquals(
            RecapPlayerToHostMessage.Ready,
            RecapBridge.decodePlayerMessage("""{"protocol":1,"type":"ready"}"""),
        )

        val fixturePng = fixture("recap-bridge-contract.json")
            .getValue("playerToHost").jsonArray
            .map { it.jsonObject }
            .first { it.getValue("type").jsonPrimitive.content == "sharePng" }
            .getValue("base64").jsonPrimitive.content
        val pngBytes = RecapShareSheet.decodePngBase64(fixturePng)
        assertTrue(pngBytes.isNotEmpty())
        assertEquals(0x89.toByte(), pngBytes[0])

        val badPngRejected = runCatching { RecapShareSheet.decodePngBase64("aGVsbG8gd29ybGQ=") }.isFailure
        assertTrue(badPngRejected)

        assertEquals("evil.png", RecapShareSheet.sanitizeFilename("../../evil.png"))
        assertEquals("card.png", RecapShareSheet.sanitizeFilename("..\\..\\dir\\card.png"))
        assertEquals("openfy-resumen.png", RecapShareSheet.sanitizeFilename("a/b/.."))
        assertEquals("openfy-resumen-2026.png", RecapShareSheet.sanitizeFilename("openfy-resumen-2026"))

        assertTrue(RecapWebAssetHandler.isAllowedArtworkUrl("https://lh3.googleusercontent.com/abc=w512-h512".toHttpUrl()))
        assertTrue(RecapWebAssetHandler.isAllowedArtworkUrl("https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg".toHttpUrl()))
        assertTrue(RecapWebAssetHandler.isAllowedArtworkUrl("https://yt3.ggpht.com/avatar".toHttpUrl()))
        assertFalse(RecapWebAssetHandler.isAllowedArtworkUrl("http://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg".toHttpUrl()))
        assertFalse(RecapWebAssetHandler.isAllowedArtworkUrl("https://evil.example.com/a.jpg".toHttpUrl()))
        assertFalse(RecapWebAssetHandler.isAllowedArtworkUrl("https://ytimg.com.evil.com/a.jpg".toHttpUrl()))
        assertFalse(RecapWebAssetHandler.isAllowedArtworkUrl("https://user:pass@i.ytimg.com/a.jpg".toHttpUrl()))
        assertFalse(RecapWebAssetHandler.isAllowedArtworkUrl("https://i.ytimg.com:8443/a.jpg".toHttpUrl()))

        assertTrue(RecapWebAssetHandler.isSafeFontName("Rubik[wght].ttf"))
        assertTrue(RecapWebAssetHandler.isSafeFontName("nunito-900-latin.woff2"))
        assertFalse(RecapWebAssetHandler.isSafeFontName("../secret.ttf"))
        assertFalse(RecapWebAssetHandler.isSafeFontName("sub/font.ttf"))
        assertTrue(RecapWebAssetHandler.isSafeMotionKey("youtube:dQw4w9WgXcQ"))
        assertFalse(RecapWebAssetHandler.isSafeMotionKey("../secret.mp4"))
        assertFalse(RecapWebAssetHandler.isSafeMotionKey("a/b.mp4"))
    }
}

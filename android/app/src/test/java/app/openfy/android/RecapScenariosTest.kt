package app.openfy.android

import app.openfy.android.recap.RecapBridge
import app.openfy.android.recap.RecapKind
import app.openfy.android.recap.RecapPeriod
import app.openfy.android.recap.RecapSessionInput
import app.openfy.android.recap.RecapSummary
import app.openfy.android.recap.RecapTrackMeta
import app.openfy.android.recap.availablePeriods
import app.openfy.android.recap.buildRecap
import app.openfy.android.recap.buildStorySlides
import app.openfy.android.recap.isHomePeriodEligible
import app.openfy.android.recap.isPeriodAvailable
import app.openfy.android.recap.isRecapPeriodId
import app.openfy.android.recap.periodBounds
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant

/** Edge cases pinned for every platform by recap-scenarios-contract.json and recap-bridge-contract.json. */
class RecapScenariosTest {
    private fun fixture(name: String): JsonObject =
        Json.parseToJsonElement(javaClass.classLoader!!.getResourceAsStream(name)!!.bufferedReader().readText()).jsonObject

    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.contentOrNull
    private fun millis(iso: String) = Instant.parse(iso).toEpochMilli()
    private val contract by lazy { fixture("recap-scenarios-contract.json") }

    @Test
    fun periodsHaveTheSameBoundsIncludingLeapYears() {
        for (row in contract.getValue("periods").jsonArray.map { it.jsonObject }) {
            val id = row.text("id")!!
            val bounds = periodBounds(id)
            assertTrue(id, isRecapPeriodId(id))
            assertEquals(id, listOf(row.text("kind"), row.text("from"), row.text("to")), listOf(bounds.kind.name.lowercase(), bounds.from, bounds.to))
        }
        for (id in contract.getValue("invalidPeriods").jsonArray.map { it.jsonPrimitive.content }) {
            assertFalse("«$id»", isRecapPeriodId(id))
        }
    }

    @Test
    fun periodsOpenAtMidnightInMexicoCity() {
        for (row in contract.getValue("calendar").jsonArray.map { it.jsonObject }) {
            val id = row.text("id")!!
            val now = millis(row.text("at")!!)
            assertEquals("$row", row.getValue("available").jsonPrimitive.boolean, isPeriodAvailable(id, now))
            val period = RecapPeriod(id, if (id.length == 4) RecapKind.Year else RecapKind.Month, false, 0, 0)
            assertEquals("$row", row.getValue("home").jsonPrimitive.boolean, isHomePeriodEligible(period, now))
        }
    }

    @Test
    fun everyScenarioMatchesTheOtherEngines() {
        val meta = contract.getValue("tracks").jsonObject.mapValues { (_, value) ->
            val row = value.jsonObject
            RecapTrackMeta(
                title = row.text("title")!!, artists = row.getValue("artists").jsonArray.map { it.jsonPrimitive.content },
                album = row.text("album"), albumId = row.text("albumId"), artwork = row.text("artwork"),
                genres = row.getValue("genres").jsonArray.map { it.jsonPrimitive.content }, source = row.text("source")!!,
            )
        }
        for (scenario in contract.getValue("scenarios").jsonArray.map { it.jsonObject }) {
            val now = millis(scenario.text("now")!!)
            val id = scenario.text("periodId")!!
            val sessions = scenario.getValue("sessions").jsonArray.map { it.jsonObject }.map { row ->
                RecapSessionInput(
                    trackKey = row.text("track")!!, startedAt = millis(row.text("startedAt")!!),
                    qualifiedAt = row.text("qualifiedAt")?.let(::millis),
                    days = row.getValue("days").jsonObject.mapValues { it.value.jsonPrimitive.long },
                )
            }
            val actual = outline(buildRecap(sessions.reversed(), id, { meta[it] }, now), availablePeriods(sessions, now).any { it.id == id })
            val expected = scenario.getValue("expected").jsonObject
            assertEquals(scenario.text("name"), expected.keys, actual.keys)
            for ((key, value) in expected) assertEquals("${scenario.text("name")}: $key", value, actual[key])
        }
    }

    private fun outline(summary: RecapSummary, available: Boolean): JsonObject = buildJsonObject {
        fun list(values: List<String>) = buildJsonArray { values.forEach { add(JsonPrimitive(it)) } }
        put("available", available)
        put("from", summary.from)
        put("to", summary.to)
        put("dataFrom", summary.dataFrom)
        put("partial", summary.partial)
        put("totals", buildJsonObject {
            put("listenedMs", summary.totals.listenedMs)
            put("plays", summary.totals.plays)
            put("distinctTracks", summary.totals.distinctTracks)
            put("distinctArtists", summary.totals.distinctArtists)
            put("activeDays", summary.totals.activeDays)
        })
        put("tracks", list(summary.top.tracks.map { it.key }))
        put("artistLabels", list(summary.top.tracks.map { it.artist }))
        put("artists", list(summary.top.artists.map { it.name }))
        put("genres", list(summary.top.genres.map { it.name }))
        put("albums", buildJsonArray {
            for (album in summary.top.albums) add(buildJsonObject {
                put("name", album.name)
                put("artwork", album.artwork)
                put("trackKey", album.trackKey)
            })
        })
        put("hours", buildJsonObject {
            summary.habits.hours.forEachIndexed { hour, minutes -> if (minutes > 0) put("$hour", minutes) }
        })
        put("weekdays", buildJsonArray { summary.habits.weekdays.forEach { add(JsonPrimitive(it)) } })
        put("favoriteHour", summary.habits.favoriteHour)
        put("favoriteWeekday", summary.habits.favoriteWeekday)
        put("longestStreak", summary.habits.longestStreak?.let {
            buildJsonObject { put("days", it.days); put("from", it.from); put("to", it.to) }
        } ?: JsonNull)
        put("biggestDay", summary.habits.biggestDay?.let {
            buildJsonObject { put("day", it.day); put("listenedMs", it.listenedMs) }
        } ?: JsonNull)
        put("discoveries", buildJsonObject {
            put("newTracks", summary.discoveries.newTracks)
            put("newArtists", summary.discoveries.newArtists)
            put("topNew", list(summary.discoveries.topNew.map { it.key }))
        })
        put("highlight", summary.highlight?.let {
            buildJsonObject {
                put("kind", it.kind)
                put("track", it.track.key)
                put("plays", it.plays)
                put("previousPlays", it.previousPlays)
                put("from", it.from)
                put("to", it.to)
                put("firstListenMs", it.firstListenMs)
            }
        } ?: JsonNull)
        put("slides", list(buildStorySlides(summary).map { it.id.id }))
    }

    @Test
    fun malformedPlayerMessagesAreIgnored() {
        val bridge = fixture("recap-bridge-contract.json")
        for (row in bridge.getValue("invalidPlayerToHost").jsonArray.map { it.jsonObject }) {
            assertNull(row.text("name"), RecapBridge.decodePlayerMessage(row.text("message")!!))
        }
        val limit = bridge.getValue("maxChunkBase64").jsonPrimitive.int
        fun chunk(length: Int) =
            """{"protocol":1,"type":"shareChunk","requestId":"1-0","filename":"a.gif","offset":0,"last":false,"base64":"${"A".repeat(length)}"}"""
        assertNotNull(RecapBridge.decodePlayerMessage(chunk(limit)))
        assertNull(RecapBridge.decodePlayerMessage(chunk(limit + 4)))
    }
}

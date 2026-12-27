package app.openfy.android

import app.openfy.android.data.Song
import app.openfy.android.data.toMixAnalysis
import app.openfy.android.playback.ALIGN_GIVE_UP_SECONDS
import app.openfy.android.playback.alignmentRate
import app.openfy.android.playback.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import kotlin.math.abs

class MixContractTests {
    private val fixture = Json.parseToJsonElement(
        javaClass.classLoader!!.getResourceAsStream("mix-contract.json")!!.bufferedReader().readText()
    ).jsonObject

    private val tol = fixture.getValue("tolerance").jsonPrimitive.double

    private fun JsonElement?.nullableStr(): String? =
        (this as? JsonPrimitive)?.takeIf { it !is JsonNull && it.isString }?.content

    private fun JsonElement?.nullableDouble(): Double? =
        (this as? JsonPrimitive)?.takeIf { it !is JsonNull && !it.isString }?.doubleOrNull

    private fun JsonElement?.nullableInt(): Int? =
        (this as? JsonPrimitive)?.takeIf { it !is JsonNull && !it.isString }?.intOrNull

    private fun JsonElement?.nullableBool(): Boolean? =
        (this as? JsonPrimitive)?.takeIf { it !is JsonNull && !it.isString }?.let {
            when (it.content) {
                "true" -> true
                "false" -> false
                else -> null
            }
        }

    @Test
    fun matchesStreamAnalysisPolicy() {
        for (row in fixture.getValue("streamAnalysis").jsonArray.map { it.jsonObject }) {
            fun flag(name: String) = row.getValue(name).jsonPrimitive.boolean
            assertEquals(row.toString(), flag("analyze"), shouldAnalyzeStream(
                TransitionMode.fromWire(row.getValue("mode").jsonPrimitive.content)!!,
                flag("smartDuration"),
                flag("online"),
                VideoNetwork.entries.first { it.name.equals(row.getValue("network").jsonPrimitive.content, true) },
                flag("allowMetered"),
            ))
        }
    }

    private fun parseAnalysis(elem: JsonElement?): TrackMixAnalysis? {
        val obj = elem as? JsonObject ?: return null
        return TrackMixAnalysis(
            bpm = obj.getValue("bpm").jsonPrimitive.double,
            beatOffsetMs = obj.getValue("beatOffsetMs").jsonPrimitive.int,
            camelot = obj.getValue("camelot").jsonPrimitive.content,
            introEndMs = obj["introEndMs"].nullableInt(),
            outroStartMs = obj["outroStartMs"].nullableInt(),
            introPeakMs = obj["introPeakMs"].nullableInt(),
            outroFadeStartMs = obj["outroFadeStartMs"].nullableInt(),
            analyzedAt = obj["analyzedAt"]?.jsonPrimitive?.longOrNull ?: 0L,
            bpmConfidence = obj["bpmConfidence"].nullableDouble(),
            keyConfidence = obj["keyConfidence"].nullableDouble(),
            introBpm = obj["introBpm"].nullableDouble(),
            introDownbeatMs = obj["introDownbeatMs"].nullableInt(),
            introGridConfidence = obj["introGridConfidence"].nullableDouble(),
            outroBpm = obj["outroBpm"].nullableDouble(),
            outroDownbeatMs = obj["outroDownbeatMs"].nullableInt(),
            outroGridConfidence = obj["outroGridConfidence"].nullableDouble(),
            audibleEndMs = obj["audibleEndMs"].nullableInt(),
        )
    }

    private fun parseTrackInput(obj: JsonObject): TransitionTrackInput = TransitionTrackInput(
        durationSec = obj.getValue("durationSec").jsonPrimitive.double,
        analysis = parseAnalysis(obj["analysis"]),
        albumId = obj["albumId"].nullableStr(),
        disc = obj["disc"].nullableInt(),
        trackNumber = obj["trackNumber"].nullableInt(),
    )

    @Test
    fun constantsMatchContract() {
        val c = fixture.getValue("constants").jsonObject
        assertEquals(c.getValue("defaultTransitionMode").jsonPrimitive.content, MixConstants.DEFAULT_TRANSITION_MODE.wire)
        assertEquals(c.getValue("defaultCrossfadeSeconds").jsonPrimitive.double, MixConstants.DEFAULT_CROSSFADE_SECONDS, tol)
        assertEquals(c.getValue("minCrossfadeSeconds").jsonPrimitive.double, MixConstants.MIN_CROSSFADE_SECONDS, tol)
        assertEquals(c.getValue("maxCrossfadeSeconds").jsonPrimitive.double, MixConstants.MAX_CROSSFADE_SECONDS, tol)
        assertEquals(c.getValue("beatmatchMaxDiff").jsonPrimitive.double, MixConstants.BEATMATCH_MAX_DIFF, tol)
        assertEquals(c.getValue("beatmatchMaxDiff").jsonPrimitive.double, MixConstants.MAX_BEATMATCH_DELTA, tol)
        assertEquals(c.getValue("preloadLeadSeconds").jsonPrimitive.double, MixConstants.PRELOAD_LEAD_SECONDS, tol)
        assertEquals(c.getValue("defaultSmartDuration").jsonPrimitive.boolean, MixConstants.DEFAULT_SMART_DURATION)
        assertEquals(c.getValue("minSmartDurationSeconds").jsonPrimitive.double, MixConstants.MIN_SMART_DURATION_SECONDS, tol)
        assertEquals(c.getValue("maxSmartOutroWindowSeconds").jsonPrimitive.double, MixConstants.MAX_SMART_OUTRO_WINDOW_SECONDS, tol)
        assertEquals(c.getValue("minBpmConfidence").jsonPrimitive.double, MixConstants.MIN_BPM_CONFIDENCE, tol)
        assertEquals(c.getValue("minKeyConfidence").jsonPrimitive.double, MixConstants.MIN_KEY_CONFIDENCE, tol)
        assertEquals(c.getValue("rateRecoverSeconds").jsonPrimitive.double, MixConstants.RATE_RECOVER_SECONDS, tol)
        assertEquals(c.getValue("gaplessPreloadSeconds").jsonPrimitive.double, MixConstants.GAPLESS_PRELOAD_SECONDS, tol)
        assertEquals(c.getValue("minGridConfidence").jsonPrimitive.double, MixConstants.MIN_GRID_CONFIDENCE, tol)
        assertEquals(c.getValue("beatmatchBars").jsonArray.map { it.jsonPrimitive.int }, MixConstants.BEATMATCH_BARS.toList())
        assertEquals(c.getValue("fadeOutMinSeconds").jsonPrimitive.double, MixConstants.FADE_OUT_MIN_SECONDS, tol)
        assertEquals(c.getValue("maxUnsyncedSeconds").jsonPrimitive.double, MixConstants.MAX_UNSYNCED_SECONDS, tol)
        assertEquals(c.getValue("unanalyzedPreloadSeconds").jsonPrimitive.double, MixConstants.UNANALYZED_PRELOAD_SECONDS, tol)
        assertEquals(c.getValue("endingSampleMs").jsonPrimitive.int, MixConstants.ENDING_SAMPLE_MS)
    }

    @Test
    fun camelotDistanceAndScoresMatchContract() {
        for (item in fixture.getValue("camelotDistance").jsonArray) {
            val c = item.jsonObject
            val name = c.getValue("name").jsonPrimitive.content
            val a = c["a"].nullableStr()
            val b = c["b"].nullableStr()
            val expectedDist = c["expectedDistance"].nullableInt()
            val expectedScore = c.getValue("expectedScore").jsonPrimitive.double

            assertEquals("$name distance", expectedDist, camelotDistance(a, b))
            assertEquals("$name score", expectedScore, camelotCompatibilityScore(a, b), tol)
        }
    }

    @Test
    fun bpmCompatibilityMatchesContract() {
        for (item in fixture.getValue("bpmCompatibility").jsonArray) {
            val c = item.jsonObject
            val name = c.getValue("name").jsonPrimitive.content
            val fromBpm = c["fromBpm"].nullableDouble()
            val toBpm = c["toBpm"].nullableDouble()
            val expectedMatchObj = c["expectedMatch"] as? JsonObject
            val expectedScore = c.getValue("expectedScore").jsonPrimitive.double

            val actualMatch = if (fromBpm != null && toBpm != null) bpmMatch(fromBpm, toBpm) else null
            if (expectedMatchObj == null) {
                assertNull("$name expected null match", actualMatch)
            } else {
                assertNotNull("$name expected non-null match", actualMatch)
                assertEquals("$name matchedToBpm", expectedMatchObj.getValue("matchedToBpm").jsonPrimitive.double, actualMatch!!.matchedToBpm, tol)
                assertEquals("$name ratio", expectedMatchObj.getValue("ratio").jsonPrimitive.double, actualMatch.ratio, tol)
                assertEquals("$name diffFraction", expectedMatchObj.getValue("diffFraction").jsonPrimitive.double, actualMatch.diffFraction, tol)
            }
            assertEquals("$name score", expectedScore, bpmCompatibilityScore(fromBpm, toBpm), tol)
        }
    }

    private fun verifyPlans(arrayName: String) {
        for (item in fixture.getValue(arrayName).jsonArray) {
            val c = item.jsonObject
            val name = c.getValue("name").jsonPrimitive.content
            val outObj = c.getValue("outgoing").jsonObject
            val inObj = c.getValue("incoming").jsonObject
            val opts = c.getValue("options").jsonObject
            val exp = c.getValue("expected").jsonObject

            val plan = computeTransitionPlan(
                outgoing = parseTrackInput(outObj),
                incoming = parseTrackInput(inObj),
                mode = sanitizeTransitionMode(opts.getValue("mode").jsonPrimitive.content),
                crossfadeSeconds = opts.getValue("crossfadeSeconds").jsonPrimitive.double,
                smartDuration = opts["smartDuration"].nullableBool() ?: false,
                inOrder = opts["inOrder"].nullableBool() ?: false,
            )

            assertEquals("$name kind", exp.getValue("kind").jsonPrimitive.content, plan.kind.wire)
            assertEquals("$name durationSec", exp.getValue("durationSec").jsonPrimitive.double, plan.durationSec, tol)
            assertEquals("$name outgoingStartSec", exp.getValue("outgoingStartSec").jsonPrimitive.double, plan.outgoingStartSec, tol)
            assertEquals("$name incomingStartSec", exp.getValue("incomingStartSec").jsonPrimitive.double, plan.incomingStartSec, tol)
            assertEquals("$name bassSwap", exp.getValue("bassSwap").jsonPrimitive.boolean, plan.bassSwap)
            assertEquals("$name incomingInitialRate", exp.getValue("initialPlaybackRate").jsonPrimitive.double, plan.incomingInitialRate, tol)
            assertEquals("$name targetPlaybackRate", exp.getValue("targetPlaybackRate").jsonPrimitive.double, plan.targetPlaybackRate, tol)
            assertEquals("$name preloadLeadSec", exp.getValue("preloadLeadSec").jsonPrimitive.double, plan.preloadLeadSec, tol)
            assertEquals("$name compatibilityScore", exp.getValue("compatibilityScore").jsonPrimitive.double, plan.compatibilityScore, tol)
            assertEquals("$name outCurvePower", exp.getValue("outCurvePower").jsonPrimitive.double, plan.outCurvePower, tol)
            assertEquals("$name inCurvePower", exp.getValue("inCurvePower").jsonPrimitive.double, plan.inCurvePower, tol)
            assertEquals("$name rateHoldSec", exp.getValue("rateHoldSec").jsonPrimitive.double, plan.rateHoldSec, tol)
            assertEquals("$name rateRecoverSec", exp.getValue("rateRecoverSec").jsonPrimitive.double, plan.rateRecoverSec, tol)
            assertEquals("$name outHold", exp.getValue("outHold").jsonPrimitive.double, plan.outHold, tol)
            assertEquals("$name watchEnding", exp.getValue("watchEnding").jsonPrimitive.boolean, plan.watchEnding)
            assertEquals("$name reason", exp.getValue("reason").jsonPrimitive.content, plan.reason)
        }
    }

    @Test
    fun manualTransitionPlansMatchContract() = verifyPlans("transitionPlans")

    @Test
    fun smartTransitionPlansMatchContract() = verifyPlans("smartTransitionPlans")

    @Test
    fun equalPowerAndCurvedGainsMatchContract() {
        for (item in fixture.getValue("equalPower").jsonArray) {
            val c = item.jsonObject
            val gains = equalPowerGains(c.getValue("progress").jsonPrimitive.double)
            assertEquals(c.getValue("outGain").jsonPrimitive.double, gains.out, tol)
            assertEquals(c.getValue("inGain").jsonPrimitive.double, gains.`in`, tol)
        }
        for (item in fixture.getValue("equalPowerCurved").jsonArray) {
            val c = item.jsonObject
            val gains = equalPowerGains(
                progress = c.getValue("progress").jsonPrimitive.double,
                outCurvePower = c.getValue("outCurvePower").jsonPrimitive.double,
                inCurvePower = c.getValue("inCurvePower").jsonPrimitive.double,
            )
            assertEquals(c.getValue("outGain").jsonPrimitive.double, gains.out, tol)
            assertEquals(c.getValue("inGain").jsonPrimitive.double, gains.`in`, tol)
        }
    }

    @Test
    fun heldOutgoingGainMatchesContract() {
        for (c in fixture.getValue("equalPowerHold").jsonArray.map { it.jsonObject }) {
            val gains = equalPowerGains(c.getValue("progress").jsonPrimitive.double, outHold = c.getValue("outHold").jsonPrimitive.double)
            assertEquals(c.getValue("outGain").jsonPrimitive.double, gains.out, tol)
            assertEquals(c.getValue("inGain").jsonPrimitive.double, gains.`in`, tol)
        }
    }

    @Test
    fun alignmentMatchesContract() {
        val alignment = fixture.getValue("alignment").jsonObject
        assertEquals(alignment.getValue("giveUpSeconds").jsonPrimitive.double, ALIGN_GIVE_UP_SECONDS, tol)
        for (c in alignment.getValue("rates").jsonArray.map { it.jsonObject }) {
            assertEquals(c.getValue("rate").jsonPrimitive.double, alignmentRate(c.getValue("offsetSec").jsonPrimitive.double), tol)
        }
        assertEquals(1.0, alignmentRate(Double.NaN), 0.0)
    }

    @Test
    fun endingWatchMatchesContract() {
        for (c in fixture.getValue("endingWatch").jsonArray.map { it.jsonObject }) {
            val duration = c.getValue("durationSec").jsonPrimitive.double
            val start = c.getValue("start").jsonPrimitive.double
            val levels = c.getValue("levels").jsonArray.map { row -> row.jsonArray.map { it.jsonPrimitive.double } }
            val watch = EndingWatch(duration)
            var fired: Int? = null
            var i = 0
            while (fired == null) {
                val t = start + i / 10.0
                if (t > duration + 1e-9) break
                var k = 0
                while (k < levels.size - 2 && levels[k + 1][0] <= t) k++
                val (t0, d0) = levels[k]
                val (t1, d1) = levels[k + 1]
                val db = d0 + (d1 - d0) * ((t - t0) / (t1 - t0)).coerceIn(0.0, 1.0)
                if (watch.sample(t, if (db <= -80.0) 0.0 else Math.pow(10.0, db / 20.0))) fired = i
                i++
            }
            assertEquals(c.getValue("name").jsonPrimitive.content, c["firesAtSample"].nullableInt(), fired)
        }
    }

    @Test
    fun shuffleModesAndTransitionSettingsMatchContract() {
        val shuffleModes = fixture.getValue("shuffleModes").jsonObject
        for (item in shuffleModes.getValue("normalize").jsonArray) {
            val c = item.jsonObject
            val mode = c["mode"].nullableStr()
            val legacy = c.getValue("legacyShuffle").jsonPrimitive.boolean
            val expected = c.getValue("expected").jsonPrimitive.content
            assertEquals(c.toString(), expected, normalizeShuffleMode(mode, legacy).wire)
        }
        for (item in shuffleModes.getValue("cycle").jsonArray) {
            val c = item.jsonObject
            val cur = normalizeShuffleMode(c.getValue("current").jsonPrimitive.content)
            val expected = c.getValue("next").jsonPrimitive.content
            assertEquals(expected, nextShuffleMode(cur).wire)
        }

        val ts = fixture.getValue("transitionSettings").jsonObject
        for (item in ts.getValue("modeSanitize").jsonArray) {
            val c = item.jsonObject
            assertEquals(c.getValue("expected").jsonPrimitive.content, sanitizeTransitionMode(c["input"].nullableStr()).wire)
        }
        for (item in ts.getValue("crossfadeSanitize").jsonArray) {
            val c = item.jsonObject
            assertEquals(c.getValue("expected").jsonPrimitive.double, sanitizeCrossfadeSeconds(c["input"].nullableDouble()), tol)
        }
        for (item in ts.getValue("smartDurationSanitize").jsonArray) {
            val c = item.jsonObject
            assertEquals(c.getValue("expected").jsonPrimitive.boolean, sanitizeSmartDuration(c["input"].nullableBool()))
        }
    }

    // ---- SmartQueue tests ----

    private data class TestQueueItem(val queueId: String, val songId: String)

    @Test
    fun smartQueueRestoresOriginalOrderIncludingDuplicates() {
        val orig = listOf(
            TestQueueItem("q1", "a"),
            TestQueueItem("q2", "b"),
            TestQueueItem("q3", "a"),
            TestQueueItem("q4", "c"),
            TestQueueItem("q5", "d"),
        )
        val originalKeys = orig.map { it.queueId }

        val shuffled = SmartQueue.orderPending(
            entries = orig,
            index = 1,
            originalOrder = originalKeys,
            mode = ShuffleMode.Shuffle,
            entryKeyOf = { it.queueId },
            random = { 0.37 },
        )
        assertEquals(orig.take(2), shuffled.take(2))
        assertEquals(orig.toSet(), shuffled.toSet())

        val restored = SmartQueue.orderPending(
            entries = shuffled,
            index = 1,
            originalOrder = originalKeys,
            mode = ShuffleMode.Off,
            entryKeyOf = { it.queueId },
        )
        assertEquals(orig, restored)
    }

    @Test
    fun smartQueuePrefersCompatibleTracksAndHandlesUnanalyzedNeutralWeight() {
        val analyses = mapOf(
            "anchor" to TrackMixAnalysis(124.0, 0, "8A"),
            "compat1" to TrackMixAnalysis(125.0, 0, "8A"), // score ~1.0
            "compat2" to TrackMixAnalysis(123.0, 0, "9A"), // score ~0.955
            "clash1" to TrackMixAnalysis(75.0, 0, "2B"),   // very low score
            "clash2" to TrackMixAnalysis(175.0, 0, "3B"),  // very low score
        )
        val items = listOf("anchor", "clash1", "compat2", "clash2", "compat1", "unanalyzed")
        // With random = 0.0, pickSmartCandidate always selects top-scored candidate in the top-6 pool.
        val smartOrdered = SmartQueue.orderPending(
            entries = items,
            index = 0,
            originalOrder = items,
            mode = ShuffleMode.Smart,
            analysisFor = { analyses[it] },
            random = { 0.0 },
        )
        assertEquals("anchor", smartOrdered[0])
        assertEquals("compat1", smartOrdered[1])
        assertEquals("compat2", smartOrdered[2])
        assertEquals(items.toSet(), smartOrdered.toSet())
        assertEquals(items.size, smartOrdered.size)

        // Neutral 0.5 weight when anchor and candidate are unanalyzed: trackCompatibilityScore is 0.5
        assertEquals(0.5, trackCompatibilityScore(null, analyses["compat1"]), tol)
        assertEquals(0.5, trackCompatibilityScore(analyses["anchor"], null), tol)
    }

    @Test
    fun smartQueueWidensEveryFifthStepAndMixNextRoundAvoidsRepeatingLast() {
        val analyses = HashMap<String, TrackMixAnalysis>()
        analyses["s0"] = TrackMixAnalysis(120.0, 0, "8A")
        for (i in 1..10) {
            analyses["compat$i"] = TrackMixAnalysis(120.0 + i * 0.1, 0, "8A")
        }
        analyses["far1"] = TrackMixAnalysis(175.0, 0, "2B")
        val queue = listOf("s0") + (1..10).map { "compat$it" } + listOf("far1")

        // For steps 0..4 (output indices 1..5), candidate pool is capped to top 6 so far1 is excluded.
        // At step 5 (output index 6), candidate pool widens to all remaining 7 items, so random = 0.999999 picks far1.
        val smart = SmartQueue.orderPending(
            entries = queue,
            index = 0,
            originalOrder = queue,
            mode = ShuffleMode.Smart,
            analysisFor = { analyses[it] },
            random = { 0.999999 },
        )
        assertEquals(queue.size, smart.size)
        assertEquals(queue.toSet(), smart.toSet())
        assertEquals("far1", smart[6])

        val noAnchor = SmartQueue.orderPending(
            entries = queue,
            index = -1,
            originalOrder = queue,
            mode = ShuffleMode.Smart,
            analysisFor = { analyses[it] },
            hasAnchor = false,
            random = { 0.0 },
        )
        assertEquals(queue.size, noAnchor.size)
        assertEquals(queue.toSet(), noAnchor.toSet())

        // mixNextRound must not repeat last track at index 0
        val roundSmart = SmartQueue.mixNextRound(
            entries = queue,
            mode = ShuffleMode.Smart,
            analysisFor = { analyses[it] },
            random = { 0.25 },
        )
        assertEquals(queue.size, roundSmart.size)
        assertEquals(queue.toSet(), roundSmart.toSet())
        assertNotEquals(queue.last(), roundSmart.first())

        val roundShuffle = SmartQueue.mixNextRound(
            entries = queue,
            mode = ShuffleMode.Shuffle,
            random = { 0.99 },
        )
        assertEquals(queue.size, roundShuffle.size)
        assertEquals(queue.toSet(), roundShuffle.toSet())
        assertNotEquals(queue.last(), roundShuffle.first())
    }

    @Test
    fun songToMixAnalysisMapsValidAndIncompleteRows() {
        val incomplete = Song(id = "local:1", title = "Missing")
        assertNull(incomplete.toMixAnalysis())

        val invalidBpm = Song(id = "local:2", title = "Bad", bpm = 0.0, beatOffsetMs = 0, camelot = "8A")
        assertNull(invalidBpm.toMixAnalysis())

        val valid = Song(
            id = "local:3",
            title = "Ready",
            bpm = 124.0,
            beatOffsetMs = 120,
            camelot = "9A",
            bpmConfidence = 0.91,
            keyConfidence = 0.74,
            introEndMs = 2500,
            outroStartMs = 190000,
            introPeakMs = 16000,
            outroFadeStartMs = 172000,
            mixAnalyzedAt = 5555L,
            mixScanned = 1,
        )
        val parsed = valid.toMixAnalysis()
        assertNotNull(parsed)
        assertEquals(124.0, parsed!!.bpm, 0.0)
        assertEquals(120, parsed.beatOffsetMs)
        assertEquals("9A", parsed.camelot)
        assertEquals(0.91, parsed.bpmConfidence!!, tol)
        assertEquals(0.74, parsed.keyConfidence!!, tol)
        assertEquals(2500, parsed.introEndMs)
        assertEquals(190000, parsed.outroStartMs)
        assertEquals(16000, parsed.introPeakMs)
        assertEquals(172000, parsed.outroFadeStartMs)
        assertEquals(5555L, parsed.analyzedAt)
    }

    @Test
    fun nanConfidenceTreatedAsUnreliableAndNullAsReliable() {
        val nanBpm = TrackMixAnalysis(124.0, 0, "8A", bpmConfidence = Double.NaN, keyConfidence = 0.9)
        val nanKey = TrackMixAnalysis(124.0, 0, "8A", bpmConfidence = 0.9, keyConfidence = Double.NaN)
        val legacy = TrackMixAnalysis(124.0, 0, "8A")
        assertFalse(isBpmReliable(nanBpm))
        assertTrue(isKeyReliable(nanBpm))
        assertTrue(isBpmReliable(nanKey))
        assertFalse(isKeyReliable(nanKey))
        assertTrue(isBpmReliable(legacy))
        assertTrue(isKeyReliable(legacy))
    }
}

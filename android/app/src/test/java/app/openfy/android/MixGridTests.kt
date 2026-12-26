package app.openfy.android

import app.openfy.android.playback.MixConstants
import app.openfy.android.playback.TrackMixAnalysis
import app.openfy.android.playback.analyzeHeadAndTailForMix
import app.openfy.android.playback.analyzePcmForMix
import app.openfy.android.playback.fitSectionGrid
import app.openfy.android.playback.jsRound
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.*
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

private const val RATE = 22050
private const val MODULUS = 2147483647L

/** Same synthetic songs as tests/helpers/mix-songs.ts. */
private class Song(
    val name: String, val bpm: Double, val first: Double, val style: String, val seed: Long, val duration: Int,
    val mixes: Boolean = true, val ambiguous: Boolean = false, val perBar: Int = 4, val chordEvery: Int? = null,
    val push: Double = 0.0, val mask: Double = 0.0, val drift: Double = 0.0, val fadeFrom: Double? = null,
) {
    constructor(json: JsonObject) : this(
        json.getValue("name").jsonPrimitive.content, json.getValue("bpm").jsonPrimitive.double, json.getValue("first").jsonPrimitive.double,
        json.getValue("style").jsonPrimitive.content, json.getValue("seed").jsonPrimitive.int.toLong(), json.getValue("durationSec").jsonPrimitive.int,
        json.getValue("mixes").jsonPrimitive.booleanOrNull!!, json["ambiguous"]?.jsonPrimitive?.booleanOrNull ?: false,
        json["beatsPerBar"]?.jsonPrimitive?.int ?: 4, json["chordEvery"]?.jsonPrimitive?.int,
        json["push"]?.jsonPrimitive?.doubleOrNull ?: 0.0, json["mask"]?.jsonPrimitive?.doubleOrNull ?: 0.0,
        json["drift"]?.jsonPrimitive?.doubleOrNull ?: 0.0, json["fadeFrom"]?.jsonPrimitive?.doubleOrNull,
    )

    fun synthesize(): Pair<FloatArray, List<Double>> {
        val pcm = FloatArray(duration * RATE)
        var state = seed
        fun noise(): Double {
            state = state * 16807 % MODULUS
            return state.toDouble() / MODULUS * 2 - 1
        }
        fun add(j: Int, value: Double) { pcm[j] = (pcm[j] + value).toFloat() }
        val beats = ArrayList<Double>()
        if (style == "noise") {
            for (i in pcm.indices) pcm[i] = (0.2 * noise()).toFloat()
            return pcm to beats
        }
        val roots = if (style == "minor") doubleArrayOf(220.0, 174.61, 130.81, 196.0) else doubleArrayOf(130.81, 196.0, 220.0, 174.61)
        var at = first
        var b = 0
        while (at < duration) {
            beats.add(at)
            val period = 60 / (bpm * (1 + drift * sin(b / 40.0)))
            val beat = b % perBar
            val start = jsRound(at * RATE).toInt()
            if (style != "pad") {
                val kick = if (perBar == 3 || style == "sparse") beat == 0 else if (style == "rock") beat == 0 || beat == 2 else true
                val snare = if (perBar == 3) beat != 0 else beat == 1 || beat == 3
                val human = if (style == "rock") jsRound(noise() * 0.006 * RATE).toInt() else 0
                var i = 0
                while (i < RATE * 0.25) {
                    val j = start + human + i
                    if (j >= 0 && j < pcm.size) {
                        val t = i.toDouble() / RATE
                        if (kick) add(j, 0.55 * exp(-18 * t) * sin(2 * PI * (55 * t + 2 * (1 - exp(-30 * t)))))
                        if (snare) add(j, 0.3 * exp(-25 * t) * noise())
                    }
                    i++
                }
                val hat = jsRound((at + period / 2) * RATE).toInt()
                i = 0
                while (i < RATE * 0.05 && hat + i < pcm.size) {
                    add(hat + i, 0.12 * exp(-80.0 * i / RATE) * noise())
                    i++
                }
            }
            val every = if (style == "pad") 0 else chordEvery ?: perBar
            var i = 0
            while (i < period * RATE && start + i < pcm.size) {
                val root = if (every > 0) roots[floor((b + i / (period * RATE) + push) / every).toInt() % 4] else 220.0
                val t = (start + i).toDouble() / RATE
                add(start + i, 0.06 * (sin(2 * PI * root * t) + sin(2 * PI * root * 1.2 * t) + sin(2 * PI * root * 1.5 * t)))
                i++
            }
            at += period
            b++
        }
        if (mask > 0) for (i in pcm.indices) add(i, mask * noise())
        if (fadeFrom != null) {
            for (i in jsRound(fadeFrom * RATE).toInt() until pcm.size) {
                pcm[i] = (pcm[i] * max(0.0, 1 - (i.toDouble() / RATE - fadeFrom) / (duration - fadeFrom))).toFloat()
            }
        }
        return pcm to beats
    }
}

private class Arrangement(val bpm: Double, val first: Double, val pcm: FloatArray)

/** Same random arrangements as tests/helpers/mix-arrangements.ts; the order of the random draws matters. */
private fun arrangeSong(seed: Long, perBar: Int = 4, seconds: Int = 45): Arrangement {
    var s = (seed * 7919 % MODULUS).let { if (it == 0L) 1L else it }
    fun u(): Double {
        s = s * 48271 % MODULUS
        return s.toDouble() / MODULUS
    }
    fun <T> pick(list: List<T>): T = list[floor(u() * list.size).toInt()]
    repeat(5) { u() }
    val bpm = 78 + u() * 70
    val beat = 60 / bpm
    val first = u() * 1.2
    val n = seconds * RATE
    val x = FloatArray(n)
    val kick = pick(listOf("four", "four", "rock", "sync", "one"))
    val snare = pick(listOf(0.08, 0.15, 0.25, 0.3, 0.0))
    val halfTime = u() < 0.12
    val bass = pick(listOf("off", "eight", "root", "sync", "walk"))
    val bassAmp = 0.08 + u() * 0.2
    val chord = pick(listOf("saw", "saw", "pluck", "sine", "none"))
    var every = pick(listOf(4, 4, 4, 2, 8, 0))
    val push = pick(listOf(0.0, 0.0, 0.0, 0.0, 0.5, 1.0))
    val hats = pick(listOf(listOf(0.5), listOf(0.0, 0.5), listOf(0.0, 0.25, 0.5, 0.75), emptyList()))
    val hatAmp = 0.03 + u() * 0.12
    val lead = u() < 0.6
    val vocal = u() < 0.5
    var noise = (seed * 31 % MODULUS).let { if (it == 0L) 3L else it }
    fun w(): Double {
        noise = noise * 16807 % MODULUS
        return noise / 1073741823.5 - 1
    }
    fun add(at: Double, len: Double, fn: (Double) -> Double) {
        val a = jsRound(at * RATE).toInt()
        val c = jsRound(len * RATE).toInt()
        var i = max(0, -a)
        while (i < c && a + i < n) {
            x[a + i] = (x[a + i] + fn(i.toDouble() / RATE)).toFloat()
            i++
        }
    }
    fun hz(midi: Int) = 440 * 2.0.pow((midi - 69) / 12.0)
    val key = 55 + floor(u() * 12).toInt()
    val minor = u() < 0.5
    val degrees = if (minor) listOf(listOf(0, 3, 7), listOf(-4, 0, 3), listOf(3, 7, 10), listOf(-2, 2, 5), listOf(5, 8, 12))
    else listOf(listOf(0, 4, 7), listOf(-3, 0, 4), listOf(-7, -3, 0), listOf(-5, -1, 2), listOf(2, 5, 9))
    if (perBar == 3 && every > 0) every = 3
    val progression = List(4) { pick(degrees) }
    val scale = if (minor) listOf(0, 3, 5, 7, 10) else listOf(0, 2, 4, 7, 9)
    val riff = List(16) { if (u() < 0.55) floor(u() * 5).toInt() else -1 }
    val sync = List(8) { it == 0 || u() < 0.4 }
    val kickSync = listOf(0.0, pick(listOf(1.5, 2.5)), pick(listOf(2.0, 2.5, 3.5)))
    fun chordAt(b: Double) = progression[if (every > 0) Math.floorMod(floor((b + push) / every).toInt(), 4) else 0]
    fun kickHit(t: Double) = add(t, 0.3) { v -> 0.5 * exp(-13 * v) * sin(2 * PI * (48 * v + 2.6 * (1 - exp(-32 * v)))) }
    fun bassHit(t: Double, b: Double, len: Double) {
        val f = hz(key + chordAt(b)[0] - 24)
        add(t, len) { v -> bassAmp * min(1.0, v * 200) * exp(-3 * v) * (sin(2 * PI * f * v) + 0.4 * sin(4 * PI * f * v)) }
    }
    var b = 0
    while (first + b * beat < seconds) {
        val t = first + b * beat
        val k = b % perBar
        if (kick == "four" || kick == "rock" && (if (perBar == 3) k == 0 else k % 2 == 0) || kick == "one" && k == 0) kickHit(t)
        if (kick == "sync") for (q in kickSync) if (floor(q).toInt() == k) kickHit(t + q % 1 * beat)
        if (snare > 0 && (if (perBar == 3) k > 0 else if (halfTime) k == 2 else k % 2 == 1)) {
            var lp = 0.0
            add(t, 0.22) { v ->
                val q = w()
                lp += 0.5 * (q - lp)
                snare * (exp(-20 * v) * (q - lp) + 0.6 * exp(-26 * v) * sin(2 * PI * 190 * v))
            }
        }
        for (h in hats) {
            var p = 0.0
            add(t + h * beat, 0.07) { v ->
                val q = w()
                val d = q - p
                p = q
                hatAmp * exp(-65 * v) * d
            }
        }
        when (bass) {
            "off" -> bassHit(t + beat / 2, b + 0.5, beat * 0.4)
            "eight" -> { bassHit(t, b.toDouble(), beat * 0.4); bassHit(t + beat / 2, b + 0.5, beat * 0.4) }
            "root" -> if (k == 0) bassHit(t, b.toDouble(), beat * 3.5)
            "walk" -> bassHit(t, b.toDouble(), beat * 0.9)
            else -> for (h in 0..1) if (sync[k * 2 + h]) bassHit(t + h * beat / 2, b + h / 2.0, beat * 0.45)
        }
        val step = if (every > 0) every else perBar
        val pluck = chord == "pluck"
        if (chord != "none" && (pluck || b % step == 0)) {
            val len = if (pluck) beat * 0.8 else step * beat
            val top = if (chord == "saw") 7 else 3
            for (note in chordAt((if (pluck) b.toDouble() else b - push) + 1e-6)) {
                val f = hz(key + note)
                add(if (pluck) t else t - push * beat, len) { v ->
                    var q = 0.0
                    for (h in 1 until top) q += sin(2 * PI * f * h * v) / (h * h * 0.8)
                    0.045 * q * minOf(1.0, v * 40, (len - v) * 30) * (if (pluck) exp(-4 * v) else 1.0)
                }
            }
        }
        if (lead) for (q in 0 until 4) {
            val r = riff[k * 4 + q]
            if (r >= 0) {
                val f = hz(key + 12 + scale[r])
                add(t + q * beat / 4, 0.3) { v -> 0.06 * exp(-9 * v) * min(1.0, v * 400) * (sin(2 * PI * f * v) + 0.5 * sin(4 * PI * f * v)) }
            }
        }
        if (vocal && u() < 0.5) {
            val f = hz(key + pick(scale) + 12)
            val d = (u() - 0.3) * beat * 0.4
            add(t + d, beat * (0.5 + u())) { v ->
                0.07 * min(1.0, v * 25) * exp(-1.5 * v) *
                    (sin(2 * PI * f * v + 0.8 * sin(2 * PI * 5.5 * v)) + 0.5 * sin(4 * PI * f * v) + 0.3 * sin(6 * PI * f * v))
            }
        }
        b++
    }
    return Arrangement(bpm, first, x)
}

/** Twin of tests/unit/mix-grid.test.ts. */
class MixGridTests {
    private val fixture = Json.parseToJsonElement(
        checkNotNull(javaClass.classLoader?.getResource("mix-grid-contract.json")).readText(),
    ).jsonObject
    private val songs = fixture.getValue("songs").jsonArray.map { Song(it.jsonObject) }
    private val maxError = fixture.getValue("maxBeatErrorMs").jsonPrimitive.double

    private fun expectEnd(song: Song, beats: List<Double>, bpm: Double?, downbeatMs: Int?, confidence: Double?, from: Double, to: Double) {
        val label = "${song.name} $from"
        val sure = confidence!! >= MixConstants.MIN_GRID_CONFIDENCE
        if (!song.ambiguous) assertEquals(label, song.mixes, sure)
        if (!sure) return
        fun nearest(at: Double) = beats.indices.minBy { abs(beats[it] - at) }
        val downbeat = downbeatMs!! / 1000.0
        for (k in -80..80) {
            val at = downbeat + k * 60 / bpm!!
            if (at >= from + 0.5 && at <= to - 0.5) assertEquals(label, 0.0, abs(beats[nearest(at)] - at) * 1000, maxError)
        }
        if (song.push != 1.0) assertEquals(label, 0, nearest(downbeat) % song.perBar)
    }

    private fun expectGrids(song: Song, analysis: TrackMixAnalysis, beats: List<Double>, lead: Double = 0.0, trail: Double = 0.0, duration: Int = song.duration) {
        expectEnd(song, beats, analysis.introBpm, analysis.introDownbeatMs, analysis.introGridConfidence, max(lead, song.first), 20.0)
        expectEnd(song, beats, analysis.outroBpm, analysis.outroDownbeatMs, analysis.outroGridConfidence, duration - 20.0, duration - trail)
    }

    private fun bothWays(pcm: FloatArray, duration: Int): List<TrackMixAnalysis> {
        val at = duration - 45
        return listOf(
            analyzePcmForMix(pcm, now = 1)!!,
            analyzeHeadAndTailForMix(pcm.copyOf(45 * RATE), pcm.copyOfRange(at * RATE, pcm.size), at.toDouble(), duration.toDouble(), now = 1)!!,
        )
    }

    @Test
    fun findsTheGridOfBothEnds() = songs.parallelStream().forEach { song ->
        val (pcm, beats) = song.synthesize()
        for (analysis in bothWays(pcm, song.duration)) expectGrids(song, analysis, beats)
    }

    @Test
    fun ignoresSilenceAroundTheMusic() {
        val base = songs[0]
        val song = Song(base.name, base.bpm, base.first, base.style, base.seed, 100)
        val (pcm, beats) = song.synthesize()
        val analysis = analyzePcmForMix(FloatArray(107 * RATE).also { pcm.copyInto(it, 3 * RATE) }, now = 1)!!
        expectGrids(song, analysis, beats.map { it + 3 }, 3.0, 4.0, 107)
        assertEquals(103_000.0, analysis.audibleEndMs!!.toDouble(), 150.0)
    }

    @Test
    fun needsEnoughAudioAndATempo() {
        assertNull(fitSectionGrid(FloatArray(11 * RATE), RATE, 120.0, true))
        assertNull(fitSectionGrid(FloatArray(20 * RATE), RATE, 0.0, false))
        assertEquals(0.0, fitSectionGrid(FloatArray(20 * RATE) { Float.NaN }, RATE, 120.0, false)!!.confidence, 0.0)
    }

    @Test
    fun isRightWheneverItIsSureAboutVariedArrangements() {
        val rules = fixture.getValue("arrangements").jsonObject
        fun number(key: String) = rules.getValue(key).jsonPrimitive.int
        val firstSeed = number("firstSeed")
        fun sure(count: Int, perBar: Int) = (0 until count).toList().parallelStream().map { i ->
            val seed = firstSeed + i
            val song = arrangeSong(seed.toLong(), perBar)
            val grid = fitSectionGrid(song.pcm, RATE, song.bpm * 1.001, seed % 2 == 0)!!
            val beat = (grid.downbeatSec - song.first) * song.bpm / 60
            Triple(seed, grid.confidence, abs(beat - jsRound(beat / 4) * 4))
        }.toList().filter { it.second >= MixConstants.MIN_GRID_CONFIDENCE }
        val accepted = sure(number("count"), 4)
        assertEquals(emptyList<Any>(), accepted.filter { it.third > 0.06 })
        assertTrue("${accepted.size}", accepted.size >= number("minAccepted"))
        assertEquals(emptyList<Any>(), sure(number("waltzes"), 3))
    }

    @Test
    fun followsTheEndingsOfTheSharedContract() {
        for (ending in fixture.getValue("endings").jsonArray.map { it.jsonObject }) {
            val name = ending.getValue("name").jsonPrimitive.content
            val gain = ending.getValue("gain").jsonArray.map { p -> p.jsonArray.map { it.jsonPrimitive.double } }
            val (pcm) = Song("", 126.0, 0.4, "club", 5, 120).synthesize()
            for (i in pcm.indices) {
                val t = i.toDouble() / RATE
                val k = gain.indexOfLast { it[0] <= t }
                if (k < 0) continue
                val next = gain.getOrNull(k + 1) ?: listOf(gain[k][0] + 1, gain[k][1])
                pcm[i] = (pcm[i] * (gain[k][1] + (next[1] - gain[k][1]) * minOf(1.0, (t - gain[k][0]) / (next[0] - gain[k][0])))).toFloat()
            }
            for (analysis in bothWays(pcm, 120)) {
                assertEquals(name, ending.getValue("fadeStartSec").jsonPrimitive.double * 1000, analysis.outroFadeStartMs!!.toDouble(), 700.0)
                assertEquals(name, ending.getValue("audibleEndSec").jsonPrimitive.double * 1000, analysis.audibleEndMs!!.toDouble(), 700.0)
            }
        }
    }

    @Test
    fun findsWhereAFadeStopsBeingHeard() {
        for (seconds in listOf(5, 20)) {
            val from = 120.0 - seconds
            val (pcm) = Song("", 126.0, 0.4, "club", 5, 120, fadeFrom = from).synthesize()
            // A linear fade is 15 dB down when 17.8 % of the level is left.
            val real = (from + seconds * (1 - 10.0.pow(-15.0 / 20))) * 1000
            for (analysis in bothWays(pcm, 120)) {
                assertEquals(real, analysis.audibleEndMs!!.toDouble(), 300.0)
                assertTrue(analysis.outroFadeStartMs!! <= analysis.audibleEndMs!!)
            }
        }
        val (full) = Song("", 126.0, 0.4, "club", 5, 90).synthesize()
        assertTrue(analyzePcmForMix(full, now = 1)!!.audibleEndMs!! > 89_700)
    }
}

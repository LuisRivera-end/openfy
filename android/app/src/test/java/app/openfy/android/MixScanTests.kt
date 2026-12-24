package app.openfy.android

import app.openfy.android.playback.MIX_SAMPLE_RATE
import app.openfy.android.playback.MixScanner
import app.openfy.android.playback.TrackMixAnalysis
import app.openfy.android.playback.analyzeHeadAndTailForMix
import app.openfy.android.playback.analyzePcmForMix
import org.junit.Assert.*
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.sin
import kotlin.random.Random

class MixScanTests {
    private fun synthBeatTrack(
        bpm: Double,
        durationSec: Double,
        beatOffsetSec: Double = 0.0,
        freqsHz: DoubleArray = doubleArrayOf(261.63, 329.63, 392.0), // C4-E4-G4 (C major -> 8B)
        leadingSilenceSec: Double = 0.0,
        trailingSilenceSec: Double = 0.0,
        fadeOutSec: Double = 0.0,
        sampleRate: Int = MIX_SAMPLE_RATE,
    ): FloatArray {
        val totalSamples = (durationSec * sampleRate).toInt()
        val out = FloatArray(totalSamples)
        val beatPeriod = 60.0 / bpm
        val leadSamples = (leadingSilenceSec * sampleRate).toInt()
        val activeEndSample = totalSamples - (trailingSilenceSec * sampleRate).toInt()
        val fadeSamples = (fadeOutSec * sampleRate).toInt()
        val fadeStartSample = (activeEndSample - fadeSamples).coerceAtLeast(leadSamples)

        for (i in leadSamples until activeEndSample) {
            val t = i.toDouble() / sampleRate
            var chord = 0.0
            for (f in freqsHz) chord += sin(2.0 * PI * f * t)
            chord = (chord / freqsHz.size) * 0.25

            // Sharp percussive kick/click every beat period aligned with beatOffsetSec
            val phaseSec = (((t - beatOffsetSec) % beatPeriod) + beatPeriod) % beatPeriod
            val kick = if (phaseSec < 0.08) {
                val env = exp(-phaseSec * 45.0)
                0.65 * env * sin(2.0 * PI * (60.0 + 140.0 * env) * phaseSec)
            } else 0.0

            var gain = 1.0
            if (fadeSamples > 0 && i > fadeStartSample) {
                val u = (i - fadeStartSample).toDouble() / fadeSamples
                gain = (1.0 - u).coerceIn(0.0, 1.0)
            }
            out[i] = ((chord + kick) * gain).toFloat()
        }
        return out
    }

    @Test
    fun headAndTailFindTempoKeyIntroAndOutro() {
        val result = analyzeHeadAndTailForMix(
            synthBeatTrack(bpm = 120.0, durationSec = 45.0, leadingSilenceSec = 2.0),
            synthBeatTrack(bpm = 120.0, durationSec = 45.0, trailingSilenceSec = 3.0),
            tailStartSec = 135.0,
            totalDurationSec = 180.0,
            now = 7777,
        )!!
        assertEquals(120.0, result.bpm, 1.0)
        assertEquals("8B", result.camelot)
        assertEquals(7777L, result.analyzedAt)
        assertEquals(2000.0, result.introEndMs!!.toDouble(), 250.0)
        assertEquals(177_000.0, result.outroStartMs!!.toDouble(), 300.0)
    }

    @Test
    fun headAndTailStitchOverlapsAndDropTheOutroWithoutTail() {
        val full = synthBeatTrack(bpm = 120.0, durationSec = 60.0, leadingSilenceSec = 1.0, trailingSilenceSec = 2.0)
        val head = full.copyOf(45 * MIX_SAMPLE_RATE)
        assertEquals(
            analyzePcmForMix(full, now = 1),
            analyzeHeadAndTailForMix(head, full.copyOfRange(20 * MIX_SAMPLE_RATE, full.size), 20.0, 60.0, now = 1),
        )
        assertNull(analyzeHeadAndTailForMix(head, FloatArray(0), 0.0, 180.0)!!.outroFadeStartMs)
        val silence = FloatArray(45 * MIX_SAMPLE_RATE)
        assertNull(analyzeHeadAndTailForMix(silence, silence, 135.0, 180.0))
    }

    @Test
    fun returnsNullForTooShortEmptyOrSilentPcm() {
        assertNull(analyzePcmForMix(FloatArray(0)))
        assertNull(analyzePcmForMix(FloatArray(MIX_SAMPLE_RATE))) // < 2 s
        assertNull(analyzePcmForMix(FloatArray(MIX_SAMPLE_RATE * 5))) // silence
        assertNull(analyzePcmForMix(FloatArray(MIX_SAMPLE_RATE * 5) { 1e-6f })) // near-silent
        assertNull(analyzePcmForMix(FloatArray(MIX_SAMPLE_RATE * 5) { 0.5f }, sampleRate = 0))
    }

    @Test
    fun detects120And128BpmAndBeatOffsetAccurately() {
        val pcm120 = synthBeatTrack(bpm = 120.0, durationSec = 24.0, beatOffsetSec = 0.15)
        val a120 = analyzePcmForMix(pcm120, MIX_SAMPLE_RATE, now = 1234L)
        assertNotNull(a120)
        assertEquals(120.0, a120!!.bpm, 1.0)
        assertTrue("beatOffsetMs=${a120.beatOffsetMs}", a120.beatOffsetMs in 0 until 500)
        assertEquals(1234L, a120.analyzedAt)

        val pcm128 = synthBeatTrack(bpm = 128.0, durationSec = 24.0, beatOffsetSec = 0.10)
        val a128 = analyzePcmForMix(pcm128, MIX_SAMPLE_RATE)
        assertNotNull(a128)
        assertEquals(128.0, a128!!.bpm, 1.5)
        assertTrue("beatOffsetMs=${a128.beatOffsetMs}", a128.beatOffsetMs in 0 until 470)
    }

    @Test
    fun detectsCamelotHarmonicKeyFromTonalChords() {
        // C major triad (C4, E4, G4) -> 8B
        val cMajor = synthBeatTrack(
            bpm = 120.0,
            durationSec = 12.0,
            freqsHz = doubleArrayOf(261.63, 329.63, 392.00),
        )
        assertEquals("8B", analyzePcmForMix(cMajor)!!.camelot)

        // A minor triad (A3, C4, E4) -> 8A
        val aMinor = synthBeatTrack(
            bpm = 120.0,
            durationSec = 12.0,
            freqsHz = doubleArrayOf(220.00, 261.63, 329.63),
        )
        assertEquals("8A", analyzePcmForMix(aMinor)!!.camelot)
    }

    @Test
    fun detectsIntroOutroAndGradualFadeBoundaries() {
        // 30s track with 2.0s leading silence and 3.0s trailing silence
        val trimmed = synthBeatTrack(
            bpm = 120.0,
            durationSec = 30.0,
            leadingSilenceSec = 2.0,
            trailingSilenceSec = 3.0,
        )
        val resTrimmed = analyzePcmForMix(trimmed)!!
        val introEnd = resTrimmed.introEndMs
        val introPeak = resTrimmed.introPeakMs
        assertNotNull(introEnd)
        assertTrue("introEndMs=$introEnd", abs(introEnd!! - 2000) <= 250)
        assertNotNull(resTrimmed.outroStartMs)
        assertTrue("outroStartMs=${resTrimmed.outroStartMs}", abs(resTrimmed.outroStartMs!! - 27000) <= 300)
        assertNotNull(introPeak)
        assertTrue(introPeak!! >= introEnd)

        // 120s track with gradual 35s fade-out (> 25s window)
        val longFade = synthBeatTrack(
            bpm = 120.0,
            durationSec = 120.0,
            fadeOutSec = 35.0,
        )
        val resLongFade = analyzePcmForMix(longFade)!!
        val outroFade = resLongFade.outroFadeStartMs
        assertNotNull(outroFade)
        val outroEnd = resLongFade.outroStartMs ?: 120_000
        assertTrue(
            "Expected outroFadeStartMs ($outroFade) to detect fade start before outroEnd ($outroEnd)",
            outroFade in 72_000 until outroEnd,
        )
    }

    @Test
    fun finalizeMixAnalysisStripsOutroWhenCappedAndPreservesWhenUncapped() {
        val sample = TrackMixAnalysis(
            bpm = 126.0,
            beatOffsetMs = 120,
            camelot = "9A",
            introEndMs = 2000,
            outroStartMs = 195000,
            introPeakMs = 14000,
            outroFadeStartMs = 180000,
            analyzedAt = 9999L,
        )
        assertNull(MixScanner.finalizeMixAnalysis(null, capped = true))
        assertEquals(sample, MixScanner.finalizeMixAnalysis(sample, capped = false))

        val stripped = MixScanner.finalizeMixAnalysis(sample, capped = true)!!
        assertEquals(126.0, stripped.bpm, 0.0)
        assertEquals(120, stripped.beatOffsetMs)
        assertEquals("9A", stripped.camelot)
        assertEquals(2000, stripped.introEndMs)
        assertEquals(14000, stripped.introPeakMs)
        assertEquals(9999L, stripped.analyzedAt)
        assertNull(stripped.outroStartMs)
        assertNull(stripped.outroFadeStartMs)
    }

    @Test
    fun computesConfidenceForClickNoiseChordAndFallbacks() {
        // Stable 120 BPM click (20 s) -> bpmConfidence ~ 0.962
        val clickLen = 20 * MIX_SAMPLE_RATE
        val click120 = FloatArray(clickLen)
        val period120 = 60.0 / 120.0
        for (i in 0 until clickLen) {
            val t = i.toDouble() / MIX_SAMPLE_RATE
            val phase = t % period120
            click120[i] = (0.5 * exp(-95.0 * phase) * sin(2.0 * PI * 1200.0 * t)).toFloat()
        }
        val clickRes = analyzePcmForMix(click120, MIX_SAMPLE_RATE)!!
        assertEquals(120.0, clickRes.bpm, 1.0)
        assertNotNull(clickRes.bpmConfidence)
        assertEquals(0.962, clickRes.bpmConfidence!!, 0.02)

        // White noise (20 s) -> bpmConfidence ~ 0, keyConfidence ~ 0
        val rng = Random(42)
        val noise = FloatArray(20 * MIX_SAMPLE_RATE) { ((rng.nextDouble() * 2.0 - 1.0) * 0.3).toFloat() }
        val noiseRes = analyzePcmForMix(noise, MIX_SAMPLE_RATE)!!
        assertNotNull(noiseRes.bpmConfidence)
        assertNotNull(noiseRes.keyConfidence)
        assertTrue("Expected low bpmConfidence for noise, got ${noiseRes.bpmConfidence}", noiseRes.bpmConfidence!! < 0.1)
        assertTrue("Expected low keyConfidence for noise, got ${noiseRes.keyConfidence}", noiseRes.keyConfidence!! < 0.1)

        // Sustained A minor chord (8 s) -> camelot 8A, keyConfidence ~ 0.885
        val amFreqs = doubleArrayOf(110.0, 130.81, 164.81, 220.0, 261.63, 329.63)
        val amChord = FloatArray(8 * MIX_SAMPLE_RATE) { i ->
            val t = i.toDouble() / MIX_SAMPLE_RATE
            var sum = 0.0
            for (f in amFreqs) sum += sin(2.0 * PI * f * t)
            ((0.25 * sum) / amFreqs.size).toFloat()
        }
        val amRes = analyzePcmForMix(amChord, MIX_SAMPLE_RATE)!!
        assertEquals("8A", amRes.camelot)
        assertNotNull(amRes.keyConfidence)
        assertEquals(0.885, amRes.keyConfidence!!, 0.02)
        assertTrue("Expected low bpmConfidence for sustained chord, got ${amRes.bpmConfidence}", amRes.bpmConfidence!! < 0.35)

        // Constant DC signal (4 s) -> tempo fallback (120, 0, bpmConfidence = 0.0)
        val dc = FloatArray(4 * MIX_SAMPLE_RATE) { 0.5f }
        val dcRes = analyzePcmForMix(dc, MIX_SAMPLE_RATE)!!
        assertEquals(120.0, dcRes.bpm, 0.0)
        assertEquals(0, dcRes.beatOffsetMs)
        assertEquals(0.0, dcRes.bpmConfidence!!, 0.0)
    }
}

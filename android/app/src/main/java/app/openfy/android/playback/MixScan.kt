package app.openfy.android.playback

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaDataSource
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Process
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import app.openfy.android.OpenfyApplication
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import java.io.File
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.ln
import kotlin.math.ln1p
import kotlin.math.log2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

const val MIX_SAMPLE_RATE = 22050
const val MIX_ANALYZER_VERSION = 4
/** Length of the first and last sections whose beat grid is measured. */
private const val GRID_SECONDS = 45
/** 15 dB under the song's normal level: below this 1 s average, the ending is no longer clearly heard. */
private val AUDIBLE_RATIO = 10.0.pow(-15.0 / 20.0)
/** 30 dB under the song's normal level: silence. */
private val SILENT_RATIO = 10.0.pow(-30.0 / 20.0)
private const val STREAM_WINDOW_SECONDS = 45
private const val MIN_BPM = 65.0
private const val MAX_BPM = 185.0
private const val TEMPO_PRIOR_CENTER_BPM = 120.0
private const val TEMPO_PRIOR_SIGMA_OCTAVES = 0.75
private const val BPM_CONFIDENCE_ENERGY_REF = 0.25
private const val KEY_CONFIDENCE_CV_FLOOR = 0.05
private const val KEY_CONFIDENCE_CV_SPAN = 0.35
private const val KEY_CONFIDENCE_MARGIN_SCALE = 0.15
private const val HARD_MAX_PCM_SAMPLES = 64 * 1024 * 1024 // ~48 min @ 22050 Hz mono

private val KRUMHANSL_MAJOR = doubleArrayOf(6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88)
private val KRUMHANSL_MINOR = doubleArrayOf(6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17)
private val MAJOR_CAMELOT = arrayOf("8B", "3B", "10B", "5B", "12B", "7B", "2B", "9B", "4B", "11B", "6B", "1B")
private val MINOR_CAMELOT = arrayOf("5A", "12A", "7A", "2A", "9A", "4A", "11A", "6A", "1A", "8A", "3A", "10A")

/** In-place iterative radix-2 Cooley-Tukey FFT. */
internal fun fftInPlace(re: DoubleArray, im: DoubleArray, cosTable: DoubleArray, sinTable: DoubleArray) {
    val n = re.size
    var j = 0
    for (i in 1 until n) {
        var bit = n shr 1
        while (j and bit != 0) {
            j = j xor bit
            bit = bit shr 1
        }
        j = j xor bit
        if (i < j) {
            val tmpR = re[i]; re[i] = re[j]; re[j] = tmpR
            val tmpI = im[i]; im[i] = im[j]; im[j] = tmpI
        }
    }
    var len = 2
    while (len <= n) {
        val half = len shr 1
        val step = n / len
        var i = 0
        while (i < n) {
            for (k in 0 until half) {
                val tw = k * step
                val wr = cosTable[tw]
                val wi = sinTable[tw]
                val uRe = re[i + k]
                val uIm = im[i + k]
                val vRe = re[i + k + half] * wr - im[i + k + half] * wi
                val vIm = re[i + k + half] * wi + im[i + k + half] * wr
                re[i + k] = uRe + vRe
                im[i + k] = uIm + vIm
                re[i + k + half] = uRe - vRe
                im[i + k + half] = uIm - vIm
            }
            i += len
        }
        len = len shl 1
    }
}

private data class IntroOutroResult(
    val windowRms: DoubleArray,
    val winSamples: Int,
    val introEndMs: Int?,
    val introPeakMs: Int,
    val outroFadeStartMs: Int,
    val outroStartMs: Int?,
    val audibleEndMs: Int?,
    val activeEndMs: Int,
)

/**
 * Follows the ending from the last moment at full level. A dip that comes back is not a fade: the fade starts after
 * the music rises 6 dB for the last time to at least half its level. A quiet remainder after 3 s of silence is not
 * part of the ending. `from` is where to start looking and `fadeWin` the fade found so far (-1 when there is none).
 * Returns the fade window and the last audible one.
 */
private fun followEnding(smooth: DoubleArray, from: Int, fadeWin: Int, audibleWin: Int, bodyRms: Double): Pair<Int, Int> {
    var fade = fadeWin
    var audible = audibleWin
    var low = Double.POSITIVE_INFINITY
    var peak = Double.POSITIVE_INFINITY
    var silent = 0
    var gapWin = -1
    for (w in max(0, from)..audibleWin) {
        val value = smooth[w]
        if (value >= low * 2.0 && value >= bodyRms * 0.5) {
            fade = w
            peak = value
            low = value
            gapWin = -1
        } else if (value >= peak * 0.72) {
            fade = w
            peak = max(peak, value)
        }
        low = min(low, value)
        silent = if (value < bodyRms * SILENT_RATIO) silent + 1 else 0
        if (silent == 60 && gapWin < 0) gapWin = w - 60
    }
    if (gapWin >= 0) {
        audible = gapWin
        while (audible >= 0 && smooth[audible] < bodyRms * AUDIBLE_RATIO) audible--
    }
    return fade to audible
}

/** Keeps the audible end between the start of the fade and the end of the sound; none when it is implausibly early. */
private fun audibleEnd(rawMs: Int, fadeStartMs: Int, outroEndMs: Int, durationMs: Double): Int? =
    rawMs.coerceIn(min(fadeStartMs, outroEndMs), outroEndMs).takeIf { it >= durationMs * 0.6 }

/** Adds the beat grids of the first and last sections. [lead] and [end] are the sounding limits, in samples of each buffer. */
private fun TrackMixAnalysis.withGrids(
    head: FloatArray, headSize: Int, lead: Int, tail: FloatArray, tailSize: Int, end: Int, tailStartSec: Double, sampleRate: Int,
): TrackMixAnalysis {
    val length = GRID_SECONDS * sampleRate
    fun measure(source: FloatArray, from: Int, to: Int, atStart: Boolean): SectionGrid? {
        val section = source.copyOfRange(from, to)
        // Its own tempo: a song may start and end at different ones.
        val bpm = detectTempoAndOffset(section, 0, section.size, bufferRms(section), sampleRate).bpm
        return fitSectionGrid(section, sampleRate, bpm, atStart)
    }
    fun ms(offsetSec: Double, from: Int, grid: SectionGrid) =
        jsRound((offsetSec + from.toDouble() / sampleRate + grid.downbeatSec) * 1000.0).toInt()
    val introFrom = lead.coerceIn(0, headSize)
    val outroTo = end.coerceIn(0, tailSize)
    val outroFrom = max(0, outroTo - length)
    val intro = measure(head, introFrom, min(headSize, introFrom + length), atStart = true)
    val outro = measure(tail, outroFrom, outroTo, atStart = false)
    return copy(
        introBpm = intro?.bpm,
        introDownbeatMs = intro?.let { ms(0.0, introFrom, it) },
        introGridConfidence = intro?.confidence,
        outroBpm = outro?.bpm,
        outroDownbeatMs = outro?.let { ms(tailStartSec, outroFrom, it) },
        outroGridConfidence = outro?.confidence,
    )
}

private fun analyzeIntroOutro(samples: FloatArray, sampleCount: Int, sampleRate: Int): IntroOutroResult {
    val durationMs = (sampleCount.toDouble() / sampleRate) * 1000.0
    val winSamples = max(1, jsRound(sampleRate * 0.05).toInt())
    val numWindows = ceil(sampleCount.toDouble() / winSamples).toInt()
    val windowRms = DoubleArray(numWindows)

    for (w in 0 until numWindows) {
        val start = w * winSamples
        val end = min(sampleCount, start + winSamples)
        var sumSq = 0.0
        for (i in start until end) {
            val s = samples[i]
            val safe = if (s.isFinite()) s.toDouble() else 0.0
            sumSq += safe * safe
        }
        windowRms[w] = sqrt(sumSq / max(1, end - start))
    }

    val active = ArrayList<Double>(numWindows)
    for (w in 0 until numWindows) {
        if (windowRms[w] > 1e-4) active.add(windowRms[w])
    }
    if (active.isEmpty()) {
        for (w in 0 until numWindows) {
            if (windowRms[w] > 0.0) active.add(windowRms[w])
        }
    }
    active.sort()
    val medianRms = if (active.isNotEmpty()) {
        if (active.size % 2 == 1) active[active.size shr 1]
        else 0.5 * (active[(active.size shr 1) - 1] + active[active.size shr 1])
    } else 0.0

    val threshold = max(1e-3, medianRms * 0.15)
    var firstActive = -1
    for (w in 0 until numWindows) {
        if (windowRms[w] >= threshold) {
            firstActive = w
            break
        }
    }
    var lastActive = -1
    for (w in numWindows - 1 downTo 0) {
        if (windowRms[w] >= threshold) {
            lastActive = w
            break
        }
    }

    var introEndMs: Int? = null
    if (firstActive > 0) {
        val startMs = jsRound(((firstActive.toDouble() * winSamples) / sampleRate) * 1000.0)
        val capped = jsRound(min(startMs, durationMs * 0.25)).toInt()
        if (capped > 0) introEndMs = capped
    }

    var outroStartMs: Int? = null
    if (lastActive >= 0) {
        val endSample = min(sampleCount, (lastActive + 1) * winSamples)
        val endMs = jsRound((endSample.toDouble() / sampleRate) * 1000.0).toInt()
        if (endMs < durationMs - 1000.0 && endMs >= durationMs * 0.65) {
            outroStartMs = endMs
        }
    }

    // Smoothed 1-second moving-average RMS (20 x 50 ms windows) for energy-contour analysis.
    val smoothRms = DoubleArray(numWindows)
    if (numWindows > 0) {
        val prefix = DoubleArray(numWindows + 1)
        for (w in 0 until numWindows) prefix[w + 1] = prefix[w] + windowRms[w]
        for (w in 0 until numWindows) {
            val lo = max(0, w - 9)
            val hi = min(numWindows - 1, w + 10)
            smoothRms[w] = (prefix[hi + 1] - prefix[lo]) / (hi - lo + 1)
        }
    }

    val bodyStartWin = floor(numWindows * 0.15).toInt()
    val bodyEndWin = ceil(numWindows * 0.85).toInt()
    val bodyActive = ArrayList<Double>(max(0, bodyEndWin - bodyStartWin))
    for (w in bodyStartWin until bodyEndWin) {
        val v = smoothRms[w]
        if (v > 1e-4) bodyActive.add(v)
    }
    var bodyRms = medianRms
    if (bodyActive.isNotEmpty()) {
        bodyActive.sort()
        val idx = min(bodyActive.size - 1, floor(bodyActive.size * 0.7).toInt())
        bodyRms = bodyActive[idx]
    }

    val energyThreshold = bodyRms * 0.72
    val totalMs = max(0, jsRound(durationMs).toInt())
    val introFloorMs = introEndMs ?: 0
    val introMaxMs = min(durationMs * 0.3, introFloorMs + 25_000.0)
    val introStartWin = max(0, firstActive)
    val introEndWin = min(numWindows - 1, floor(((introMaxMs / 1000.0) * sampleRate) / winSamples).toInt())

    var introPeakWin = -1
    var bestIntroWin = introStartWin
    var bestIntroRms = -1.0
    var streak = 0
    for (w in introStartWin..introEndWin) {
        val valRms = smoothRms[w]
        if (valRms > bestIntroRms) {
            bestIntroRms = valRms
            bestIntroWin = w
        }
        if (valRms >= energyThreshold) {
            streak++
            if (streak >= 3) {
                introPeakWin = w - 2
                break
            }
        } else {
            streak = 0
        }
    }
    if (introPeakWin < 0) introPeakWin = bestIntroWin
    val rawIntroPeakMs = jsRound(((introPeakWin.toDouble() * winSamples) / sampleRate) * 1000.0).toInt()
    val introPeakMs = rawIntroPeakMs.coerceIn(introFloorMs, max(introFloorMs, totalMs))

    val outroEndMs = outroStartMs ?: totalMs
    val outroMinMs = max(durationMs * 0.6, outroEndMs - 25_000.0)
    val outroScanEndWin = if (lastActive >= 0) {
        min(lastActive, min(numWindows - 1, floor(((outroEndMs / 1000.0) * sampleRate) / winSamples).toInt()))
    } else -1
    val outroScanStartWin = max(0, ceil(((outroMinMs / 1000.0) * sampleRate) / winSamples).toInt())

    var outroFadeWin = -1
    streak = 0
    for (w in outroScanEndWin downTo outroScanStartWin) {
        if (smoothRms[w] >= energyThreshold) {
            streak++
            if (streak >= 3) {
                outroFadeWin = w + 2
                break
            }
        } else {
            streak = 0
        }
    }
    var audibleWin = min(lastActive, numWindows - 1)
    while (audibleWin >= 0 && smoothRms[audibleWin] < bodyRms * AUDIBLE_RATIO) audibleWin--
    followEnding(smoothRms, if (outroFadeWin >= 0) outroFadeWin + 1 else outroScanStartWin, outroFadeWin, audibleWin, bodyRms)
        .let { (fade, audible) -> outroFadeWin = fade; audibleWin = audible }
    val rawOutroFadeMs = if (outroFadeWin >= 0) {
        jsRound((min(sampleCount, (outroFadeWin + 1) * winSamples).toDouble() / sampleRate) * 1000.0).toInt()
    } else if (outroScanEndWin >= outroScanStartWin && smoothRms[outroScanStartWin] < energyThreshold) {
        jsRound(outroMinMs).toInt()
    } else {
        outroEndMs
    }
    val outroFadeStartMs = rawOutroFadeMs.coerceIn(0, outroEndMs)
    val audibleMs = jsRound(min(sampleCount, (audibleWin + 1) * winSamples).toDouble() / sampleRate * 1000.0).toInt()

    return IntroOutroResult(
        windowRms, winSamples, introEndMs, introPeakMs, outroFadeStartMs, outroStartMs,
        audibleEnd(audibleMs, outroFadeStartMs, outroEndMs, durationMs), outroEndMs,
    )
}

private data class CentralSegment(val segStart: Int, val segLen: Int, val segRms: Double)

private fun selectCentralSegment(
    samples: FloatArray,
    sampleCount: Int,
    sampleRate: Int,
    windowRms: DoubleArray,
    winSamples: Int,
): CentralSegment {
    val maxSegSamples = jsRound(sampleRate * 120.0).toInt()
    var segStart = if (sampleCount > maxSegSamples) (sampleCount - maxSegSamples) / 2 else 0
    val segLen = min(sampleCount, maxSegSamples)

    fun computeSegRms(start: Int): Double {
        var sumSq = 0.0
        for (i in start until start + segLen) {
            val s = samples[i]
            val safe = if (s.isFinite()) s.toDouble() else 0.0
            sumSq += safe * safe
        }
        return sqrt(sumSq / max(1, segLen))
    }

    var segRms = computeSegRms(segStart)
    if (segRms < 1e-4 && sampleCount > segLen) {
        var firstWin = -1
        var lastWin = -1
        for (w in windowRms.indices) {
            if (windowRms[w] >= 1e-4) {
                if (firstWin < 0) firstWin = w
                lastWin = w
            }
        }
        if (firstWin >= 0) {
            val midSample = jsRound(((firstWin + lastWin + 1) * 0.5) * winSamples).toInt()
            segStart = (midSample - (segLen shr 1)).coerceIn(0, sampleCount - segLen)
            segRms = computeSegRms(segStart)
        }
    }

    return CentralSegment(segStart, segLen, max(segRms, 1e-12))
}

private data class TempoResult(val bpm: Double, val beatOffsetMs: Int, val bpmConfidence: Double)

private fun detectTempoAndOffset(
    samples: FloatArray,
    segStart: Int,
    segLen: Int,
    segRms: Double,
    sampleRate: Int,
    baseTimeOffsetMs: Double = 0.0,
): TempoResult {
    val pow = max(0, jsRound(log2(max(1.0, sampleRate.toDouble() / MIX_SAMPLE_RATE))).toInt())
    val fftSize = 1024 shl max(0, pow) // 1024 @ 22050 Hz, 2048 @ 44100/48000 Hz
    val hopSize = fftSize shr 2 // 256 @ 22050 Hz
    if (segLen < fftSize + hopSize * 4) return TempoResult(120.0, 0, 0.0)

    val fps = sampleRate.toDouble() / hopSize
    val numFrames = (segLen - fftSize) / hopSize + 1
    if (numFrames < 16) return TempoResult(120.0, 0, 0.0)

    val hann = DoubleArray(fftSize) { i -> 0.5 * (1.0 - cos((2.0 * PI * i) / (fftSize - 1))) }
    val halfFft = fftSize shr 1
    val cosTable = DoubleArray(halfFft)
    val sinTable = DoubleArray(halfFft)
    for (k in 0 until halfFft) {
        val angle = (2.0 * PI * k) / fftSize
        cosTable[k] = cos(angle)
        sinTable[k] = -sin(angle)
    }

    val bandEdgesHz = doubleArrayOf(30.0, 120.0, 280.0, 650.0, 1600.0, 4000.0, 10000.0)
    val nyquistBin = fftSize shr 1
    val bandLo = ArrayList<Int>(6)
    val bandHi = ArrayList<Int>(6)
    for (b in 0 until bandEdgesHz.size - 1) {
        val lo = floor((bandEdgesHz[b] * fftSize) / sampleRate).toInt().coerceIn(1, nyquistBin)
        val hi = ceil((bandEdgesHz[b + 1] * fftSize) / sampleRate).toInt().coerceIn(lo, nyquistBin)
        if (lo <= hi && bandEdgesHz[b] < sampleRate * 0.49) {
            bandLo.add(lo)
            bandHi.add(hi)
        }
    }
    if (bandLo.isEmpty()) {
        bandLo.add(1)
        bandHi.add(nyquistBin)
    }

    val numBands = bandLo.size
    val prevLog = DoubleArray(numBands)
    val rawFlux = DoubleArray(numFrames)
    val re = DoubleArray(fftSize)
    val im = DoubleArray(fftSize)
    val invRms = 1.0 / segRms

    for (frame in 0 until numFrames) {
        val offset = segStart + frame * hopSize
        for (i in 0 until fftSize) {
            val s = samples[offset + i]
            re[i] = (if (s.isFinite()) s.toDouble() else 0.0) * invRms * hann[i]
            im[i] = 0.0
        }
        fftInPlace(re, im, cosTable, sinTable)

        var flux = 0.0
        for (b in 0 until numBands) {
            val lo = bandLo[b]
            val hi = bandHi[b]
            var energy = 0.0
            for (k in lo..hi) {
                val rk = re[k]
                val ik = im[k]
                energy += rk * rk + ik * ik
            }
            val binCount = hi - lo + 1
            val avgPower = energy / (binCount.toDouble() * fftSize)
            val logVal = ln1p(1000.0 * sqrt(avgPower))
            if (frame > 0) {
                val diff = logVal - prevLog[b]
                if (diff > 0.0) flux += diff
            }
            prevLog[b] = logVal
        }
        rawFlux[frame] = flux
    }

    // Subtract local moving average (~0.5 s window) to isolate rhythmic onsets above steady floor.
    val halfWin = max(2, jsRound(0.25 * fps).toInt())
    val prefix = DoubleArray(numFrames + 1)
    for (t in 0 until numFrames) prefix[t + 1] = prefix[t] + rawFlux[t]
    val onset = DoubleArray(numFrames)
    var acf0Sum = 0.0
    for (t in 0 until numFrames) {
        val lo = max(0, t - halfWin)
        val hi = min(numFrames - 1, t + halfWin)
        val mean = (prefix[hi + 1] - prefix[lo]) / (hi - lo + 1)
        val value = rawFlux[t] - mean
        val pos = if (value > 0.0) value else 0.0
        onset[t] = pos
        acf0Sum += pos * pos
    }
    val acf0 = acf0Sum / numFrames

    val lagMin = max(2, floor((60.0 * fps) / MAX_BPM).toInt())
    val lagMax = min((numFrames / 2) - 1, ceil((60.0 * fps) / MIN_BPM).toInt())
    if (lagMax <= lagMin + 2) return TempoResult(120.0, 0, 0.0)

    val acf = DoubleArray(lagMax + 2)
    var maxAcf = 0.0
    var sumAcf = 0.0
    var countAcf = 0
    for (l in max(1, lagMin - 1)..(lagMax + 1)) {
        val count = numFrames - l
        if (count <= 0) continue
        var sum = 0.0
        for (t in l until numFrames) sum += onset[t] * onset[t - l]
        val value = sum / count
        acf[l] = value
        if (l in lagMin..lagMax) {
            if (value > maxAcf) maxAcf = value
            sumAcf += value
            countAcf++
        }
    }
    if (!maxAcf.isFinite() || maxAcf <= 1e-12) return TempoResult(120.0, 0, 0.0)
    val meanAcf = if (countAcf > 0) sumAcf / countAcf else 0.0

    var bestLag = lagMin
    var bestScore = -1.0
    for (l in lagMin..lagMax) {
        val candidateBpm = (60.0 * fps) / l
        val logDist = log2(candidateBpm / TEMPO_PRIOR_CENTER_BPM) / TEMPO_PRIOR_SIGMA_OCTAVES
        val prior = exp(-0.5 * logDist * logDist)
        val score = acf[l] * prior
        if (score > bestScore) {
            bestScore = score
            bestLag = l
        }
    }

    // Nudge to nearest raw ACF local maximum within +-1 before parabolic interpolation.
    var peakLag = bestLag
    if (peakLag > lagMin && acf[peakLag - 1] > acf[peakLag] && acf[peakLag - 1] >= acf[peakLag + 1]) {
        peakLag -= 1
    } else if (peakLag < lagMax && acf[peakLag + 1] > acf[peakLag] && acf[peakLag + 1] >= acf[peakLag - 1]) {
        peakLag += 1
    }

    val peakAcf = acf[peakLag]
    val periodicity = ((peakAcf - meanAcf) / (acf0 + 1e-12)).coerceIn(0.0, 1.0)
    val energyFactor = (acf0 / BPM_CONFIDENCE_ENERGY_REF).coerceIn(0.0, 1.0)
    val rawBpmConfidence = (periodicity * energyFactor).coerceIn(0.0, 1.0)
    val bpmConfidence = jsRound(rawBpmConfidence * 1000.0) / 1000.0

    var refinedLag = peakLag.toDouble()
    if (peakLag > 1 && peakLag <= lagMax) {
        val y0 = acf[peakLag - 1]
        val y1 = acf[peakLag]
        val y2 = acf[peakLag + 1]
        val denom = y0 - 2.0 * y1 + y2
        if (denom < -1e-12) {
            refinedLag += ((0.5 * (y0 - y2)) / denom).coerceIn(-0.5, 0.5)
        }
    }

    // Refine sub-frame tempo resolution via 4-beat autocorrelation when the peak is strong and unambiguous.
    val target4 = jsRound(refinedLag * 4.0).toInt()
    if (target4 >= 8 && target4 + 5 < numFrames && numFrames > target4 * 2) {
        val lo4 = max(2, target4 - 4)
        val hi4 = min(numFrames - 2, target4 + 4)
        val acf4 = DoubleArray(hi4 - lo4 + 3)
        var bestIdx4 = -1
        var bestVal4 = -1.0
        for (l4 in (lo4 - 1)..(hi4 + 1)) {
            val count = numFrames - l4
            var sum = 0.0
            for (t in l4 until numFrames) sum += onset[t] * onset[t - l4]
            val value = if (count > 0) sum / count else 0.0
            acf4[l4 - (lo4 - 1)] = value
            if (l4 in lo4..hi4 && value > bestVal4) {
                bestVal4 = value
                bestIdx4 = l4
            }
        }
        if (bestIdx4 > 0 && bestVal4 >= acf[peakLag] * 0.35) {
            val i = bestIdx4 - (lo4 - 1)
            val y0 = acf4[i - 1]
            val y1 = acf4[i]
            val y2 = acf4[i + 1]
            val denom = y0 - 2.0 * y1 + y2
            var refined4 = bestIdx4.toDouble()
            if (denom < -1e-12) refined4 += ((0.5 * (y0 - y2)) / denom).coerceIn(-0.5, 0.5)
            val candLag = refined4 / 4.0
            if (abs(candLag - refinedLag) <= 1.0) refinedLag = candLag
        }
    }

    val rawBpm = ((60.0 * fps) / refinedLag).coerceIn(MIN_BPM, MAX_BPM)
    val bpm = jsRound(rawBpm * 10.0) / 10.0
    val beatPeriodMs = 60_000.0 / bpm

    // Beat-comb phase alignment across up to 24 s of the onset envelope.
    val exactPeriodFrames = (60.0 * fps) / rawBpm
    val numBins = max(16, jsRound(exactPeriodFrames * 4.0).toInt())
    val phaseHist = DoubleArray(numBins)
    val limitFrames = min(numFrames, jsRound(24.0 * fps).toInt())
    for (t in 0 until limitFrames) {
        val value = onset[t]
        if (value <= 0.0) continue
        val phase = ((t % exactPeriodFrames) / exactPeriodFrames) * numBins
        val b0 = floor(phase).toInt() % numBins
        val b1 = (b0 + 1) % numBins
        val frac = phase - floor(phase)
        phaseHist[b0] += value * (1.0 - frac)
        phaseHist[b1] += value * frac
    }

    val smoothRadius = max(1, jsRound(numBins * 0.03).toInt())
    val smoothed = DoubleArray(numBins)
    var bestBin = 0
    var bestBinVal = -1.0
    for (b in 0 until numBins) {
        var acc = 0.0
        for (d in -smoothRadius..smoothRadius) {
            val idx = (b + d + numBins) % numBins
            val weight = 1.0 - abs(d).toDouble() / (smoothRadius + 1)
            acc += phaseHist[idx] * weight
        }
        smoothed[b] = acc
        if (acc > bestBinVal) {
            bestBinVal = acc
            bestBin = b
        }
    }

    var refinedBin = bestBin.toDouble()
    if (bestBinVal > 0.0) {
        val y0 = smoothed[(bestBin - 1 + numBins) % numBins]
        val y1 = smoothed[bestBin]
        val y2 = smoothed[(bestBin + 1) % numBins]
        val denom = y0 - 2.0 * y1 + y2
        if (denom < -1e-12) {
            refinedBin += ((0.5 * (y0 - y2)) / denom).coerceIn(-0.5, 0.5)
        }
    }

    val localPhaseFrames = (((refinedBin % numBins) + numBins) % numBins) * (exactPeriodFrames / numBins)
    val localOffsetMs = ((localPhaseFrames * hopSize + fftSize * 0.4) / sampleRate) * 1000.0
    val segStartMs = baseTimeOffsetMs + (segStart.toDouble() / sampleRate) * 1000.0
    var beatOffsetMs = jsRound((((segStartMs + localOffsetMs) % beatPeriodMs) + beatPeriodMs) % beatPeriodMs).toInt()
    if (beatOffsetMs >= beatPeriodMs) beatOffsetMs = 0

    val validBpm = bpm.isFinite()
    return TempoResult(
        bpm = if (validBpm) bpm else 120.0,
        beatOffsetMs = beatOffsetMs,
        bpmConfidence = if (validBpm && bpmConfidence.isFinite()) bpmConfidence else 0.0,
    )
}

private fun pearsonCorrelation(chroma: DoubleArray, tonic: Int, profile: DoubleArray): Double {
    var meanX = 0.0
    var meanY = 0.0
    for (i in 0 until 12) {
        meanX += chroma[(tonic + i) % 12]
        meanY += profile[i]
    }
    meanX /= 12.0
    meanY /= 12.0

    var num = 0.0
    var denX = 0.0
    var denY = 0.0
    for (i in 0 until 12) {
        val dx = chroma[(tonic + i) % 12] - meanX
        val dy = profile[i] - meanY
        num += dx * dy
        denX += dx * dx
        denY += dy * dy
    }
    val den = sqrt(denX * denY)
    return if (den > 1e-12) num / den else 0.0
}

private data class KeyResult(val camelot: String, val keyConfidence: Double)

private fun detectCamelotKey(samples: FloatArray, segStart: Int, segLen: Int, sampleRate: Int): KeyResult {
    val chromaWin = min(segLen, max(1024, jsRound(sampleRate * 0.25).toInt()))
    val maxFrames = 140
    val maxStartOffset = max(0, segLen - chromaWin)
    val frameCount = if (maxStartOffset == 0) 1 else min(maxFrames, maxStartOffset / max(1, chromaWin shr 1) + 1)

    val hann = DoubleArray(chromaWin) { i -> 0.5 * (1.0 - cos((2.0 * PI * i) / (chromaWin - 1))) }

    val noteCoeffs = ArrayList<Double>(48)
    val notePitchClasses = ArrayList<Int>(48)
    for (midi in 36..83) {
        val freq = 440.0 * 2.0.pow((midi - 69) / 12.0)
        if (freq >= sampleRate * 0.45) continue
        val omega = (2.0 * PI * freq) / sampleRate
        noteCoeffs.add(2.0 * cos(omega))
        notePitchClasses.add(midi % 12)
    }

    val frameBuf = DoubleArray(chromaWin)
    val frameChroma = DoubleArray(12)
    val totalChroma = DoubleArray(12)

    for (f in 0 until frameCount) {
        val relOffset = if (frameCount <= 1) 0 else jsRound((f.toDouble() * maxStartOffset) / (frameCount - 1)).toInt()
        val absOffset = segStart + relOffset

        var sumSq = 0.0
        for (i in 0 until chromaWin) {
            val s = samples[absOffset + i]
            val safe = if (s.isFinite()) s.toDouble() else 0.0
            sumSq += safe * safe
            frameBuf[i] = safe * hann[i]
        }
        if (sqrt(sumSq / chromaWin) < 1e-4) continue

        frameChroma.fill(0.0)
        for (n in 0 until noteCoeffs.size) {
            val coeff = noteCoeffs[n]
            val pitchClass = notePitchClasses[n]
            var s1 = 0.0
            var s2 = 0.0
            for (i in 0 until chromaWin) {
                val s0 = frameBuf[i] + coeff * s1 - s2
                s2 = s1
                s1 = s0
            }
            val power = s1 * s1 + s2 * s2 - coeff * s1 * s2
            frameChroma[pitchClass] += sqrt(if (power > 0.0) power else 0.0)
        }

        var normSq = 0.0
        for (c in 0 until 12) normSq += frameChroma[c] * frameChroma[c]
        val norm = sqrt(normSq)
        if (norm > 1e-12) {
            for (c in 0 until 12) totalChroma[c] += frameChroma[c] / norm
        }
    }

    var totalNormSq = 0.0
    for (c in 0 until 12) totalNormSq += totalChroma[c] * totalChroma[c]
    if (totalNormSq <= 1e-12) return KeyResult("8B", 0.0)

    var meanChroma = 0.0
    for (c in 0 until 12) meanChroma += totalChroma[c]
    meanChroma /= 12.0
    var varChroma = 0.0
    for (c in 0 until 12) {
        val d = totalChroma[c] - meanChroma
        varChroma += d * d
    }
    val chromaCv = sqrt(varChroma / 12.0) / (meanChroma + 1e-12)

    var bestTonic = 0
    var bestMajor = true
    var bestCorr = Double.NEGATIVE_INFINITY
    var secondCorr = Double.NEGATIVE_INFINITY
    for (tonic in 0 until 12) {
        val majorCorr = pearsonCorrelation(totalChroma, tonic, KRUMHANSL_MAJOR)
        if (majorCorr > bestCorr) {
            secondCorr = bestCorr
            bestCorr = majorCorr
            bestTonic = tonic
            bestMajor = true
        } else if (majorCorr > secondCorr) {
            secondCorr = majorCorr
        }
        val minorCorr = pearsonCorrelation(totalChroma, tonic, KRUMHANSL_MINOR)
        if (minorCorr > bestCorr) {
            secondCorr = bestCorr
            bestCorr = minorCorr
            bestTonic = tonic
            bestMajor = false
        } else if (minorCorr > secondCorr) {
            secondCorr = minorCorr
        }
    }

    val tonalContrast = ((chromaCv - KEY_CONFIDENCE_CV_FLOOR) / KEY_CONFIDENCE_CV_SPAN).coerceIn(0.0, 1.0)
    val margin = if (bestCorr.isFinite() && secondCorr.isFinite()) {
        ((bestCorr - secondCorr) / KEY_CONFIDENCE_MARGIN_SCALE).coerceIn(0.0, 1.0)
    } else 0.0
    val rawKeyConfidence = if (bestCorr.isFinite()) {
        (max(0.0, bestCorr) * tonalContrast * (0.4 + 0.6 * margin)).coerceIn(0.0, 1.0)
    } else 0.0
    val keyConfidence = jsRound(rawKeyConfidence * 1000.0) / 1000.0

    return KeyResult(
        camelot = if (bestMajor) MAJOR_CAMELOT[bestTonic] else MINOR_CAMELOT[bestTonic],
        keyConfidence = if (keyConfidence.isFinite()) keyConfidence else 0.0,
    )
}

/**
 * Pure DSP analyzer computing tempo (BPM), beat grid offset, Camelot harmonic key, and intro/outro
 * energy boundaries from mono PCM float samples. Returns `null` for empty, < 2 s, or near-silent audio.
 * Matches server/utils/mix-scan.ts identically.
 */
fun analyzePcmForMix(
    mono22k: FloatArray,
    sampleRate: Int = MIX_SAMPLE_RATE,
    now: Long = System.currentTimeMillis(),
    sampleCount: Int = mono22k.size,
): TrackMixAnalysis? {
    if (sampleRate <= 0 || sampleCount <= 0 || sampleCount > mono22k.size) return null
    if (sampleCount < sampleRate * 2) return null

    var sumSq = 0.0
    for (i in 0 until sampleCount) {
        val s = mono22k[i]
        val safe = if (s.isFinite()) s.toDouble() else 0.0
        sumSq += safe * safe
    }
    val rms = sqrt(sumSq / sampleCount)
    if (!rms.isFinite() || rms < 1e-4) return null

    val io = analyzeIntroOutro(mono22k, sampleCount, sampleRate)
    val seg = selectCentralSegment(mono22k, sampleCount, sampleRate, io.windowRms, io.winSamples)
    val tempo = detectTempoAndOffset(mono22k, seg.segStart, seg.segLen, seg.segRms, sampleRate)
    val key = detectCamelotKey(mono22k, seg.segStart, seg.segLen, sampleRate)

    return TrackMixAnalysis(
        bpm = tempo.bpm,
        beatOffsetMs = tempo.beatOffsetMs,
        camelot = key.camelot,
        introEndMs = io.introEndMs,
        outroStartMs = io.outroStartMs,
        introPeakMs = io.introPeakMs,
        outroFadeStartMs = io.outroFadeStartMs,
        analyzedAt = now,
        bpmConfidence = tempo.bpmConfidence,
        keyConfidence = key.keyConfidence,
        audibleEndMs = io.audibleEndMs,
    ).withGrids(
        head = mono22k, headSize = sampleCount, lead = jsRound((io.introEndMs ?: 0) * sampleRate / 1000.0).toInt(),
        tail = mono22k, tailSize = sampleCount, end = jsRound(io.activeEndMs * (sampleRate / 1000.0)).toInt(),
        tailStartSec = 0.0, sampleRate = sampleRate,
    )
}

private fun bufferRms(samples: FloatArray, start: Int = 0, end: Int = samples.size): Double {
    var sumSq = 0.0
    for (i in start until end) {
        val s = samples[i]
        if (s.isFinite()) sumSq += s.toDouble() * s
    }
    return sqrt(sumSq / max(1, end - start))
}

private fun windowRms(samples: FloatArray, winSamples: Int) =
    DoubleArray(ceil(samples.size.toDouble() / winSamples).toInt()) { w ->
        bufferRms(samples, w * winSamples, min(samples.size, (w + 1) * winSamples))
    }

/** 1-second moving average (20 x 50 ms windows). */
private fun smoothedRms(windows: DoubleArray): DoubleArray {
    val prefix = DoubleArray(windows.size + 1)
    for (w in windows.indices) prefix[w + 1] = prefix[w] + windows[w]
    return DoubleArray(windows.size) { w ->
        val lo = max(0, w - 9)
        val hi = min(windows.size - 1, w + 10)
        (prefix[hi + 1] - prefix[lo]) / (hi - lo + 1)
    }
}

/**
 * Analyzes the first ~45 s and the last ~45 s (from [tailStartSec]) of a stream without its middle.
 * Port of `MixScan.analyzeHeadAndTailForMix` (iOS); server/utils/mix-scan.ts has the same function.
 */
fun analyzeHeadAndTailForMix(
    head: FloatArray,
    tail: FloatArray,
    tailStartSec: Double,
    totalDurationSec: Double,
    sampleRate: Int = MIX_SAMPLE_RATE,
    now: Long = System.currentTimeMillis(),
): TrackMixAnalysis? {
    if (sampleRate <= 0) return null
    val headDurSec = head.size.toDouble() / sampleRate
    if (tail.isEmpty() || tailStartSec <= 0.0) {
        return MixScanner.finalizeMixAnalysis(analyzePcmForMix(head, sampleRate, now), totalDurationSec > headDurSec + 1.0)
    }
    if (tailStartSec <= headDurSec) {
        // Overlapping slices: stitch them without the duplicate and run the full analysis.
        val skip = jsRound((headDurSec - tailStartSec) * sampleRate).toInt().coerceIn(0, tail.size)
        return analyzePcmForMix(head + tail.copyOfRange(skip, tail.size), sampleRate, now)
    }
    if (head.size + tail.size < sampleRate * 2) return null
    val headRms = bufferRms(head)
    val tailRms = bufferRms(tail)
    val combinedRms = sqrt((headRms * headRms * head.size + tailRms * tailRms * tail.size) / (head.size + tail.size))
    if (!combinedRms.isFinite() || combinedRms < 1e-4) return null

    val durationMs = max(totalDurationSec, tailStartSec + tail.size.toDouble() / sampleRate) * 1000.0
    val totalMs = max(0, jsRound(durationMs).toInt())
    val winSamples = max(1, jsRound(sampleRate * 0.05).toInt())
    val headWindows = windowRms(head, winSamples)
    val tailWindows = windowRms(tail, winSamples)
    val headSmooth = smoothedRms(headWindows)
    val tailSmooth = smoothedRms(tailWindows)

    val all = headWindows + tailWindows
    val active = (all.filter { it > 1e-4 }.ifEmpty { all.filter { it > 0.0 } }).sorted()
    val medianRms = when {
        active.isEmpty() -> 0.0
        active.size % 2 == 1 -> active[active.size shr 1]
        else -> 0.5 * (active[(active.size shr 1) - 1] + active[active.size shr 1])
    }
    val body = (headSmooth.drop(floor(headSmooth.size * 0.2).toInt()) + tailSmooth.take(ceil(tailSmooth.size * 0.8).toInt()))
        .filter { it > 1e-4 }.sorted()
    val bodyRms = if (body.isEmpty()) medianRms else body[min(body.size - 1, floor(body.size * 0.7).toInt())]
    val threshold = max(1e-3, medianRms * 0.15)
    val energyThreshold = bodyRms * 0.72
    fun windowMs(window: Int) = window.toDouble() * winSamples / sampleRate * 1000.0

    // Intro boundaries from the head.
    val firstActive = headWindows.indexOfFirst { it >= threshold }
    val introEndMs = if (firstActive > 0) {
        jsRound(min(jsRound(windowMs(firstActive)), durationMs * 0.25)).toInt().takeIf { it > 0 }
    } else null
    val introFloorMs = introEndMs ?: 0
    val introMaxMs = min(durationMs * 0.3, introFloorMs + 25_000.0)
    val introStartWin = max(0, firstActive)
    val introEndWin = min(headSmooth.size - 1, floor(introMaxMs / 1000.0 * sampleRate / winSamples).toInt())
    var introPeakWin = -1
    var bestIntroWin = introStartWin
    var bestIntroRms = -1.0
    var streak = 0
    for (w in introStartWin..introEndWin) {
        if (headSmooth[w] > bestIntroRms) {
            bestIntroRms = headSmooth[w]
            bestIntroWin = w
        }
        if (headSmooth[w] >= energyThreshold) {
            if (++streak >= 3) {
                introPeakWin = w - 2
                break
            }
        } else {
            streak = 0
        }
    }
    if (introPeakWin < 0) introPeakWin = bestIntroWin
    val introPeakMs = jsRound(windowMs(introPeakWin)).toInt().coerceIn(introFloorMs, max(introFloorMs, totalMs))

    // Outro boundaries from the tail, shifted to track time.
    val tailStartMs = tailStartSec * 1000.0
    fun tailEndMs(window: Int) =
        jsRound(tailStartMs + min(tail.size, (window + 1) * winSamples).toDouble() / sampleRate * 1000.0).toInt()
    val lastActive = tailWindows.indexOfLast { it >= threshold }
    val outroStartMs = if (lastActive >= 0) {
        tailEndMs(lastActive).takeIf { it < durationMs - 1000.0 && it >= durationMs * 0.65 }
    } else null
    val outroEndMs = outroStartMs ?: totalMs
    val outroMinMs = max(durationMs * 0.6, outroEndMs - 25_000.0)
    fun tailWindow(ms: Double) = max(0.0, (ms - tailStartMs) / 1000.0) * sampleRate / winSamples
    val outroScanEndWin = if (lastActive >= 0) {
        minOf(lastActive, tailSmooth.size - 1, floor(tailWindow(outroEndMs.toDouble())).toInt())
    } else -1
    val outroScanStartWin = max(0, ceil(tailWindow(outroMinMs)).toInt())
    var outroFadeWin = -1
    streak = 0
    for (w in outroScanEndWin downTo outroScanStartWin) {
        if (tailSmooth[w] >= energyThreshold) {
            if (++streak >= 3) {
                outroFadeWin = w + 2
                break
            }
        } else {
            streak = 0
        }
    }
    var audibleWin = lastActive
    while (audibleWin >= 0 && tailSmooth[audibleWin] < bodyRms * AUDIBLE_RATIO) audibleWin--
    followEnding(tailSmooth, if (outroFadeWin >= 0) outroFadeWin + 1 else outroScanStartWin, outroFadeWin, audibleWin, bodyRms)
        .let { (fade, audible) -> outroFadeWin = fade; audibleWin = audible }
    val rawOutroFadeMs = when {
        outroFadeWin >= 0 -> tailEndMs(outroFadeWin)
        outroScanEndWin >= outroScanStartWin && tailSmooth[outroScanStartWin] < energyThreshold ->
            jsRound(max(tailStartMs, outroMinMs)).toInt()
        else -> outroEndMs
    }

    val outroFadeStartMs = rawOutroFadeMs.coerceIn(0, outroEndMs)

    // Tempo, beat offset and key from the head unless it is silent.
    val useHead = head.size >= sampleRate * 2 && headRms >= 1e-4
    val samples = if (useHead) head else tail
    val seg = selectCentralSegment(samples, samples.size, sampleRate, if (useHead) headWindows else tailWindows, winSamples)
    val tempo = detectTempoAndOffset(samples, seg.segStart, seg.segLen, seg.segRms, sampleRate, if (useHead) 0.0 else tailStartMs)
    val key = detectCamelotKey(samples, seg.segStart, seg.segLen, sampleRate)
    return TrackMixAnalysis(
        bpm = tempo.bpm,
        beatOffsetMs = tempo.beatOffsetMs,
        camelot = key.camelot,
        introEndMs = introEndMs,
        outroStartMs = outroStartMs,
        introPeakMs = introPeakMs,
        outroFadeStartMs = outroFadeStartMs,
        analyzedAt = now,
        bpmConfidence = tempo.bpmConfidence,
        keyConfidence = key.keyConfidence,
        audibleEndMs = audibleEnd(tailEndMs(audibleWin), outroFadeStartMs, outroEndMs, durationMs),
    ).withGrids(
        head = head, headSize = head.size, lead = jsRound(introFloorMs * (sampleRate / 1000.0)).toInt(),
        tail = tail, tailSize = tail.size, end = jsRound((outroEndMs - tailStartMs) * (sampleRate / 1000.0)).toInt(),
        tailStartSec = tailStartSec, sampleRate = sampleRate,
    )
}

/** Outcome of scanning a local file for AutoMix/Smart Shuffle. */
sealed interface MixScanResult {
    data class Measured(val analysis: TrackMixAnalysis) : MixScanResult
    /** Decoded cleanly, or missing/invalid stream (< 2 s or silent). Stored as mixScanned = 2. */
    data object Unsupported : MixScanResult
    /** Transient decoder or I/O failure. Leaves mixScanned = 0 so a later run retries. */
    data object Failed : MixScanResult
    /** Stopped because playback started or the worker stopped; leaves mixScanned = 0. */
    data object Aborted : MixScanResult
}

/** Decodes a local audio file via MediaExtractor + MediaCodec, downmixes + decimates to 22050 Hz mono, and runs [analyzePcmForMix]. */
object MixScanner {
    /** Strips outro boundaries when PCM decoding hit the memory cap, since the true tail was not analyzed. */
    internal fun finalizeMixAnalysis(analysis: TrackMixAnalysis?, capped: Boolean): TrackMixAnalysis? {
        if (analysis == null) return null
        return if (capped) analysis.copy(
            outroStartMs = null, outroFadeStartMs = null, audibleEndMs = null,
            outroBpm = null, outroDownbeatMs = null, outroGridConfidence = null,
        ) else analysis
    }

    private class Stop(val result: MixScanResult) : Exception()
    private class Pcm(val samples: FloatArray, val count: Int, val capped: Boolean) {
        fun trimmed(): FloatArray = if (count == samples.size) samples else samples.copyOf(count)
    }

    fun analyze(path: String, shouldAbort: () -> Boolean): MixScanResult = scan(shouldAbort) { extractor ->
        extractor.setDataSource(path)
        val format = selectAudio(extractor)
        val heapSamples = (Runtime.getRuntime().maxMemory() / 48L)
            .coerceAtMost(HARD_MAX_PCM_SAMPLES.toLong())
            .toInt()
        val pcm = decode(extractor, format, min(HARD_MAX_PCM_SAMPLES, max(MIX_SAMPLE_RATE * 5 * 60, heapSamples)), shouldAbort)
        finalizeMixAnalysis(analyzePcmForMix(pcm.samples, MIX_SAMPLE_RATE, System.currentTimeMillis(), pcm.count), pcm.capped)
    }

    /** Decodes only the first and the last ~45 s of a stream, in memory. */
    fun analyzeStream(source: MediaDataSource, shouldAbort: () -> Boolean): MixScanResult = scan(shouldAbort) { extractor ->
        extractor.setDataSource(source)
        val format = selectAudio(extractor)
        val durationSec = if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION) / 1e6 else 0.0
        if (durationSec <= STREAM_WINDOW_SECONDS * 2) {
            val pcm = decode(extractor, format, MIX_SAMPLE_RATE * (STREAM_WINDOW_SECONDS * 2 + 5), shouldAbort)
            finalizeMixAnalysis(analyzePcmForMix(pcm.samples, MIX_SAMPLE_RATE, System.currentTimeMillis(), pcm.count), pcm.capped)
        } else {
            val head = decode(extractor, format, MIX_SAMPLE_RATE * STREAM_WINDOW_SECONDS, shouldAbort).trimmed()
            extractor.seekTo(((durationSec - STREAM_WINDOW_SECONDS) * 1e6).toLong(), MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            val tailStartSec = extractor.sampleTime / 1e6
            // A seek that did not move cannot provide the end of the song.
            if (tailStartSec < durationSec / 2) {
                finalizeMixAnalysis(analyzePcmForMix(head, MIX_SAMPLE_RATE), capped = true)
            } else {
                val tail = decode(extractor, format, MIX_SAMPLE_RATE * (STREAM_WINDOW_SECONDS + 15), shouldAbort)
                if (tail.capped) finalizeMixAnalysis(analyzePcmForMix(head, MIX_SAMPLE_RATE), capped = true)
                else analyzeHeadAndTailForMix(head, tail.trimmed(), tailStartSec, durationSec)
            }
        }
    }

    private fun scan(shouldAbort: () -> Boolean, analyze: (MediaExtractor) -> TrackMixAnalysis?): MixScanResult {
        val extractor = MediaExtractor()
        return try {
            analyze(extractor)?.let { MixScanResult.Measured(it) } ?: MixScanResult.Unsupported
        } catch (stop: Stop) {
            stop.result
        } catch (_: OutOfMemoryError) {
            MixScanResult.Unsupported
        } catch (_: Exception) {
            if (shouldAbort()) MixScanResult.Aborted else MixScanResult.Failed
        } finally {
            runCatching { extractor.release() }
        }
    }

    private fun selectAudio(extractor: MediaExtractor): MediaFormat {
        val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: throw Stop(MixScanResult.Unsupported)
        extractor.selectTrack(track)
        return extractor.getTrackFormat(track)
    }

    /** Decodes from the extractor's position to 22050 Hz mono until its end or [maxSamples]. */
    private fun decode(extractor: MediaExtractor, format: MediaFormat, maxSamples: Int, shouldAbort: () -> Boolean): Pcm {
        var codec: MediaCodec? = null
        try {
            val mime = format.getString(MediaFormat.KEY_MIME) ?: throw Stop(MixScanResult.Unsupported)
            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(format, null, null, 0)
            codec.start()

            val info = MediaCodec.BufferInfo()
            var encoding = AudioFormat.ENCODING_PCM_16BIT
            var channels = 0
            var sourceRate = 0
            var inputDone = false
            var outputDone = false
            var iterations = 0

            var pcm = FloatArray(min(maxSamples, MIX_SAMPLE_RATE * 30))
            var pcmLen = 0
            var capped = false

            // Boxcar decimation accumulator for sourceRate > MIX_SAMPLE_RATE, or linear phase for <= MIX_SAMPLE_RATE.
            var decAcc = 0.0
            var decWeight = 0.0
            var upPrev = 0.0
            var upHasPrev = false
            var upPhase = 0.0

            fun appendSample(sample: Float) {
                if (pcmLen >= maxSamples) {
                    capped = true
                    return
                }
                if (pcmLen == pcm.size) {
                    val nextCap = min(maxSamples, max(pcm.size + MIX_SAMPLE_RATE * 30, pcm.size * 2))
                    if (nextCap <= pcmLen) {
                        capped = true
                        return
                    }
                    pcm = pcm.copyOf(nextCap)
                }
                pcm[pcmLen++] = sample
            }

            fun pushMono(mono: Double) {
                if (capped) return
                when {
                    sourceRate == MIX_SAMPLE_RATE -> appendSample(mono.toFloat())
                    sourceRate > MIX_SAMPLE_RATE -> {
                        val targetStep = sourceRate.toDouble() / MIX_SAMPLE_RATE
                        var rem = 1.0
                        while (decWeight + rem >= targetStep) {
                            val take = targetStep - decWeight
                            decAcc += mono * take
                            appendSample((decAcc / targetStep).toFloat())
                            if (capped) return
                            decAcc = 0.0
                            decWeight = 0.0
                            rem -= take
                        }
                        decAcc += mono * rem
                        decWeight += rem
                    }
                    else -> {
                        val step = sourceRate.toDouble() / MIX_SAMPLE_RATE
                        if (!upHasPrev) {
                            upPrev = mono
                            upHasPrev = true
                            appendSample(mono.toFloat())
                            upPhase = step
                            return
                        }
                        while (upPhase < 1.0) {
                            appendSample((upPrev + (mono - upPrev) * upPhase).toFloat())
                            if (capped) return
                            upPhase += step
                        }
                        upPhase -= 1.0
                        upPrev = mono
                    }
                }
            }

            while (!outputDone && !capped) {
                if (++iterations % 64 == 0 && shouldAbort()) throw Stop(MixScanResult.Aborted)
                if (!inputDone) {
                    val index = codec.dequeueInputBuffer(10_000)
                    if (index >= 0) {
                        val buffer = codec.getInputBuffer(index)!!
                        val size = extractor.readSampleData(buffer, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val out = codec.dequeueOutputBuffer(info, 10_000)
                when {
                    out == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFormat = codec.outputFormat
                        channels = outFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        sourceRate = outFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        encoding = if (outFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                            outFormat.getInteger(MediaFormat.KEY_PCM_ENCODING)
                        } else {
                            AudioFormat.ENCODING_PCM_16BIT
                        }
                        if (channels <= 0 || sourceRate <= 0 ||
                            (encoding != AudioFormat.ENCODING_PCM_16BIT && encoding != AudioFormat.ENCODING_PCM_FLOAT)
                        ) {
                            throw Stop(MixScanResult.Unsupported)
                        }
                    }
                    out >= 0 -> {
                        val buffer = codec.getOutputBuffer(out)
                        if (buffer != null && info.size > 0) {
                            if (channels == 0 || sourceRate == 0) {
                                val outFormat = codec.outputFormat
                                channels = outFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                                sourceRate = outFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                                encoding = if (outFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                                    outFormat.getInteger(MediaFormat.KEY_PCM_ENCODING)
                                } else {
                                    AudioFormat.ENCODING_PCM_16BIT
                                }
                                if (channels <= 0 || sourceRate <= 0) throw Stop(MixScanResult.Unsupported)
                            }
                            buffer.order(ByteOrder.nativeOrder())
                            buffer.position(info.offset)
                            buffer.limit(info.offset + info.size)
                            val sampleBytes = if (encoding == AudioFormat.ENCODING_PCM_FLOAT) 4 else 2
                            val frames = info.size / (sampleBytes * channels)
                            val invChannels = 1.0 / channels
                            if (encoding == AudioFormat.ENCODING_PCM_FLOAT) {
                                val floats = buffer.asFloatBuffer()
                                var idx = 0
                                for (f in 0 until frames) {
                                    var sum = 0.0
                                    for (c in 0 until channels) sum += floats.get(idx++).toDouble()
                                    pushMono(sum * invChannels)
                                    if (capped) break
                                }
                            } else {
                                val shorts = buffer.asShortBuffer()
                                var idx = 0
                                for (f in 0 until frames) {
                                    var sum = 0.0
                                    for (c in 0 until channels) sum += shorts.get(idx++) / 32768.0
                                    pushMono(sum * invChannels)
                                    if (capped) break
                                }
                            }
                        }
                        codec.releaseOutputBuffer(out, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                    }
                }
            }
            if (shouldAbort()) throw Stop(MixScanResult.Aborted)
            return Pcm(pcm, pcmLen, capped)
        } finally {
            runCatching { codec?.stop() }
            runCatching { codec?.release() }
        }
    }
}

/**
 * Analyzes local songs for AutoMix (BPM, beat offset, Camelot key, intro/outro energy cues)
 * at background priority whenever nothing is playing.
 */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class MixScanWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val app = applicationContext as OpenfyApplication
        val dao = app.database.library()
        var waited = 0L
        val attempts = HashMap<String, Int>()
        var transientFailure = false
        while (currentCoroutineContext().isActive) {
            val target = dao.unscannedMix().firstOrNull { (attempts[it.id] ?: 0) < MAX_ATTEMPTS }
                ?: return if (transientFailure && runAttemptCount < 5) Result.retry() else Result.success()
            if (!File(target.path).exists()) {
                dao.setMixAnalysis(target.id, null, null, null, null, null, null, null, null, null, null, 2)
                continue
            }
            if (app.nowPlaying.value.playing) {
                if (waited >= MAX_WAIT_MS) return Result.retry()
                delay(POLL_MS)
                waited += POLL_MS
                continue
            }
            val outcome = withContext(Dispatchers.Default) {
                val previous = Process.getThreadPriority(Process.myTid())
                Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                try {
                    MixScanner.analyze(target.path) { app.nowPlaying.value.playing || isStopped }
                } finally {
                    Process.setThreadPriority(previous)
                }
            }
            when (outcome) {
                is MixScanResult.Measured -> {
                    val a = outcome.analysis
                    dao.setMixAnalysis(
                        id = target.id,
                        bpm = a.bpm,
                        beatOffsetMs = a.beatOffsetMs,
                        camelot = a.camelot,
                        bpmConfidence = a.bpmConfidence,
                        keyConfidence = a.keyConfidence,
                        introEndMs = a.introEndMs,
                        outroStartMs = a.outroStartMs,
                        introPeakMs = a.introPeakMs,
                        outroFadeStartMs = a.outroFadeStartMs,
                        analyzedAt = a.analyzedAt,
                        state = 1,
                        introBpm = a.introBpm,
                        introDownbeatMs = a.introDownbeatMs,
                        introGridConfidence = a.introGridConfidence,
                        outroBpm = a.outroBpm,
                        outroDownbeatMs = a.outroDownbeatMs,
                        outroGridConfidence = a.outroGridConfidence,
                        audibleEndMs = a.audibleEndMs,
                    )
                    app.notifyMixAnalyzed(target.id, a)
                }
                MixScanResult.Unsupported ->
                    dao.setMixAnalysis(target.id, null, null, null, null, null, null, null, null, null, null, 2)
                MixScanResult.Failed -> {
                    attempts[target.id] = (attempts[target.id] ?: 0) + 1
                    transientFailure = true
                }
                MixScanResult.Aborted -> if (isStopped) return Result.retry()
            }
        }
        return Result.retry()
    }

    companion object {
        private const val MAX_ATTEMPTS = 2
        private const val POLL_MS = 15_000L
        private const val MAX_WAIT_MS = 8 * 60_000L

        /** Idempotent: keeps an existing queued or running scan; re-reads pending tracks until empty. */
        fun schedule(context: Context) {
            val request = OneTimeWorkRequestBuilder<MixScanWorker>()
                .setConstraints(Constraints.Builder().setRequiresBatteryNotLow(true).build())
                .setBackoffCriteria(BackoffPolicy.LINEAR, 1, TimeUnit.MINUTES)
                .build()
            WorkManager.getInstance(context).enqueueUniqueWork("mix-scan", ExistingWorkPolicy.KEEP, request)
        }
    }
}

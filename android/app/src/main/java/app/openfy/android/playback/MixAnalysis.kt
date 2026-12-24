package app.openfy.android.playback

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/**
 * Pure DJ-grade mixing, harmonic/BPM compatibility, and Smart Shuffle rules shared across clients
 * (PWA Web Audio, Windows Openfy.Core, Android). Values are pinned by tests/fixtures/mix-contract.json.
 */
@Serializable
enum class ShuffleMode(val wire: String) {
    @SerialName("off") Off("off"),
    @SerialName("shuffle") Shuffle("shuffle"),
    @SerialName("smart") Smart("smart");

    companion object {
        fun fromWire(value: String?): ShuffleMode? = when (value?.let(::jsTrim)?.lowercase(Locale.ROOT)) {
            "off" -> Off
            "shuffle" -> Shuffle
            "smart" -> Smart
            else -> null
        }
    }
}

@Serializable
enum class TransitionMode(val wire: String) {
    @SerialName("off") Off("off"),
    @SerialName("crossfade") Crossfade("crossfade"),
    @SerialName("automix") Automix("automix");

    companion object {
        fun fromWire(value: String?): TransitionMode? = when (value) {
            "off" -> Off
            "crossfade" -> Crossfade
            "automix" -> Automix
            else -> null
        }
    }
}

@Serializable
enum class TransitionKind(val wire: String) {
    @SerialName("none") None("none"),
    @SerialName("fade") Fade("fade"),
    @SerialName("crossfade") Crossfade("crossfade"),
    @SerialName("beatmatch") Beatmatch("beatmatch");
}

object MixConstants {
    val DEFAULT_TRANSITION_MODE: TransitionMode = TransitionMode.Off
    const val DEFAULT_CROSSFADE_SECONDS = 6.0
    const val MIN_CROSSFADE_SECONDS = 2.0
    const val MAX_CROSSFADE_SECONDS = 12.0
    const val CROSSFADE_STEP = 0.5
    const val BEATMATCH_MAX_DIFF = 0.08
    const val MAX_BEATMATCH_DELTA = 0.08
    const val PRELOAD_LEAD_SECONDS = 15.0
    const val DEFAULT_SMART_DURATION = true
    const val MIN_SMART_DURATION_SECONDS = 1.0
    const val MAX_SMART_OUTRO_WINDOW_SECONDS = 25.0
    /** Below this, `bpm`/`beatOffsetMs` are ignored (neutral score, no beatmatch). */
    const val MIN_BPM_CONFIDENCE = 0.35
    /** Below this, `camelot` is ignored (neutral score). */
    const val MIN_KEY_CONFIDENCE = 0.35
    /** Wall-clock seconds to ramp the incoming deck back to its own tempo after a beatmatch overlap. */
    const val RATE_RECOVER_SECONDS = 8.0
    /** Lead time to preload the next track for a gapless ('none') join. */
    const val GAPLESS_PRELOAD_SECONDS = 10.0
    val BEAT_PHRASE_CANDIDATES = intArrayOf(2, 4, 8, 12, 16, 24, 32, 48, 64)
    const val BASS_SWAP_FREQ_HZ = 220.0
    const val BASS_SWAP_CUT_DB = -18.0
    const val BASS_SWAP_Q = 0.7071067811865475 // 1 / sqrt(2) Butterworth shelf
}

@Serializable
data class TrackMixAnalysis(
    val bpm: Double,
    val beatOffsetMs: Int,
    val camelot: String,
    val introEndMs: Int? = null,
    val outroStartMs: Int? = null,
    val introPeakMs: Int? = null,
    val outroFadeStartMs: Int? = null,
    val analyzedAt: Long = 0L,
    val bpmConfidence: Double? = null,
    val keyConfidence: Double? = null,
)

data class TransitionTrackInput(
    val durationSec: Double,
    val analysis: TrackMixAnalysis? = null,
    val albumId: String? = null,
    val disc: Int? = null,
    val trackNumber: Int? = null,
)

data class CamelotKey(val number: Int, val letter: Char)

data class BpmMatchResult(val matchedToBpm: Double, val ratio: Double, val diffFraction: Double)

data class EqualPowerGains(val out: Double, val `in`: Double) {
    val outGain: Double get() = out
    val inGain: Double get() = `in`
}

data class TransitionPlan(
    val kind: TransitionKind,
    val durationSec: Double,
    val outgoingStartSec: Double,
    val incomingStartSec: Double,
    val incomingInitialRate: Double,
    val bassSwap: Boolean,
    val outCurvePower: Double = 1.0,
    val inCurvePower: Double = 1.0,
    val preloadLeadSec: Double = MixConstants.PRELOAD_LEAD_SECONDS,
    val compatibilityScore: Double = 0.5,
    val targetPlaybackRate: Double = 1.0,
    val rateHoldSec: Double = 0.0,
    val rateRecoverSec: Double = 0.0,
) {
    val initialPlaybackRate: Double get() = incomingInitialRate
}

private val CAMELOT_PATTERN = Regex("\\A(0?[1-9]|1[0-2])([AB])\\z")

private fun lerpClamp(value: Double, inMin: Double, inMax: Double, outMin: Double, outMax: Double): Double {
    if (!value.isFinite() || inMax == inMin) return outMin
    val t = ((value - inMin) / (inMax - inMin)).coerceIn(0.0, 1.0)
    return outMin + t * (outMax - outMin)
}

fun normalizeShuffleMode(mode: String?, legacyShuffle: Boolean = false): ShuffleMode {
    ShuffleMode.fromWire(mode)?.let { return it }
    return if (legacyShuffle) ShuffleMode.Shuffle else ShuffleMode.Off
}

fun nextShuffleMode(mode: ShuffleMode): ShuffleMode = when (mode) {
    ShuffleMode.Off -> ShuffleMode.Shuffle
    ShuffleMode.Shuffle -> ShuffleMode.Smart
    ShuffleMode.Smart -> ShuffleMode.Off
}

fun sanitizeTransitionMode(value: String?): TransitionMode = when (value) {
    "crossfade" -> TransitionMode.Crossfade
    "automix" -> TransitionMode.Automix
    else -> MixConstants.DEFAULT_TRANSITION_MODE
}

fun sanitizeTransitionMode(value: TransitionMode?): TransitionMode = value ?: MixConstants.DEFAULT_TRANSITION_MODE

/** Whether the next streaming song may be analyzed: only while transitions need cues and the network allows it. */
fun shouldAnalyzeStream(mode: TransitionMode, smartDuration: Boolean, online: Boolean, network: VideoNetwork, allowMetered: Boolean): Boolean {
    if (mode == TransitionMode.Off || (mode == TransitionMode.Crossfade && !smartDuration) || !online) return false
    return network == VideoNetwork.Unmetered || (network == VideoNetwork.Metered && allowMetered)
}

/** Device preference: analyze the next streaming song over mobile data too. */
internal val MixAnalyzeOnCellularKey = androidx.datastore.preferences.core.booleanPreferencesKey("mixAnalyzeOnCellular")

fun sanitizeSmartDuration(value: Boolean?): Boolean = value ?: MixConstants.DEFAULT_SMART_DURATION

/** Clamped to [2, 12] seconds and snapped to 0.5 s steps; null or non-finite values default to 6 s. */
fun sanitizeCrossfadeSeconds(value: Double?): Double {
    if (value == null || !value.isFinite()) return MixConstants.DEFAULT_CROSSFADE_SECONDS
    val clamped = value.coerceIn(MixConstants.MIN_CROSSFADE_SECONDS, MixConstants.MAX_CROSSFADE_SECONDS)
    return jsRound(clamped * 2.0) / 2.0 + 0.0
}

fun parseCamelot(code: String?): CamelotKey? {
    if (code == null) return null
    val match = CAMELOT_PATTERN.matchEntire(jsTrim(code).uppercase(Locale.ROOT)) ?: return null
    return CamelotKey(match.groupValues[1].toInt(), match.groupValues[2][0])
}

/** Circular 12-hour Camelot distance; null if either key is invalid. */
fun camelotDistance(a: String?, b: String?): Int? {
    val ca = parseCamelot(a) ?: return null
    val cb = parseCamelot(b) ?: return null
    val raw = abs(ca.number - cb.number)
    val wheelDiff = min(raw, 12 - raw)
    if (ca.letter == cb.letter) return wheelDiff
    return if (wheelDiff == 0) 1 else wheelDiff + 1
}

fun camelotCompatibilityScore(a: String?, b: String?): Double = when (val dist = camelotDistance(a, b)) {
    null -> 0.5
    0 -> 1.0
    1 -> 0.9
    2 -> 0.65
    3 -> 0.4
    else -> max(0.1, 1.0 - dist * 0.2)
}

fun bpmMatch(fromBpm: Double, toBpm: Double): BpmMatchResult? {
    if (!fromBpm.isFinite() || !toBpm.isFinite() || fromBpm <= 0.0 || toBpm <= 0.0) return null
    var bestCandidate = toBpm
    var bestDiff = abs(bestCandidate - fromBpm) / fromBpm

    val doubleCand = toBpm * 2.0
    val doubleDiff = abs(doubleCand - fromBpm) / fromBpm
    if (doubleDiff < bestDiff) {
        bestDiff = doubleDiff
        bestCandidate = doubleCand
    }

    val halfCand = toBpm * 0.5
    val halfDiff = abs(halfCand - fromBpm) / fromBpm
    if (halfDiff < bestDiff) {
        bestDiff = halfDiff
        bestCandidate = halfCand
    }

    return BpmMatchResult(bestCandidate, fromBpm / bestCandidate, bestDiff)
}

fun bpmCompatibilityScore(bpmA: Double?, bpmB: Double?): Double {
    if (bpmA == null || bpmB == null) return 0.5
    val match = bpmMatch(bpmA, bpmB) ?: return 0.5
    val diff = match.diffFraction
    if (diff <= 0.02) return 1.0
    if (diff <= 0.08) return 1.0 - ((diff - 0.02) / 0.06) * 0.28
    if (diff <= 0.16) return 0.72 - ((diff - 0.08) / 0.08) * 0.37
    return max(0.05, 0.35 - (diff - 0.16) * 1.2)
}

fun isBpmReliable(a: TrackMixAnalysis?): Boolean =
    a != null &&
        a.bpm.isFinite() &&
        a.bpm > 0.0 &&
        (a.bpmConfidence == null || (a.bpmConfidence.isFinite() && a.bpmConfidence >= MixConstants.MIN_BPM_CONFIDENCE))

fun isKeyReliable(a: TrackMixAnalysis?): Boolean =
    a != null &&
        parseCamelot(a.camelot) != null &&
        (a.keyConfidence == null || (a.keyConfidence.isFinite() && a.keyConfidence >= MixConstants.MIN_KEY_CONFIDENCE))

fun trackCompatibilityScore(a: TrackMixAnalysis?, b: TrackMixAnalysis?): Double {
    val hasBpm = isBpmReliable(a) && isBpmReliable(b)
    val hasCamelot = isKeyReliable(a) && isKeyReliable(b)
    if (!hasBpm && !hasCamelot) return 0.5
    val bpmScore = if (hasBpm) bpmCompatibilityScore(a!!.bpm, b!!.bpm) else 0.5
    val camelotScore = if (hasCamelot) camelotCompatibilityScore(a!!.camelot, b!!.camelot) else 0.5
    return 0.55 * bpmScore + 0.45 * camelotScore
}

/** Allocation-free outgoing equal-power curve gain in [0, 1]. */
fun equalPowerOutGain(progress: Double, outCurvePower: Double = 1.0): Double {
    val t = if (progress.isFinite()) progress.coerceIn(0.0, 1.0) else 0.0
    val outPower = if (outCurvePower.isFinite()) outCurvePower.coerceIn(0.5, 2.0) else 1.0
    val tOut = if (outPower == 1.0) t else t.pow(outPower)
    return cos((tOut * PI) / 2.0)
}

/** Allocation-free incoming equal-power curve gain in [0, 1]. */
fun equalPowerInGain(progress: Double, inCurvePower: Double = 1.0): Double {
    val t = if (progress.isFinite()) progress.coerceIn(0.0, 1.0) else 0.0
    val inPower = if (inCurvePower.isFinite()) inCurvePower.coerceIn(0.5, 2.0) else 1.0
    val tIn = if (inPower == 1.0) t else t.pow(inPower)
    return sin((tIn * PI) / 2.0)
}

fun equalPowerGains(progress: Double, outCurvePower: Double = 1.0, inCurvePower: Double = 1.0): EqualPowerGains =
    EqualPowerGains(equalPowerOutGain(progress, outCurvePower), equalPowerInGain(progress, inCurvePower))

private fun discOf(track: TransitionTrackInput): Int {
    val d = track.disc
    return if (d != null && d > 0) d else 1
}

fun isAlbumContinuation(outgoing: TransitionTrackInput, incoming: TransitionTrackInput): Boolean {
    val outAlbum = outgoing.albumId
    if (outAlbum.isNullOrEmpty() || outAlbum != incoming.albumId) return false
    val outTrack = outgoing.trackNumber ?: return false
    val inTrack = incoming.trackNumber ?: return false
    if (outTrack <= 0 || inTrack <= 0) return false
    val outDisc = discOf(outgoing)
    val inDisc = discOf(incoming)
    return (inDisc == outDisc && inTrack == outTrack + 1) || (inDisc == outDisc + 1 && inTrack == 1)
}

private fun nonePlan(outgoingDurationSec: Double, compatibilityScore: Double): TransitionPlan {
    val safeOutDur = max(0.0, outgoingDurationSec)
    return TransitionPlan(
        kind = TransitionKind.None,
        durationSec = 0.0,
        outgoingStartSec = safeOutDur,
        incomingStartSec = 0.0,
        incomingInitialRate = 1.0,
        bassSwap = false,
        outCurvePower = 1.0,
        inCurvePower = 1.0,
        preloadLeadSec = min(MixConstants.GAPLESS_PRELOAD_SECONDS, safeOutDur),
        compatibilityScore = compatibilityScore,
        targetPlaybackRate = 1.0,
        rateHoldSec = 0.0,
        rateRecoverSec = 0.0,
    )
}

fun snapOutgoingStartToBeat(outgoingStartSec: Double, analysis: TrackMixAnalysis?): Double {
    if (!outgoingStartSec.isFinite() || !isBpmReliable(analysis)) {
        return outgoingStartSec
    }
    val beatPeriod = 60.0 / analysis!!.bpm
    val offsetSec = analysis.beatOffsetMs / 1000.0
    val k = floor((outgoingStartSec - offsetSec) / beatPeriod + 1e-9)
    var snapped = offsetSec + k * beatPeriod
    if (snapped < 0.0) snapped = offsetSec + (k + 1.0) * beatPeriod
    return if (snapped.isFinite()) snapped else outgoingStartSec
}

private fun snapIncomingStartToBeat(
    incomingStartSec: Double,
    inDur: Double,
    analysis: TrackMixAnalysis?,
): Double {
    if (analysis == null || !analysis.bpm.isFinite() || analysis.bpm <= 0.0) {
        return incomingStartSec
    }
    val beatPeriod = 60.0 / analysis.bpm
    val offsetSec = analysis.beatOffsetMs / 1000.0
    val maxWindow = inDur * 0.25
    val kMin = ceil((0.0 - offsetSec) / beatPeriod)
    val kMax = floor((maxWindow - offsetSec) / beatPeriod)
    if (kMin > kMax) return incomingStartSec
    val k = jsRound((incomingStartSec - offsetSec) / beatPeriod).coerceIn(kMin, kMax)
    return (offsetSec + k * beatPeriod).coerceIn(0.0, maxWindow)
}

private fun computeSmartTransitionPlan(
    mode: TransitionMode,
    outDur: Double,
    inDur: Double,
    outAnalysis: TrackMixAnalysis?,
    inAnalysis: TrackMixAnalysis?,
    compatibilityScore: Double,
): TransitionPlan {
    val maxSafeDur = min(outDur * 0.4, inDur * 0.4)
    if (maxSafeDur < 0.5) return nonePlan(outDur, compatibilityScore)

    val outroStartMsVal = outAnalysis?.outroStartMs?.toDouble() ?: Double.NaN
    val hasValidOutro = outroStartMsVal.isFinite() &&
        outroStartMsVal > outDur * 0.6 * 1000.0 &&
        outroStartMsVal <= outDur * 1000.0
    val outActiveEnd = if (hasValidOutro) outroStartMsVal / 1000.0 else outDur

    val maxOutDecay = max(0.5, min(MixConstants.MAX_SMART_OUTRO_WINDOW_SECONDS, outDur * 0.38))
    val outroFadeStartMs = outAnalysis?.outroFadeStartMs?.toDouble()
    val outDecaySec = when {
        outroFadeStartMs != null &&
            outroFadeStartMs.isFinite() &&
            outroFadeStartMs >= outDur * 0.55 * 1000.0 &&
            outroFadeStartMs <= outActiveEnd * 1000.0 ->
            (outActiveEnd - outroFadeStartMs / 1000.0).coerceIn(0.5, maxOutDecay)
        hasValidOutro && outroStartMsVal < outDur * 1000.0 ->
            ((outDur - outActiveEnd) * 1.4).coerceIn(2.0, 14.0)
        else ->
            (outDur * 0.045).coerceIn(3.0, 12.0)
    }

    val maxIntroSec = min(inDur * 0.25, 20.0)
    val introEndMsVal = inAnalysis?.introEndMs?.toDouble() ?: Double.NaN
    val hasValidIntro = introEndMsVal.isFinite() &&
        introEndMsVal > 0.0 &&
        introEndMsVal <= maxIntroSec * 1000.0
    val inEntry = if (hasValidIntro) introEndMsVal / 1000.0 else 0.0

    val maxInRise = max(0.5, min(MixConstants.MAX_SMART_OUTRO_WINDOW_SECONDS, inDur * 0.38))
    val introPeakMs = inAnalysis?.introPeakMs?.toDouble()
    val inRiseSec = when {
        introPeakMs != null &&
            introPeakMs.isFinite() &&
            introPeakMs >= inEntry * 1000.0 &&
            introPeakMs <= min(inDur * 0.35, MixConstants.MAX_SMART_OUTRO_WINDOW_SECONDS + inEntry) * 1000.0 ->
            (introPeakMs / 1000.0 - inEntry).coerceIn(0.5, maxInRise)
        hasValidIntro ->
            (inEntry * 1.2 + 2.0).coerceIn(2.0, 14.0)
        else ->
            (inDur * 0.04).coerceIn(3.0, 12.0)
    }

    val avg = 0.55 * outDecaySec + 0.45 * inRiseSec
    val minSide = min(outDecaySec, inRiseSec)
    val maxSide = max(outDecaySec, inRiseSec)
    val rawSmartDur = if (minSide < 2.5 && maxSide > 8.0) {
        0.45 * avg + 0.55 * max(minSide * 2.2, 2.5)
    } else {
        avg
    }

    val minDur = min(MixConstants.MIN_SMART_DURATION_SECONDS, maxSafeDur)
    val kind: TransitionKind
    var durationSec: Double
    val bassSwap: Boolean
    var initialPlaybackRate = 1.0

    if (mode == TransitionMode.Crossfade) {
        kind = TransitionKind.Crossfade
        bassSwap = false
        durationSec = rawSmartDur.coerceIn(minDur, maxSafeDur)
    } else {
        val hasBpm = isBpmReliable(outAnalysis) && isBpmReliable(inAnalysis)
        val match = if (hasBpm) bpmMatch(outAnalysis!!.bpm, inAnalysis!!.bpm) else null
        if (match != null && match.diffFraction <= MixConstants.BEATMATCH_MAX_DIFF && compatibilityScore >= 0.65) {
            kind = TransitionKind.Beatmatch
            bassSwap = true
            initialPlaybackRate = match.ratio.coerceIn(
                1.0 - MixConstants.BEATMATCH_MAX_DIFF,
                1.0 + MixConstants.BEATMATCH_MAX_DIFF,
            )
            val scale = (1.0 + (compatibilityScore - 0.75) * 0.35).coerceIn(0.95, 1.15)
            val targetDur = (rawSmartDur * scale).coerceIn(minDur, maxSafeDur)
            val beatSec = 60.0 / outAnalysis!!.bpm
            var bestCand = targetDur
            var bestDiff = Double.POSITIVE_INFINITY
            for (beats in MixConstants.BEAT_PHRASE_CANDIDATES) {
                val cand = beats * beatSec
                if (cand in minDur..maxSafeDur) {
                    val diff = abs(cand - targetDur)
                    if (diff < bestDiff) {
                        bestDiff = diff
                        bestCand = cand
                    }
                }
            }
            durationSec = bestCand
        } else if (compatibilityScore >= 0.4) {
            kind = TransitionKind.Crossfade
            bassSwap = true
            durationSec = (rawSmartDur * 0.85).coerceIn(minDur, maxSafeDur)
        } else {
            kind = TransitionKind.Fade
            bassSwap = false
            durationSec = (rawSmartDur * 0.5).coerceIn(min(1.2, maxSafeDur), min(4.5, maxSafeDur))
        }
    }

    val rawOutStart = max(outDur * 0.55, min(outDur - durationSec, outActiveEnd - durationSec))
    var outgoingStartSec = rawOutStart.coerceIn(0.0, max(0.0, outDur - 0.5))
    durationSec = min(durationSec, max(0.0, outDur - outgoingStartSec))

    var incomingStartSec = inEntry
    if (kind == TransitionKind.Beatmatch) {
        outgoingStartSec = snapOutgoingStartToBeat(outgoingStartSec, outAnalysis)
        durationSec = min(durationSec, max(0.0, outDur - outgoingStartSec))
        incomingStartSec = snapIncomingStartToBeat(incomingStartSec, inDur, inAnalysis)
    }

    val outCurvePower = lerpClamp(outDecaySec, 2.5, 12.0, 1.25, 0.85)
    val inCurvePower = lerpClamp(inRiseSec, 2.5, 12.0, 1.25, 0.82)
    val preloadLeadSec = min(outgoingStartSec, max(MixConstants.PRELOAD_LEAD_SECONDS, durationSec + 6.0))

    return TransitionPlan(
        kind = kind,
        durationSec = durationSec,
        outgoingStartSec = outgoingStartSec,
        incomingStartSec = incomingStartSec,
        incomingInitialRate = initialPlaybackRate,
        bassSwap = bassSwap,
        outCurvePower = outCurvePower,
        inCurvePower = inCurvePower,
        preloadLeadSec = preloadLeadSec,
        compatibilityScore = compatibilityScore,
        targetPlaybackRate = 1.0,
        rateHoldSec = if (kind == TransitionKind.Beatmatch) durationSec else 0.0,
        rateRecoverSec = if (kind == TransitionKind.Beatmatch) MixConstants.RATE_RECOVER_SECONDS else 0.0,
    )
}

fun computeTransitionPlan(
    outgoing: TransitionTrackInput,
    incoming: TransitionTrackInput,
    mode: TransitionMode,
    crossfadeSeconds: Double = MixConstants.DEFAULT_CROSSFADE_SECONDS,
    smartDuration: Boolean = MixConstants.DEFAULT_SMART_DURATION,
    inOrder: Boolean = false,
): TransitionPlan {
    val cleanMode = sanitizeTransitionMode(mode)
    val outDur = if (outgoing.durationSec.isFinite()) max(0.0, outgoing.durationSec) else 0.0
    val inDur = if (incoming.durationSec.isFinite()) max(0.0, incoming.durationSec) else 0.0
    val trackA = outgoing.analysis
    val trackB = incoming.analysis
    val compatibilityScore = trackCompatibilityScore(trackA, trackB)

    if (cleanMode == TransitionMode.Off || outDur <= 1.0 || inDur <= 1.0) {
        return nonePlan(outDur, compatibilityScore)
    }
    if (inOrder && isAlbumContinuation(outgoing, incoming)) {
        return nonePlan(outDur, compatibilityScore)
    }

    if (smartDuration) {
        return computeSmartTransitionPlan(cleanMode, outDur, inDur, trackA, trackB, compatibilityScore)
    }

    val maxDur = min(sanitizeCrossfadeSeconds(crossfadeSeconds), min(outDur * 0.35, inDur * 0.35))
    if (maxDur < 0.5) return nonePlan(outDur, compatibilityScore)

    if (cleanMode == TransitionMode.Crossfade) {
        val durationSec = maxDur
        val outgoingStartSec = max(0.0, outDur - durationSec)
        return TransitionPlan(
            kind = TransitionKind.Crossfade,
            durationSec = durationSec,
            outgoingStartSec = outgoingStartSec,
            incomingStartSec = 0.0,
            incomingInitialRate = 1.0,
            bassSwap = false,
            outCurvePower = 1.0,
            inCurvePower = 1.0,
            preloadLeadSec = min(MixConstants.PRELOAD_LEAD_SECONDS, outgoingStartSec),
            compatibilityScore = compatibilityScore,
            targetPlaybackRate = 1.0,
            rateHoldSec = 0.0,
            rateRecoverSec = 0.0,
        )
    }

    val hasBpm = isBpmReliable(trackA) && isBpmReliable(trackB)
    val match = if (hasBpm) bpmMatch(trackA!!.bpm, trackB!!.bpm) else null
    val kind: TransitionKind
    var durationSec = maxDur
    val bassSwap: Boolean
    var initialPlaybackRate = 1.0

    if (match != null && match.diffFraction <= MixConstants.BEATMATCH_MAX_DIFF && compatibilityScore >= 0.65) {
        kind = TransitionKind.Beatmatch
        bassSwap = true
        initialPlaybackRate = match.ratio.coerceIn(
            1.0 - MixConstants.BEATMATCH_MAX_DIFF,
            1.0 + MixConstants.BEATMATCH_MAX_DIFF,
        )
    } else if (compatibilityScore >= 0.4) {
        kind = TransitionKind.Crossfade
        bassSwap = true
    } else {
        kind = TransitionKind.Fade
        durationSec = min(maxDur, 4.0)
        bassSwap = false
    }

    val baseOut = max(0.0, outDur - durationSec)
    var outgoingStartSec = baseOut
    val outroStartMs = trackA?.outroStartMs?.toDouble()
    if (outroStartMs != null && outroStartMs.isFinite()) {
        val outroSec = outroStartMs / 1000.0
        if (outroSec >= outDur * 0.6 && outroSec <= outDur - min(durationSec, 2.0)) {
            outgoingStartSec = if (outDur - outroSec <= durationSec * 1.5) {
                min(baseOut, outroSec)
            } else {
                max(outDur * 0.65, min(baseOut, outroSec))
            }
            outgoingStartSec = max(outDur * 0.6, min(baseOut, outgoingStartSec))
            durationSec = min(durationSec, max(0.0, outDur - outgoingStartSec))
        }
    }

    var incomingStartSec = 0.0
    val maxIntroSec = min(inDur * 0.25, 20.0)
    val introEndMs = trackB?.introEndMs?.toDouble()
    if (introEndMs != null && introEndMs.isFinite() && introEndMs > 0.0 && introEndMs <= maxIntroSec * 1000.0) {
        incomingStartSec = introEndMs / 1000.0
    }

    if (kind == TransitionKind.Beatmatch) {
        outgoingStartSec = snapOutgoingStartToBeat(outgoingStartSec, trackA)
        durationSec = min(durationSec, max(0.0, outDur - outgoingStartSec))
        incomingStartSec = snapIncomingStartToBeat(incomingStartSec, inDur, trackB)
    }

    return TransitionPlan(
        kind = kind,
        durationSec = durationSec,
        outgoingStartSec = outgoingStartSec,
        incomingStartSec = incomingStartSec,
        incomingInitialRate = initialPlaybackRate,
        bassSwap = bassSwap,
        outCurvePower = 1.0,
        inCurvePower = 1.0,
        preloadLeadSec = min(MixConstants.PRELOAD_LEAD_SECONDS, outgoingStartSec),
        compatibilityScore = compatibilityScore,
        targetPlaybackRate = 1.0,
        rateHoldSec = if (kind == TransitionKind.Beatmatch) durationSec else 0.0,
        rateRecoverSec = if (kind == TransitionKind.Beatmatch) MixConstants.RATE_RECOVER_SECONDS else 0.0,
    )
}

fun computeTransitionPlan(
    trackA: TrackMixAnalysis?,
    trackB: TrackMixAnalysis?,
    durationASec: Double,
    durationBSec: Double,
    mode: TransitionMode,
    crossfadeSeconds: Double = MixConstants.DEFAULT_CROSSFADE_SECONDS,
    smartDuration: Boolean = MixConstants.DEFAULT_SMART_DURATION,
): TransitionPlan = computeTransitionPlan(
    outgoing = TransitionTrackInput(durationSec = durationASec, analysis = trackA),
    incoming = TransitionTrackInput(durationSec = durationBSec, analysis = trackB),
    mode = mode,
    crossfadeSeconds = crossfadeSeconds,
    smartDuration = smartDuration,
    inOrder = false,
)

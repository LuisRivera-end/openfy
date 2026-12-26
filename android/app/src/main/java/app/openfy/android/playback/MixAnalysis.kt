package app.openfy.android.playback

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.log10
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
    /** Below this, a section's beat grid is ignored: a doubtful bar gets a clean fade, never a beatmatch. */
    const val MIN_GRID_CONFIDENCE = 0.5
    /** Bars a beatmatched overlap may last. */
    val BEATMATCH_BARS = intArrayOf(2, 4, 8)
    /** A recording that fades for longer than this is mixed from the start of its fade. */
    const val FADE_OUT_MIN_SECONDS = 2.0
    /** Longest overlap of two songs that do not share a beat, unless the listener chose the length of a plain crossfade. */
    const val MAX_UNSYNCED_SECONDS = 4.0
    /** Without cues the next song is ready this long before the end, so the ending watch can bring it in. */
    const val UNANALYZED_PRELOAD_SECONDS = 35.0
    /** Milliseconds between two levels given to [EndingWatch]. */
    const val ENDING_SAMPLE_MS = 100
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
    val introBpm: Double? = null,
    val introDownbeatMs: Int? = null,
    val introGridConfidence: Double? = null,
    val outroBpm: Double? = null,
    val outroDownbeatMs: Int? = null,
    val outroGridConfidence: Double? = null,
    val audibleEndMs: Int? = null,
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
    /** Share of the mix (0..1) in which the outgoing song keeps its level. */
    val outHold: Double = 0.0,
    /** The outgoing song has no cues: [EndingWatch] listens to its level and may bring the mix forward. */
    val watchEnding: Boolean = false,
    /** Why this kind was chosen; diagnostics only. */
    val reason: String = "none",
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
fun equalPowerOutGain(progress: Double, outCurvePower: Double = 1.0, outHold: Double = 0.0): Double {
    val hold = if (outHold.isFinite()) outHold.coerceIn(0.0, 0.9) else 0.0
    val raw = if (progress.isFinite()) progress.coerceIn(0.0, 1.0) else 0.0
    val t = if (hold == 0.0) raw else max(0.0, (raw - hold) / (1.0 - hold))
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

fun equalPowerGains(progress: Double, outCurvePower: Double = 1.0, inCurvePower: Double = 1.0, outHold: Double = 0.0): EqualPowerGains =
    EqualPowerGains(equalPowerOutGain(progress, outCurvePower, outHold), equalPowerInGain(progress, inCurvePower))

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

private class Grid(val bpm: Double, val downbeatSec: Double)

private class GridMatch(val reason: String, val out: Grid? = null, val into: Grid? = null, val rate: Double = 1.0)

private fun sectionGrid(bpm: Double?, downbeatMs: Int?): Grid? =
    if (bpm != null && bpm.isFinite() && bpm > 0.0 && downbeatMs != null) Grid(bpm, downbeatMs / 1000.0) else null

/** Decides whether both songs can share a tempo, using only the two sections that overlap. */
private fun matchGrids(outgoing: TrackMixAnalysis?, incoming: TrackMixAnalysis?, compatibility: Double): GridMatch {
    if (outgoing == null || incoming == null) return GridMatch("no-analysis")
    val out = sectionGrid(outgoing.outroBpm, outgoing.outroDownbeatMs)
    val into = sectionGrid(incoming.introBpm, incoming.introDownbeatMs)
    val outConfidence = outgoing.outroGridConfidence?.takeIf { it.isFinite() }
    val inConfidence = incoming.introGridConfidence?.takeIf { it.isFinite() }
    if (out == null || into == null || outConfidence == null || inConfidence == null) return GridMatch("no-grid")
    if (min(outConfidence, inConfidence) < MixConstants.MIN_GRID_CONFIDENCE) return GridMatch("confidence")
    val match = bpmMatch(out.bpm, into.bpm)
    if (match == null || match.diffFraction > MixConstants.BEATMATCH_MAX_DIFF) return GridMatch("tempo")
    if (compatibility < 0.65) return GridMatch("compatibility")
    val rate = match.ratio.coerceIn(1.0 - MixConstants.BEATMATCH_MAX_DIFF, 1.0 + MixConstants.BEATMATCH_MAX_DIFF)
    return GridMatch("beat", out, into, rate)
}

fun computeTransitionPlan(
    outgoing: TransitionTrackInput,
    incoming: TransitionTrackInput,
    mode: TransitionMode,
    crossfadeSeconds: Double = MixConstants.DEFAULT_CROSSFADE_SECONDS,
    smartDuration: Boolean = MixConstants.DEFAULT_SMART_DURATION,
    inOrder: Boolean = false,
): TransitionPlan {
    val outDur = if (outgoing.durationSec.isFinite()) max(0.0, outgoing.durationSec) else 0.0
    val inDur = if (incoming.durationSec.isFinite()) max(0.0, incoming.durationSec) else 0.0
    val outAnalysis = outgoing.analysis
    val inAnalysis = incoming.analysis
    val compatibilityScore = trackCompatibilityScore(outAnalysis, inAnalysis)

    if (mode == TransitionMode.Off || outDur <= 1.0 || inDur <= 1.0) return nonePlan(outDur, compatibilityScore)
    if (inOrder && isAlbumContinuation(outgoing, incoming)) return nonePlan(outDur, compatibilityScore)

    val maxDur = min(outDur, inDur) * (if (smartDuration) 0.4 else 0.35)
    if (maxDur < 0.5) return nonePlan(outDur, compatibilityScore)

    // Where the outgoing song stops being worth hearing, and where its own fade starts.
    fun mark(ms: Int?): Double? = if (ms != null && ms > outDur * 600.0 && ms <= outDur * 1000.0) ms / 1000.0 else null
    val marked = mark(outAnalysis?.audibleEndMs) ?: mark(outAnalysis?.outroStartMs)
    val end = marked ?: outDur
    val fadeStart = outAnalysis?.outroFadeStartMs
        ?.takeIf { it >= outDur * 550.0 && it <= end * 1000.0 }?.let { it / 1000.0 }

    val maxIntroSec = min(inDur * 0.25, 20.0)
    val introEndMs = inAnalysis?.introEndMs?.takeIf { it > 0 && it <= maxIntroSec * 1000.0 }
    val entry = if (introEndMs != null) introEndMs / 1000.0 else 0.0

    val target: Double
    var outCurvePower = 1.0
    var inCurvePower = 1.0
    if (smartDuration) {
        val outDecaySec = when {
            fadeStart != null -> (end - fadeStart)
                .coerceIn(0.5, max(0.5, min(MixConstants.MAX_SMART_OUTRO_WINDOW_SECONDS, outDur * 0.38)))
            marked != null && end < outDur -> ((outDur - end) * 1.4).coerceIn(2.0, 14.0)
            else -> (outDur * 0.045).coerceIn(3.0, 12.0)
        }
        val introPeakMs = inAnalysis?.introPeakMs
        val inRiseSec = when {
            introPeakMs != null && introPeakMs >= entry * 1000.0 &&
                introPeakMs <= min(inDur * 0.35, MixConstants.MAX_SMART_OUTRO_WINDOW_SECONDS + entry) * 1000.0 ->
                (introPeakMs / 1000.0 - entry)
                    .coerceIn(0.5, max(0.5, min(MixConstants.MAX_SMART_OUTRO_WINDOW_SECONDS, inDur * 0.38)))
            introEndMs != null -> (entry * 1.2 + 2.0).coerceIn(2.0, 14.0)
            else -> (inDur * 0.04).coerceIn(3.0, 12.0)
        }
        val avg = 0.55 * outDecaySec + 0.45 * inRiseSec
        val minSide = min(outDecaySec, inRiseSec)
        target = if (minSide < 2.5 && max(outDecaySec, inRiseSec) > 8.0) 0.45 * avg + 0.55 * max(minSide * 2.2, 2.5) else avg
        outCurvePower = lerpClamp(outDecaySec, 2.5, 12.0, 1.25, 0.85)
        inCurvePower = lerpClamp(inRiseSec, 2.5, 12.0, 1.25, 0.82)
    } else {
        target = min(sanitizeCrossfadeSeconds(crossfadeSeconds), maxDur)
    }

    // A recording that already fades is mixed from the start of its fade and only pulled down in the second half.
    val fades = fadeStart != null && end - fadeStart > MixConstants.FADE_OUT_MIN_SECONDS
    if (fades) outCurvePower = 1.0
    var outHold = if (fades) 0.5 else 0.0
    val earliest = outDur * 0.55
    fun startFor(duration: Double) = max(earliest, if (fades) min(end - duration, fadeStart!!) else end - duration)

    val grids = if (mode == TransitionMode.Automix) matchGrids(outAnalysis, inAnalysis, compatibilityScore) else GridMatch("fixed")
    var reason = grids.reason
    val outGrid = grids.out
    val inGrid = grids.into
    val barSec = if (outGrid != null) 240.0 / outGrid.bpm else 0.0
    var bars = 0
    if (outGrid != null) {
        val wanted = if (smartDuration) target * (1.0 + (compatibilityScore - 0.75) * 0.35).coerceIn(0.95, 1.15) else target
        val longest = min(maxDur, end - earliest)
        var bestDiff = Double.POSITIVE_INFINITY
        for (count in MixConstants.BEATMATCH_BARS) {
            val diff = abs(count * barSec - wanted)
            if (count * barSec <= longest && diff < bestDiff) {
                bestDiff = diff
                bars = count
            }
        }
        if (bars == 0) reason = "too-short"
    }

    val kind: TransitionKind
    var bassSwap = false
    var durationSec: Double
    val outgoingStartSec: Double
    var incomingStartSec = entry
    var initialPlaybackRate = 1.0
    if (outGrid != null && inGrid != null && bars > 0) {
        kind = TransitionKind.Beatmatch
        bassSwap = true
        initialPlaybackRate = grids.rate
        durationSec = bars * barSec
        // The first beat of a bar at or before the ideal start: at most one bar early, never late.
        val outBar = floor((startFor(durationSec) - outGrid.downbeatSec) / barSec + 1e-9)
        outgoingStartSec = outGrid.downbeatSec + outBar * barSec
        // Starting early must not end early: the last word is heard, so the mix lasts until the audible end.
        val reach = end - outgoingStartSec
        if (reach > durationSec && reach < durationSec + barSec) {
            val planned = durationSec
            durationSec = max(planned, min(reach, maxDur))
            // It holds its level only for the added time, then leaves over the planned length.
            if (!fades) outHold = (durationSec - planned) / durationSec
        }
        val inBarSec = 240.0 / inGrid.bpm
        val first = ceil(-inGrid.downbeatSec / inBarSec - 1e-9)
        val last = floor((inDur * 0.25 - inGrid.downbeatSec) / inBarSec)
        val nearest = jsRound((entry - inGrid.downbeatSec) / inBarSec)
        incomingStartSec = max(0.0, inGrid.downbeatSec + max(first, min(last, nearest)) * inBarSec)
    } else {
        if (mode == TransitionMode.Crossfade) {
            kind = TransitionKind.Crossfade
            durationSec = target
        } else if (compatibilityScore >= 0.4) {
            kind = TransitionKind.Crossfade
            bassSwap = true
            durationSec = if (smartDuration) target * 0.85 else target
        } else {
            kind = TransitionKind.Fade
            durationSec = if (smartDuration) (target * 0.5).coerceIn(1.2, 4.5) else target
        }
        durationSec = durationSec.coerceIn(min(MixConstants.MIN_SMART_DURATION_SECONDS, maxDur), maxDur)
        if (mode == TransitionMode.Crossfade && !smartDuration) {
            outgoingStartSec = startFor(durationSec)
        } else {
            // Without a shared beat the drums clash: overlap briefly, once the outgoing song is really ending.
            durationSec = min(durationSec, MixConstants.MAX_UNSYNCED_SECONDS)
            outgoingStartSec = max(earliest, end - durationSec)
        }
        durationSec = min(durationSec, end - outgoingStartSec)
    }

    val watchEnding = outAnalysis == null
    var preloadLeadSec = if (smartDuration) max(MixConstants.PRELOAD_LEAD_SECONDS, durationSec + 6.0) else MixConstants.PRELOAD_LEAD_SECONDS
    if (watchEnding) preloadLeadSec = max(preloadLeadSec, outgoingStartSec - (outDur - MixConstants.UNANALYZED_PRELOAD_SECONDS))

    return TransitionPlan(
        kind = kind,
        durationSec = durationSec,
        outgoingStartSec = outgoingStartSec,
        incomingStartSec = incomingStartSec,
        incomingInitialRate = initialPlaybackRate,
        bassSwap = bassSwap,
        outCurvePower = outCurvePower,
        inCurvePower = inCurvePower,
        preloadLeadSec = min(outgoingStartSec, preloadLeadSec),
        compatibilityScore = compatibilityScore,
        targetPlaybackRate = 1.0,
        rateHoldSec = if (kind == TransitionKind.Beatmatch) durationSec else 0.0,
        rateRecoverSec = if (kind == TransitionKind.Beatmatch) MixConstants.RATE_RECOVER_SECONDS else 0.0,
        outHold = outHold,
        watchEnding = watchEnding,
        reason = reason,
    )
}

/**
 * Safety net for a song without cues: tells when it has become much quieter than it normally is, near its end.
 * The normal level is the 70th percentile of what was heard so far, in a 0.5 dB histogram from -80 to 0 dB.
 */
class EndingWatch(private val durationSec: Double) {
    private val histogram = IntArray(160)
    private val recent = DoubleArray(SMOOTH_SAMPLES)
    private var heard = 0
    private var recentCount = 0
    private var quiet = 0
    private var last = Double.NaN
    private var fired = false

    /** One RMS level (linear, 0..1) every [MixConstants.ENDING_SAMPLE_MS]. True once, when the next song should come in now. */
    fun sample(positionSec: Double, level: Double): Boolean {
        if (!positionSec.isFinite()) return false
        if (abs(positionSec - last) > 0.5) {
            recentCount = 0
            quiet = 0
            fired = false
        }
        last = positionSec
        val rms = if (level.isFinite() && level > 0.0) level else 0.0
        val db = min(0.0, 20.0 * log10(max(rms, 1e-4)))
        if (db > -60.0) {
            histogram[min(159, floor((db + 80.0) * 2.0).toInt())]++
            heard++
        }
        recent[recentCount++ % SMOOTH_SAMPLES] = rms
        val left = durationSec - positionSec
        if (fired || recentCount < SMOOTH_SAMPLES || heard < MIN_HISTORY ||
            !(durationSec > MIN_TRACK_SECONDS) || left > WINDOW_SECONDS || left <= 0.5
        ) {
            quiet = 0
            return false
        }
        val smoothDb = 20.0 * log10(max(recent.sum() / SMOOTH_SAMPLES, 1e-4))
        quiet = if (smoothDb < normalDb() - DROP_DB) quiet + 1 else 0
        fired = quiet >= HOLD_SAMPLES
        return fired
    }

    private fun normalDb(): Double {
        var seen = 0
        for (bin in histogram.indices) {
            seen += histogram[bin]
            if (seen >= heard * 0.7) return -80.0 + (bin + 0.5) * 0.5
        }
        return 0.0
    }

    private companion object {
        const val WINDOW_SECONDS = 30.0
        const val MIN_TRACK_SECONDS = 60.0
        const val DROP_DB = 12.0
        const val SMOOTH_SAMPLES = 5
        const val HOLD_SAMPLES = 10
        const val MIN_HISTORY = 100
    }
}

/** A beatmatch on two independent players that is still this far off after its first quarter ends as a quick fade. */
const val ALIGN_GIVE_UP_SECONDS = 0.04

/** Rate factor that brings the incoming song back on the beat; [offsetSec] is positive when it runs ahead. */
fun alignmentRate(offsetSec: Double): Double =
    if (!offsetSec.isFinite() || abs(offsetSec) <= 0.015) 1.0 else 1 - (offsetSec * 2).coerceIn(-0.02, 0.02)

private const val ENDING_FADE_SECONDS = 3.0

/** The quick fade [EndingWatch] asks for, keeping the entry point of the song that is already prepared. */
fun watchedEndingPlan(plan: TransitionPlan, positionSec: Double, durationSec: Double): TransitionPlan = plan.copy(
    kind = TransitionKind.Fade,
    durationSec = max(0.0, min(ENDING_FADE_SECONDS, durationSec - positionSec)),
    outgoingStartSec = positionSec,
    bassSwap = false,
    incomingInitialRate = 1.0,
    targetPlaybackRate = 1.0,
    preloadLeadSec = 0.0,
    outCurvePower = 1.0,
    inCurvePower = 1.0,
    rateHoldSec = 0.0,
    rateRecoverSec = 0.0,
    outHold = 0.0,
    watchEnding = false,
    reason = "watcher",
)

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

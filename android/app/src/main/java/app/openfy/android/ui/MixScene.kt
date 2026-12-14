package app.openfy.android.ui

import app.openfy.android.playback.TransitionKind
import app.openfy.android.playback.TransitionMode
import java.util.Locale
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

/** Track analysis inputs for [MixScene.describe]. */
data class MixDescribeTrack(
    val bpm: Double? = null,
    val camelot: String? = null
)

/**
 * Big Picture "Cruce" scene geometry while AutoMix/Crossfade mixes two songs.
 * Twins: desktop/Openfy.Core/MixScene.cs and shared/utils/mix-scene.ts,
 * pinned by tests/fixtures/mix-scene-contract.json.
 */
object MixScene {
    /** Shorter mixes keep the existing scene fade. */
    const val minPresentSeconds: Double = 1.5
    /** Enter and exit last min(cap, share of the mix) each. */
    const val maxPhaseSeconds: Double = 1.0
    const val phaseShare: Double = 0.3
    /** The pair is centred on the viewport, keeping at least 6% of its width on each side. */
    const val stageMargin: Double = 0.06
    /** The crossfader between the covers takes half a cover side, never less than 168 px. */
    const val bridgeShare: Double = 0.5
    const val bridgeMin: Double = 168.0
    /** A cover side is at most 66% of the stage height, and cover plus caption always fit the stage. */
    const val maxHeightShare: Double = 0.66
    /** Room under each cover for its title and artist, and the gap above them. */
    const val captionSpace: Double = 76.0
    const val captionGap: Double = 18.0
    /** A silent deck rests at 88% of the pair size and 55% opacity; a full one at 100%. */
    const val depthScale: Double = 0.12
    const val depthDim: Double = 0.45
    /** Largest bass pulse of the louder cover (the view scales by 1 + pulseScale * bass * gain). */
    const val pulseScale: Double = 0.02
    /** The incoming cover starts to arrive after a quarter of the enter phase, once the lyrics have left. */
    const val arriveShare: Double = 0.25
    /**
     * How far the incoming cover has grown back (see [grow]) when the picture's title and mini progress
     * return under the slot, and when the lyrics return beside it.
     */
    const val infoLands: Double = 0.98
    const val lyricsLand: Double = 0.997
    const val veilOpacity: Double = 0.30
    const val beamAlpha: Double = 0.12
    /** Portrait (phone) pair: covers side by side, the crossfader full width underneath. */
    const val portraitPairGap: Double = 18.0
    const val portraitCaptionSpace: Double = 50.0
    const val portraitCaptionGap: Double = 10.0
    const val portraitBridgeGap: Double = 28.0
    const val portraitBridgeHeight: Double = 128.0
    const val portraitMaxHeightShare: Double = 0.44
    const val portraitFootRoom: Double = 24.0

    data class Box(val x: Double, val y: Double, val width: Double, val height: Double) {
        val right: Double get() = x + width
        val bottom: Double get() = y + height

        /** The box scaled by [k] about its centre. */
        fun scaled(k: Double): Box = Box(
            x = x + width * (1.0 - k) / 2.0,
            y = y + height * (1.0 - k) / 2.0,
            width = width * k,
            height = height * k
        )
    }

    /**
     * One frame. [outgoingGain]/[incomingGain] are the equal-power levels (cos/sin of the mix position),
     * [fader] the cap position (0..1 before captions fade), [beams] the light beams and veil, [captions]
     * the captions and crossfader (they leave before the incoming cover grows back).
     */
    data class State(
        val outgoing: Box,
        val outgoingOpacity: Double,
        val incoming: Box,
        val incomingOpacity: Double,
        val beams: Double,
        val captions: Double,
        val fader: Double,
        val outgoingGain: Double,
        val incomingGain: Double
    )

    /** The resting pair and the room between them for the crossfader. */
    data class Layout(val left: Box, val right: Box, val bridge: Box)

    /** Length of the enter (and exit) phase for a mix of [durationSec]. */
    fun phaseSeconds(durationSec: Double): Double =
        if (durationSec.isFinite() && durationSec > 0.0) min(maxPhaseSeconds, phaseShare * durationSec) else 0.0

    /** True when a mix of [durationSec] is long enough for the two-cover scene. */
    fun presents(durationSec: Double): Boolean =
        durationSec.isFinite() && durationSec >= minPresentSeconds

    /** Advance from the last presented frame. A null clock always presents the start first. */
    fun stepClock(previous: Double?, estimate: Double, duration: Double, dt: Double): Double {
        if (previous == null || !presents(duration) || !previous.isFinite()) return 0.0
        val t = previous.coerceIn(0.0, duration)
        if (!dt.isFinite() || dt <= 0.0 || !estimate.isFinite()) return t
        val clampedDt = min(dt, 0.05)
        val phase = phaseSeconds(duration)
        val exit = duration - phase
        val target = estimate.coerceIn(0.0, duration)
        // Filter late reports without freezing a frame. A stalled estimate still stops us within 50 ms.
        val ceiling = (target + 0.05).coerceIn(t, duration)
        // Recover larger delays only while the pair rests. Never spend that extra step in the exit.
        val speed = when {
            t < phase -> 1.6
            t < exit -> 3.0
            else -> 1.35
        }
        var step = (clampedDt + 0.15 * (target - t - clampedDt)).coerceIn(0.0, speed * clampedDt)
        if (t < exit && t + step > exit) step = min(step, 1.35 * clampedDt)
        // Sample the flat end of the cubic even on short mixes with a slow final frame.
        val settle = duration - 0.06 * 0.7 * phase
        val next = min(ceiling, t + step)
        return if (t < settle && next >= duration) settle else next
    }

    /**
     * The resting pair: two equal covers centred on a viewport of [viewportWidth] with the crossfader
     * between them, as large as the margins and [stage] allow; cover plus caption are centred in the stage.
     */
    fun pair(stage: Box, viewportWidth: Double): Layout {
        val vw = if (viewportWidth.isFinite() && viewportWidth > 0.0) viewportWidth else stage.right
        val available = max(0.0, vw * (1.0 - 2.0 * stageMargin))
        var side = min(
            min(available / (2.0 + bridgeShare), (available - bridgeMin) / 2.0),
            min(stage.height * maxHeightShare, stage.height - captionSpace)
        )
        side = max(1.0, side)
        val gap = max(bridgeMin, side * bridgeShare)
        val x = (vw - 2.0 * side - gap) / 2.0
        val y = stage.y + (stage.height - side - captionSpace) / 2.0
        return Layout(
            left = Box(x, y, side, side),
            right = Box(x + side + gap, y, side, side),
            bridge = Box(x + side, y, gap, side)
        )
    }

    /**
     * Portrait (phone) resting pair: two equal covers side by side centred on [viewportWidth] with
     * the crossfader full width underneath them, as large as the margins and [stage] allow.
     */
    fun portraitPair(stage: Box, viewportWidth: Double): Layout {
        val vw = if (viewportWidth.isFinite() && viewportWidth > 0.0) viewportWidth else stage.right
        val available = max(0.0, vw * (1.0 - 2.0 * stageMargin))
        val side = max(
            1.0,
            min(
                (available - portraitPairGap) / 2.0,
                min(
                    stage.height * portraitMaxHeightShare,
                    stage.height - portraitCaptionSpace - portraitBridgeGap - portraitBridgeHeight - portraitFootRoom
                )
            )
        )
        val pairW = 2.0 * side + portraitPairGap
        val totalH = side + portraitCaptionSpace + portraitBridgeGap + portraitBridgeHeight
        val x = (vw - pairW) / 2.0
        val y = stage.y + (stage.height - totalH) / 2.0
        return Layout(
            left = Box(x, y, side, side),
            right = Box(x + side + portraitPairGap, y, side, side),
            bridge = Box(x, y + side + portraitCaptionSpace + portraitBridgeGap, pairW, portraitBridgeHeight)
        )
    }

    /**
     * The scene at [elapsedSec] into a mix of [durationSec]. [slot], [stage] and the result share
     * the viewport's coordinates; the incoming cover enters past its right edge ([viewportWidth]).
     */
    fun frame(elapsedSec: Double, durationSec: Double, slot: Box, stage: Box, viewportWidth: Double): State =
        frameIn(pair(stage, viewportWidth), elapsedSec, durationSec, slot, viewportWidth)

    /**
     * The portrait (phone) scene at [elapsedSec] into a mix of [durationSec], using [portraitPair]
     * for the resting covers.
     */
    fun portraitFrame(elapsedSec: Double, durationSec: Double, slot: Box, stage: Box, viewportWidth: Double): State =
        frameIn(portraitPair(stage, viewportWidth), elapsedSec, durationSec, slot, viewportWidth)

    private fun frameIn(pair: Layout, elapsedSec: Double, durationSec: Double, slot: Box, viewportWidth: Double): State {
        if (!durationSec.isFinite() || durationSec <= 0.0) {
            return State(slot, 0.0, slot, 1.0, 0.0, 0.0, 1.0, 0.0, 1.0)
        }
        val d = durationSec
        val t = if (elapsedSec.isFinite()) elapsedSec.coerceIn(0.0, d) else 0.0
        val e = phaseSeconds(d)
        val x = e
        val (left, right, _) = pair

        val angle = t / d * PI / 2.0
        val outGain = cos(angle)
        val inGain = sin(angle)
        val restOut = left.scaled(depth(outGain))
        val restIn = right.scaled(depth(inGain))
        val outDim = dim(outGain)
        val inDim = dim(inGain)

        val outgoing: Box
        val outgoingOpacity: Double
        val exitStart = d - x
        val outEnd = d - 0.3 * x
        if (t <= 0.7 * e) {
            val u = easeOutCubic(unit(t, 0.0, 0.7 * e))
            outgoing = lerp(slot, restOut, u)
            outgoingOpacity = mix(1.0, outDim, u)
        } else if (t < exitStart) {
            outgoing = restOut
            outgoingOpacity = outDim
        } else {
            // A short drift to the left while it fades: a full trip off-screen reads as a cut.
            val drift = unit(t, exitStart, outEnd)
            val u = easeInCubic(drift)
            val shrunk = restOut.scaled(1.0 - 0.08 * u)
            outgoing = shrunk.copy(x = shrunk.x - 0.35 * restOut.width * u)
            outgoingOpacity = outDim * (1.0 - smoothStep(drift))
        }

        val incoming: Box
        val incomingOpacity: Double
        val growStart = d - 0.7 * x
        if (t < growStart) {
            val offRight = restIn.copy(x = max(viewportWidth, restIn.right))
            incoming = lerp(offRight, restIn, easeOutCubic(unit(t, arriveShare * e, e)))
            incomingOpacity = inDim * smoothStep(unit(t, arriveShare * e, 0.8 * e))
        } else {
            val u = grow(t, d)
            incoming = lerp(restIn, slot, u)
            incomingOpacity = mix(inDim, 1.0, u)
        }

        val beams = if (e > 0.0) min(t / e, (d - t) / x).coerceIn(0.0, 1.0) else 0.0
        val captions = if (e > 0.0) min((t - 0.4 * e) / (0.6 * e), (growStart - t) / (0.3 * x)).coerceIn(0.0, 1.0) else 0.0
        return State(
            outgoing = outgoing,
            outgoingOpacity = outgoingOpacity,
            incoming = incoming,
            incomingOpacity = incomingOpacity,
            beams = smoothStep(beams),
            captions = captions,
            fader = unit(t, 0.0, exitStart),
            outgoingGain = outGain,
            incomingGain = inGain
        )
    }

    /**
     * Progress (0..1, eased) of the incoming cover's way back to the slot at [elapsedSec]:
     * 0 while the pair rests, 1 when it lands.
     */
    fun grow(elapsedSec: Double, durationSec: Double): Double {
        if (!durationSec.isFinite() || durationSec <= 0.0 || !elapsedSec.isFinite()) return 0.0
        return easeInOutCubic(unit(elapsedSec, durationSec - 0.7 * phaseSeconds(durationSec), durationSec))
    }

    /** Relative size of a resting cover whose deck plays at [gain]. */
    fun depth(gain: Double): Double = 1.0 - depthScale * (1.0 - gain.coerceIn(0.0, 1.0))

    /** Opacity of a resting cover whose deck plays at [gain]. */
    fun dim(gain: Double): Double = 1.0 - depthDim * (1.0 - gain.coerceIn(0.0, 1.0))

    /** Crossfader figure descriptor (pinned by tests/fixtures/mix-describe-contract.json). */
    data class MixFigure(
        val kind: String,
        val from: Int? = null,
        val to: Int? = null
    )

    /** Crossfader note descriptor (pinned by tests/fixtures/mix-describe-contract.json). */
    data class MixNote(
        val kind: String,
        val key: String? = null,
        val from: String? = null,
        val to: String? = null
    )

    /** Crossfader text contract for a mix transition. */
    data class MixDescription(
        val label: String,
        val figure: MixFigure,
        val note: MixNote,
        val countdown: Boolean
    )

    /** Seconds of mix clamped at 0 and formatted with one decimal and a dot (Locale.ROOT). */
    fun seconds(sec: Double): String {
        val clamped = if (sec.isFinite()) max(0.0, sec) else 0.0
        return String.format(Locale.ROOT, "%.1f", clamped)
    }

    /** Label, figure, note, and countdown flag of the crossfader for a mix transition. */
    fun describe(
        mode: TransitionMode,
        durationSec: Double,
        planKind: TransitionKind,
        outgoing: MixDescribeTrack?,
        incoming: MixDescribeTrack?
    ): MixDescription {
        val automix = mode == TransitionMode.Automix
        val label = if (automix) "automix" else "crossfade"
        var figure = MixFigure(kind = "seconds")
        var note = MixNote(kind = if (automix) "automix" else "crossfade")
        var countdown = true

        if (automix) {
            val fromKey = outgoing?.camelot?.takeIf { it.isNotEmpty() }
            val toKey = incoming?.camelot?.takeIf { it.isNotEmpty() }
            val keyNote = if (fromKey != null && toKey != null) {
                if (fromKey == toKey) {
                    MixNote(kind = "key", key = toKey)
                } else {
                    MixNote(kind = "keyChange", from = fromKey, to = toKey)
                }
            } else {
                null
            }

            val fromBpm = outgoing?.bpm?.takeIf { it.isFinite() && it > 0.0 }
            val toBpm = incoming?.bpm?.takeIf { it.isFinite() && it > 0.0 }
            if (fromBpm != null && toBpm != null) {
                figure = MixFigure(kind = "bpm", from = fromBpm.roundToInt(), to = toBpm.roundToInt())
                countdown = false
                note = keyNote ?: if (planKind == TransitionKind.Beatmatch) {
                    MixNote(kind = "tempoSync")
                } else {
                    MixNote(kind = "automix")
                }
            } else if (keyNote != null) {
                note = keyNote
            }
        }

        return MixDescription(
            label = label,
            figure = figure,
            note = note,
            countdown = countdown
        )
    }

    private fun unit(t: Double, from: Double, to: Double): Double =
        if (to <= from) (if (t >= to) 1.0 else 0.0) else ((t - from) / (to - from)).coerceIn(0.0, 1.0)

    private fun mix(a: Double, b: Double, u: Double): Double = a + (b - a) * u

    private fun lerp(a: Box, b: Box, u: Double): Box = Box(
        x = mix(a.x, b.x, u),
        y = mix(a.y, b.y, u),
        width = mix(a.width, b.width, u),
        height = mix(a.height, b.height, u)
    )

    private fun smoothStep(u: Double): Double = u * u * (3.0 - 2.0 * u)
    private fun easeOutCubic(u: Double): Double = 1.0 - (1.0 - u).pow(3)
    private fun easeInCubic(u: Double): Double = u * u * u
    private fun easeInOutCubic(u: Double): Double =
        if (u < 0.5) 4.0 * u * u * u else 1.0 - (-2.0 * u + 2.0).pow(3) / 2.0
}

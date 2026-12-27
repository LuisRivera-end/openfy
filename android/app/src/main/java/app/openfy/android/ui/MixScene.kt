package app.openfy.android.ui

import app.openfy.android.playback.TransitionKind
import app.openfy.android.playback.TransitionMode
import java.util.Locale
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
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
 * Twins: desktop/Openfy.Core/MixScene.cs, shared/utils/mix-scene.ts and ios/Openfy/Mix/MixScene.swift,
 * pinned by tests/fixtures/mix-scene-contract.json.
 */
object MixScene {
    /** Shorter mixes keep the existing scene fade. */
    const val minPresentSeconds: Double = 1.0
    /** Enter and exit last min(cap, share of the mix) each. */
    const val maxPhaseSeconds: Double = 1.0
    const val phaseShare: Double = 0.3
    private const val clockPullTauSeconds = 0.16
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

    const val diagonalSideShare: Double = 0.57
    const val diagonalOverlapShare: Double = 0.1
    const val diagonalPocketGap: Double = 14.0
    const val diagonalBridgeGap: Double = 22.0
    const val diagonalBridgeHeight: Double = 124.0
    const val diagonalFootRoom: Double = 24.0
    const val stackedMaxWidthShare: Double = 0.54
    const val stackedBridgeShare: Double = 0.56
    const val stackedBridgeMin: Double = 112.0
    const val stackedBridgeMinWidth: Double = 240.0
    const val stackedBridgeWidthShare: Double = 1.45
    const val stackedCaptionSpace: Double = 44.0
    const val stackedCaptionGap: Double = 8.0
    const val stackedVerticalPad: Double = 12.0
    const val landscapeDiagonalBridgeGap: Double = 40.0
    const val landscapeDiagonalBridgeMinWidth: Double = 280.0
    const val landscapeDiagonalBridgeWidthShare: Double = 1.0
    const val landscapeStackedBridgeMin: Double = 88.0
    const val landscapeStackedWidthShare: Double = 0.28
    const val landscapeStackedBridgeShare: Double = 0.45
    const val landscapeStackedBridgeMinWidth: Double = 360.0
    const val landscapeStackedBridgeWidthShare: Double = 1.6
    const val landscapeStackedCaptionShare: Double = 1.2
    const val landscapeStackedCaptionMin: Double = 200.0
    const val landscapeStackedGap: Double = 12.0

    enum class Arrangement(val key: String) { Pair("pair"), Diagonal("diagonal"), Stacked("stacked") }
    enum class CaptionAlign { Start, Center, End }

    fun parseArrangement(key: String?): Arrangement = when (key?.trim()?.lowercase()) {
        Arrangement.Diagonal.key -> Arrangement.Diagonal
        Arrangement.Stacked.key -> Arrangement.Stacked
        else -> Arrangement.Pair
    }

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

    /** Resting covers, crossfader and the title and artist boxes for each deck. */
    data class Layout(
        val left: Box,
        val right: Box,
        val bridge: Box,
        val leftCaption: Box = Box(0.0, 0.0, 0.0, 0.0),
        val rightCaption: Box = Box(0.0, 0.0, 0.0, 0.0),
        val leftCaptionAlign: CaptionAlign = CaptionAlign.Center,
        val rightCaptionAlign: CaptionAlign = CaptionAlign.Center,
        val showRoles: Boolean = false
    )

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
        val pull = 1 - exp(-clampedDt / clockPullTauSeconds)
        var step = (clampedDt + pull * (target - t - clampedDt)).coerceIn(0.0, speed * clampedDt)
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
        val captionY = y + side + captionGap
        val captionH = captionSpace - captionGap
        return Layout(
            left = Box(x, y, side, side),
            right = Box(x + side + gap, y, side, side),
            bridge = Box(x + side, y, gap, side),
            leftCaption = Box(x, captionY, side, captionH),
            rightCaption = Box(x + side + gap, captionY, side, captionH)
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
        val captionY = y + side + portraitCaptionGap
        val captionH = portraitCaptionSpace - portraitCaptionGap
        return Layout(
            left = Box(x, y, side, side),
            right = Box(x + side + portraitPairGap, y, side, side),
            bridge = Box(x, y + side + portraitCaptionSpace + portraitBridgeGap, pairW, portraitBridgeHeight),
            leftCaption = Box(x, captionY, side, captionH),
            rightCaption = Box(x + side + portraitPairGap, captionY, side, captionH)
        )
    }

    /** Overlapping covers with captions in the free corners. */
    fun diagonalPair(stage: Box, viewportWidth: Double, portrait: Boolean): Layout {
        val vw = if (viewportWidth.isFinite() && viewportWidth > 0.0) viewportWidth else stage.right
        val available = max(0.0, vw * (1.0 - 2.0 * stageMargin))
        val side: Double
        val groupW: Double
        val bridgeW: Double
        val totalW: Double
        val totalH: Double
        if (portrait) {
            val availableH = max(0.0, stage.height - diagonalBridgeGap - diagonalBridgeHeight - diagonalFootRoom)
            side = max(1.0, min(available * diagonalSideShare, availableH / (2.0 - diagonalOverlapShare)))
            groupW = min(available, side / diagonalSideShare)
            bridgeW = groupW
            totalW = groupW
            totalH = 2.0 * side - side * diagonalOverlapShare + diagonalBridgeGap + diagonalBridgeHeight
        } else {
            val availableH = max(0.0, stage.height - diagonalFootRoom)
            val byWidth = (available - landscapeDiagonalBridgeGap - landscapeDiagonalBridgeMinWidth) * diagonalSideShare
            side = max(1.0, min(byWidth, availableH / (2.0 - diagonalOverlapShare)))
            groupW = side / diagonalSideShare
            bridgeW = max(0.0, min(
                available - groupW - landscapeDiagonalBridgeGap,
                max(landscapeDiagonalBridgeMinWidth, side * landscapeDiagonalBridgeWidthShare)
            ))
            totalW = groupW + landscapeDiagonalBridgeGap + bridgeW
            totalH = 2.0 * side - side * diagonalOverlapShare
        }
        val overlap = side * diagonalOverlapShare
        val pairH = 2.0 * side - overlap
        val leftX = (vw - totalW) / 2.0
        val rightX = leftX + groupW - side
        val topY = stage.y + (stage.height - totalH) / 2.0
        val bottomY = topY + side - overlap
        val pocketW = max(0.0, groupW - side - diagonalPocketGap)
        val pocketH = side - overlap
        val bridge = if (portrait)
            Box(leftX, topY + pairH + diagonalBridgeGap, groupW, diagonalBridgeHeight)
        else
            Box(leftX + groupW + landscapeDiagonalBridgeGap, topY + (pairH - diagonalBridgeHeight) / 2.0, bridgeW, diagonalBridgeHeight)
        return Layout(
            left = Box(leftX, topY, side, side),
            right = Box(rightX, bottomY, side, side),
            bridge = bridge,
            leftCaption = Box(leftX + side + diagonalPocketGap, topY, pocketW, pocketH),
            rightCaption = Box(leftX, topY + side, pocketW, pocketH),
            leftCaptionAlign = CaptionAlign.Start,
            rightCaptionAlign = CaptionAlign.End,
            showRoles = true
        )
    }

    /** Vertical column with captions below the covers in portrait and to their right in landscape. */
    fun stackedPair(stage: Box, viewportWidth: Double, portrait: Boolean): Layout {
        val vw = if (viewportWidth.isFinite() && viewportWidth > 0.0) viewportWidth else stage.right
        val available = max(0.0, vw * (1.0 - 2.0 * stageMargin))
        if (portrait) {
            val availableH = max(0.0, stage.height - 2.0 * stackedVerticalPad - 2.0 * stackedCaptionSpace)
            val side = max(1.0, min(
                available * stackedMaxWidthShare,
                min(availableH / (2.0 + stackedBridgeShare), (availableH - stackedBridgeMin) / 2.0)
            ))
            val bridgeH = max(stackedBridgeMin, side * stackedBridgeShare)
            val bridgeW = min(available, max(stackedBridgeMinWidth, side * stackedBridgeWidthShare))
            val totalH = 2.0 * side + 2.0 * stackedCaptionSpace + bridgeH
            val x = (vw - side) / 2.0
            val topY = stage.y + (stage.height - totalH) / 2.0
            val bridgeY = topY + side + stackedCaptionSpace
            val bottomY = bridgeY + bridgeH
            val captionH = stackedCaptionSpace - stackedCaptionGap
            return Layout(
                left = Box(x, topY, side, side),
                right = Box(x, bottomY, side, side),
                bridge = Box((vw - bridgeW) / 2.0, bridgeY, bridgeW, bridgeH),
                leftCaption = Box(x, topY + side + stackedCaptionGap, side, captionH),
                rightCaption = Box(x, bottomY + side + stackedCaptionGap, side, captionH),
                leftCaptionAlign = CaptionAlign.Center,
                rightCaptionAlign = CaptionAlign.Center,
                showRoles = false
            )
        }
        val availableH = max(0.0, stage.height - 2.0 * stackedVerticalPad - 2.0 * landscapeStackedGap)
        val side = max(1.0, min(
            available * landscapeStackedWidthShare,
            min(availableH / (2.0 + landscapeStackedBridgeShare), (availableH - landscapeStackedBridgeMin) / 2.0)
        ))
        val bridgeH = max(landscapeStackedBridgeMin, side * landscapeStackedBridgeShare)
        val bridgeW = min(available, max(landscapeStackedBridgeMinWidth, side * landscapeStackedBridgeWidthShare))
        val totalH = 2.0 * side + bridgeH + 2.0 * landscapeStackedGap
        val x = (vw - side) / 2.0
        val topY = stage.y + (stage.height - totalH) / 2.0
        val bridgeY = topY + side + landscapeStackedGap
        val bottomY = bridgeY + bridgeH + landscapeStackedGap
        val captionX = x + side + diagonalPocketGap
        val captionW = max(0.0, min(max(side * landscapeStackedCaptionShare, landscapeStackedCaptionMin), vw * (1.0 - stageMargin) - captionX))
        return Layout(
            left = Box(x, topY, side, side),
            right = Box(x, bottomY, side, side),
            bridge = Box((vw - bridgeW) / 2.0, bridgeY, bridgeW, bridgeH),
            leftCaption = Box(captionX, topY, captionW, side),
            rightCaption = Box(captionX, bottomY, captionW, side),
            leftCaptionAlign = CaptionAlign.Start,
            rightCaptionAlign = CaptionAlign.Start,
            showRoles = false
        )
    }

    fun arrange(arrangement: Arrangement, portrait: Boolean, stage: Box, viewportWidth: Double): Layout =
        when (arrangement) {
            Arrangement.Diagonal -> diagonalPair(stage, viewportWidth, portrait)
            Arrangement.Stacked -> stackedPair(stage, viewportWidth, portrait)
            Arrangement.Pair -> if (portrait) portraitPair(stage, viewportWidth) else pair(stage, viewportWidth)
        }

    fun incomingInFront(arrangement: Arrangement, outgoingGain: Double, incomingGain: Double): Boolean =
        arrangement == Arrangement.Diagonal && incomingGain >= outgoingGain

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

    fun frameFor(
        arrangement: Arrangement,
        portrait: Boolean,
        elapsedSec: Double,
        durationSec: Double,
        slot: Box,
        stage: Box,
        viewportWidth: Double
    ): State = frameIn(arrange(arrangement, portrait, stage, viewportWidth), elapsedSec, durationSec, slot, viewportWidth)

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

package app.openfy.android.ui

import android.os.SystemClock
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import app.openfy.android.playback.MixSceneStart
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlin.math.PI
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sin

private const val MixAbortFadeMs = 240.0
private const val MixInfoReturnSec = 0.28
private const val MixLyricsReturnSec = 0.32
private val MixRoleColor = Color(0xA6FFFFFF)
private val MixCaptionArtistColor = Color(0xB8FFFFFF)
private val MixLabelColor = Color(0xD9FFFFFF)
private val MixNoteColor = Color(0xCCFFFFFF)
private val MixTickColor = Color(0xA6FFFFFF)
private val MixCapBorderColor = Color(0x33000000)
private val MixCapGrooveColor = Color(0x4D000000)

internal data class MixLayoutSnapshot(
    val slotDp: MixScene.Box,
    val stageDp: MixScene.Box,
    val viewportWidthDp: Double,
    val layout: MixScene.Layout,
    val density: Float,
    val portrait: Boolean,
    val arrangement: MixScene.Arrangement
)

internal data class MixBridgeMetrics(
    val labelFontSp: Float,
    val labelLineHeightSp: Float,
    val railGapDp: Float,
    val railHeightDp: Float,
    val figureFontSp: Float,
    val figureLineHeightSp: Float,
    val noteGapDp: Float,
    val noteFontSp: Float,
    val noteLineHeightSp: Float,
    val compactRail: Boolean
) {
    /** Approximate vertical stack height (dp at 1x font scale) to ensure content fits inside layout.bridge. */
    val totalHeightDp: Float
        get() = labelLineHeightSp + railGapDp + railHeightDp + railGapDp + figureLineHeightSp + noteGapDp + noteLineHeightSp
}

internal fun mixBridgeMetrics(
    bridgeWidthDp: Double,
    bridgeHeightDp: Double,
    portrait: Boolean,
    longFigure: Boolean
): MixBridgeMetrics {
    val narrow = longFigure || bridgeWidthDp < 180.0
    return when {
        bridgeHeightDp < 100.0 -> MixBridgeMetrics(
            labelFontSp = 10f,
            labelLineHeightSp = 12f,
            railGapDp = 4f,
            railHeightDp = 18f,
            figureFontSp = if (narrow) 20f else 22f,
            figureLineHeightSp = if (narrow) 24f else 26f,
            noteGapDp = 1f,
            noteFontSp = 11f,
            noteLineHeightSp = 14f,
            compactRail = true
        )
        bridgeHeightDp < 118.0 -> MixBridgeMetrics(
            labelFontSp = 11f,
            labelLineHeightSp = 13f,
            railGapDp = 5f,
            railHeightDp = 20f,
            figureFontSp = if (narrow) 24f else 26f,
            figureLineHeightSp = if (narrow) 28f else 30f,
            noteGapDp = 2f,
            noteFontSp = 12f,
            noteLineHeightSp = 15f,
            compactRail = true
        )
        else -> MixBridgeMetrics(
            labelFontSp = 12f,
            labelLineHeightSp = 14f,
            railGapDp = if (portrait || bridgeHeightDp < 136.0) 8f else 10f,
            railHeightDp = if (portrait || bridgeHeightDp < 136.0) 24f else 28f,
            figureFontSp = if (narrow) 28f else 32f,
            figureLineHeightSp = if (narrow) 32f else 36f,
            noteGapDp = 2f,
            noteFontSp = if (portrait) 12f else 13f,
            noteLineHeightSp = 16f,
            compactRail = portrait || bridgeHeightDp < 136.0
        )
    }
}

/**
 * Frame-driven controller for the «Cruce» mix scene.
 *
 * All per-frame values ([frameState], [overlayAlpha], [coverAlpha], [infoAlpha], [lyricsAlpha],
 * [beamsPhase]) are meant to be read inside [Modifier.graphicsLayer] or [Modifier.drawBehind]
 * lambdas so animation frames never recompose the player tree.
 */
@Stable
internal class MixCrossSceneController {
    var renderedScene by mutableStateOf<MixSceneStart?>(null)
        internal set
    var description by mutableStateOf<MixScene.MixDescription?>(null)
        internal set
    var layoutSnapshot by mutableStateOf<MixLayoutSnapshot?>(null)
        internal set
    var frameState by mutableStateOf<MixScene.State?>(null)
        internal set
    var beamsPhase by mutableFloatStateOf(0f)
        internal set
    var overlayAlpha by mutableFloatStateOf(0f)
        internal set
    var coverAlpha by mutableFloatStateOf(1f)
        internal set
    var infoAlpha by mutableFloatStateOf(1f)
        internal set
    var lyricsAlpha by mutableFloatStateOf(1f)
        internal set
    var coverHidden by mutableStateOf(false)
        internal set
    var infoHidden by mutableStateOf(false)
        internal set
    var lyricsHidden by mutableStateOf(false)
        internal set
    var a11yAnnouncement by mutableStateOf("")
        internal set
    var countdownSeconds by mutableStateOf("0.0")
        internal set
    var outgoingRailColor by mutableStateOf(liftRailColor(null))
        internal set
    var incomingRailColor by mutableStateOf(liftRailColor(null))
        internal set
    var incomingInFront by mutableStateOf(false)
        internal set

    // Latest measured geometry in root-local px (untransformed), updated via LayoutCoordinates without recomposition.
    private var rootCoords: LayoutCoordinates? = null
    private var slotCoords: LayoutCoordinates? = null
    private var stageCoords: LayoutCoordinates? = null
    internal var slotPx: Rect? = null
    internal var stagePx: Rect? = null
    internal var viewportWidthPx: Float = 0f
    internal var density: Float = 1f
    internal var portrait: Boolean = false
    internal var activeArrangement: MixScene.Arrangement = MixScene.Arrangement.Pair

    internal var finishedGeneration: Long = -1L
    internal var lastClock: Double? = null
    internal var lastFrameNanos: Long = 0L
    internal var infoLanded: Boolean = false
    internal var lyricsLanded: Boolean = false

    internal fun updateRoot(coords: LayoutCoordinates) {
        if (!coords.isAttached) return
        rootCoords = coords
        viewportWidthPx = coords.size.width.toFloat()
        recomputeSlotRect()
        recomputeStageRect()
    }

    internal fun updateSlot(coords: LayoutCoordinates) {
        if (!coords.isAttached) return
        slotCoords = coords
        recomputeSlotRect()
    }

    internal fun updateStage(coords: LayoutCoordinates) {
        if (!coords.isAttached) return
        stageCoords = coords
        recomputeStageRect()
    }

    private fun recomputeSlotRect() {
        val root = rootCoords?.takeIf { it.isAttached } ?: return
        val slot = slotCoords?.takeIf { it.isAttached } ?: return
        slotPx = root.localBoundingBoxOf(slot, clipBounds = false)
    }

    private fun recomputeStageRect() {
        val root = rootCoords?.takeIf { it.isAttached } ?: return
        val stage = stageCoords?.takeIf { it.isAttached } ?: return
        stagePx = root.localBoundingBoxOf(stage, clipBounds = false)
    }

    internal fun computeLayoutSnapshot(): MixLayoutSnapshot? {
        val slot = slotPx ?: return null
        val stage = stagePx ?: return null
        val vw = viewportWidthPx
        val d = density
        if (d <= 0f || vw <= 0f || slot.width <= 0f || slot.height <= 0f || stage.width <= 0f || stage.height <= 0f) {
            return null
        }
        val inv = 1.0 / d.toDouble()
        val slotDp = MixScene.Box(
            x = slot.left * inv,
            y = slot.top * inv,
            width = slot.width * inv,
            height = slot.height * inv
        )
        val stageDp = MixScene.Box(
            x = stage.left * inv,
            y = stage.top * inv,
            width = stage.width * inv,
            height = stage.height * inv
        )
        val vwDp = vw * inv
        val layout = MixScene.arrange(activeArrangement, portrait, stageDp, vwDp)
        return MixLayoutSnapshot(slotDp, stageDp, vwDp, layout, d, portrait, activeArrangement)
    }

    internal fun stepSceneFrame(
        frameNanos: Long,
        durationSec: Double,
        estimateSec: Double,
        desc: MixScene.MixDescription,
        fallbackSnapshot: MixLayoutSnapshot
    ): Double {
        val dt = if (lastFrameNanos == 0L) {
            0.0
        } else {
            ((frameNanos - lastFrameNanos) / 1_000_000_000.0).coerceIn(0.0, 0.1)
        }
        lastFrameNanos = frameNanos

        val liveSnapshot = computeLayoutSnapshot()
        if (liveSnapshot != null && liveSnapshot != layoutSnapshot) {
            layoutSnapshot = liveSnapshot
        }
        val geom = layoutSnapshot ?: fallbackSnapshot

        val t = MixScene.stepClock(lastClock, estimateSec, durationSec, dt)
        lastClock = t

        beamsPhase += dt.toFloat()
        val state = MixScene.frameFor(
            geom.arrangement,
            geom.portrait,
            t,
            durationSec,
            geom.slotDp,
            geom.stageDp,
            geom.viewportWidthDp
        )
        val nextFront = MixScene.incomingInFront(geom.arrangement, state.outgoingGain, state.incomingGain)
        if (incomingInFront != nextFront) {
            incomingInFront = nextFront
        }
        frameState = state

        if (desc.countdown) {
            val formatted = MixScene.seconds(durationSec - t)
            if (countdownSeconds != formatted) {
                countdownSeconds = formatted
            }
        }

        val grow = MixScene.grow(t, durationSec)
        // Snap the landing frame to the exact measured slot (grow == 1): the handoff
        // (restoreImmediate) runs right after this frame, so the last drawn incoming
        // cover must already match the real slot pixel-for-pixel to avoid a jump.
        if (grow >= MixScene.lyricsLand || t >= durationSec) {
            frameState = frameState?.copy(incoming = geom.slotDp, incomingOpacity = 1.0)
        }
        if (!infoLanded && grow >= MixScene.infoLands) {
            infoLanded = true
            infoHidden = false
        }
        if (infoLanded && infoAlpha < 1f) {
            val step = if (dt > 0.0) (dt / MixInfoReturnSec).toFloat() else 0.06f
            infoAlpha = (infoAlpha + step).coerceAtMost(1f)
        }

        if (!lyricsLanded && grow >= MixScene.lyricsLand) {
            lyricsLanded = true
            lyricsHidden = false
        }
        if (lyricsLanded && lyricsAlpha < 1f) {
            val step = if (dt > 0.0) (dt / MixLyricsReturnSec).toFloat() else 0.05f
            lyricsAlpha = (lyricsAlpha + step).coerceAtMost(1f)
        }

        return t
    }

    internal fun restoreImmediate() {
        renderedScene = null
        description = null
        layoutSnapshot = null
        frameState = null
        overlayAlpha = 0f
        coverAlpha = 1f
        infoAlpha = 1f
        lyricsAlpha = 1f
        coverHidden = false
        infoHidden = false
        lyricsHidden = false
        a11yAnnouncement = ""
        incomingInFront = false
        lastClock = null
        lastFrameNanos = 0L
        infoLanded = false
        lyricsLanded = false
    }
}

/**
 * Disables pointer input, focus, and semantics on a hidden player element while the mix overlay
 * covers it so hidden controls cannot be tapped or announced.
 */
internal fun Modifier.hiddenForMix(hidden: Boolean): Modifier = if (!hidden) {
    this
} else {
    this
        .clearAndSetSemantics {}
        .focusProperties { canFocus = false }
        .pointerInput(Unit) {
            awaitPointerEventScope {
                while (true) {
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    event.changes.forEach { it.consume() }
                }
            }
        }
}

/**
 * Remembers and drives a [MixCrossSceneController] for the active [MixSceneStart].
 *
 * Present only when [scene] is non-null, [MixScene.presents] holds for its duration,
 * [effects] is true, [reduced] is false, and [blocked] (Scenes style, video mode, etc.) is false.
 */
@Composable
internal fun rememberMixCrossSceneController(
    scene: MixSceneStart?,
    currentSongId: String?,
    portrait: Boolean,
    effects: Boolean,
    reduced: Boolean,
    blocked: Boolean,
    arrangement: MixScene.Arrangement = MixScene.Arrangement.Pair
): MixCrossSceneController {
    val controller = remember { MixCrossSceneController() }
    val density = LocalDensity.current.density
    val context = LocalContext.current
    val latestSongId by rememberUpdatedState(currentSongId)
    val latestArrangement by rememberUpdatedState(arrangement)

    controller.density = density
    controller.portrait = portrait

    val eligible = scene != null &&
        MixScene.presents(scene.durationSec) &&
        effects &&
        !reduced &&
        !blocked &&
        scene.generation != controller.finishedGeneration
    val activeScene = if (eligible) scene else null

    // Resolve rail palette colours from CoverPalette's LRU cache (neutral white fallback until ready).
    LaunchedEffect(activeScene?.generation) {
        val current = activeScene ?: return@LaunchedEffect
        controller.outgoingRailColor = liftRailColor(null)
        controller.incomingRailColor = liftRailColor(null)
        val outRgb = runCatching { CoverPalette.dominant(context, current.outgoing.artwork) }.getOrNull()
        controller.outgoingRailColor = liftRailColor(outRgb)
        val inRgb = runCatching { CoverPalette.dominant(context, current.incoming.artwork) }.getOrNull()
        controller.incomingRailColor = liftRailColor(inRgb)
    }

    LaunchedEffect(activeScene?.generation, effects, reduced) {
        val current = activeScene
        if (current == null) {
            val rendered = controller.renderedScene
            if (rendered == null) {
                controller.restoreImmediate()
                return@LaunchedEffect
            }
            controller.finishedGeneration = rendered.generation
            if (!effects || reduced) {
                controller.restoreImmediate()
                return@LaunchedEffect
            }

            // If the store cleared while the visual clock is already in the exit and the incoming
            // song is playing, finish stepping to d and drop the overlay with no fade.
            val d = rendered.durationSec
            val lastT = controller.lastClock
            val inExit = lastT != null && lastT >= d - MixScene.phaseSeconds(d)
            val fallbackGeom = controller.layoutSnapshot ?: controller.computeLayoutSnapshot()
            val desc = controller.description
            if (inExit && latestSongId == rendered.incoming.mediaId && fallbackGeom != null && desc != null) {
                var abortedMidTail = false
                while (isActive) {
                    if (latestSongId != rendered.incoming.mediaId) {
                        abortedMidTail = true
                        break
                    }
                    val landed = withFrameNanos { frameNanos ->
                        val t = controller.stepSceneFrame(frameNanos, d, d, desc, fallbackGeom)
                        t >= d
                    }
                    if (landed) {
                        controller.restoreImmediate()
                        return@LaunchedEffect
                    }
                }
                if (!abortedMidTail) return@LaunchedEffect
            }

            controller.coverHidden = false
            controller.infoHidden = false
            controller.lyricsHidden = false
            controller.a11yAnnouncement = ""
            val startOverlay = controller.overlayAlpha
            val startCover = controller.coverAlpha
            val startInfo = controller.infoAlpha
            val startLyrics = controller.lyricsAlpha
            var startNanos = 0L
            while (isActive) {
                val done = withFrameNanos { frameNanos ->
                    if (startNanos == 0L) startNanos = frameNanos
                    val elapsedMs = (frameNanos - startNanos) / 1_000_000.0
                    val u = (elapsedMs / MixAbortFadeMs).coerceIn(0.0, 1.0).toFloat()
                    controller.overlayAlpha = startOverlay * (1f - u)
                    controller.coverAlpha = startCover + (1f - startCover) * u
                    controller.infoAlpha = startInfo + (1f - startInfo) * u
                    controller.lyricsAlpha = startLyrics + (1f - startLyrics) * u
                    u >= 1f
                }
                if (done) break
            }
            controller.restoreImmediate()
            return@LaunchedEffect
        }

        // Never start a scene mid-mix once the enter phase has passed (e.g. opening player or switching views).
        if (controller.renderedScene?.generation != current.generation) {
            val initialEstimate = current.elapsedSec(SystemClock.elapsedRealtime())
            if (initialEstimate > MixScene.phaseSeconds(current.durationSec)) {
                controller.finishedGeneration = current.generation
                controller.restoreImmediate()
                return@LaunchedEffect
            }
        }

        // Lock the arrangement for the whole mix so preference changes never jump mid-transition.
        controller.activeArrangement = latestArrangement
        controller.incomingInFront = false

        // Wait until slot and stage have been measured.
        var snapshot = controller.computeLayoutSnapshot()
        while (isActive && snapshot == null) {
            withFrameNanos {
                snapshot = controller.computeLayoutSnapshot()
            }
        }
        val initialSnapshot = snapshot ?: return@LaunchedEffect

        val d = current.durationSec
        val desc = MixScene.describe(
            mode = current.mode,
            durationSec = d,
            planKind = current.planKind,
            outgoing = MixDescribeTrack(current.outgoing.bpm, current.outgoing.camelot),
            incoming = MixDescribeTrack(current.incoming.bpm, current.incoming.camelot)
        )
        controller.description = desc
        controller.layoutSnapshot = initialSnapshot
        controller.renderedScene = current
        controller.overlayAlpha = 1f
        controller.coverAlpha = 0f
        controller.infoAlpha = 0f
        controller.lyricsAlpha = 0f
        controller.coverHidden = true
        controller.infoHidden = true
        controller.lyricsHidden = true
        controller.beamsPhase = 0f
        controller.countdownSeconds = MixScene.seconds(d)
        controller.lastClock = null
        controller.lastFrameNanos = 0L
        controller.infoLanded = false
        controller.lyricsLanded = false

        while (isActive) {
            val landed = withFrameNanos { frameNanos ->
                val estimate = current.elapsedSec(SystemClock.elapsedRealtime())
                val t = controller.stepSceneFrame(frameNanos, d, estimate, desc, initialSnapshot)
                t >= d && estimate >= d
            }
            if (landed) {
                // Landing at t == d: drop the overlay with no fade; real cover already shows the new song.
                controller.finishedGeneration = current.generation
                controller.restoreImmediate()
                break
            }
        }
    }

    return controller
}

/**
 * Full-screen dark veil and four slow drifting light beams for the «Cruce» scene.
 * Place above [AmbientBackground] and below the player header/transport chrome so controls stay crisp.
 */
@Composable
internal fun MixCrossSceneBackdrop(
    controller: MixCrossSceneController,
    modifier: Modifier = Modifier
) {
    if (controller.renderedScene == null) return
    Box(
        modifier
            .fillMaxSize()
            .clearAndSetSemantics {}
            .drawBehind {
                val state = controller.frameState ?: return@drawBehind
                val intensity = (state.beams * controller.overlayAlpha).toFloat().coerceIn(0f, 1f)
                if (intensity <= 0.001f) return@drawBehind

                val veilAlpha = (MixScene.veilOpacity * intensity).toFloat().coerceIn(0f, 1f)
                drawRect(Color.Black.copy(alpha = veilAlpha))

                val beamPeakAlpha = (MixScene.beamAlpha * intensity).toFloat().coerceIn(0f, 1f)
                if (beamPeakAlpha <= 0.001f) return@drawBehind

                val phase = controller.beamsPhase
                val w = size.width
                val h = size.height
                val beamWidth = w * 0.44f
                val beamHeight = h * 1.5f
                val topY = -h * 0.25f

                for (spec in BeamSpecs) {
                    val wave = sin(phase * spec.speed + spec.offset)
                    val angleDeg = spec.baseAngleDeg + wave * spec.angleSwingDeg
                    val shiftX = wave * w * spec.driftShare
                    val leftX = w * spec.anchorX + shiftX - beamWidth * 0.5f
                    val pivot = Offset(leftX + beamWidth * 0.5f, topY + beamHeight * 0.5f)
                    val beamBrush = Brush.horizontalGradient(
                        0.0f to Color.Transparent,
                        0.5f to Color.White.copy(alpha = beamPeakAlpha),
                        1.0f to Color.Transparent,
                        startX = leftX,
                        endX = leftX + beamWidth
                    )
                    rotate(degrees = angleDeg, pivot = pivot) {
                        drawRect(
                            brush = beamBrush,
                            topLeft = Offset(leftX, topY),
                            size = Size(beamWidth, beamHeight)
                        )
                    }
                }
            }
    )
}

/**
 * «Cruce» mix scene overlay: two deck covers moved purely via [Modifier.graphicsLayer],
 * single-line captions under each cover, and the crossfader bridge.
 */
@Composable
internal fun MixCrossScene(
    controller: MixCrossSceneController,
    modifier: Modifier = Modifier,
    includeBackdrop: Boolean = false,
    coverBackground: Color = OpenfyTheme.colors.surface
) {
    // Persistent live-region node so screen readers observe text changes after mount.
    Box(
        Modifier
            .size(1.dp)
            .semantics {
                liveRegion = LiveRegionMode.Polite
                contentDescription = controller.a11yAnnouncement
            }
    )

    val scene = controller.renderedScene ?: return
    val geom = controller.layoutSnapshot ?: return
    val desc = controller.description ?: return
    val strings = LocalStrings.current

    val labelText = remember(desc.label, strings) {
        strings.t(if (desc.label == "automix") "player.mix.labelAutomix" else "player.mix.labelCrossfade")
    }
    val noteText = remember(desc.note, strings) {
        formatMixNote(desc.note, strings)
    }
    val staticFigureText = remember(desc.figure, strings) {
        formatMixStaticFigure(desc.figure, strings)
    }
    val a11yText = remember(scene.generation, desc, noteText, staticFigureText, strings) {
        val modeText = strings.t(if (desc.label == "automix") "player.mix.modeAutomix" else "player.mix.modeCrossfade")
        val figureForA11y = if (desc.countdown) {
            strings.t("player.mix.a11ySeconds", "seconds" to MixScene.seconds(scene.durationSec))
        } else {
            staticFigureText
        }
        strings.t("player.mix.a11y", "mode" to modeText, "figure" to figureForA11y, "note" to noteText)
    }

    LaunchedEffect(scene.generation, a11yText) {
        controller.a11yAnnouncement = ""
        withFrameNanos { }
        controller.a11yAnnouncement = a11yText
        delay(1000L)
        controller.a11yAnnouncement = ""
    }

    val baseWidthDp = max(1.0, geom.slotDp.width)
    val baseHeightDp = max(1.0, geom.slotDp.height)
    val coverShape = RoundedCornerShape(Radii.player)
    val roleOutText = remember(geom.layout.showRoles, strings) {
        if (geom.layout.showRoles) strings.t("player.mix.roleOut") else null
    }
    val roleInText = remember(geom.layout.showRoles, strings) {
        if (geom.layout.showRoles) strings.t("player.mix.roleIn") else null
    }
    val titleMaxLines = if (geom.arrangement == MixScene.Arrangement.Diagonal) 2 else 1
    val incomingFront = geom.arrangement != MixScene.Arrangement.Diagonal || controller.incomingInFront
    val outgoingZ = if (incomingFront) 1f else 2f
    val incomingZ = if (incomingFront) 2f else 1f
    val bridgePadDp = if (geom.arrangement == MixScene.Arrangement.Pair && !geom.portrait) 12.0 else 0.0
    val bridgeWidthDp = max(40.0, geom.layout.bridge.width - bridgePadDp * 2.0)
    val bridgeHeightDp = max(1.0, geom.layout.bridge.height)
    val bridgeMetrics = mixBridgeMetrics(
        bridgeWidthDp = bridgeWidthDp,
        bridgeHeightDp = bridgeHeightDp,
        portrait = geom.portrait,
        longFigure = !desc.countdown && staticFigureText.length >= 10
    )

    Box(modifier.fillMaxSize()) {
        if (includeBackdrop) {
            MixCrossSceneBackdrop(controller, Modifier.matchParentSize())
        }

        // Outgoing cover (fixed base size, animated via graphicsLayer only).
        Cover(
            source = scene.outgoing.artwork,
            modifier = Modifier
                .align(Alignment.TopStart)
                .zIndex(outgoingZ)
                .requiredSize(baseWidthDp.dp, baseHeightDp.dp)
                .graphicsLayer {
                    val state = controller.frameState
                    if (state == null) {
                        alpha = 0f
                        return@graphicsLayer
                    }
                    transformOrigin = TransformOrigin(0f, 0f)
                    val d = geom.density
                    translationX = (state.outgoing.x * d).toFloat()
                    translationY = (state.outgoing.y * d).toFloat()
                    scaleX = (state.outgoing.width / baseWidthDp).toFloat()
                    scaleY = (state.outgoing.height / baseHeightDp).toFloat()
                    alpha = (state.outgoingOpacity * controller.overlayAlpha).toFloat().coerceIn(0f, 1f)
                }
                .clip(coverShape)
                .clearAndSetSemantics {},
            sizePx = 1024,
            background = coverBackground
        )

        // Incoming cover (fixed base size, animated via graphicsLayer only).
        Cover(
            source = scene.incoming.artwork,
            modifier = Modifier
                .align(Alignment.TopStart)
                .zIndex(incomingZ)
                .requiredSize(baseWidthDp.dp, baseHeightDp.dp)
                .graphicsLayer {
                    val state = controller.frameState
                    if (state == null) {
                        alpha = 0f
                        return@graphicsLayer
                    }
                    transformOrigin = TransformOrigin(0f, 0f)
                    val d = geom.density
                    translationX = (state.incoming.x * d).toFloat()
                    translationY = (state.incoming.y * d).toFloat()
                    scaleX = (state.incoming.width / baseWidthDp).toFloat()
                    scaleY = (state.incoming.height / baseHeightDp).toFloat()
                    alpha = (state.incomingOpacity * controller.overlayAlpha).toFloat().coerceIn(0f, 1f)
                }
                .clip(coverShape)
                .clearAndSetSemantics {},
            sizePx = 1024,
            background = coverBackground
        )

        // Outgoing caption in its contract box.
        val leftCap = geom.layout.leftCaption
        if (leftCap.width > 0.0 && leftCap.height > 0.0) {
            MixCoverCaption(
                title = scene.outgoing.title,
                artist = scene.outgoing.artist,
                role = roleOutText,
                align = geom.layout.leftCaptionAlign,
                titleMaxLines = titleMaxLines,
                portrait = geom.portrait,
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .zIndex(3f)
                    .requiredSize(leftCap.width.dp, leftCap.height.dp)
                    .graphicsLayer {
                        val state = controller.frameState
                        if (state == null) {
                            alpha = 0f
                            return@graphicsLayer
                        }
                        transformOrigin = TransformOrigin(0f, 0f)
                        val d = geom.density
                        translationX = (leftCap.x * d).toFloat()
                        translationY = (leftCap.y * d).toFloat()
                        alpha = (state.captions * (0.65 + 0.35 * state.outgoingGain) * controller.overlayAlpha)
                            .toFloat()
                            .coerceIn(0f, 1f)
                    }
                    .clearAndSetSemantics {}
            )
        }

        // Incoming caption in its contract box.
        val rightCap = geom.layout.rightCaption
        if (rightCap.width > 0.0 && rightCap.height > 0.0) {
            MixCoverCaption(
                title = scene.incoming.title,
                artist = scene.incoming.artist,
                role = roleInText,
                align = geom.layout.rightCaptionAlign,
                titleMaxLines = titleMaxLines,
                portrait = geom.portrait,
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .zIndex(3f)
                    .requiredSize(rightCap.width.dp, rightCap.height.dp)
                    .graphicsLayer {
                        val state = controller.frameState
                        if (state == null) {
                            alpha = 0f
                            return@graphicsLayer
                        }
                        transformOrigin = TransformOrigin(0f, 0f)
                        val d = geom.density
                        translationX = (rightCap.x * d).toFloat()
                        translationY = (rightCap.y * d).toFloat()
                        alpha = (state.captions * (0.65 + 0.35 * state.incomingGain) * controller.overlayAlpha)
                            .toFloat()
                            .coerceIn(0f, 1f)
                    }
                    .clearAndSetSemantics {}
            )
        }

        // Crossfader bridge positioned inside layout.bridge.
        val bridgeX = geom.layout.bridge.x + bridgePadDp
        val bridgeY = geom.layout.bridge.y
        Column(
            modifier = Modifier
                .align(Alignment.TopStart)
                .zIndex(3f)
                .requiredSize(bridgeWidthDp.dp, bridgeHeightDp.dp)
                .graphicsLayer {
                    val state = controller.frameState
                    if (state == null) {
                        alpha = 0f
                        return@graphicsLayer
                    }
                    transformOrigin = TransformOrigin(0f, 0f)
                    val d = geom.density
                    translationX = (bridgeX * d).toFloat()
                    translationY = (bridgeY * d).toFloat()
                    alpha = (state.captions * controller.overlayAlpha).toFloat().coerceIn(0f, 1f)
                }
                .clearAndSetSemantics {},
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center
        ) {
            Text(
                text = labelText,
                color = MixLabelColor,
                fontSize = bridgeMetrics.labelFontSp.sp,
                lineHeight = bridgeMetrics.labelLineHeightSp.sp,
                fontWeight = FontWeight.Bold,
                letterSpacing = 2.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.Center
            )
            Spacer(Modifier.height(bridgeMetrics.railGapDp.dp))
            MixCrossfaderRail(
                controller = controller,
                compact = bridgeMetrics.compactRail,
                modifier = Modifier
                    .fillMaxWidth()
                    .height(bridgeMetrics.railHeightDp.dp)
            )
            Spacer(Modifier.height(bridgeMetrics.railGapDp.dp))
            MixBridgeFigure(
                controller = controller,
                countdown = desc.countdown,
                staticText = staticFigureText,
                fontSp = bridgeMetrics.figureFontSp,
                lineHeightSp = bridgeMetrics.figureLineHeightSp,
                strings = strings
            )
            Spacer(Modifier.height(bridgeMetrics.noteGapDp.dp))
            Text(
                text = noteText,
                color = MixNoteColor,
                fontSize = bridgeMetrics.noteFontSp.sp,
                lineHeight = bridgeMetrics.noteLineHeightSp.sp,
                fontWeight = FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.Center
            )
        }
    }
}

@Composable
private fun MixCoverCaption(
    title: String,
    artist: String,
    role: String?,
    align: MixScene.CaptionAlign,
    titleMaxLines: Int,
    portrait: Boolean,
    modifier: Modifier = Modifier
) {
    val horizontalAlignment = when (align) {
        MixScene.CaptionAlign.Start -> Alignment.Start
        MixScene.CaptionAlign.Center -> Alignment.CenterHorizontally
        MixScene.CaptionAlign.End -> Alignment.End
    }
    val textAlign = when (align) {
        MixScene.CaptionAlign.Start -> TextAlign.Start
        MixScene.CaptionAlign.Center -> TextAlign.Center
        MixScene.CaptionAlign.End -> TextAlign.End
    }
    Column(
        modifier = modifier,
        horizontalAlignment = horizontalAlignment,
        verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically)
    ) {
        if (role != null) {
            Text(
                text = role,
                color = MixRoleColor,
                fontSize = if (portrait) 11.sp else 12.sp,
                lineHeight = if (portrait) 14.sp else 15.sp,
                fontWeight = FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                textAlign = textAlign,
                modifier = Modifier.fillMaxWidth()
            )
        }
        Text(
            text = title,
            color = Color.White,
            fontSize = if (portrait) 14.sp else 16.sp,
            lineHeight = if (portrait) 18.sp else 20.sp,
            fontWeight = FontWeight.Bold,
            maxLines = titleMaxLines,
            overflow = TextOverflow.Ellipsis,
            textAlign = textAlign,
            modifier = Modifier.fillMaxWidth()
        )
        Text(
            text = artist,
            color = MixCaptionArtistColor,
            fontSize = if (portrait) 12.sp else 13.sp,
            lineHeight = if (portrait) 16.sp else 17.sp,
            fontWeight = FontWeight.Medium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            textAlign = textAlign,
            modifier = Modifier.fillMaxWidth()
        )
    }
}

@Composable
private fun MixCrossfaderRail(
    controller: MixCrossSceneController,
    compact: Boolean,
    modifier: Modifier = Modifier
) {
    Box(
        modifier = modifier.drawBehind {
            val fader = (controller.frameState?.fader ?: 0.0).toFloat().coerceIn(0f, 1f)
            val railHeight = (if (compact) 4.dp else 5.dp).toPx()
            val tickWidth = 2.dp.toPx()
            val tickHeight = minOf((if (compact) 14.dp else 18.dp).toPx(), size.height * 0.72f)
            val capWidth = (if (compact) 10.dp else 14.dp).toPx()
            val capHeight = size.height
            val centerY = size.height * 0.5f

            val railBrush = Brush.horizontalGradient(
                0f to controller.outgoingRailColor.copy(alpha = 0.85f),
                1f to controller.incomingRailColor.copy(alpha = 0.85f),
                startX = 0f,
                endX = size.width
            )
            drawRoundRect(
                brush = railBrush,
                topLeft = Offset(0f, centerY - railHeight * 0.5f),
                size = Size(size.width, railHeight),
                cornerRadius = CornerRadius(railHeight * 0.5f, railHeight * 0.5f)
            )

            val tickRadius = CornerRadius(tickWidth * 0.5f, tickWidth * 0.5f)
            drawRoundRect(
                color = MixTickColor,
                topLeft = Offset(0f, centerY - tickHeight * 0.5f),
                size = Size(tickWidth, tickHeight),
                cornerRadius = tickRadius
            )
            drawRoundRect(
                color = MixTickColor,
                topLeft = Offset(size.width - tickWidth, centerY - tickHeight * 0.5f),
                size = Size(tickWidth, tickHeight),
                cornerRadius = tickRadius
            )

            val capX = fader * (size.width - capWidth).coerceAtLeast(0f)
            val capRadius = CornerRadius(4.dp.toPx(), 4.dp.toPx())
            drawRoundRect(
                color = Color.White,
                topLeft = Offset(capX, 0f),
                size = Size(capWidth, capHeight),
                cornerRadius = capRadius
            )
            drawRoundRect(
                color = MixCapBorderColor,
                topLeft = Offset(capX, 0f),
                size = Size(capWidth, capHeight),
                cornerRadius = capRadius,
                style = Stroke(width = 1.dp.toPx())
            )
            val grooveW = (capWidth * 0.55f).coerceAtLeast(4.dp.toPx())
            val grooveH = 2.dp.toPx()
            drawRoundRect(
                color = MixCapGrooveColor,
                topLeft = Offset(capX + (capWidth - grooveW) * 0.5f, centerY - grooveH * 0.5f),
                size = Size(grooveW, grooveH),
                cornerRadius = CornerRadius(1.dp.toPx(), 1.dp.toPx())
            )
        }
    )
}

@Composable
private fun MixBridgeFigure(
    controller: MixCrossSceneController,
    countdown: Boolean,
    staticText: String,
    fontSp: Float,
    lineHeightSp: Float,
    strings: OpenfyStrings
) {
    val text = if (countdown) {
        strings.t("player.mix.seconds", "seconds" to controller.countdownSeconds)
    } else {
        staticText
    }
    Text(
        text = text,
        color = Color.White,
        fontSize = fontSp.sp,
        lineHeight = lineHeightSp.sp,
        fontWeight = FontWeight.Bold,
        letterSpacing = (-0.5).sp,
        style = TextStyle(fontFeatureSettings = "tnum"),
        maxLines = 1,
        softWrap = false,
        overflow = TextOverflow.Ellipsis,
        textAlign = TextAlign.Center
    )
}

private fun formatMixStaticFigure(figure: MixScene.MixFigure, strings: OpenfyStrings): String {
    if (figure.kind == "bpm") {
        val from = figure.from
        val to = figure.to
        if (from != null && to != null) {
            return if (from == to) {
                strings.t("player.mix.bpm", "bpm" to to)
            } else {
                strings.t("player.mix.bpmChange", "from" to from, "to" to to)
            }
        }
    }
    return ""
}

private fun formatMixNote(note: MixScene.MixNote, strings: OpenfyStrings): String = when (note.kind) {
    "automix" -> strings.t("player.mix.noteAutomix")
    "crossfade" -> strings.t("player.mix.noteCrossfade")
    "tempoSync" -> strings.t("player.mix.tempoSync")
    "key" -> strings.t("player.mix.key", "key" to (note.key ?: ""))
    "keyChange" -> strings.t("player.mix.keyChange", "from" to (note.from ?: ""), "to" to (note.to ?: ""))
    else -> strings.t("player.mix.noteCrossfade")
}

/** Lifts an ARGB palette colour 35 % toward white so the crossfader rail reads on the dark stage. */
private fun liftRailColor(argb: Int?): Color {
    val base = argb ?: 0xFFFFFFFF.toInt()
    val r = (base ushr 16) and 0xFF
    val g = (base ushr 8) and 0xFF
    val b = base and 0xFF
    fun lift(channel: Int): Int = (channel + (255 - channel) * 0.35).roundToInt().coerceIn(0, 255)
    return Color(lift(r), lift(g), lift(b), 255)
}

private data class MixBeamSpec(
    val anchorX: Float,
    val baseAngleDeg: Float,
    val angleSwingDeg: Float,
    val driftShare: Float,
    val speed: Float,
    val offset: Float
)

private val BeamSpecs = listOf(
    MixBeamSpec(anchorX = 0.14f, baseAngleDeg = -14f, angleSwingDeg = 3.0f, driftShare = 0.04f, speed = (2.0 * PI / 14.0).toFloat(), offset = 0.0f),
    MixBeamSpec(anchorX = 0.38f, baseAngleDeg = 10f, angleSwingDeg = 3.0f, driftShare = -0.04f, speed = (2.0 * PI / 17.0).toFloat(), offset = 1.4f),
    MixBeamSpec(anchorX = 0.64f, baseAngleDeg = -12f, angleSwingDeg = 2.8f, driftShare = 0.035f, speed = (2.0 * PI / 15.0).toFloat(), offset = 2.9f),
    MixBeamSpec(anchorX = 0.86f, baseAngleDeg = 16f, angleSwingDeg = 3.2f, driftShare = -0.035f, speed = (2.0 * PI / 19.0).toFloat(), offset = 4.3f)
)

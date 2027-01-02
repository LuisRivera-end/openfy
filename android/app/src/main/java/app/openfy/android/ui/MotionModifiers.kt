package app.openfy.android.ui

import android.os.Build
import android.view.Choreographer
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.compose.animation.core.Animatable
import androidx.compose.runtime.withFrameNanos
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEvent
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerId
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.node.CompositionLocalConsumerModifierNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.LayoutModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.PointerInputModifierNode
import androidx.compose.ui.node.currentValueOf
import androidx.compose.ui.node.invalidateDraw
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.platform.LocalViewConfiguration
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

internal object MotionHaptics {
    fun tick(view: View, config: MotionUiConfig) {
        if (!config.hapticsActive) return
        view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
    }

    fun confirm(view: View, config: MotionUiConfig) {
        if (!config.hapticsActive) return
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            HapticFeedbackConstants.CONFIRM
        } else {
            HapticFeedbackConstants.VIRTUAL_KEY
        }
        view.performHapticFeedback(code)
    }

    fun longPress(view: View, config: MotionUiConfig) {
        if (!config.hapticsActive) return
        view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
    }

    fun threshold(view: View, config: MotionUiConfig) {
        if (!config.hapticsActive) return
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            HapticFeedbackConstants.GESTURE_THRESHOLD_ACTIVATE
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            HapticFeedbackConstants.CONFIRM
        } else {
            HapticFeedbackConstants.VIRTUAL_KEY
        }
        view.performHapticFeedback(code)
    }
}

internal enum class MotionPressTier(val targetScale: Float) {
    Card(0.97f),
    Row(0.985f),
    PrimaryFab(0.90f)
}

internal fun Modifier.motionPressScale(
    tier: MotionPressTier = MotionPressTier.Card,
    enabled: Boolean = true,
    squircleInMaterial: Boolean = false
): Modifier = this.then(
    MotionPressScaleElement(
        targetScale = tier.targetScale,
        enabled = enabled,
        squircleInMaterial = squircleInMaterial
    )
)

private data class MotionPressScaleElement(
    private val targetScale: Float,
    private val enabled: Boolean,
    private val squircleInMaterial: Boolean
) : ModifierNodeElement<MotionPressScaleNode>() {
    override fun create(): MotionPressScaleNode = MotionPressScaleNode(
        targetScale = targetScale,
        enabled = enabled,
        squircleInMaterial = squircleInMaterial
    )

    override fun update(node: MotionPressScaleNode) {
        node.updateParams(targetScale, enabled, squircleInMaterial)
    }

    override fun InspectorInfo.inspectableProperties() {
        name = "motionPressScale"
        properties["targetScale"] = targetScale
        properties["enabled"] = enabled
        properties["squircleInMaterial"] = squircleInMaterial
    }
}

internal fun exceedsPressSlop(down: Offset, position: Offset, touchSlop: Float): Boolean =
    (position - down).getDistanceSquared() > touchSlop * touchSlop

private class MotionPressScaleNode(
    private var targetScale: Float,
    private var enabled: Boolean,
    private var squircleInMaterial: Boolean
) : Modifier.Node(),
    CompositionLocalConsumerModifierNode,
    LayoutModifierNode,
    PointerInputModifierNode {

    private val pressProgress = Animatable(0f)
    private var pressJob: Job? = null
    private var pressedPointer: PointerId? = null
    private var downPosition = Offset.Zero

    private val morphShape = object : Shape {
        override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
            val p = pressProgress.value.coerceIn(0f, 1f)
            val circleRadius = size.minDimension / 2f
            val squircleRadius = with(density) { 18.dp.toPx() }.coerceAtMost(circleRadius)
            val radius = circleRadius + (squircleRadius - circleRadius) * p
            return Outline.Rounded(RoundRect(0f, 0f, size.width, size.height, CornerRadius(radius, radius)))
        }
    }

    fun updateParams(targetScale: Float, enabled: Boolean, squircleInMaterial: Boolean) {
        this.targetScale = targetScale
        this.enabled = enabled
        this.squircleInMaterial = squircleInMaterial
        if (!enabled) onCancelPointerInput()
    }

    override fun onDetach() {
        pressedPointer = null
        pressJob?.cancel()
        pressJob = null
    }

    private fun animateTo(target: Float, snap: Boolean = false) {
        if (!isAttached) return
        val config = currentValueOf(LocalMotionUiConfig)
        pressJob?.cancel()
        pressJob = coroutineScope.launch {
            if (snap || !config.active) {
                pressProgress.snapTo(0f)
            } else {
                pressProgress.animateTo(target, config.specs.fastSpatial())
            }
        }
    }

    override fun onPointerEvent(pointerEvent: PointerEvent, pass: PointerEventPass, bounds: IntSize) {
        if (pass != PointerEventPass.Initial) return
        if (!enabled) return
        val config = currentValueOf(LocalMotionUiConfig)
        if (!config.active) {
            if (pressedPointer != null || pressProgress.value != 0f) {
                pressedPointer = null
                animateTo(0f)
            }
            return
        }
        val pointer = pressedPointer
        if (pointer == null) {
            val down = pointerEvent.changes.firstOrNull { it.pressed && !it.previousPressed } ?: return
            if (pointerEvent.changes.any { it.previousPressed }) return
            pressedPointer = down.id
            downPosition = down.position
            animateTo(1f)
            return
        }

        val change = pointerEvent.changes.firstOrNull { it.id == pointer }
        if (change == null || !change.pressed) {
            onCancelPointerInput()
        } else if (exceedsPressSlop(downPosition, change.position, currentValueOf(LocalViewConfiguration).touchSlop)) {
            // Reset on this move, before a parent drag recognizer consumes it in Main.
            pressedPointer = null
            animateTo(0f, snap = true)
        }
    }

    override fun onCancelPointerInput() {
        if (pressedPointer != null) {
            pressedPointer = null
            animateTo(0f)
        }
    }

    override fun MeasureScope.measure(measurable: Measurable, constraints: Constraints): MeasureResult {
        val placeable = measurable.measure(constraints)
        val applySquircle = squircleInMaterial && currentValueOf(LocalOpenfyMaterial)
        return layout(placeable.width, placeable.height) {
            placeable.placeWithLayer(0, 0) {
                val p = pressProgress.value
                if (p > 0.0005f) {
                    val scale = 1f + (targetScale - 1f) * p
                    scaleX = scale
                    scaleY = scale
                    if (applySquircle) {
                        shape = morphShape
                        clip = true
                    }
                }
            }
        }
    }
}

/**
 * Drives continuous draw-phase animations via `Choreographer.FrameCallback` instead of
 * `Recomposer` frame awaiters so `compose.waitForIdle()` never hangs while animations run,
 * while still pausing automatically when detached, inactive, or lifecycle exits `STARTED`.
 */
internal class ChoreographerFrameTicker(
    private val onFrame: (dtSeconds: Float) -> Unit
) : Choreographer.FrameCallback, LifecycleEventObserver {
    private var attached = false
    private var wantActive = false
    private var lifecycle: Lifecycle? = null
    private var frameScheduled = false
    private var lastNanos = 0L

    fun onAttach() {
        attached = true
    }

    fun syncLifecycle(ownerLifecycle: Lifecycle, active: Boolean) {
        if (attached && lifecycle === ownerLifecycle && wantActive == active) return
        if (lifecycle !== ownerLifecycle) {
            lifecycle?.removeObserver(this)
            lifecycle = ownerLifecycle
            ownerLifecycle.addObserver(this)
        }
        attached = true
        wantActive = active
        sync()
    }

    fun setActive(active: Boolean) {
        if (wantActive == active) return
        wantActive = active
        sync()
    }

    fun detach() {
        attached = false
        lifecycle?.removeObserver(this)
        lifecycle = null
        stop()
    }

    override fun onStateChanged(source: LifecycleOwner, event: Lifecycle.Event) {
        sync()
    }

    private fun shouldRun(): Boolean =
        attached && wantActive && (lifecycle?.currentState?.isAtLeast(Lifecycle.State.STARTED) == true)

    private fun scheduleNextFrame() {
        if (!frameScheduled && shouldRun()) {
            frameScheduled = true
            Choreographer.getInstance().postFrameCallbackDelayed(this, MotionFrames.waitMs())
        }
    }

    private fun sync() {
        if (shouldRun()) {
            if (!frameScheduled) {
                lastNanos = 0L
                scheduleNextFrame()
            }
        } else {
            stop()
        }
    }

    private fun stop() {
        if (frameScheduled) {
            Choreographer.getInstance().removeFrameCallback(this)
            frameScheduled = false
        }
        lastNanos = 0L
    }

    override fun doFrame(frameTimeNanos: Long) {
        frameScheduled = false
        if (!shouldRun()) {
            lastNanos = 0L
            return
        }
        if (!MotionFrames.due(frameTimeNanos)) {
            scheduleNextFrame()
            return
        }
        if (lastNanos != 0L) {
            val dt = ((frameTimeNanos - lastNanos) / 1_000_000_000f).coerceAtMost(0.06f)
            onFrame(dt)
        }
        lastNanos = frameTimeNanos
        scheduleNextFrame()
    }
}

/**
 * One ~30 FPS cadence for every continuous animation. Each used to keep its own, so two of them landed on different
 * vsyncs and the whole window was drawn almost 60 times per second. Main thread only.
 */
internal class MotionCadence {
    private var last = 0L

    /** True for every caller in the frames that move: the first one claims the frame and the rest join it. */
    fun due(frameTimeNanos: Long): Boolean {
        val elapsed = frameTimeNanos - last
        if (elapsed == 0L) return true
        if (elapsed in 1 until INTERVAL_NS) return false
        last = frameTimeNanos
        return true
    }

    /** Sleep until shortly before the next frame that moves, instead of waking on every vsync of a 90/120 Hz panel. */
    fun waitMs(nowNanos: Long): Long = ((last + WAIT_NS - nowNanos) / 1_000_000L).coerceIn(0L, WAIT_NS / 1_000_000L)

    private companion object {
        // Slightly under two 60 Hz frames, so vsync jitter never skips one.
        const val INTERVAL_NS = 32_000_000L
        // >15ms spacing keeps Espresso's main-looper lookahead idle.
        const val WAIT_NS = 26_000_000L
    }
}

internal object MotionFrames {
    private val cadence = MotionCadence()
    fun due(frameTimeNanos: Long) = cadence.due(frameTimeNanos)
    fun waitMs() = cadence.waitMs(System.nanoTime())

    /** Suspends until the next shared frame and runs [onFrame] inside it. */
    suspend fun await(onFrame: (frameTimeNanos: Long) -> Unit) {
        delay(waitMs())
        while (!withFrameNanos { time -> due(time).also { if (it) onFrame(time) } }) { /* not this vsync */ }
    }
}

/**
 * Draw-phase shimmer for loading skeletons. Reads animated phase strictly inside `ContentDrawScope`
 * and pauses automatically when lifecycle exits `STARTED` or [active] becomes false.
 */
internal fun Modifier.motionShimmer(
    active: Boolean,
    baseColor: Color,
    highlightColor: Color
): Modifier = if (!active) this else this.then(MotionShimmerElement(active, baseColor, highlightColor))

private data class MotionShimmerElement(
    private val active: Boolean,
    private val baseColor: Color,
    private val highlightColor: Color
) : ModifierNodeElement<MotionShimmerNode>() {
    override fun create(): MotionShimmerNode = MotionShimmerNode(active, baseColor, highlightColor)

    override fun update(node: MotionShimmerNode) {
        node.updateParams(active, baseColor, highlightColor)
    }

    override fun InspectorInfo.inspectableProperties() {
        name = "motionShimmer"
        properties["active"] = active
        properties["baseColor"] = baseColor
        properties["highlightColor"] = highlightColor
    }
}

private class MotionShimmerNode(
    private var active: Boolean,
    private var baseColor: Color,
    private var highlightColor: Color
) : Modifier.Node(),
    CompositionLocalConsumerModifierNode,
    DrawModifierNode {

    private var phase = -0.4f
    private val ticker = ChoreographerFrameTicker { dt ->
        var next = phase + dt * 0.9f
        if (next > 1.4f) next = -0.4f
        phase = next
        invalidateDraw()
    }

    override fun onAttach() {
        ticker.onAttach()
    }

    override fun onDetach() {
        ticker.detach()
    }

    fun updateParams(active: Boolean, baseColor: Color, highlightColor: Color) {
        this.active = active
        this.baseColor = baseColor
        this.highlightColor = highlightColor
        ticker.setActive(active)
        invalidateDraw()
    }

    override fun ContentDrawScope.draw() {
        ticker.syncLifecycle(currentValueOf(LocalLifecycleOwner).lifecycle, active)
        val band = size.width * 0.6f
        val x0 = phase * size.width - band
        val x1 = phase * size.width + band
        drawRect(
            Brush.linearGradient(
                colors = listOf(baseColor, highlightColor, baseColor),
                start = Offset(x0, 0f),
                end = Offset(x1, size.height)
            )
        )
        drawContent()
    }
}

/**
 * Bounded one-shot staggered entrance for the first 6 visible items of a route.
 * Keyed via `rememberSaveable(routeKey, index)` so scroll recycling never replays it.
 */
@Composable
internal fun Modifier.motionStaggeredEntrance(
    index: Int,
    routeKey: String,
    maxAnimatedCount: Int = 6
): Modifier {
    val motion = LocalMotionUiConfig.current
    if (!motion.active || index !in 0 until maxAnimatedCount) return this
    var played by rememberSaveable(routeKey, index) { mutableStateOf(false) }
    if (played) return this
    val progress = remember(routeKey, index) { Animatable(0f) }
    LaunchedEffect(routeKey, index) {
        if (index > 0) delay(index * 28L)
        progress.animateTo(1f, motion.specs.defaultEffects())
        played = true
    }
    return this.graphicsLayer {
        val p = progress.value
        alpha = p
        translationY = (1f - p) * 14.dp.toPx()
    }
}

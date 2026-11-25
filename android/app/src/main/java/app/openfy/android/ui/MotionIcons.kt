package app.openfy.android.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.node.CompositionLocalConsumerModifierNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.currentValueOf
import androidx.compose.ui.node.invalidateDraw
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlin.math.sin

/**
 * Play <-> Pause path morph rendered strictly in Canvas draw phase.
 */
@Composable
internal fun MotionPlayPauseIcon(
    playing: Boolean,
    tint: Color,
    modifier: Modifier = Modifier
) {
    val motion = LocalMotionUiConfig.current
    val progress = animateFloatAsState(
        targetValue = if (playing) 1f else 0f,
        animationSpec = if (motion.active) motion.specs.defaultSpatial() else snap(),
        label = "playPauseMorph"
    )
    val leftPath = remember { Path() }
    val rightPath = remember { Path() }
    Canvas(modifier) {
        val t = progress.value.coerceIn(0f, 1f)
        val w = size.width
        val h = size.height

        fun lerpX(a: Float, b: Float) = (a + (b - a) * t) * w
        fun lerpY(a: Float, b: Float) = (a + (b - a) * t) * h

        // Left half of Play triangle -> Left Pause bar
        leftPath.reset()
        leftPath.moveTo(lerpX(0.24f, 0.22f), lerpY(0.16f, 0.18f))
        leftPath.lineTo(lerpX(0.54f, 0.40f), lerpY(0.33f, 0.18f))
        leftPath.lineTo(lerpX(0.54f, 0.40f), lerpY(0.67f, 0.82f))
        leftPath.lineTo(lerpX(0.24f, 0.22f), lerpY(0.84f, 0.82f))
        leftPath.close()

        // Right half of Play triangle -> Right Pause bar
        rightPath.reset()
        rightPath.moveTo(lerpX(0.54f, 0.60f), lerpY(0.33f, 0.18f))
        rightPath.lineTo(lerpX(0.84f, 0.78f), lerpY(0.50f, 0.18f))
        rightPath.lineTo(lerpX(0.84f, 0.78f), lerpY(0.50f, 0.82f))
        rightPath.lineTo(lerpX(0.54f, 0.60f), lerpY(0.67f, 0.82f))
        rightPath.close()

        drawPath(leftPath, color = tint)
        drawPath(rightPath, color = tint)
    }
}

/**
 * Favorite heart with spring pop (1f -> 1.32f -> 1f), expanding halo ring, and Confirm haptic.
 */
@Composable
internal fun MotionFavoriteIcon(
    favorite: Boolean,
    activeTint: Color,
    inactiveTint: Color,
    contentDescription: String? = null,
    modifier: Modifier = Modifier
) {
    val motion = LocalMotionUiConfig.current
    val view = LocalView.current
    var previous by remember { mutableStateOf(favorite) }
    val scale = remember { Animatable(1f) }
    val halo = remember { Animatable(0f) }

    LaunchedEffect(favorite) {
        if (favorite && !previous) {
            MotionHaptics.confirm(view, motion)
            if (motion.active) {
                launch {
                    scale.snapTo(1f)
                    scale.animateTo(1.32f, motion.specs.fastSpatial())
                    scale.animateTo(1f, motion.specs.defaultSpatial())
                }
                launch {
                    halo.snapTo(0.01f)
                    halo.animateTo(1f, motion.specs.slowEffects())
                    halo.snapTo(0f)
                }
            }
        }
        previous = favorite
    }

    val tint by animateColorAsState(
        targetValue = if (favorite) activeTint else inactiveTint,
        animationSpec = if (motion.active) motion.specs.fastEffects() else snap(),
        label = "favoriteTint"
    )

    Box(
        modifier = modifier.drawBehind {
            val h = halo.value
            if (h > 0.005f) {
                val radius = size.minDimension * (0.42f + h * 0.50f)
                val alpha = ((1f - h) * 0.45f).coerceIn(0f, 1f)
                drawCircle(
                    color = activeTint.copy(alpha = alpha),
                    radius = radius,
                    style = Stroke(width = 2.dp.toPx())
                )
            }
        },
        contentAlignment = Alignment.Center
    ) {
        Icon(
            imageVector = if (favorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
            contentDescription = contentDescription,
            tint = tint,
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer {
                    val s = scale.value
                    scaleX = s
                    scaleY = s
                }
        )
    }
}

/**
 * Draw-phase 3-bar equalizer in `DrawModifierNode`. Collapses cleanly to rest and stops its
 * `Choreographer` frame loop when playback pauses, motion is disabled, or lifecycle exits STARTED.
 */
@Composable
internal fun MotionEqualizer(
    playing: Boolean,
    color: Color,
    modifier: Modifier = Modifier
) {
    val motion = LocalMotionUiConfig.current
    Box(modifier.then(MotionEqualizerElement(playing = playing, activeMotion = motion.active, color = color)))
}

private data class MotionEqualizerElement(
    private val playing: Boolean,
    private val activeMotion: Boolean,
    private val color: Color
) : ModifierNodeElement<MotionEqualizerNode>() {
    override fun create(): MotionEqualizerNode = MotionEqualizerNode(playing, activeMotion, color)

    override fun update(node: MotionEqualizerNode) {
        node.updateParams(playing, activeMotion, color)
    }

    override fun InspectorInfo.inspectableProperties() {
        name = "motionEqualizer"
        properties["playing"] = playing
        properties["activeMotion"] = activeMotion
        properties["color"] = color
    }
}

private class MotionEqualizerNode(
    private var playing: Boolean,
    private var activeMotion: Boolean,
    private var color: Color
) : Modifier.Node(),
    CompositionLocalConsumerModifierNode,
    DrawModifierNode {

    private var phase = 0f
    private val amplitude = Animatable(if (playing && activeMotion) 1f else 0f)
    private var ampJob: Job? = null
    private val ticker = ChoreographerFrameTicker { dt ->
        phase += dt * 7.5f
        invalidateDraw()
    }

    private fun running(): Boolean = playing && activeMotion

    private fun animateAmplitude() {
        if (!isAttached) return
        val config = currentValueOf(LocalMotionUiConfig)
        val target = if (running()) 1f else 0f
        ampJob?.cancel()
        ampJob = coroutineScope.launch {
            if (!config.active) {
                amplitude.snapTo(0f)
            } else {
                val spec = if (target > 0.5f) config.specs.defaultEffects<Float>() else config.specs.fastEffects()
                amplitude.animateTo(target, spec)
            }
        }
    }

    override fun onAttach() {
        ticker.onAttach()
        animateAmplitude()
    }

    override fun onDetach() {
        ampJob?.cancel()
        ampJob = null
        ticker.detach()
    }

    fun updateParams(playing: Boolean, activeMotion: Boolean, color: Color) {
        val wasRunning = running()
        this.playing = playing
        this.activeMotion = activeMotion
        this.color = color
        val isRunning = running()
        ticker.setActive(isRunning)
        if (wasRunning != isRunning) {
            animateAmplitude()
        }
        invalidateDraw()
    }

    override fun ContentDrawScope.draw() {
        ticker.syncLifecycle(currentValueOf(LocalLifecycleOwner).lifecycle, running())
        drawContent()
        val barWidth = (size.width * 0.22f).coerceAtLeast(1.5f)
        val gap = (size.width - barWidth * 3f) / 2f
        val corner = CornerRadius(barWidth / 2f, barWidth / 2f)
        val amp = amplitude.value
        val p = phase
        val ratios = floatArrayOf(
            0.24f + amp * (0.38f + 0.34f * sin(p * 1.1f)),
            0.24f + amp * (0.42f + 0.34f * sin(p * 1.6f + 2.1f)),
            0.24f + amp * (0.36f + 0.34f * sin(p * 1.3f + 4.2f))
        )
        for (i in 0..2) {
            val h = (size.height * ratios[i].coerceIn(0.22f, 1f)).coerceAtLeast(barWidth)
            val x = i * (barWidth + gap)
            drawRoundRect(
                color = color,
                topLeft = Offset(x, size.height - h),
                size = Size(barWidth, h),
                cornerRadius = corner
            )
        }
    }
}

package app.openfy.android.ui

import android.view.View
import androidx.compose.animation.AnimatedVisibilityScope
import androidx.compose.animation.SharedTransitionScope
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationVector1D
import androidx.compose.animation.core.SpringSpec
import androidx.compose.animation.core.spring
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/**
 * Spring physics tokens calibrated to Material 3 Expressive spatial & effects curves
 * using stable `androidx.compose.animation.core.spring()` APIs.
 */
@Immutable
internal object OpenfyMotionSpecs {
    fun <T> fastSpatial(): SpringSpec<T> = spring(dampingRatio = 0.62f, stiffness = 800f)
    fun <T> defaultSpatial(): SpringSpec<T> = spring(dampingRatio = 0.80f, stiffness = 380f)
    fun <T> slowSpatial(): SpringSpec<T> = spring(dampingRatio = 0.82f, stiffness = 220f)
    fun <T> fastEffects(): SpringSpec<T> = spring(dampingRatio = 1.0f, stiffness = 3800f)
    fun <T> defaultEffects(): SpringSpec<T> = spring(dampingRatio = 1.0f, stiffness = 1600f)
    fun <T> slowEffects(): SpringSpec<T> = spring(dampingRatio = 1.0f, stiffness = 800f)
}

internal enum class MotionIndicatorVariant {
    None,
    Liquid,
    Clay,
    Minimal
}

@Immutable
internal data class MotionUiConfig(
    val userEnabled: Boolean,
    val reducedMotion: Boolean,
    val isLiquid: Boolean,
    val style: OpenfyThemeStyle = if (isLiquid) OpenfyThemeStyle.Glass else OpenfyThemeStyle.Plain,
    val specs: OpenfyMotionSpecs = OpenfyMotionSpecs
) {
    val active: Boolean get() = userEnabled && !reducedMotion
    val liquidDropletActive: Boolean get() = active && isLiquid
    val indicatorVariant: MotionIndicatorVariant
        get() = if (!active) {
            MotionIndicatorVariant.None
        } else {
            when {
                isLiquid -> MotionIndicatorVariant.Liquid
                style == OpenfyThemeStyle.Clay -> MotionIndicatorVariant.Clay
                style == OpenfyThemeStyle.Minimal -> MotionIndicatorVariant.Minimal
                else -> MotionIndicatorVariant.None
            }
        }
    val hapticsActive: Boolean get() = active
}

internal val LocalMotionUiConfig = staticCompositionLocalOf {
    MotionUiConfig(userEnabled = true, reducedMotion = false, isLiquid = true, style = OpenfyThemeStyle.Glass)
}

@Composable
internal fun rememberMotionUiConfig(
    userEnabled: Boolean = OpenfyTheme.motionUi,
    reducedMotion: Boolean = LocalReducedMotion.current,
    isLiquid: Boolean = OpenfyTheme.isLiquid,
    style: OpenfyThemeStyle = OpenfyTheme.style
): MotionUiConfig = remember(userEnabled, reducedMotion, isLiquid, style) {
    MotionUiConfig(
        userEnabled = userEnabled,
        reducedMotion = reducedMotion,
        isLiquid = isLiquid,
        style = style
    )
}

internal fun resolveDraggedTabIndex(
    pointerX: Float,
    totalWidth: Float,
    horizontalPaddingPx: Float,
    tabCount: Int,
    layoutDirection: LayoutDirection
): Float {
    if (tabCount <= 1) return 0f
    val usableWidth = (totalWidth - horizontalPaddingPx * 2f).coerceAtLeast(1f)
    val relX = (pointerX - horizontalPaddingPx).coerceIn(0f, usableWidth)
    val rawFraction = if (layoutDirection == LayoutDirection.Rtl) {
        1f - (relX / usableWidth)
    } else {
        relX / usableWidth
    }
    return (rawFraction * tabCount - 0.5f).coerceIn(0f, (tabCount - 1).toFloat())
}

@Composable
internal fun Modifier.motionDockTabDrag(
    enabled: Boolean,
    tab: Int,
    tabCount: Int,
    horizontalPadding: Dp,
    layoutDirection: LayoutDirection,
    position: Animatable<Float, AnimationVector1D>,
    motion: MotionUiConfig,
    view: View,
    scope: CoroutineScope,
    onDraggingChange: (Boolean) -> Unit,
    onSelectTab: (Int) -> Unit,
    dragLift: Animatable<Float, AnimationVector1D>? = null
): Modifier {
    if (!enabled || tabCount <= 1) return this
    val currentTab by rememberUpdatedState(tab)
    val currentMotion by rememberUpdatedState(motion)
    val currentSelectTab by rememberUpdatedState(onSelectTab)
    val currentOnDraggingChange by rememberUpdatedState(onDraggingChange)
    return this.pointerInput(layoutDirection, tabCount, horizontalPadding) {
        var lastTickedTab = currentTab
        val lastIndex = tabCount - 1
        detectHorizontalDragGestures(
            onDragStart = {
                currentOnDraggingChange(true)
                lastTickedTab = currentTab
                dragLift?.let { lift ->
                    scope.launch { lift.animateTo(1f, currentMotion.specs.fastSpatial()) }
                }
            },
            onHorizontalDrag = { change, _ ->
                change.consume()
                val continuousIndex = resolveDraggedTabIndex(
                    pointerX = change.position.x,
                    totalWidth = size.width.toFloat(),
                    horizontalPaddingPx = horizontalPadding.toPx(),
                    tabCount = tabCount,
                    layoutDirection = layoutDirection
                )
                scope.launch { position.snapTo(continuousIndex) }
                val hovered = continuousIndex.roundToInt().coerceIn(0, lastIndex)
                if (hovered != lastTickedTab) {
                    lastTickedTab = hovered
                    MotionHaptics.tick(view, currentMotion)
                }
            },
            onDragEnd = {
                currentOnDraggingChange(false)
                val targetTab = position.value.roundToInt().coerceIn(0, lastIndex)
                currentSelectTab(targetTab)
                dragLift?.let { lift ->
                    scope.launch { lift.animateTo(0f, currentMotion.specs.fastSpatial()) }
                }
                scope.launch { position.animateTo(targetTab.toFloat(), currentMotion.specs.defaultSpatial()) }
            },
            onDragCancel = {
                currentOnDraggingChange(false)
                dragLift?.let { lift ->
                    scope.launch { lift.animateTo(0f, currentMotion.specs.fastSpatial()) }
                }
                scope.launch { position.animateTo(currentTab.toFloat(), currentMotion.specs.defaultSpatial()) }
            }
        )
    }
}

@Immutable
internal class PlayerSharedTransition(
    val scope: SharedTransitionScope,
    val visibility: AnimatedVisibilityScope
)

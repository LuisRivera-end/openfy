package app.openfy.android.ui

import androidx.compose.animation.AnimatedVisibilityScope
import androidx.compose.animation.SharedTransitionScope
import androidx.compose.animation.core.SpringSpec
import androidx.compose.animation.core.spring
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf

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

@Immutable
internal data class MotionUiConfig(
    val userEnabled: Boolean,
    val reducedMotion: Boolean,
    val isLiquid: Boolean,
    val specs: OpenfyMotionSpecs = OpenfyMotionSpecs
) {
    val active: Boolean get() = userEnabled && !reducedMotion
    val liquidDropletActive: Boolean get() = active && isLiquid
    val hapticsActive: Boolean get() = active
}

internal val LocalMotionUiConfig = staticCompositionLocalOf {
    MotionUiConfig(userEnabled = true, reducedMotion = false, isLiquid = true)
}

@Composable
internal fun rememberMotionUiConfig(
    userEnabled: Boolean = OpenfyTheme.motionUi,
    reducedMotion: Boolean = LocalReducedMotion.current,
    isLiquid: Boolean = OpenfyTheme.isLiquid
): MotionUiConfig = remember(userEnabled, reducedMotion, isLiquid) {
    MotionUiConfig(
        userEnabled = userEnabled,
        reducedMotion = reducedMotion,
        isLiquid = isLiquid
    )
}

@Immutable
internal class PlayerSharedTransition(
    val scope: SharedTransitionScope,
    val visibility: AnimatedVisibilityScope
)

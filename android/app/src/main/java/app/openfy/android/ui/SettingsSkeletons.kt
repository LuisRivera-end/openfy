package app.openfy.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.openfy.android.WallpaperScene

@Composable
internal fun SettingsSkeletonBar(
    modifier: Modifier = Modifier,
    height: Dp = 14.dp,
    cornerRadius: Dp = 7.dp,
) {
    val colors = OpenfyTheme.colors
    val isMinimal = OpenfyTheme.isMinimal
    val motion = LocalMotionUiConfig.current
    val shape = if (isMinimal) MinimalControlShape else RoundedCornerShape(cornerRadius)
    val shimmer = Modifier.motionShimmer(
        active = motion.active,
        baseColor = colors.raised,
        highlightColor = colors.overlay.copy(alpha = 0.08f),
    )
    Box(
        modifier
            .height(height)
            .clip(shape)
            .background(colors.raised)
            .then(shimmer),
    )
}

@Composable
internal fun LogoPickerSkeleton() {
    val colors = OpenfyTheme.colors
    val isMinimal = OpenfyTheme.isMinimal
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val fontScale = LocalDensity.current.fontScale
    val availableWidth = (LocalConfiguration.current.screenWidthDp.dp - Gutter * 2 - if (isMinimal) 0.dp else 32.dp)
        .coerceAtLeast(240.dp)
    val singleColumn = if (isMinimal) minimalSingleColumn(availableWidth, fontScale, spacing = 10.dp) else fontScale >= 1.5f
    val columns = if (singleColumn) 1 else 2
    val cardShape = when {
        isMinimal -> MinimalPanelShape
        isClay -> clayCardShape(OpenfyTheme.clay)
        else -> RoundedCornerShape(Radii.feature)
    }
    val motion = LocalMotionUiConfig.current
    val shimmer = Modifier.motionShimmer(
        active = motion.active,
        baseColor = colors.raised,
        highlightColor = colors.overlay.copy(alpha = 0.08f),
    )

    SettingsSectionCard(colors) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                SettingsSkeletonBar(Modifier.fillMaxWidth(0.32f), height = 16.dp)
                SettingsSkeletonBar(Modifier.fillMaxWidth(0.68f), height = 12.dp)
            }
            val rows = 4 / columns
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                repeat(rows) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        repeat(columns) {
                            Row(
                                Modifier
                                    .weight(1f)
                                    .clip(cardShape)
                                    .background(colors.raised.copy(alpha = 0.45f), cardShape)
                                    .then(if (isMinimal) Modifier.border(1.dp, colors.line, cardShape) else Modifier)
                                    .padding(10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Box(
                                    Modifier
                                        .size(38.dp)
                                        .clip(if (isMinimal) MinimalControlShape else RoundedCornerShape(10.dp))
                                        .background(colors.raised)
                                        .then(shimmer),
                                )
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    SettingsSkeletonBar(Modifier.fillMaxWidth(0.7f), height = 13.dp)
                                    SettingsSkeletonBar(Modifier.fillMaxWidth(0.9f), height = 10.dp)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun FontPickerSkeleton() {
    val colors = OpenfyTheme.colors
    val isMinimal = OpenfyTheme.isMinimal
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val fontScale = LocalDensity.current.fontScale
    val availableWidth = (LocalConfiguration.current.screenWidthDp.dp - Gutter * 2 - if (isMinimal) 0.dp else 32.dp)
        .coerceAtLeast(240.dp)
    val singleColumn = if (isMinimal) minimalSingleColumn(availableWidth, fontScale, spacing = 8.dp) else fontScale >= 1.5f
    val columns = if (singleColumn) 1 else 2
    val cardShape = when {
        isMinimal -> MinimalControlShape
        isClay -> clayCardShape(OpenfyTheme.clay)
        else -> RoundedCornerShape(Radii.card)
    }

    SettingsSectionCard(colors) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                SettingsSkeletonBar(Modifier.fillMaxWidth(0.28f), height = 16.dp)
                SettingsSkeletonBar(Modifier.fillMaxWidth(0.75f), height = 12.dp)
            }
            SettingsSkeletonBar(Modifier.fillMaxWidth(), height = 56.dp, cornerRadius = 12.dp)
            SettingsSkeletonBar(Modifier.fillMaxWidth(0.45f), height = 44.dp, cornerRadius = 22.dp)
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                repeat(3) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        repeat(columns) {
                            Row(
                                Modifier
                                    .weight(1f)
                                    .height(52.dp)
                                    .clip(cardShape)
                                    .background(colors.raised.copy(alpha = 0.45f), cardShape)
                                    .then(if (isMinimal) Modifier.border(1.dp, colors.line, cardShape) else Modifier)
                                    .padding(horizontal = 10.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                SettingsSkeletonBar(Modifier.size(width = 24.dp, height = 16.dp), height = 16.dp)
                                SettingsSkeletonBar(Modifier.fillMaxWidth(0.72f), height = 13.dp)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun WallpaperPreviewSkeleton(
    width: Dp,
    height: Dp,
    modifier: Modifier = Modifier,
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val shape = RoundedCornerShape(if (isMinimal) MinimalPanelRadius else if (isClay) ClaySurfaceRadius else 18.dp)
    val motion = LocalMotionUiConfig.current
    val shimmer = Modifier.motionShimmer(
        active = motion.active,
        baseColor = colors.raised,
        highlightColor = colors.overlay.copy(alpha = 0.08f),
    )
    val scale = width.value / 412f
    val bounds = WallpaperScene.coverBounds((width.value / scale).toInt(), (height.value / scale).toInt(), 1f)
    val coverShape = RoundedCornerShape((16 * scale).dp)

    Box(
        modifier
            .size(width, height)
            .clip(shape)
            .background(AmbientVeil)
            .then(
                if (isMinimal) Modifier.border(1.dp, minimalControlBorderColor(OpenfyTheme.tokens), shape)
                else Modifier.border(1.dp, colors.line.copy(alpha = 0.5f), shape)
            )
            .semantics { contentDescription = strings.t("android.wallpaper.previewAria") },
    ) {
        Box(
            Modifier
                .fillMaxSize()
                .motionShimmer(
                    active = motion.active,
                    baseColor = AmbientVeil,
                    highlightColor = colors.overlay.copy(alpha = 0.05f),
                ),
        )
        Box(
            Modifier
                .offset((bounds.left * scale).dp, (bounds.top * scale).dp)
                .size((bounds.width() * scale).dp)
                .clip(coverShape)
                .background(colors.raised)
                .then(shimmer),
        )
    }
}

@Composable
internal fun LicensesTextSkeleton() {
    Column(
        Modifier.fillMaxWidth().padding(vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        SettingsSkeletonBar(Modifier.fillMaxWidth(0.92f), height = 12.dp)
        SettingsSkeletonBar(Modifier.fillMaxWidth(0.78f), height = 12.dp)
        SettingsSkeletonBar(Modifier.fillMaxWidth(0.86f), height = 12.dp)
        Spacer(Modifier.height(4.dp))
        SettingsSkeletonBar(Modifier.fillMaxWidth(0.95f), height = 12.dp)
        SettingsSkeletonBar(Modifier.fillMaxWidth(0.64f), height = 12.dp)
    }
}

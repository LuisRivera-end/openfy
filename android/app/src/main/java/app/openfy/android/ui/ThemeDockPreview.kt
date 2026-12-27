package app.openfy.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.FastForward
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
internal fun ThemeDockPreview(themeName: String) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.isClay
    val minimal = OpenfyTheme.isMinimal
    val material = OpenfyTheme.material
    val scheme = MaterialTheme.colorScheme
    val surface = when {
        material -> scheme.surfaceContainer
        minimal || clay -> colors.surface
        OpenfyTheme.isGlass -> colors.glass
        else -> colors.raised
    }
    val active = when {
        material -> scheme.onSecondaryContainer
        minimal || OpenfyTheme.isClassic -> colors.text
        else -> glassAccentInk(OpenfyTheme.style, OpenfyTheme.isDark, OpenfyTheme.tokens, colors.accent)
    }
    val indicator = when {
        material -> scheme.secondaryContainer
        clay -> OpenfyTheme.clay.well
        minimal -> colors.accent
        OpenfyTheme.isGlass -> colors.accent.copy(alpha = if (OpenfyTheme.isDark) 0.18f else 0.12f)
        else -> colors.text.copy(alpha = 0.1f)
    }
    val frame = RoundedCornerShape(if (minimal) 8.dp else 16.dp)
    val playerShape = RoundedCornerShape(if (minimal) 5.dp else 14.dp)
    val barShape = if (minimal || material) playerShape else CircleShape
    val preview = strings.t("settings.personalization.color.previewChip")

    // This is a visual sample, never a second set of navigation or playback controls.
    Column(
        Modifier.fillMaxWidth().clearAndSetSemantics {
            contentDescription = strings.t("settings.personalization.color.preview", "style" to themeName)
        },
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Text(preview, style = MaterialTheme.typography.labelMedium, color = colors.textMuted)
        Column(
            Modifier.fillMaxWidth().background(colors.bg, frame).border(1.dp, colors.line, frame).padding(10.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            Column(Modifier.clip(playerShape).background(surface).border(1.dp, colors.line, playerShape)) {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 7.dp),
                    horizontalArrangement = Arrangement.spacedBy(9.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Box(Modifier.size(30.dp).background(
                        Brush.linearGradient(listOf(colors.accent, colors.focus)), RoundedCornerShape(6.dp)
                    ))
                    Column(Modifier.weight(1f)) {
                        Text(strings.t("player.nowPlaying"), color = colors.text, fontSize = 12.sp,
                            lineHeight = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text("Openfy · $themeName", color = colors.textMuted, fontSize = 10.sp,
                            lineHeight = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    Icon(Icons.Rounded.PlayArrow, null, Modifier.size(20.dp), tint = colors.text)
                    Icon(Icons.Rounded.FastForward, null, Modifier.size(18.dp), tint = colors.text)
                }
                Box(Modifier.fillMaxWidth().height(2.dp).background(colors.line)) {
                    Box(Modifier.fillMaxWidth(0.42f).fillMaxHeight().background(colors.accent))
                }
            }
            Row(
                Modifier.fillMaxWidth().height(52.dp).background(surface, barShape)
                    .border(1.dp, colors.line, barShape).padding(4.dp)
            ) {
                DockPreviewItems(active, colors.textMuted, indicator, minimal,
                    clayBorder = if (clay) clayControlBorderColor(OpenfyTheme.clay) else null)
            }
        }
    }
}

@Composable
internal fun RowScope.DockPreviewItems(
    active: Color,
    inactive: Color,
    indicator: Color,
    minimal: Boolean,
    clayBorder: Color?,
) {
    val strings = LocalStrings.current
    val showLabels = LocalDensity.current.fontScale < 1.4f
    DockTab.entries.forEach { tab ->
        val selected = tab == DockTab.Home
        val tint = if (selected) active else inactive
        val selection = when {
            !selected || minimal -> Modifier
            clayBorder != null -> Modifier.background(indicator, CircleShape).border(1.dp, clayBorder, CircleShape)
            else -> Modifier.background(indicator, CircleShape)
        }
        Box(Modifier.weight(1f).fillMaxHeight().then(selection), contentAlignment = Alignment.Center) {
            if (selected && minimal) {
                Box(Modifier.align(Alignment.TopCenter).fillMaxWidth(0.65f).height(2.dp).background(indicator))
            }
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Icon(tab.icon(selected), null, Modifier.size(if (showLabels) 16.dp else 20.dp), tint = tint)
                if (showLabels) {
                    Text(
                        strings.t(tab.labelKey), color = tint, fontSize = 9.sp, lineHeight = 11.sp,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                        maxLines = 1, overflow = TextOverflow.Ellipsis
                    )
                }
            }
        }
    }
}

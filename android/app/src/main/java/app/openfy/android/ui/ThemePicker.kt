package app.openfy.android.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

private data class ThemeOption(
    val id: String,
    val name: String,
    val philosophy: String,
    val badge: String?,
    val glassStyle: Boolean
)

private val themeOptions = listOf(
    ThemeOption(ThemeClassic, "Clásico", "Minimalista", "Solo oscuro", glassStyle = false),
    ThemeOption(ThemeLilacGlass, "Lila Glass", "Cristal", null, glassStyle = true)
)

private val modeOptions = listOf(
    ModeLight to "Claro",
    ModeDark to "Oscuro",
    ModeSystem to "Sistema"
)

@Composable
internal fun ThemePicker(
    theme: String,
    mode: String,
    dark: Boolean,
    onSelectTheme: (String) -> Unit,
    onSelectMode: (String) -> Unit
) {
    val colors = OpenfyTheme.colors
    val typography = MaterialTheme.typography
    val light = !OpenfyTheme.isDark
    val modeEnabled = theme != ThemeClassic
    val activeMode = if (modeEnabled) mode else ModeDark

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(
            "Elige el aspecto de Openfy en este dispositivo.",
            color = colors.textMuted,
            style = typography.bodyMedium
        )
        Column(
            Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(
                Modifier.fillMaxWidth().height(IntrinsicSize.Max).selectableGroup(),
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                for (option in themeOptions) {
                    val preview = when (option.id) {
                        ThemeLilacGlass -> if (!dark && theme == ThemeLilacGlass) LilacGlassLight else LilacGlassDark
                        else -> ClassicColors
                    }
                    ThemeOptionCard(
                        option = option,
                        preview = preview,
                        selected = theme == option.id,
                        lightSurface = light,
                        onClick = { onSelectTheme(option.id) },
                        modifier = Modifier.weight(1f).fillMaxHeight()
                    )
                }
            }
            Row(
                Modifier.fillMaxWidth().height(IntrinsicSize.Max),
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                UpcomingThemeCard(Icons.Default.Schedule, Modifier.weight(1f).fillMaxHeight())
                UpcomingThemeCard(Icons.Default.Schedule, Modifier.weight(1f).fillMaxHeight())
            }
        }
        Spacer(Modifier.height(4.dp))
        Text("Modo", Modifier.semantics { heading() }, color = colors.text, style = typography.titleSmall.copy(fontWeight = FontWeight.SemiBold))
        val segmentBorder = if (colors == ClassicColors) colors.line else colors.textMuted.copy(alpha = 0.45f)
        val segmentColors = SegmentedButtonDefaults.colors(
            activeContainerColor = colors.accent,
            activeContentColor = colors.onAccent,
            activeBorderColor = colors.accent,
            inactiveContainerColor = colors.surface,
            inactiveContentColor = colors.text,
            inactiveBorderColor = segmentBorder,
            disabledActiveContainerColor = colors.raised,
            disabledActiveContentColor = colors.textMuted,
            disabledActiveBorderColor = segmentBorder,
            disabledInactiveContainerColor = colors.surface.copy(alpha = 0.6f),
            disabledInactiveContentColor = colors.textMuted.copy(alpha = 0.65f),
            disabledInactiveBorderColor = segmentBorder
        )
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            modeOptions.forEachIndexed { index, (id, label) ->
                SegmentedButton(
                    selected = activeMode == id,
                    onClick = { onSelectMode(id) },
                    shape = SegmentedButtonDefaults.itemShape(index, modeOptions.size),
                    enabled = modeEnabled,
                    colors = segmentColors,
                    icon = {},
                    // TalkBack reads why the segments are disabled together with each one.
                    modifier = Modifier.heightIn(min = 48.dp).semantics { if (!modeEnabled) stateDescription = "Clásico solo tiene modo oscuro" }
                ) {
                    // Two lines so the labels survive large font sizes.
                    Text(label, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        if (!modeEnabled) {
            Text(
                "Clásico solo tiene modo oscuro",
                color = colors.textMuted,
                style = typography.bodySmall
            )
        }
    }
}

@Composable
private fun ThemeOptionCard(
    option: ThemeOption,
    preview: OpenfyColors,
    selected: Boolean,
    lightSurface: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = OpenfyTheme.colors
    val lilac = isLilacGlass(colors)
    val typography = MaterialTheme.typography
    val shape = RoundedCornerShape(Radii.feature)
    val borderColor = when {
        selected -> colors.accent
        lilac -> lilacCardBorderColor(colors)
        else -> colors.line
    }
    val border = if (selected) BorderStroke(2.dp, borderColor) else BorderStroke(1.dp, borderColor)
    val shadowModifier = if (lightSurface) {
        val tint = if (lilac) glassShadowColor(colors) else colors.scrim.copy(alpha = 0.16f)
        Modifier.shadow(4.dp, shape, ambientColor = tint, spotColor = tint)
    } else Modifier

    Column(
        modifier
            .openfyFocusRing(shape)
            .then(shadowModifier)
            .clip(shape)
            .background(colors.surface)
            .border(border, shape)
            .selectable(selected = selected, role = Role.RadioButton, onClick = onClick)
            .semantics(mergeDescendants = true) {}
            .padding(10.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        ThemeMiniPreview(preview, option.glassStyle, selected)
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                option.name,
                color = colors.text,
                style = typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                option.philosophy,
                color = colors.textMuted,
                style = typography.bodySmall,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
        }
        if (option.badge != null) {
            Box(
                Modifier
                    .clip(CircleShape)
                    .background(colors.raised)
                    .border(1.dp, colors.line, CircleShape)
                    .padding(horizontal = 8.dp, vertical = 3.dp)
            ) {
                Text(
                    option.badge,
                    color = colors.textMuted,
                    style = typography.labelSmall.copy(fontWeight = FontWeight.Medium),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }
    }
}

@Composable
private fun ThemeMiniPreview(palette: OpenfyColors, glassStyle: Boolean, selected: Boolean) {
    val activeColors = OpenfyTheme.colors
    val shape = RoundedCornerShape(10.dp)
    val backdrop = if (glassStyle) {
        Modifier
            .background(palette.bg)
            .background(
                Brush.linearGradient(
                    listOf(
                        palette.accent.copy(alpha = 0.28f),
                        palette.bg.copy(alpha = 0.25f),
                        palette.raised.copy(alpha = 0.85f)
                    )
                )
            )
    } else {
        Modifier.background(palette.bg)
    }

    Box(
        Modifier
            .fillMaxWidth()
            .height(74.dp)
            .clip(shape)
            .then(backdrop)
            .border(1.dp, palette.line, shape)
            .padding(8.dp)
    ) {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceBetween) {
            Row(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                val tileShape = RoundedCornerShape(5.dp)
                val tileModifier = if (glassStyle) {
                    Modifier.background(
                        Brush.linearGradient(listOf(palette.accent, palette.focus)),
                        tileShape
                    )
                } else {
                    Modifier.background(palette.raised, tileShape).border(1.dp, palette.line, tileShape)
                }
                Box(Modifier.size(20.dp).then(tileModifier))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Box(Modifier.fillMaxWidth(0.75f).height(4.dp).background(palette.text.copy(alpha = 0.72f), CircleShape))
                    Box(Modifier.fillMaxWidth(0.50f).height(3.dp).background(palette.textMuted.copy(alpha = 0.65f), CircleShape))
                }
            }
            val pillFill = if (glassStyle) palette.glass else palette.surface
            val pillBorder = if (glassStyle) glassBorderColor(palette) else palette.line
            Row(
                Modifier
                    .fillMaxWidth()
                    .height(20.dp)
                    .clip(CircleShape)
                    .background(pillFill)
                    .border(1.dp, pillBorder, CircleShape)
                    .padding(horizontal = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Box(Modifier.weight(1f).height(3.dp).clip(CircleShape).background(palette.textMuted.copy(alpha = 0.32f))) {
                    Box(Modifier.fillMaxWidth(0.45f).fillMaxHeight().background(palette.accent, CircleShape))
                }
                Box(Modifier.size(10.dp).background(palette.accent, CircleShape))
            }
        }
        if (selected) {
            Box(
                Modifier
                    .align(Alignment.TopEnd)
                    .size(22.dp)
                    .background(activeColors.accent, CircleShape),
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    Icons.Default.Check,
                    contentDescription = null,
                    tint = activeColors.onAccent,
                    modifier = Modifier.size(14.dp)
                )
            }
        }
    }
}

@Composable
private fun UpcomingThemeCard(icon: ImageVector, modifier: Modifier = Modifier) {
    val colors = OpenfyTheme.colors
    val typography = MaterialTheme.typography
    val shape = RoundedCornerShape(Radii.feature)
    val dashColor = if (colors == ClassicColors) colors.line else colors.textMuted.copy(alpha = 0.32f)

    Column(
        modifier
            .clip(shape)
            .background(colors.surface.copy(alpha = 0.65f))
            .border(1.dp, colors.line, shape)
            .semantics(mergeDescendants = true) { disabled() }
            .padding(10.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Box(
            Modifier
                .fillMaxWidth()
                .height(74.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(colors.raised.copy(alpha = 0.45f))
                .drawBehind {
                    val stroke = Stroke(
                        width = 1.dp.toPx(),
                        pathEffect = PathEffect.dashPathEffect(floatArrayOf(10f, 8f))
                    )
                    val r = 10.dp.toPx()
                    drawRoundRect(dashColor, cornerRadius = CornerRadius(r, r), style = stroke)
                },
            contentAlignment = Alignment.Center
        ) {
            Icon(
                icon,
                contentDescription = null,
                tint = colors.textMuted.copy(alpha = 0.72f),
                modifier = Modifier.size(20.dp)
            )
        }
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                "Próximamente",
                color = colors.textMuted,
                style = typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                "Nuevo tema",
                color = colors.textMuted.copy(alpha = 0.85f),
                style = typography.bodySmall,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

package app.openfy.android.ui

import android.os.Build
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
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
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.intl.Locale
import androidx.compose.ui.text.intl.LocaleList
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

private data class ThemeOption(
    val id: String,
    val name: String,
    val philosophy: String,
    val badge: String?,
    val glassStyle: Boolean
)

@Composable
internal fun ThemePicker(
    theme: String,
    mode: String,
    dark: Boolean,
    dynamic: Boolean,
    onSelectTheme: (String) -> Unit,
    onSelectMode: (String) -> Unit,
    onDynamicChange: (Boolean) -> Unit
) {
    val strings = LocalStrings.current
    val themeOptions = listOf(
        ThemeOption(ThemeClassic, strings.t("settings.personalization.themes.classic.name"), strings.t("settings.personalization.themes.classic.philosophy"), null, glassStyle = false),
        ThemeOption(ThemeLilacGlass, strings.t("settings.personalization.themes.lilac-glass.name"), strings.t("settings.personalization.themes.lilac-glass.philosophy"), null, glassStyle = true),
        ThemeOption(ThemeLilacMaterial, strings.t("settings.personalization.themes.lilac-material.name"), strings.t("settings.personalization.themes.lilac-material.philosophy"), null, glassStyle = false)
    )
    val modeOptions = listOf(
        ModeLight to strings.t("settings.personalization.modes.light"),
        ModeDark to strings.t("settings.personalization.modes.dark"),
        ModeSystem to strings.t("settings.personalization.modes.system")
    )
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val typography = MaterialTheme.typography
    val light = !OpenfyTheme.isDark
    val modeEnabled = true
    val activeMode = mode

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(
            strings.t("android.settings.themePickerSubtitle"),
            color = colors.textMuted,
            style = typography.bodyMedium
        )
        Column(
            Modifier.fillMaxWidth().selectableGroup(),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(
                Modifier.fillMaxWidth().height(IntrinsicSize.Max),
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                for (option in themeOptions.take(2)) {
                    val preview = when (option.id) {
                        ThemeLilacGlass -> if (!dark) LilacGlassLight else LilacGlassDark
                        else -> if (!dark) ClassicLight else ClassicColors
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
                val option = themeOptions.last()
                val preview = materialOpenfyColors(if (dark) LilacMaterialDark else LilacMaterialLight, dark)
                ThemeOptionCard(option, preview, theme == option.id, light, { onSelectTheme(option.id) },
                    Modifier.weight(1f).fillMaxHeight())
                UpcomingThemeCard(Icons.Default.Schedule, Modifier.weight(1f).fillMaxHeight())
            }
        }
        val reduced = LocalReducedMotion.current
        AnimatedVisibility(
            visible = material && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S,
            enter = if (reduced) fadeIn(snap()) else fadeIn(tween(200)) + expandVertically(tween(200)),
            exit = if (reduced) fadeOut(snap()) else fadeOut(tween(150)) + shrinkVertically(tween(150))
        ) {
            MaterialSwitchRow(strings.t("android.settings.systemColors"), dynamic, onDynamicChange, strings.t("android.settings.systemColorsDesc"))
        }
        Spacer(Modifier.height(4.dp))
        Text(strings.t("settings.personalization.modeTitle"), Modifier.semantics { heading() }, color = colors.text, style = typography.titleSmall.copy(fontWeight = FontWeight.SemiBold))
        val scheme = MaterialTheme.colorScheme
        val segmentBorder = if (isLilacGlass(colors) || colors == ClassicLight) colors.textMuted.copy(alpha = 0.45f) else colors.line
        val segmentColors = if (material) SegmentedButtonDefaults.colors(
            activeContainerColor = scheme.secondaryContainer,
            activeContentColor = scheme.onSecondaryContainer,
            activeBorderColor = scheme.outline,
            inactiveContainerColor = scheme.surface,
            inactiveContentColor = scheme.onSurface,
            inactiveBorderColor = scheme.outline
        ) else SegmentedButtonDefaults.colors(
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
        val largeLabels = material && LocalDensity.current.fontScale >= 1.5f
        val rowModifier = if (material) Modifier.height(IntrinsicSize.Min) else Modifier
        // At large font sizes three segments cannot hold "Sistema" in 360 dp, so Material stacks them as radio rows.
        if (largeLabels) Column(Modifier.fillMaxWidth().selectableGroup()) {
            modeOptions.forEach { (id, label) ->
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(MaterialTheme.shapes.medium)
                        .openfyFocusRing(MaterialTheme.shapes.medium, offset = (-2).dp)
                        .selectable(selected = activeMode == id, enabled = modeEnabled, role = Role.RadioButton, onClick = { onSelectMode(id) })
                        .padding(horizontal = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    RadioButton(selected = activeMode == id, onClick = null, enabled = modeEnabled)
                    Text(label, color = colors.text, style = typography.bodyLarge)
                }
            }
        } else SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().then(rowModifier)) {
            modeOptions.forEachIndexed { index, (id, label) ->
                SegmentedButton(
                    selected = activeMode == id,
                    onClick = { onSelectMode(id) },
                    shape = SegmentedButtonDefaults.itemShape(index, modeOptions.size),
                    enabled = modeEnabled,
                    colors = segmentColors,
                    icon = { if (material && activeMode == id) SegmentedButtonDefaults.Icon(active = true) },
                    modifier = Modifier.heightIn(min = 48.dp).then(if (material) Modifier.fillMaxHeight() else Modifier)
                ) {
                    if (material) Text(label, textAlign = TextAlign.Center)
                    else Text(label, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
            }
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
    val material = OpenfyTheme.material
    val strings = LocalStrings.current
    val wrapText = material || option.id == ThemeLilacMaterial
    val scheme = MaterialTheme.colorScheme
    val typography = MaterialTheme.typography
    val localeTag = if (strings.locale.startsWith("en")) "en" else "es"
    // Wrapped words break at syllables instead of mid-letter (large fonts at 360 dp).
    fun TextStyle.wrapping() = if (wrapText) copy(hyphens = Hyphens.Auto, localeList = LocaleList(Locale(localeTag))) else this
    val shape = if (material) MaterialTheme.shapes.large else RoundedCornerShape(Radii.feature)
    val borderColor = when {
        selected -> colors.accent
        lilac -> lilacCardBorderColor(colors)
        else -> colors.line
    }
    val border = if (selected) BorderStroke(2.dp, borderColor) else BorderStroke(1.dp, borderColor)
    val shadowModifier = if (lightSurface && !material) {
        val tint = if (lilac) glassShadowColor(colors) else colors.scrim.copy(alpha = 0.16f)
        Modifier.shadow(4.dp, shape, ambientColor = tint, spotColor = tint)
    } else Modifier

    Column(
        modifier
            .openfyFocusRing(shape)
            .then(shadowModifier)
            .clip(shape)
            .background(if (material && selected) scheme.secondaryContainer else colors.surface)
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
                color = if (material && selected) scheme.onSecondaryContainer else colors.text,
                style = typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).wrapping(),
                maxLines = if (wrapText) Int.MAX_VALUE else 2,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                option.philosophy,
                color = if (material && selected) scheme.onSecondaryContainer else colors.textMuted,
                style = typography.bodySmall.wrapping(),
                maxLines = if (wrapText) Int.MAX_VALUE else 2,
                overflow = TextOverflow.Ellipsis
            )
        }
        if (option.badge != null) {
            // Material lets the badge wrap, so it needs a shape that still fits two lines.
            val badgeShape = if (material) RoundedCornerShape(12.dp) else CircleShape
            Box(
                Modifier
                    .clip(badgeShape)
                    .background(colors.raised)
                    .border(1.dp, colors.line, badgeShape)
                    .padding(horizontal = 8.dp, vertical = 3.dp)
            ) {
                Text(
                    option.badge,
                    color = colors.textMuted,
                    style = typography.labelSmall.copy(fontWeight = FontWeight.Medium),
                    maxLines = if (material) Int.MAX_VALUE else 1,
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
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val typography = MaterialTheme.typography
    val shape = if (material) MaterialTheme.shapes.large else RoundedCornerShape(Radii.feature)
    val dashColor = if (isLilacGlass(colors)) colors.textMuted.copy(alpha = 0.32f) else colors.line
    val titleStyle = typography.titleSmall.copy(fontWeight = FontWeight.SemiBold)
    val localeTag = if (strings.locale.startsWith("en")) "en" else "es"

    Column(
        modifier
            .clip(shape)
            .background(if (material) colors.surface else colors.surface.copy(alpha = 0.65f))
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
                .background(if (material) colors.raised else colors.raised.copy(alpha = 0.45f))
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
                strings.t("settings.personalization.comingSoon"),
                color = colors.textMuted,
                style = if (material) titleStyle.copy(hyphens = Hyphens.Auto, localeList = LocaleList(Locale(localeTag))) else titleStyle,
                maxLines = if (material) Int.MAX_VALUE else 1,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                strings.t("android.settings.upcomingThemeSubtitle"),
                color = if (material) colors.textMuted else colors.textMuted.copy(alpha = 0.85f),
                style = typography.bodySmall,
                maxLines = if (material) Int.MAX_VALUE else 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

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
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.intl.Locale
import androidx.compose.ui.text.intl.LocaleList
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

private data class ThemeOption(
    val id: String,
    val name: String,
    val philosophy: String,
    val badge: String?,
    val style: OpenfyThemeStyle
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
    val themeOptions = remember(strings) {
        listOf(
            ThemeOption(ThemeClassic, strings.t("settings.personalization.themes.classic.name"), strings.t("settings.personalization.themes.classic.philosophy"), null, style = OpenfyThemeStyle.Plain),
            ThemeOption(ThemeLilacGlass, strings.t("settings.personalization.themes.lilac-glass.name"), strings.t("settings.personalization.themes.lilac-glass.philosophy"), null, style = OpenfyThemeStyle.Glass),
            ThemeOption(ThemeLilacMaterial, strings.t("settings.personalization.themes.lilac-material.name"), strings.t("settings.personalization.themes.lilac-material.philosophy"), null, style = OpenfyThemeStyle.Material),
            ThemeOption(ThemeLilacClay, strings.t("settings.personalization.themes.lilac-clay.name"), strings.t("settings.personalization.themes.lilac-clay.philosophy"), null, style = OpenfyThemeStyle.Clay),
            ThemeOption(ThemeLilacMinimal, strings.t("settings.personalization.themes.lilac-minimal.name"), strings.t("settings.personalization.themes.lilac-minimal.philosophy"), null, style = OpenfyThemeStyle.Minimal)
        )
    }
    val modeOptions = remember(strings) {
        listOf(
            ModeLight to strings.t("settings.personalization.modes.light"),
            ModeDark to strings.t("settings.personalization.modes.dark"),
            ModeSystem to strings.t("settings.personalization.modes.system")
        )
    }
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val typography = MaterialTheme.typography
    val light = !OpenfyTheme.isDark
    val fontScale = LocalDensity.current.fontScale
    val modeEnabled = true
    val activeMode = mode
    val clayPreviewTokens = if (dark) LilacClayClayDark else LilacClayClayLight

    // Minimal grid rule: 2x2 only when each card is at least 160 dp wide and the font scale is 1.3 or less;
    // the mode selector becomes a vertical list under the same rule.
    val availableWidth = (LocalConfiguration.current.screenWidthDp.dp - Gutter * 2 - if (clay) 32.dp else 0.dp).coerceAtLeast(240.dp)
    val singleColumn = minimal && minimalSingleColumn(availableWidth, fontScale)
    val claySingleColumn = clay && fontScale >= 1.5f
    val columns = if (singleColumn || claySingleColumn) 1 else 2
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(
            strings.t("android.settings.themePickerSubtitle"),
            color = colors.textMuted,
            style = typography.bodyMedium
        )
        val themeRows = remember(themeOptions, columns) { themeOptions.chunked(columns) }
        Column(
            Modifier.fillMaxWidth().selectableGroup(),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            for (rowOptions in themeRows) {
                if (columns == 1) {
                    val option = rowOptions.first()
                    val preview = when (option.id) {
                        ThemeLilacGlass -> if (!dark) LilacGlassLight else LilacGlassDark
                        ThemeLilacClay -> if (!dark) LilacClayLight else LilacClayDark
                        ThemeLilacMinimal -> if (!dark) LilacMinimalLight else LilacMinimalDark
                        ThemeLilacMaterial -> materialOpenfyColors(if (dark) LilacMaterialDark else LilacMaterialLight, dark)
                        else -> if (!dark) ClassicLight else ClassicColors
                    }
                    ThemeOptionCard(
                        option = option,
                        preview = preview,
                        clayPreview = clayPreviewTokens,
                        selected = theme == option.id,
                        lightSurface = light,
                        onClick = { onSelectTheme(option.id) },
                        modifier = Modifier.fillMaxWidth()
                    )
                } else {
                    Row(
                        Modifier.fillMaxWidth().height(IntrinsicSize.Max),
                        horizontalArrangement = Arrangement.spacedBy(12.dp)
                    ) {
                        for (option in rowOptions) {
                            val preview = when (option.id) {
                                ThemeLilacGlass -> if (!dark) LilacGlassLight else LilacGlassDark
                                ThemeLilacClay -> if (!dark) LilacClayLight else LilacClayDark
                                ThemeLilacMinimal -> if (!dark) LilacMinimalLight else LilacMinimalDark
                                ThemeLilacMaterial -> materialOpenfyColors(if (dark) LilacMaterialDark else LilacMaterialLight, dark)
                                else -> if (!dark) ClassicLight else ClassicColors
                            }
                            ThemeOptionCard(
                                option = option,
                                preview = preview,
                                clayPreview = clayPreviewTokens,
                                selected = theme == option.id,
                                lightSurface = light,
                                onClick = { onSelectTheme(option.id) },
                                modifier = Modifier.weight(1f).fillMaxHeight()
                            )
                        }
                    }
                }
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
        if (clay) {
            val clayTokens = OpenfyTheme.clay
            val stackModes = LocalDensity.current.fontScale >= 1.4f
            val wellShape = if (stackModes) clayCardShape(clayTokens) else clayControlShape(clayTokens)
            val segShape = clayControlShape(clayTokens)
            val modeContainer = Modifier
                .fillMaxWidth()
                .clay(
                    tier = ClayTier.Well,
                    shape = wellShape,
                    colors = colors,
                    clay = clayTokens,
                    slimWell = true,
                    clipContent = false
                )
                .selectableGroup()
                .padding(5.dp)
            if (stackModes) {
                Column(modeContainer, verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    modeOptions.forEach { (id, label) ->
                        val isSelected = activeMode == id
                        val segMod = if (isSelected) {
                            Modifier.clay(
                                tier = ClayTier.Molded,
                                shape = segShape,
                                colors = colors,
                                clay = clayTokens,
                                moldedVariant = ClayMoldedVariant.Control,
                                focusable = true,
                                focusOffset = 3.dp
                            )
                        } else {
                            Modifier
                                .clayFocusRing(segShape, focusColor = colors.focus, offset = 3.dp)
                                .clip(segShape)
                        }
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .heightIn(min = 48.dp)
                                .clayPressFeedback(clayTokens, segShape, enabled = modeEnabled, scaleTarget = 0.97f)
                                .then(segMod)
                                .selectable(selected = isSelected, enabled = modeEnabled, role = Role.RadioButton, onClick = { onSelectMode(id) })
                                .padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            if (isSelected) {
                                Icon(Icons.Default.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(16.dp))
                            }
                            Text(
                                label,
                                color = if (isSelected) colors.accent else colors.textMuted,
                                style = typography.labelLarge.copy(
                                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium
                                ),
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                    }
                }
            } else {
                Row(modeContainer, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    modeOptions.forEach { (id, label) ->
                        val isSelected = activeMode == id
                        val segMod = if (isSelected) {
                            Modifier.clay(
                                tier = ClayTier.Molded,
                                shape = segShape,
                                colors = colors,
                                clay = clayTokens,
                                moldedVariant = ClayMoldedVariant.Control,
                                focusable = true,
                                focusOffset = 3.dp
                            )
                        } else {
                            Modifier
                                .clayFocusRing(segShape, focusColor = colors.focus, offset = 3.dp)
                                .clip(segShape)
                        }
                        Box(
                            Modifier
                                .weight(1f)
                                .heightIn(min = 48.dp)
                                .clayPressFeedback(clayTokens, segShape, enabled = modeEnabled, scaleTarget = 0.97f)
                                .then(segMod)
                                .selectable(selected = isSelected, enabled = modeEnabled, role = Role.RadioButton, onClick = { onSelectMode(id) })
                                .padding(horizontal = 8.dp, vertical = 8.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp)
                            ) {
                                if (isSelected) {
                                    Icon(Icons.Default.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(15.dp))
                                }
                                Text(
                                    label,
                                    color = if (isSelected) colors.accent else colors.textMuted,
                                    style = typography.labelMedium.copy(
                                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium
                                    ),
                                    textAlign = TextAlign.Center,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }
                    }
                }
            }
        } else {
            val scheme = MaterialTheme.colorScheme
            val segmentBorder = when {
                isLilacGlass(colors) || colors == ClassicLight -> colors.textMuted.copy(alpha = 0.45f)
                minimal -> minimalControlBorderColor(colors)
                else -> colors.line
            }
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
            val largeLabels = (material && LocalDensity.current.fontScale >= 1.5f)
            val rowModifier = if (material) Modifier.height(IntrinsicSize.Min) else Modifier
            // At large font sizes three segments cannot hold "Sistema" in 360 dp, so Material stacks them as radio rows.
            if (minimal && singleColumn) {
                Column(Modifier.fillMaxWidth().selectableGroup(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    modeOptions.forEach { (id, label) ->
                        val isSelected = activeMode == id
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .heightIn(min = 48.dp)
                                .clip(MinimalControlShape)
                                .background(colors.surface, MinimalControlShape)
                                .minimalFocusRing(MinimalControlShape, inward = true)
                                .border(
                                    if (isSelected) 1.5.dp else 1.dp,
                                    minimalControlBorder(colors, selected = isSelected),
                                    MinimalControlShape
                                )
                                .selectable(
                                    selected = isSelected,
                                    enabled = modeEnabled,
                                    interactionSource = null,
                                    indication = minimalPressIndication(MinimalControlShape),
                                    role = Role.RadioButton,
                                    onClick = { onSelectMode(id) }
                                )
                                .padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            if (isSelected) {
                                Box(Modifier.size(6.dp).background(colors.text))
                            }
                            Text(
                                label,
                                color = colors.text,
                                style = typography.bodyMedium.copy(
                                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal
                                ).minimalWrapping(strings.locale)
                            )
                        }
                    }
                }
            } else if (minimal) {
                // Flat 4 dp outlined segmented control: selected segment uses ink outline + weight 600 with no fill.
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clip(MinimalControlShape)
                        .background(colors.surface, MinimalControlShape)
                        .border(1.dp, minimalControlBorderColor(colors), MinimalControlShape)
                        .padding(3.dp)
                        .selectableGroup(),
                    horizontalArrangement = Arrangement.spacedBy(3.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    modeOptions.forEach { (id, label) ->
                        val isSelected = activeMode == id
                        Box(
                            Modifier
                                .weight(1f)
                                .heightIn(min = 48.dp)
                                .clip(MinimalControlShape)
                                .minimalFocusRing(MinimalControlShape, inward = true)
                                .then(
                                    if (isSelected) Modifier.border(1.5.dp, colors.text, MinimalControlShape) else Modifier
                                )
                                .selectable(
                                    selected = isSelected,
                                    enabled = modeEnabled,
                                    interactionSource = null,
                                    indication = minimalPressIndication(MinimalControlShape),
                                    role = Role.RadioButton,
                                    onClick = { onSelectMode(id) }
                                )
                                .padding(horizontal = 6.dp, vertical = 8.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                label,
                                color = if (isSelected) colors.text else colors.textMuted,
                                style = typography.bodyMedium.copy(
                                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal
                                ),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                    }
                }
            } else if (largeLabels) Column(Modifier.fillMaxWidth().selectableGroup()) {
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
}

@Composable
private fun ThemeOptionCard(
    option: ThemeOption,
    preview: OpenfyColors,
    clayPreview: OpenfyClayTokens,
    selected: Boolean,
    lightSurface: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = OpenfyTheme.colors
    val lilac = isLilacGlass(colors)
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val clayTokens = OpenfyTheme.clay
    val strings = LocalStrings.current
    val wrapText = material || clay || minimal || option.id == ThemeLilacMaterial || option.id == ThemeLilacClay || option.id == ThemeLilacMinimal
    val scheme = MaterialTheme.colorScheme
    val typography = MaterialTheme.typography
    val localeTag = if (strings.locale.startsWith("en")) "en" else "es"
    // Wrapped words break at syllables instead of mid-letter (large fonts at 360 dp).
    fun TextStyle.wrapping() = if (wrapText) copy(hyphens = Hyphens.Auto, localeList = LocaleList(Locale(localeTag))) else this
    val shape = when {
        material -> MaterialTheme.shapes.large
        clay -> clayCardShape(clayTokens)
        minimal -> RoundedCornerShape(8.dp)
        else -> RoundedCornerShape(Radii.feature)
    }
    val borderColor = when {
        minimal -> if (selected) colors.text else minimalControlBorderColor(colors)
        selected -> colors.accent
        lilac -> lilacCardBorderColor(colors)
        clay -> clayControlBorderColor(!lightSurface)
        else -> colors.line
    }
    val border = when {
        minimal -> BorderStroke(if (selected) 1.5.dp else 1.dp, borderColor)
        selected -> BorderStroke(2.dp, borderColor)
        else -> BorderStroke(if (clay) 1.5.dp else 1.dp, borderColor)
    }
    val cardModifier = when {
        // Flat opaque card: ink outline marks the selection, no shadow. Focus ring is drawn inward so it stays visible and distinct from selection.
        minimal -> modifier
            .clip(shape)
            .background(colors.surface)
            .minimalFocusRing(shape, inward = true)
            .border(border, shape)
        clay -> modifier.claySelectableCard(
            selected = selected,
            shape = shape,
            colors = colors,
            clay = clayTokens,
            moldedVariant = ClayMoldedVariant.Control
        )
        else -> {
            val shadowModifier = if (lightSurface && !material) {
                val tint = if (lilac) glassShadowColor(colors) else colors.scrim.copy(alpha = 0.16f)
                Modifier.shadow(4.dp, shape, ambientColor = tint, spotColor = tint)
            } else Modifier
            modifier
                .openfyFocusRing(shape)
                .then(shadowModifier)
                .clip(shape)
                .background(if (material && selected) scheme.secondaryContainer else colors.surface)
                .border(border, shape)
        }
    }

    val cardSelectMod = if (minimal) {
        Modifier.selectable(
            selected = selected,
            interactionSource = null,
            indication = minimalPressIndication(shape),
            role = Role.RadioButton,
            onClick = onClick
        )
    } else {
        Modifier.selectable(selected = selected, role = Role.RadioButton, onClick = onClick)
    }

    Column(
        cardModifier
            .then(cardSelectMod)
            .semantics(mergeDescendants = true) {}
            .padding(10.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        ThemeMiniPreview(preview, option.style, clayPreview, selected, showSelectedBadge = !clay)
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Text(
                    option.name,
                    modifier = Modifier.weight(1f),
                    color = when {
                        clay && selected -> colors.accent
                        material && selected -> scheme.onSecondaryContainer
                        else -> colors.text
                    },
                    style = typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).wrapping(),
                    maxLines = if (wrapText) Int.MAX_VALUE else 2,
                    overflow = TextOverflow.Ellipsis
                )
                if (clay && selected) {
                    Icon(
                        Icons.Default.Check,
                        contentDescription = null,
                        tint = colors.accent,
                        modifier = Modifier.padding(start = 4.dp).size(16.dp)
                    )
                }
            }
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
private fun ThemeMiniPreview(
    palette: OpenfyColors,
    style: OpenfyThemeStyle,
    clayTokens: OpenfyClayTokens,
    selected: Boolean,
    showSelectedBadge: Boolean = true
) {
    val activeColors = OpenfyTheme.colors
    val shape = RoundedCornerShape(if (style == OpenfyThemeStyle.Clay) clayTokens.radiusArt.dp else 10.dp)
    val isGlass = style == OpenfyThemeStyle.Glass
    val isClay = style == OpenfyThemeStyle.Clay
    if (style == OpenfyThemeStyle.Minimal) {
        MinimalThumbnail(palette, selected)
        return
    }
    val isLightClay = isClay && palette == LilacClayLight
    val backdrop = if (isGlass) {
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
    val outerBorder = if (isClay) {
        clayPreviewBorderColor(isLightClay, clayTokens)
    } else {
        palette.line
    }

    Box(
        Modifier
            .fillMaxWidth()
            .height(74.dp)
            .clip(shape)
            .then(backdrop)
            .border(1.dp, outerBorder, shape)
            .padding(8.dp)
    ) {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceBetween) {
            Row(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                val tileShape = RoundedCornerShape(if (isClay) 7.dp else 5.dp)
                val tileModifier = when {
                    isGlass -> Modifier.background(
                        Brush.linearGradient(listOf(palette.accent, palette.focus)),
                        tileShape
                    )
                    isClay -> Modifier
                        .shadow(3.dp, tileShape, ambientColor = clayTokens.dropContact, spotColor = clayTokens.dropContact)
                        .background(palette.surface, tileShape)
                        .border(1.dp, clayTokens.highlight, tileShape)
                    else -> Modifier.background(palette.raised, tileShape).border(1.dp, palette.line, tileShape)
                }
                Box(Modifier.size(20.dp).then(tileModifier))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Box(Modifier.fillMaxWidth(0.75f).height(4.dp).background(palette.text.copy(alpha = 0.72f), CircleShape))
                    Box(Modifier.fillMaxWidth(0.50f).height(3.dp).background(palette.textMuted.copy(alpha = 0.65f), CircleShape))
                }
            }
            val pillFill = if (isGlass) palette.glass else palette.surface
            val pillBorder = when {
                isGlass -> glassBorderColor(palette)
                isClay -> clayControlBorderColor(!isLightClay)
                else -> palette.line
            }
            val pillShadow = if (isClay) {
                Modifier.shadow(3.dp, CircleShape, ambientColor = clayTokens.dropContact, spotColor = clayTokens.dropContact)
            } else Modifier
            Row(
                Modifier
                    .fillMaxWidth()
                    .height(20.dp)
                    .then(pillShadow)
                    .clip(CircleShape)
                    .background(pillFill)
                    .border(1.dp, pillBorder, CircleShape)
                    .padding(horizontal = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Box(Modifier.weight(1f).height(3.dp).clip(CircleShape).background(if (isClay) clayTokens.well else palette.textMuted.copy(alpha = 0.32f))) {
                    Box(Modifier.fillMaxWidth(0.45f).fillMaxHeight().background(palette.accent, CircleShape))
                }
                Box(Modifier.size(10.dp).background(palette.accent, CircleShape))
            }
        }
        if (selected && showSelectedBadge) {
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

/** Minimal thumbnail: flat rows with visible 2 dp text bars, physical 1 px hairline separators, and docked progress rail. */
@Composable
private fun MinimalThumbnail(palette: OpenfyColors, selected: Boolean) {
    val activeColors = OpenfyTheme.colors
    val activeMinimal = OpenfyTheme.isMinimal
    val shape = MinimalControlShape
    val rowHeights = listOf(0.72f, 0.56f, 0.44f)
    Box(
        Modifier
            .fillMaxWidth()
            .height(74.dp)
            .clip(shape)
            .background(palette.surface)
            .border(1.dp, palette.line, shape)
    ) {
        Column(Modifier.fillMaxSize()) {
            for (row in 0 until 3) {
                if (row > 0) MinimalHairlineDivider(palette.line)
                Row(
                    Modifier.fillMaxWidth().weight(1f).padding(horizontal = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    if (row == 0) {
                        Box(Modifier.width(2.dp).fillMaxHeight(0.58f).background(palette.text))
                    }
                    Box(
                        Modifier
                            .fillMaxWidth(rowHeights[row])
                            .height(2.dp)
                            .background(if (row == 0) palette.text else palette.textMuted)
                    )
                }
            }
            // Docked bottom progress strip matching the approved personalization mockup.
            Box(Modifier.fillMaxWidth().height(2.dp).background(minimalControlBorderColor(palette))) {
                Box(Modifier.fillMaxWidth(0.42f).fillMaxHeight().background(palette.accent))
            }
        }
        if (selected) {
            val badgeShape = if (activeMinimal) MinimalControlShape else CircleShape
            val badgeBg = if (activeMinimal) activeColors.text else activeColors.accent
            val badgeInk = if (activeMinimal) activeColors.surface else activeColors.onAccent
            Box(
                Modifier.align(Alignment.TopEnd).padding(4.dp).size(20.dp).background(badgeBg, badgeShape),
                contentAlignment = Alignment.Center
            ) {
                Icon(Icons.Default.Check, contentDescription = null, tint = badgeInk, modifier = Modifier.size(13.dp))
            }
        }
    }
}

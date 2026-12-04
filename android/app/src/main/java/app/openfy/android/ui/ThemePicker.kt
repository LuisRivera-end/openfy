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
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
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
    val style: OpenfyThemeStyle
)

private data class PresetSwatchColors(
    val preset: GeneratedPalettePreset,
    val accent: Color,
    val onAccent: Color,
)

private val CustomSwatchSweepColors = listOf(
    Color(0xFFE68A8C),
    Color(0xFFE6BE78),
    Color(0xFFA2C98A),
    Color(0xFF7CC6C4),
    Color(0xFF8DB4E6),
    Color(0xFF9EA3EE),
    Color(0xFFB5A6D6),
    Color(0xFFE6A6C8),
    Color(0xFFE68A8C),
)

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ThemePicker(
    theme: String,
    mode: String,
    dark: Boolean,
    dynamic: Boolean,
    themeColors: ThemeColors = emptyMap(),
    onSelectTheme: (String) -> Unit,
    onSelectMode: (String) -> Unit,
    onDynamicChange: (Boolean) -> Unit,
    onPreviewColor: (styleId: String, choice: ColorChoice) -> Unit = { _, _ -> },
    onSelectColor: (styleId: String, choice: ColorChoice) -> Unit = { _, _ -> },
) {
    val strings = LocalStrings.current
    val context = LocalContext.current
    val activeThemeId = normalizeTheme(theme)
    val themeOptions = remember(strings) {
        listOf(
            ThemeOption(
                ThemeClassic,
                strings.t("settings.personalization.themes.classic.name"),
                strings.t("settings.personalization.themes.classic.philosophy"),
                null,
                style = OpenfyThemeStyle.Plain,
            ),
            ThemeOption(
                ThemeGlass,
                strings.t("settings.personalization.themes.glass.name"),
                strings.t("settings.personalization.themes.glass.philosophy"),
                null,
                style = OpenfyThemeStyle.Glass,
            ),
            ThemeOption(
                ThemeClay,
                strings.t("settings.personalization.themes.clay.name"),
                strings.t("settings.personalization.themes.clay.philosophy"),
                null,
                style = OpenfyThemeStyle.Clay,
            ),
            ThemeOption(
                ThemeMinimal,
                strings.t("settings.personalization.themes.minimal.name"),
                strings.t("settings.personalization.themes.minimal.philosophy"),
                null,
                style = OpenfyThemeStyle.Minimal,
            ),
            ThemeOption(
                ThemeMaterial,
                strings.t("settings.personalization.themes.material.name"),
                strings.t("settings.personalization.themes.material.philosophy"),
                null,
                style = OpenfyThemeStyle.Material,
            ),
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
    val tokens = OpenfyTheme.tokens
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.isClay
    val minimal = OpenfyTheme.isMinimal
    val typography = MaterialTheme.typography
    val light = !OpenfyTheme.isDark
    val fontScale = LocalDensity.current.fontScale
    val modeEnabled = true
    val activeMode = mode
    val previewModeName = if (dark) ModeDark else ModeLight
    val systemColorsActive = dynamic && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S

    val previewByStyle = remember(dark, dynamic, themeColors) {
        themeOptions.associate { option ->
            option.id to resolveTheme(
                theme = option.id,
                mode = previewModeName,
                systemDark = dark,
                dynamic = option.id == ThemeMaterial && dynamic,
                sdkInt = Build.VERSION.SDK_INT,
                themeColors = themeColors,
            ) { systemColorScheme(context, it) }
        }
    }

    var customSheetOpen by rememberSaveable { mutableStateOf(false) }

    // Minimal grid rule: 2x2 only when each card is at least 160 dp wide and the font scale is 1.3 or less;
    // the mode selector becomes a vertical list under the same rule.
    val availableWidth = (LocalConfiguration.current.screenWidthDp.dp - Gutter * 2 - if (clay) 32.dp else 0.dp).coerceAtLeast(240.dp)
    val singleColumn = minimal && minimalSingleColumn(availableWidth, fontScale)
    val claySingleColumn = clay && fontScale >= 1.5f
    val columns = if (singleColumn || claySingleColumn) 1 else 2

    fun styleColorTag(option: ThemeOption): Pair<Color, String>? {
        if (!isPaletteStyle(option.id)) return null
        val resolved = previewByStyle[option.id] ?: return null
        val label = if (option.id == ThemeMaterial && systemColorsActive) {
            strings.t("android.settings.systemColors")
        } else {
            colorChoiceLabel(colorChoiceFor(themeColors, option.id), strings, includeCustomHex = false)
        }
        return resolved.colors.accent to label
    }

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
                    val resolved = previewByStyle.getValue(option.id)
                    ThemeOptionCard(
                        option = option,
                        preview = resolved,
                        colorTag = styleColorTag(option),
                        selected = activeThemeId == option.id,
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
                            val resolved = previewByStyle.getValue(option.id)
                            ThemeOptionCard(
                                option = option,
                                preview = resolved,
                                colorTag = styleColorTag(option),
                                selected = activeThemeId == option.id,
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
            MaterialSwitchRow(
                strings.t("android.settings.systemColors"),
                dynamic,
                onDynamicChange,
                strings.t("android.settings.systemColorsDesc"),
            )
        }

        // Per-style colour row (shown for Glass, Clay, Minimal, Material; hidden for Classic).
        if (isPaletteStyle(activeThemeId)) {
            val activeOption = themeOptions.firstOrNull { it.id == activeThemeId }
            val activeStyleName = activeOption?.name ?: activeThemeId
            val activeChoice = colorChoiceFor(themeColors, activeThemeId)
            val activeResolved = previewByStyle[activeThemeId]
            val colorDisabled = activeThemeId == ThemeMaterial && systemColorsActive
            StyleColorSection(
                styleId = activeThemeId,
                styleName = activeStyleName,
                dark = dark,
                choice = activeChoice,
                disabled = colorDisabled,
                adjusted = activeChoice is ColorChoice.Custom && (activeResolved?.adjusted == true) && activeThemeId != ThemeMaterial,
                onSelectPreset = { presetId -> onSelectColor(activeThemeId, ColorChoice.Preset(presetId)) },
                onOpenCustom = { customSheetOpen = true },
            )
            if (customSheetOpen && !colorDisabled) {
                CustomColorBottomSheet(
                    styleId = activeThemeId,
                    styleName = activeStyleName,
                    dark = dark,
                    initialSeed = colorSeed(activeChoice),
                    isCurrentlyCustom = activeChoice is ColorChoice.Custom,
                    onPreviewLive = { custom -> onPreviewColor(activeThemeId, custom) },
                    onCommit = { custom -> onSelectColor(activeThemeId, custom) },
                    onDismiss = { customSheetOpen = false },
                )
            }
        }

        Spacer(Modifier.height(4.dp))
        Text(
            strings.t("settings.personalization.modeTitle"),
            Modifier.semantics { heading() },
            color = colors.text,
            style = typography.titleSmall.copy(fontWeight = FontWeight.SemiBold)
        )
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
                    dark = OpenfyTheme.isDark,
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
                                dark = OpenfyTheme.isDark,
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
                                dark = OpenfyTheme.isDark,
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
                OpenfyTheme.isGlass || (OpenfyTheme.isClassic && !OpenfyTheme.isDark) -> colors.textMuted.copy(alpha = 0.45f)
                minimal -> minimalControlBorderColor(tokens)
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
                                    minimalControlBorder(colors, tokens, selected = isSelected),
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
                        .border(1.dp, minimalControlBorderColor(tokens), MinimalControlShape)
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

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun StyleColorSection(
    styleId: String,
    styleName: String,
    dark: Boolean,
    choice: ColorChoice,
    disabled: Boolean,
    adjusted: Boolean,
    onSelectPreset: (String) -> Unit,
    onOpenCustom: () -> Unit,
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val tokens = OpenfyTheme.tokens
    val clayTokens = OpenfyTheme.clay
    val isGlassStyle = OpenfyTheme.isGlass
    val isClayStyle = OpenfyTheme.isClay
    val isMinimalStyle = OpenfyTheme.isMinimal
    val isMaterialStyle = OpenfyTheme.material
    val typography = MaterialTheme.typography
    val scheme = MaterialTheme.colorScheme
    val modeName = if (dark) ModeDark else ModeLight

    // Compute each preset's REAL accent and onAccent for the current style and mode (never raw seeds).
    val presetSwatches = remember(styleId, dark) {
        Palette.presets.map { preset ->
            if (styleId == ThemeMaterial) {
                val m3 = materialColorSchemeFromSeed(preset.seed, dark)
                PresetSwatchColors(preset, accent = m3.primary, onAccent = m3.onPrimary)
            } else {
                val derived = Palette.derive(styleId, modeName, preset.seed)
                val accent = parsePaletteColor(derived.tokens.getValue("accent"))
                val onAccent = parsePaletteColor(derived.tokens.getValue("onAccent"))
                PresetSwatchColors(preset, accent = accent, onAccent = onAccent)
            }
        }
    }

    val colorNameText = if (disabled) {
        strings.t("android.settings.systemColors")
    } else {
        colorChoiceLabel(choice, strings, includeCustomHex = true)
    }
    val activeHeaderLabel = strings.tColor(
        "settings.personalization.color.activeLabel",
        "style" to styleName,
        "color" to colorNameText,
    )
    val groupDescription = strings.tColor("settings.personalization.color.groupLabel", "style" to styleName)

    val containerShape = when {
        isMaterialStyle -> MaterialTheme.shapes.large
        isClayStyle -> clayCardShape(clayTokens)
        isMinimalStyle -> MinimalPanelShape
        else -> RoundedCornerShape(Radii.feature)
    }
    val containerMod = when {
        isMinimalStyle -> Modifier
            .fillMaxWidth()
            .clip(containerShape)
            .background(colors.surface, containerShape)
            .border(1.dp, minimalControlBorderColor(tokens), containerShape)
        isClayStyle -> Modifier
            .fillMaxWidth()
            .clay(
                tier = ClayTier.Molded,
                shape = containerShape,
                colors = colors,
                clay = clayTokens,
                dark = OpenfyTheme.isDark,
                moldedVariant = ClayMoldedVariant.Surface,
            )
        isMaterialStyle -> Modifier
            .fillMaxWidth()
            .clip(containerShape)
            .background(scheme.surfaceContainerLow, containerShape)
            .border(1.dp, scheme.outlineVariant, containerShape)
        isGlassStyle -> Modifier
            .fillMaxWidth()
            .clip(containerShape)
            .background(glassFillColor(colors, isGlassTranslucent()), containerShape)
            .border(1.dp, glassBorderColor(OpenfyTheme.style, tokens, colors.line), containerShape)
        else -> Modifier
            .fillMaxWidth()
            .clip(containerShape)
            .background(colors.surface, containerShape)
            .border(1.dp, colors.line, containerShape)
    }

    Column(
        containerMod.padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(
            Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                strings.tColor("settings.personalization.color.title"),
                modifier = Modifier.semantics { heading() },
                color = colors.text,
                style = typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
            )
            Spacer(Modifier.width(8.dp))
            Text(
                activeHeaderLabel,
                color = colors.textMuted,
                style = typography.labelMedium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }

        if (disabled) {
            Text(
                strings.t("android.settings.systemColorsDesc"),
                color = colors.textMuted,
                style = typography.bodySmall,
            )
        }

        FlowRow(
            modifier = Modifier
                .fillMaxWidth()
                .alpha(if (disabled) 0.42f else 1f)
                .selectableGroup()
                .semantics { contentDescription = groupDescription },
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            for (swatch in presetSwatches) {
                val isSelected = !disabled && choice is ColorChoice.Preset && choice.preset == swatch.preset.id
                val swatchLabel = ColorStrings.presetName(swatch.preset, strings)
                ColorPresetSwatch(
                    accent = swatch.accent,
                    onAccent = swatch.onAccent,
                    label = swatchLabel,
                    selected = isSelected,
                    enabled = !disabled,
                    onClick = { onSelectPreset(swatch.preset.id) },
                )
            }
            val customSelected = !disabled && choice is ColorChoice.Custom
            val customLabel = if (customSelected) {
                colorChoiceLabel(choice, strings, includeCustomHex = true)
            } else {
                strings.tColor("settings.personalization.color.custom")
            }
            CustomColorSwatch(
                selected = customSelected,
                enabled = !disabled,
                activeAccent = colors.accent,
                activeOnAccent = colors.onAccent,
                label = customLabel,
                onClick = onOpenCustom,
            )
        }

        // Notice shows ONLY for custom colours when Palette.derive marks adjusted = true (never for presets).
        if (adjusted && !disabled) {
            AdjustedColorNotice(
                text = strings.tColor("settings.personalization.color.adjusted"),
                colors = colors,
                tokens = tokens,
                clay = clayTokens,
                isClay = isClayStyle,
                isMinimal = isMinimalStyle,
            )
        }
    }
}

@Composable
private fun ColorPresetSwatch(
    accent: Color,
    onAccent: Color,
    label: String,
    selected: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = OpenfyTheme.colors
    val focusMod = when {
        OpenfyTheme.isMinimal -> Modifier.minimalFocusRing(CircleShape, inward = true)
        OpenfyTheme.isClay -> Modifier.clayFocusRing(CircleShape, focusColor = colors.focus, offset = 2.dp)
        else -> Modifier.openfyFocusRing(CircleShape, offset = 2.dp)
    }
    val subtleEdge = if (OpenfyTheme.isDark) Color.White.copy(alpha = 0.22f) else Color.Black.copy(alpha = 0.16f)

    Box(
        modifier = Modifier
            .size(48.dp)
            .then(focusMod)
            .clip(CircleShape)
            .selectable(
                selected = selected,
                enabled = enabled,
                role = Role.RadioButton,
                onClick = onClick,
            )
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        if (selected) {
            Box(
                Modifier
                    .size(40.dp)
                    .border(2.dp, colors.text, CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    Modifier
                        .size(32.dp)
                        .clip(CircleShape)
                        .background(accent, CircleShape)
                        .border(1.dp, subtleEdge, CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.Default.Check,
                        contentDescription = null,
                        tint = onAccent,
                        modifier = Modifier.size(17.dp),
                    )
                }
            }
        } else {
            Box(
                Modifier
                    .size(34.dp)
                    .clip(CircleShape)
                    .background(accent, CircleShape)
                    .border(1.dp, subtleEdge, CircleShape)
            )
        }
    }
}

@Composable
private fun CustomColorSwatch(
    selected: Boolean,
    enabled: Boolean,
    activeAccent: Color,
    activeOnAccent: Color,
    label: String,
    onClick: () -> Unit,
) {
    val colors = OpenfyTheme.colors
    val focusMod = when {
        OpenfyTheme.isMinimal -> Modifier.minimalFocusRing(CircleShape, inward = true)
        OpenfyTheme.isClay -> Modifier.clayFocusRing(CircleShape, focusColor = colors.focus, offset = 2.dp)
        else -> Modifier.openfyFocusRing(CircleShape, offset = 2.dp)
    }
    val ringSize = if (selected) 32.dp else 34.dp

    Box(
        modifier = Modifier
            .size(48.dp)
            .then(focusMod)
            .clip(CircleShape)
            .selectable(
                selected = selected,
                enabled = enabled,
                role = Role.RadioButton,
                onClick = onClick,
            )
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier
                .size(40.dp)
                .then(if (selected) Modifier.border(2.dp, colors.text, CircleShape) else Modifier),
            contentAlignment = Alignment.Center,
        ) {
            Box(
                Modifier.size(ringSize),
                contentAlignment = Alignment.Center,
            ) {
                Canvas(Modifier.fillMaxSize()) {
                    val strokePx = 3.5.dp.toPx()
                    drawCircle(
                        brush = Brush.sweepGradient(CustomSwatchSweepColors),
                        radius = (size.minDimension - strokePx) / 2f,
                        style = Stroke(width = strokePx),
                    )
                }
                Box(
                    Modifier
                        .size(if (selected) 23.dp else 24.dp)
                        .clip(CircleShape)
                        .background(if (selected) activeAccent else colors.surface, CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = if (selected) Icons.Default.Check else Icons.Default.Add,
                        contentDescription = null,
                        tint = if (selected) activeOnAccent else colors.text,
                        modifier = Modifier.size(15.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun ThemeOptionCard(
    option: ThemeOption,
    preview: ResolvedTheme,
    colorTag: Pair<Color, String>?,
    selected: Boolean,
    lightSurface: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = OpenfyTheme.colors
    val tokens = OpenfyTheme.tokens
    val glass = OpenfyTheme.isGlass
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.isClay
    val minimal = OpenfyTheme.isMinimal
    val clayTokens = OpenfyTheme.clay
    val strings = LocalStrings.current
    val wrapText = material || clay || minimal || option.id == ThemeMaterial || option.id == ThemeClay || option.id == ThemeMinimal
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
        minimal -> if (selected) colors.text else minimalControlBorderColor(tokens)
        selected -> colors.accent
        glass -> glassCardBorderColor(OpenfyTheme.style, tokens)
        clay -> clayControlBorderColor(clayTokens)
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
            dark = OpenfyTheme.isDark,
            moldedVariant = ClayMoldedVariant.Control
        )
        else -> {
            val shadowModifier = if (lightSurface && !material) {
                val tint = if (glass) glassShadowColor(OpenfyTheme.style, tokens) else colors.scrim.copy(alpha = 0.16f)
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
        ThemeMiniPreview(preview, selected, showSelectedBadge = !clay)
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
            if (colorTag != null) {
                val (dotColor, dotLabel) = colorTag
                Row(
                    modifier = Modifier.padding(top = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Box(
                        Modifier
                            .size(9.dp)
                            .clip(CircleShape)
                            .background(dotColor, CircleShape)
                            .border(
                                0.75.dp,
                                if (OpenfyTheme.isDark) Color.White.copy(alpha = 0.28f) else Color.Black.copy(alpha = 0.18f),
                                CircleShape,
                            )
                    )
                    Text(
                        dotLabel,
                        color = if (material && selected) scheme.onSecondaryContainer else colors.textMuted,
                        style = typography.labelSmall.copy(fontWeight = FontWeight.Medium),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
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
    resolved: ResolvedTheme,
    selected: Boolean,
    showSelectedBadge: Boolean = true
) {
    val palette = resolved.colors
    val style = resolved.style
    val clayTokens = resolved.clay
    val previewTokens = resolved.tokens
    val activeColors = OpenfyTheme.colors
    if (style == OpenfyThemeStyle.Minimal) {
        MinimalThumbnail(resolved, selected)
        return
    }
    if (style == OpenfyThemeStyle.Material) {
        MaterialThumbnail(resolved, selected, showSelectedBadge)
        return
    }
    val shape = RoundedCornerShape(if (style == OpenfyThemeStyle.Clay) clayTokens.radiusArt.dp else 10.dp)
    val isGlassStyle = style == OpenfyThemeStyle.Glass
    val isClayStyle = style == OpenfyThemeStyle.Clay
    val isLightClay = isClayStyle && !resolved.dark
    val backdrop = if (isGlassStyle) {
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
    val outerBorder = if (isClayStyle) {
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
                val tileShape = RoundedCornerShape(if (isClayStyle) 7.dp else 5.dp)
                val tileModifier = when {
                    isGlassStyle -> Modifier.background(
                        Brush.linearGradient(listOf(palette.accent, palette.focus)),
                        tileShape
                    )
                    isClayStyle -> Modifier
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
            val pillFill = if (isGlassStyle) palette.glass else palette.surface
            val pillBorder = when {
                isGlassStyle -> glassBorderColor(style, previewTokens, palette.line)
                isClayStyle -> clayControlBorderColor(clayTokens)
                else -> palette.line
            }
            val pillShadow = if (isClayStyle) {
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
                Box(Modifier.weight(1f).height(3.dp).clip(CircleShape).background(if (isClayStyle) clayTokens.well else palette.textMuted.copy(alpha = 0.32f))) {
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

/** Material 3 thumbnail showcasing tonal containers, secondaryContainer chip and primary FAB pill. */
@Composable
private fun MaterialThumbnail(
    resolved: ResolvedTheme,
    selected: Boolean,
    showSelectedBadge: Boolean,
) {
    val activeColors = OpenfyTheme.colors
    val m3 = resolved.scheme
    val shape = RoundedCornerShape(12.dp)
    Box(
        Modifier
            .fillMaxWidth()
            .height(74.dp)
            .clip(shape)
            .background(m3.surface)
            .border(1.dp, m3.outlineVariant, shape)
            .padding(8.dp)
    ) {
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceBetween) {
            Row(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(
                    Modifier
                        .size(20.dp)
                        .clip(RoundedCornerShape(7.dp))
                        .background(m3.primaryContainer)
                )
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Box(Modifier.fillMaxWidth(0.75f).height(4.dp).background(m3.onSurface.copy(alpha = 0.78f), CircleShape))
                    Box(Modifier.fillMaxWidth(0.50f).height(3.dp).background(m3.onSurfaceVariant.copy(alpha = 0.65f), CircleShape))
                }
            }
            Row(
                Modifier
                    .fillMaxWidth()
                    .height(20.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(m3.surfaceContainerHigh)
                    .padding(horizontal = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Box(Modifier.width(16.dp).height(8.dp).clip(CircleShape).background(m3.secondaryContainer))
                Box(Modifier.weight(1f).height(3.dp).clip(CircleShape).background(m3.surfaceContainerHighest)) {
                    Box(Modifier.fillMaxWidth(0.52f).fillMaxHeight().background(m3.primary, CircleShape))
                }
                Box(Modifier.size(10.dp).background(m3.primary, CircleShape))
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
private fun MinimalThumbnail(resolved: ResolvedTheme, selected: Boolean) {
    val palette = resolved.colors
    val previewTokens = resolved.tokens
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
            Box(Modifier.fillMaxWidth().height(2.dp).background(minimalControlBorderColor(previewTokens))) {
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

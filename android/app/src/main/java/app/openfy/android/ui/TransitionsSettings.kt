@file:OptIn(
    androidx.compose.material3.ExperimentalMaterial3Api::class,
    androidx.compose.foundation.layout.ExperimentalLayoutApi::class,
)

package app.openfy.android.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openfy.android.playback.AudioEffectsSettings
import app.openfy.android.playback.MixConstants
import app.openfy.android.playback.TransitionMode
import app.openfy.android.playback.sanitizeCrossfadeSeconds
import app.openfy.android.playback.sanitizeTransitionMode
import kotlin.math.roundToInt

private const val DisabledControlAlpha = 0.50f
private const val CrossfadeSliderSteps = 19 // 2.0 s..12.0 s in 0.5 s steps (20 intervals -> 19 intermediate steps)

/** Formats transition duration cleanly (e.g. `6.0` -> `"6 s"`, `6.5` -> `"6.5 s"`). */
internal fun formatTransitionSeconds(seconds: Double, strings: OpenfyStrings): String {
    val clean = sanitizeCrossfadeSeconds(seconds)
    val tenths = (clean * 10.0).roundToInt()
    val valueText = if (tenths % 10 == 0) (tenths / 10).toString() else "${tenths / 10}.${tenths % 10}"
    return strings.t("settings.equalizer.transitions.crossfadeSeconds", "value" to valueText)
}

/** Hub summary text for the Transitions settings row, matching desktop and web formatting. */
internal fun transitionsHubSummary(settings: AudioEffectsSettings, strings: OpenfyStrings): String {
    val mode = sanitizeTransitionMode(settings.transitionMode)
    if (mode == TransitionMode.Off) {
        return strings.t("settings.equalizer.transitions.off")
    }
    val modeLabel = when (mode) {
        TransitionMode.Automix -> strings.t("settings.equalizer.transitions.automix")
        TransitionMode.Crossfade -> strings.t("settings.equalizer.transitions.crossfade")
        TransitionMode.Off -> strings.t("settings.equalizer.transitions.off")
    }
    val detail = if (settings.smartDuration) {
        strings.t("settings.equalizer.transitions.autoShort")
    } else {
        formatTransitionSeconds(settings.crossfadeSeconds, strings)
    }
    return "$modeLabel · $detail"
}

@Composable
internal fun TransitionsHubRow(vm: OpenfyViewModel, onOpen: () -> Unit) {
    val strings = LocalStrings.current
    val effects by vm.audioEffects.collectAsStateWithLifecycle()
    val mode = sanitizeTransitionMode(effects.transitionMode)
    val summary = remember(mode, effects.smartDuration, effects.crossfadeSeconds, strings.locale) {
        transitionsHubSummary(effects, strings)
    }
    SettingsCategoryRow(
        icon = Icons.Rounded.GraphicEq,
        title = strings.t("settings.hub.transitionsTitle"),
        subtitle = strings.t("settings.hub.transitionsDesc"),
        summary = summary,
        summaryAccent = mode != TransitionMode.Off,
        onClick = onOpen,
    )
}

@Composable
internal fun TransitionsSettingsPage(
    vm: OpenfyViewModel,
    onBack: () -> Unit,
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val minimal = OpenfyTheme.isMinimal
    val typography = MaterialTheme.typography
    val reduced = LocalReducedMotion.current
    val motionUi = LocalMotionUiConfig.current
    val animateUi = motionUi.active && !reduced

    val effects by vm.audioEffects.collectAsStateWithLifecycle()
    val mode = sanitizeTransitionMode(effects.transitionMode)
    val transitionsActive = mode != TransitionMode.Off
    val smartDuration = effects.smartDuration
    val analyzeOnCellular by vm.mixAnalyzeOnCellular.collectAsStateWithLifecycle()
    val crossfadeSeconds = sanitizeCrossfadeSeconds(effects.crossfadeSeconds)

    SettingsLazyPage(title = strings.t("settings.hub.transitionsTitle"), onBack = onBack) {
        item(key = "transitions:description") {
            Text(
                strings.t("settings.equalizer.transitions.description"),
                color = colors.textMuted,
                style = if (minimal) typography.bodyMedium.minimalWrapping(strings.locale) else typography.bodyMedium,
            )
        }

        item(key = "transitions:mode") {
            SettingsSectionCard(colors) {
                Text(
                    strings.t("settings.equalizer.transitions.mode"),
                    color = colors.text,
                    style = typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
                    modifier = Modifier.semantics { heading() },
                )
                val options = remember(strings) {
                    listOf(
                        TransitionMode.Off to strings.t("settings.equalizer.transitions.off"),
                        TransitionMode.Crossfade to strings.t("settings.equalizer.transitions.crossfade"),
                        TransitionMode.Automix to strings.t("settings.equalizer.transitions.automix"),
                    )
                }
                FlowRow(
                    Modifier
                        .fillMaxWidth()
                        .selectableGroup(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    options.forEach { (optionMode, label) ->
                        PillChip(label = label, selected = mode == optionMode) {
                            vm.setTransitionMode(optionMode)
                        }
                    }
                }
            }
        }

        item(key = "transitions:smart") {
            SettingsSectionCard(colors) {
                TransitionSmartDurationSwitch(
                    title = strings.t("settings.equalizer.transitions.smartDuration"),
                    subtitle = strings.t("settings.equalizer.transitions.smartDurationDesc"),
                    checked = smartDuration,
                    enabled = transitionsActive,
                    animateUi = animateUi,
                    onCheckedChange = vm::setSmartDuration,
                )
            }
        }

        item(key = "transitions:manual") {
            SettingsSectionCard(colors) {
                TransitionManualDurationControl(
                    seconds = crossfadeSeconds,
                    transitionsActive = transitionsActive,
                    smartDuration = smartDuration,
                    animateUi = animateUi,
                    onSecondsChange = vm::setCrossfadeSeconds,
                )
            }
        }

        item(key = "transitions:cellular") {
            SettingsSectionCard(colors) {
                TransitionSmartDurationSwitch(
                    title = strings.t("settings.equalizer.transitions.analyzeCellular"),
                    subtitle = strings.t("settings.equalizer.transitions.analyzeCellularDesc"),
                    checked = analyzeOnCellular,
                    enabled = mode == TransitionMode.Automix || (transitionsActive && smartDuration),
                    animateUi = animateUi,
                    onCheckedChange = vm::setMixAnalyzeOnCellular,
                )
            }
        }

        item(key = "transitions:automixHint") {
            AnimatedVisibility(
                visible = mode == TransitionMode.Automix,
                enter = if (animateUi) fadeIn(tween(180)) + expandVertically(tween(180)) else fadeIn(snap()),
                exit = if (animateUi) fadeOut(tween(140)) + shrinkVertically(tween(140)) else fadeOut(snap()),
            ) {
                Text(
                    strings.t("settings.equalizer.transitions.automixDesc"),
                    color = colors.textMuted,
                    style = if (minimal) typography.bodySmall.minimalWrapping(strings.locale) else typography.bodySmall,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp),
                )
            }
        }
    }
}

@Composable
private fun TransitionSmartDurationSwitch(
    title: String,
    subtitle: String,
    checked: Boolean,
    enabled: Boolean,
    animateUi: Boolean,
    onCheckedChange: (Boolean) -> Unit,
) {
    val colors = OpenfyTheme.colors
    val strings = LocalStrings.current
    val alpha by animateFloatAsState(
        targetValue = if (enabled) 1f else DisabledControlAlpha,
        animationSpec = if (animateUi) tween(160) else snap(),
        label = "smartDurationAlpha",
    )

    when {
        OpenfyTheme.isMinimal -> {
            val interactionSource = remember { MutableInteractionSource() }
            val pressed by interactionSource.collectIsPressedAsState()
            val rowBg by animateColorAsState(
                if (pressed && enabled) colors.raised else Color.Transparent,
                if (!animateUi) snap() else tween(MinimalQuietMotionMs),
                label = "transitionMinimalSwitchRowBg",
            )
            val trackBg by animateColorAsState(
                if (checked) colors.text else colors.surface,
                if (!animateUi) snap() else tween(MinimalQuietMotionMs),
                label = "transitionMinimalSwitchTrack",
            )
            val trackBorder = if (checked) colors.text else minimalControlBorderColor(OpenfyTheme.tokens)
            val thumbColor = if (checked) colors.surface else colors.textMuted
            Row(
                Modifier
                    .fillMaxWidth()
                    .heightIn(min = 52.dp)
                    .graphicsLayer { this.alpha = alpha }
                    .clip(MinimalControlShape)
                    .background(rowBg)
                    .minimalFocusRing(MinimalControlShape, inward = true)
                    .toggleable(
                        value = checked,
                        enabled = enabled,
                        interactionSource = interactionSource,
                        indication = null,
                        role = Role.Switch,
                        onValueChange = onCheckedChange,
                    )
                    .padding(vertical = 8.dp, horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        title,
                        color = colors.text,
                        style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Normal)
                            .minimalWrapping(strings.locale),
                    )
                    Text(
                        subtitle,
                        color = colors.textMuted,
                        style = MaterialTheme.typography.bodySmall.minimalWrapping(strings.locale),
                    )
                }
                Box(
                    Modifier
                        .size(width = 44.dp, height = 24.dp)
                        .clip(MinimalControlShape)
                        .background(trackBg, MinimalControlShape)
                        .border(1.dp, trackBorder, MinimalControlShape)
                        .padding(3.dp),
                    contentAlignment = if (checked) Alignment.CenterEnd else Alignment.CenterStart,
                ) {
                    Box(
                        Modifier
                            .size(16.dp)
                            .background(thumbColor, RoundedCornerShape(2.dp)),
                    )
                }
            }
        }
        OpenfyTheme.material -> {
            val scheme = MaterialTheme.colorScheme
            Surface(
                color = scheme.surfaceContainer,
                shape = MaterialTheme.shapes.large,
                modifier = Modifier.graphicsLayer { this.alpha = alpha },
            ) {
                ListItem(
                    headlineContent = { Text(title, style = MaterialTheme.typography.bodyMedium) },
                    supportingContent = { Text(subtitle, style = MaterialTheme.typography.bodySmall) },
                    trailingContent = { Switch(checked = checked, onCheckedChange = null, enabled = enabled) },
                    colors = ListItemDefaults.colors(containerColor = scheme.surfaceContainer),
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .openfyFocusRing(MaterialTheme.shapes.large, offset = (-2).dp)
                        .toggleable(value = checked, enabled = enabled, role = Role.Switch, onValueChange = onCheckedChange),
                )
            }
        }
        OpenfyTheme.style == OpenfyThemeStyle.Clay -> {
            val clay = OpenfyTheme.clay
            val rowShape = clayInputShape(clay)
            Row(
                Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .graphicsLayer { this.alpha = alpha }
                    .clayFocusRing(rowShape, focusColor = colors.focus, offset = 3.dp)
                    .clip(rowShape)
                    .toggleable(value = checked, enabled = enabled, role = Role.Switch, onValueChange = onCheckedChange)
                    .padding(vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(title, color = colors.text, style = MaterialTheme.typography.bodyMedium)
                    Text(subtitle, color = colors.textMuted, style = MaterialTheme.typography.bodySmall)
                }
                ClaySwitch(checked = checked, enabled = enabled)
            }
        }
        else -> {
            val rowShape = RoundedCornerShape(12.dp)
            Row(
                Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .graphicsLayer { this.alpha = alpha }
                    .openfyFocusRing(rowShape, offset = (-2).dp)
                    .clip(rowShape)
                    .toggleable(value = checked, enabled = enabled, role = Role.Switch, onValueChange = onCheckedChange)
                    .padding(vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(title, color = colors.text, style = MaterialTheme.typography.bodyMedium)
                    Text(subtitle, color = colors.textMuted, style = MaterialTheme.typography.bodySmall)
                }
                Switch(checked = checked, onCheckedChange = null, enabled = enabled)
            }
        }
    }
}

@Composable
private fun TransitionManualDurationControl(
    seconds: Double,
    transitionsActive: Boolean,
    smartDuration: Boolean,
    animateUi: Boolean,
    onSecondsChange: (Double) -> Unit,
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val typography = MaterialTheme.typography
    val view = LocalView.current
    val motionUi = LocalMotionUiConfig.current

    val sliderEnabled = transitionsActive && !smartDuration
    val controlAlpha by animateFloatAsState(
        targetValue = if (sliderEnabled) 1f else DisabledControlAlpha,
        animationSpec = if (animateUi) tween(160) else snap(),
        label = "manualDurationAlpha",
    )

    val title = strings.t("settings.equalizer.transitions.manualDuration")
    val readout = if (smartDuration && transitionsActive) {
        strings.t("settings.equalizer.transitions.autoReadout")
    } else {
        formatTransitionSeconds(seconds, strings)
    }
    val stateText = if (transitionsActive) {
        readout
    } else {
        "$readout, ${strings.t("settings.equalizer.transitions.off")}"
    }
    val readoutColor = when {
        !sliderEnabled -> colors.textMuted
        isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark) -> glassAccentInk(OpenfyTheme.style, OpenfyTheme.isDark, OpenfyTheme.tokens, colors.accent)
        material -> MaterialTheme.colorScheme.primary
        else -> colors.accent
    }
    val sliderColors = when {
        material -> {
            val scheme = MaterialTheme.colorScheme
            SliderDefaults.colors(
                disabledThumbColor = scheme.primary,
                disabledActiveTrackColor = scheme.primary,
                disabledInactiveTrackColor = scheme.surfaceContainerHighest,
                activeTickColor = Color.Transparent,
                inactiveTickColor = Color.Transparent,
                disabledActiveTickColor = Color.Transparent,
                disabledInactiveTickColor = Color.Transparent,
            )
        }
        clay -> SliderDefaults.colors(
            thumbColor = colors.accent,
            activeTrackColor = colors.accent,
            inactiveTrackColor = claySwitchOffTrackColor(OpenfyTheme.clay),
            disabledThumbColor = colors.accent,
            disabledActiveTrackColor = colors.accent,
            disabledInactiveTrackColor = claySwitchOffTrackColor(OpenfyTheme.clay),
            activeTickColor = Color.Transparent,
            inactiveTickColor = Color.Transparent,
            disabledActiveTickColor = Color.Transparent,
            disabledInactiveTickColor = Color.Transparent,
        )
        minimal -> {
            val rail = minimalControlBorderColor(OpenfyTheme.tokens).copy(alpha = 0.45f)
            SliderDefaults.colors(
                thumbColor = colors.text,
                activeTrackColor = colors.text,
                inactiveTrackColor = rail,
                disabledThumbColor = colors.text,
                disabledActiveTrackColor = colors.text,
                disabledInactiveTrackColor = rail,
                activeTickColor = Color.Transparent,
                inactiveTickColor = Color.Transparent,
                disabledActiveTickColor = Color.Transparent,
                disabledInactiveTickColor = Color.Transparent,
            )
        }
        else -> SliderDefaults.colors(
            thumbColor = colors.accent,
            activeTrackColor = colors.accent,
            inactiveTrackColor = colors.raised,
            disabledThumbColor = colors.accent,
            disabledActiveTrackColor = colors.accent,
            disabledInactiveTrackColor = colors.raised,
            activeTickColor = Color.Transparent,
            inactiveTickColor = Color.Transparent,
            disabledActiveTickColor = Color.Transparent,
            disabledInactiveTickColor = Color.Transparent,
        )
    }

    val resetLabel = strings.t("settings.equalizer.reset")

    Column(
        Modifier
            .fillMaxWidth()
            .graphicsLayer { alpha = controlAlpha },
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(
            Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                title,
                style = typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
                color = colors.text,
                modifier = Modifier.weight(1f).semantics { heading() },
            )
            Text(
                readout,
                color = readoutColor,
                style = typography.bodyMedium.copy(
                    fontWeight = FontWeight.SemiBold,
                    fontFeatureSettings = "tnum",
                ),
            )
        }

        Slider(
            value = seconds.toFloat().coerceIn(
                MixConstants.MIN_CROSSFADE_SECONDS.toFloat(),
                MixConstants.MAX_CROSSFADE_SECONDS.toFloat(),
            ),
            onValueChange = { raw ->
                if (!sliderEnabled) return@Slider
                val snapped = sanitizeCrossfadeSeconds(raw.toDouble())
                if (snapped != seconds) {
                    onSecondsChange(snapped)
                    MotionHaptics.tick(view, motionUi)
                }
            },
            valueRange = MixConstants.MIN_CROSSFADE_SECONDS.toFloat()..MixConstants.MAX_CROSSFADE_SECONDS.toFloat(),
            steps = CrossfadeSliderSteps,
            enabled = sliderEnabled,
            colors = sliderColors,
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 48.dp)
                .openfyFocusRing(RoundedCornerShape(12.dp))
                .onPreviewKeyEvent { keyEvent ->
                    if (!sliderEnabled || keyEvent.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    val next = when (keyEvent.key) {
                        Key.PageUp -> sanitizeCrossfadeSeconds(seconds + 2.0)
                        Key.PageDown -> sanitizeCrossfadeSeconds(seconds - 2.0)
                        Key.MoveHome -> MixConstants.MIN_CROSSFADE_SECONDS
                        Key.MoveEnd -> MixConstants.MAX_CROSSFADE_SECONDS
                        Key.Zero, Key.NumPad0, Key.Delete -> MixConstants.DEFAULT_CROSSFADE_SECONDS
                        else -> return@onPreviewKeyEvent false
                    }
                    if (next != seconds) {
                        onSecondsChange(next)
                        MotionHaptics.tick(view, motionUi)
                    }
                    true
                }
                .semantics {
                    contentDescription = title
                    stateDescription = stateText
                    if (sliderEnabled) {
                        customActions = listOf(
                            CustomAccessibilityAction(resetLabel) {
                                onSecondsChange(MixConstants.DEFAULT_CROSSFADE_SECONDS)
                                true
                            },
                        )
                    }
                },
        )

        Row(
            Modifier
                .fillMaxWidth()
                .clearAndSetSemantics {},
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            val scaleStyle = typography.labelSmall.copy(fontFeatureSettings = "tnum")
            Text(formatTransitionSeconds(MixConstants.MIN_CROSSFADE_SECONDS, strings), color = colors.textMuted, style = scaleStyle)
            Text(formatTransitionSeconds(MixConstants.DEFAULT_CROSSFADE_SECONDS, strings), color = colors.textMuted, style = scaleStyle)
            Text(formatTransitionSeconds(MixConstants.MAX_CROSSFADE_SECONDS, strings), color = colors.textMuted, style = scaleStyle)
        }
    }
}

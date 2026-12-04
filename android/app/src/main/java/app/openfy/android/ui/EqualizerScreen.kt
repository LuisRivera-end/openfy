@file:OptIn(
    androidx.compose.material3.ExperimentalMaterial3Api::class,
    androidx.compose.foundation.layout.ExperimentalLayoutApi::class
)

package app.openfy.android.ui

import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.UnfoldMore
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.AlertDialogDefaults
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openfy.android.playback.AudioEffectsSettings
import app.openfy.android.playback.CustomPreset
import app.openfy.android.playback.EQ_PRESETS
import app.openfy.android.playback.Eq
import app.openfy.android.playback.EqualizerError
import app.openfy.android.playback.EqualizerException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.roundToInt

private const val CurveMorphMs = 180
private const val DisabledEditorAlpha = 0.50f
/** Off-state alpha of the curve and handles on light themes: keeps them at 3:1 or better against the stage. */
private const val DisabledEditorAlphaLight = 0.75f

/** Replaces the Material drag handle's English accessibility text with the app's own localized label. */
private fun Modifier.localizedDragHandle(label: String): Modifier = this.clearAndSetSemantics { contentDescription = label }
private val ScaleGutterWidth = 30.dp
private val PlotVerticalPadding = 16.dp
private val PlotHorizontalPadding = 8.dp
private val TabletSliderBreakpoint = 600.dp

private sealed interface PresetDialogMode {
    data object Save : PresetDialogMode
    data class Rename(val preset: CustomPreset) : PresetDialogMode
}

/**
 * Settings section entry for the Equalizer, placed right after Playback & appearance.
 */
@Composable
internal fun EqualizerSettingsSection(
    vm: OpenfyViewModel,
    onOpen: () -> Unit
) {
    val strings = LocalStrings.current
    val effects by vm.audioEffects.collectAsStateWithLifecycle()
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val typography = MaterialTheme.typography
    val statusText = remember(effects.equalizer.enabled, effects.equalizer.presetId, effects.customPresets, strings.locale) {
        if (effects.equalizer.enabled) EqualizerCurveMath.currentPresetLabel(effects, strings)
        else strings.t("settings.equalizer.off")
    }
    val statusColor = when {
        !effects.equalizer.enabled -> colors.textMuted
        isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark) -> glassAccentInk(OpenfyTheme.style, OpenfyTheme.isDark, OpenfyTheme.tokens, colors.accent)
        else -> colors.accent
    }
    val stackStatus = LocalDensity.current.fontScale >= 1.4f

    SectionTitle(strings.t("settings.equalizer.title"))
    SettingsSectionCard(colors) {
        if (material) {
            val scheme = MaterialTheme.colorScheme
            Surface(
                color = scheme.surfaceContainer,
                shape = MaterialTheme.shapes.large
            ) {
                ListItem(
                    headlineContent = {
                        Text(
                            strings.t("settings.equalizer.open"),
                            style = typography.bodyMedium,
                            fontWeight = FontWeight.Medium
                        )
                    },
                    supportingContent = {
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(
                                strings.t("settings.equalizer.description"),
                                style = typography.bodySmall
                            )
                            if (stackStatus) {
                                Text(
                                    statusText,
                                    color = statusColor,
                                    style = typography.labelMedium
                                )
                            }
                        }
                    },
                    trailingContent = {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp)
                        ) {
                            if (!stackStatus) {
                                Text(
                                    statusText,
                                    color = statusColor,
                                    style = typography.labelMedium,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.widthIn(max = 128.dp)
                                )
                            }
                            Icon(
                                Icons.AutoMirrored.Filled.KeyboardArrowRight,
                                contentDescription = null,
                                tint = scheme.onSurfaceVariant,
                                modifier = Modifier.size(20.dp)
                            )
                        }
                    },
                    colors = ListItemDefaults.colors(containerColor = scheme.surfaceContainer),
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 56.dp)
                        .openfyFocusRing(MaterialTheme.shapes.large, offset = (-2).dp)
                        .clickable(role = Role.Button, onClick = onOpen)
                )
            }
        } else {
            val rowShape = RoundedCornerShape(if (clay) 14.dp else Radii.card)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 52.dp)
                    .openfyFocusRing(rowShape, offset = (-2).dp)
                    .clip(rowShape)
                    .then(
                        if (clay) Modifier.clayPressFeedback(OpenfyTheme.clay, rowShape, scaleTarget = 0.99f)
                        else Modifier.motionPressScale(MotionPressTier.Row)
                    )
                    .clickable(role = Role.Button, onClick = onOpen)
                    .padding(vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Column(
                    Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp)
                ) {
                    Text(
                        strings.t("settings.equalizer.open"),
                        color = colors.text,
                        style = typography.bodyMedium,
                        fontWeight = FontWeight.Medium
                    )
                    Text(
                        strings.t("settings.equalizer.description"),
                        color = colors.textMuted,
                        style = typography.bodySmall
                    )
                    if (stackStatus) {
                        Text(
                            statusText,
                            color = statusColor,
                            style = typography.labelMedium
                        )
                    }
                }
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    if (!stackStatus) {
                        Text(
                            statusText,
                            color = statusColor,
                            style = typography.labelMedium,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.widthIn(max = 120.dp)
                        )
                    }
                    Icon(
                        Icons.AutoMirrored.Filled.KeyboardArrowRight,
                        contentDescription = null,
                        tint = colors.textMuted,
                        modifier = Modifier.size(20.dp)
                    )
                }
            }
        }
    }
}

/**
 * Full-screen equalizer overlay (10-band RBJ curve, preamp, built-in & custom presets, volume normalization).
 */
@Composable
internal fun EqualizerScreen(
    vm: OpenfyViewModel,
    onClose: () -> Unit
) {
    val strings = LocalStrings.current
    val effects by vm.audioEffects.collectAsStateWithLifecycle()
    val eq = effects.equalizer
    val colors = OpenfyTheme.colors
    val typography = MaterialTheme.typography
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val lilac = OpenfyTheme.isGlass
    val translucent = isGlassTranslucent()
    val reduced = LocalReducedMotion.current
    val motionUi = LocalMotionUiConfig.current
    val scope = rememberCoroutineScope()
    val snackbarHostState = remember { SnackbarHostState() }

    var presetSheetOpen by remember { mutableStateOf(false) }
    var dialogMode by remember { mutableStateOf<PresetDialogMode?>(null) }
    var deletingPreset by remember { mutableStateOf<CustomPreset?>(null) }
    var backProgress by remember { mutableFloatStateOf(0f) }

    val activeCustomPreset = remember(effects.customPresets, eq.presetId) {
        effects.customPresets.firstOrNull { it.id == eq.presetId }
    }
    val currentPresetLabel = remember(eq.presetId, effects.customPresets, strings.locale) {
        EqualizerCurveMath.currentPresetLabel(effects, strings)
    }
    val canReset = remember(eq.presetId, eq.preamp, eq.bands) {
        EqualizerCurveMath.canReset(effects)
    }

    val animateUi = motionUi.active && !reduced
    val editorAlpha by animateFloatAsState(
        targetValue = if (eq.enabled) 1f else if (OpenfyTheme.isDark) DisabledEditorAlpha else DisabledEditorAlphaLight,
        animationSpec = if (animateUi) tween(CurveMorphMs, easing = FastOutSlowInEasing) else snap(),
        label = "equalizerEditorAlpha"
    )

    PredictiveBackHandler(enabled = !presetSheetOpen && dialogMode == null && deletingPreset == null) { progress ->
        try {
            progress.collect { event -> backProgress = event.progress }
            backProgress = 0f
            onClose()
        } catch (_: CancellationException) {
            backProgress = 0f
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .blockUnderlyingTouches()
    ) {
        SystemBarAppearance(dark = OpenfyTheme.isDark, bg = colors.bg)
        Surface(
            Modifier
                .fillMaxSize()
                .graphicsLayer {
                    val p = backProgress
                    if (!reduced && p > 0f) {
                        translationX = p * 36.dp.toPx()
                        val s = 1f - p * 0.04f
                        scaleX = s
                        scaleY = s
                    }
                },
            color = colors.bg
        ) {
            Box(
                Modifier
                    .fillMaxSize()
                    .glassAtmosphere(OpenfyTheme.style, OpenfyTheme.tokens, active = lilac)
                    .safeDrawingPadding()
            ) {
                Column(
                    Modifier
                        .fillMaxSize()
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = Gutter, vertical = 16.dp),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Column(
                        Modifier
                            .fillMaxWidth()
                            .widthIn(max = 760.dp),
                        verticalArrangement = Arrangement.spacedBy(16.dp)
                    ) {
                        // Top bar
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(if (lilac || clay) 8.dp else 0.dp)
                        ) {
                            when {
                                material -> MaterialIconAction(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), onClose)
                                clay -> TopBarClayAction(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), onClick = onClose)
                                lilac -> TopBarGlassAction(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), colors, translucent, onClose)
                                else -> ActionIcon(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), action = onClose)
                            }
                            Text(
                                strings.t("settings.equalizer.title"),
                                style = typography.headlineMedium,
                                modifier = Modifier.semantics { heading() }
                            )
                        }
                        Text(
                            strings.t("settings.equalizer.description"),
                            color = colors.textMuted,
                            style = typography.bodyMedium
                        )

                        // 1. Toggle "Ecualizador"
                        SettingsSectionCard(colors) {
                            EqualizerSwitchRow(
                                title = strings.t("settings.equalizer.enabled"),
                                checked = eq.enabled,
                                onCheckedChange = vm::setEqualizerEnabled,
                                subtitle = strings.t("settings.equalizer.enabledDesc")
                            )
                        }

                        // 2. Preset selector
                        SettingsSectionCard(colors) {
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(
                                        strings.t("settings.equalizer.preset"),
                                        style = typography.titleSmall,
                                        color = colors.text,
                                        modifier = Modifier.semantics { heading() }
                                    )
                                    Text(
                                        strings.t("settings.equalizer.presetDesc"),
                                        color = colors.textMuted,
                                        style = typography.bodySmall
                                    )
                                }
                                PresetSelectorTrigger(
                                    label = currentPresetLabel,
                                    isManual = eq.presetId == Eq.MANUAL_PRESET_ID,
                                    onClick = { presetSheetOpen = true }
                                )
                            }
                        }

                        // 3. Band editor (dimmed ~50% when EQ off, still interactive)
                        SettingsSectionCard(colors) {
                            // Only the curve and fills dim when the equalizer is off; labels keep full contrast.
                            EqualizerBandEditor(
                                bands = eq.bands,
                                preamp = eq.preamp,
                                enabled = eq.enabled,
                                dimAlpha = editorAlpha,
                                animateCurve = animateUi,
                                onBandChange = vm::setEqualizerBand
                            )
                        }

                        // 4. Preamp slider (dimmed ~50% when EQ off, still interactive)
                        SettingsSectionCard(colors) {
                            PreampControl(
                                preamp = eq.preamp,
                                enabled = eq.enabled,
                                dimAlpha = editorAlpha,
                                onPreampChange = vm::setEqualizerPreamp
                            )
                        }

                        // 5. Actions: Reset, Save as preset (+ Rename & Delete when custom preset is active)
                        EqualizerActionRow(
                            canReset = canReset,
                            activeCustomPreset = activeCustomPreset,
                            onReset = vm::resetEqualizer,
                            onSave = { dialogMode = PresetDialogMode.Save },
                            onRename = { preset -> dialogMode = PresetDialogMode.Rename(preset) },
                            onDelete = { preset -> deletingPreset = preset }
                        )

                        // 6. Toggle "Ajustar volumen" (independent of EQ switch, never dimmed)
                        SettingsSectionCard(colors) {
                            EqualizerSwitchRow(
                                title = strings.t("settings.equalizer.normalize"),
                                checked = effects.normalize,
                                onCheckedChange = vm::setNormalize,
                                subtitle = strings.t("settings.equalizer.normalizeDesc")
                            )
                        }

                        Spacer(Modifier.height(16.dp))
                    }
                }

                SnackbarHost(
                    hostState = snackbarHostState,
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .padding(bottom = 12.dp)
                )
            }
        }
    }

    if (presetSheetOpen) {
        PresetPickerSheet(
            effects = effects,
            onSelect = { id ->
                vm.selectEqualizerPreset(id)
                presetSheetOpen = false
            },
            onDismiss = { presetSheetOpen = false }
        )
    }

    dialogMode?.let { mode ->
        // Built-in names in the UI language, so a custom preset cannot shadow them (the stored Spanish names are checked too).
        val builtInNames = EQ_PRESETS.map { strings.t("settings.equalizer.presets." + it.id) }
        PresetNameDialog(
            mode = mode,
            onDismiss = { dialogMode = null },
            onSubmit = { name ->
                when (mode) {
                    PresetDialogMode.Save -> vm.saveEqualizerPreset(name, builtInNames).map {}
                    is PresetDialogMode.Rename -> vm.renameEqualizerPreset(mode.preset.id, name, builtInNames)
                }
            },
            onSuccess = {
                dialogMode = null
                if (mode is PresetDialogMode.Save) {
                    val savedMessage = strings.t("settings.equalizer.saved")
                    scope.launch { snackbarHostState.showSnackbar(savedMessage) }
                }
            }
        )
    }

    deletingPreset?.let { preset ->
        DeletePresetDialog(
            preset = preset,
            onDismiss = { deletingPreset = null },
            onConfirm = {
                vm.deleteEqualizerPreset(preset.id)
                deletingPreset = null
            }
        )
    }
}

@Composable
private fun EqualizerSwitchRow(
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    subtitle: String? = null
) {
    when {
        OpenfyTheme.material -> MaterialSwitchRow(title, checked, onCheckedChange, subtitle)
        OpenfyTheme.style == OpenfyThemeStyle.Clay -> ClaySwitchRow(title, checked, onCheckedChange, subtitle)
        else -> {
            val colors = OpenfyTheme.colors
            val rowShape = RoundedCornerShape(12.dp)
            Row(
                Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .openfyFocusRing(rowShape, offset = (-2).dp)
                    .clip(rowShape)
                    .toggleable(value = checked, role = Role.Switch, onValueChange = onCheckedChange)
                    .padding(vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(title, color = colors.text, style = MaterialTheme.typography.bodyMedium)
                    if (subtitle != null) {
                        Text(subtitle, color = colors.textMuted, style = MaterialTheme.typography.bodySmall)
                    }
                }
                Switch(checked = checked, onCheckedChange = null)
            }
        }
    }
}

@Composable
private fun PresetSelectorTrigger(
    label: String,
    isManual: Boolean,
    onClick: () -> Unit
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val lilac = OpenfyTheme.isGlass
    val translucent = isGlassTranslucent()
    val shape = when {
        material -> MaterialTheme.shapes.medium
        clay -> RoundedCornerShape(ClaySurfaceRadius)
        else -> RoundedCornerShape(Radii.card)
    }
    val containerMod = when {
        material -> {
            val scheme = MaterialTheme.colorScheme
            Modifier
                .fillMaxWidth()
                .heightIn(min = 52.dp)
                .openfyFocusRing(shape)
                .clip(shape)
                .background(scheme.surfaceContainerHigh, shape)
                .border(1.dp, scheme.outline, shape)
        }
        clay -> {
            val clayTokens = OpenfyTheme.clay
            Modifier
                .fillMaxWidth()
                .heightIn(min = 52.dp)
                .openfyFocusRing(shape)
                .clay(
                    shape = shape,
                    colors = colors,
                    clay = clayTokens,
                    backgroundColor = clayTokens.raised,
                    borderColor = clayBorderColor(clayTokens),
                    borderWidth = 1.dp,
                    elevation = 4.dp
                )
                .clayPressFeedback(clayTokens, shape, scaleTarget = 0.985f)
        }
        lilac -> {
            Modifier
                .fillMaxWidth()
                .heightIn(min = 52.dp)
                .openfyFocusRing(shape)
                .openfyGlass(shape, GlassLevel.Control, translucent)
        }
        else -> {
            Modifier
                .fillMaxWidth()
                .heightIn(min = 52.dp)
                .openfyFocusRing(shape)
                .clip(shape)
                .background(colors.surface, shape)
                .border(1.dp, colors.line, shape)
        }
    }
    val valueColor = when {
        isManual -> colors.textMuted
        else -> colors.text
    }
    val presetHeading = strings.t("settings.equalizer.preset")
    Row(
        containerMod
            .clickable(onClick = onClick)
            .semantics(mergeDescendants = true) {
                role = Role.DropdownList
                contentDescription = presetHeading
                stateDescription = label
            }
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text(
            text = label,
            color = valueColor,
            style = MaterialTheme.typography.bodyLarge.copy(
                fontWeight = if (isManual) FontWeight.Normal else FontWeight.Medium
            ),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f)
        )
        Icon(
            Icons.Default.UnfoldMore,
            contentDescription = null,
            tint = colors.textMuted,
            modifier = Modifier.size(20.dp)
        )
    }
}

@Composable
private fun PresetPickerSheet(
    effects: AudioEffectsSettings,
    onSelect: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val lilac = OpenfyTheme.isGlass
    val sheetBg = when {
        material -> MaterialTheme.colorScheme.surfaceContainerLow
        clay -> colors.surface
        lilac -> colors.glassSolid
        else -> colors.surface
    }
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    fun dismissAndRun(after: () -> Unit = {}) {
        scope.launch { sheetState.hide() }.invokeOnCompletion {
            onDismiss()
            after()
        }
    }
    val selectedId = effects.equalizer.presetId

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        shape = if (clay) claySheetShape() else BottomSheetDefaults.ExpandedShape,
        containerColor = sheetBg,
        contentColor = colors.text,
        dragHandle = if (clay) {
            { BottomSheetDefaults.DragHandle(color = clayBorderColor(OpenfyTheme.clay), modifier = Modifier.localizedDragHandle(strings.t("common.close"))) }
        } else {
            { BottomSheetDefaults.DragHandle(modifier = Modifier.localizedDragHandle(strings.t("common.close"))) }
        }
    ) {
        Text(
            strings.t("settings.equalizer.preset"),
            style = MaterialTheme.typography.titleLarge,
            color = colors.text,
            modifier = Modifier
                .padding(horizontal = Gutter, vertical = 8.dp)
                .semantics { heading() }
        )
        LazyColumn(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = 480.dp),
            contentPadding = PaddingValues(bottom = 24.dp)
        ) {
            if (effects.customPresets.isNotEmpty()) {
                item(key = "header-custom") {
                    PresetGroupHeader(strings.t("settings.equalizer.custom"))
                }
                items(effects.customPresets, key = { "custom:${it.id}" }) { preset ->
                    PresetSheetRow(
                        name = preset.name,
                        selected = selectedId == preset.id,
                        onClick = { dismissAndRun { onSelect(preset.id) } }
                    )
                }
                item(key = "divider-groups") {
                    HorizontalDivider(
                        modifier = Modifier.padding(horizontal = Gutter, vertical = 8.dp),
                        color = if (material) MaterialTheme.colorScheme.outlineVariant else colors.line
                    )
                }
            }
            item(key = "header-builtin") {
                PresetGroupHeader(strings.t("settings.equalizer.builtIn"))
            }
            items(EQ_PRESETS, key = { "builtin:${it.id}" }) { preset ->
                val label = EqualizerCurveMath.localizedPresetName(preset, strings)
                PresetSheetRow(
                    name = label,
                    selected = selectedId == preset.id,
                    onClick = { dismissAndRun { onSelect(preset.id) } }
                )
            }
        }
    }
}

@Composable
private fun PresetGroupHeader(title: String) {
    val colors = OpenfyTheme.colors
    Text(
        text = title,
        color = colors.textMuted,
        style = MaterialTheme.typography.labelLarge,
        fontWeight = FontWeight.SemiBold,
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = Gutter, vertical = 8.dp)
            .semantics { heading() }
    )
}

@Composable
private fun PresetSheetRow(
    name: String,
    selected: Boolean,
    onClick: () -> Unit
) {
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val lilac = OpenfyTheme.isGlass
    val rowShape = RoundedCornerShape(if (material) 12.dp else Radii.row)
    val bgColor = when {
        !selected -> Color.Transparent
        material -> MaterialTheme.colorScheme.secondaryContainer
        lilac -> colors.accent.copy(alpha = if (isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark)) 0.12f else 0.16f)
        clay -> colors.accent.copy(alpha = if (OpenfyTheme.isDark) 0.16f else 0.12f)
        else -> colors.raised
    }
    val textColor = when {
        !selected -> colors.text
        material -> MaterialTheme.colorScheme.onSecondaryContainer
        isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark) -> glassAccentInk(OpenfyTheme.style, OpenfyTheme.isDark, OpenfyTheme.tokens, colors.accent)
        else -> colors.accent
    }
    val iconColor = when {
        material -> MaterialTheme.colorScheme.onSecondaryContainer
        isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark) -> glassAccentInk(OpenfyTheme.style, OpenfyTheme.isDark, OpenfyTheme.tokens, colors.accent)
        else -> colors.accent
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 2.dp)
            .heightIn(min = 48.dp)
            .openfyFocusRing(rowShape, offset = (-2).dp)
            .clip(rowShape)
            .background(bgColor)
            .then(
                if (selected && (clay || lilac)) Modifier.activeTrackAccentBar(colors.accent, active = true)
                else Modifier
            )
            .selectable(selected = selected, role = Role.RadioButton, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text(
            text = name,
            color = textColor,
            style = MaterialTheme.typography.bodyLarge.copy(
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal
            ),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f)
        )
        if (selected) {
            Icon(
                Icons.Default.Check,
                contentDescription = null,
                tint = iconColor,
                modifier = Modifier.size(20.dp)
            )
        }
    }
}

/**
 * Caches PCHIP spline segments and Compose [Path] geometry so [Canvas] redraws never recompute
 * spline slopes or rebuild Bezier paths unless band values, preamp, or plot bounds actually change.
 */
private class EqualizerCurvePathCache {
    private val lastBands = DoubleArray(Eq.BAND_COUNT) { Double.NaN }
    private var lastPreamp = Double.NaN
    private var geometry = EqualizerCurveMath.buildCurveGeometry(List(Eq.BAND_COUNT) { 0.0 }, 0.0)

    private var lastLeft = Float.NaN
    private var lastTop = Float.NaN
    private var lastWidth = Float.NaN
    private var lastHeight = Float.NaN
    private var pathDirty = true

    val strokePath = Path()
    val fillPath = Path()

    fun update(
        bands: List<Double>,
        preamp: Double,
        plotLeft: Float,
        plotTop: Float,
        plotWidth: Float,
        plotHeight: Float
    ) {
        var valuesChanged = lastPreamp != preamp
        if (!valuesChanged) {
            for (i in 0 until Eq.BAND_COUNT) {
                if (lastBands[i] != bands[i]) {
                    valuesChanged = true
                    break
                }
            }
        }
        if (valuesChanged) {
            for (i in 0 until Eq.BAND_COUNT) {
                lastBands[i] = bands[i]
            }
            lastPreamp = preamp
            geometry = EqualizerCurveMath.buildCurveGeometry(bands, preamp)
            pathDirty = true
        }
        val boundsChanged = lastLeft != plotLeft || lastTop != plotTop ||
            lastWidth != plotWidth || lastHeight != plotHeight
        if (pathDirty || boundsChanged) {
            lastLeft = plotLeft
            lastTop = plotTop
            lastWidth = plotWidth
            lastHeight = plotHeight
            pathDirty = false
            rebuildPaths(plotLeft, plotTop, plotWidth, plotHeight)
        }
    }

    private fun rebuildPaths(plotLeft: Float, plotTop: Float, plotWidth: Float, plotHeight: Float) {
        strokePath.reset()
        fillPath.reset()
        if (plotWidth <= 0f || plotHeight <= 0f) return
        val zeroY = plotTop + plotHeight * 0.5f
        fun mapX(nx: Double): Float = plotLeft + nx.toFloat() * plotWidth
        fun mapY(db: Double): Float = plotTop + EqualizerCurveMath.dbToNormalizedY(db) * plotHeight

        val startX = mapX(geometry.startX)
        val startY = mapY(geometry.startDb)
        val endX = mapX(geometry.endX)

        strokePath.moveTo(startX, startY)
        fillPath.moveTo(startX, zeroY)
        fillPath.lineTo(startX, startY)

        for (seg in geometry.segments) {
            val cx1 = mapX(seg.cx1)
            val cy1 = mapY(seg.cy1)
            val cx2 = mapX(seg.cx2)
            val cy2 = mapY(seg.cy2)
            val x1 = mapX(seg.x1)
            val y1 = mapY(seg.y1)
            strokePath.cubicTo(cx1, cy1, cx2, cy2, x1, y1)
            fillPath.cubicTo(cx1, cy1, cx2, cy2, x1, y1)
        }
        fillPath.lineTo(endX, zeroY)
        fillPath.close()
    }
}

@Composable
private fun EqualizerBandEditor(
    bands: List<Double>,
    preamp: Double,
    enabled: Boolean,
    dimAlpha: Float,
    animateCurve: Boolean,
    onBandChange: (Int, Double) -> Unit
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val lilac = OpenfyTheme.isGlass
    val typography = MaterialTheme.typography
    val view = LocalView.current
    val motionUi = LocalMotionUiConfig.current
    val density = LocalDensity.current

    var draggingBand by remember { mutableStateOf<Int?>(null) }
    var focusedBand by remember { mutableStateOf<Int?>(null) }
    val activeBand = draggingBand ?: focusedBand

    // Animated visual values: direct dragging snaps 1:1; preset/reset changes morph smoothly over 180 ms.
    val animatedBands = remember { List(Eq.BAND_COUNT) { Animatable(bands.getOrElse(it) { 0.0 }.toFloat()) } }
    val animatedPreamp = remember { Animatable(preamp.toFloat()) }

    for (index in 0 until Eq.BAND_COUNT) {
        val target = bands.getOrElse(index) { 0.0 }.toFloat()
        LaunchedEffect(target, animateCurve, draggingBand == index) {
            if (!animateCurve || draggingBand == index) {
                animatedBands[index].snapTo(target)
            } else {
                animatedBands[index].animateTo(target, tween(CurveMorphMs, easing = FastOutSlowInEasing))
            }
        }
    }
    LaunchedEffect(preamp, animateCurve) {
        val target = preamp.toFloat()
        if (!animateCurve) {
            animatedPreamp.snapTo(target)
        } else {
            animatedPreamp.animateTo(target, tween(CurveMorphMs, easing = FastOutSlowInEasing))
        }
    }

    val curveCache = remember { EqualizerCurvePathCache() }
    val latestBands by rememberUpdatedState(bands)
    val latestOnBandChange by rememberUpdatedState(onBandChange)
    val latestMotion by rememberUpdatedState(motionUi)

    val stageShape = when {
        material -> MaterialTheme.shapes.large
        clay -> RoundedCornerShape(ClaySurfaceRadius)
        else -> RoundedCornerShape(Radii.feature)
    }
    val stageBg = when {
        material -> MaterialTheme.colorScheme.surfaceContainerLow
        clay -> colors.raised
        lilac -> colors.glassSolid
        else -> colors.surface
    }
    val stageBorder = when {
        material -> MaterialTheme.colorScheme.outlineVariant
        clay -> clayBorderColor(OpenfyTheme.clay)
        lilac -> glassCardBorderColor(OpenfyTheme.style, OpenfyTheme.tokens)
        else -> colors.line
    }
    val accentColor = if (material) MaterialTheme.colorScheme.primary else colors.accent
    val onAccentColor = if (material) MaterialTheme.colorScheme.onPrimary else colors.onAccent
    val accentTextColor = when {
        isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark) -> glassAccentInk(OpenfyTheme.style, OpenfyTheme.isDark, OpenfyTheme.tokens, colors.accent)
        material -> MaterialTheme.colorScheme.primary
        else -> colors.accent
    }
    val centerLineColor = when {
        material -> MaterialTheme.colorScheme.outline.copy(alpha = 0.65f)
        clay -> clayBorderColor(OpenfyTheme.clay).copy(alpha = 0.55f)
        else -> colors.textMuted.copy(alpha = 0.45f)
    }
    val gridLineColor = when {
        material -> MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.65f)
        clay -> colors.textMuted.copy(alpha = 0.18f)
        else -> colors.textMuted.copy(alpha = 0.16f)
    }
    val trackBgColor = when {
        material -> MaterialTheme.colorScheme.surfaceContainerHighest
        clay -> claySwitchOffTrackColor(OpenfyTheme.clay)
        else -> colors.raised
    }
    val fillTopAlpha = if (OpenfyTheme.isDark) 0.24f else 0.17f
    val fillBottomAlpha = if (OpenfyTheme.isDark) 0.03f else 0.02f

    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        // Section header + live active readout or on/off status
        Row(
            Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Text(
                strings.t("settings.equalizer.bands"),
                style = typography.titleSmall,
                color = colors.text,
                modifier = Modifier.semantics { heading() }
            )
            if (activeBand != null) {
                val gainText = strings.t(
                    "settings.equalizer.gain",
                    "value" to EqualizerCurveMath.formatGainValue(bands.getOrElse(activeBand) { 0.0 })
                )
                val freqText = EqualizerCurveMath.bandAccessibleFrequency(activeBand, strings)
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Text(
                        freqText,
                        color = colors.textMuted,
                        style = typography.labelMedium
                    )
                    Text(
                        gainText,
                        color = accentTextColor,
                        style = typography.labelMedium.copy(
                            fontWeight = FontWeight.SemiBold,
                            fontFeatureSettings = "tnum"
                        )
                    )
                }
            } else {
                Text(
                    strings.t(if (enabled) "settings.equalizer.on" else "settings.equalizer.off"),
                    color = if (enabled) accentTextColor else colors.textMuted,
                    style = typography.labelMedium
                )
            }
        }

        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val isTabletSliders = maxWidth >= TabletSliderBreakpoint
            val stageHeight = if (isTabletSliders) 252.dp else 224.dp
            val scaleGutterDp = ScaleGutterWidth * density.fontScale.coerceIn(1f, 1.45f)
            val stageWidthPx = with(density) { maxWidth.toPx() }
            val stageHeightPx = with(density) { stageHeight.toPx() }
            val gutterPx = with(density) { scaleGutterDp.toPx() }
            val horizPadPx = with(density) { PlotHorizontalPadding.toPx() }
            val vertPadPx = with(density) { PlotVerticalPadding.toPx() }
            val plotLeftPx = gutterPx + horizPadPx
            val plotRightPx = (stageWidthPx - horizPadPx).coerceAtLeast(plotLeftPx + 1f)
            val plotWidthPx = (plotRightPx - plotLeftPx).coerceAtLeast(1f)
            val plotTopPx = vertPadPx
            val plotHeightPx = (stageHeightPx - vertPadPx * 2f).coerceAtLeast(1f)

            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .height(stageHeight)
                        .clip(stageShape)
                        .background(stageBg, stageShape)
                        .border(1.dp, stageBorder, stageShape)
                        .pointerInput(plotLeftPx, plotWidthPx, plotTopPx, plotHeightPx) {
                            val touchSlop = viewConfiguration.touchSlop
                            val doubleTapWindowMs = viewConfiguration.doubleTapTimeoutMillis
                            var lastTapTime = 0L
                            var lastTapBand = -1

                            awaitEachGesture {
                                val down = awaitFirstDown(requireUnconsumed = false)
                                val downXFrac = ((down.position.x - plotLeftPx) / plotWidthPx).coerceIn(0f, 1f)
                                val bandIndex = EqualizerCurveMath.nearestBandIndex(downXFrac)
                                // Claim the gesture only when it starts on a band handle (48 dp hit area). Anything else is
                                // left untouched so the surrounding screen scrolls, notably in landscape.
                                val hitHalf = 24.dp.toPx()
                                val handleX = plotLeftPx + EqualizerCurveMath.BAND_NORMALIZED_X[bandIndex] * plotWidthPx
                                val handleY = plotTopPx + EqualizerCurveMath.dbToNormalizedY(latestBands.getOrElse(bandIndex) { 0.0 }) * plotHeightPx
                                if (abs(down.position.x - handleX) > hitHalf || abs(down.position.y - handleY) > hitHalf) {
                                    return@awaitEachGesture
                                }
                                var totalDx = 0f
                                var totalDy = 0f
                                var dragLocked = false
                                var horizontalRejected = false
                                var lastCommittedDb = latestBands.getOrElse(bandIndex) { 0.0 }

                                while (true) {
                                    val event = awaitPointerEvent()
                                    val change = event.changes.firstOrNull { it.id == down.id }
                                        ?: event.changes.firstOrNull()
                                        ?: break
                                    if (!change.pressed) {
                                        if (dragLocked) {
                                            draggingBand = null
                                        } else if (!horizontalRejected) {
                                            val now = change.uptimeMillis
                                            if (lastTapBand == bandIndex && (now - lastTapTime) <= doubleTapWindowMs) {
                                                lastTapTime = 0L
                                                lastTapBand = -1
                                                latestOnBandChange(bandIndex, 0.0)
                                                MotionHaptics.confirm(view, latestMotion)
                                            } else {
                                                lastTapTime = now
                                                lastTapBand = bandIndex
                                            }
                                        }
                                        break
                                    }

                                    val delta = change.position - change.previousPosition
                                    totalDx += delta.x
                                    totalDy += delta.y

                                    if (!dragLocked && !horizontalRejected) {
                                        val absX = abs(totalDx)
                                        val absY = abs(totalDy)
                                        if (absY > touchSlop * 0.5f && absY >= absX) {
                                            dragLocked = true
                                            draggingBand = bandIndex
                                            MotionHaptics.tick(view, latestMotion)
                                        } else if (absX > touchSlop * 1.4f && absX > absY) {
                                            horizontalRejected = true
                                        }
                                    }

                                    if (dragLocked) {
                                        change.consume()
                                        val yFrac = ((change.position.y - plotTopPx) / plotHeightPx).coerceIn(0f, 1f)
                                        val nextDb = EqualizerCurveMath.yFractionToGainDb(yFrac)
                                        if (nextDb != lastCommittedDb) {
                                            val crossedZero = (lastCommittedDb < 0.0 && nextDb >= 0.0) ||
                                                (lastCommittedDb > 0.0 && nextDb <= 0.0) ||
                                                (nextDb == 0.0 && lastCommittedDb != 0.0)
                                            lastCommittedDb = nextDb
                                            latestOnBandChange(bandIndex, nextDb)
                                            if (crossedZero) MotionHaptics.threshold(view, latestMotion)
                                            else MotionHaptics.tick(view, latestMotion)
                                        }
                                    }
                                }
                            }
                        }
                ) {
                    // Left dB reference scale (+12, 0, -12)
                    Column(
                        Modifier
                            .width(scaleGutterDp)
                            .fillMaxHeight()
                            .padding(vertical = PlotVerticalPadding - 6.dp)
                            .clearAndSetSemantics {},
                        verticalArrangement = Arrangement.SpaceBetween,
                        horizontalAlignment = Alignment.End
                    ) {
                        val scaleStyle = typography.labelSmall.copy(
                            fontSize = 10.sp,
                            fontFeatureSettings = "tnum"
                        )
                        Text("+12", color = colors.textMuted, style = scaleStyle, maxLines = 1, softWrap = false)
                        Text("0", color = colors.textMuted, style = scaleStyle.copy(fontWeight = FontWeight.Medium), maxLines = 1, softWrap = false)
                        Text("-12", color = colors.textMuted, style = scaleStyle, maxLines = 1, softWrap = false)
                    }

                    // Precision acoustic curve & handles Canvas
                    Canvas(Modifier.fillMaxSize().graphicsLayer { alpha = dimAlpha }) {
                        val currentBands = List(Eq.BAND_COUNT) { animatedBands[it].value.toDouble() }
                        val currentPreamp = animatedPreamp.value.toDouble()
                        curveCache.update(
                            bands = currentBands,
                            preamp = currentPreamp,
                            plotLeft = plotLeftPx,
                            plotTop = plotTopPx,
                            plotWidth = plotWidthPx,
                            plotHeight = plotHeightPx
                        )

                        val zeroY = plotTopPx + plotHeightPx * 0.5f
                        val plusSixY = plotTopPx + plotHeightPx * 0.25f
                        val minusSixY = plotTopPx + plotHeightPx * 0.75f
                        val bottomY = plotTopPx + plotHeightPx
                        val plotRight = plotLeftPx + plotWidthPx
                        val hairlinePx = 1.dp.toPx()

                        // Faint +-12 / +-6 horizontal grid
                        drawLine(gridLineColor, Offset(plotLeftPx, plotTopPx), Offset(plotRight, plotTopPx), strokeWidth = hairlinePx)
                        drawLine(gridLineColor, Offset(plotLeftPx, plusSixY), Offset(plotRight, plusSixY), strokeWidth = hairlinePx)
                        drawLine(gridLineColor, Offset(plotLeftPx, minusSixY), Offset(plotRight, minusSixY), strokeWidth = hairlinePx)
                        drawLine(gridLineColor, Offset(plotLeftPx, bottomY), Offset(plotRight, bottomY), strokeWidth = hairlinePx)

                        // Distinct 0 dB center axis
                        drawLine(centerLineColor, Offset(plotLeftPx, zeroY), Offset(plotRight, zeroY), strokeWidth = 1.25.dp.toPx())

                        // Vertical guides (phone) or vertical slider rails (tablet >= 600 dp)
                        val bandXs = EqualizerCurveMath.BAND_NORMALIZED_X
                        if (isTabletSliders) {
                            val railWidth = 4.dp.toPx()
                            val railRadius = CornerRadius(railWidth / 2f, railWidth / 2f)
                            for (i in 0 until Eq.BAND_COUNT) {
                                val x = plotLeftPx + bandXs[i] * plotWidthPx
                                val bandY = plotTopPx + EqualizerCurveMath.dbToNormalizedY(currentBands[i]) * plotHeightPx
                                drawRoundRect(
                                    color = trackBgColor,
                                    topLeft = Offset(x - railWidth / 2f, plotTopPx),
                                    size = Size(railWidth, plotHeightPx),
                                    cornerRadius = railRadius
                                )
                                if (abs(bandY - zeroY) > 1f) {
                                    val barTop = minOf(zeroY, bandY)
                                    val barHeight = abs(bandY - zeroY)
                                    drawRoundRect(
                                        color = accentColor.copy(alpha = 0.80f),
                                        topLeft = Offset(x - railWidth / 2f, barTop),
                                        size = Size(railWidth, barHeight),
                                        cornerRadius = railRadius
                                    )
                                }
                            }
                        } else {
                            for (i in 0 until Eq.BAND_COUNT) {
                                val x = plotLeftPx + bandXs[i] * plotWidthPx
                                val isHighlighted = activeBand == i
                                drawLine(
                                    color = if (isHighlighted) accentColor.copy(alpha = 0.32f) else gridLineColor.copy(alpha = 0.7f),
                                    start = Offset(x, plotTopPx),
                                    end = Offset(x, bottomY),
                                    strokeWidth = if (isHighlighted) 1.5.dp.toPx() else hairlinePx
                                )
                            }
                        }

                        // Softly filled response curve clipped cleanly to plot bounds
                        val strokeWidthPx = 2.5.dp.toPx()
                        clipRect(
                            left = plotLeftPx - strokeWidthPx,
                            top = plotTopPx - strokeWidthPx,
                            right = plotRight + strokeWidthPx,
                            bottom = bottomY + strokeWidthPx
                        ) {
                            drawPath(
                                path = curveCache.fillPath,
                                brush = Brush.verticalGradient(
                                    0f to accentColor.copy(alpha = fillTopAlpha),
                                    0.5f to accentColor.copy(alpha = fillBottomAlpha),
                                    1f to accentColor.copy(alpha = fillTopAlpha * 0.85f),
                                    startY = plotTopPx,
                                    endY = bottomY
                                )
                            )
                            drawPath(
                                path = curveCache.strokePath,
                                color = accentColor,
                                style = Stroke(
                                    width = strokeWidthPx,
                                    cap = StrokeCap.Round,
                                    join = StrokeJoin.Round
                                )
                            )
                        }

                        // 10 interactive band handles / thumbs
                        val baseRadius = if (isTabletSliders) 9.dp.toPx() else 6.5.dp.toPx()
                        val activeRadius = if (isTabletSliders) 11.dp.toPx() else 8.5.dp.toPx()
                        val ringWidth = 2.25.dp.toPx()
                        val haloRadius = if (isTabletSliders) 20.dp.toPx() else 17.dp.toPx()
                        for (i in 0 until Eq.BAND_COUNT) {
                            val x = plotLeftPx + bandXs[i] * plotWidthPx
                            val y = plotTopPx + EqualizerCurveMath.dbToNormalizedY(currentBands[i]) * plotHeightPx
                            val center = Offset(x, y)
                            val isDragging = draggingBand == i
                            val isFocused = focusedBand == i
                            val isNonZero = abs(currentBands[i]) >= 0.25

                            if (isDragging && !isTabletSliders && abs(y - zeroY) > 1f) {
                                drawLine(
                                    color = accentColor.copy(alpha = 0.55f),
                                    start = Offset(x, zeroY),
                                    end = center,
                                    strokeWidth = 2.dp.toPx(),
                                    cap = StrokeCap.Round
                                )
                            }
                            if (isDragging || isFocused) {
                                drawCircle(
                                    color = accentColor.copy(alpha = 0.22f),
                                    radius = haloRadius,
                                    center = center
                                )
                            }
                            if (isDragging) {
                                drawCircle(color = accentColor, radius = activeRadius, center = center)
                                drawCircle(color = onAccentColor, radius = activeRadius * 0.36f, center = center)
                            } else {
                                drawCircle(color = stageBg, radius = baseRadius, center = center)
                                drawCircle(
                                    color = accentColor,
                                    radius = baseRadius,
                                    center = center,
                                    style = Stroke(width = ringWidth)
                                )
                                if (isNonZero) {
                                    drawCircle(color = accentColor, radius = baseRadius * 0.42f, center = center)
                                }
                            }
                            if (isFocused) {
                                drawCircle(
                                    color = colors.focus,
                                    radius = activeRadius + 3.dp.toPx(),
                                    center = center,
                                    style = Stroke(width = 2.dp.toPx())
                                )
                            }
                        }
                    }

                    // 10 TalkBack / keyboard-accessible semantic handle targets (>= 48 dp each)
                    val targetSizePx = with(density) { 48.dp.toPx() }
                    val halfTargetPx = targetSizePx / 2f
                    for (index in 0 until Eq.BAND_COUNT) {
                        val bandDb = bands.getOrElse(index) { 0.0 }
                        val xPx = plotLeftPx + EqualizerCurveMath.BAND_NORMALIZED_X[index] * plotWidthPx
                        val yPx = plotTopPx + EqualizerCurveMath.dbToNormalizedY(bandDb) * plotHeightPx
                        val clampedLeft = (xPx - halfTargetPx).coerceIn(0f, (stageWidthPx - targetSizePx).coerceAtLeast(0f))
                        val clampedTop = (yPx - halfTargetPx).coerceIn(0f, (stageHeightPx - targetSizePx).coerceAtLeast(0f))
                        val bandLabel = EqualizerCurveMath.bandAccessibleLabel(index, strings)
                        val gainLabel = strings.t(
                            "settings.equalizer.gain",
                            "value" to EqualizerCurveMath.formatGainValue(bandDb)
                        )
                        val resetLabel = strings.t("settings.equalizer.reset")
                        val bandState = if (enabled) gainLabel else gainLabel + ", " + strings.t("settings.equalizer.off")

                        Box(
                            Modifier
                                .offset { IntOffset(clampedLeft.roundToInt(), clampedTop.roundToInt()) }
                                .size(48.dp)
                                .onFocusChanged { state ->
                                    if (state.isFocused) focusedBand = index
                                    else if (focusedBand == index) focusedBand = null
                                }
                                .focusable()
                                .onPreviewKeyEvent { keyEvent ->
                                    if (keyEvent.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                                    when (keyEvent.key) {
                                        Key.DirectionUp -> {
                                            val next = EqualizerCurveMath.snapGainDb(bandDb + EqualizerCurveMath.STEP_DB)
                                            onBandChange(index, next)
                                            MotionHaptics.tick(view, motionUi)
                                            true
                                        }
                                        Key.DirectionDown -> {
                                            val next = EqualizerCurveMath.snapGainDb(bandDb - EqualizerCurveMath.STEP_DB)
                                            onBandChange(index, next)
                                            MotionHaptics.tick(view, motionUi)
                                            true
                                        }
                                        // Reset is deliberate: 0 or Delete here, double tap by touch. Enter and Space do nothing.
                                        Key.Zero, Key.NumPad0, Key.Delete -> {
                                            onBandChange(index, 0.0)
                                            MotionHaptics.confirm(view, motionUi)
                                            true
                                        }
                                        else -> false
                                    }
                                }
                                .semantics(mergeDescendants = true) {
                                    contentDescription = bandLabel
                                    stateDescription = bandState
                                    progressBarRangeInfo = ProgressBarRangeInfo(
                                        current = bandDb.toFloat(),
                                        range = EqualizerCurveMath.MIN_GAIN_DB.toFloat()..EqualizerCurveMath.MAX_GAIN_DB.toFloat(),
                                        steps = EqualizerCurveMath.SLIDER_STEPS
                                    )
                                    setProgress { targetValue ->
                                        val snapped = EqualizerCurveMath.snapGainDb(targetValue.toDouble())
                                        onBandChange(index, snapped)
                                        true
                                    }
                                    customActions = listOf(
                                        CustomAccessibilityAction(resetLabel) {
                                            onBandChange(index, 0.0)
                                            true
                                        }
                                    )
                                }
                        )
                    }

                    // Live floating dB readout pill while dragging
                    val dragged = draggingBand
                    if (dragged != null) {
                        val db = bands.getOrElse(dragged) { 0.0 }
                        val gainText = strings.t(
                            "settings.equalizer.gain",
                            "value" to EqualizerCurveMath.formatGainValue(db)
                        )
                        val handleXPx = plotLeftPx + EqualizerCurveMath.BAND_NORMALIZED_X[dragged] * plotWidthPx
                        val handleYPx = plotTopPx + EqualizerCurveMath.dbToNormalizedY(db) * plotHeightPx
                        val pillW = with(density) { 64.dp.toPx() }
                        val pillH = with(density) { 26.dp.toPx() }
                        val pillX = (handleXPx - pillW / 2f).coerceIn(plotLeftPx, (plotRightPx - pillW).coerceAtLeast(plotLeftPx))
                        val aboveY = handleYPx - pillH - with(density) { 18.dp.toPx() }
                        val pillY = if (aboveY >= with(density) { 6.dp.toPx() }) aboveY
                        else (handleYPx + with(density) { 18.dp.toPx() }).coerceAtMost(stageHeightPx - pillH - with(density) { 6.dp.toPx() })

                        Box(
                            Modifier
                                .offset { IntOffset(pillX.roundToInt(), pillY.roundToInt()) }
                                .clip(CircleShape)
                                .background(accentColor)
                                .padding(horizontal = 10.dp, vertical = 4.dp)
                                .clearAndSetSemantics {}
                        ) {
                            Text(
                                text = gainText,
                                color = onAccentColor,
                                style = typography.labelSmall.copy(
                                    fontWeight = FontWeight.SemiBold,
                                    fontFeatureSettings = "tnum"
                                ),
                                maxLines = 1
                            )
                        }
                    }
                }

                // 10 frequency labels aligned pixel-for-pixel under the 10 band handles
                BandFrequencyLabelsRow(
                    plotLeftPx = plotLeftPx,
                    plotWidthPx = plotWidthPx,
                    activeBand = activeBand,
                    activeColor = accentTextColor,
                    mutedColor = colors.textMuted
                )
            }
        }
    }
}

@Composable
private fun BandFrequencyLabelsRow(
    plotLeftPx: Float,
    plotWidthPx: Float,
    activeBand: Int?,
    activeColor: Color,
    mutedColor: Color
) {
    val labelStyle = MaterialTheme.typography.labelSmall.copy(
        fontSize = 10.sp,
        lineHeight = 13.sp,
        fontFeatureSettings = "tnum"
    )
    Layout(
        modifier = Modifier
            .fillMaxWidth()
            .clearAndSetSemantics {},
        content = {
            EqualizerCurveMath.BAND_SHORT_LABELS.forEachIndexed { index, label ->
                val isActive = activeBand == index
                Text(
                    text = label,
                    color = if (isActive) activeColor else mutedColor,
                    style = labelStyle.copy(
                        fontWeight = if (isActive) FontWeight.SemiBold else FontWeight.Normal
                    ),
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    softWrap = false
                )
            }
        }
    ) { measurables, constraints ->
        val childConstraints = constraints.copy(minWidth = 0, minHeight = 0)
        val placeables = measurables.map { it.measure(childConstraints) }
        val rowHeight = placeables.maxOfOrNull { it.height } ?: 0
        val width = constraints.maxWidth
        val bandXs = EqualizerCurveMath.BAND_NORMALIZED_X
        val minGapPx = 2.dp.roundToPx()
        // Stagger onto two micro-rows at large font scales so labels never collide horizontally.
        var needsStagger = false
        var prevRight = Int.MIN_VALUE
        for (index in placeables.indices) {
            val centerX = plotLeftPx + bandXs[index] * plotWidthPx
            val left = (centerX - placeables[index].width / 2f).roundToInt()
                .coerceIn(0, (width - placeables[index].width).coerceAtLeast(0))
            if (index > 0 && left < prevRight + minGapPx) {
                needsStagger = true
                break
            }
            prevRight = left + placeables[index].width
        }
        val rowGapPx = if (needsStagger) 2.dp.roundToPx() else 0
        val totalHeight = if (needsStagger) rowHeight * 2 + rowGapPx else rowHeight
        layout(width, totalHeight) {
            placeables.forEachIndexed { index, placeable ->
                val centerX = plotLeftPx + bandXs[index] * plotWidthPx
                val x = (centerX - placeable.width / 2f)
                    .roundToInt()
                    .coerceIn(0, (width - placeable.width).coerceAtLeast(0))
                val y = if (needsStagger && index % 2 == 1) {
                    rowHeight + rowGapPx + (rowHeight - placeable.height) / 2
                } else {
                    (rowHeight - placeable.height) / 2
                }
                placeable.placeRelative(x, y)
            }
        }
    }
}

@Composable
private fun PreampControl(
    preamp: Double,
    enabled: Boolean,
    dimAlpha: Float,
    onPreampChange: (Double) -> Unit
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val typography = MaterialTheme.typography
    val view = LocalView.current
    val motionUi = LocalMotionUiConfig.current

    val title = strings.t("settings.equalizer.preamp")
    val formattedValue = strings.t(
        "settings.equalizer.gain",
        "value" to EqualizerCurveMath.formatGainValue(preamp)
    )
    val valueColor = when {
        abs(preamp) < 0.05 -> colors.textMuted
        isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark) -> glassAccentInk(OpenfyTheme.style, OpenfyTheme.isDark, OpenfyTheme.tokens, colors.accent)
        material -> MaterialTheme.colorScheme.primary
        else -> colors.accent
    }
    val sliderColors = when {
        material -> SliderDefaults.colors(
            activeTickColor = Color.Transparent,
            inactiveTickColor = Color.Transparent
        )
        clay -> SliderDefaults.colors(
            thumbColor = colors.accent,
            activeTrackColor = colors.accent,
            inactiveTrackColor = claySwitchOffTrackColor(OpenfyTheme.clay),
            activeTickColor = Color.Transparent,
            inactiveTickColor = Color.Transparent
        )
        else -> SliderDefaults.colors(
            thumbColor = colors.accent,
            activeTrackColor = colors.accent,
            inactiveTrackColor = colors.raised,
            activeTickColor = Color.Transparent,
            inactiveTickColor = Color.Transparent
        )
    }
    val centerMarkColor = if (material) MaterialTheme.colorScheme.outline else colors.textMuted.copy(alpha = 0.55f)
    val resetLabel = strings.t("settings.equalizer.reset")

    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(
            Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Text(
                title,
                style = typography.titleSmall,
                color = colors.text,
                modifier = Modifier.semantics { heading() }
            )
            Text(
                formattedValue,
                color = valueColor,
                style = typography.bodyMedium.copy(
                    fontWeight = FontWeight.SemiBold,
                    fontFeatureSettings = "tnum"
                )
            )
        }
        Text(
            strings.t("settings.equalizer.preampDesc"),
            color = colors.textMuted,
            style = typography.bodySmall
        )
        Box(
            Modifier
                .fillMaxWidth()
                .drawBehind {
                    val centerX = size.width / 2f
                    val tickHalf = 6.dp.toPx()
                    val centerY = size.height / 2f
                    drawLine(
                        color = centerMarkColor,
                        start = Offset(centerX, centerY - tickHalf),
                        end = Offset(centerX, centerY + tickHalf),
                        strokeWidth = 1.5.dp.toPx(),
                        cap = StrokeCap.Round
                    )
                }
        ) {
            Slider(
                value = preamp.toFloat().coerceIn(
                    EqualizerCurveMath.MIN_GAIN_DB.toFloat(),
                    EqualizerCurveMath.MAX_GAIN_DB.toFloat()
                ),
                onValueChange = { raw ->
                    val snapped = EqualizerCurveMath.snapGainDb(raw.toDouble())
                    if (snapped != preamp) {
                        val crossedZero = (preamp < 0.0 && snapped >= 0.0) ||
                            (preamp > 0.0 && snapped <= 0.0) ||
                            (snapped == 0.0 && preamp != 0.0)
                        onPreampChange(snapped)
                        if (crossedZero) MotionHaptics.threshold(view, motionUi)
                        else MotionHaptics.tick(view, motionUi)
                    }
                },
                valueRange = EqualizerCurveMath.MIN_GAIN_DB.toFloat()..EqualizerCurveMath.MAX_GAIN_DB.toFloat(),
                steps = EqualizerCurveMath.SLIDER_STEPS,
                colors = sliderColors,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .graphicsLayer { alpha = dimAlpha }
                    .openfyFocusRing(RoundedCornerShape(12.dp))
                    .semantics {
                        contentDescription = title
                        stateDescription = if (enabled) formattedValue else formattedValue + ", " + strings.t("settings.equalizer.off")
                        customActions = listOf(
                            CustomAccessibilityAction(resetLabel) {
                                onPreampChange(0.0)
                                true
                            }
                        )
                    }
            )
        }
        Row(
            Modifier
                .fillMaxWidth()
                .clearAndSetSemantics {},
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            val scaleStyle = typography.labelSmall.copy(fontFeatureSettings = "tnum")
            Text(strings.t("settings.equalizer.gain", "value" to "-12"), color = colors.textMuted, style = scaleStyle)
            Text(strings.t("settings.equalizer.gain", "value" to "0"), color = colors.textMuted, style = scaleStyle)
            Text(strings.t("settings.equalizer.gain", "value" to "+12"), color = colors.textMuted, style = scaleStyle)
        }
    }
}

@Composable
private fun EqualizerActionRow(
    canReset: Boolean,
    activeCustomPreset: CustomPreset?,
    onReset: () -> Unit,
    onSave: () -> Unit,
    onRename: (CustomPreset) -> Unit,
    onDelete: (CustomPreset) -> Unit
) {
    val strings = LocalStrings.current
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val material = OpenfyTheme.material

    FlowRow(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        if (clay) {
            ClayPrimaryButton(onClick = onSave) {
                Text(strings.t("settings.equalizer.save"))
            }
        } else {
            Button(
                onClick = onSave,
                modifier = Modifier
                    .heightIn(min = 48.dp)
                    .openfyFocusRing(CircleShape)
            ) {
                Text(strings.t("settings.equalizer.save"))
            }
        }

        SettingsSecondaryButton(onClick = onReset, enabled = canReset) {
            Text(strings.t("settings.equalizer.reset"))
        }

        if (activeCustomPreset != null) {
            if (material) {
                OutlinedButton(
                    onClick = { onRename(activeCustomPreset) },
                    modifier = Modifier
                        .heightIn(min = 48.dp)
                        .openfyFocusRing(CircleShape)
                ) {
                    Text(strings.t("common.rename"))
                }
            } else {
                SettingsSecondaryButton(onClick = { onRename(activeCustomPreset) }) {
                    Text(strings.t("common.rename"))
                }
            }

            TextButton(
                onClick = { onDelete(activeCustomPreset) },
                colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error),
                modifier = Modifier
                    .heightIn(min = 48.dp)
                    .openfyFocusRing(CircleShape)
            ) {
                Text(strings.t("common.delete"))
            }
        }
    }
}

@Composable
private fun PresetNameDialog(
    mode: PresetDialogMode,
    onDismiss: () -> Unit,
    onSubmit: (String) -> Result<Unit>,
    onSuccess: () -> Unit
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val lilac = OpenfyTheme.isGlass
    val initialName = (mode as? PresetDialogMode.Rename)?.preset?.name.orEmpty()
    val stateKey = (mode as? PresetDialogMode.Rename)?.preset?.id ?: "save"
    var name by rememberSaveable(stateKey) { mutableStateOf(initialName) }
    var errorMessage by remember(stateKey) { mutableStateOf<String?>(null) }

    val titleKey = when (mode) {
        PresetDialogMode.Save -> "settings.equalizer.saveTitle"
        is PresetDialogMode.Rename -> "settings.equalizer.renameTitle"
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        shape = if (clay) clayDialogShape() else AlertDialogDefaults.shape,
        containerColor = when {
            clay -> colors.surface
            lilac -> colors.glassSolid
            else -> AlertDialogDefaults.containerColor
        },
        titleContentColor = if (clay) colors.text else AlertDialogDefaults.titleContentColor,
        textContentColor = if (clay) colors.textMuted else AlertDialogDefaults.textContentColor,
        title = { Text(strings.t(titleKey)) },
        text = {
            OutlinedTextField(
                value = name,
                onValueChange = { next ->
                    name = next.take(Eq.MAX_PRESET_NAME)
                    errorMessage = null
                },
                label = { Text(strings.t("settings.equalizer.nameLabel")) },
                placeholder = { Text(strings.t("settings.equalizer.namePlaceholder")) },
                singleLine = true,
                isError = errorMessage != null,
                supportingText = errorMessage?.let { message ->
                    { Text(message, color = MaterialTheme.colorScheme.error) }
                },
                shape = if (clay) RoundedCornerShape(18.dp) else OutlinedTextFieldDefaults.shape,
                colors = if (clay) clayTextFieldColors(colors) else OutlinedTextFieldDefaults.colors(),
                modifier = Modifier.fillMaxWidth()
            )
        },
        confirmButton = {
            TextButton(
                onClick = {
                    val result = onSubmit(name)
                    result.onSuccess {
                        errorMessage = null
                        onSuccess()
                    }.onFailure { err ->
                        errorMessage = (err as? EqualizerException)?.let { e ->
                            if (e.error == EqualizerError.Full) strings.t("settings.equalizer.errors.full", "max" to e.max)
                            else strings.t("settings.equalizer.errors." + e.error.key)
                        } ?: err.message
                    }
                },
                modifier = Modifier.heightIn(min = 48.dp)
            ) {
                Text(strings.t("common.save"))
            }
        },
        dismissButton = {
            TextButton(
                onClick = onDismiss,
                modifier = Modifier.heightIn(min = 48.dp)
            ) {
                Text(strings.t("common.cancel"))
            }
        }
    )
}

@Composable
private fun DeletePresetDialog(
    preset: CustomPreset,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val lilac = OpenfyTheme.isGlass

    AlertDialog(
        onDismissRequest = onDismiss,
        shape = if (clay) clayDialogShape() else AlertDialogDefaults.shape,
        containerColor = when {
            clay -> colors.surface
            lilac -> colors.glassSolid
            else -> AlertDialogDefaults.containerColor
        },
        titleContentColor = if (clay) colors.text else AlertDialogDefaults.titleContentColor,
        textContentColor = if (clay) colors.textMuted else AlertDialogDefaults.textContentColor,
        title = { Text(strings.t("settings.equalizer.deleteTitle", "name" to preset.name)) },
        text = { Text(strings.t("settings.equalizer.deleteDesc")) },
        confirmButton = {
            TextButton(
                onClick = onConfirm,
                colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error),
                modifier = Modifier.heightIn(min = 48.dp)
            ) {
                Text(strings.t("common.delete"))
            }
        },
        dismissButton = {
            TextButton(
                onClick = onDismiss,
                modifier = Modifier.heightIn(min = 48.dp)
            ) {
                Text(strings.t("common.cancel"))
            }
        }
    )
}

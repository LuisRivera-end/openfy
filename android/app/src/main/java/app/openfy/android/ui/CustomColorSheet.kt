package app.openfy.android.ui

import android.graphics.Color as AndroidColor
import android.os.SystemClock
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.util.Locale
import kotlin.math.roundToInt
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private val HueSpectrumColors = listOf(
    Color(0xFFFF0000),
    Color(0xFFFFFF00),
    Color(0xFF00FF00),
    Color(0xFF00FFFF),
    Color(0xFF0000FF),
    Color(0xFFFF00FF),
    Color(0xFFFF0000),
)

internal fun hexToHsv(hex: String): FloatArray {
    val clean = Palette.normalizeSeed(hex) ?: Palette.LILAC_SEED
    val rgb = clean.removePrefix("#").toInt(16)
    val hsv = FloatArray(3)
    AndroidColor.colorToHSV((0xFF shl 24) or rgb, hsv)
    return hsv
}

internal fun hsvToHex(hue: Float, saturation: Float, value: Float): String {
    val h = ((hue % 360f) + 360f) % 360f
    val s = saturation.coerceIn(0f, 1f)
    val v = value.coerceIn(0f, 1f)
    val argb = AndroidColor.HSVToColor(floatArrayOf(h, s, v))
    return String.format(Locale.ROOT, "#%06X", argb and 0xFFFFFF)
}

internal fun colorToHex6(color: Color): String =
    String.format(Locale.ROOT, "#%06X", color.toArgb() and 0xFFFFFF)

internal const val CustomColorLiveThrottleMs: Long = 150L

internal enum class CustomColorDispatchKind {
    /** Keep the candidate local to the sheet preview without updating the app or DataStore. */
    None,
    /** Update the app's in-memory theme preview without writing to DataStore. */
    PreviewApp,
    /** Apply to the app theme and persist to DataStore. */
    Commit,
}

internal data class CustomColorDispatch(
    val kind: CustomColorDispatchKind,
    val choice: ColorChoice.Custom? = null,
    val scheduleTrailingDelayMs: Long = 0L,
)

/**
 * Coordinates live app preview throttling and deferred DataStore commits for [CustomColorBottomSheet].
 *
 * Opening the sheet does not mark the session as interacted, so dismissing without moving a control
 * or applying a hex leaves the previous choice untouched. During drags, app theme updates are
 * throttled to at most once every [throttleMs] milliseconds (plus a trailing flush on pause) and
 * never write to DataStore; persistence happens only on drag end, discrete tap/hex apply, or
 * dismiss with an uncommitted drag.
 */
internal class CustomColorLiveSession(
    private val throttleMs: Long = CustomColorLiveThrottleMs,
) {
    var hasInteracted: Boolean = false
        private set

    private var lastPreviewEmitMs: Long = Long.MIN_VALUE
    private var lastPreviewSeed: String? = null
    private var lastCommittedSeed: String? = null
    private var pendingDragSeed: String? = null

    fun onDragMove(seed: String, nowMs: Long): CustomColorDispatch {
        val normalized = Palette.normalizeSeed(seed) ?: return CustomColorDispatch(CustomColorDispatchKind.None)
        hasInteracted = true
        pendingDragSeed = normalized
        if (normalized == lastPreviewSeed) {
            return CustomColorDispatch(CustomColorDispatchKind.None)
        }
        val elapsed = if (lastPreviewEmitMs == Long.MIN_VALUE) throttleMs else nowMs - lastPreviewEmitMs
        if (elapsed >= throttleMs) {
            lastPreviewEmitMs = nowMs
            lastPreviewSeed = normalized
            return CustomColorDispatch(CustomColorDispatchKind.PreviewApp, ColorChoice.Custom(normalized))
        }
        val remaining = (throttleMs - elapsed).coerceAtLeast(1L)
        return CustomColorDispatch(CustomColorDispatchKind.None, scheduleTrailingDelayMs = remaining)
    }

    fun onTrailingTick(nowMs: Long): CustomColorDispatch {
        val pending = pendingDragSeed ?: return CustomColorDispatch(CustomColorDispatchKind.None)
        if (pending == lastPreviewSeed) {
            return CustomColorDispatch(CustomColorDispatchKind.None)
        }
        val elapsed = if (lastPreviewEmitMs == Long.MIN_VALUE) throttleMs else nowMs - lastPreviewEmitMs
        if (elapsed < throttleMs) {
            val remaining = (throttleMs - elapsed).coerceAtLeast(1L)
            return CustomColorDispatch(CustomColorDispatchKind.None, scheduleTrailingDelayMs = remaining)
        }
        lastPreviewEmitMs = nowMs
        lastPreviewSeed = pending
        return CustomColorDispatch(CustomColorDispatchKind.PreviewApp, ColorChoice.Custom(pending))
    }

    fun onDragEnd(nowMs: Long): CustomColorDispatch {
        val pending = pendingDragSeed ?: return CustomColorDispatch(CustomColorDispatchKind.None)
        pendingDragSeed = null
        return finalizeSelection(pending, nowMs)
    }

    fun onImmediateApply(seed: String, nowMs: Long): CustomColorDispatch {
        val normalized = Palette.normalizeSeed(seed) ?: return CustomColorDispatch(CustomColorDispatchKind.None)
        hasInteracted = true
        pendingDragSeed = null
        return finalizeSelection(normalized, nowMs)
    }

    fun onDismiss(nowMs: Long): CustomColorDispatch {
        if (!hasInteracted) return CustomColorDispatch(CustomColorDispatchKind.None)
        val pending = pendingDragSeed ?: return CustomColorDispatch(CustomColorDispatchKind.None)
        pendingDragSeed = null
        return finalizeSelection(pending, nowMs)
    }

    private fun finalizeSelection(normalized: String, nowMs: Long): CustomColorDispatch {
        if (normalized == lastCommittedSeed) {
            return if (normalized != lastPreviewSeed) {
                lastPreviewEmitMs = nowMs
                lastPreviewSeed = normalized
                CustomColorDispatch(CustomColorDispatchKind.PreviewApp, ColorChoice.Custom(normalized))
            } else {
                CustomColorDispatch(CustomColorDispatchKind.None)
            }
        }
        lastPreviewEmitMs = nowMs
        lastPreviewSeed = normalized
        lastCommittedSeed = normalized
        return CustomColorDispatch(CustomColorDispatchKind.Commit, ColorChoice.Custom(normalized))
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun CustomColorBottomSheet(
    styleId: String,
    styleName: String,
    dark: Boolean,
    initialSeed: String,
    isCurrentlyCustom: Boolean,
    onPreviewLive: (ColorChoice.Custom) -> Unit,
    onCommit: (ColorChoice.Custom) -> Unit,
    onDismiss: () -> Unit,
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val tokens = OpenfyTheme.tokens
    val clay = OpenfyTheme.clay
    val isClay = OpenfyTheme.isClay
    val isMinimal = OpenfyTheme.isMinimal
    val isGlassStyle = OpenfyTheme.isGlass
    val isMaterial = OpenfyTheme.material
    val reduced = LocalReducedMotion.current
    val keyboard = LocalSoftwareKeyboardController.current
    val typography = MaterialTheme.typography

    val openingSeed = remember(styleId) { Palette.normalizeSeed(initialSeed) ?: Palette.LILAC_SEED }
    val openedAsCustom = remember(styleId) { isCurrentlyCustom }
    val initialHsv = remember(styleId) { hexToHsv(openingSeed) }
    var hue by remember(styleId) { mutableFloatStateOf(initialHsv[0]) }
    var sat by remember(styleId) { mutableFloatStateOf(initialHsv[1]) }
    var value by remember(styleId) { mutableFloatStateOf(initialHsv[2]) }
    var currentSeed by remember(styleId) { mutableStateOf(openingSeed) }
    var hexInput by remember(styleId) { mutableStateOf(openingSeed.removePrefix("#")) }
    var hexError by remember(styleId) { mutableStateOf<String?>(null) }
    var hasUserChanged by remember(styleId) { mutableStateOf(false) }

    val session = remember(styleId) { CustomColorLiveSession() }
    val coroutineScope = rememberCoroutineScope()
    var trailingPreviewJob by remember(styleId) { mutableStateOf<Job?>(null) }
    val latestOnPreviewLive by rememberUpdatedState(onPreviewLive)
    val latestOnCommit by rememberUpdatedState(onCommit)

    val modeName = if (dark) ModeDark else ModeLight

    // Derive live preview palette & adjusted flag for the active style and mode.
    val previewResolved = remember(styleId, dark, currentSeed) {
        resolveTheme(
            theme = styleId,
            mode = modeName,
            systemDark = dark,
            dynamic = false,
            sdkInt = 31,
            themeColors = mapOf(styleId to ColorChoice.Custom(currentSeed)),
        ) { null }
    }
    val showAdjustedNotice = previewResolved.adjusted && styleId != ThemeMaterial &&
        (openedAsCustom || hasUserChanged)

    fun dispatch(result: CustomColorDispatch) {
        when (result.kind) {
            CustomColorDispatchKind.PreviewApp -> {
                trailingPreviewJob?.cancel()
                trailingPreviewJob = null
                result.choice?.let(latestOnPreviewLive)
            }
            CustomColorDispatchKind.Commit -> {
                trailingPreviewJob?.cancel()
                trailingPreviewJob = null
                result.choice?.let(latestOnCommit)
            }
            CustomColorDispatchKind.None -> {
                val delayMs = result.scheduleTrailingDelayMs
                if (delayMs > 0L && trailingPreviewJob?.isActive != true) {
                    trailingPreviewJob = coroutineScope.launch {
                        delay(delayMs)
                        trailingPreviewJob = null
                        val trailing = session.onTrailingTick(SystemClock.uptimeMillis())
                        if (trailing.kind != CustomColorDispatchKind.None || trailing.scheduleTrailingDelayMs > 0L) {
                            dispatch(trailing)
                        }
                    }
                }
            }
        }
    }

    fun updateCandidateFromHsv(nextHue: Float, nextSat: Float, nextVal: Float): String {
        hue = ((nextHue % 360f) + 360f) % 360f
        sat = nextSat.coerceIn(0f, 1f)
        value = nextVal.coerceIn(0f, 1f)
        val nextHex = hsvToHex(hue, sat, value)
        currentSeed = nextHex
        hexInput = nextHex.removePrefix("#")
        hexError = null
        hasUserChanged = true
        return nextHex
    }

    fun handleDragMove(nextHue: Float, nextSat: Float, nextVal: Float) {
        val nextHex = updateCandidateFromHsv(nextHue, nextSat, nextVal)
        dispatch(session.onDragMove(nextHex, SystemClock.uptimeMillis()))
    }

    fun handleDragEnd() {
        dispatch(session.onDragEnd(SystemClock.uptimeMillis()))
    }

    fun handleDiscreteHsvApply(nextHue: Float, nextSat: Float, nextVal: Float) {
        val nextHex = updateCandidateFromHsv(nextHue, nextSat, nextVal)
        dispatch(session.onImmediateApply(nextHex, SystemClock.uptimeMillis()))
    }

    fun submitHexInput() {
        val normalized = Palette.normalizeSeed(hexInput)
        if (normalized == null) {
            hexError = strings.tColor("settings.personalization.color.invalidHex")
            return
        }
        hexError = null
        val hsv = hexToHsv(normalized)
        hue = hsv[0]
        sat = hsv[1]
        value = hsv[2]
        currentSeed = normalized
        hexInput = normalized.removePrefix("#")
        hasUserChanged = true
        dispatch(session.onImmediateApply(normalized, SystemClock.uptimeMillis()))
        keyboard?.hide()
    }

    fun flushBeforeDismiss() {
        trailingPreviewJob?.cancel()
        trailingPreviewJob = null
        val pending = session.onDismiss(SystemClock.uptimeMillis())
        when (pending.kind) {
            CustomColorDispatchKind.Commit -> pending.choice?.let(latestOnCommit)
            CustomColorDispatchKind.PreviewApp -> pending.choice?.let(latestOnPreviewLive)
            CustomColorDispatchKind.None -> Unit
        }
    }

    DisposableEffect(styleId) {
        onDispose { flushBeforeDismiss() }
    }

    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val sheetBg = when {
        isMinimal -> colors.surface
        isClay -> colors.surface
        isGlassStyle -> colors.glassSolid
        isMaterial -> MaterialTheme.colorScheme.surfaceContainerLow
        else -> colors.surface
    }

    ModalBottomSheet(
        onDismissRequest = {
            flushBeforeDismiss()
            onDismiss()
        },
        sheetState = sheetState,
        shape = when {
            isMinimal -> MinimalSheetShape
            isClay -> claySheetShape(clay)
            else -> BottomSheetDefaults.ExpandedShape
        },
        tonalElevation = if (isMinimal) 0.dp else BottomSheetDefaults.Elevation,
        scrimColor = if (isMinimal) minimalScrimColor(colors) else BottomSheetDefaults.ScrimColor,
        containerColor = sheetBg,
        contentColor = colors.text,
        dragHandle = when {
            isMinimal -> null
            isClay -> ({ BottomSheetDefaults.DragHandle(color = clayBorderColor(clay)) })
            else -> ({ BottomSheetDefaults.DragHandle() })
        },
    ) {
        Column(
            Modifier
                .fillMaxWidth()
                .then(if (isMinimal) Modifier.minimalSheetTopBorder(minimalControlBorderColor(tokens)) else Modifier)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = Gutter)
                .padding(top = if (isMinimal) 12.dp else 0.dp, bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            if (isMinimal) {
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    Box(Modifier.size(width = 36.dp, height = 2.dp).background(minimalControlBorderColor(tokens)))
                }
            }

            // Header: title + current seed hex pill
            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    strings.tColor("settings.personalization.color.customTitle"),
                    style = typography.titleMedium.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.text,
                    modifier = Modifier.semantics { heading() },
                )
                val badgeShape = if (isMinimal) MinimalControlShape else CircleShape
                Row(
                    Modifier
                        .clip(badgeShape)
                        .background(if (isClay) clay.well else colors.raised, badgeShape)
                        .border(
                            1.dp,
                            when {
                                isMinimal -> minimalControlBorderColor(tokens)
                                isClay -> clay.boundary
                                else -> colors.line
                            },
                            badgeShape,
                        )
                        .padding(horizontal = 10.dp, vertical = 5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                ) {
                    Box(
                        Modifier
                            .size(14.dp)
                            .clip(CircleShape)
                            .background(parsePaletteColor(currentSeed, colors.accent))
                            .border(1.dp, colors.line, CircleShape)
                    )
                    Text(
                        currentSeed,
                        color = colors.text,
                        style = typography.labelMedium.copy(fontWeight = FontWeight.SemiBold),
                    )
                }
            }

            // 2D Tone area (saturation x brightness/value)
            val toneShape = when {
                isMinimal -> MinimalPanelShape
                isClay -> clayArtShape(clay)
                else -> RoundedCornerShape(16.dp)
            }
            val toneLabel = strings.tColor("settings.personalization.color.tone")
            val pureHueColor = remember(hue) {
                Color(AndroidColor.HSVToColor(floatArrayOf(hue, 1f, 1f)))
            }
            val pickedSeedColor = remember(currentSeed) { parsePaletteColor(currentSeed, colors.accent) }
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(164.dp)
                    .clip(toneShape)
                    .border(
                        width = if (isClay) 1.5.dp else 1.dp,
                        color = when {
                            isMinimal -> minimalControlBorderColor(tokens)
                            isClay -> clay.boundary
                            else -> colors.line
                        },
                        shape = toneShape,
                    )
                    .semantics {
                        contentDescription = toneLabel
                        stateDescription = currentSeed
                    }
                    .pointerInput(styleId) {
                        detectTapGestures { pos ->
                            val s = (pos.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)
                            val v = (1f - pos.y / size.height.coerceAtLeast(1)).coerceIn(0f, 1f)
                            handleDiscreteHsvApply(hue, s, v)
                        }
                    }
                    .pointerInput(styleId) {
                        detectDragGestures(
                            onDragStart = { pos ->
                                val s = (pos.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)
                                val v = (1f - pos.y / size.height.coerceAtLeast(1)).coerceIn(0f, 1f)
                                handleDragMove(hue, s, v)
                            },
                            onDragEnd = { handleDragEnd() },
                            onDragCancel = { handleDragEnd() },
                            onDrag = { change, _ ->
                                change.consume()
                                val s = (change.position.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)
                                val v = (1f - change.position.y / size.height.coerceAtLeast(1)).coerceIn(0f, 1f)
                                handleDragMove(hue, s, v)
                            },
                        )
                    },
            ) {
                Canvas(Modifier.fillMaxSize()) {
                    drawRect(color = pureHueColor)
                    drawRect(brush = Brush.horizontalGradient(listOf(Color.White, Color.Transparent)))
                    drawRect(brush = Brush.verticalGradient(listOf(Color.Transparent, Color.Black)))
                    val cx = (sat * size.width).coerceIn(0f, size.width)
                    val cy = ((1f - value) * size.height).coerceIn(0f, size.height)
                    val r = 11.dp.toPx()
                    drawCircle(color = Color.Black.copy(alpha = 0.40f), radius = r + 2.dp.toPx(), center = Offset(cx, cy))
                    drawCircle(color = pickedSeedColor, radius = r, center = Offset(cx, cy))
                    drawCircle(color = Color.White, radius = r, center = Offset(cx, cy), style = Stroke(width = 3.dp.toPx()))
                }
            }

            // Hue slider with spectrum track + accessible Slider control
            val hueLabel = strings.tColor("settings.personalization.color.hue")
            val hueDegrees = hue.roundToInt().coerceIn(0, 360)
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(hueLabel, color = colors.textMuted, style = typography.labelLarge)
                    Text("$hueDegrees°", color = colors.text, style = typography.labelLarge.copy(fontWeight = FontWeight.SemiBold))
                }
                Box(
                    Modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    val trackShape = if (isMinimal) MinimalControlShape else CircleShape
                    Canvas(
                        Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 10.dp)
                            .height(16.dp)
                            .clip(trackShape)
                            .border(1.dp, if (isClay) clay.boundary else colors.line, trackShape)
                    ) {
                        drawRoundRect(
                            brush = Brush.horizontalGradient(HueSpectrumColors),
                            cornerRadius = CornerRadius(size.height / 2f, size.height / 2f),
                        )
                    }
                    Slider(
                        value = hue,
                        onValueChange = { handleDragMove(it, sat, value) },
                        onValueChangeFinished = { handleDragEnd() },
                        valueRange = 0f..360f,
                        colors = SliderDefaults.colors(
                            thumbColor = Color.White,
                            activeTrackColor = Color.Transparent,
                            inactiveTrackColor = Color.Transparent,
                        ),
                        modifier = Modifier
                            .fillMaxWidth()
                            .semantics {
                                contentDescription = hueLabel
                                stateDescription = "$hueDegrees°"
                            },
                    )
                }
            }

            // Hex input + Aplicar button (applies on IME Done or tap)
            val hexLabel = strings.tColor("settings.personalization.color.hex")
            val applyLabel = strings.tColor("settings.personalization.color.apply")
            val fieldShape = when {
                isMinimal -> MinimalControlShape
                isClay -> clayInputShape(clay)
                else -> RoundedCornerShape(14.dp)
            }
            val fieldColors = when {
                isMinimal -> minimalTextFieldColors(colors, tokens)
                isClay -> clayTextFieldColors(colors, clay)
                else -> OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = colors.accent,
                    unfocusedBorderColor = colors.line,
                    focusedLabelColor = colors.accent,
                    unfocusedLabelColor = colors.textMuted,
                    cursorColor = colors.accent,
                )
            }
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Row(
                    Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    OutlinedTextField(
                        value = hexInput,
                        onValueChange = { raw ->
                            val cleaned = raw.removePrefix("#").filter { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }.take(6).uppercase(Locale.ROOT)
                            hexInput = cleaned
                            hexError = null
                        },
                        label = { Text(hexLabel) },
                        prefix = { Text("#", color = colors.textMuted, fontWeight = FontWeight.SemiBold) },
                        singleLine = true,
                        isError = hexError != null,
                        shape = fieldShape,
                        colors = fieldColors,
                        keyboardOptions = KeyboardOptions(
                            capitalization = KeyboardCapitalization.Characters,
                            autoCorrectEnabled = false,
                            imeAction = ImeAction.Done,
                        ),
                        keyboardActions = KeyboardActions(onDone = { submitHexInput() }),
                        modifier = Modifier.weight(1f),
                    )
                    when {
                        isMinimal -> MinimalPrimaryButton(
                            onClick = ::submitHexInput,
                            contentPadding = PaddingValues(horizontal = 18.dp, vertical = 14.dp),
                        ) { Text(applyLabel) }
                        isClay -> ClayPrimaryButton(onClick = ::submitHexInput) { Text(applyLabel) }
                        else -> Button(
                            onClick = ::submitHexInput,
                            shape = if (isMaterial) MaterialTheme.shapes.medium else CircleShape,
                            colors = ButtonDefaults.buttonColors(
                                containerColor = colors.accent,
                                contentColor = colors.onAccent,
                            ),
                            modifier = Modifier.heightIn(min = 48.dp),
                        ) { Text(applyLabel) }
                    }
                }
                hexError?.let { msg ->
                    Text(
                        msg,
                        color = MaterialTheme.colorScheme.error,
                        style = typography.bodySmall,
                        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                    )
                }
            }

            // Adjusted notice: ONLY for custom colours when Palette.derive reports adjusted = true
            AnimatedVisibility(
                visible = showAdjustedNotice,
                enter = if (reduced) fadeIn(snap()) else fadeIn(tween(160)) + expandVertically(tween(160)),
                exit = if (reduced) fadeOut(snap()) else fadeOut(tween(120)) + shrinkVertically(tween(120)),
            ) {
                AdjustedColorNotice(
                    text = strings.tColor("settings.personalization.color.adjusted"),
                    colors = colors,
                    tokens = tokens,
                    clay = clay,
                    isClay = isClay,
                    isMinimal = isMinimal,
                )
            }

            // Live mini preview of the active style with the derived palette
            val modeLabel = strings.t(if (dark) "settings.personalization.modes.dark" else "settings.personalization.modes.light")
                .lowercase(Locale.ROOT)
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    strings.tColor("settings.personalization.color.previewIn", "style" to styleName, "mode" to modeLabel),
                    color = colors.textMuted,
                    style = typography.labelMedium.copy(fontWeight = FontWeight.SemiBold),
                )
                CustomColorLivePreviewCard(
                    resolved = previewResolved,
                    chipLabel = strings.tColor("settings.personalization.color.previewChip"),
                    accentReadout = strings.tColor("settings.personalization.color.previewAccent", "hex" to colorToHex6(previewResolved.colors.accent)),
                    bgReadout = strings.tColor("settings.personalization.color.previewBackground", "hex" to colorToHex6(previewResolved.colors.bg)),
                )
            }
        }
    }
}

@Composable
internal fun AdjustedColorNotice(
    text: String,
    colors: OpenfyColors,
    tokens: OpenfyStyleTokens,
    clay: OpenfyClayTokens,
    isClay: Boolean,
    isMinimal: Boolean,
    modifier: Modifier = Modifier,
) {
    val shape = when {
        isMinimal -> MinimalControlShape
        isClay -> clayArtShape(clay)
        else -> RoundedCornerShape(14.dp)
    }
    val borderColor = when {
        isMinimal -> minimalControlBorderColor(tokens)
        isClay -> clay.boundary
        else -> colors.line
    }
    Row(
        modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (isMinimal) colors.surface else colors.raised, shape)
            .border(1.dp, borderColor, shape)
            .padding(horizontal = 12.dp, vertical = 10.dp)
            .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(
            Icons.Default.Info,
            contentDescription = null,
            tint = colors.accent,
            modifier = Modifier.size(18.dp),
        )
        Text(
            text,
            color = colors.text,
            style = MaterialTheme.typography.bodySmall,
        )
    }
}

@Composable
private fun CustomColorLivePreviewCard(
    resolved: ResolvedTheme,
    chipLabel: String,
    accentReadout: String,
    bgReadout: String,
) {
    val p = resolved.colors
    val pClay = resolved.clay
    val pStyle = resolved.style
    val isClay = pStyle == OpenfyThemeStyle.Clay
    val isMinimal = pStyle == OpenfyThemeStyle.Minimal
    val shape = when {
        isMinimal -> MinimalPanelShape
        isClay -> clayCardShape(pClay)
        else -> RoundedCornerShape(18.dp)
    }
    val innerShape = when {
        isMinimal -> MinimalControlShape
        isClay -> clayArtShape(pClay)
        else -> RoundedCornerShape(12.dp)
    }
    val outerBorder = when {
        isMinimal -> minimalControlBorderColor(resolved.tokens)
        isClay -> pClay.boundary
        pStyle == OpenfyThemeStyle.Glass -> resolved.tokens.glassBorder
        else -> p.line
    }
    Column(
        Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(p.bg, shape)
            .border(1.dp, outerBorder, shape)
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(
            Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                OpenfyGlyphMark(
                    bg = if (resolved.dark) Color(0xFF09090B) else p.raised,
                    accent = p.accent,
                    modifier = Modifier.size(22.dp),
                )
                Text(
                    "Openfy",
                    color = p.text,
                    style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.Bold),
                )
            }
            val chipShape = if (isMinimal) MinimalControlShape else CircleShape
            Box(
                Modifier
                    .clip(chipShape)
                    .background(if (isMinimal) p.surface else p.accent, chipShape)
                    .then(if (isMinimal) Modifier.border(1.dp, p.text, chipShape) else Modifier)
                    .padding(horizontal = 10.dp, vertical = 4.dp),
            ) {
                Text(
                    chipLabel,
                    color = if (isMinimal) p.text else p.onAccent,
                    style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.SemiBold),
                )
            }
        }

        Row(
            Modifier
                .fillMaxWidth()
                .clip(innerShape)
                .background(p.surface, innerShape)
                .border(1.dp, p.line, innerShape)
                .padding(10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(
                Modifier
                    .size(40.dp)
                    .clip(RoundedCornerShape(if (isMinimal) 4.dp else 10.dp))
                    .background(
                        Brush.linearGradient(listOf(Color(0xFFFF512F), Color(0xFFDD2476), Color(0xFF4A1468)))
                    )
            )
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    "Luz de azotea",
                    color = p.text,
                    style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    "Valeria Solís",
                    color = p.textMuted,
                    style = MaterialTheme.typography.bodySmall,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Box(
                Modifier
                    .size(36.dp)
                    .clip(if (isMinimal) MinimalControlShape else CircleShape)
                    .background(p.accent),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Default.PlayArrow,
                    contentDescription = null,
                    tint = p.onAccent,
                    modifier = Modifier.size(20.dp),
                )
            }
        }

        val railShape = if (isMinimal) MinimalControlShape else CircleShape
        Box(
            Modifier
                .fillMaxWidth()
                .height(if (isMinimal) 3.dp else 6.dp)
                .clip(railShape)
                .background(if (isClay) pClay.well else p.raised),
        ) {
            Box(
                Modifier
                    .fillMaxWidth(0.58f)
                    .fillMaxHeight()
                    .background(p.accent, railShape)
            )
        }

        Row(
            Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(accentReadout, color = p.textMuted, style = MaterialTheme.typography.labelSmall)
            Text(bgReadout, color = p.textMuted, style = MaterialTheme.typography.labelSmall)
        }
    }
}

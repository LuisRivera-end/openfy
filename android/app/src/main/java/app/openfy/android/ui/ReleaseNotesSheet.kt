@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package app.openfy.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch

private val TagNewDarkFg = Color(0xFF7BEA9F)
private val TagNewDarkBg = Color(0x241ED760)
private val TagImprovedDarkFg = Color(0xFF9CC4FF)
private val TagImprovedDarkBg = Color(0x246AA2FF)
private val TagFixedDarkFg = Color(0xFFF2C27B)
private val TagFixedDarkBg = Color(0x24F2A93B)

private val TagNewLightFg = Color(0xFF0F6B30)
private val TagNewLightBg = Color(0x18117A37)
private val TagImprovedLightFg = Color(0xFF1A44B8)
private val TagImprovedLightBg = Color(0x181D4ED8)
private val TagFixedLightFg = Color(0xFF8A4E00)
private val TagFixedLightBg = Color(0x18B4690E)

/**
 * «Novedades» bottom sheet displaying every pending release with its date, summary, and tagged items.
 * Styling follows the active theme's tokens (Material 3 color roles, Glass, Clay, Minimal, or Classic).
 */
@Composable
internal fun ReleaseNotesSheet(
    releases: List<ReleaseNote>,
    sinceVersion: String?,
    onDismiss: () -> Unit,
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val scheme = MaterialTheme.colorScheme
    val isDark = OpenfyTheme.isDark
    val isMaterial = OpenfyTheme.material
    val isClay = OpenfyTheme.isClay
    val isMinimal = OpenfyTheme.isMinimal
    val isGlass = OpenfyTheme.isGlass

    val sheetBg = when {
        isMaterial -> scheme.surfaceContainerLow
        isMinimal -> colors.surface
        isClay -> colors.surface
        isGlass -> colors.glassSolid
        else -> colors.surface
    }
    val primaryInk = if (isMaterial) scheme.onSurface else colors.text
    val mutedInk = if (isMaterial) scheme.onSurfaceVariant else colors.textMuted
    val dividerColor = if (isMaterial) scheme.outlineVariant else colors.line

    val titleText = strings.t("releaseNotes.title").takeIf { it != "releaseNotes.title" } ?: "Novedades"
    val doneText = strings.t("releaseNotes.done").takeIf { it != "releaseNotes.done" } ?: "Entendido"
    val sinceText = sinceVersion?.let { version ->
        val localized = strings.t("releaseNotes.sinceVersion", "version" to version)
        if (localized == "releaseNotes.sinceVersion") "Esto es lo nuevo desde la $version." else localized
    }

    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    fun dismissSheet() {
        scope.launch { sheetState.hide() }.invokeOnCompletion { onDismiss() }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        shape = when {
            isMinimal -> MinimalSheetShape
            isClay -> claySheetShape()
            else -> BottomSheetDefaults.ExpandedShape
        },
        tonalElevation = if (isMinimal) 0.dp else BottomSheetDefaults.Elevation,
        scrimColor = if (isMinimal) minimalScrimColor(colors) else BottomSheetDefaults.ScrimColor,
        containerColor = sheetBg,
        contentColor = primaryInk,
        dragHandle = when {
            isMinimal -> null
            isClay -> ({ BottomSheetDefaults.DragHandle(color = clayBorderColor(OpenfyTheme.clay)) })
            else -> ({ BottomSheetDefaults.DragHandle() })
        },
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .then(
                    if (isMinimal) Modifier.minimalSheetTopBorder(minimalControlBorderColor(OpenfyTheme.tokens))
                    else Modifier,
                )
                .navigationBarsPadding(),
        ) {
            if (isMinimal) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 12.dp, bottom = 4.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Box(
                        Modifier
                            .size(width = 36.dp, height = 2.dp)
                            .background(minimalControlBorderColor(OpenfyTheme.tokens)),
                    )
                }
            }

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = Gutter)
                    .padding(top = if (isMinimal) 8.dp else 4.dp, bottom = 12.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    text = titleText,
                    color = primaryInk,
                    style = MaterialTheme.typography.titleLarge,
                    modifier = Modifier.semantics { heading() },
                )
                if (sinceText != null) {
                    Text(
                        text = sinceText,
                        color = mutedInk,
                        style = MaterialTheme.typography.bodyMedium,
                    )
                }
            }

            if (isMinimal) {
                MinimalHairlineDivider(dividerColor)
            } else {
                HorizontalDivider(color = dividerColor)
            }

            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .heightIn(max = 460.dp),
                contentPadding = PaddingValues(horizontal = Gutter, vertical = 14.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                itemsIndexed(releases, key = { _, release -> release.version }) { index, release ->
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        if (index > 0) {
                            if (isMinimal) {
                                MinimalHairlineDivider(dividerColor)
                            } else {
                                HorizontalDivider(color = dividerColor)
                            }
                            Spacer(Modifier.height(4.dp))
                        }

                        val versionPrefix = strings.t("releaseNotes.versionHeading", "version" to strings.releaseLabel(release.version))
                            .takeIf { it != "releaseNotes.versionHeading" }
                            ?: uiText("android.ui.version", "version" to strings.releaseLabel(release.version))
                        val formattedDate = ReleaseNotes.formatDate(release.date, strings.locale)
                        Text(
                            text = buildAnnotatedString {
                                withStyle(
                                    SpanStyle(
                                        color = primaryInk,
                                        fontWeight = FontWeight.SemiBold,
                                        fontSize = 16.sp,
                                    ),
                                ) {
                                    append(versionPrefix)
                                }
                                withStyle(
                                    SpanStyle(
                                        color = mutedInk,
                                        fontWeight = FontWeight.Normal,
                                        fontSize = 13.sp,
                                    ),
                                ) {
                                    append(" · ")
                                    append(formattedDate)
                                }
                            },
                            modifier = Modifier.semantics { heading() },
                        )

                        release.summary?.takeIf(String::isNotBlank)?.let { summary ->
                            Text(
                                text = summary,
                                color = mutedInk,
                                style = MaterialTheme.typography.bodyMedium.copy(lineHeight = 21.sp),
                            )
                        }

                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(top = 4.dp),
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            release.items.forEach { item ->
                                ReleaseNoteItemRow(
                                    item = item,
                                    strings = strings,
                                    primaryInk = primaryInk,
                                    isDark = isDark,
                                    isMaterial = isMaterial,
                                    isMinimal = isMinimal,
                                )
                            }
                        }
                    }
                }
            }

            if (isMinimal) {
                MinimalHairlineDivider(dividerColor)
            } else {
                HorizontalDivider(color = dividerColor)
            }

            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = Gutter, vertical = 14.dp),
            ) {
                when {
                    isMinimal -> {
                        MinimalPrimaryButton(
                            onClick = ::dismissSheet,
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Text(doneText)
                        }
                    }
                    isClay -> {
                        ClayPrimaryButton(
                            onClick = ::dismissSheet,
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Text(doneText)
                        }
                    }
                    else -> {
                        Button(
                            onClick = ::dismissSheet,
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 48.dp),
                        ) {
                            Text(doneText)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ReleaseNoteItemRow(
    item: ReleaseNoteItem,
    strings: OpenfyStrings,
    primaryInk: Color,
    isDark: Boolean,
    isMaterial: Boolean,
    isMinimal: Boolean,
) {
    val scheme = MaterialTheme.colorScheme
    val (tagFg, tagBg) = when {
        isMaterial -> when (item.type) {
            "improved" -> scheme.onPrimaryContainer to scheme.primaryContainer
            "fixed" -> scheme.onTertiaryContainer to scheme.tertiaryContainer
            else -> scheme.onSecondaryContainer to scheme.secondaryContainer
        }
        isDark -> when (item.type) {
            "improved" -> TagImprovedDarkFg to TagImprovedDarkBg
            "fixed" -> TagFixedDarkFg to TagFixedDarkBg
            else -> TagNewDarkFg to TagNewDarkBg
        }
        else -> when (item.type) {
            "improved" -> TagImprovedLightFg to TagImprovedLightBg
            "fixed" -> TagFixedLightFg to TagFixedLightBg
            else -> TagNewLightFg to TagNewLightBg
        }
    }
    val tagShape = if (isMinimal) MinimalControlShape else RoundedCornerShape(8.dp)
    val label = ReleaseNotes.labelForType(item.type, strings)

    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Box(
            modifier = Modifier
                .padding(top = 2.dp)
                .widthIn(min = 64.dp)
                .clip(tagShape)
                .background(tagBg)
                .then(
                    if (isMinimal) Modifier.border(1.dp, tagFg.copy(alpha = 0.45f), tagShape)
                    else Modifier,
                )
                .padding(horizontal = 8.dp, vertical = 3.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = label,
                color = tagFg,
                style = MaterialTheme.typography.labelSmall.copy(
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 11.sp,
                ),
                textAlign = TextAlign.Center,
            )
        }
        Text(
            text = item.text,
            color = primaryInk,
            style = MaterialTheme.typography.bodyMedium.copy(lineHeight = 20.sp),
            modifier = Modifier.weight(1f),
        )
    }
}

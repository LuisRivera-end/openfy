package app.openfy.android.ui

import android.graphics.Bitmap
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AddPhotoAlternate
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.FontDownload
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.intl.Locale
import androidx.compose.ui.text.intl.LocaleList
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun BrandLogoPicker(
    logoChoice: String,
    themeId: String,
    dark: Boolean,
    themeColors: ThemeColors = emptyMap(),
    onSelectLogo: (String) -> Unit,
) {
    val context = LocalContext.current
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val typography = MaterialTheme.typography
    val scope = rememberCoroutineScope()
    val logoRevision by CustomLogoStore.revision.collectAsStateWithLifecycle()
    val initialVariants = remember { BrandingCatalog.cachedLogosOrNull() }
    val initialCustom = remember(context) { CustomLogoStore.cachedOrNull(context) }
    var variants by remember { mutableStateOf(initialVariants) }
    var customLoaded by remember { mutableStateOf(initialCustom?.first == true) }
    var customBitmap by remember { mutableStateOf(initialCustom?.second) }
    var customImage by remember(customBitmap) { mutableStateOf(customBitmap?.asImageBitmap()) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var pinFeedback by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(logoRevision) {
        if (variants == null || !customLoaded) {
            withFrameNanos { }
        }
        val (loadedVariants, loadedBitmap) = withContext(Dispatchers.IO) {
            BrandingCatalog.logos(context) to CustomLogoStore.loadBitmap(context)
        }
        variants = loadedVariants
        customBitmap = loadedBitmap
        customLoaded = true
    }

    val activeVariants = variants
    if (activeVariants == null || !customLoaded) {
        LogoPickerSkeleton()
        return
    }

    val handleLogoUri: (Uri) -> Unit = { uri ->
        errorMessage = null
        pinFeedback = null
        scope.launch {
            val result = withContext(Dispatchers.IO) { CustomLogoStore.importFromUri(context, uri) }
            result.onSuccess { bmp ->
                customBitmap = bmp
                customImage = bmp.asImageBitmap()
                onSelectLogo(LogoCustom)
            }.onFailure {
                errorMessage = strings.t("settings.personalization.logo.invalidFile")
            }
        }
    }

    val imagePicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) handleLogoUri(uri)
    }
    val fallbackImagePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) handleLogoUri(uri)
    }
    val launchImagePicker: () -> Unit = {
        val launched = runCatching {
            imagePicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
        }.isSuccess
        if (!launched) fallbackImagePicker.launch(arrayOf("image/*"))
    }

    val autoTargetId = BrandingCatalog.launcherVariant(LogoAuto, themeId, activeVariants)
    val autoVariant = activeVariants.firstOrNull { it.id == autoTargetId } ?: activeVariants.first()

    data class LogoCardEntry(
        val id: String,
        val title: String,
        val subtitle: String,
        val bg: Color,
        val accent: Color,
        val customPreview: ImageBitmap? = null,
        val isCustomPlaceholder: Boolean = false,
    )

    val activeStyleIsColored = isPaletteStyle(normalizeTheme(themeId))
    val activeColorName = remember(themeId, themeColors, strings) {
        if (!activeStyleIsColored) null
        else colorChoiceLabel(colorChoiceFor(themeColors, normalizeTheme(themeId)), strings, includeCustomHex = false)
    }

    val cards = buildList {
        val (autoBg, autoAccent) = if (autoVariant.id == "lilac" && activeStyleIsColored) {
            (if (dark) Color(0xFF09090B) else colors.raised) to colors.accent
        } else {
            BrandingCatalog.logoColors(autoVariant, dark)
        }
        add(
            LogoCardEntry(
                id = LogoAuto,
                title = strings.t("settings.personalization.logo.auto"),
                subtitle = strings.t("settings.personalization.logo.autoDesc"),
                bg = autoBg,
                accent = autoAccent,
            ),
        )
        for (variant in activeVariants) {
            val isColorVariant = variant.id == "lilac"
            val (bg, accent) = if (isColorVariant && activeStyleIsColored) {
                (if (dark) Color(0xFF09090B) else colors.raised) to colors.accent
            } else {
                BrandingCatalog.logoColors(variant, dark)
            }
            val title = if (isColorVariant) {
                strings.tColor("settings.personalization.logo.color")
            } else {
                strings.t(variant.labelKey)
            }
            val subtitle = when {
                !isColorVariant -> strings.t("settings.personalization.logo.classicDesc")
                activeColorName != null -> strings.tColor(
                    "settings.personalization.logo.colorTintedDesc",
                    "color" to activeColorName.lowercase(java.util.Locale.ROOT),
                )
                else -> strings.tColor("settings.personalization.logo.colorDesc")
            }
            add(
                LogoCardEntry(
                    id = variant.id,
                    title = title,
                    subtitle = subtitle,
                    bg = bg,
                    accent = accent,
                ),
            )
        }
        add(
            LogoCardEntry(
                id = LogoCustom,
                title = strings.t("settings.personalization.logo.custom"),
                subtitle = strings.t("settings.personalization.logo.customDesc"),
                bg = if (customImage == null) colors.raised else Color(0xFF09090B),
                accent = colors.accent,
                customPreview = customImage,
                isCustomPlaceholder = customImage == null,
            ),
        )
    }

    SettingsSectionCard(colors) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(strings.t("settings.personalization.logo.title"), style = typography.titleSmall)
                Text(strings.t("settings.personalization.logo.subtitle"), color = colors.textMuted, style = typography.bodySmall)
            }

            val isMinimal = OpenfyTheme.isMinimal
            val fontScale = LocalDensity.current.fontScale
            val availableWidth = (LocalConfiguration.current.screenWidthDp.dp - Gutter * 2 - if (isMinimal) 0.dp else 32.dp)
                .coerceAtLeast(240.dp)
            val singleColumn = if (isMinimal) minimalSingleColumn(availableWidth, fontScale, spacing = 10.dp) else fontScale >= 1.5f
            val rows = if (singleColumn) cards.chunked(1) else cards.chunked(2)
            Column(Modifier.fillMaxWidth().selectableGroup(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                for (rowItems in rows) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        for (item in rowItems) {
                            val selected = logoChoice == item.id
                            LogoOptionCard(
                                title = item.title,
                                subtitle = item.subtitle,
                                bg = item.bg,
                                accent = item.accent,
                                customImage = item.customPreview,
                                customPlaceholder = item.isCustomPlaceholder,
                                selected = selected,
                                modifier = Modifier.weight(1f),
                                onClick = {
                                    pinFeedback = null
                                    errorMessage = null
                                    if (item.id == LogoCustom && customBitmap == null) {
                                        launchImagePicker()
                                    } else {
                                        onSelectLogo(item.id)
                                    }
                                },
                            )
                        }
                        if (rowItems.size == 1 && !singleColumn) {
                            Spacer(Modifier.weight(1f))
                        }
                    }
                }
            }

            if (logoChoice == LogoCustom || customBitmap != null) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        SettingsSecondaryButton(onClick = launchImagePicker) {
                            Text(
                                strings.t(
                                    if (customBitmap != null) "settings.personalization.logo.changeImage"
                                    else "settings.personalization.logo.importImage",
                                ),
                            )
                        }
                        if (customBitmap != null) {
                            TextButton(
                                onClick = {
                                    pinFeedback = null
                                    errorMessage = null
                                    scope.launch {
                                        withContext(Dispatchers.IO) { CustomLogoStore.clear(context) }
                                        customBitmap = null
                                        customImage = null
                                        if (logoChoice == LogoCustom) onSelectLogo(LogoAuto)
                                    }
                                },
                            ) {
                                Text(strings.t("settings.personalization.logo.removeImage"))
                            }
                        }
                    }

                    val bmp = customBitmap
                    if (logoChoice == LogoCustom && bmp != null) {
                        val pinAction = {
                            val supported = pinCustomShortcut(context, "Openfy", bmp)
                            pinFeedback = strings.t(
                                if (supported) "settings.personalization.logo.androidPinned"
                                else "settings.personalization.logo.androidPinUnsupported",
                            )
                        }
                        if (OpenfyTheme.isMinimal) {
                            MinimalPrimaryButton(onClick = pinAction) {
                                Text(strings.t("settings.personalization.logo.androidPinShortcut"))
                            }
                        } else if (OpenfyTheme.style == OpenfyThemeStyle.Clay) {
                            ClayPrimaryButton(onClick = pinAction) {
                                Text(strings.t("settings.personalization.logo.androidPinShortcut"))
                            }
                        } else {
                            Button(
                                onClick = pinAction,
                                modifier = Modifier.heightIn(min = 48.dp),
                            ) {
                                Text(strings.t("settings.personalization.logo.androidPinShortcut"))
                            }
                        }
                    }
                    pinFeedback?.let {
                        Text(it, color = colors.accent, style = typography.bodySmall)
                    }
                    errorMessage?.let {
                        Text(it, color = MaterialTheme.colorScheme.error, style = typography.bodySmall)
                    }
                    Text(
                        strings.t("settings.personalization.logo.disclaimer"),
                        color = colors.textMuted,
                        style = typography.bodySmall,
                    )
                }
            }

            if (logoChoice != LogoCustom) {
                Text(
                    strings.t("settings.personalization.logo.androidPendingHint"),
                    color = colors.textMuted,
                    style = typography.bodySmall,
                )
            }
        }
    }
}

@Composable
private fun LogoOptionCard(
    title: String,
    subtitle: String,
    bg: Color,
    accent: Color,
    customImage: ImageBitmap?,
    customPlaceholder: Boolean,
    selected: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val lilac = OpenfyTheme.isGlass
    val typography = MaterialTheme.typography
    val shape = when {
        minimal -> MinimalPanelShape
        material -> MaterialTheme.shapes.large
        clay -> clayCardShape(OpenfyTheme.clay)
        else -> RoundedCornerShape(Radii.feature)
    }
    val borderColor = when {
        minimal -> minimalControlBorder(colors, OpenfyTheme.tokens, selected = selected)
        selected -> colors.accent
        material -> MaterialTheme.colorScheme.outlineVariant
        clay -> clayBorderColor(OpenfyTheme.clay)
        lilac -> glassCardBorderColor(OpenfyTheme.style, OpenfyTheme.tokens)
        else -> colors.line
    }
    val cardFill = when {
        minimal -> colors.surface
        material && selected -> MaterialTheme.colorScheme.surfaceContainerHigh
        material -> MaterialTheme.colorScheme.surfaceContainerLow
        lilac && selected -> colors.glass
        lilac -> colors.glass.copy(alpha = 0.72f)
        selected -> colors.raised
        else -> colors.surface
    }
    val localeTag = if (strings.locale.startsWith("en")) "en" else "es"
    val aria = if (selected) {
        strings.t("settings.personalization.logo.cardSelectedAria", "name" to title)
    } else {
        strings.t("settings.personalization.logo.cardAria", "name" to title)
    }
    val selectedStateText = strings.t("settings.personalization.selectedState")

    val cardModifier = when {
        minimal -> modifier
            .clip(shape)
            .background(cardFill, shape)
            .minimalFocusRing(shape, inward = true)
            .border(if (selected) 1.5.dp else 1.dp, borderColor, shape)
        clay -> modifier.claySelectableCard(
            selected = selected,
            shape = shape,
            colors = colors,
            clay = OpenfyTheme.clay,
            dark = OpenfyTheme.isDark,
            moldedVariant = ClayMoldedVariant.Control
        )
        else -> modifier
            .clip(shape)
            .then(
                if (lilac && selected) Modifier.shadow(12.dp, shape, ambientColor = glassShadowColor(OpenfyTheme.style, OpenfyTheme.tokens), spotColor = glassShadowColor(OpenfyTheme.style, OpenfyTheme.tokens))
                else Modifier,
            )
            .background(cardFill, shape)
            .border(if (selected) 2.dp else 1.dp, borderColor, shape)
            .openfyFocusRing(shape)
    }
    val selectMod = if (minimal) {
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
    Box(
        cardModifier
            .then(selectMod)
            .semantics(mergeDescendants = true) {
                contentDescription = aria
                if (selected) stateDescription = selectedStateText
            },
    ) {
        Row(
            Modifier.fillMaxWidth().padding(10.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val glyphShape = if (minimal) MinimalControlShape else RoundedCornerShape(10.dp)
            Box(
                Modifier
                    .size(38.dp)
                    .clip(glyphShape)
                    .background(bg)
                    .border(1.dp, if (clay) clayBorderColor(OpenfyTheme.clay) else colors.line, glyphShape),
                contentAlignment = Alignment.Center,
            ) {
                when {
                    customImage != null -> {
                        Image(
                            bitmap = customImage,
                            contentDescription = null,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    customPlaceholder -> {
                        Icon(
                            Icons.Default.AddPhotoAlternate,
                            contentDescription = null,
                            tint = colors.textMuted,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                    else -> {
                        OpenfyGlyphMark(bg = bg, accent = accent, modifier = Modifier.size(30.dp))
                    }
                }
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    title,
                    modifier = Modifier.padding(end = 18.dp),
                    color = if (clay && selected) colors.accent else colors.text,
                    style = typography.titleSmall.copy(
                        fontWeight = if (minimal && !selected) FontWeight.Normal else FontWeight.SemiBold,
                        hyphens = Hyphens.Auto,
                        localeList = LocaleList(Locale(localeTag)),
                    ),
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    subtitle,
                    color = colors.textMuted,
                    style = if (minimal) typography.bodySmall.minimalWrapping(strings.locale) else typography.bodySmall,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (selected) {
            if (minimal) {
                val badgeShape = MinimalControlShape
                Box(
                    Modifier
                        .align(Alignment.TopEnd)
                        .padding(6.dp)
                        .size(18.dp)
                        .background(colors.text, badgeShape),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Default.Check, contentDescription = null, tint = colors.surface, modifier = Modifier.size(12.dp))
                }
            } else if (clay) {
                Icon(
                    Icons.Default.Check,
                    contentDescription = null,
                    tint = colors.accent,
                    modifier = Modifier.align(Alignment.TopEnd).padding(8.dp).size(16.dp),
                )
            } else {
                Box(
                    Modifier
                        .align(Alignment.TopEnd)
                        .padding(6.dp)
                        .size(18.dp)
                        .background(colors.accent, CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Default.Check, contentDescription = null, tint = colors.onAccent, modifier = Modifier.size(12.dp))
                }
            }
        }
    }
}

@Composable
internal fun OpenfyGlyphMark(bg: Color, accent: Color, modifier: Modifier = Modifier) {
    Canvas(modifier) {
        val w = size.width
        val h = size.height
        val cx = w / 2f
        val cy = h / 2f
        val outerR = w * (14.53f / 48f)
        val midR = w * (8.53f / 48f)
        val innerR = w * (2.72f / 48f)
        drawCircle(color = accent, radius = outerR, center = Offset(cx, cy))
        drawCircle(color = bg, radius = midR, center = Offset(cx, cy), style = Stroke(width = w * (1.69f / 48f)))
        drawCircle(color = bg, radius = innerR, center = Offset(cx, cy))
        val stemX = w * (28.5f / 48f)
        val stemTop = h * (15.09f / 48f)
        val stemBottom = h * (25.5f / 48f)
        drawLine(
            color = accent,
            start = Offset(stemX, stemTop),
            end = Offset(stemX, stemBottom),
            strokeWidth = w * (3.09f / 48f),
            cap = StrokeCap.Round,
        )
    }
}

private data class FontPickerSnapshot(
    val ready: Boolean,
    val customItems: List<CustomFontItemState> = emptyList(),
    val systemItems: List<SystemFontPresetState> = emptyList(),
)

@Composable
internal fun BrandFontPicker(
    fontChoice: String,
    onSelectFont: (String) -> Unit,
) {
    val context = LocalContext.current
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val lilac = OpenfyTheme.isGlass
    val typography = MaterialTheme.typography
    val scope = rememberCoroutineScope()
    val fontRevision by FontStore.revision.collectAsStateWithLifecycle()
    val cachedSystems = remember { FontStore.cachedSystemPresets() }
    val cachedCustoms = remember(context) { FontStore.cachedCustomFontItems(context) }
    var snapshot by remember {
        mutableStateOf(
            if (cachedSystems != null && cachedCustoms != null) {
                FontPickerSnapshot(ready = true, customItems = cachedCustoms, systemItems = cachedSystems)
            } else {
                FontPickerSnapshot(ready = false)
            },
        )
    }
    var importError by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(fontRevision) {
        if (!snapshot.ready) {
            withFrameNanos { }
            delay(180)
        }
        val (custom, system) = withContext(Dispatchers.IO) {
            FontStore.loadCustomFontItems(context) to FontStore.loadAllSystemPresets(context)
        }
        snapshot = FontPickerSnapshot(ready = true, customItems = custom, systemItems = system)
    }

    if (!snapshot.ready) {
        FontPickerSkeleton()
        return
    }

    val customItems = snapshot.customItems
    val systemItems = snapshot.systemItems

    val fontPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        importError = null
        scope.launch {
            val result = withContext(Dispatchers.IO) { FontStore.importFromUri(context, uri) }
            result.onSuccess { meta ->
                onSelectFont("$UserFontPrefix${meta.id}")
            }.onFailure { err ->
                val errorType = (err as? FontImportException)?.error
                importError = strings.t(
                    if (errorType == FontImportError.LimitReached) {
                        "settings.personalization.font.limitReached"
                    } else {
                        "settings.personalization.font.invalidNativeFile"
                    },
                )
            }
        }
    }

    val activeLabel = remember(fontChoice, customItems, systemItems, strings.locale) {
        if (fontChoice.startsWith(UserFontPrefix)) {
            val id = fontChoice.removePrefix(UserFontPrefix)
            customItems.firstOrNull { it.meta.id == id }?.meta?.family ?: strings.t("settings.personalization.font.presets.openfy")
        } else {
            val preset = systemItems.firstOrNull { it.preset.id == fontChoice }?.preset
            preset?.labelKey?.let { strings.t(it) } ?: preset?.name ?: strings.t("settings.personalization.font.presets.openfy")
        }
    }

    SettingsSectionCard(colors) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(strings.t("settings.personalization.font.title"), style = typography.titleSmall)
                Text(strings.t("settings.personalization.font.subtitle"), color = colors.textMuted, style = typography.bodySmall)
            }

            val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
            val minimal = OpenfyTheme.isMinimal
            val sampleShape = when {
                minimal -> MinimalPanelShape
                material -> MaterialTheme.shapes.medium
                clay -> clayInputShape(OpenfyTheme.clay)
                else -> RoundedCornerShape(Radii.card)
            }
            val sampleMod = when {
                minimal -> Modifier
                    .fillMaxWidth()
                    .clip(sampleShape)
                    .background(colors.surface)
                    .border(1.dp, colors.line, sampleShape)
                    .padding(horizontal = 14.dp, vertical = 12.dp)
                clay -> Modifier.fillMaxWidth()
                    .clay(
                        tier = ClayTier.Well,
                        shape = sampleShape,
                        colors = colors,
                        clay = OpenfyTheme.clay,
                        slimWell = true
                    )
                    .padding(horizontal = 14.dp, vertical = 12.dp)
                else -> Modifier
                    .fillMaxWidth()
                    .clip(sampleShape)
                    .background(if (material) MaterialTheme.colorScheme.surfaceContainerHigh else colors.raised.copy(alpha = if (lilac) 0.55f else 1f))
                    .border(1.dp, if (lilac) glassCardBorderColor(OpenfyTheme.style, OpenfyTheme.tokens) else colors.line, sampleShape)
                    .padding(horizontal = 14.dp, vertical = 12.dp)
            }
            Box(sampleMod) {
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(strings.t("settings.personalization.font.sample"), style = typography.titleMedium)
                    Text(activeLabel, color = if (minimal) colors.textMuted else colors.accent, style = typography.bodySmall)
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                SettingsSecondaryButton(
                    onClick = {
                        importError = null
                        fontPicker.launch(
                            arrayOf(
                                "font/*",
                                "font/ttf",
                                "font/otf",
                                "application/x-font-ttf",
                                "application/x-font-opentype",
                                "application/octet-stream",
                            ),
                        )
                    },
                ) {
                    Text(strings.t("settings.personalization.font.importFont"))
                }
                importError?.let {
                    Text(it, color = MaterialTheme.colorScheme.error, style = typography.bodySmall)
                }
                Text(
                    strings.t("settings.personalization.font.disclaimer"),
                    color = colors.textMuted,
                    style = typography.bodySmall,
                )
            }

            if (customItems.isNotEmpty()) {
                Text(strings.t("settings.personalization.font.importedGroup"), color = colors.textMuted, style = typography.labelSmall)
                Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (item in customItems) {
                        val meta = item.meta
                        val choiceId = "$UserFontPrefix${meta.id}"
                        val selected = fontChoice == choiceId
                        FontChoiceRow(
                            label = meta.family,
                            badge = meta.format.uppercase(),
                            fontFamily = item.family,
                            selected = selected,
                            enabled = true,
                            onSelect = { onSelectFont(choiceId) },
                            onRemove = {
                                scope.launch {
                                    withContext(Dispatchers.IO) { FontStore.removeCustomFont(context, meta.id) }
                                    if (selected) onSelectFont(FontOpenfy)
                                }
                            },
                        )
                    }
                }
            }

            Text(strings.t("settings.personalization.font.systemGroup"), color = colors.textMuted, style = typography.labelSmall)
            val fontScale = LocalDensity.current.fontScale
            val availableWidth = (LocalConfiguration.current.screenWidthDp.dp - Gutter * 2 - if (minimal) 0.dp else 32.dp)
                .coerceAtLeast(240.dp)
            val singleColumn = if (minimal) minimalSingleColumn(availableWidth, fontScale, spacing = 8.dp) else fontScale >= 1.5f
            val rows = remember(systemItems, singleColumn) {
                if (singleColumn) systemItems.chunked(1) else systemItems.chunked(2)
            }
            Column(Modifier.fillMaxWidth().selectableGroup(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (rowItems in rows) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        for (item in rowItems) {
                            val preset = item.preset
                            val selected = fontChoice == preset.id
                            val label = preset.labelKey?.let { strings.t(it) } ?: preset.name
                            FontPresetCard(
                                label = label,
                                supported = item.supported,
                                fontFamily = item.family,
                                selected = selected,
                                modifier = Modifier.weight(1f),
                                onClick = { if (item.supported) onSelectFont(preset.id) },
                            )
                        }
                        if (rowItems.size == 1 && !singleColumn) {
                            Spacer(Modifier.weight(1f))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun FontChoiceRow(
    label: String,
    badge: String,
    fontFamily: FontFamily,
    selected: Boolean,
    enabled: Boolean,
    onSelect: () -> Unit,
    onRemove: () -> Unit,
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val lilac = OpenfyTheme.isGlass
    val shape = when {
        minimal -> MinimalControlShape
        material -> MaterialTheme.shapes.medium
        clay -> clayCardShape(OpenfyTheme.clay)
        else -> RoundedCornerShape(Radii.card)
    }
    val borderColor = when {
        minimal -> minimalControlBorder(colors, OpenfyTheme.tokens, selected = selected)
        selected -> colors.accent
        clay -> clayBorderColor(OpenfyTheme.clay)
        lilac -> glassCardBorderColor(OpenfyTheme.style, OpenfyTheme.tokens)
        else -> colors.line
    }
    val fill = when {
        minimal -> colors.surface
        material && selected -> MaterialTheme.colorScheme.surfaceContainerHigh
        material -> MaterialTheme.colorScheme.surfaceContainerLow
        selected -> colors.raised
        else -> colors.surface
    }
    val rowBase = when {
        minimal -> Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(shape)
            .background(fill, shape)
            .minimalFocusRing(shape, inward = true)
            .border(if (selected) 1.5.dp else 1.dp, borderColor, shape)
        clay -> Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .claySelectableCard(
                selected = selected,
                shape = shape,
                colors = colors,
                clay = OpenfyTheme.clay,
                dark = OpenfyTheme.isDark,
                enabled = enabled,
                moldedVariant = ClayMoldedVariant.Control
            )
        else -> Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(shape)
            .background(fill, shape)
            .border(if (selected) 2.dp else 1.dp, borderColor, shape)
            .openfyFocusRing(shape)
    }

    val rowClickMod = if (minimal) {
        Modifier.clickable(
            enabled = enabled,
            interactionSource = null,
            indication = minimalPressIndication(shape),
            onClick = onSelect
        )
    } else {
        Modifier.clickable(enabled = enabled, onClick = onSelect)
    }

    Row(
        rowBase
            .then(rowClickMod)
            .padding(start = 12.dp, end = 4.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(Icons.Default.FontDownload, contentDescription = null, tint = if (selected) (if (minimal) colors.text else colors.accent) else colors.textMuted, modifier = Modifier.size(18.dp))
        Column(Modifier.weight(1f)) {
            Text(
                label,
                color = if (clay && selected) colors.accent else colors.text,
                style = MaterialTheme.typography.bodyMedium.copy(
                    fontFamily = fontFamily,
                    fontWeight = if (minimal) (if (selected) FontWeight.SemiBold else FontWeight.Normal) else if (selected) FontWeight.SemiBold else FontWeight.Medium,
                ),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(badge, color = colors.textMuted, style = MaterialTheme.typography.labelSmall)
        }
        if (selected) {
            Icon(Icons.Default.Check, contentDescription = null, tint = if (minimal) colors.text else colors.accent, modifier = Modifier.size(18.dp))
        }
        IconButton(onClick = onRemove) {
            Icon(
                Icons.Default.Close,
                contentDescription = strings.t("settings.personalization.font.remove"),
                tint = colors.textMuted,
                modifier = Modifier.size(18.dp),
            )
        }
    }
}

@Composable
private fun FontPresetCard(
    label: String,
    supported: Boolean,
    fontFamily: FontFamily,
    selected: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val lilac = OpenfyTheme.isGlass
    val typography = MaterialTheme.typography
    val shape = when {
        minimal -> MinimalControlShape
        material -> MaterialTheme.shapes.medium
        clay -> clayCardShape(OpenfyTheme.clay)
        else -> RoundedCornerShape(Radii.card)
    }
    val borderColor = when {
        minimal -> minimalControlBorder(colors, OpenfyTheme.tokens, selected = selected)
        selected -> colors.accent
        material -> MaterialTheme.colorScheme.outlineVariant
        clay -> clayBorderColor(OpenfyTheme.clay)
        lilac -> glassCardBorderColor(OpenfyTheme.style, OpenfyTheme.tokens)
        else -> colors.line
    }
    val fill = when {
        minimal -> colors.surface
        material && selected -> MaterialTheme.colorScheme.surfaceContainerHigh
        material -> MaterialTheme.colorScheme.surfaceContainerLow
        lilac && selected -> colors.glass
        lilac -> colors.glass.copy(alpha = 0.7f)
        selected -> colors.raised
        else -> colors.surface
    }
    val selectedState = strings.t("settings.personalization.selectedState")

    val cardModifier = when {
        minimal -> modifier
            .heightIn(min = 48.dp)
            .clip(shape)
            .background(fill, shape)
            .minimalFocusRing(shape, inward = true)
            .border(if (selected) 1.5.dp else 1.dp, borderColor, shape)
        clay -> modifier
            .heightIn(min = 48.dp)
            .claySelectableCard(
                selected = selected,
                shape = shape,
                colors = colors,
                clay = OpenfyTheme.clay,
                enabled = supported,
                moldedVariant = ClayMoldedVariant.Control
            )
        else -> modifier
            .heightIn(min = 48.dp)
            .clip(shape)
            .background(fill, shape)
            .border(if (selected) 2.dp else 1.dp, borderColor, shape)
            .openfyFocusRing(shape)
    }
    val selectMod = if (minimal) {
        Modifier.selectable(
            selected = selected,
            enabled = supported,
            interactionSource = null,
            indication = minimalPressIndication(shape),
            role = Role.RadioButton,
            onClick = onClick
        )
    } else {
        Modifier.selectable(selected = selected, enabled = supported, role = Role.RadioButton, onClick = onClick)
    }

    Row(
        cardModifier
            .then(selectMod)
            .semantics(mergeDescendants = true) {
                if (!supported) disabled()
                if (selected) stateDescription = selectedState
            }
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            "Aa",
            style = typography.titleSmall.copy(fontFamily = fontFamily, fontWeight = FontWeight.SemiBold),
            color = when {
                !supported -> if (clay || minimal) colors.textMuted else colors.textMuted.copy(alpha = 0.45f)
                minimal -> colors.text
                else -> colors.accent
            },
        )
        Column(Modifier.weight(1f)) {
            val labelStyle = typography.bodySmall.copy(
                fontFamily = fontFamily,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
            )
            Text(
                label,
                style = if (minimal) labelStyle.minimalWrapping(strings.locale) else labelStyle,
                color = when {
                    !supported -> if (clay || minimal) colors.textMuted else colors.textMuted.copy(alpha = 0.6f)
                    clay && selected -> colors.accent
                    else -> colors.text
                },
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            if (!supported) {
                Text(
                    strings.t("settings.personalization.font.unavailable"),
                    color = if (clay || minimal) colors.textMuted else colors.textMuted.copy(alpha = 0.6f),
                    style = typography.labelSmall,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (selected) {
            Icon(Icons.Default.Check, contentDescription = null, tint = if (minimal) colors.text else colors.accent, modifier = Modifier.size(16.dp))
        }
    }
}

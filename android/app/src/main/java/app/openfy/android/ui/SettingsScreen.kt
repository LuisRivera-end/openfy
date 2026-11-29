package app.openfy.android.ui

import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ArrowBack
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.unit.dp
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.emptyPreferences
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openfy.android.BuildConfig
import app.openfy.android.lyrics.BigPictureStyle
import app.openfy.android.lyrics.bigPictureStyle
import app.openfy.android.preferences
import app.openfy.android.themePreferences
import app.openfy.android.updates.UpdateState
import kotlinx.coroutines.CancellationException

internal val Effects=booleanPreferencesKey("effects")
internal val Motion=booleanPreferencesKey("motionArt")
internal val MotionUi=booleanPreferencesKey("motionUi")
internal val BigPictureStylePref=stringPreferencesKey("bigPictureStyle")

@OptIn(ExperimentalLayoutApi::class)

private const val SettingsLastStage = 3
@Composable internal fun SettingsScreen(vm: OpenfyViewModel,update: UpdateState,status: String,linked: Boolean,origin: String,
    effects: Boolean,motion: Boolean,motionUi: Boolean = true,theme: String = ThemeClassic,themeMode: String = ModeSystem,dark: Boolean = true,dynamic: Boolean = false,
    logo: String = LogoAuto,font: String = FontOpenfy,language: String = LocaleSystem,dismiss: ()->Unit,importFiles: ()->Unit,importFolder: ()->Unit,notice: String?,backEnabled: Boolean = true) {
    val context=LocalContext.current
    val strings=LocalStrings.current
    var address by rememberSaveable { mutableStateOf(origin) }
    var code by rememberSaveable { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var licenses by remember { mutableStateOf(false) }
    var spotify by remember { mutableStateOf(false) }
    var equalizer by rememberSaveable { mutableStateOf(false) }
    val typography=MaterialTheme.typography
    val colors=OpenfyTheme.colors
    val material=OpenfyTheme.material
    val clay=OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal=OpenfyTheme.isMinimal
    val lilac=isLilacGlass(colors)
    val translucent=isGlassTranslucent()
    val reduced=LocalReducedMotion.current
    var backProgress by remember { mutableFloatStateOf(0f) }
    // Composing the whole page in one frame froze Ajustes on first open (seconds on some phones, with no
    // feedback). The first screenful composes at once; the sections below the fold follow one per frame.
    var stage by remember { mutableIntStateOf(0) }
    LaunchedEffect(Unit) {
        while (stage < SettingsLastStage) {
            withFrameNanos { }
            stage++
        }
    }
    PredictiveBackHandler(enabled = backEnabled && !spotify && !equalizer && !licenses) { progress ->
        try {
            progress.collect { event -> backProgress = event.progress }
            backProgress = 0f
            dismiss()
        } catch (_: CancellationException) {
            backProgress = 0f
        }
    }
    Box(
        Modifier
            .fillMaxSize()
            .pointerInput(Unit) {
                awaitPointerEventScope {
                    while (true) {
                        awaitPointerEvent().changes.forEach { it.consume() }
                    }
                }
            }
    ) {
        SystemBarAppearance(dark=dark,bg=colors.bg)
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
            color=colors.bg,
            tonalElevation=if (minimal) 0.dp else 0.dp,
            shadowElevation=0.dp
        ) {
            val scrollState = rememberScrollState()
            val scrollMod = if (clay) {
                Modifier
                    .fillMaxSize()
                    .safeDrawingPadding()
                    .clayScrollEdgeFade(scrollState, colors.bg, fadeHeight = 28.dp)
                    .verticalScroll(scrollState)
                    .padding(horizontal = Gutter, vertical = 16.dp)
            } else {
                Modifier
                    .fillMaxSize()
                    .lilacAtmosphere(colors, active = lilac)
                    .safeDrawingPadding()
                    .padding(Gutter)
                    .verticalScroll(scrollState)
            }
            Column(scrollMod,verticalArrangement=Arrangement.spacedBy(16.dp)) {
                Row(verticalAlignment=Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(if (lilac || clay || minimal) 8.dp else 0.dp)) {
                    if (minimal) MinimalIconButton(Icons.AutoMirrored.Filled.ArrowBack,strings.t("common.back"),onClick=dismiss,outlined=true)
                    else if (material) MaterialIconAction(Icons.AutoMirrored.Filled.ArrowBack,strings.t("common.back"),dismiss)
                    else if (clay) TopBarClayAction(Icons.AutoMirrored.Filled.ArrowBack,strings.t("common.back"),onClick=dismiss)
                    else if (lilac) TopBarGlassAction(Icons.Default.ArrowBack,strings.t("common.back"),colors,translucent,dismiss)
                    else ActionIcon(Icons.Default.ArrowBack,strings.t("common.back"),action=dismiss)
                    Text(strings.t("settings.title"),style=typography.headlineMedium)
                }
                if (minimal) MinimalHairlineDivider(colors.line)
                Text("Openfy ${BuildConfig.VERSION_NAME} · ${BuildConfig.VERSION_CODE}",color=colors.textMuted,style=typography.bodyMedium)
                SectionTitle(strings.t("settings.updates.githubTitle"))
                SettingsSectionCard(colors) {
                    Text(update.message,color=colors.textMuted,style=typography.bodyMedium)
                    update.progress?.let {
                        if (minimal) {
                            LinearProgressIndicator(progress={ it/100f },modifier=Modifier.fillMaxWidth().height(2.dp),color=colors.accent,trackColor=minimalControlBorderColor(colors),strokeCap=StrokeCap.Butt,gapSize=0.dp,drawStopIndicator={})
                        } else {
                            LinearProgressIndicator(progress={ it/100f },modifier=Modifier.fillMaxWidth())
                        }
                        Text("$it %",color=colors.textMuted,style=typography.bodySmall)
                    }
                    SettingsSecondaryButton(onClick={ vm.run { vm.app.updates.check() } },enabled=!update.busy) { Text(strings.t("settings.updates.check")) }
                    if(update.release!=null) {
                        val actionLabel = strings.t(if(update.ready) "settings.updates.installUpdate" else "settings.updates.downloadApk")
                        val actionClick: () -> Unit = { vm.run { if(update.ready) vm.app.updates.install(context) else vm.app.updates.download() } }
                        if (minimal) MinimalPrimaryButton(onClick=actionClick,enabled=!update.busy) { Text(actionLabel) }
                        else if (clay) ClayPrimaryButton(onClick=actionClick,enabled=!update.busy) { Text(actionLabel) }
                        else Button(onClick=actionClick,enabled=!update.busy) { Text(actionLabel) }
                        Text(strings.t("settings.updates.androidConfirmHint"),color=colors.textMuted,style=typography.bodySmall)
                    }
                }
                SectionTitle(strings.t("android.settings.yourMusic"))
                SettingsSectionCard(colors) {
                    Text(strings.t("android.settings.yourMusicDesc"),color=colors.textMuted,style=typography.bodyMedium)
                    SettingsSecondaryButton(onClick=importFiles) { Text(strings.t("android.settings.importFiles")) }
                    SettingsSecondaryButton(onClick=importFolder) { Text(strings.t("android.settings.importFolder")) }
                    SettingsSecondaryButton(onClick={ spotify=true }) { Text(strings.t("android.settings.importSpotify")) }
                }
                SectionTitle(strings.t("settings.personalization.title"))
                val renderThemePicker: @Composable () -> Unit = {
                    ThemePicker(
                        theme=theme,
                        mode=themeMode,
                        dark=dark,
                        dynamic=dynamic,
                        onSelectTheme={ chosen -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[ThemePref]=chosen } } },
                        onSelectMode={ chosen -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[ThemeModePref]=chosen } } },
                        onDynamicChange={ checked -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[ThemeDynamicPref]=checked } } }
                    )
                }
                if (clay) SettingsSectionCard(colors) { renderThemePicker() } else renderThemePicker()
                if (stage >= 1) {
                BrandLogoPicker(
                    logoChoice = logo,
                    themeId = theme,
                    dark = dark,
                    onSelectLogo = { chosen -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[LogoPref] = chosen } } }
                )
                BrandFontPicker(
                    fontChoice = font,
                    onSelectFont = { chosen -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[FontPref] = chosen } } }
                )
                SettingsSectionCard(colors) {
                    Text(strings.t("locale.title"), style=typography.titleSmall)
                    Text(strings.t("locale.description"), color=colors.textMuted, style=typography.bodySmall)
                    val localeChoices = listOf(
                        LocaleSystem to strings.t("locale.system"),
                        LocaleEsMx to strings.t("locale.esMX"),
                        LocaleEnUs to strings.t("locale.enUS")
                    )
                    if (clay || minimal) {
                        FlowRow(Modifier.fillMaxWidth().then(if (clay) Modifier.padding(vertical = 4.dp) else Modifier), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            localeChoices.forEach { (code, label) ->
                                PillChip(label, language == code) {
                                    vm.run { vm.app.themePreferences.edit { prefs -> prefs[LanguagePref] = code } }
                                }
                            }
                        }
                    } else {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            localeChoices.forEach { (code, label) ->
                                FilterChip(
                                    selected = language == code,
                                    onClick = { vm.run { vm.app.themePreferences.edit { prefs -> prefs[LanguagePref] = code } } },
                                    label = { Text(label, maxLines = 1) },
                                    modifier = Modifier.weight(1f)
                                )
                            }
                        }
                    }
                }
                }
                if (stage >= 2) {
                SectionTitle(strings.t("settings.playbackAndAppearance.title"))
                SettingsSectionCard(colors) {
                    val devicePrefs by vm.app.preferences.data.collectAsStateWithLifecycle(initialValue = emptyPreferences())
                    val currentBigPictureStyle = bigPictureStyle(devicePrefs[BigPictureStylePref])
                    val setEffects: (Boolean) -> Unit = { checked -> vm.run { vm.app.preferences.edit { it[Effects]=checked } } }
                    val setMotion: (Boolean) -> Unit = { checked -> vm.run { vm.app.preferences.edit { it[Motion]=checked } } }
                    val setBigPictureStyle: (BigPictureStyle) -> Unit = { chosen ->
                        vm.run { vm.app.preferences.edit { it[BigPictureStylePref] = chosen.value } }
                    }
                    val setMotionUi: (Boolean) -> Unit = { checked -> vm.run { vm.app.preferences.edit { it[MotionUi]=checked } } }
                    SettingSwitch(
                        strings.t("settings.playbackAndAppearance.ambientMotion"),
                        effects,
                        setEffects,
                        strings.t("settings.playbackAndAppearance.ambientMotionDesc")
                    )
                    SettingSwitch(
                        strings.t("settings.playbackAndAppearance.motionArt"),
                        motion,
                        setMotion,
                        strings.t("android.settings.motionArtDesc")
                    )
                    BigPictureStyleSetting(
                        selected = currentBigPictureStyle,
                        onSelect = setBigPictureStyle
                    )
                    SettingSwitch(
                        strings.t("settings.playbackAndAppearance.uiMotion"),
                        motionUi,
                        setMotionUi,
                        strings.t("settings.playbackAndAppearance.uiMotionDesc")
                    )
                }
                EqualizerSettingsSection(vm) { equalizer = true }
                LiveWallpaperSettings(vm,effects)
                }
                if (stage >= SettingsLastStage) {
                SectionTitle(strings.t("android.settings.syncWithPc"))
                SettingsSectionCard(colors) {
                    Text(strings.t("android.settings.syncDesc"),color=colors.textMuted,style=typography.bodyMedium)
                    Text(status,color=colors.accent,style=typography.bodyMedium)
                    if(linked) {
                        Text(origin,color=colors.textMuted,style=typography.bodyMedium)
                        val refreshClick: () -> Unit = { vm.run { busy=true; try { vm.app.sync.exchange() } finally { busy=false } } }
                        if (minimal) MinimalPrimaryButton(onClick=refreshClick,enabled=!busy) { Text(strings.t("common.refresh")) }
                        else if (clay) ClayPrimaryButton(onClick=refreshClick,enabled=!busy) { Text(strings.t("common.refresh")) }
                        else Button(onClick=refreshClick,enabled=!busy) { Text(strings.t("common.refresh")) }
                        TextButton(onClick={ vm.app.sync.unlink() }, modifier = Modifier.heightIn(min = 48.dp)) { Text(strings.t("android.settings.syncUnlink")) }
                    } else {
                        val fieldShape = when {
                            minimal -> MinimalControlShape
                            clay -> clayInputShape(OpenfyTheme.clay)
                            else -> OutlinedTextFieldDefaults.shape
                        }
                        val fieldColors = when {
                            minimal -> minimalTextFieldColors(colors)
                            clay -> clayTextFieldColors(colors)
                            else -> OutlinedTextFieldDefaults.colors()
                        }
                        OutlinedTextField(address,{ address=it },Modifier.fillMaxWidth(),label={ Text(strings.t("android.settings.syncAddress")) },singleLine=true,shape=fieldShape,colors=fieldColors)
                        OutlinedTextField(code,{ code=it },Modifier.fillMaxWidth(),label={ Text(strings.t("android.settings.syncCode")) },singleLine=true,shape=fieldShape,colors=fieldColors)
                        val pairClick: () -> Unit = { vm.run { busy=true; try { vm.app.sync.pair(address,code); code="" } finally { busy=false } } }
                        val pairEnabled = !busy && address.isNotBlank() && code.isNotBlank()
                        val pairLabel = if(busy) strings.t("common.loading") else strings.t("android.settings.syncConnect")
                        if (minimal) MinimalPrimaryButton(onClick=pairClick,enabled=pairEnabled) { Text(pairLabel) }
                        else if (clay) ClayPrimaryButton(onClick=pairClick,enabled=pairEnabled) { Text(pairLabel) }
                        else Button(onClick=pairClick,enabled=pairEnabled) { Text(pairLabel) }
                    }
                }
                notice?.let { Text(it,color=colors.textMuted,style=typography.bodyMedium) }
                SectionTitle(strings.t("android.settings.storageTitle"))
                SettingsSectionCard(colors) {
                    Text(strings.t("android.settings.storageDesc"),color=colors.textMuted,style=typography.bodyMedium)
                    Text("YouTube.js · QuickJS-KT · AndroidX Media3",style=typography.bodySmall,color=colors.textMuted)
                    TextButton(onClick={ licenses=true }) { Text(strings.t("android.settings.openSourceLicenses")) }
                }
                }
            }
        }
        AnimatedVisibility(
            visible = spotify,
            enter = if (reduced) fadeIn(snap()) else fadeIn(tween(220)) + slideInHorizontally(tween(240)) { it / 4 },
            exit = if (reduced) fadeOut(snap()) else fadeOut(tween(160)) + slideOutHorizontally(tween(180)) { it / 4 }
        ) {
            // A manual search from the review list switches to Buscar, so Settings closes with it.
            val query=remember { vm.search.value.query }
            SpotifyImportScreen(vm) { spotify=false; if(vm.search.value.query!=query) dismiss() }
        }
        AnimatedVisibility(
            visible = equalizer,
            enter = if (reduced) fadeIn(snap()) else fadeIn(tween(220)) + slideInHorizontally(tween(240)) { it / 4 },
            exit = if (reduced) fadeOut(snap()) else fadeOut(tween(160)) + slideOutHorizontally(tween(180)) { it / 4 }
        ) {
            EqualizerScreen(vm) { equalizer = false }
        }
    }
    if(licenses) AlertDialog(
        onDismissRequest={ licenses=false },
        modifier = if (minimal) Modifier.border(1.dp, minimalControlBorderColor(colors), MinimalDialogShape) else Modifier,
        shape = when {
            minimal -> MinimalDialogShape
            clay -> clayDialogShape(OpenfyTheme.clay)
            else -> AlertDialogDefaults.shape
        },
        tonalElevation = if (minimal) 0.dp else AlertDialogDefaults.TonalElevation,
        containerColor=when {
            minimal -> colors.surface
            clay -> colors.surface
            lilac -> colors.glassSolid
            else -> AlertDialogDefaults.containerColor
        },
        titleContentColor = if (clay || minimal) colors.text else AlertDialogDefaults.titleContentColor,
        textContentColor = if (clay || minimal) colors.textMuted else AlertDialogDefaults.textContentColor,
        title={ Text(strings.t("android.settings.licensesTitle")) },
        text={
            val text=remember { vm.app.assets.open("provider/NOTICE.txt").bufferedReader().use { it.readText() } }
            Text(text,Modifier.heightIn(max=440.dp).verticalScroll(rememberScrollState()),style=typography.bodySmall)
        },
        confirmButton={ TextButton(onClick={ licenses=false }) { Text(strings.t("common.close")) } }
    )
}

@Composable internal fun SettingsSectionCard(colors: OpenfyColors, content: @Composable ColumnScope.() -> Unit) {
    if (OpenfyTheme.isMinimal) {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            content()
            Spacer(Modifier.height(4.dp))
            MinimalHairlineDivider(colors.line)
        }
        return
    }
    if (OpenfyTheme.material) {
        Surface(Modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.surfaceContainer, shape = MaterialTheme.shapes.large) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
        }
        return
    }
    if (OpenfyTheme.style == OpenfyThemeStyle.Clay) {
        val clayTokens = OpenfyTheme.clay
        val shape = clayCardShape(clayTokens)
        Column(
            Modifier.fillMaxWidth()
                .clay(
                    tier = ClayTier.Molded,
                    shape = shape,
                    colors = colors,
                    clay = clayTokens,
                    moldedVariant = ClayMoldedVariant.Surface
                )
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
            content = content
        )
        return
    }
    if (!isLilacGlass(colors)) {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp), content = content)
        return
    }
    val shape = RoundedCornerShape(Radii.feature)
    Column(
        Modifier.fillMaxWidth().openfyGlass(shape, colors, GlassLevel.Surface).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        content = content
    )
}

@Composable private fun SettingSwitch(title: String, checked: Boolean, onCheckedChange: (Boolean) -> Unit, subtitle: String? = null) {
    if (OpenfyTheme.isMinimal) MinimalSwitchRow(title, checked, onCheckedChange, subtitle)
    else if (OpenfyTheme.material) MaterialSwitchRow(title, checked, onCheckedChange, subtitle)
    else if (OpenfyTheme.style == OpenfyThemeStyle.Clay) ClaySwitchRow(title, checked, onCheckedChange, subtitle)
    else Row(verticalAlignment=Alignment.CenterVertically, horizontalArrangement=Arrangement.spacedBy(12.dp)) {
        Column(Modifier.weight(1f), verticalArrangement=Arrangement.spacedBy(2.dp)) {
            Text(title, style=MaterialTheme.typography.bodyMedium)
            if (subtitle != null) Text(subtitle, color=OpenfyTheme.colors.textMuted, style=MaterialTheme.typography.bodySmall)
        }
        Switch(checked, onCheckedChange)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable private fun BigPictureStyleSetting(selected: BigPictureStyle, onSelect: (BigPictureStyle) -> Unit) {
    val strings = LocalStrings.current
    val typography = MaterialTheme.typography
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val title = strings.t("settings.playbackAndAppearance.bigPictureStyle")
    val description = strings.t("settings.playbackAndAppearance.bigPictureStyleDesc")
    val choices = listOf(
        BigPictureStyle.Classic to strings.t("settings.playbackAndAppearance.bigPictureStyleClassic"),
        BigPictureStyle.Scenes to strings.t("settings.playbackAndAppearance.bigPictureStyleScenes")
    )

    Column(
        Modifier
            .fillMaxWidth()
            .semantics { testTag = "big-picture-style-setting" },
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        if (material) {
            val scheme = MaterialTheme.colorScheme
            ListItem(
                headlineContent = { Text(title, style = typography.bodyMedium, color = scheme.onSurface) },
                supportingContent = { Text(description, style = typography.bodySmall, color = scheme.onSurfaceVariant) },
                colors = ListItemDefaults.colors(containerColor = scheme.surfaceContainer)
            )
            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp)
                    .selectableGroup(),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                choices.forEach { (style, label) ->
                    val isSelected = selected == style
                    FilterChip(
                        selected = isSelected,
                        onClick = { onSelect(style) },
                        label = { Text(label, maxLines = 1) },
                        leadingIcon = if (isSelected) {
                            { Icon(Icons.Default.Check, null, Modifier.size(FilterChipDefaults.IconSize)) }
                        } else null,
                        colors = FilterChipDefaults.filterChipColors(
                            selectedContainerColor = scheme.secondaryContainer,
                            selectedLabelColor = scheme.onSecondaryContainer,
                            selectedLeadingIconColor = scheme.onSecondaryContainer
                        ),
                        border = FilterChipDefaults.filterChipBorder(
                            enabled = true,
                            selected = isSelected,
                            borderColor = scheme.outline
                        ),
                        modifier = Modifier
                            .weight(1f)
                            .heightIn(min = 48.dp)
                            .openfyFocusRing(MaterialTheme.shapes.small)
                            .semantics { testTag = "big-picture-style-${style.value}" }
                    )
                }
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(title, style = typography.bodyMedium, color = colors.text)
                Text(description, color = colors.textMuted, style = typography.bodySmall)
            }
            if (clay) {
                FlowRow(
                    Modifier
                        .fillMaxWidth()
                        .selectableGroup(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    choices.forEach { (style, label) ->
                        PillChip(label, selected == style) { onSelect(style) }
                    }
                }
            } else {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .selectableGroup(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    choices.forEach { (style, label) ->
                        val isSelected = selected == style
                        FilterChip(
                            selected = isSelected,
                            onClick = { onSelect(style) },
                            label = { Text(label, maxLines = 1) },
                            leadingIcon = if (isSelected) {
                                { Icon(Icons.Default.Check, null, Modifier.size(FilterChipDefaults.IconSize)) }
                            } else null,
                            modifier = Modifier
                                .weight(1f)
                                .heightIn(min = 48.dp)
                                .semantics { testTag = "big-picture-style-${style.value}" }
                        )
                    }
                }
            }
        }
    }
}

package app.openfy.android.ui

import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.ArrowBack
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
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
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal val Effects = booleanPreferencesKey("effects")
internal val Motion = booleanPreferencesKey("motionArt")
internal val MotionUi = booleanPreferencesKey("motionUi")
internal val BigPictureStylePref = stringPreferencesKey("bigPictureStyle")

internal enum class SettingsPage {
    Hub,
    Personalization,
    Music,
    PlaybackAndAppearance,
    Transitions,
    Wallpaper,
    Sync,
    Storage,
}

internal enum class PersonalizationTab {
    Theme,
    Logo,
    Font,
    Language,
}

internal fun nextBackSettingsPage(current: SettingsPage): SettingsPage? =
    if (current == SettingsPage.Hub) null else SettingsPage.Hub

internal fun themeDisplayName(themeId: String, strings: OpenfyStrings): String = when (normalizeTheme(themeId)) {
    ThemeGlass -> strings.t("settings.personalization.themes.glass.name")
    ThemeMaterial -> strings.t("settings.personalization.themes.material.name")
    ThemeClay -> strings.t("settings.personalization.themes.clay.name")
    ThemeMinimal -> strings.t("settings.personalization.themes.minimal.name")
    else -> strings.t("settings.personalization.themes.classic.name")
}

internal fun themeModeDisplayName(mode: String, strings: OpenfyStrings): String = when (normalizeThemeMode(mode)) {
    ModeLight -> strings.t("settings.personalization.modes.light")
    ModeDark -> strings.t("settings.personalization.modes.dark")
    else -> strings.t("settings.personalization.modes.system")
}

internal fun personalizationSummary(themeId: String, mode: String, strings: OpenfyStrings): String =
    "${themeDisplayName(themeId, strings)} · ${themeModeDisplayName(mode, strings)}"

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun SettingsScreen(
    vm: OpenfyViewModel,
    update: UpdateState,
    effects: Boolean,
    motion: Boolean,
    motionUi: Boolean = true,
    theme: String = ThemeClassic,
    themeMode: String = ModeSystem,
    dark: Boolean = true,
    dynamic: Boolean = false,
    themeColors: ThemeColors = emptyMap(),
    logo: String = LogoAuto,
    font: String = FontOpenfy,
    language: String = LocaleSystem,
    dismiss: () -> Unit,
    importFiles: () -> Unit,
    importFolder: () -> Unit,
    notice: String?,
    backEnabled: Boolean = true,
    onPreviewColor: (styleId: String, choice: ColorChoice) -> Unit = { _, _ -> },
    onCommitColor: ((styleId: String, choice: ColorChoice) -> Unit)? = null,
    onReleaseNotes: () -> Unit = {},
) {
    val strings = LocalStrings.current
    var spotify by remember { mutableStateOf(false) }
    var equalizer by rememberSaveable { mutableStateOf(false) }
    var pageName by rememberSaveable { mutableStateOf(SettingsPage.Hub.name) }
    var tabName by rememberSaveable { mutableStateOf(PersonalizationTab.Theme.name) }
    val currentPage = remember(pageName) {
        SettingsPage.entries.firstOrNull { it.name == pageName } ?: SettingsPage.Hub
    }
    val currentTab = remember(tabName) {
        PersonalizationTab.entries.firstOrNull { it.name == tabName } ?: PersonalizationTab.Theme
    }
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val lilac = OpenfyTheme.isGlass
    val reduced = LocalReducedMotion.current
    var backProgress by remember { mutableFloatStateOf(0f) }

    val navigateBack: () -> Unit = {
        val target = nextBackSettingsPage(currentPage)
        if (target != null) {
            pageName = target.name
        } else {
            dismiss()
        }
    }

    PredictiveBackHandler(enabled = backEnabled && !spotify && !equalizer) { progress ->
        try {
            progress.collect { event -> backProgress = event.progress }
            backProgress = 0f
            navigateBack()
        } catch (_: CancellationException) {
            backProgress = 0f
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .blockUnderlyingTouches(),
    ) {
        SystemBarAppearance(dark = dark, bg = colors.bg)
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
            color = colors.bg,
            tonalElevation = 0.dp,
            shadowElevation = 0.dp,
        ) {
            val containerMod = if (clay) {
                Modifier.fillMaxSize().safeDrawingPadding()
            } else {
                Modifier.fillMaxSize().glassAtmosphere(OpenfyTheme.style, OpenfyTheme.tokens, active = lilac).safeDrawingPadding()
            }
            Box(containerMod) {
                AnimatedContent(
                    targetState = currentPage,
                    transitionSpec = {
                        when {
                            reduced -> fadeIn(snap()) togetherWith fadeOut(snap())
                            minimal -> fadeIn(tween(MinimalQuietMotionMs)) togetherWith fadeOut(tween(MinimalQuietMotionMs))
                            targetState != SettingsPage.Hub && initialState == SettingsPage.Hub ->
                                (fadeIn(tween(200)) + slideInHorizontally(tween(220)) { it / 6 }) togetherWith
                                    (fadeOut(tween(140)) + slideOutHorizontally(tween(180)) { -it / 10 })
                            targetState == SettingsPage.Hub && initialState != SettingsPage.Hub ->
                                (fadeIn(tween(200)) + slideInHorizontally(tween(220)) { -it / 10 }) togetherWith
                                    (fadeOut(tween(140)) + slideOutHorizontally(tween(180)) { it / 6 })
                            else -> fadeIn(tween(180)) togetherWith fadeOut(tween(140))
                        }
                    },
                    label = "settingsPageTransition",
                ) { page ->
                    when (page) {
                        SettingsPage.Hub -> SettingsHubPage(
                            vm = vm,
                            update = update,
                            theme = theme,
                            themeMode = themeMode,
                            onDismiss = dismiss,
                            onOpenPage = { pageName = it.name },
                            onOpenEqualizer = { equalizer = true },
                            notice = notice,
                            onReleaseNotes = onReleaseNotes,
                        )
                        SettingsPage.Personalization -> PersonalizationSettingsPage(
                            vm = vm,
                            selectedTab = currentTab,
                            onSelectTab = { tabName = it.name },
                            theme = theme,
                            themeMode = themeMode,
                            dark = dark,
                            dynamic = dynamic,
                            themeColors = themeColors,
                            logo = logo,
                            font = font,
                            language = language,
                            onPreviewColor = onPreviewColor,
                            onCommitColor = onCommitColor,
                            onBack = { pageName = SettingsPage.Hub.name },
                        )
                        SettingsPage.Music -> MusicSettingsPage(
                            importFiles = importFiles,
                            importFolder = importFolder,
                            onOpenSpotify = { spotify = true },
                            onBack = { pageName = SettingsPage.Hub.name },
                        )
                        SettingsPage.PlaybackAndAppearance -> PlaybackSettingsPage(
                            vm = vm,
                            effects = effects,
                            motion = motion,
                            motionUi = motionUi,
                            onBack = { pageName = SettingsPage.Hub.name },
                        )
                        SettingsPage.Transitions -> TransitionsSettingsPage(
                            vm = vm,
                            onBack = { pageName = SettingsPage.Hub.name },
                        )
                        SettingsPage.Wallpaper -> WallpaperSettingsPage(
                            vm = vm,
                            effects = effects,
                            onBack = { pageName = SettingsPage.Hub.name },
                        )
                        SettingsPage.Sync -> SyncSettingsPage(
                            vm = vm,
                            notice = notice,
                            onBack = { pageName = SettingsPage.Hub.name },
                        )
                        SettingsPage.Storage -> StorageSettingsPage(
                            vm = vm,
                            notice = notice,
                            onBack = { pageName = SettingsPage.Hub.name },
                        )
                    }
                }
            }
        }
        AnimatedVisibility(
            visible = spotify,
            enter = if (reduced) fadeIn(snap()) else fadeIn(tween(220)) + slideInHorizontally(tween(240)) { it / 4 },
            exit = if (reduced) fadeOut(snap()) else fadeOut(tween(160)) + slideOutHorizontally(tween(180)) { it / 4 },
        ) {
            // A manual search from the review list switches to Buscar, so Settings closes with it.
            val query = remember { vm.search.value.query }
            SpotifyImportScreen(vm) { spotify = false; if (vm.search.value.query != query) dismiss() }
        }
        AnimatedVisibility(
            visible = equalizer,
            enter = if (reduced) fadeIn(snap()) else fadeIn(tween(220)) + slideInHorizontally(tween(240)) { it / 4 },
            exit = if (reduced) fadeOut(snap()) else fadeOut(tween(160)) + slideOutHorizontally(tween(180)) { it / 4 },
        ) {
            EqualizerScreen(vm) { equalizer = false }
        }
    }
}

@Composable
private fun SettingsTopBar(title: String, onBack: () -> Unit) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val lilac = OpenfyTheme.isGlass
    val translucent = isGlassTranslucent()
    val typography = MaterialTheme.typography

    Column(Modifier.fillMaxWidth()) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = Gutter, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(if (lilac || clay || minimal) 8.dp else 0.dp),
        ) {
            if (minimal) MinimalIconButton(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), onClick = onBack, outlined = true)
            else if (material) MaterialIconAction(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), onBack)
            else if (clay) TopBarClayAction(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), onClick = onBack)
            else if (lilac) TopBarGlassAction(Icons.Default.ArrowBack, strings.t("common.back"), colors, translucent, onBack)
            else ActionIcon(Icons.Default.ArrowBack, strings.t("common.back"), action = onBack)
            Text(
                title,
                style = typography.headlineMedium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f).semantics { heading() },
            )
        }
        if (minimal) MinimalHairlineDivider(colors.line)
    }
}

@Composable
internal fun SettingsLazyPage(
    title: String,
    onBack: () -> Unit,
    headerAddon: (@Composable () -> Unit)? = null,
    content: androidx.compose.foundation.lazy.LazyListScope.() -> Unit,
) {
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val listState = rememberLazyListState()
    val listMod = if (clay) {
        Modifier
            .fillMaxSize()
            .clayScrollEdgeFade(listState, colors.bg, fadeHeight = 28.dp)
    } else {
        Modifier.fillMaxSize()
    }
    Column(Modifier.fillMaxSize()) {
        SettingsTopBar(title, onBack)
        headerAddon?.invoke()
        LazyColumn(
            state = listState,
            modifier = listMod,
            contentPadding = PaddingValues(horizontal = Gutter, vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
            content = content,
        )
    }
}

@Composable
private fun SettingsHubPage(
    vm: OpenfyViewModel,
    update: UpdateState,
    theme: String,
    themeMode: String,
    onDismiss: () -> Unit,
    onOpenPage: (SettingsPage) -> Unit,
    onOpenEqualizer: () -> Unit,
    notice: String?,
    onReleaseNotes: () -> Unit = {},
) {
    val context = LocalContext.current
    val strings = LocalStrings.current
    val typography = MaterialTheme.typography
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val material = OpenfyTheme.material

    SettingsLazyPage(title = strings.t("settings.title"), onBack = onDismiss) {
        item(key = "version") {
            Text(
                "Openfy ${BuildConfig.VERSION_NAME} · ${BuildConfig.VERSION_CODE}",
                color = colors.textMuted,
                style = typography.bodyMedium,
            )
        }
        item(key = "updates") {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    strings.t("settings.updates.githubTitle"),
                    style = typography.titleLarge,
                    modifier = Modifier.padding(top = 4.dp, bottom = 4.dp).semantics { heading() },
                )
                SettingsSectionCard(colors) {
                    Text(update.message, color = colors.textMuted, style = typography.bodyMedium)
                    update.progress?.let {
                        if (minimal) {
                            LinearProgressIndicator(
                                progress = { it / 100f },
                                modifier = Modifier.fillMaxWidth().height(2.dp),
                                color = colors.accent,
                                trackColor = minimalControlBorderColor(OpenfyTheme.tokens),
                                strokeCap = StrokeCap.Butt,
                                gapSize = 0.dp,
                                drawStopIndicator = {},
                            )
                        } else {
                            LinearProgressIndicator(progress = { it / 100f }, modifier = Modifier.fillMaxWidth())
                        }
                        Text("$it %", color = colors.textMuted, style = typography.bodySmall)
                    }
                    SettingsSecondaryButton(onClick = { vm.run { vm.app.updates.check() } }, enabled = !update.busy) {
                        Text(strings.t("settings.updates.check"))
                    }
                    SettingsSecondaryButton(onClick = onReleaseNotes) {
                        Text(strings.t("settings.updates.releaseNotes"))
                    }
                    if (update.release != null) {
                        val actionLabel = strings.t(if (update.ready) "settings.updates.installUpdate" else "settings.updates.downloadApk")
                        val actionClick: () -> Unit = { vm.run { if (update.ready) vm.app.updates.install(context) else vm.app.updates.download() } }
                        if (minimal) MinimalPrimaryButton(onClick = actionClick, enabled = !update.busy) { Text(actionLabel) }
                        else if (clay) ClayPrimaryButton(onClick = actionClick, enabled = !update.busy) { Text(actionLabel) }
                        else Button(onClick = actionClick, enabled = !update.busy) { Text(actionLabel) }
                        Text(strings.t("settings.updates.androidConfirmHint"), color = colors.textMuted, style = typography.bodySmall)
                    }
                }
            }
        }
        item(key = "categories") {
            val personalizationSummary = remember(theme, themeMode, strings) {
                personalizationSummary(theme, themeMode, strings)
            }
            val dividerColor = if (material) MaterialTheme.colorScheme.outlineVariant else colors.line.copy(alpha = 0.55f)
            SettingsSectionCard(colors) {
                SettingsCategoryRow(
                    title = strings.t("settings.personalization.title"),
                    subtitle = strings.t("android.settings.personalizationDesc"),
                    summary = personalizationSummary,
                    summaryAccent = false,
                    onClick = { onOpenPage(SettingsPage.Personalization) },
                )
                CategoryDivider(minimal, dividerColor)
                SettingsCategoryRow(
                    title = strings.t("android.settings.yourMusic"),
                    subtitle = strings.t("android.settings.yourMusicDesc"),
                    onClick = { onOpenPage(SettingsPage.Music) },
                )
                CategoryDivider(minimal, dividerColor)
                SettingsCategoryRow(
                    title = strings.t("settings.playbackAndAppearance.title"),
                    subtitle = strings.t("android.settings.playbackDesc"),
                    onClick = { onOpenPage(SettingsPage.PlaybackAndAppearance) },
                )
                CategoryDivider(minimal, dividerColor)
                EqualizerHubRow(vm = vm, onOpen = onOpenEqualizer)
                CategoryDivider(minimal, dividerColor)
                TransitionsHubRow(vm = vm, onOpen = { onOpenPage(SettingsPage.Transitions) })
                CategoryDivider(minimal, dividerColor)
                WallpaperHubRow(onOpen = { onOpenPage(SettingsPage.Wallpaper) })
                CategoryDivider(minimal, dividerColor)
                SyncHubRow(vm = vm, onOpen = { onOpenPage(SettingsPage.Sync) })
                CategoryDivider(minimal, dividerColor)
                SettingsCategoryRow(
                    title = strings.t("android.settings.storageCategoryTitle"),
                    subtitle = strings.t("android.settings.storageDesc"),
                    onClick = { onOpenPage(SettingsPage.Storage) },
                )
            }
        }
        if (notice != null) {
            item(key = "notice") {
                Text(notice, color = colors.textMuted, style = typography.bodyMedium)
            }
        }
    }
}

@Composable
private fun CategoryDivider(minimal: Boolean, color: androidx.compose.ui.graphics.Color) {
    if (minimal) MinimalHairlineDivider(OpenfyTheme.colors.line)
    else HorizontalDivider(color = color, thickness = 1.dp)
}

@Composable
private fun EqualizerHubRow(vm: OpenfyViewModel, onOpen: () -> Unit) {
    val strings = LocalStrings.current
    val effects by vm.audioEffects.collectAsStateWithLifecycle()
    val statusText = remember(effects.equalizer.enabled, effects.equalizer.presetId, effects.customPresets, strings.locale) {
        if (effects.equalizer.enabled) EqualizerCurveMath.currentPresetLabel(effects, strings)
        else strings.t("settings.equalizer.off")
    }
    SettingsCategoryRow(
        title = strings.t("settings.equalizer.title"),
        subtitle = strings.t("settings.equalizer.description"),
        summary = statusText,
        summaryAccent = effects.equalizer.enabled,
        onClick = onOpen,
    )
}

@Composable
private fun WallpaperHubRow(onOpen: () -> Unit) {
    val context = LocalContext.current
    val strings = LocalStrings.current
    var status by remember { mutableStateOf<LiveWallpaperStatus?>(null) }
    LaunchedEffect(context) {
        status = readWallpaperStatus(context)
    }
    val summary = status?.let { strings.t(it.labelKey) }
    SettingsCategoryRow(
        title = strings.t("android.settings.wallpaper"),
        subtitle = strings.t("android.settings.wallpaperDesc"),
        summary = summary,
        summaryAccent = status != null && status != LiveWallpaperStatus.INACTIVE,
        onClick = onOpen,
    )
}

@Composable
private fun SyncHubRow(vm: OpenfyViewModel, onOpen: () -> Unit) {
    val strings = LocalStrings.current
    val status by vm.app.sync.status.collectAsStateWithLifecycle()
    SettingsCategoryRow(
        title = strings.t("android.settings.syncWithPc"),
        subtitle = strings.t("android.settings.syncDesc"),
        summary = status,
        summaryAccent = vm.app.sync.linked,
        onClick = onOpen,
    )
}

@Composable
internal fun SettingsCategoryRow(
    title: String,
    subtitle: String,
    summary: String? = null,
    summaryAccent: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val typography = MaterialTheme.typography
    val stackSummary = LocalDensity.current.fontScale >= 1.4f
    val summaryColor = when {
        !summaryAccent -> colors.textMuted
        isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark) -> glassAccentInk(OpenfyTheme.style, OpenfyTheme.isDark, OpenfyTheme.tokens, colors.accent)
        else -> colors.accent
    }

    if (material) {
        val scheme = MaterialTheme.colorScheme
        ListItem(
            headlineContent = {
                Text(title, style = typography.bodyMedium, fontWeight = FontWeight.Medium)
            },
            supportingContent = {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(subtitle, style = typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    if (stackSummary && summary != null) {
                        Text(summary, color = summaryColor, style = typography.labelMedium)
                    }
                }
            },
            trailingContent = {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    if (!stackSummary && summary != null) {
                        Text(
                            summary,
                            color = summaryColor,
                            style = typography.labelMedium,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.widthIn(max = 128.dp),
                        )
                    }
                    Icon(
                        Icons.AutoMirrored.Filled.KeyboardArrowRight,
                        contentDescription = null,
                        tint = scheme.onSurfaceVariant,
                        modifier = Modifier.size(20.dp),
                    )
                }
            },
            colors = ListItemDefaults.colors(containerColor = scheme.surfaceContainer),
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 56.dp)
                .openfyFocusRing(MaterialTheme.shapes.large, offset = (-2).dp)
                .clickable(role = Role.Button, onClick = onClick),
        )
        return
    }

    val rowShape = when {
        minimal -> MinimalControlShape
        clay -> RoundedCornerShape(14.dp)
        else -> RoundedCornerShape(Radii.card)
    }
    val focusMod = when {
        minimal -> Modifier.minimalFocusRing(rowShape, inward = true)
        clay -> Modifier.clayFocusRing(rowShape, focusColor = colors.focus, offset = 2.dp)
        else -> Modifier.openfyFocusRing(rowShape, offset = (-2).dp)
    }
    val pressMod = when {
        minimal -> Modifier
        clay -> Modifier.clayPressFeedback(OpenfyTheme.clay, rowShape, scaleTarget = 0.99f)
        else -> Modifier.motionPressScale(MotionPressTier.Row)
    }
    val clickMod = if (minimal) {
        Modifier.clickable(
            interactionSource = null,
            indication = minimalPressIndication(rowShape),
            role = Role.Button,
            onClick = onClick,
        )
    } else {
        Modifier.clickable(role = Role.Button, onClick = onClick)
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 56.dp)
            .then(focusMod)
            .clip(rowShape)
            .then(pressMod)
            .then(clickMod)
            .padding(vertical = 6.dp, horizontal = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(
            Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                title,
                color = colors.text,
                style = typography.bodyMedium,
                fontWeight = FontWeight.Medium,
            )
            Text(
                subtitle,
                color = colors.textMuted,
                style = if (minimal) typography.bodySmall.minimalWrapping(LocalStrings.current.locale) else typography.bodySmall,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            if (stackSummary && summary != null) {
                Text(
                    summary,
                    color = summaryColor,
                    style = typography.labelMedium,
                )
            }
        }
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            if (!stackSummary && summary != null) {
                Text(
                    summary,
                    color = summaryColor,
                    style = typography.labelMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.widthIn(max = 128.dp),
                )
            }
            Icon(
                Icons.AutoMirrored.Filled.KeyboardArrowRight,
                contentDescription = null,
                tint = colors.textMuted,
                modifier = Modifier.size(20.dp),
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PersonalizationSettingsPage(
    vm: OpenfyViewModel,
    selectedTab: PersonalizationTab,
    onSelectTab: (PersonalizationTab) -> Unit,
    theme: String,
    themeMode: String,
    dark: Boolean,
    dynamic: Boolean,
    themeColors: ThemeColors,
    logo: String,
    font: String,
    language: String,
    onPreviewColor: (styleId: String, choice: ColorChoice) -> Unit,
    onCommitColor: ((styleId: String, choice: ColorChoice) -> Unit)?,
    onBack: () -> Unit,
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val typography = MaterialTheme.typography
    val tabs = remember(strings) {
        listOf(
            PersonalizationTab.Theme to strings.t("android.settings.tabTheme"),
            PersonalizationTab.Logo to strings.t("android.settings.tabLogo"),
            PersonalizationTab.Font to strings.t("android.settings.tabFont"),
            PersonalizationTab.Language to strings.t("android.settings.tabLanguage"),
        )
    }

    SettingsLazyPage(
        title = strings.t("settings.personalization.title"),
        onBack = onBack,
        headerAddon = {
            if (clay) {
                FlowRow(
                    Modifier
                        .fillMaxWidth()
                        .padding(horizontal = Gutter, vertical = 4.dp)
                        .selectableGroup(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    tabs.forEach { (tab, label) ->
                        PillChip(label, selectedTab == tab) { onSelectTab(tab) }
                    }
                }
            } else {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState())
                        .padding(horizontal = Gutter, vertical = 4.dp)
                        .selectableGroup(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    tabs.forEach { (tab, label) ->
                        PillChip(label, selectedTab == tab) { onSelectTab(tab) }
                    }
                }
            }
        },
    ) {
        when (selectedTab) {
            PersonalizationTab.Theme -> {
                item(key = "pers:theme") {
                    val renderThemePicker: @Composable () -> Unit = {
                        ThemePicker(
                            theme = theme,
                            mode = themeMode,
                            dark = dark,
                            dynamic = dynamic,
                            themeColors = themeColors,
                            onSelectTheme = { chosen -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[ThemePref] = chosen } } },
                            onSelectMode = { chosen -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[ThemeModePref] = chosen } } },
                            onDynamicChange = { checked -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[ThemeDynamicPref] = checked } } },
                            onPreviewColor = onPreviewColor,
                            onSelectColor = { styleId, choice ->
                                if (onCommitColor != null) {
                                    onCommitColor(styleId, choice)
                                } else {
                                    vm.run {
                                        vm.app.themePreferences.edit { prefs ->
                                            val current = normalizeThemeColors(prefs[ThemeColorsPref]).toMutableMap()
                                            current[styleId] = choice
                                            prefs[ThemeColorsPref] = serializeThemeColors(current)
                                        }
                                    }
                                }
                            },
                        )
                    }
                    if (clay) SettingsSectionCard(colors) { renderThemePicker() } else renderThemePicker()
                }
            }
            PersonalizationTab.Logo -> {
                item(key = "pers:logo") {
                    BrandLogoPicker(
                        logoChoice = logo,
                        themeId = theme,
                        dark = dark,
                        themeColors = themeColors,
                        onSelectLogo = { chosen -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[LogoPref] = chosen } } },
                    )
                }
            }
            PersonalizationTab.Font -> {
                item(key = "pers:font") {
                    BrandFontPicker(
                        fontChoice = font,
                        onSelectFont = { chosen -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[FontPref] = chosen } } },
                    )
                }
            }
            PersonalizationTab.Language -> {
                item(key = "pers:language") {
                    SettingsSectionCard(colors) {
                        Text(strings.t("locale.title"), style = typography.titleSmall)
                        Text(strings.t("locale.description"), color = colors.textMuted, style = typography.bodySmall)
                        val localeChoices = listOf(
                            LocaleSystem to strings.t("locale.system"),
                            LocaleEsMx to strings.t("locale.esMX"),
                            LocaleEnUs to strings.t("locale.enUS"),
                        )
                        if (clay || minimal) {
                            FlowRow(
                                Modifier.fillMaxWidth().then(if (clay) Modifier.padding(vertical = 4.dp) else Modifier),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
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
                                        modifier = Modifier.weight(1f),
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun MusicSettingsPage(
    importFiles: () -> Unit,
    importFolder: () -> Unit,
    onOpenSpotify: () -> Unit,
    onBack: () -> Unit,
) {
    val strings = LocalStrings.current
    val typography = MaterialTheme.typography
    val colors = OpenfyTheme.colors

    SettingsLazyPage(title = strings.t("android.settings.yourMusic"), onBack = onBack) {
        item(key = "music:card") {
            SettingsSectionCard(colors) {
                Text(strings.t("android.settings.yourMusicDesc"), color = colors.textMuted, style = typography.bodyMedium)
                SettingsSecondaryButton(onClick = importFiles) { Text(strings.t("android.settings.importFiles")) }
                SettingsSecondaryButton(onClick = importFolder) { Text(strings.t("android.settings.importFolder")) }
                SettingsSecondaryButton(onClick = onOpenSpotify) { Text(strings.t("android.settings.importSpotify")) }
            }
        }
    }
}

@Composable
private fun PlaybackSettingsPage(
    vm: OpenfyViewModel,
    effects: Boolean,
    motion: Boolean,
    motionUi: Boolean,
    onBack: () -> Unit,
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val devicePrefs by vm.app.preferences.data.collectAsStateWithLifecycle(initialValue = emptyPreferences())
    val currentBigPictureStyle = bigPictureStyle(devicePrefs[BigPictureStylePref])

    SettingsLazyPage(title = strings.t("settings.playbackAndAppearance.title"), onBack = onBack) {
        item(key = "playback:card") {
            SettingsSectionCard(colors) {
                SettingSwitch(
                    strings.t("settings.playbackAndAppearance.ambientMotion"),
                    effects,
                    { checked -> vm.run { vm.app.preferences.edit { it[Effects] = checked } } },
                    strings.t("settings.playbackAndAppearance.ambientMotionDesc"),
                )
                SettingSwitch(
                    strings.t("settings.playbackAndAppearance.motionArt"),
                    motion,
                    { checked -> vm.run { vm.app.preferences.edit { it[Motion] = checked } } },
                    strings.t("android.settings.motionArtDesc"),
                )
                BigPictureStyleSetting(
                    selected = currentBigPictureStyle,
                    onSelect = { chosen -> vm.run { vm.app.preferences.edit { it[BigPictureStylePref] = chosen.value } } },
                )
                SettingSwitch(
                    strings.t("settings.playbackAndAppearance.uiMotion"),
                    motionUi,
                    { checked -> vm.run { vm.app.preferences.edit { it[MotionUi] = checked } } },
                    strings.t("settings.playbackAndAppearance.uiMotionDesc"),
                )
            }
        }
    }
}

@Composable
private fun WallpaperSettingsPage(
    vm: OpenfyViewModel,
    effects: Boolean,
    onBack: () -> Unit,
) {
    val strings = LocalStrings.current
    SettingsLazyPage(title = strings.t("android.wallpaper.title"), onBack = onBack) {
        item(key = "wallpaper:content") {
            LiveWallpaperSettings(vm, effects, showTitle = false)
        }
    }
}

@Composable
private fun SyncSettingsPage(
    vm: OpenfyViewModel,
    notice: String?,
    onBack: () -> Unit,
) {
    val strings = LocalStrings.current
    val typography = MaterialTheme.typography
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val sync = vm.app.sync
    val status by sync.status.collectAsStateWithLifecycle()
    val linked = sync.linked
    val origin = sync.origin
    var address by rememberSaveable { mutableStateOf(origin) }
    var code by rememberSaveable { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }

    SettingsLazyPage(title = strings.t("android.settings.syncWithPc"), onBack = onBack) {
        item(key = "sync:card") {
            SettingsSectionCard(colors) {
                Text(strings.t("android.settings.syncDesc"), color = colors.textMuted, style = typography.bodyMedium)
                Text(status, color = colors.accent, style = typography.bodyMedium)
                if (linked) {
                    Text(origin, color = colors.textMuted, style = typography.bodyMedium)
                    val refreshClick: () -> Unit = { vm.run { busy = true; try { vm.app.sync.exchange() } finally { busy = false } } }
                    if (minimal) MinimalPrimaryButton(onClick = refreshClick, enabled = !busy) { Text(strings.t("common.refresh")) }
                    else if (clay) ClayPrimaryButton(onClick = refreshClick, enabled = !busy) { Text(strings.t("common.refresh")) }
                    else Button(onClick = refreshClick, enabled = !busy) { Text(strings.t("common.refresh")) }
                    TextButton(onClick = { vm.app.sync.unlink() }, modifier = Modifier.heightIn(min = 48.dp)) {
                        Text(strings.t("android.settings.syncUnlink"))
                    }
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
                    OutlinedTextField(
                        address,
                        { address = it },
                        Modifier.fillMaxWidth(),
                        label = { Text(strings.t("android.settings.syncAddress")) },
                        singleLine = true,
                        shape = fieldShape,
                        colors = fieldColors,
                    )
                    OutlinedTextField(
                        code,
                        { code = it },
                        Modifier.fillMaxWidth(),
                        label = { Text(strings.t("android.settings.syncCode")) },
                        singleLine = true,
                        shape = fieldShape,
                        colors = fieldColors,
                    )
                    val pairClick: () -> Unit = { vm.run { busy = true; try { vm.app.sync.pair(address, code); code = "" } finally { busy = false } } }
                    val pairEnabled = !busy && address.isNotBlank() && code.isNotBlank()
                    val pairLabel = if (busy) strings.t("common.loading") else strings.t("android.settings.syncConnect")
                    if (minimal) MinimalPrimaryButton(onClick = pairClick, enabled = pairEnabled) { Text(pairLabel) }
                    else if (clay) ClayPrimaryButton(onClick = pairClick, enabled = pairEnabled) { Text(pairLabel) }
                    else Button(onClick = pairClick, enabled = pairEnabled) { Text(pairLabel) }
                }
            }
        }
        if (notice != null) {
            item(key = "sync:notice") {
                Text(notice, color = colors.textMuted, style = typography.bodyMedium)
            }
        }
    }
}

@Composable
private fun StorageSettingsPage(
    vm: OpenfyViewModel,
    notice: String?,
    onBack: () -> Unit,
) {
    val strings = LocalStrings.current
    val typography = MaterialTheme.typography
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val lilac = OpenfyTheme.isGlass
    var licenses by remember { mutableStateOf(false) }

    SettingsLazyPage(title = strings.t("android.settings.storageCategoryTitle"), onBack = onBack) {
        item(key = "storage:card") {
            SettingsSectionCard(colors) {
                Text(strings.t("android.settings.storageDesc"), color = colors.textMuted, style = typography.bodyMedium)
                Text("YouTube.js · QuickJS-KT · AndroidX Media3", style = typography.bodySmall, color = colors.textMuted)
                TextButton(onClick = { licenses = true }) { Text(strings.t("android.settings.openSourceLicenses")) }
            }
        }
        if (notice != null) {
            item(key = "storage:notice") {
                Text(notice, color = colors.textMuted, style = typography.bodyMedium)
            }
        }
    }

    if (licenses) {
        var licenseText by remember { mutableStateOf<String?>(null) }
        LaunchedEffect(Unit) {
            licenseText = withContext(Dispatchers.IO) {
                vm.app.assets.open("provider/NOTICE.txt").bufferedReader().use { it.readText() }
            }
        }
        AlertDialog(
            onDismissRequest = { licenses = false },
            modifier = if (minimal) Modifier.border(1.dp, minimalControlBorderColor(OpenfyTheme.tokens), MinimalDialogShape) else Modifier,
            shape = when {
                minimal -> MinimalDialogShape
                clay -> clayDialogShape(OpenfyTheme.clay)
                else -> AlertDialogDefaults.shape
            },
            tonalElevation = if (minimal) 0.dp else AlertDialogDefaults.TonalElevation,
            containerColor = when {
                minimal -> colors.surface
                clay -> colors.surface
                lilac -> colors.glassSolid
                else -> AlertDialogDefaults.containerColor
            },
            titleContentColor = if (clay || minimal) colors.text else AlertDialogDefaults.titleContentColor,
            textContentColor = if (clay || minimal) colors.textMuted else AlertDialogDefaults.textContentColor,
            title = { Text(strings.t("android.settings.licensesTitle")) },
            text = {
                val loaded = licenseText
                if (loaded == null) {
                    LicensesTextSkeleton()
                } else {
                    Text(loaded, Modifier.heightIn(max = 440.dp).verticalScroll(rememberScrollState()), style = typography.bodySmall)
                }
            },
            confirmButton = { TextButton(onClick = { licenses = false }) { Text(strings.t("common.close")) } },
        )
    }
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
    if (!OpenfyTheme.isGlass) {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp), content = content)
        return
    }
    val shape = RoundedCornerShape(Radii.feature)
    Column(
        Modifier.fillMaxWidth().openfyGlass(shape, GlassLevel.Surface).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        content = content
    )
}

@Composable private fun SettingSwitch(title: String, checked: Boolean, onCheckedChange: (Boolean) -> Unit, subtitle: String? = null) {
    if (OpenfyTheme.isMinimal) MinimalSwitchRow(title, checked, onCheckedChange, subtitle)
    else if (OpenfyTheme.material) MaterialSwitchRow(title, checked, onCheckedChange, subtitle)
    else if (OpenfyTheme.style == OpenfyThemeStyle.Clay) ClaySwitchRow(title, checked, onCheckedChange, subtitle)
    else Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = MaterialTheme.typography.bodyMedium)
            if (subtitle != null) Text(subtitle, color = OpenfyTheme.colors.textMuted, style = MaterialTheme.typography.bodySmall)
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

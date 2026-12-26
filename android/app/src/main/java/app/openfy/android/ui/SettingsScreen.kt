package app.openfy.android.ui

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.activity.compose.PredictiveBackHandler
import app.openfy.android.OpenfyApplication
import app.openfy.android.data.exportLibrary
import app.openfy.android.data.importLibrary
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.FileProvider
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.SmartDisplay
import androidx.compose.material.icons.outlined.Wallpaper
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Palette
import androidx.compose.material.icons.rounded.Storage
import androidx.compose.material.icons.rounded.Sync
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.ArrowBack
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircleOutline
import androidx.compose.material.icons.filled.CloudOff
import androidx.compose.material.icons.filled.Computer
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.QrCodeScanner
import androidx.compose.material.icons.filled.Smartphone
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.filled.Wifi
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.OffsetMapping
import androidx.compose.ui.text.input.TransformedText
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.emptyPreferences
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openfy.android.BuildConfig
import app.openfy.android.data.DiagnosticsLog
import app.openfy.android.lyrics.BigPictureStyle
import app.openfy.android.lyrics.bigPictureStyle
import app.openfy.android.playback.QueuePosition
import app.openfy.android.preferences
import app.openfy.android.sync.DiscoveredPc
import app.openfy.android.sync.PAIRING_CODE_LENGTH
import app.openfy.android.sync.SyncConnectionStatus
import app.openfy.android.sync.SyncErrorKind
import app.openfy.android.sync.SyncException
import app.openfy.android.sync.isValidPairingCode
import app.openfy.android.sync.normalizePairingCode
import app.openfy.android.sync.parseManualAddress
import app.openfy.android.themePreferences
import app.openfy.android.updates.UpdateState
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal val Effects = booleanPreferencesKey("effects")
internal val Motion = booleanPreferencesKey("motionArt")
internal val MotionUi = booleanPreferencesKey("motionUi")
internal val WallpaperFpsPref = intPreferencesKey("wallpaperFps")
/** Legacy single idle image flag; it seeds both per-screen flags below until they are written. */
internal val WallpaperFallbackPref = booleanPreferencesKey("wallpaperFallback")
internal val WallpaperFallbackLockPref = booleanPreferencesKey("wallpaperFallbackLock")
internal val WallpaperFallbackHomePref = booleanPreferencesKey("wallpaperFallbackHome")
internal val BigPictureStylePref = stringPreferencesKey("bigPictureStyle")
internal val QueuePositionPref = stringPreferencesKey("queuePosition")
internal val MixLayoutPref = stringPreferencesKey("mix_layout")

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
                    icon = Icons.Rounded.Palette,
                    title = strings.t("settings.personalization.title"),
                    subtitle = strings.t("android.settings.personalizationDesc"),
                    summary = personalizationSummary,
                    summaryAccent = false,
                    onClick = { onOpenPage(SettingsPage.Personalization) },
                )
                CategoryDivider(minimal, dividerColor)
                SettingsCategoryRow(
                    icon = Icons.Rounded.MusicNote,
                    title = strings.t("android.settings.yourMusic"),
                    subtitle = strings.t("android.settings.yourMusicDesc"),
                    onClick = { onOpenPage(SettingsPage.Music) },
                )
                CategoryDivider(minimal, dividerColor)
                SettingsCategoryRow(
                    icon = Icons.Outlined.SmartDisplay,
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
                    icon = Icons.Rounded.Storage,
                    title = strings.t("android.settings.storageCategoryTitle"),
                    subtitle = strings.t("android.settings.storageDesc"),
                    onClick = { onOpenPage(SettingsPage.Storage) },
                )
            }
        }
        item(key = "bug-report") {
            var unavailable by remember { mutableStateOf(false) }
            SettingsSectionCard(colors) {
                SettingsCategoryRow(
                    icon = Icons.Default.Email,
                    title = strings.t("settings.bugReport.title"),
                    subtitle = strings.t("settings.bugReport.description"),
                    onClick = {
                        val url = bugReportUrl(BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE, strings)
                        try {
                            context.startActivity(Intent(Intent.ACTION_SENDTO, Uri.parse(url)))
                        } catch (_: ActivityNotFoundException) {
                            unavailable = true
                        } catch (_: SecurityException) {
                            unavailable = true
                        }
                    },
                )
                if (unavailable) {
                    Text(strings.t("settings.bugReport.openFailed"), color = colors.textMuted)
                    SelectionContainer { Text(BugReportAddress, color = colors.text) }
                }
            }
        }
        item(key = "diagnostics") {
            val exportScope = rememberCoroutineScope()
            var exportingLogs by remember { mutableStateOf(false) }
            val saveLogsLauncher = rememberLauncherForActivityResult(
                contract = ActivityResultContracts.CreateDocument("text/plain"),
            ) { uri ->
                if (uri == null) return@rememberLauncherForActivityResult
                exportScope.launch {
                    exportingLogs = true
                    try {
                        val report = DiagnosticsLog.buildReport(vm.app)
                        withContext(Dispatchers.IO) {
                            context.contentResolver.openOutputStream(uri)?.use { stream ->
                                stream.write(report.toByteArray(Charsets.UTF_8))
                            } ?: error("Cannot open output stream")
                        }
                        vm.notice.value = strings.t("android.settings.diagnosticsSaved")
                    } catch (error: Exception) {
                        if (error is CancellationException) throw error
                        DiagnosticsLog.error("SettingsDiagnostics", "Failed saving diagnostic logs", error)
                        vm.notice.value = strings.t("android.settings.diagnosticsFailed")
                    } finally {
                        exportingLogs = false
                    }
                }
            }
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    strings.t("android.settings.diagnosticsTitle"),
                    style = typography.titleLarge,
                    modifier = Modifier.padding(top = 4.dp, bottom = 4.dp).semantics { heading() },
                )
                SettingsSectionCard(colors) {
                    Text(
                        strings.t("android.settings.diagnosticsDesc"),
                        color = colors.textMuted,
                        style = typography.bodyMedium,
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        SettingsSecondaryButton(
                            onClick = { saveLogsLauncher.launch(DiagnosticsLog.exportFileName()) },
                            enabled = !exportingLogs,
                        ) {
                            Text(
                                strings.t(
                                    if (exportingLogs) "android.settings.diagnosticsExporting"
                                    else "android.settings.diagnosticsDownload"
                                )
                            )
                        }
                        SettingsSecondaryButton(
                            onClick = {
                                exportScope.launch {
                                    exportingLogs = true
                                    try {
                                        val file = DiagnosticsLog.writeShareableReport(vm.app)
                                        val shareUri = FileProvider.getUriForFile(
                                            context,
                                            "${context.packageName}.updates",
                                            file,
                                        )
                                        val send = Intent(Intent.ACTION_SEND).apply {
                                            type = "text/plain"
                                            putExtra(Intent.EXTRA_STREAM, shareUri)
                                            putExtra(Intent.EXTRA_SUBJECT, file.name)
                                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                        }
                                        context.startActivity(
                                            Intent.createChooser(send, strings.t("android.settings.diagnosticsShare"))
                                        )
                                    } catch (error: Exception) {
                                        if (error is CancellationException) throw error
                                        DiagnosticsLog.error("SettingsDiagnostics", "Failed sharing diagnostic logs", error)
                                        vm.notice.value = strings.t("android.settings.diagnosticsFailed")
                                    } finally {
                                        exportingLogs = false
                                    }
                                }
                            },
                            enabled = !exportingLogs,
                        ) {
                            Text(strings.t("android.settings.diagnosticsShare"))
                        }
                    }
                }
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
        icon = Icons.Rounded.Tune,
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
        icon = Icons.Outlined.Wallpaper,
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
    val syncState by vm.app.sync.state.collectAsStateWithLifecycle()
    val status by vm.app.sync.status.collectAsStateWithLifecycle()
    val summary = when {
        syncState.legacyNotice -> strings.t("lanSync.legacyNotice")
        syncState.linked && syncState.connectionStatus == SyncConnectionStatus.PinMismatch -> strings.t("lanSync.pinMismatch")
        syncState.linked && syncState.liveConnected -> strings.t("lanSync.connectedLive")
        syncState.linked && syncState.connectionStatus == SyncConnectionStatus.Offline -> strings.t("lanSync.offline")
        else -> status
    }
    SettingsCategoryRow(
        icon = Icons.Rounded.Sync,
        title = strings.t("android.settings.syncWithPc"),
        subtitle = strings.t("lanSync.sectionDesc"),
        summary = summary,
        summaryAccent = syncState.linked && syncState.connectionStatus != SyncConnectionStatus.PinMismatch,
        onClick = onOpen,
    )
}

@Composable
internal fun SettingsCategoryRow(
    icon: ImageVector,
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
    val accent = glassAccentInk(OpenfyTheme.style, OpenfyTheme.isDark, OpenfyTheme.tokens, colors.accent)
    val summaryColor = if (summaryAccent) accent else colors.textMuted

    if (material) {
        val scheme = MaterialTheme.colorScheme
        ListItem(
            leadingContent = { Icon(icon, null, Modifier.size(22.dp), tint = scheme.primary) },
            headlineContent = {
                Text(title, style = typography.bodyMedium, fontWeight = FontWeight.Medium)
            },
            supportingContent = {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(subtitle, style = typography.bodySmall)
                    if (summary != null) {
                        Text(summary, color = summaryColor, style = typography.labelMedium)
                    }
                }
            },
            trailingContent = {
                Icon(
                    Icons.AutoMirrored.Filled.KeyboardArrowRight,
                    contentDescription = null,
                    tint = scheme.onSurfaceVariant,
                    modifier = Modifier.size(20.dp),
                )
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
        Icon(icon, null, Modifier.size(22.dp), tint = accent)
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
            )
            if (summary != null) {
                Text(
                    summary,
                    color = summaryColor,
                    style = typography.labelMedium,
                )
            }
        }
        Icon(
            Icons.AutoMirrored.Filled.KeyboardArrowRight,
            contentDescription = null,
            tint = colors.textMuted,
            modifier = Modifier.size(20.dp),
        )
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
        item(key = "pers:preview") {
            ThemeDockPreview(themeDisplayName(theme, strings))
        }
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
                            FlowRow(
                                Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                localeChoices.forEach { (code, label) ->
                                    FilterChip(
                                        selected = language == code,
                                        onClick = { vm.run { vm.app.themePreferences.edit { prefs -> prefs[LanguagePref] = code } } },
                                        label = { Text(label) },
                                        modifier = Modifier.heightIn(min = 48.dp),
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        item(key = "pers:credit") {
            Text(
                text = strings.t("settings.personalization.credit"),
                color = colors.textMuted,
                style = typography.bodySmall,
                textAlign = TextAlign.Center,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 4.dp, bottom = 8.dp),
            )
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

    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val repository = (context.applicationContext as OpenfyApplication).repository
    var status by remember { mutableStateOf("") }
    fun transfer(uri: android.net.Uri, exporting: Boolean) {
        scope.launch {
            status = uiText("android.ui.libraryProcessing")
            status = try {
                withContext(Dispatchers.IO) {
                    if (exporting) {
                        val text = repository.exportLibrary()
                        checkNotNull(context.contentResolver.openOutputStream(uri, "wt")).bufferedWriter().use { it.write(text) }
                    } else {
                        val text = checkNotNull(context.contentResolver.openInputStream(uri)).bufferedReader().use { it.readText() }
                        repository.importLibrary(text)
                    }
                }
                if (exporting) uiText("android.ui.libraryExported") else uiText("android.ui.libraryImported")
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                uiText("android.ui.libraryError")
            }
        }
    }
    val export = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { it?.let { transfer(it, true) } }
    val restore = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { it?.let { transfer(it, false) } }

    SettingsLazyPage(title = strings.t("android.settings.yourMusic"), onBack = onBack) {
        item(key = "music:card") {
            SettingsSectionCard(colors) {
                Text(strings.t("android.settings.yourMusicDesc"), color = colors.textMuted, style = typography.bodyMedium)
                SettingsSecondaryButton(onClick = importFiles) { Text(strings.t("android.settings.importFiles")) }
                SettingsSecondaryButton(onClick = importFolder) { Text(strings.t("android.settings.importFolder")) }
                Text(uiText("android.ui.libraryHint"), color = colors.textMuted)
                SettingsSecondaryButton(onClick = { export.launch("openfy-biblioteca.json") }) { Text(uiText("android.ui.exportLibrary")) }
                SettingsSecondaryButton(onClick = { restore.launch(arrayOf("application/json", "text/plain")) }) { Text(uiText("android.ui.importLibrary")) }
                if (status.isNotBlank()) Text(status, color = colors.textMuted)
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
    var studio by rememberSaveable { mutableStateOf(false) }
    if (studio && currentBigPictureStyle == BigPictureStyle.Scenes) {
        androidx.activity.compose.BackHandler { studio = false }
        val library by vm.library.collectAsStateWithLifecycle()
        val player by vm.player.collectAsStateWithLifecycle()
        Column(Modifier.fillMaxSize()) {
            SettingsTopBar(strings.t("player.chooseScene")) { studio = false }
            SceneStudio(vm, library.songs.firstOrNull { it.id == player.id }, Modifier.weight(1f).fillMaxWidth(),
                effects = effects, motion = motionUi, settings = true)
        }
        return
    }
    val currentQueuePosition = QueuePosition.from(devicePrefs[QueuePositionPref])
    val currentMixLayout by vm.mixLayout.collectAsStateWithLifecycle()

    SettingsLazyPage(title = strings.t("settings.playbackAndAppearance.title"), onBack = onBack) {
        item(key = "playback:card") {
            SettingsSectionCard(colors) {
                QueuePositionSetting(
                    selected = currentQueuePosition,
                    onSelect = { chosen -> vm.run { vm.app.preferences.edit { it[QueuePositionPref] = chosen.value } } },
                )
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
                if (currentBigPictureStyle == BigPictureStyle.Scenes) {
                    SettingsCategoryRow(Icons.Rounded.Tune, strings.t("player.chooseScene"),
                        strings.t("settings.playbackAndAppearance.bigPictureStyleDesc")) { studio = true }
                }
                MixLayoutSetting(
                    selected = currentMixLayout,
                    onSelect = vm::setMixLayout,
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
    onBack: () -> Unit,
) {
    val strings = LocalStrings.current
    SettingsLazyPage(title = strings.t("android.wallpaper.title"), onBack = onBack) {
        item(key = "wallpaper:content") {
            LiveWallpaperSettings(vm, showTitle = false)
        }
    }
}

private fun filterPairingCodeInput(raw: String): String =
    normalizePairingCode(raw)
        .filter { it.isLetterOrDigit() }
        .take(PAIRING_CODE_LENGTH)

private object PairingCodeVisualTransformation : VisualTransformation {
    override fun filter(text: AnnotatedString): TransformedText {
        val raw = text.text.take(PAIRING_CODE_LENGTH)
        val formatted = if (raw.length > 4) "${raw.substring(0, 4)}-${raw.substring(4)}" else raw
        val offsetMapping = object : OffsetMapping {
            override fun originalToTransformed(offset: Int): Int {
                val clamped = offset.coerceIn(0, raw.length)
                return if (raw.length > 4 && clamped > 4) clamped + 1 else clamped
            }

            override fun transformedToOriginal(offset: Int): Int {
                val clamped = offset.coerceIn(0, formatted.length)
                return if (raw.length > 4 && clamped > 4) (clamped - 1).coerceIn(0, raw.length) else clamped.coerceIn(0, raw.length)
            }
        }
        return TransformedText(AnnotatedString(formatted), offsetMapping)
    }
}

private fun syncErrorMessageKey(error: SyncException): String = when (error.kind) {
    SyncErrorKind.QrInvalid -> "lanSync.qrInvalid"
    SyncErrorKind.CodeInvalid -> "lanSync.codeInvalid"
    SyncErrorKind.PinMismatch -> "lanSync.pinMismatch"
    SyncErrorKind.Unreachable -> "lanSync.unreachable"
    SyncErrorKind.Unauthorized, SyncErrorKind.Conflict -> "lanSync.unreachable"
}

@Composable
private fun SyncPrimaryButton(
    onClick: () -> Unit,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    content: @Composable RowScope.() -> Unit,
) {
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    if (minimal) {
        MinimalPrimaryButton(onClick = onClick, modifier = modifier, enabled = enabled, content = content)
    } else if (clay) {
        ClayPrimaryButton(onClick = onClick, modifier = modifier, enabled = enabled, content = content)
    } else {
        Button(onClick = onClick, modifier = modifier.heightIn(min = 48.dp), enabled = enabled, content = content)
    }
}

@Composable
private fun SyncMessageBanner(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    text: String,
    isError: Boolean = false,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null,
) {
    val material = OpenfyTheme.material
    val minimal = OpenfyTheme.isMinimal
    val colors = OpenfyTheme.colors
    val typography = MaterialTheme.typography
    val containerColor = when {
        material && isError -> MaterialTheme.colorScheme.errorContainer
        material -> MaterialTheme.colorScheme.secondaryContainer
        minimal -> colors.surface
        else -> colors.raised
    }
    val contentColor = when {
        material && isError -> MaterialTheme.colorScheme.onErrorContainer
        material -> MaterialTheme.colorScheme.onSecondaryContainer
        else -> colors.text
    }
    val borderColor = when {
        material && isError -> MaterialTheme.colorScheme.error
        material -> MaterialTheme.colorScheme.outlineVariant
        else -> colors.line
    }
    Surface(
        modifier = Modifier
            .fillMaxWidth()
            .semantics { liveRegion = LiveRegionMode.Polite },
        color = containerColor,
        shape = if (minimal) MinimalControlShape else RoundedCornerShape(14.dp),
        border = BorderStroke(1.dp, borderColor),
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = if (material && isError) MaterialTheme.colorScheme.error else colors.accent,
                modifier = Modifier.size(20.dp),
            )
            Text(
                text = text,
                style = typography.bodyMedium,
                color = contentColor,
                modifier = Modifier.weight(1f),
            )
            if (actionLabel != null && onAction != null) {
                TextButton(
                    onClick = onAction,
                    modifier = Modifier.heightIn(min = 48.dp),
                ) {
                    Text(actionLabel)
                }
            }
        }
    }
}

@Composable
private fun DiscoveredPcRow(
    pc: DiscoveredPc,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val material = OpenfyTheme.material
    val minimal = OpenfyTheme.isMinimal
    val colors = OpenfyTheme.colors
    val typography = MaterialTheme.typography
    val shape = if (minimal) MinimalControlShape else RoundedCornerShape(12.dp)

    if (material) {
        val scheme = MaterialTheme.colorScheme
        ListItem(
            headlineContent = { Text(pc.name, style = typography.bodyMedium, fontWeight = FontWeight.Medium) },
            supportingContent = { Text("${pc.host}:${pc.port}", style = typography.bodySmall) },
            leadingContent = { Icon(Icons.Default.Computer, contentDescription = null) },
            trailingContent = {
                Icon(
                    imageVector = if (selected) Icons.Default.Check else Icons.AutoMirrored.Filled.KeyboardArrowRight,
                    contentDescription = null,
                )
            },
            colors = ListItemDefaults.colors(
                containerColor = if (selected) scheme.secondaryContainer else scheme.surfaceContainerLow,
                headlineColor = if (selected) scheme.onSecondaryContainer else scheme.onSurface,
                supportingColor = if (selected) scheme.onSecondaryContainer else scheme.onSurfaceVariant,
                leadingIconColor = if (selected) scheme.onSecondaryContainer else scheme.onSurfaceVariant,
                trailingIconColor = if (selected) scheme.onSecondaryContainer else scheme.onSurfaceVariant,
            ),
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 56.dp)
                .clip(shape)
                .clickable(role = Role.Button, onClick = onClick)
                .semantics { this.selected = selected },
        )
        return
    }

    Surface(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 56.dp)
            .clip(shape)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { this.selected = selected },
        color = if (selected) colors.raised else colors.surface,
        shape = shape,
        border = BorderStroke(1.dp, if (selected) colors.accent else colors.line),
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(
                imageVector = Icons.Default.Computer,
                contentDescription = null,
                tint = if (selected) colors.accent else colors.textMuted,
            )
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(pc.name, style = typography.bodyMedium, fontWeight = FontWeight.Medium, color = colors.text)
                Text("${pc.host}:${pc.port}", style = typography.bodySmall, color = colors.textMuted)
            }
            Icon(
                imageVector = if (selected) Icons.Default.Check else Icons.AutoMirrored.Filled.KeyboardArrowRight,
                contentDescription = null,
                tint = if (selected) colors.accent else colors.textMuted,
            )
        }
    }
}

@Composable
private fun TelemetryChoiceOption(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    title: String,
    description: String,
    onClick: () -> Unit,
) {
    val material = OpenfyTheme.material
    val minimal = OpenfyTheme.isMinimal
    val colors = OpenfyTheme.colors
    val typography = MaterialTheme.typography
    val shape = if (minimal) MinimalControlShape else RoundedCornerShape(14.dp)

    Surface(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 56.dp)
            .clip(shape)
            .clickable(role = Role.Button, onClick = onClick),
        color = if (material) MaterialTheme.colorScheme.surfaceContainerHigh else colors.raised,
        shape = shape,
        border = BorderStroke(1.dp, if (material) MaterialTheme.colorScheme.outlineVariant else colors.line),
    ) {
        Row(
            modifier = Modifier.padding(14.dp),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = if (material) MaterialTheme.colorScheme.primary else colors.accent,
                modifier = Modifier.padding(top = 2.dp),
            )
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = title,
                    style = typography.titleSmall,
                    color = if (material) MaterialTheme.colorScheme.onSurface else colors.text,
                )
                Text(
                    text = description,
                    style = typography.bodySmall,
                    color = if (material) MaterialTheme.colorScheme.onSurfaceVariant else colors.textMuted,
                )
            }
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
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val minimal = OpenfyTheme.isMinimal
    val lilac = OpenfyTheme.isGlass
    val reduced = LocalReducedMotion.current
    val sync = vm.app.sync
    val syncState by sync.state.collectAsStateWithLifecycle()
    val status by sync.status.collectAsStateWithLifecycle()
    val discovered by sync.discovery.discovered.collectAsStateWithLifecycle()
    val discovering by sync.discovery.discovering.collectAsStateWithLifecycle()

    var selectedServiceId by rememberSaveable { mutableStateOf<String?>(null) }
    var pcCode by rememberSaveable { mutableStateOf("") }
    var manualExpanded by rememberSaveable { mutableStateOf(false) }
    var manualAddress by rememberSaveable { mutableStateOf("") }
    var manualCode by rememberSaveable { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var showScanner by rememberSaveable { mutableStateOf(false) }
    var localErrorKey by rememberSaveable { mutableStateOf<String?>(null) }

    if (!syncState.linked) {
        DisposableEffect(Unit) {
            sync.discovery.acquireUiDiscovery()
            onDispose { sync.discovery.releaseUiDiscovery() }
        }
    }

    if (syncState.legacyNotice) {
        DisposableEffect(Unit) {
            onDispose {
                if (syncState.legacyNotice) sync.dismissLegacyNotice()
            }
        }
    }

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
    val dividerColor = if (material) MaterialTheme.colorScheme.outlineVariant else colors.line.copy(alpha = 0.55f)
    val errorKey = localErrorKey ?: syncState.lastErrorKey

    Box(Modifier.fillMaxSize()) {
        SettingsLazyPage(title = strings.t("android.settings.syncWithPc"), onBack = onBack) {
            if (syncState.legacyNotice) {
                item(key = "sync:legacy") {
                    SyncMessageBanner(
                        icon = Icons.Default.Warning,
                        text = strings.t("lanSync.legacyNotice"),
                        actionLabel = strings.t("common.close"),
                        onAction = { sync.dismissLegacyNotice() },
                    )
                }
            }

            if (errorKey != null && (!syncState.linked || syncState.connectionStatus == SyncConnectionStatus.PinMismatch)) {
                item(key = "sync:error") {
                    SyncMessageBanner(
                        icon = Icons.Default.ErrorOutline,
                        text = strings.t(errorKey),
                        isError = true,
                    )
                }
            }

            if (syncState.linked) {
                item(key = "sync:linked") {
                    val pcLabel = syncState.pcName.ifBlank { syncState.host }
                    SettingsSectionCard(colors) {
                        Text(
                            text = strings.t("lanSync.linkedTo", "name" to pcLabel),
                            style = typography.titleMedium,
                            modifier = Modifier.semantics { heading() },
                        )
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            when {
                                syncState.connectionStatus == SyncConnectionStatus.PinMismatch -> {
                                    Icon(Icons.Default.Warning, contentDescription = null, tint = if (material) MaterialTheme.colorScheme.error else colors.accent, modifier = Modifier.size(18.dp))
                                    Text(strings.t("lanSync.pinMismatch"), color = if (material) MaterialTheme.colorScheme.error else colors.text, style = typography.bodyMedium)
                                }
                                syncState.syncing || busy -> {
                                    CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                                    Text(status, color = colors.accent, style = typography.bodyMedium)
                                }
                                syncState.liveConnected -> {
                                    Icon(Icons.Default.Wifi, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                                    Text(strings.t("lanSync.connectedLive"), color = colors.accent, style = typography.bodyMedium)
                                }
                                syncState.connectionStatus == SyncConnectionStatus.Offline -> {
                                    Icon(Icons.Default.CloudOff, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
                                    Text(strings.t("lanSync.offline"), color = colors.textMuted, style = typography.bodyMedium)
                                }
                                syncState.connectionStatus == SyncConnectionStatus.AuthRequired -> {
                                    Icon(Icons.Default.Warning, contentDescription = null, tint = if (material) MaterialTheme.colorScheme.error else colors.accent, modifier = Modifier.size(18.dp))
                                    Text(status, color = colors.text, style = typography.bodyMedium)
                                }
                                else -> {
                                    Icon(Icons.Default.CheckCircleOutline, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                                    Text(status, color = colors.textMuted, style = typography.bodyMedium)
                                }
                            }
                        }
                        if (syncState.host.isNotBlank()) {
                            Text("${syncState.host}:${syncState.port}", color = colors.textMuted, style = typography.bodySmall)
                        }
                        SyncPrimaryButton(
                            onClick = {
                                vm.run {
                                    busy = true
                                    localErrorKey = null
                                    try {
                                        sync.exchange()
                                    } catch (error: SyncException) {
                                        localErrorKey = syncErrorMessageKey(error)
                                    } finally {
                                        busy = false
                                    }
                                }
                            },
                            enabled = !busy && !syncState.syncing,
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Text(strings.t("lanSync.syncNow"))
                        }
                        TextButton(
                            onClick = {
                                localErrorKey = null
                                sync.unlink()
                            },
                            modifier = Modifier.heightIn(min = 48.dp),
                        ) {
                            Text(strings.t("lanSync.unlink"))
                        }
                    }
                }

                item(key = "sync:prefs") {
                    SettingsSectionCard(colors) {
                        SettingSwitch(
                            title = strings.t("lanSync.syncLibrary"),
                            checked = syncState.syncLibrary,
                            onCheckedChange = { checked -> vm.run { sync.setSyncLibrary(checked) } },
                            subtitle = strings.t("lanSync.syncLibraryDesc"),
                        )
                        CategoryDivider(minimal, dividerColor)
                        val telemetryModeLabel = strings.t(
                            if (syncState.syncTelemetry) "lanSync.syncTelemetryJoint" else "lanSync.syncTelemetrySeparate"
                        )
                        SettingSwitch(
                            title = strings.t("lanSync.syncTelemetry"),
                            checked = syncState.syncTelemetry,
                            onCheckedChange = { checked -> vm.run { sync.setSyncTelemetry(checked) } },
                            subtitle = "$telemetryModeLabel · ${strings.t("lanSync.syncTelemetryDesc")}",
                        )
                    }
                }
            } else {
                item(key = "sync:qr") {
                    SettingsSectionCard(colors) {
                        Text(strings.t("lanSync.sectionDesc"), color = colors.textMuted, style = typography.bodyMedium)
                        SyncPrimaryButton(
                            onClick = {
                                localErrorKey = null
                                showScanner = true
                            },
                            enabled = !busy,
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Icon(Icons.Default.QrCodeScanner, contentDescription = null, modifier = Modifier.size(20.dp))
                            Spacer(Modifier.width(8.dp))
                            Text(strings.t("lanSync.scanQr"))
                        }
                    }
                }

                item(key = "sync:discovered") {
                    val selectedPc = discovered.firstOrNull { it.serviceId == selectedServiceId }
                    SettingsSectionCard(colors) {
                        if (discovered.isEmpty()) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                if (discovering) {
                                    CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                                }
                                Text(
                                    text = strings.t(if (discovering) "lanSync.discovering" else "lanSync.noneFound"),
                                    color = colors.textMuted,
                                    style = typography.bodyMedium,
                                )
                            }
                        } else {
                            discovered.forEach { pc ->
                                val isSelected = selectedPc?.serviceId == pc.serviceId
                                DiscoveredPcRow(
                                    pc = pc,
                                    selected = isSelected,
                                    onClick = {
                                        localErrorKey = null
                                        selectedServiceId = if (isSelected) null else pc.serviceId
                                    },
                                )
                            }
                            AnimatedVisibility(
                                visible = selectedPc != null,
                                enter = if (reduced) fadeIn(snap()) else fadeIn(tween(180)),
                                exit = if (reduced) fadeOut(snap()) else fadeOut(tween(140)),
                            ) {
                                if (selectedPc != null) {
                                    val submitDiscovered: () -> Unit = {
                                        if (!busy && isValidPairingCode(pcCode)) {
                                            vm.run {
                                                busy = true
                                                localErrorKey = null
                                                try {
                                                    sync.pairWithCode(
                                                        host = selectedPc.host,
                                                        port = selectedPc.port,
                                                        rawCode = pcCode,
                                                        expectedServiceId = selectedPc.serviceId,
                                                        expectedName = selectedPc.name,
                                                    )
                                                    pcCode = ""
                                                    selectedServiceId = null
                                                } catch (error: SyncException) {
                                                    localErrorKey = syncErrorMessageKey(error)
                                                } finally {
                                                    busy = false
                                                }
                                            }
                                        }
                                    }
                                    Column(
                                        modifier = Modifier.fillMaxWidth().padding(top = 4.dp),
                                        verticalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        OutlinedTextField(
                                            value = pcCode,
                                            onValueChange = { pcCode = filterPairingCodeInput(it) },
                                            modifier = Modifier.fillMaxWidth(),
                                            label = { Text(strings.t("lanSync.enterCode")) },
                                            placeholder = { Text(strings.t("lanSync.codePlaceholder")) },
                                            singleLine = true,
                                            visualTransformation = PairingCodeVisualTransformation,
                                            keyboardOptions = KeyboardOptions(
                                                capitalization = KeyboardCapitalization.Characters,
                                                autoCorrectEnabled = false,
                                                imeAction = ImeAction.Done,
                                            ),
                                            keyboardActions = KeyboardActions(onDone = { submitDiscovered() }),
                                            shape = fieldShape,
                                            colors = fieldColors,
                                        )
                                        SyncPrimaryButton(
                                            onClick = submitDiscovered,
                                            enabled = !busy && isValidPairingCode(pcCode),
                                            modifier = Modifier.fillMaxWidth(),
                                        ) {
                                            Text(strings.t(if (busy) "lanSync.linking" else "lanSync.link"))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                item(key = "sync:manual") {
                    SettingsSectionCard(colors) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 48.dp)
                                .clip(if (minimal) MinimalControlShape else RoundedCornerShape(10.dp))
                                .clickable(role = Role.Button) { manualExpanded = !manualExpanded }
                                .semantics {
                                    stateDescription = strings.t(if (manualExpanded) "common.close" else "lanSync.manualTitle")
                                },
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text(
                                text = strings.t("lanSync.manualTitle"),
                                style = typography.titleSmall,
                                modifier = Modifier.weight(1f),
                            )
                            Icon(
                                imageVector = if (manualExpanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore,
                                contentDescription = null,
                                tint = colors.textMuted,
                            )
                        }
                        AnimatedVisibility(
                            visible = manualExpanded,
                            enter = if (reduced) fadeIn(snap()) else fadeIn(tween(180)),
                            exit = if (reduced) fadeOut(snap()) else fadeOut(tween(140)),
                        ) {
                            val submitManual: () -> Unit = {
                                if (!busy && parseManualAddress(manualAddress) != null && isValidPairingCode(manualCode)) {
                                    vm.run {
                                        busy = true
                                        localErrorKey = null
                                        try {
                                            sync.pairManual(manualAddress, manualCode)
                                            manualCode = ""
                                        } catch (error: SyncException) {
                                            localErrorKey = syncErrorMessageKey(error)
                                        } finally {
                                            busy = false
                                        }
                                    }
                                }
                            }
                            Column(
                                modifier = Modifier.fillMaxWidth(),
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Text(strings.t("lanSync.manualHint"), color = colors.textMuted, style = typography.bodySmall)
                                OutlinedTextField(
                                    value = manualAddress,
                                    onValueChange = { manualAddress = it },
                                    modifier = Modifier.fillMaxWidth(),
                                    label = { Text(strings.t("lanSync.manualAddressLabel")) },
                                    placeholder = { Text("192.168.1.20:37421") },
                                    singleLine = true,
                                    keyboardOptions = KeyboardOptions(
                                        keyboardType = KeyboardType.Uri,
                                        imeAction = ImeAction.Next,
                                    ),
                                    shape = fieldShape,
                                    colors = fieldColors,
                                )
                                OutlinedTextField(
                                    value = manualCode,
                                    onValueChange = { manualCode = filterPairingCodeInput(it) },
                                    modifier = Modifier.fillMaxWidth(),
                                    label = { Text(strings.t("lanSync.enterCode")) },
                                    placeholder = { Text(strings.t("lanSync.codePlaceholder")) },
                                    singleLine = true,
                                    visualTransformation = PairingCodeVisualTransformation,
                                    keyboardOptions = KeyboardOptions(
                                        capitalization = KeyboardCapitalization.Characters,
                                        autoCorrectEnabled = false,
                                        imeAction = ImeAction.Done,
                                    ),
                                    keyboardActions = KeyboardActions(onDone = { submitManual() }),
                                    shape = fieldShape,
                                    colors = fieldColors,
                                )
                                SyncPrimaryButton(
                                    onClick = submitManual,
                                    enabled = !busy && parseManualAddress(manualAddress) != null && isValidPairingCode(manualCode),
                                    modifier = Modifier.fillMaxWidth(),
                                ) {
                                    Text(strings.t(if (busy) "lanSync.linking" else "lanSync.link"))
                                }
                            }
                        }
                    }
                }
            }

            if (notice != null) {
                item(key = "sync:notice") {
                    Text(notice, color = colors.textMuted, style = typography.bodyMedium)
                }
            }
        }

        if (showScanner) {
            QrScannerOverlay(
                onScanned = { payload ->
                    showScanner = false
                    vm.run {
                        busy = true
                        localErrorKey = null
                        try {
                            sync.pairWithQr(payload)
                        } catch (error: SyncException) {
                            localErrorKey = syncErrorMessageKey(error)
                        } finally {
                            busy = false
                        }
                    }
                },
                onDismiss = { showScanner = false },
            )
        }
    }

    if (syncState.linked && syncState.telemetryConfirmedAt == 0L) {
        val pcLabel = syncState.pcName.ifBlank { syncState.host }
        AlertDialog(
            onDismissRequest = {},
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
            title = { Text(strings.t("lanSync.choiceTitle")) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(
                        text = strings.t("lanSync.choiceBody", "device" to pcLabel),
                        style = typography.bodyMedium,
                    )
                    TelemetryChoiceOption(
                        icon = Icons.Default.History,
                        title = strings.t("lanSync.choiceJoint"),
                        description = strings.t("lanSync.choiceJointDesc"),
                        onClick = { vm.run { sync.chooseTelemetryPreference(joint = true) } },
                    )
                    TelemetryChoiceOption(
                        icon = Icons.Default.Smartphone,
                        title = strings.t("lanSync.choiceSeparate"),
                        description = strings.t("lanSync.choiceSeparateDesc"),
                        onClick = { vm.run { sync.chooseTelemetryPreference(joint = false) } },
                    )
                }
            },
            confirmButton = {},
        )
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
                Text(strings.t("android.recognition.credits"), style = typography.bodySmall, color = colors.textMuted)
                Text(strings.t("android.recognition.notice"), style = typography.bodySmall, color = colors.textMuted)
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
    ChoiceSetting(
        title = strings.t("settings.playbackAndAppearance.bigPictureStyle"),
        description = strings.t("settings.playbackAndAppearance.bigPictureStyleDesc"),
        choices = listOf(
            BigPictureStyle.Classic to strings.t("settings.playbackAndAppearance.bigPictureStyleClassic"),
            BigPictureStyle.Scenes to strings.t("settings.playbackAndAppearance.bigPictureStyleScenes")
        ),
        selected = selected,
        settingTag = "big-picture-style-setting",
        choiceTag = { "big-picture-style-${it.value}" },
        onSelect = onSelect,
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable private fun MixLayoutSetting(selected: MixScene.Arrangement, onSelect: (MixScene.Arrangement) -> Unit) {
    val strings = LocalStrings.current
    ChoiceSetting(
        title = strings.t("settings.playbackAndAppearance.mixLayout"),
        description = strings.t("settings.playbackAndAppearance.mixLayoutDesc"),
        choices = listOf(
            MixScene.Arrangement.Pair to strings.t("settings.playbackAndAppearance.mixLayoutPair"),
            MixScene.Arrangement.Diagonal to strings.t("settings.playbackAndAppearance.mixLayoutDiagonal"),
            MixScene.Arrangement.Stacked to strings.t("settings.playbackAndAppearance.mixLayoutStacked")
        ),
        selected = selected,
        settingTag = "mix-layout-setting",
        choiceTag = { "mix-layout-${it.key}" },
        onSelect = onSelect,
    )
}

@Composable private fun QueuePositionSetting(selected: QueuePosition, onSelect: (QueuePosition) -> Unit) {
    val strings = LocalStrings.current
    ChoiceSetting(
        title = strings.t("settings.playbackAndAppearance.queuePosition"),
        description = strings.t("settings.playbackAndAppearance.queuePositionDesc"),
        choices = listOf(
            QueuePosition.End to strings.t("settings.playbackAndAppearance.queuePositionEnd"),
            QueuePosition.Next to strings.t("settings.playbackAndAppearance.queuePositionNext")
        ),
        selected = selected,
        settingTag = "queue-position-setting",
        choiceTag = { "queue-position-${it.value}" },
        onSelect = onSelect,
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable private fun <T> ChoiceSetting(
    title: String,
    description: String,
    choices: List<Pair<T, String>>,
    selected: T,
    settingTag: String,
    choiceTag: (T) -> String,
    onSelect: (T) -> Unit,
) {
    val typography = MaterialTheme.typography
    val colors = OpenfyTheme.colors
    val material = OpenfyTheme.material
    val clay = OpenfyTheme.style == OpenfyThemeStyle.Clay

    Column(
        Modifier
            .fillMaxWidth()
            .semantics { testTag = settingTag },
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        if (material) {
            val scheme = MaterialTheme.colorScheme
            ListItem(
                headlineContent = { Text(title, style = typography.bodyMedium, color = scheme.onSurface) },
                supportingContent = { Text(description, style = typography.bodySmall, color = scheme.onSurfaceVariant) },
                colors = ListItemDefaults.colors(containerColor = scheme.surfaceContainer)
            )
            FlowRow(
                Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp)
                    .selectableGroup(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                choices.forEach { (style, label) ->
                    val isSelected = selected == style
                    FilterChip(
                        selected = isSelected,
                        onClick = { onSelect(style) },
                        label = { Text(label) },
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
                            .heightIn(min = 48.dp)
                            .openfyFocusRing(MaterialTheme.shapes.small)
                            .semantics { testTag = choiceTag(style) }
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
                FlowRow(
                    Modifier
                        .fillMaxWidth()
                        .selectableGroup(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    choices.forEach { (style, label) ->
                        val isSelected = selected == style
                        FilterChip(
                            selected = isSelected,
                            onClick = { onSelect(style) },
                            label = { Text(label) },
                            leadingIcon = if (isSelected) {
                                { Icon(Icons.Default.Check, null, Modifier.size(FilterChipDefaults.IconSize)) }
                            } else null,
                            modifier = Modifier
                                .heightIn(min = 48.dp)
                                .semantics { testTag = choiceTag(style) }
                        )
                    }
                }
            }
        }
    }
}

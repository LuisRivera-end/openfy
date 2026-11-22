package app.openfy.android.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import app.openfy.android.BuildConfig
import app.openfy.android.preferences
import app.openfy.android.themePreferences
import app.openfy.android.updates.UpdateState

internal val Effects=booleanPreferencesKey("effects")
internal val Motion=booleanPreferencesKey("motionArt")

@Composable internal fun SettingsScreen(vm: OpenfyViewModel,update: UpdateState,status: String,linked: Boolean,origin: String,
    effects: Boolean,motion: Boolean,theme: String = ThemeClassic,themeMode: String = ModeSystem,dark: Boolean = true,dynamic: Boolean = false,
    language: String = LocaleSystem,dismiss: ()->Unit,importFiles: ()->Unit,importFolder: ()->Unit,notice: String?) {
    val context=LocalContext.current
    val strings=LocalStrings.current
    var address by rememberSaveable { mutableStateOf(origin) }
    var code by rememberSaveable { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var licenses by remember { mutableStateOf(false) }
    var spotify by remember { mutableStateOf(false) }
    val typography=MaterialTheme.typography
    val colors=OpenfyTheme.colors
    val material=OpenfyTheme.material
    val lilac=isLilacGlass(colors)
    val translucent=isGlassTranslucent(effects)
    Dialog(onDismissRequest=dismiss,properties=DialogProperties(usePlatformDefaultWidth=false,decorFitsSystemWindows=!material)) {
        SystemBarAppearance(dark=dark,bg=colors.bg)
        Surface(Modifier.fillMaxSize(),color=colors.bg) {
            Column(Modifier.fillMaxSize().lilacAtmosphere(colors, active = lilac).safeDrawingPadding().padding(Gutter).verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(16.dp)) {
                Row(verticalAlignment=Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(if (lilac) 8.dp else 0.dp)) {
                    if (material) MaterialIconAction(Icons.AutoMirrored.Filled.ArrowBack,strings.t("common.back"),dismiss)
                    else if (lilac) TopBarGlassAction(Icons.Default.ArrowBack,strings.t("common.back"),colors,translucent,dismiss)
                    else ActionIcon(Icons.Default.ArrowBack,strings.t("common.back"),action=dismiss)
                    Text(strings.t("settings.title"),style=typography.headlineMedium)
                }
                Text("Openfy ${BuildConfig.VERSION_NAME} · ${BuildConfig.VERSION_CODE}",color=colors.textMuted,style=typography.bodyMedium)
                SectionTitle(strings.t("settings.updates.githubTitle"))
                SettingsSectionCard(colors) {
                    Text(update.message,color=colors.textMuted,style=typography.bodyMedium)
                    update.progress?.let { LinearProgressIndicator(progress={ it/100f },modifier=Modifier.fillMaxWidth()); Text("$it %",color=colors.textMuted,style=typography.bodySmall) }
                    SettingsSecondaryButton(onClick={ vm.run { vm.app.updates.check() } },enabled=!update.busy) { Text(strings.t("settings.updates.check")) }
                    if(update.release!=null) {
                        if(update.ready) Button(onClick={ vm.run { vm.app.updates.install(context) } },enabled=!update.busy) { Text(strings.t("settings.updates.installUpdate")) }
                        else Button(onClick={ vm.run { vm.app.updates.download() } },enabled=!update.busy) { Text(strings.t("settings.updates.downloadApk")) }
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
                ThemePicker(
                    theme=theme,
                    mode=themeMode,
                    dark=dark,
                    dynamic=dynamic,
                    onSelectTheme={ chosen -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[ThemePref]=chosen } } },
                    onSelectMode={ chosen -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[ThemeModePref]=chosen } } },
                    onDynamicChange={ checked -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[ThemeDynamicPref]=checked } } }
                )
                SettingsSectionCard(colors) {
                    Text(strings.t("locale.title"), style=typography.titleSmall)
                    Text(strings.t("locale.description"), color=colors.textMuted, style=typography.bodySmall)
                    val localeChoices = listOf(
                        LocaleSystem to strings.t("locale.system"),
                        LocaleEsMx to strings.t("locale.esMX"),
                        LocaleEnUs to strings.t("locale.enUS")
                    )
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
                SectionTitle(strings.t("settings.playbackAndAppearance.title"))
                SettingsSectionCard(colors) {
                    val setEffects: (Boolean) -> Unit = { checked -> vm.run { vm.app.preferences.edit { it[Effects]=checked } } }
                    val setMotion: (Boolean) -> Unit = { checked -> vm.run { vm.app.preferences.edit { it[Motion]=checked } } }
                    SettingSwitch(strings.t("settings.playbackAndAppearance.ambientMotion"), effects, setEffects)
                    SettingSwitch(strings.t("settings.playbackAndAppearance.motionArt"), motion, setMotion)
                }
                LiveWallpaperSettings(vm,effects)
                SectionTitle(strings.t("android.settings.syncWithPc"))
                SettingsSectionCard(colors) {
                    Text("Comparte favoritos y playlists de YouTube. Abre Ajustes → Android en el PC para obtener un código.",color=colors.textMuted,style=typography.bodyMedium)
                    Text(status,color=colors.accent,style=typography.bodyMedium)
                    if(linked) {
                        Text(origin,color=colors.textMuted,style=typography.bodyMedium)
                        Button(onClick={ vm.run { busy=true; try { vm.app.sync.exchange() } finally { busy=false } } },enabled=!busy) { Text(strings.t("common.refresh")) }
                        TextButton(onClick={ vm.app.sync.unlink() }) { Text(strings.t("android.settings.syncUnlink")) }
                    } else {
                        OutlinedTextField(address,{ address=it },Modifier.fillMaxWidth(),label={ Text(strings.t("android.settings.syncAddress")) },singleLine=true)
                        OutlinedTextField(code,{ code=it },Modifier.fillMaxWidth(),label={ Text(strings.t("android.settings.syncCode")) },singleLine=true)
                        Button(onClick={ vm.run { busy=true; try { vm.app.sync.pair(address,code); code="" } finally { busy=false } } },enabled=!busy && address.isNotBlank() && code.isNotBlank()) { Text(if(busy) strings.t("common.loading") else strings.t("android.settings.syncConnect")) }
                    }
                }
                notice?.let { Text(it,color=colors.textMuted,style=typography.bodyMedium) }
                SectionTitle("Almacenamiento")
                SettingsSectionCard(colors) {
                    Text("Las descargas se conservan hasta que las elimines. Android puede pausar los trabajos en segundo plano; se reanudan al permitirlo el sistema.",color=colors.textMuted,style=typography.bodyMedium)
                    Text("YouTube.js · QuickJS-KT · AndroidX Media3",style=typography.bodySmall,color=colors.textMuted)
                    TextButton(onClick={ licenses=true }) { Text("Licencias de código abierto") }
                }
            }
        }
    }
    if(spotify) {
        // A manual search from the review list switches to Buscar, so Settings closes with it.
        val query=remember { vm.search.value.query }
        SpotifyImportScreen(vm) { spotify=false; if(vm.search.value.query!=query) dismiss() }
    }
    if(licenses) AlertDialog(
        onDismissRequest={ licenses=false },
        containerColor=if(lilac) colors.glassSolid else AlertDialogDefaults.containerColor,
        title={ Text("Licencias") },
        text={
            val text=remember { vm.app.assets.open("provider/NOTICE.txt").bufferedReader().use { it.readText() } }
            Text(text,Modifier.heightIn(max=440.dp).verticalScroll(rememberScrollState()),style=typography.bodySmall)
        },
        confirmButton={ TextButton(onClick={ licenses=false }) { Text("Cerrar") } }
    )
}

@Composable private fun SettingsSectionCard(colors: OpenfyColors, content: @Composable ColumnScope.() -> Unit) {
    if (OpenfyTheme.material) {
        Surface(Modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.surfaceContainer, shape = MaterialTheme.shapes.large) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
        }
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

@Composable private fun SettingSwitch(title: String, checked: Boolean, onCheckedChange: (Boolean) -> Unit) {
    if (OpenfyTheme.material) MaterialSwitchRow(title, checked, onCheckedChange)
    else Row(verticalAlignment=Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f), style=MaterialTheme.typography.bodyMedium)
        Switch(checked, onCheckedChange)
    }
}

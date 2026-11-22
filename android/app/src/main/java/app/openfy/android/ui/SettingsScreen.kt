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
    dismiss: ()->Unit,importFiles: ()->Unit,importFolder: ()->Unit,notice: String?) {
    val context=LocalContext.current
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
                    if (material) MaterialIconAction(Icons.AutoMirrored.Filled.ArrowBack,"Volver",dismiss)
                    else if (lilac) TopBarGlassAction(Icons.Default.ArrowBack,"Volver",colors,translucent,dismiss)
                    else ActionIcon(Icons.Default.ArrowBack,"Volver",action=dismiss)
                    Text("Ajustes",style=typography.headlineMedium)
                }
                Text("Openfy ${BuildConfig.VERSION_NAME} · ${BuildConfig.VERSION_CODE}",color=colors.textMuted,style=typography.bodyMedium)
                SectionTitle("Actualizaciones de GitHub")
                SettingsSectionCard(colors) {
                    Text(update.message,color=colors.textMuted,style=typography.bodyMedium)
                    update.progress?.let { LinearProgressIndicator(progress={ it/100f },modifier=Modifier.fillMaxWidth()); Text("$it %",color=colors.textMuted,style=typography.bodySmall) }
                    SettingsSecondaryButton(onClick={ vm.run { vm.app.updates.check() } },enabled=!update.busy) { Text("Buscar actualizaciones") }
                    if(update.release!=null) {
                        if(update.ready) Button(onClick={ vm.run { vm.app.updates.install(context) } },enabled=!update.busy) { Text("Instalar actualización") }
                        else Button(onClick={ vm.run { vm.app.updates.download() } },enabled=!update.busy) { Text("Descargar APK") }
                        Text("Android pedirá confirmar la instalación. Se conservan tu biblioteca y descargas.",color=colors.textMuted,style=typography.bodySmall)
                    }
                }
                SectionTitle("Tu música")
                SettingsSectionCard(colors) {
                    Text("El teléfono mantiene su biblioteca, descargas e historial.",color=colors.textMuted,style=typography.bodyMedium)
                    SettingsSecondaryButton(onClick=importFiles) { Text("Importar archivos") }
                    SettingsSecondaryButton(onClick=importFolder) { Text("Importar carpeta") }
                    SettingsSecondaryButton(onClick={ spotify=true }) { Text("Importar desde Spotify") }
                }
                SectionTitle("Personalización")
                ThemePicker(
                    theme=theme,
                    mode=themeMode,
                    dark=dark,
                    dynamic=dynamic,
                    onSelectTheme={ chosen -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[ThemePref]=chosen } } },
                    onSelectMode={ chosen -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[ThemeModePref]=chosen } } },
                    onDynamicChange={ checked -> vm.run { vm.app.themePreferences.edit { prefs -> prefs[ThemeDynamicPref]=checked } } }
                )
                SectionTitle("Apariencia")
                SettingsSectionCard(colors) {
                    val setEffects: (Boolean) -> Unit = { checked -> vm.run { vm.app.preferences.edit { it[Effects]=checked } } }
                    val setMotion: (Boolean) -> Unit = { checked -> vm.run { vm.app.preferences.edit { it[Motion]=checked } } }
                    SettingSwitch("Movimiento ambiental", effects, setEffects)
                    SettingSwitch("Portadas animadas con Wi-Fi", motion, setMotion)
                }
                LiveWallpaperSettings(vm,effects)
                SectionTitle("Vincular con Windows")
                SettingsSectionCard(colors) {
                    Text("Comparte favoritos y playlists de YouTube. Abre Ajustes → Android en el PC para obtener un código.",color=colors.textMuted,style=typography.bodyMedium)
                    Text(status,color=colors.accent,style=typography.bodyMedium)
                    if(linked) {
                        Text(origin,color=colors.textMuted,style=typography.bodyMedium)
                        Button(onClick={ vm.run { busy=true; try { vm.app.sync.exchange() } finally { busy=false } } },enabled=!busy) { Text("Sincronizar ahora") }
                        TextButton(onClick={ vm.app.sync.unlink() }) { Text("Desvincular este teléfono") }
                    } else {
                        OutlinedTextField(address,{ address=it },Modifier.fillMaxWidth(),label={ Text("https://tu-pc.tu-red.ts.net") },singleLine=true)
                        OutlinedTextField(code,{ code=it },Modifier.fillMaxWidth(),label={ Text("Código de Windows") },singleLine=true)
                        Button(onClick={ vm.run { busy=true; try { vm.app.sync.pair(address,code); code="" } finally { busy=false } } },enabled=!busy && address.isNotBlank() && code.isNotBlank()) { Text(if(busy) "Vinculando…" else "Vincular") }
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

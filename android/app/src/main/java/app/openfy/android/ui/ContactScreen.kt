package app.openfy.android.ui

import android.app.ActivityManager
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.text.format.Formatter
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import app.openfy.android.BuildConfig
import app.openfy.android.OpenfyApplication
import app.openfy.android.data.DiagnosticsLog
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

private const val MaxAnswerChars = 4000

private data class PreparedContact(val subject: String, val body: String, val report: String, val attach: Boolean)

private fun network(context: Context): String {
    val manager = context.getSystemService(ConnectivityManager::class.java)
    val capabilities = manager.getNetworkCapabilities(manager.activeNetwork)
    return when {
        capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) != true -> "offline"
        capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
        capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
        capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
        else -> "online"
    }
}

private fun technicalLines(context: Context, bug: Boolean, theme: String, strings: OpenfyStrings): List<ContactLine> {
    fun line(key: String, value: String) = strings.t("settings.contact.tech.$key") to value
    val basic = listOf(line("app", "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})"), line("platform", "Android"))
    if (!bug) return basic
    val memory = ActivityManager.MemoryInfo().also { context.getSystemService(ActivityManager::class.java).getMemoryInfo(it) }
    val chip = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) "${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL}" else Build.HARDWARE
    val screen = context.resources.displayMetrics
    return basic + listOf(
        line("system", "Android ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT}) · ${Build.DISPLAY}"),
        line("device", "${Build.MANUFACTURER} ${Build.MODEL}"),
        line("processor", "$chip · ${Build.SUPPORTED_ABIS.joinToString()}"),
        line("memory", Formatter.formatShortFileSize(context, memory.totalMem)),
        line("storage", Formatter.formatShortFileSize(context, context.filesDir.usableSpace)),
        line("screen", "${screen.widthPixels} × ${screen.heightPixels} @${screen.density}"),
        line("theme", theme),
        line("language", strings.locale),
        line("network", strings.t("settings.contact.network.${network(context)}")),
    )
}

private suspend fun logSections(app: OpenfyApplication, strings: OpenfyStrings): List<ContactLine> = withContext(Dispatchers.IO) {
    // One unreadable section never stops the report.
    suspend fun section(title: String, read: suspend () -> String): ContactLine {
        val text = try { read() } catch (error: Exception) {
            if (error is CancellationException) throw error
            DiagnosticsLog.summarizeThrowable(error)
        }
        return strings.t("settings.contact.logTitles.$title") to ContactReport.tail(ContactReport.redact(text))
    }
    listOf(
        section("events") { DiagnosticsLog.events() },
        section("crash") { DiagnosticsLog.exitSummary(app) },
        section("app") { DiagnosticsLog.healthSummary(app) },
        section("system") { DiagnosticsLog.readProcessLogcat() },
    )
}

/** Opens the email app with the draft. Without one, a report with a file can still go through the share sheet. */
private fun openEmail(context: Context, contact: PreparedContact, file: Uri?, strings: OpenfyStrings): String {
    val address = "address" to ContactReport.Address
    val mail = Intent(if (file == null) Intent.ACTION_SENDTO else Intent.ACTION_SEND).apply {
        putExtra(Intent.EXTRA_EMAIL, arrayOf(ContactReport.Address))
        putExtra(Intent.EXTRA_SUBJECT, contact.subject)
        putExtra(Intent.EXTRA_TEXT, contact.body)
    }
    if (file == null) {
        return try {
            context.startActivity(mail.setData(Uri.parse("mailto:${ContactReport.Address}")))
            strings.t("settings.contact.prepared")
        } catch (_: ActivityNotFoundException) {
            strings.t("settings.contact.openFailed", address)
        }
    }
    mail.setType("text/plain").putExtra(Intent.EXTRA_STREAM, file).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    mail.clipData = ClipData.newRawUri(null, file)
    // Only a SEND intent carries the attachment, and it matches any app that shares text: aim it at the email apps.
    // An intent selector would be shorter, but Android 17 does not resolve it.
    val packages = context.packageManager
    val apps = packages.queryIntentActivities(Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:")), 0)
        .map { it.activityInfo.packageName }.distinct()
        .map { Intent(mail).setPackage(it) }
        .filter { it.resolveActivity(packages) != null }
    val title = strings.t("settings.contact.reportTitle")
    when (apps.size) {
        0 -> context.startActivity(Intent.createChooser(mail, title))
        1 -> context.startActivity(apps.single())
        else -> context.startActivity(
            Intent.createChooser(apps.first(), title).putExtra(Intent.EXTRA_INITIAL_INTENTS, apps.drop(1).toTypedArray())
        )
    }
    return if (apps.isEmpty()) strings.t("settings.contact.shareHint", address) else strings.t("settings.contact.prepared")
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ContactScreen(app: OpenfyApplication, bug: Boolean, theme: String, themeMode: String, onBack: () -> Unit) {
    val strings = LocalStrings.current
    val context = LocalContext.current
    val colors = OpenfyTheme.colors
    val typography = MaterialTheme.typography
    val scope = rememberCoroutineScope()
    fun t(key: String) = strings.t("settings.contact.$key")

    var area by rememberSaveable { mutableStateOf("other") }
    var main by rememberSaveable { mutableStateOf("") }
    var detail by rememberSaveable { mutableStateOf("") }
    var frequency by rememberSaveable { mutableStateOf("") }
    var includeLogs by rememberSaveable { mutableStateOf(true) }
    var missing by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var status by remember { mutableStateOf<String?>(null) }
    var preview by remember { mutableStateOf<String?>(null) }

    suspend fun prepare(): PreparedContact {
        val subject = ContactReport.subject(bug, area, "Android", BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE.toString())
        val message = ContactReport.message(
            if (bug) listOf(t("what") to main, t("steps") to detail, t("frequency") to (if (frequency.isEmpty()) "" else t("frequencies.$frequency")))
            else listOf(t("idea") to main, t("purpose") to detail)
        )
        val technical = technicalLines(context, bug, "$theme · $themeMode", strings)
        val logs = if (bug && includeLogs) logSections(app, strings) else emptyList()
        // Logcat repeats the persistent events, so the summary quotes only the latter.
        val errors = logs.firstOrNull()?.let { ContactReport.recentErrors(it.second) }.orEmpty()
        return PreparedContact(subject, ContactReport.body(message, technical, errors),
            ContactReport.report(subject, message, technical, logs), attach = logs.isNotEmpty())
    }

    fun run(action: suspend () -> Unit) {
        if (busy) return
        scope.launch {
            busy = true
            try {
                action()
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                DiagnosticsLog.error("Contact", "Could not prepare the report", error)
                status = t("prepareFailed")
            } finally {
                busy = false
            }
        }
    }

    val fieldShape = when {
        OpenfyTheme.isMinimal -> MinimalControlShape
        OpenfyTheme.style == OpenfyThemeStyle.Clay -> clayInputShape(OpenfyTheme.clay)
        else -> OutlinedTextFieldDefaults.shape
    }
    val fieldColors = when {
        OpenfyTheme.isMinimal -> minimalTextFieldColors(colors)
        OpenfyTheme.style == OpenfyThemeStyle.Clay -> clayTextFieldColors(colors)
        else -> OutlinedTextFieldDefaults.colors()
    }

    @Composable
    fun Answer(label: String, placeholder: String, value: String, error: Boolean = false, onChange: (String) -> Unit) {
        OutlinedTextField(
            value = value,
            onValueChange = { onChange(it.take(MaxAnswerChars)) },
            modifier = Modifier.fillMaxWidth(),
            label = { Text(label) },
            placeholder = { Text(placeholder) },
            minLines = 3,
            maxLines = 8,
            isError = error,
            supportingText = if (error) ({ Text(t("required"), Modifier.semantics { liveRegion = LiveRegionMode.Assertive }) }) else null,
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
            shape = fieldShape,
            colors = fieldColors,
        )
    }

    @Composable
    fun Choices(label: String, options: List<Pair<String, String>>, selected: String, onSelect: (String) -> Unit) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(label, style = typography.titleSmall, modifier = Modifier.semantics { heading() })
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                options.forEach { (id, name) -> PillChip(name, id == selected) { onSelect(id) } }
            }
        }
    }

    SettingsLazyPage(title = t(if (bug) "reportTitle" else "ideaTitle"), onBack = onBack) {
        item(key = "contact:form") {
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Text(t(if (bug) "reportIntro" else "ideaIntro"), color = colors.textMuted, style = typography.bodyMedium)
                if (bug) Choices(t("area"), ContactReport.areas.keys.map { it to t("areas.$it") }, area) { area = it }
                Answer(t(if (bug) "what" else "idea"), t(if (bug) "whatPlaceholder" else "ideaPlaceholder"), main, missing) {
                    main = it
                    missing = false
                }
                Answer(t(if (bug) "steps" else "purpose"), t(if (bug) "stepsPlaceholder" else "purposePlaceholder"), detail) { detail = it }
                if (bug) {
                    // Tapping the chosen answer clears it: this question is optional.
                    Choices(t("frequency"), ContactReport.frequencies.map { it to t("frequencies.$it") }, frequency) {
                        frequency = if (frequency == it) "" else it
                    }
                    SettingsSectionCard(colors) { SettingSwitch(t("logs"), includeLogs, { includeLogs = it }, t("logsDescription")) }
                }
                SyncPrimaryButton(
                    onClick = {
                        missing = main.isBlank()
                        if (!missing) run {
                            val contact = prepare()
                            val file = if (!contact.attach) null else {
                                val stamp = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date())
                                val saved = DiagnosticsLog.writeShareableReport(app, "openfy-reporte-$stamp.txt", contact.report)
                                FileProvider.getUriForFile(context, "${context.packageName}.updates", saved)
                            }
                            status = openEmail(context, contact, file, strings)
                        }
                    },
                    enabled = !busy,
                    modifier = Modifier.fillMaxWidth(),
                ) { Text(t(if (busy) "preparing" else "open")) }
                SettingsSecondaryButton(onClick = { run { preview = prepare().report } }, enabled = !busy) { Text(t("preview")) }
                status?.let {
                    Text(it, color = colors.textMuted, style = typography.bodyMedium, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
                }
                SelectionContainer { Text(ContactReport.Address, color = colors.textMuted, style = typography.bodyMedium) }
            }
        }
    }

    preview?.let { text ->
        AlertDialog(
            onDismissRequest = { preview = null },
            title = { Text(t("previewTitle")) },
            text = { ReportPreview(text) },
            confirmButton = { TextButton(onClick = { preview = null }) { Text(strings.t("common.close")) } },
        )
    }
}

/** Split by line: one huge Text with every log would block the interface. */
@Composable
private fun ReportPreview(text: String) {
    val lines = remember(text) { text.lines() }
    LazyColumn(Modifier.fillMaxWidth().heightIn(max = 420.dp)) {
        items(lines.size) { index -> Text(lines[index], fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall) }
    }
}

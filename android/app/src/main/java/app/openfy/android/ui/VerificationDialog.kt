package app.openfy.android.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.browser.customtabs.CustomTabsClient
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openfy.android.playback.RecoveryAction

private enum class VerificationStep { Offer, Browsing, Returned, Closed }

// Resolve only on demand. Pin the browser so Android App Links cannot launch the YouTube app.
internal fun verificationTab(context: Context, url: String): Intent? {
    if (!url.matches(Regex("https://www\\.youtube\\.com/watch\\?v=[A-Za-z0-9_-]{11}"))) return null
    val browser = CustomTabsClient.getPackageName(context, emptyList()) ?: return null
    return CustomTabsIntent.Builder()
        .setShowTitle(true)
        .setInitialActivityHeightPx(context.resources.displayMetrics.heightPixels * 4 / 5)
        .setSendToExternalDefaultHandlerEnabled(false)
        .build().intent.setPackage(browser).setData(url.toUri())
}

@Composable
internal fun BoxScope.RecoveryPanel(vm: OpenfyViewModel, player: PlayerState, expanded: Boolean) {
    val notice by vm.app.recoveryNotice.collectAsStateWithLifecycle()
    val modifier = if (expanded) Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 60.dp)
        else Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(bottom = 148.dp)
    player.verificationUrl?.let { url ->
        key(player.id, url) { VerificationPrompt(vm, url, modifier) }
        return
    }
    val message = notice?.takeIf { it.mediaId == player.id } ?: return
    val online by vm.networkOnline.collectAsStateWithLifecycle()
    val strings = LocalStrings.current
    val (title, body) = when (message.action) {
        RecoveryAction.Skip -> strings.t("recovery.unavailableTitle") to strings.t("recovery.skipBody")
        RecoveryAction.Limit -> strings.t("recovery.pausedTitle") to strings.t("recovery.limitBody")
        RecoveryAction.End -> strings.t("recovery.unavailableTitle") to strings.t("recovery.endBody")
        RecoveryAction.Offline -> if (online) strings.t("recovery.onlineTitle") to strings.t("recovery.onlineBody")
            else strings.t("recovery.offlineTitle") to strings.t("recovery.offlineBody")
        RecoveryAction.Retry -> strings.t("recovery.retryTitle") to strings.t("recovery.retryBody", "number" to message.number.toString())
        RecoveryAction.NetworkStopped -> strings.t("recovery.pausedTitle") to strings.t("recovery.networkBody")
    }
    val pending = message.action == RecoveryAction.Skip || message.action == RecoveryAction.Retry
    val retry = !pending && (message.action != RecoveryAction.Offline || online)
    RecoveryCard(modifier, title, body, if (retry) strings.t("common.retry") else null,
        dismiss = { vm.app.recoveryNotice.compareAndSet(message, null) },
        confirm = { vm.retryAudio(message.mediaId) })
}

@Composable
private fun RecoveryCard(modifier: Modifier, title: String, body: String, action: String?,
                         dismiss: () -> Unit, retry: (() -> Unit)? = null, confirm: () -> Unit) {
    val colors = OpenfyTheme.colors
    Surface(modifier.padding(horizontal = 16.dp).widthIn(max = 460.dp).fillMaxWidth()
        .semantics { liveRegion = LiveRegionMode.Polite },
        color = colors.surface, contentColor = colors.text, shape = RoundedCornerShape(20.dp),
        shadowElevation = 8.dp) {
        Row(Modifier.padding(start = 18.dp, top = 8.dp, bottom = 8.dp, end = 4.dp)) {
            Column(Modifier.weight(1f).padding(top = 6.dp)) {
                Text(title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold)
                Text(body, style = MaterialTheme.typography.bodyMedium, color = colors.textMuted,
                    modifier = Modifier.padding(top = 3.dp, bottom = 6.dp))
                if (action != null) {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Button(onClick = confirm) { Text(action) }
                        if (retry != null) TextButton(onClick = retry) { Text("Reintentar") }
                    }
                }
            }
            IconButton(onClick = dismiss) { Icon(Icons.Default.Close, "Cerrar aviso") }
        }
    }
}

@Composable
private fun VerificationPrompt(vm: OpenfyViewModel, url: String, modifier: Modifier) {
    val context = LocalContext.current
    var step by rememberSaveable { mutableStateOf(VerificationStep.Offer) }
    // A closed tab gives no indication of whether the user signed in or passed a check.
    val tab = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        if (step == VerificationStep.Browsing && vm.player.value.verificationUrl == url) {
            step = VerificationStep.Returned
        }
    }
    fun unavailable() {
        step = VerificationStep.Offer
        vm.notice.value = "Necesitas un navegador compatible con pestañas integradas para verificar esta canción."
    }
    when (step) {
        VerificationStep.Offer -> RecoveryCard(
            modifier, "Verificación de YouTube",
            "Abre la canción en YouTube para verificarte y escucharla allí. Openfy no recibe tu sesión.",
            dismiss = { step = VerificationStep.Closed },
            action = "Ver en YouTube",
            retry = { if (step == VerificationStep.Offer) vm.retryBlockedAudio(url) },
        ) {
            if (step != VerificationStep.Offer || vm.player.value.verificationUrl != url) return@RecoveryCard
            try {
                val intent = verificationTab(context, url) ?: return@RecoveryCard unavailable()
                step = VerificationStep.Browsing
                tab.launch(intent)
            } catch (_: ActivityNotFoundException) {
                unavailable()
            } catch (_: SecurityException) {
                unavailable()
            }
        }
        VerificationStep.Returned -> RecoveryCard(
            modifier, "¿Volver a intentar la reproducción?",
            "La verificación del navegador puede no funcionar en Openfy. Tu cola se conserva.",
            dismiss = { step = VerificationStep.Closed },
            action = "Reintentar en Openfy",
        ) {
            if (step != VerificationStep.Returned) return@RecoveryCard
            // A fast second denial can arrive before Compose observes the intermediate loading state.
            step = VerificationStep.Offer
            vm.retryBlockedAudio(url)
        }
        else -> Unit
    }
}

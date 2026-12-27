package app.openfy.android

import android.app.Activity
import android.app.Instrumentation
import android.content.Intent
import android.graphics.Bitmap
import android.os.SystemClock
import android.util.Log
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.ext.junit.rules.ActivityScenarioRule
import androidx.datastore.preferences.core.edit
import androidx.lifecycle.ViewModelProvider
import androidx.media3.datasource.ByteArrayDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.data.Song
import app.openfy.android.lyrics.hasInternetConnection
import app.openfy.android.playback.PlaybackService
import app.openfy.android.playback.RecoveryAction
import app.openfy.android.provider.ProviderException
import app.openfy.android.ui.*
import kotlinx.coroutines.runBlocking
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ExternalResource
import java.io.File
import java.net.SocketTimeoutException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CopyOnWriteArrayList

/** Opt-in test for disposable emulator profiles. The actual service and player consume scripted sources. */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class RecoveryWalkthroughTest {
    private val inst get() = InstrumentationRegistry.getInstrumentation()
    private val app get() = inst.targetContext.applicationContext as OpenfyApplication
    private val attempts = CopyOnWriteArrayList<String>()
    @Volatile private var scenario = "ready"
    private val pcm by lazy {
        val n = 32000 * 240
        ByteBuffer.allocate(44 + n).order(ByteOrder.LITTLE_ENDIAN)
            .put("RIFF".toByteArray()).putInt(36+n).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(16000).putInt(32000).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(n).array()
    }

    private fun source(): DataSource {
        val data = ByteArrayDataSource(pcm)
        return object : DataSource by data {
            override fun open(dataSpec: DataSpec): Long {
                val id = dataSpec.uri.lastPathSegment ?: error("Missing ID")
                attempts += id
                Log.i("RecoveryQA", "open=$id case=$scenario attempts=${attempts.size}")
                when (scenario) {
                    "human" -> throw ProviderException("UNAVAILABLE", "fixture", 422, "LOGIN_REQUIRED", "HUMAN_CHECK")
                    "limited" -> throw ProviderException("UNAVAILABLE", "fixture", 422, "UNPLAYABLE", "PRIVATE")
                    "skip" -> if (attempts.size == 1) throw ProviderException("UNAVAILABLE", "fixture", 422, "AGE_CHECK_REQUIRED")
                    "network" -> throw SocketTimeoutException("fixture")
                }
                return data.open(dataSpec)
            }
        }
    }

    @get:Rule(order = 0) val fixture = object : ExternalResource() {
        override fun before() {
            assumeTrue(BuildConfig.DEBUG && InstrumentationRegistry.getArguments().getString("recoveryDemo") == "true")
            runBlocking {
                app.themePreferences.edit { it[LanguagePref] = LocaleEsMx }
                app.preferences.edit { it[ReleaseNotesLastSeenPref] = ReleaseNotes.normalizeAppVersion(BuildConfig.VERSION_NAME) }
            }
            app.testAudioSource = DataSource.Factory { source() }
        }
        override fun after() { app.testAudioSource = null }
    } as ExternalResource

    @get:Rule(order = 1) val activity = ActivityScenarioRule(MainActivity::class.java)

    private fun awaitState(condition: () -> Boolean) {
        val deadline = SystemClock.elapsedRealtime() + 12000
        while (!condition()) {
            check(SystemClock.elapsedRealtime() < deadline) { "Timed out in $scenario after $attempts" }
            SystemClock.sleep(35)
        }
    }

    private fun find(label: String, node: AccessibilityNodeInfo? = inst.uiAutomation.rootInActiveWindow): AccessibilityNodeInfo? {
        node ?: return null
        if (!node.refresh()) return null
        if (node.isVisibleToUser && (node.text?.toString() == label || node.contentDescription?.toString() == label)) return node
        for (i in 0 until node.childCount) find(label, node.getChild(i))?.let { return it }
        return null
    }

    private fun click(label: String) {
        var found: AccessibilityNodeInfo? = null
        awaitState { found = find(label); found != null }
        val target = generateSequence(found) { it.parent }.first { it.isClickable }
        check(target.performAction(AccessibilityNodeInfo.ACTION_CLICK))
    }

    private fun shell(command: String) = android.os.ParcelFileDescriptor.AutoCloseInputStream(
        inst.uiAutomation.executeShellCommand(command)
    ).bufferedReader().use { it.readText().trim() }

    @Test fun blockedTracksAndManualRecovery() {
        lateinit var vm: OpenfyViewModel
        activity.scenario.onActivity { vm = ViewModelProvider(it)[OpenfyViewModel::class.java] }
        val cover = File(app.cacheDir, "recovery-cover.jpg")
        inst.context.assets.open("wallpaper-cover.jpg").use { input -> cover.outputStream().use { input.copyTo(it) } }
        val tracks = listOf("Horizonte", "Azul profundo", "Luz de luna", "Amanecer").mapIndexed { i, title ->
            Song(id = "youtube:DemoTrack0$i", title = title, artist = "Sesión de prueba", saved = true,
                duration = 240000L, artwork = cover.path, mixScanned = 2, loudnessScanned = 2)
        }
        runBlocking { tracks.forEach { app.database.library().putSong(it) } }
        awaitState { vm.library.value.songs.any { it.id == tracks.first().id } && app.playbackCommands != null }
        val folder = File(app.filesDir, "recovery").apply { mkdirs() }
        fun stage(name: String, duration: Long = 1800) {
            if (name !in listOf("05-skip", "08-retry", "09-retry")) SystemClock.sleep(550)
            Log.i("RecoveryQA", "stage=$name")
            val bitmap = inst.uiAutomation.takeScreenshot()
            File(folder, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            bitmap.recycle()
            SystemClock.sleep(duration)
        }
        fun start(case: String) {
            attempts.clear()
            scenario = case
            inst.runOnMainSync {
                app.playbackCommands!!.playQueue(tracks.map { PlaybackService.mediaItem(it, allowCounterpart = false) }, 0, false)
            }
        }
        fun see(text: String) {
            awaitState { find(text) != null }
        }
        fun playing(index: Int) {
            awaitState { vm.player.value.playing && vm.player.value.id == tracks[index].id }
            check(vm.player.value.queue == tracks.map { it.id })
        }
        val opened = CopyOnWriteArrayList<Intent>()
        val monitor = object : Instrumentation.ActivityMonitor() {
            override fun onStartActivity(intent: Intent): Instrumentation.ActivityResult? {
                if (intent.action != Intent.ACTION_VIEW) return null
                opened += Intent(intent)
                return Instrumentation.ActivityResult(Activity.RESULT_CANCELED, null)
            }
        }
        inst.addMonitor(monitor)
        try {
            inst.runOnMainSync { vm.selectTab(2) }
            start("ready")
            playing(0)
            SystemClock.sleep(1100)
            click("Abrir reproductor ampliado")
            see("Cerrar reproductor ampliado")
            SystemClock.sleep(650)
            stage("01-playing")
            start("human")
            see("Ver en YouTube")
            stage("02-verification", 2800)
            check(attempts.size == 1 && opened.isEmpty())
            click("Ver en YouTube")
            see("Reintentar en Openfy")
            check(opened.single().dataString == "https://www.youtube.com/watch?v=DemoTrack00")
            stage("03-return", 2200)
            check(attempts.size == 1)
            click("Reintentar en Openfy")
            awaitState { attempts.size == 2 && vm.player.value.verificationUrl != null }
            see("Ver en YouTube")
            check(opened.size == 1 && vm.player.value.index == 0)
            inst.runOnMainSync { vm.retryBlockedAudio("https://www.youtube.com/watch?v=DemoTrack01") }
            SystemClock.sleep(400)
            check(attempts.size == 2)
            scenario = "ready"
            click("Reintentar")
            playing(0)
            check(attempts.size == 3 && opened.size == 1)
            stage("04-resumed", 3300)
            start("skip")
            awaitState { app.recoveryNotice.value?.action == RecoveryAction.Skip }
            SystemClock.sleep(320)
            stage("05-skip", 150)
            playing(1)
            check(attempts.toList() == listOf("DemoTrack00", "DemoTrack01"))
            stage("06-next", 3300)
            start("limited")
            see("Reproducción en pausa")
            stage("07-limit", 2800)
            check(attempts.toList() == listOf("DemoTrack00", "DemoTrack01", "DemoTrack02"))
            check(vm.player.value.index == 2 && !vm.player.value.playing)
            check(app.recoveryNotice.value?.action == RecoveryAction.Limit)
            click("Cerrar aviso")
            start("network")
            awaitState { app.recoveryNotice.value?.let { it.action == RecoveryAction.Retry && it.number == 1 } == true }
            SystemClock.sleep(350)
            stage("08-retry", 100)
            awaitState { app.recoveryNotice.value?.let { it.action == RecoveryAction.Retry && it.number == 2 } == true }
            SystemClock.sleep(350)
            stage("09-retry", 100)
            awaitState { app.recoveryNotice.value?.action == RecoveryAction.NetworkStopped }
            see("Reintentar")
            stage("10-network", 2100)
            check(attempts.size == 3 && app.recoveryNotice.value?.action == RecoveryAction.NetworkStopped)
            scenario = "ready"
            click("Reintentar")
            playing(0)
            stage("11-playing", 3300)
            check(attempts.size == 4)
            if (InstrumentationRegistry.getArguments().getString("offlineDemo") == "true") {
                check(shell("getprop ro.kernel.qemu") == "1" || shell("getprop ro.boot.qemu") == "1")
                val wifi = shell("settings get global wifi_on")
                val mobile = shell("settings get global mobile_data")
                try {
                    if (wifi == "1") shell("svc wifi disable")
                    if (mobile == "1") shell("svc data disable")
                    // Do not mistake the brief Wi-Fi to cellular handover for a stable outage.
                    var lastOnline = SystemClock.elapsedRealtime()
                    awaitState {
                        val now = SystemClock.elapsedRealtime()
                        if (vm.networkOnline.value || hasInternetConnection(app)) lastOnline = now
                        now - lastOnline >= 1800
                    }
                    start("network")
                    awaitState { app.recoveryNotice.value?.action == RecoveryAction.Offline }
                    see("Sin conexión")
                    stage("12-offline", 2200)
                    check(attempts.size == 1)
                } finally {
                    if (wifi == "1") shell("svc wifi enable")
                    if (mobile == "1") shell("svc data enable")
                }
                awaitState { vm.networkOnline.value }
                see("Conexión recuperada")
                stage("13-connected", 1800)
                check(attempts.size == 1)
                scenario = "ready"
                click("Reintentar")
                playing(0)
                stage("14-playing", 2600)
                check(attempts.size == 2)
            }
            inst.runOnMainSync { vm.toggle() }
        } finally {
            inst.removeMonitor(monitor)
        }
    }
}

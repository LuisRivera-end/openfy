package app.openfy.android

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Debug
import android.os.Handler
import android.os.HandlerThread
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import android.util.Log
import android.view.FrameMetrics
import android.view.ViewTreeObserver
import android.view.Window
import androidx.datastore.preferences.core.edit
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModelProvider
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.datasource.ByteArrayDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.CommandButton
import androidx.media3.session.MediaController
import androidx.media3.session.SessionResult
import androidx.media3.session.SessionToken
import androidx.room.withTransaction
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.data.Song
import app.openfy.android.playback.NotificationMode
import app.openfy.android.playback.PlaybackService
import app.openfy.android.playback.deckMediaSources
import app.openfy.android.provider.ProviderException
import app.openfy.android.ui.OpenfyViewModel
import app.openfy.android.ui.ReleaseNotes
import app.openfy.android.ui.ReleaseNotesLastSeenPref
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import kotlinx.serialization.json.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/** Opt-in only. Use a disposable emulator profile with empty debug storage. */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class PlaybackPerformanceTest {
    private val inst get() = InstrumentationRegistry.getInstrumentation()
    private val app get() = inst.targetContext.applicationContext as OpenfyApplication
    private fun log(message: String) { Log.i("OpenfyPerf", message) }
    private fun shell(command: String) = android.os.ParcelFileDescriptor.AutoCloseInputStream(
        inst.uiAutomation.executeShellCommand(command)
    ).bufferedReader().use { it.readText() }

    private fun fixture(count: Int = 519): List<Song> {
        // Silent 16-bit PCM exercises a real decoder and AudioTrack without audible test tones.
        val pcm = File(app.filesDir, "perf.wav")
        val size = 16000 * 2 * 180
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
            .put("RIFF".toByteArray()).putInt(36 + size).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(16000).putInt(32000).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(size)
        pcm.outputStream().use { out ->
            out.write(header.array())
            val second = ByteArray(32000)
            repeat(180) { out.write(second) }
        }
        val cover = File(app.filesDir, "perf.jpg")
        inst.context.assets.open("wallpaper-cover.jpg").use { input -> cover.outputStream().use { input.copyTo(it) } }
        return List(count) { i ->
            Song("local:perf-$i", "Horizonte $i", "Openfy ${i % 20}", "Álbum ${i / 12}",
                duration = 180000, source = "local", path = pcm.path, artwork = cover.path,
                favorite = i % 3 == 0, loudnessScanned = 2, mixScanned = 2)
        }
    }

    private suspend fun until(condition: () -> Boolean) = withTimeout(30000) {
        while (!withContext(Dispatchers.Main) { condition() }) delay(10)
    }

    private fun io() = File("/proc/self/io").readLines().associate {
        it.substringBefore(':') to it.substringAfter(':').trim().toLong()
    }

    private suspend fun sample(player: MediaController, name: String, duration: Long) {
        val pos = withContext(Dispatchers.Main) { player.currentPosition }
        val before = io()
        val cpu = Process.getElapsedCpuTime()
        val now = SystemClock.elapsedRealtime()
        delay(duration)
        val elapsed = SystemClock.elapsedRealtime() - now
        val cpuMs = Process.getElapsedCpuTime() - cpu
        val after = io()
        val delta = before.keys.joinToString(" ") { "$it=${after.getValue(it) - before.getValue(it)}" }
        val advanced = withContext(Dispatchers.Main) { check(player.isPlaying); player.currentPosition - pos }
        log("phase=$name elapsed=$elapsed cpuMs=$cpuMs played=$advanced pssKiB=${Debug.getPss()} $delta")
        check(advanced >= elapsed - 1500)
    }

    /** Run in a fresh process after playbackAndResume, without clearing the debug data. */
    @Test fun restoredLibraryAndPlayback() {
        val args = InstrumentationRegistry.getArguments()
        assumeTrue(args.getString("restorePerf") == "true" && BuildConfig.DEBUG)
        runBlocking {
            val target = Intent(app, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            val start = SystemClock.elapsedRealtime()
            val activity = inst.startActivitySync(target) as MainActivity
            val vm = withContext(Dispatchers.Main) { ViewModelProvider(activity)[OpenfyViewModel::class.java] }
            until { vm.library.value.ready && vm.player.value.queue.size == 519 }
            val position = withContext(Dispatchers.Main) { vm.livePositionMs() }
            log("phase=restored ms=${SystemClock.elapsedRealtime()-start} index=${vm.player.value.index} pos=$position")
            check(vm.player.value.index == 3 && position in 95000L..175000L)
            val library = vm.library.value.songs.sortedBy { it.id }
            check(library.size == 519)
            delay(1500)
            for (index in listOf(0, 270, 518)) {
                val track = library[index]
                val tap = SystemClock.elapsedRealtime()
                withContext(Dispatchers.Main) { vm.play(track, library) }.join()
                until { vm.player.value.id == track.id && vm.player.value.playing && vm.livePositionMs() >= 20 }
                log("phase=libraryPlay index=$index ms=${SystemClock.elapsedRealtime()-tap}")
                delay(1000)
            }
            withContext(Dispatchers.Main) { vm.toggle(); activity.finish() }
        }
    }

    @Test fun audioSessionStartup() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("sessionPerf") == "true" && BuildConfig.DEBUG)
        runBlocking {
            app.audioProvider.timing = ::log
            try {
                repeat(2) {
                    app.audioProvider.close()
                    app.audioProvider.warm()
                    val start = SystemClock.elapsedRealtime()
                    val result = app.audioProvider.call("prepareAudio", buildJsonObject {})
                    check(result["ok"]?.jsonPrimitive?.boolean == true)
                    log("phase=audioSession cycle=$it ms=${SystemClock.elapsedRealtime()-start}")
                }
            } finally { app.audioProvider.timing = null }
        }
    }

    @Test fun notificationControls() {
        val args = InstrumentationRegistry.getArguments()
        assumeTrue(args.getString("mediaControls") == "true" && BuildConfig.DEBUG)
        runBlocking {
            val tracks = fixture(5)
            val dao = app.database.library()
            tracks.forEach { dao.putSong(it) }
            val pending = withContext(Dispatchers.Main) {
                MediaController.Builder(app, SessionToken(app, ComponentName(app, PlaybackService::class.java))).buildAsync()
            }
            val player = pending.get(30, TimeUnit.SECONDS)
            suspend fun press(index: Int) {
                val result = withContext(Dispatchers.Main) {
                    val button = player.mediaButtonPreferences[index]
                    check(button.isEnabled)
                    player.sendCustomCommand(checkNotNull(button.sessionCommand), Bundle.EMPTY)
                }
                check(result.get(10, TimeUnit.SECONDS).resultCode == SessionResult.RESULT_SUCCESS)
            }
            suspend fun expect(mode: NotificationMode, liked: Boolean) {
                val heart = if (liked) CommandButton.ICON_HEART_FILLED else CommandButton.ICON_HEART_UNFILLED
                until {
                    player.mediaButtonPreferences.map { it.icon } == listOf(mode.icon, heart) &&
                        player.repeatMode == mode.repeat && app.shuffleMode.value == mode.shuffle
                }
            }
            try {
                until { app.playbackCommands != null }
                withContext(Dispatchers.Main) {
                    player.repeatMode = Player.REPEAT_MODE_OFF
                    app.playbackCommands!!.playQueue(tracks.map { PlaybackService.mediaItem(it) }, 1)
                }
                until { player.isPlaying && player.currentMediaItem?.mediaId == tracks[1].id }
                withContext(Dispatchers.Main) { player.pause() }
                expect(NotificationMode.Ordered, false)
                press(1)
                expect(NotificationMode.Ordered, true)
                check(dao.song(tracks[1].id)?.favorite == true)
                app.repository.favorite(tracks[1])
                expect(NotificationMode.Ordered, false)
                for (mode in NotificationMode.entries) {
                    press(0)
                    expect(mode.next, false)
                    withContext(Dispatchers.Main) {
                        check(!player.isPlaying && player.currentMediaItem?.mediaId == tracks[1].id)
                    }
                }
                withContext(Dispatchers.Main) { player.seekToPreviousMediaItem() }
                expect(NotificationMode.Ordered, true)
                withContext(Dispatchers.Main) { player.seekToNextMediaItem() }
                expect(NotificationMode.Ordered, false)
                // Optional window for inspecting System UI on an isolated emulator.
                args.getString("inspectMs")?.toLongOrNull()?.let { delay(it) }
            } finally {
                withContext(Dispatchers.Main) { player.release() }
            }
        }
    }

    @Test fun pauseAndReplaceQueue() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("playbackPerf") == "true" && BuildConfig.DEBUG)
        runBlocking {
            val tracks = fixture(2)
            tracks.forEach { app.database.library().putSong(it) }
            val activity = inst.startActivitySync(Intent(app, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) as MainActivity
            val vm = withContext(Dispatchers.Main) { ViewModelProvider(activity)[OpenfyViewModel::class.java] }
            val pending = withContext(Dispatchers.Main) {
                MediaController.Builder(app, SessionToken(app, ComponentName(app, PlaybackService::class.java))).buildAsync()
            }
            val observer = pending.get(30, TimeUnit.SECONDS)
            try {
                until { vm.library.value.ready && app.playbackCommands != null }
                val bridge = checkNotNull(app.playbackCommands)
                val items = tracks.map { PlaybackService.mediaItem(it) }
                withContext(Dispatchers.Main) { bridge.playQueue(listOf(items.first()), 0) }
                suspend fun playing(index: Int) {
                    val id = tracks[index].id
                    until { observer.currentMediaItem?.mediaId == id && observer.playbackState == Player.STATE_READY }
                    until { observer.currentMediaItem?.mediaId == id && observer.isPlaying && observer.currentPosition >= 100 &&
                        vm.player.value.id == id && vm.player.value.playing }
                }
                playing(0)
                repeat(12) { step ->
                    val next = (step + 1) % 2
                    // Both commands must take effect in order even within one main-loop turn.
                    withContext(Dispatchers.Main) {
                        log("phase=pauseRequested item=${observer.currentMediaItem?.mediaId}")
                        if (step % 2 == 0) vm.toggle() else bridge.pausePlayback()
                        bridge.playQueue(listOf(items[next]), 0)
                    }
                    withTimeout(5000) { playing(next) }
                    log("phase=replacementPlaying step=$step")
                }
                withContext(Dispatchers.Main) { vm.toggle() }
                until { !observer.playWhenReady && !observer.isPlaying }
                delay(400)
                withContext(Dispatchers.Main) { check(!observer.playWhenReady && !observer.isPlaying) }
                withContext(Dispatchers.Main) { vm.toggle() }
                playing(0)
                withContext(Dispatchers.Main) { vm.pauseMainPlayerForRecap() }
                until { !observer.playWhenReady && !observer.isPlaying }
            } finally {
                withContext(Dispatchers.Main) { observer.pause(); observer.release(); activity.finish() }
            }
        }
    }

    @Test fun shortListenStaysInFirstRangeAndSeekStillLoads() = runBlocking {
        // 128 kbit/s silent PCM makes the range boundary deterministic without network access.
        val n = 16000 * 120
        val pcm = ByteBuffer.allocate(44 + n).order(ByteOrder.LITTLE_ENDIAN)
            .put("RIFF".toByteArray()).putInt(36+n).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(8000).putInt(16000).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(n).array()
        val bytes = AtomicInteger()
        val data = DataSource.Factory {
            val source = ByteArrayDataSource(pcm)
            object : DataSource by source {
                override fun read(buffer: ByteArray, offset: Int, length: Int): Int =
                    source.read(buffer, offset, length).also { if (it > 0) bytes.addAndGet(it) }
            }
        }
        val player = withContext(Dispatchers.Main) {
            ExoPlayer.Builder(app).setMediaSourceFactory(deckMediaSources(data)).build()
        }
        try {
            withContext(Dispatchers.Main) {
                player.volume = 0f
                player.setMediaItem(MediaItem.fromUri("openfy://youtube/abcdefghijk"))
                player.prepare()
                player.play()
            }
            until { player.playerError?.let { throw it }; player.isPlaying && player.currentPosition > 3000 }
            val buffered = withContext(Dispatchers.Main) { player.bufferedPosition }
            log("phase=shortListen bytes=${bytes.get()} bufferedMs=$buffered")
            check(buffered >= 50000 && bytes.get() < 1024 * 1024)
            withContext(Dispatchers.Main) { player.seekTo(90000) }
            until { player.playerError?.let { throw it }; player.isPlaying && player.currentPosition > 91000 }
            check(bytes.get() > 1024 * 1024)
        } finally {
            withContext(Dispatchers.Main) { player.release() }
        }
    }

    @Test fun onlineLoad() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("onlinePerf") == "true" && BuildConfig.DEBUG)
        runBlocking {
            val target = Intent(app, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            val activity = inst.startActivitySync(target) as MainActivity
            val vm = withContext(Dispatchers.Main) { ViewModelProvider(activity)[OpenfyViewModel::class.java] }
            until { vm.library.value.ready && app.playbackCommands != null }
            val pending = withContext(Dispatchers.Main) {
                MediaController.Builder(app, SessionToken(app, ComponentName(app, PlaybackService::class.java))).buildAsync()
            }
            val player = pending.get(30, TimeUnit.SECONDS)
            app.audioProvider.timing = ::log
            try {
                withContext(Dispatchers.Main) { player.volume = 0f }
                val start = SystemClock.elapsedRealtime()
                if (InstrumentationRegistry.getArguments().getString("explicitSearch") == "true") {
                    app.prepareAudioForSearch()
                }
                val results = try {
                    app.provider.call("search", buildJsonObject {
                        put("query", "Daft Punk Get Lucky"); put("kind", "songs")
                    }).getValue("songs").jsonArray
                } catch (error: ProviderException) {
                    log("phase=searchFailed code=${error.code} status=${error.statusCode}")
                    // The normal search wraps SDK errors. Probe only in this explicit diagnostic mode.
                    app.provider.call("probe", buildJsonObject {})
                    throw error
                }
                log("phase=search ms=${SystemClock.elapsedRealtime()-start} count=${results.size}")
                val indices = InstrumentationRegistry.getArguments().getString("songIndex") ?: "0"
                val ids = InstrumentationRegistry.getArguments().getString("songIds")?.split(',')
                val manualCheck = InstrumentationRegistry.getArguments().getString("manualVerification") == "true"
                val selections = indices.split(',').map(String::toInt)
                require(app.testAudioSource == null && (ids == null || ids.size == selections.size))
                if (manualCheck) {
                    require(ids?.size == 1 && ',' !in indices && app.testAudioSource == null)
                }
                val failures = mutableListOf<Int>()
                for ((step, index) in selections.withIndex()) {
                    val selected = ids?.get(step)?.let { id ->
                        require(id.matches(Regex("[a-zA-Z0-9_-]{11}")))
                        results.firstOrNull { it.jsonObject["videoId"]?.jsonPrimitive?.content == id }?.jsonObject
                            ?: if (manualCheck) error("Requested song missing from live results") else buildJsonObject {
                                put("videoId", id); put("title", "Test $step")
                                put("artists", buildJsonArray { add("Openfy") })
                            }
                    } ?: results[index].jsonObject
                    val song = app.repository.saveRemote(selected)
                    val tap = SystemClock.elapsedRealtime()
                    log("phase=tap index=$index id=${song.id.removePrefix("youtube:")}")
                    withContext(Dispatchers.Main) { vm.play(song) }.join()
                    try {
                        until {
                            if (player.currentMediaItem?.mediaId != song.id) return@until false
                            player.playerError?.let { throw it }
                            player.isPlaying && player.currentPosition >= 20
                        }
                        log("phase=stream index=$index ms=${SystemClock.elapsedRealtime()-tap}")
                        val continuity = InstrumentationRegistry.getArguments().getString("continuity") == "true"
                        val duration = if (continuity) 20000L else 3000L
                        until {
                            player.playerError?.let { throw it }
                            player.isPlaying && player.currentPosition > duration
                        }
                        if (continuity) {
                            val seek = SystemClock.elapsedRealtime()
                            val middle = withContext(Dispatchers.Main) {
                                check(player.duration > 60000L)
                                (player.duration / 2).also { player.seekTo(it) }
                            }
                            until {
                                player.playerError?.let { throw it }
                                player.isPlaying && player.currentPosition > middle + 3000
                            }
                            log("phase=seekConfirmed index=$index ms=${SystemClock.elapsedRealtime()-seek} target=$middle")
                        }
                        log("phase=confirmed index=$index")
                    } catch (error: Exception) {
                        currentCoroutineContext().ensureActive()
                        val code = (error as? androidx.media3.common.PlaybackException)?.errorCodeName ?: error.javaClass.simpleName
                        val login = app.audioLoginRequirement?.mediaId == song.id
                        log("phase=streamFailed index=$index ms=${SystemClock.elapsedRealtime()-tap} error=$code login=$login")
                        if (login && app.audioLoginRequirement?.reason == "HUMAN_CHECK") {
                            val actionReady = withTimeoutOrNull(3000) {
                                vm.player.first { it.id == song.id && it.failed && it.verificationUrl != null }
                            } != null
                            log("phase=verification index=$index actionReady=$actionReady")
                            if (manualCheck && actionReady) {
                                // Only a real playback retry clears the error. A tab closing does not prove sign-in.
                                val retryStart = withTimeout(15 * 60_000L) {
                                    while (withContext(Dispatchers.Main) { player.playerError != null }) delay(15)
                                    SystemClock.elapsedRealtime()
                                }
                                log("phase=retryStarted index=$index waitedMs=${retryStart-tap}")
                                try {
                                    until {
                                        check(player.currentMediaItem?.mediaId == song.id)
                                        player.playerError?.let { throw it }
                                        player.isPlaying && player.currentPosition >= 20
                                    }
                                    log("phase=retryPlaying index=$index ms=${SystemClock.elapsedRealtime()-retryStart}")
                                    until {
                                        check(player.currentMediaItem?.mediaId == song.id)
                                        player.playerError?.let { throw it }
                                        player.isPlaying && player.currentPosition > 5000
                                    }
                                    log("phase=retryConfirmed index=$index")
                                    continue
                                } catch (retryError: Exception) {
                                    log("phase=retryFailed index=$index ms=${SystemClock.elapsedRealtime()-retryStart}")
                                    throw retryError
                                }
                            }
                            // Stop the batch just like the real queue. A challenge is not a track restriction.
                            log("phase=accessStopped attempted=${step + 1} untested=${selections.size - step - 1}")
                            failures += index
                            break
                        }
                        failures += index
                    }
                    // Use the same synchronous pause path as the UI before replacing the queue.
                    withContext(Dispatchers.Main) { checkNotNull(app.playbackCommands).pausePlayback() }
                }
                check(failures.isEmpty()) { "Failed song indices: $failures" }
            } finally {
                app.audioProvider.timing = null
                withContext(Dispatchers.Main) { player.pause(); player.release(); activity.finish() }
            }
        }
    }

    @Test fun playbackAndResume() {
        val args = InstrumentationRegistry.getArguments()
        assumeTrue(args.getString("playbackPerf") == "true" && BuildConfig.DEBUG)
        runBlocking {
            val tracks = fixture()
            val dao = app.database.library()
            // A debug reinstall otherwise puts a modal sheet on top of the navigation benchmark.
            app.preferences.edit { it[ReleaseNotesLastSeenPref] = ReleaseNotes.normalizeAppVersion(BuildConfig.VERSION_NAME) }
            app.database.withTransaction { tracks.forEach { dao.putSong(it) } }
            val target = Intent(app, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            val activity = inst.startActivitySync(target) as MainActivity
            val vm = withContext(Dispatchers.Main) { ViewModelProvider(activity)[OpenfyViewModel::class.java] }
            val pending = withContext(Dispatchers.Main) {
                MediaController.Builder(app, SessionToken(app, ComponentName(app, PlaybackService::class.java))).buildAsync()
            }
            val player = pending.get(30, TimeUnit.SECONDS)
            val thread = HandlerThread("perf-frames").apply { start() }
            val frames = ConcurrentLinkedQueue<Long>()
            val listener = Window.OnFrameMetricsAvailableListener { _, metrics, _ ->
                frames.add(metrics.getMetric(FrameMetrics.TOTAL_DURATION))
            }
            try {
                until { vm.library.value.ready && vm.library.value.songs.size >= tracks.size }
                delay(2500)
                val items = tracks.map { PlaybackService.mediaItem(it) }
                suspend fun measure(label: String, index: Int, pos: Long, action: () -> Unit) {
                    val start = SystemClock.elapsedRealtime()
                    withContext(Dispatchers.Main) { action() }
                    until { player.isPlaying && player.playbackState == Player.STATE_READY &&
                        player.currentMediaItemIndex == index && player.currentPosition >= pos + 20 }
                    log("phase=$label ms=${SystemClock.elapsedRealtime() - start} index=$index")
                    delay(450)
                }
                measure("play", 0, 0) { player.setMediaItems(items, 0, 0); player.prepare(); player.play() }
                repeat(3) { i ->
                    measure("next", i + 1, 0) { player.seekToNextMediaItem() }
                    measure("seek", i + 1, 10000) { player.seekTo(10000) }
                }
                check(withContext(Dispatchers.Main) { player.mediaItemCount == tracks.size })
                withContext(Dispatchers.Main) { activity.window.addOnFrameMetricsAvailableListener(listener, Handler(thread.looper)) }
                for (tab in listOf(2, 1, 3, 0, 2, 1, 3, 0)) {
                    frames.clear()
                    withContext(Dispatchers.Main) { vm.selectTab(tab) }
                    delay(1050)
                    check(vm.tab.value == tab)
                    val ms = frames.map { it / 1e6 }.sorted()
                    check(ms.isNotEmpty())
                    log("phase=nav tab=$tab n=${ms.size} over32=${ms.count { it > 32 }} p95=${ms[(ms.size-1)*95/100]} max=${ms.last()}")
                }
                withContext(Dispatchers.Main) { activity.window.removeOnFrameMetricsAvailableListener(listener) }
                val quick = args.getString("quickPerf") == "true"
                if (quick) {
                    for (index in listOf(0, 270, 518)) {
                        measure("libraryPlay", index, 0) { vm.play(tracks[index], tracks) }
                    }
                } else sample(player, "visible", 10000)
                val power = app.getSystemService(Context.POWER_SERVICE) as PowerManager
                repeat(5) { i ->
                    shell("input keyevent KEYCODE_HOME")
                    until { activity.lifecycle.currentState == Lifecycle.State.CREATED }
                    if (i == 0 && !quick) {
                        delay(5500)
                        sample(player, "home", 15000)
                        shell("input keyevent KEYCODE_SLEEP")
                        until { !power.isInteractive }
                        sample(player, "sleep", 60000)
                        shell("input keyevent KEYCODE_WAKEUP")
                        shell("wm dismiss-keyguard")
                        until { power.isInteractive }
                        delay(700)
                    } else delay(1800)
                    val draw = CompletableDeferred<Long>()
                    val view = activity.window.decorView
                    val onDraw = ViewTreeObserver.OnDrawListener { draw.complete(SystemClock.elapsedRealtimeNanos()) }
                    withContext(Dispatchers.Main) { view.viewTreeObserver.addOnDrawListener(onDraw) }
                    val start = SystemClock.elapsedRealtimeNanos()
                    shell("am start -f 0x34000000 -n ${app.packageName}/app.openfy.android.MainActivity")
                    val elapsed = (withTimeout(15000) { draw.await() } - start) / 1e6
                    until { activity.lifecycle.currentState == Lifecycle.State.RESUMED }
                    withContext(Dispatchers.Main) { view.viewTreeObserver.removeOnDrawListener(onDraw) }
                    log("phase=resume cycle=$i ms=$elapsed")
                    delay(850)
                    check(withContext(Dispatchers.Main) { player.isPlaying && player.playerError == null })
                }
            } finally {
                withContext(Dispatchers.Main) { player.pause(); player.release(); activity.finish() }
                thread.quitSafely()
            }
        }
    }
}

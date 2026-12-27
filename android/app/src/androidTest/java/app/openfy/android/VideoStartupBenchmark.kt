package app.openfy.android

import android.content.ComponentName
import android.content.Intent
import android.os.SystemClock
import android.util.Log
import androidx.lifecycle.ViewModelProvider
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.playback.PlaybackService
import app.openfy.android.provider.YouTubeVideoItem
import app.openfy.android.ui.OpenfyViewModel
import app.openfy.android.ui.videoAlphaObserver
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.util.concurrent.TimeUnit

/** Opt-in live playback on an isolated debug profile. No signed URLs or media are saved. */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class VideoStartupBenchmark {
    @Test fun live() {
        val args = InstrumentationRegistry.getArguments()
        assumeTrue(BuildConfig.DEBUG && args.getString("videoPerf") == "true")
        val inst = InstrumentationRegistry.getInstrumentation()
        val app = inst.targetContext.applicationContext as OpenfyApplication
        val activity = inst.startActivitySync(Intent(app, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) as MainActivity
        val out = File(app.filesDir, "video-startup.jsonl")
        out.writeText("")
        runBlocking {
            val vm = withContext(Dispatchers.Main) { ViewModelProvider(activity)[OpenfyViewModel::class.java] }
            withTimeout(30000) { while (!vm.library.value.ready || app.playbackCommands == null) delay(25) }
            val future = withContext(Dispatchers.Main) {
                MediaController.Builder(app, SessionToken(app, ComponentName(app, PlaybackService::class.java))).buildAsync()
            }
            val audio = future.get(30, TimeUnit.SECONDS)
            val controller = checkNotNull(app.playbackCommands?.videoController)
            try {
                withContext(Dispatchers.Main) { audio.volume = 0f }
                if (args.getString("providerTiming") == "true") {
                    app.audioProvider.timing = { Log.i("VideoPerfProvider", it) }
                }
                var failures = 0
                val ids = args.getString("videoIds")!!.split(',')
                for ((index, id) in ids.withIndex()) {
                    require(id.matches(Regex("[a-zA-Z0-9_-]{11}")))
                    val item = YouTubeVideoItem(id, "Clip ${index + 1}", listOf("Openfy"), videoType = "OMV")
                    val samples = JSONArray()
                    val result = JSONObject().put("id", id)
                    val duration = args.getString("durationMs")?.toLong() ?: 5000L
                    withContext(Dispatchers.Main) {
                        audio.pause()
                        delay(300)
                        var alpha = 0f
                        videoAlphaObserver = { alpha = it }
                        val start = SystemClock.elapsedRealtime()
                        vm.playVideos(listOf(item), 0)
                        var both = 0L
                        while (true) {
                            val t = SystemClock.elapsedRealtime() - start
                            if (t > (if (result.has("audio")) result.getLong("audio") + duration else 60000L)) break
                            if (audio.currentMediaItem?.mediaId == "youtube:$id" && audio.isPlaying && audio.currentPosition > 0 && !result.has("audio"))
                                result.put("audio", t)
                            if (controller.activeVideoId.value == id) {
                                val s = controller.playbackSample()
                                if (s != null) {
                                    if (s[4] == 1L && !result.has("frame")) result.put("frame", t)
                                    if (s[4] == 1L && alpha >= .5f && !result.has("visible")) result.put("visible", t)
                                    if (s[3] == 1L && s[1] > 0 && !result.has("video")) result.put("video", t)
                                    if (s[2] == 1L && s[0] > 0 && !result.has("audio")) result.put("audio", t)
                                    if (both == 0L && result.has("visible") && result.has("audio") && result.has("video")) {
                                        both = t
                                        result.put("both", t).put("height", s[5])
                                    }
                                    if (result.has("audio")) samples.put(JSONArray(listOf(t - result.getLong("audio"), s[0], s[1], s[2], s[3], s[4])))
                                }
                            }
                            if (app.audioLoginRequirement != null || audio.playerError != null) break
                            delay(10)
                        }
                        result.put("login", app.audioLoginRequirement != null)
                        result.put("error", audio.playerError?.errorCodeName ?: "")
                    }
                    if (!result.has("both")) failures++
                    Log.i("VideoStartup", result.toString())
                    out.appendText(result.put("samples", samples).toString() + "\n")
                    check(result.has("audio") && !result.getBoolean("login")) { "Audio unavailable" }
                }
                check(failures == 0) { "$failures videos did not start in the observation window" }
            } finally {
                withContext(Dispatchers.Main) {
                    app.audioProvider.timing = null
                    videoAlphaObserver = null
                    audio.pause()
                    audio.release()
                    activity.finish()
                }
            }
        }
    }
}

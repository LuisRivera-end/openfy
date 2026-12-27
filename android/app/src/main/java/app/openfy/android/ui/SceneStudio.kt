package app.openfy.android.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.util.Base64
import android.view.ViewGroup.LayoutParams
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebMessage
import android.webkit.WebMessagePort
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.mandatorySystemGestures
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import app.openfy.android.data.Song
import app.openfy.android.lyrics.LyricsLine
import app.openfy.android.playback.SceneSpectrum
import java.io.ByteArrayOutputStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.json.JSONArray
import org.json.JSONObject

internal object SceneContract {
    const val HZ = 30
    const val ORIGIN = "https://scenes.openfy.invalid"
    val shared = listOf("ready", "painted", "failed", "preferences")
    val stage = shared + listOf("tap", "activity", "menu", "escape", "toggle", "favorite", "seek")

    fun preferences(value: String): Boolean {
        if (value.length > 65536 || value.toByteArray().size > 65536) return false
        val keys = runCatching { Json.decodeFromString<Map<String, String>>(value).keys }.getOrNull() ?: return false
        return keys.all { it.startsWith("openfy-scenes-") || it.startsWith("openfy-big-picture-scene") ||
            it == "openfy-big-picture-single-scene" }
    }

    fun asset(path: String): String? {
        if (path == "/index.html") return "text/html"
        if (!Regex("/(assets|scenes)/[a-zA-Z0-9_-]+[.][a-z0-9]+").matches(path)) return null
        return when (path.substringAfterLast('.')) {
            "js" -> "text/javascript"
            "css" -> "text/css"
            "woff2" -> "font/woff2"
            "woff" -> "font/woff"
            "webp" -> "image/webp"
            else -> null
        }
    }
}

/** Serve local assets only. No file URLs, JavaScript interfaces, cookies or application tokens. */
internal class SceneClient(
    private val context: Context,
    private val settings: Boolean,
    private val receive: (JSONObject) -> Unit,
    private val fail: () -> Unit,
) : WebViewClient() {
    val url = SceneContract.ORIGIN + "/index.html#" + if (settings) "settings" else "stage"
    private var port: WebMessagePort? = null
    private var disposed = false

    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

    override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse {
        val uri = request.url
        val path = uri.path.orEmpty()
        val mime = SceneContract.asset(path)
        if (uri.scheme == "https" && uri.encodedAuthority == "scenes.openfy.invalid" &&
            request.method == "GET" && mime != null) {
            val stream = runCatching { context.assets.open("scenes-player" + path) }.getOrNull()
            if (stream != null) return WebResourceResponse(mime, if (mime.startsWith("text/")) "utf-8" else null, stream)
        }
        return WebResourceResponse("text/plain", "utf-8", 404, "Not found", emptyMap(), null)
    }

    override fun onPageFinished(view: WebView, url: String) {
        if (disposed || url != this.url || port != null) return
        val channel = view.createWebMessageChannel()
        port = channel[0]
        channel[0].setWebMessageCallback(object : WebMessagePort.WebMessageCallback() {
            override fun onMessage(port: WebMessagePort, message: WebMessage) {
                if (disposed || view.url != url) return
                val body = message.data?.takeIf { it.length <= 131072 } ?: return
                val obj = runCatching { JSONObject(body) }.getOrNull() ?: return
                if (obj.optString("type") in (if (settings) SceneContract.shared else SceneContract.stage)) receive(obj)
            }
        })
        view.postWebMessage(WebMessage("openfy-scenes", arrayOf(channel[1])), Uri.parse(SceneContract.ORIGIN))
    }

    override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
        if (!disposed) fail()
        close()
        return true
    }

    fun post(message: JSONObject) {
        if (!disposed) port?.postMessage(WebMessage(message.toString()))
    }

    fun close() {
        disposed = true
        port?.close()
        port = null
    }
}

private fun event(type: String) = JSONObject().put("type", type)

@SuppressLint("SetJavaScriptEnabled")
@Composable
internal fun SceneStudio(
    vm: OpenfyViewModel,
    song: Song?,
    modifier: Modifier,
    effects: Boolean,
    motion: Boolean,
    settings: Boolean = false,
    lines: List<LyricsLine>? = null,
    idle: Boolean = false,
    editing: Boolean = false,
    onMenu: (Boolean) -> Unit = {},
    onFailure: () -> Unit = {},
) {
    val context = LocalContext.current
    val strings = LocalStrings.current
    val resumed = LocalLifecycleOwner.current.lifecycle.currentStateAsState().value == Lifecycle.State.RESUMED
    val reduced = LocalReducedMotion.current
    val state by vm.player.collectAsState()
    val latest by rememberUpdatedState(song)
    val callback by rememberUpdatedState(onMenu)
    val fallback by rememberUpdatedState(onFailure)
    val preferences = remember { context.getSharedPreferences("scenes-studio", Context.MODE_PRIVATE) }
    var ready by remember { mutableStateOf(false) }
    var painted by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    var revision by remember { mutableIntStateOf(0) }
    val client = remember(revision) {
        SceneClient(context.applicationContext, settings, { data ->
            when (data.optString("type")) {
                "ready" -> ready = true
                "painted" -> painted = true
                "failed" -> failed = true
                "preferences" -> {
                    val value = data.optString("value")
                    if (SceneContract.preferences(value)) preferences.edit().putString("choices", value).apply()
                }
                "menu" -> callback(data.optBoolean("open"))
                "escape" -> callback(false)
                "toggle" -> vm.toggle()
                "favorite", "seek" -> latest?.takeIf { it.id == state.id && it.id == data.optString("id") }?.let {
                    if (data.optString("type") == "favorite") vm.favorite(it)
                    else {
                        val seconds = data.optDouble("seconds")
                        if (seconds.isFinite() && seconds in 0.0..(state.duration / 1000.0)) vm.seek((seconds * 1000).toLong())
                    }
                }
            }
        }, { failed = true })
    }
    BackHandler(enabled = editing) { callback(false) }
    if (failed) {
        if (settings) {
            Box(modifier, contentAlignment = Alignment.Center) {
                Button(onClick = { ready = false; painted = false; failed = false; revision++ }) {
                    Text(strings.t("common.retry"))
                }
            }
        } else LaunchedEffect(Unit) { fallback() }
        return
    }
    LaunchedEffect(client) {
        delay(15000)
        if (!painted) failed = true
    }
    Box(modifier, contentAlignment = Alignment.Center) {
        AndroidView(
            factory = { owner ->
                WebView(owner).apply {
                    // WRAP_CONTENT gives Chromium a zero-height layout viewport inside AndroidView.
                    layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)
                    setBackgroundColor(android.graphics.Color.TRANSPARENT)
                    this.settings.apply {
                        javaScriptEnabled = true
                        allowFileAccess = false
                        allowContentAccess = false
                        javaScriptCanOpenWindowsAutomatically = false
                        setSupportMultipleWindows(false)
                        setSupportZoom(false)
                    }
                    webViewClient = client
                    loadUrl(client.url)
                }
            },
            modifier = Modifier.fillMaxSize().testTag(if (settings) "studio-editor" else "studio-stage"),
            onRelease = { view ->
                client.close()
                view.stopLoading()
                view.destroy()
            },
            update = { view -> if (resumed) view.onResume() else view.onPause() },
        )
        if (!painted) CircularProgressIndicator()
    }
    if (!ready) return
    LaunchedEffect(client) {
        client.post(event("setup").put("preferences", preferences.getString("choices", "{}")))
    }
    val density = LocalDensity.current
    val direction = LocalLayoutDirection.current
    val safe = WindowInsets.displayCutout.union(WindowInsets.mandatorySystemGestures)
    val insets = listOf(safe.getTop(density), safe.getRight(density, direction),
        safe.getBottom(density), safe.getLeft(density, direction)).map { it / density.density }
    LaunchedEffect(client, strings.locale, effects, motion, reduced, idle, resumed, insets) {
        client.post(event("options").put("locale", strings.locale).put("idle", idle).put("insets", JSONArray(insets))
            .put("effects", effects && !reduced).put("motion", motion && !reduced)
            .put("transparency", "default").put("expanded", !resumed).put("force24", false)
            .put("theme", JSONObject().put("surface", "#121318").put("overlay", "#ffffff").put("text", "#f7f7fa")))
    }
    var cover by remember(song?.id, song?.artwork) { mutableStateOf<String?>(null) }
    LaunchedEffect(client, song?.id, song?.artwork) {
        val source = song?.artwork ?: return@LaunchedEffect
        val url = ArtworkUrls.sized(source, 128) ?: source
        val bitmap = readArtwork(context, sequenceOf(url, source, ArtworkUrls.fallback(url)).filterNotNull().distinct(), 128, false)
            ?: return@LaunchedEffect
        val data = withContext(Dispatchers.Default) {
            val out = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.JPEG, 88, out)
            "data:image/jpeg;base64," + Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
        }
        cover = data
        client.post(event("cover").put("id", song.id).put("artwork", data))
    }
    LaunchedEffect(client, song, lines) {
        val track = JSONObject().put("id", song?.id.orEmpty()).put("title", song?.title.orEmpty())
            .put("artist", song?.artist.orEmpty()).put("favorite", song?.favorite == true)
            .put("artwork", cover ?: JSONObject.NULL).put("palette", JSONArray())
            .put("lines", if (lines == null) JSONObject.NULL else JSONArray(Json.encodeToString(lines)))
        client.post(event("track").put("track", track))
    }
    if (settings) return
    LaunchedEffect(client, editing) { client.post(event(if (editing) "open" else "dismiss")) }
    val currentTrack = song != null && song.id == state.id
    val playing = currentTrack && resumed && state.playing && !state.buffering && !state.failed
    val position by vm.position.collectAsState()
    DisposableEffect(playing, effects, reduced) {
        SceneSpectrum.enabled = playing && effects && !reduced
        onDispose { SceneSpectrum.enabled = false }
    }
    LaunchedEffect(client, currentTrack, playing, state.duration, state.id, if (playing) 0L else position) {
        do {
            val ms = if (currentTrack) vm.livePositionMs().coerceAtLeast(0) else 0L
            val bands = if (playing && SceneSpectrum.enabled) SceneSpectrum.active?.sample(ms) else null
            client.post(event("clock").put("position", ms / 1000.0).put("duration", if (currentTrack) state.duration.coerceAtLeast(0) / 1000.0 else 0.0)
                .put("playing", playing).put("bass", bands?.bass ?: 0).put("mid", bands?.mid ?: 0).put("high", bands?.high ?: 0))
            if (playing) delay(1000L / SceneContract.HZ)
        } while (playing && isActive)
    }
}

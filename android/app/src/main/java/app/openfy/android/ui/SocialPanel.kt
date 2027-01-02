package app.openfy.android.ui

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.View
import android.webkit.*
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.compose.currentStateAsState
import app.openfy.android.BuildConfig
import app.openfy.android.data.Song
import app.openfy.android.data.exportLibrary
import app.openfy.android.data.importLibrary
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

internal class SocialState(context: Context) {
    private val flags = context.getSharedPreferences("openfy-social-state", Context.MODE_PRIVATE)
    var started by mutableStateOf(flags.getBoolean("signed", false))
    var showing by mutableStateOf(false)
    var source by mutableStateOf("")
    var summary by mutableStateOf<List<String>>(emptyList())
    fun open(playlist: String = "") { started = true; source = playlist; showing = true }
    fun account(signed: Boolean, items: List<String>) {
        flags.edit().putBoolean("signed", signed).apply()
        summary = if (signed) items.take(4) else emptyList()
    }
}

@Composable
internal fun FriendsSummary(social: SocialState) {
    val colors = OpenfyTheme.colors
    Column(Modifier.fillMaxWidth().clickable { social.open() }.padding(16.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Text("Amigos", color = colors.text, style = MaterialTheme.typography.titleLarge)
        social.summary.forEach { Text(it, color = colors.textMuted, maxLines = 2, style = MaterialTheme.typography.bodyMedium) }
    }
}

private class SocialPage(private val context: Context, val receive: (JsonObject) -> Unit, val fail: () -> Unit) : WebViewClient() {
    private var port: WebMessagePort? = null
    private var closed = false

    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

    override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
        val url = request.url
        val mime = when (url.path) {
            "/index.html" -> "text/html"
            "/social.js" -> "text/javascript"
            "/style.css" -> "text/css"
            else -> null
        }
        if (url.scheme == "https" && url.encodedAuthority == "social.openfy.invalid" && mime != null && request.method == "GET") {
            val stream = runCatching { context.assets.open("social" + url.path) }.getOrNull()
            if (stream != null) return WebResourceResponse(mime, "utf-8", 200, "OK", mapOf("Cache-Control" to "no-store"), stream)
        }
        if (!request.isForMainFrame && request.method == "GET" && SocialWire.cover(url.toString())) return null
        if (!request.isForMainFrame && request.method in setOf("POST", "OPTIONS") &&
            (url.scheme == "https" || (BuildConfig.DEBUG && url.scheme == "http" && url.host == "127.0.0.1"))) return null
        return WebResourceResponse("text/plain", "utf-8", 403, "Forbidden", emptyMap(), null)
    }

    override fun onPageFinished(view: WebView, url: String) {
        if (closed || url != SocialWire.PAGE || port != null) return
        val channel = view.createWebMessageChannel()
        port = channel[0]
        channel[0].setWebMessageCallback(object : WebMessagePort.WebMessageCallback() {
            override fun onMessage(port: WebMessagePort, message: WebMessage) {
                if (closed || view.url != SocialWire.PAGE) return
                val raw = message.data?.takeIf { it.length <= 8_388_608 } ?: return
                val obj = runCatching { Json.parseToJsonElement(raw).jsonObject }.getOrNull() ?: return
                if ((obj["v"] as? JsonPrimitive)?.intOrNull == 1) receive(obj)
            }
        })
        view.postWebMessage(WebMessage("openfy-social", arrayOf(channel[1])), Uri.parse(SocialWire.ORIGIN))
    }

    override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
        if (!closed) fail()
        close()
        return true
    }

    fun send(action: String, fields: JsonObjectBuilder.() -> Unit = {}) {
        if (closed) return
        val payload = buildJsonObject { put("v", 1); put("action", action); fields() }
        port?.postMessage(WebMessage(payload.toString()))
    }

    fun reply(id: String, data: JsonElement? = null, error: String? = null) {
        send("reply") { put("id", id); if (data != null) put("data", data); if (error != null) put("error", error) }
    }

    fun close() {
        closed = true
        runCatching { port?.close() }
        port = null
    }
}

private fun Color.hex() = "#%06x".format(toArgb() and 0xffffff)
private fun JsonObject.str(name: String) = (this[name] as? JsonPrimitive)?.contentOrNull.orEmpty()

@SuppressLint("SetJavaScriptEnabled")
@Composable
internal fun SocialPanel(vm: OpenfyViewModel, social: SocialState, current: Song?, player: PlayerState, library: LibraryState) {
    if (!social.started) return
    val context = LocalContext.current
    val colors = OpenfyTheme.colors
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val active = lifecycle.currentStateAsState().value == Lifecycle.State.RESUMED
    val scope = rememberCoroutineScope()
    val clip = remember(vm) { ProfileClip(vm, scope) }
    val manual by vm.socialManual.collectAsStateWithLifecycle()
    var lastManual by remember { mutableLongStateOf(manual) }
    var scanning by rememberSaveable { mutableStateOf(false) }
    var requestToken by remember { mutableStateOf("") }
    var asked by remember { mutableStateOf(false) }
    var page by remember { mutableStateOf<SocialPage?>(null) }
    var drawer by remember(social.showing, social.source) { mutableStateOf(social.source.isEmpty()) }
    var profileBackground by remember(social.showing) { mutableStateOf<Color?>(null) }
    var failure by remember { mutableStateOf(false) }
    var initialized by remember { mutableStateOf(false) }
    var generation by remember { mutableIntStateOf(0) }
    var document by remember { mutableStateOf<Pair<String, String>?>(null) }
    var fileCallback by remember { mutableStateOf<ValueCallback<Array<Uri>>?>(null) }
    val canFind by rememberUpdatedState(social.showing && !scanning && active && initialized)
    val ble = remember {
        SocialBluetooth(context.applicationContext) { value ->
            if (canFind) page?.send("near") { put("value", value) }
        }
    }
    val permit = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        if (canFind && requestToken.isNotEmpty()) ble.start(requestToken)
    }
    val choose = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        fileCallback?.onReceiveValue(uri?.takeIf { it.scheme == "content" }?.let { arrayOf(it) })
        fileCallback = null
    }
    val export = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        val task = document ?: return@rememberLauncherForActivityResult
        document = null
        scope.launch {
            val saved = withContext(Dispatchers.IO) {
                runCatching {
                    requireNotNull(uri)
                    requireNotNull(context.contentResolver.openOutputStream(uri, "wt")).use { it.write(task.second.toByteArray()) }
                }.isSuccess
            }
            page?.reply(task.first, error = if (saved) null else "No se guardó la copia. Tu cuenta se conserva.")
        }
    }
    fun receive(input: JsonObject) {
        val action = input.str("action")
        if (!social.showing && action !in setOf("ready", "catalog", "status", "near")) return
        val id = input.str("id")
        if (action in setOf("catalog", "save", "export", "searchSongs", "preview") && SocialWire.bytes(id) == null) return
        val target = page ?: return
        scope.launch {
            try {
                when (action) {
                    "drawer" -> drawer = input["active"]?.jsonPrimitive?.booleanOrNull == true
                    "profileTheme" -> {
                        val hex = input.str("background")
                        profileBackground = if (hex.matches(Regex("#[0-9a-fA-F]{6}"))) Color(android.graphics.Color.parseColor(hex)) else null
                    }
                    "ready" -> initialized = true
                    "close" -> { ble.stop(); social.showing = false }
                    "status" -> {
                        val signed = input.str("signed") == "true"
                        social.account(signed, input["summary"]?.jsonArray.orEmpty().map { it.jsonPrimitive.content.take(520) })
                        if (!signed) ble.stop()
                    }
                    "catalog" -> {
                        val value = withContext(Dispatchers.IO) {
                            SocialWire.catalog(Json.parseToJsonElement(vm.app.repository.exportLibrary()).jsonObject)
                        }
                        target.reply(id, value)
                    }
                    "save", "export" -> {
                        val text = withContext(Dispatchers.Default) {
                            buildJsonObject {
                                put("version", 1)
                                put("library", SocialWire.catalog(input.getValue("library").jsonObject))
                            }.toString()
                        }
                        if (action == "save") {
                            withContext(Dispatchers.IO) { vm.app.repository.importLibrary(text) }
                            target.reply(id)
                        } else {
                            check(document == null)
                            document = id to text
                            export.launch("Openfy-biblioteca.json")
                        }
                    }
                    "searchSongs" -> {
                        val query = input.str("query")
                        val cursor = input.str("cursor")
                        require(query.length in 2..120 && cursor.length <= 8192)
                        val result = vm.app.provider.call("search", buildJsonObject {
                            put("query", query)
                            put("kind", "songs")
                            if (cursor.isNotBlank()) put("cursor", cursor)
                        })
                        target.reply(id, buildJsonObject {
                            put("songs", JsonArray(result["songs"]?.jsonArray.orEmpty().mapNotNull { SocialWire.song(it.jsonObject) }))
                            result["nextCursor"]?.let { put("nextCursor", it) }
                        })
                    }
                    "preview" -> {
                        require(canFind)
                        val key = input.str("token")
                        clip.play(key, input.str("videoId"), input.getValue("start").jsonPrimitive.int, { cue, elapsed ->
                            target.send("previewProgress") {
                                put("id", id); put("token", key); put("start", cue); put("elapsed", elapsed)
                            }
                        }) {
                            target.reply(id, error = if (it) "No se pudo escuchar el fragmento." else null)
                        }
                    }
                    "scrubPreview" -> if (canFind) clip.scrub(input.str("token"), input["start"]?.jsonPrimitive?.int)
                    "stopPreview" -> clip.stop(input.str("token"))
                    "play" -> {
                        clip.stop(restore = false)
                        val json = input.getValue("songs").jsonArray
                        val index = input.getValue("start").jsonPrimitive.int
                        require(index in json.indices && json.size <= 5000)
                        val songs = json.map { OpenfyViewModel.remoteSong(requireNotNull(SocialWire.song(it.jsonObject))) }
                        vm.play(songs[index], songs)
                    }
                    "external" -> {
                        val url = input.str("url")
                        if (SocialWire.oauth(url)) context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                    }
                    "near" -> {
                        val token = input.str("token")
                        requestToken = if (canFind && SocialWire.bytes(token) != null) token else ""
                        if (requestToken.isEmpty()) ble.stop()
                        else if (ble.allowed() || asked) ble.start(requestToken)
                        else { asked = true; permit.launch(SocialBluetooth.permissions) }
                    }
                    "scan" -> if (canFind) { ble.stop(); scanning = true }
                }
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) {
                if (id.isNotEmpty()) target.reply(id, error = "No se pudo leer o guardar la biblioteca en este teléfono.")
            }
        }
    }

    DisposableEffect(lifecycle) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_PAUSE || event == Lifecycle.Event.ON_STOP) ble.stop()
        }
        lifecycle.addObserver(observer)
        onDispose {
            clip.stop()
            lifecycle.removeObserver(observer)
            ble.stop()
            page?.close()
            fileCallback?.onReceiveValue(null)
        }
    }
    LaunchedEffect(initialized, social.showing, active, scanning, colors, social.source) {
        if (!canFind) { ble.stop(); clip.stop() }
        if (!social.showing) { scanning = false; asked = false }
        if (initialized) page?.send("visibility") {
            put("visible", social.showing)
            put("foreground", active && !scanning)
            put("light", colors.bg.luminance() > .5f)
            put("source", social.source)
            put("process", SocialWire.process)
            putJsonObject("palette") {
                put("bg", colors.bg.hex()); put("surface", colors.surface.hex()); put("raised", colors.raised.hex())
                put("text", colors.text.hex()); put("text-muted", colors.textMuted.hex())
                put("accent", colors.accent.hex()); put("on-accent", colors.onAccent.hex())
            }
        }
    }
    LaunchedEffect(initialized, current?.id, player.playing, player.index, manual) {
        if (!initialized) return@LaunchedEffect
        delay(125)
        val song = current?.takeIf { it.source == "youtube" }?.let {
            runCatching { SocialWire.song(Json.parseToJsonElement(it.metadata).jsonObject) }.getOrNull()
        }
        page?.send("playback") {
            put("playing", player.playing)
            put("position", vm.position.value / 1000.0)
            put("event", player.index.toString())
            put("manual", manual != lastManual)
            if (song != null) put("song", song)
        }
        lastManual = manual
    }
    LaunchedEffect(initialized, vm) {
        if (initialized) vm.socialPlaylistEdits.collect { id -> page?.send("changed") { put("edited", id) } }
    }
    LaunchedEffect(library.playlists, library.songs, library.savedAlbums) {
        if (initialized && library.ready) { delay(450); page?.send("changed") }
    }
    BackHandler(enabled = social.showing) { ble.stop(); social.showing = false }
    val updatedReceiver by rememberUpdatedState<(JsonObject) -> Unit> { receive(it) }
    Box(if (social.showing) Modifier.fillMaxSize() else Modifier.size(1.dp), contentAlignment = Alignment.CenterEnd) {
        val bounds = if (drawer) Modifier.widthIn(max = SocialWire.DRAWER_WIDTH.dp) else Modifier
        val modifier = if (social.showing) bounds.fillMaxSize().background(if (failure) colors.bg else profileBackground ?: colors.bg).safeDrawingPadding().imePadding()
                       else Modifier.size(1.dp).clearAndSetSemantics { }
        Box(modifier, contentAlignment = Alignment.Center) {
            if (!failure) {
                key(generation) {
                    LaunchedEffect(Unit) {
                        delay(12_000)
                        if (!initialized) { ble.stop(); failure = true }
                    }
                    AndroidView(modifier = Modifier.fillMaxSize().testTag("social-panel"), factory = { owner ->
                        val bridge = SocialPage(owner.applicationContext, { updatedReceiver(it) }) {
                            ble.stop()
                            initialized = false
                            failure = true
                            social.summary = emptyList()
                        }
                        page = bridge
                        WebView(owner).apply {
                            settings.apply {
                                javaScriptEnabled = true
                                domStorageEnabled = true
                                allowFileAccess = false
                                allowContentAccess = true
                                javaScriptCanOpenWindowsAutomatically = false
                                setSupportMultipleWindows(false)
                                mediaPlaybackRequiresUserGesture = false
                                mixedContentMode = if (BuildConfig.DEBUG) WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE else WebSettings.MIXED_CONTENT_NEVER_ALLOW
                            }
                            webViewClient = bridge
                            webChromeClient = object : WebChromeClient() {
                                override fun onShowFileChooser(webView: WebView, callback: ValueCallback<Array<Uri>>, params: FileChooserParams): Boolean {
                                    if (!social.showing || webView.url != SocialWire.PAGE) return false
                                    fileCallback?.onReceiveValue(null)
                                    fileCallback = callback
                                    choose.launch(if (params.acceptTypes.any { it.contains("video") }) arrayOf("image/*", "video/*") else arrayOf("image/*"))
                                    return true
                                }
                            }
                            loadUrl(SocialWire.PAGE)
                        }
                    }, update = { it.visibility = if (social.showing) View.VISIBLE else View.INVISIBLE },
                        onRelease = { page?.close(); it.destroy() })
                }
            }
            if (social.showing && !initialized) {
                if (failure) Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("No se pudo abrir Amigos.", color = colors.text)
                    Button(onClick = { generation++; failure = false }) { Text("Reintentar") }
                    TextButton(onClick = { social.showing = false }) { Text("Cerrar") }
                } else CircularProgressIndicator(color = colors.accent)
            }
        }
    }
    if (scanning && social.showing) {
        QrScannerOverlay(onScanned = {}, onDismiss = { scanning = false }, onInvitation = { raw ->
            scanning = false
            page?.send("scan") { put("value", raw) }
        })
    }
}

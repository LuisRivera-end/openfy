package app.openfy.android.ui

import android.annotation.SuppressLint
import android.graphics.Color as AndroidColor
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.union
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import app.openfy.android.BuildConfig
import app.openfy.android.OpenfyApplication
import app.openfy.android.data.Song
import app.openfy.android.recap.RECAP_ENTRY_URL
import app.openfy.android.recap.RECAP_JS_INTERFACE_NAME
import app.openfy.android.recap.RecapArtistPhotos
import app.openfy.android.recap.RecapAudioPlayer
import app.openfy.android.recap.RecapBridge
import app.openfy.android.recap.RecapCapabilities
import app.openfy.android.recap.RecapHostToPlayerMessage
import app.openfy.android.recap.RecapInitPayload
import app.openfy.android.recap.RecapPlayerToHostMessage
import app.openfy.android.recap.RecapSafeAreaInsets
import app.openfy.android.recap.RecapShareSheet
import app.openfy.android.recap.RecapSummary
import app.openfy.android.recap.RecapExport
import app.openfy.android.recap.RecapWebAssetHandler
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.concurrent.atomic.AtomicBoolean

private const val MAX_BRIDGE_MESSAGE_CHARS = 25_000_000
private const val RECAP_BG_COLOR = "#09090B"

private class RecapJsBridge(
    private val mainHandler: Handler,
    private val onMessage: (RecapPlayerToHostMessage) -> Unit,
) {
    private val disposed = AtomicBoolean(false)

    @JavascriptInterface
    fun postMessage(json: String) {
        if (disposed.get() || json.length > MAX_BRIDGE_MESSAGE_CHARS) return
        val parsed = RecapBridge.decodePlayerMessage(json) ?: return
        mainHandler.post {
            if (!disposed.get()) {
                onMessage(parsed)
            }
        }
    }

    fun dispose() {
        disposed.set(true)
    }
}

private fun WebView.attachRecapBridge(bridge: RecapJsBridge) {
    addJavascriptInterface(bridge, RECAP_JS_INTERFACE_NAME)
}

private class RecapWebViewHolder {
    var webView: WebView? = null
    private var destroyed = false

    fun send(msg: RecapHostToPlayerMessage) {
        val view = webView ?: return
        if (destroyed) return
        val script = RecapBridge.buildReceiveScript(msg)
        view.post {
            if (!destroyed && view === webView) view.evaluateJavascript(script, null)
        }
    }

    fun onPause() {
        val view = webView ?: return
        if (!destroyed) view.onPause()
    }

    fun onResume() {
        val view = webView ?: return
        if (!destroyed) view.onResume()
    }

    fun destroy() {
        if (destroyed) return
        destroyed = true
        val view = webView ?: return
        webView = null
        runCatching {
            view.stopLoading()
            view.removeJavascriptInterface(RECAP_JS_INTERFACE_NAME)
            (view.parent as? ViewGroup)?.removeView(view)
            view.destroy()
        }
    }
}

/**
 * Full-screen hardware-accelerated WebView host for the unified `recap-player` story engine.
 * All assets, fonts, artwork and cached motion files are intercepted on `https://recap.openfy.local`.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
internal fun RecapStoryOverlay(
    summary: RecapSummary,
    songMap: Map<String, Song>,
    initialMuted: Boolean,
    mainPlaying: Boolean,
    effectsEnabled: Boolean,
    motionPref: Boolean,
    onPauseMain: () -> Unit,
    onResumeMain: () -> Unit,
    onSetMuted: (Boolean) -> Unit,
    onMarkSeen: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val app = context.applicationContext as OpenfyApplication
    val strings = LocalStrings.current
    val scope = rememberCoroutineScope()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val density = LocalDensity.current
    val layoutDirection = LocalLayoutDirection.current
    val mainHandler = remember { Handler(Looper.getMainLooper()) }

    val systemReduced = LocalReducedMotion.current
    val reducedMotion = systemReduced || !effectsEnabled || !motionPref

    val safeInsets = WindowInsets.statusBars
        .union(WindowInsets.navigationBars)
        .union(WindowInsets.displayCutout)
    val safeArea = with(density) {
        RecapSafeAreaInsets(
            top = safeInsets.getTop(this).toDp().value.toDouble(),
            bottom = safeInsets.getBottom(this).toDp().value.toDouble(),
            left = safeInsets.getLeft(this, layoutDirection).toDp().value.toDouble(),
            right = safeInsets.getRight(this, layoutDirection).toDp().value.toDouble(),
        )
    }

    val artistPortraits by produceState<Map<String, String>>(
        initialValue = remember(summary) {
            buildMap {
                summary.top.artists.forEach { group ->
                    RecapArtistPhotos.cachedPortrait(group.name, group.id)?.let { put(group.name, it) }
                }
            }
        },
        summary.periodId,
    ) {
        value = RecapArtistPhotos.resolveTopArtists(context, app.provider, summary.top.artists) { partial ->
            value = partial
        }
    }

    val latestSummary by rememberUpdatedState(summary)
    val latestSongMap by rememberUpdatedState(songMap)
    val latestPortraits by rememberUpdatedState(artistPortraits)
    val latestStrings by rememberUpdatedState(strings)
    val latestReduced by rememberUpdatedState(reducedMotion)
    val latestSafeArea by rememberUpdatedState(safeArea)
    val latestIsMainPlaying by rememberUpdatedState(mainPlaying)
    val latestOnPauseMain by rememberUpdatedState(onPauseMain)
    val latestOnResumeMain by rememberUpdatedState(onResumeMain)
    val latestOnSetMuted by rememberUpdatedState(onSetMuted)
    val latestOnMarkSeen by rememberUpdatedState(onMarkSeen)
    val latestOnDismiss by rememberUpdatedState(onDismiss)

    var muted by remember { mutableStateOf(initialMuted) }
    var playerPaused by remember { mutableStateOf(false) }
    var lifecyclePaused by remember { mutableStateOf(false) }
    var webReady by remember { mutableStateOf(false) }
    var lastSentSummarySignature by remember {
        mutableStateOf<Triple<String, Long, Map<String, String>>?>(null)
    }
    val closing = remember { AtomicBoolean(false) }
    val webHolder = remember { RecapWebViewHolder() }


    val audioPlayer = remember(app) {
        RecapAudioPlayer(
            app = app,
            scope = scope,
            initialMuted = initialMuted,
            isMainPlaying = { latestIsMainPlaying },
            pauseMain = { latestOnPauseMain() },
            resumeMain = { latestOnResumeMain() },
        )
    }

    val assetHandler = remember(app, summary) {
        val allowed = (summary.top.tracks + summary.discoveries.topNew + listOfNotNull(summary.highlight?.track)).map { it.key }.toSet() +
            summary.soundtrack.map { it.key } + (summary.top.artists + summary.top.albums).mapNotNull { it.trackKey }
        RecapWebAssetHandler(app, app.http, audioProvider = { key ->
            if (key in allowed) audioPlayer.exportSource(key, latestSongMap[key]) else null
        })
    }
    val export = remember { RecapExport(context) }

    fun closeOverlay() {
        if (!closing.compareAndSet(false, true)) return
        latestOnMarkSeen(latestSummary.periodId)
        audioPlayer.stopAndRelease()
        latestOnDismiss()
    }

    fun handlePlayerMessage(msg: RecapPlayerToHostMessage) {
        when (msg) {
            RecapPlayerToHostMessage.Ready -> {
                val activeSummary = latestSummary
                val portraits = latestPortraits
                val locale = if (latestStrings.locale == LocaleEnUs) LocaleEnUs else LocaleEsMx
                webReady = true
                lastSentSummarySignature = Triple(activeSummary.periodId, activeSummary.generatedAt, portraits)
                webHolder.send(
                    RecapHostToPlayerMessage.Init(
                        RecapInitPayload(
                            summary = RecapBridge.toCanonicalSummaryJson(activeSummary, portraits),
                            locale = locale,
                            platform = "android",
                            reducedMotion = latestReduced,
                            safeArea = latestSafeArea,
                            initialSlideIndex = 0,
                            initialPaused = lifecyclePaused,
                            audioStarted = true,
                            audioMuted = muted,
                            capabilities = RecapCapabilities(
                                share = true,
                                motionArt = true,
                                audio = true,
                                keyboardHints = false,
                            ),
                        )
                    )
                )
            }

            is RecapPlayerToHostMessage.SlideChanged -> {
                val song = msg.trackKey?.let(latestSongMap::get)
                audioPlayer.play(msg.trackKey, song, msg.contiguousDwellMs.takeIf { it > 0L }, msg.cue, msg.positionMs)
                if (playerPaused || lifecyclePaused) audioPlayer.pause()
            }

            is RecapPlayerToHostMessage.PlaybackPaused -> {
                playerPaused = msg.paused
                if (msg.paused || lifecyclePaused) audioPlayer.pause() else audioPlayer.resume()
            }

            RecapPlayerToHostMessage.ToggleMute -> {
                val nextMuted = !muted
                muted = nextMuted
                audioPlayer.setMuted(nextMuted)
                latestOnSetMuted(nextMuted)
                webHolder.send(
                    RecapHostToPlayerMessage.AudioState(
                        started = true,
                        muted = nextMuted,
                        playing = !playerPaused && !lifecyclePaused,
                    )
                )
            }

            is RecapPlayerToHostMessage.RequestMotionArt -> {
                scope.launch(Dispatchers.Main.immediate) {
                    val url = withContext(Dispatchers.IO) { assetHandler.resolveMotionUrl(msg.trackKey) }
                    if (!closing.get()) {
                        webHolder.send(
                            RecapHostToPlayerMessage.MotionResolved(
                                slideId = msg.slideId,
                                trackKey = msg.trackKey,
                                url = url,
                            )
                        )
                    }
                }
            }

            is RecapPlayerToHostMessage.ShareChunk -> scope.launch(Dispatchers.Main.immediate) {
                val result = runCatching { export.append(msg) }
                if (!closing.get()) webHolder.send(RecapHostToPlayerMessage.ShareResult(
                    requestId = msg.requestId, ok = result.isSuccess,
                    error = if (result.isFailure) latestStrings.t("recap.states.shareError") else null,
                ))
            }

            is RecapPlayerToHostMessage.SharePng -> {
                val chooserTitle = latestStrings.t("recap.actions.share")
                val fallbackError = latestStrings.t("recap.states.shareError")
                scope.launch(Dispatchers.Main.immediate) {
                    val result = RecapShareSheet.sharePng(
                        context = context,
                        filename = msg.filename,
                        title = msg.title,
                        base64 = msg.base64,
                        chooserTitle = chooserTitle,
                    )
                    if (!closing.get()) {
                        webHolder.send(
                            RecapHostToPlayerMessage.ShareResult(
                                requestId = msg.requestId,
                                ok = result.isSuccess,
                                error = if (result.isFailure) fallbackError else null,
                            )
                        )
                    }
                }
            }

            is RecapPlayerToHostMessage.Seen -> latestOnMarkSeen(msg.periodId)
            is RecapPlayerToHostMessage.Close -> closeOverlay()
            is RecapPlayerToHostMessage.Error -> {
                if (BuildConfig.DEBUG) {
                    Log.w("OpenfyRecap", "Player error ${msg.code}: ${msg.message}")
                }
            }
        }
    }

    val latestHandleMessage by rememberUpdatedState(::handlePlayerMessage)
    val jsBridge = remember {
        RecapJsBridge(mainHandler) { msg -> latestHandleMessage(msg) }
    }

    BackHandler { closeOverlay() }

    LaunchedEffect(mainPlaying) {
        audioPlayer.onMainPlayerStateChanged(mainPlaying)
    }

    LaunchedEffect(initialMuted) {
        if (muted != initialMuted) {
            muted = initialMuted
            audioPlayer.setMuted(initialMuted)
            if (webReady) {
                webHolder.send(
                    RecapHostToPlayerMessage.AudioState(
                        started = true,
                        muted = initialMuted,
                        playing = !playerPaused && !lifecyclePaused,
                    )
                )
            }
        }
    }

    LaunchedEffect(webReady, summary, artistPortraits, playerPaused, lifecyclePaused) {
        // A portrait refresh remounts the scene. Defer it while its entrance would be frozen.
        if (!webReady || playerPaused || lifecyclePaused) return@LaunchedEffect
        val signature = Triple(summary.periodId, summary.generatedAt, artistPortraits)
        if (signature == lastSentSummarySignature) return@LaunchedEffect
        lastSentSummarySignature = signature
        webHolder.send(
            RecapHostToPlayerMessage.UpdateSummary(
                RecapBridge.toCanonicalSummaryJson(summary, artistPortraits)
            )
        )
    }

    DisposableEffect(lifecycle, webHolder, jsBridge, audioPlayer) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_PAUSE, Lifecycle.Event.ON_STOP -> {
                    lifecyclePaused = true
                    audioPlayer.pause()
                    if (webReady) {
                        webHolder.send(RecapHostToPlayerMessage.SetPaused(paused = true, reason = "background"))
                    }
                    webHolder.onPause()
                }

                Lifecycle.Event.ON_RESUME -> {
                    lifecyclePaused = false
                    webHolder.onResume()
                    if (webReady) {
                        webHolder.send(RecapHostToPlayerMessage.SetPaused(paused = false, reason = "background"))
                    }
                    if (!playerPaused) audioPlayer.resume()
                }

                else -> Unit
            }
        }
        lifecycle.addObserver(observer)
        onDispose {
            export.close()
            closing.set(true)
            lifecycle.removeObserver(observer)
            jsBridge.dispose()
            webHolder.destroy()
            audioPlayer.stopAndRelease()
        }
    }

    Box(modifier = Modifier.fillMaxSize().background(Color(0xFF09090B))) {
        AndroidView(
            modifier = Modifier.fillMaxSize(),
            factory = { viewContext ->
                WebView(viewContext).apply {
                    webHolder.webView = this
                    // Keep WebView's percentage-based document height tied to the viewport.
                    layoutParams = ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT,
                    )
                    setLayerType(View.LAYER_TYPE_HARDWARE, null)
                    setBackgroundColor(AndroidColor.parseColor(RECAP_BG_COLOR))
                    overScrollMode = View.OVER_SCROLL_NEVER
                    isVerticalScrollBarEnabled = false
                    isHorizontalScrollBarEnabled = false
                    settings.apply {
                        javaScriptEnabled = true
                        domStorageEnabled = false
                        allowFileAccess = false
                        allowContentAccess = false
                        @Suppress("DEPRECATION")
                        allowFileAccessFromFileURLs = false
                        @Suppress("DEPRECATION")
                        allowUniversalAccessFromFileURLs = false
                        mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                        javaScriptCanOpenWindowsAutomatically = false
                        setSupportMultipleWindows(false)
                        mediaPlaybackRequiresUserGesture = false
                        cacheMode = WebSettings.LOAD_NO_CACHE
                        textZoom = 100
                    }
                    webChromeClient = WebChromeClient()
                    webViewClient = object : WebViewClient() {
                        override fun shouldInterceptRequest(
                            view: WebView,
                            request: WebResourceRequest,
                        ): WebResourceResponse = assetHandler.shouldInterceptRequest(request)

                        override fun shouldOverrideUrlLoading(
                            view: WebView,
                            request: WebResourceRequest,
                        ): Boolean = true
                    }
                    attachRecapBridge(jsBridge)
                    loadUrl(RECAP_ENTRY_URL)
                }
            },
            onRelease = {
                jsBridge.dispose()
                webHolder.destroy()
            },
        )
    }
}

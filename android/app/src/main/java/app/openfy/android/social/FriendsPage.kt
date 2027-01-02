package app.openfy.android.social

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.webkit.*
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.openfy.android.ui.SocialWire
import kotlinx.serialization.json.*

/**
 * A short-lived local page for the Friends forms. It owns no session and no network access except catalog covers:
 * every operation goes through [receive] to the single native session. Main thread only.
 */
internal class FriendsPage(
    context: Context, val route: String, val list: String, val visit: Int,
    private val receive: FriendsPage.(JsonObject) -> Unit, private val fail: () -> Unit,
) : WebViewClient() {
    private val assets = context.assets
    private var port: WebMessagePort? = null
    private var closed = false
    var ready by mutableStateOf(false)
        private set
    var chooseFile: ((ValueCallback<Array<Uri>>, video: Boolean) -> Unit)? = null

    @SuppressLint("SetJavaScriptEnabled")
    val view = WebView(context).apply {
        settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = true
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(false)
            mediaPlaybackRequiresUserGesture = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
        }
        setBackgroundColor(android.graphics.Color.TRANSPARENT)
        webViewClient = this@FriendsPage
        webChromeClient = object : WebChromeClient() {
            override fun onShowFileChooser(webView: WebView, callback: ValueCallback<Array<Uri>>, params: FileChooserParams): Boolean {
                val open = chooseFile?.takeIf { !closed && webView.url == SocialWire.PAGE } ?: return false
                open(callback, params.acceptTypes.any { it.contains("video") })
                return true
            }
        }
        loadUrl(SocialWire.PAGE)
    }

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
            val stream = runCatching { assets.open("social" + url.path) }.getOrNull()
            if (stream != null) return WebResourceResponse(mime, "utf-8", 200, "OK", mapOf("Cache-Control" to "no-store"), stream)
        }
        if (!request.isForMainFrame && request.method == "GET" && SocialWire.cover(url.toString())) return null
        return WebResourceResponse("text/plain", "utf-8", 403, "Forbidden", emptyMap(), null)
    }

    override fun onPageFinished(view: WebView, url: String) {
        if (closed || url != SocialWire.PAGE || port != null) return
        val channel = view.createWebMessageChannel()
        port = channel[0]
        channel[0].setWebMessageCallback(object : WebMessagePort.WebMessageCallback() {
            override fun onMessage(port: WebMessagePort, message: WebMessage) {
                if (closed || view.url != SocialWire.PAGE) return
                val raw = message.data?.takeIf { it.length <= MAX_MESSAGE } ?: return
                val obj = runCatching { Json.parseToJsonElement(raw).jsonObject }.getOrNull() ?: return
                if ((obj["v"] as? JsonPrimitive)?.intOrNull != 1) return
                if (obj.str("action") == "ready") ready = true
                receive(obj)
            }
        })
        view.postWebMessage(WebMessage("openfy-social", arrayOf(channel[1])), Uri.parse(SocialWire.ORIGIN))
    }

    override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
        if (!closed) fail()
        return true
    }

    fun send(message: JsonObject) { if (!closed) port?.postMessage(WebMessage(message.toString())) }
    fun send(action: String, fields: JsonObjectBuilder.() -> Unit = {}) = send(buildJsonObject { put("v", 1); put("action", action); fields() })
    fun reply(id: String, data: JsonElement? = null, error: String? = null) =
        send("reply") { put("id", id); if (data != null) put("data", data); if (error != null) put("error", error) }

    /** Ends the browser. Its process leaves with the last page. */
    fun close() {
        if (closed) return
        closed = true
        ready = false
        runCatching { port?.close() }
        port = null
        view.destroy()
    }

    // A clip being uploaded carries up to 60 frames in base64.
    private companion object { const val MAX_MESSAGE = 8_388_608 }
}

internal fun JsonObject.str(name: String) = (this[name] as? JsonPrimitive)?.contentOrNull.orEmpty()
internal fun JsonObject.bool(name: String) = (this[name] as? JsonPrimitive)?.booleanOrNull == true

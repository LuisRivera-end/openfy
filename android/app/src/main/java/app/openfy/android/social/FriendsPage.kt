package app.openfy.android.social

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.webkit.*
import app.openfy.android.ui.SocialWire
import kotlinx.serialization.json.*

/**
 * The local page that held the session before it was native. It opens once, never on screen, to hand over its records.
 * It has no network access. Main thread only.
 */
internal class FriendsPage(
    context: Context,
    private val receive: FriendsPage.(JsonObject) -> Unit, private val fail: () -> Unit,
) : WebViewClient() {
    private val assets = context.assets
    private var port: WebMessagePort? = null
    private var closed = false

    @SuppressLint("SetJavaScriptEnabled")
    val view = WebView(context).apply {
        settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(false)
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
        }
        webViewClient = this@FriendsPage
        loadUrl(SocialWire.PAGE)
    }

    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

    override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
        val url = request.url
        val mime = when (url.path) {
            "/index.html" -> "text/html"
            "/social.js" -> "text/javascript"
            else -> null
        }
        if (url.scheme == "https" && url.encodedAuthority == "social.openfy.invalid" && mime != null && request.method == "GET") {
            val stream = runCatching { assets.open("social" + url.path) }.getOrNull()
            if (stream != null) return WebResourceResponse(mime, "utf-8", 200, "OK", mapOf("Cache-Control" to "no-store"), stream)
        }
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
                receive(obj)
            }
        })
        view.postWebMessage(WebMessage("openfy-social", arrayOf(channel[1])), Uri.parse(SocialWire.ORIGIN))
    }

    override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
        if (!closed) fail()
        return true
    }

    fun send(action: String, fields: JsonObjectBuilder.() -> Unit = {}) {
        if (!closed) port?.postMessage(WebMessage(buildJsonObject { put("v", 1); put("action", action); fields() }.toString()))
    }
    fun reply(id: String) = send("reply") { put("id", id) }

    /** Ends the browser. Its process leaves with the last page. */
    fun close() {
        if (closed) return
        closed = true
        runCatching { port?.close() }
        port = null
        view.destroy()
    }

    private companion object { const val MAX_MESSAGE = 8_388_608 }
}

internal fun JsonObject.str(name: String) = (this[name] as? JsonPrimitive)?.contentOrNull.orEmpty()
internal fun JsonObject.bool(name: String) = (this[name] as? JsonPrimitive)?.booleanOrNull == true

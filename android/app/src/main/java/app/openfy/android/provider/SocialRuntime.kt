package app.openfy.android.provider

import com.dokar.quickjs.QuickJs
import com.dokar.quickjs.binding.function
import com.dokar.quickjs.evaluate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * The shared Friends session in its own small QuickJS engine. No page, no browser process.
 *
 * JavaScript never waits inside the engine: every host function returns at once and each network event, timer or
 * native message wakes the owned thread for one short turn. With nothing to do the thread sleeps.
 * Also compiled by provider-smoke, so nothing here may depend on Android. Never log messages or addresses.
 */
class SocialRuntime(
    private val script: () -> String,
    client: OkHttpClient,
    private val allowLocal: Boolean,
    private val receive: (JsonObject) -> Unit,
    private val failed: () -> Unit,
) {
    private val executor = ScheduledThreadPoolExecutor(1) { task ->
        Thread(null, task, "openfy-friends", 4L shl 20).apply { isDaemon = true }
    }.apply { removeOnCancelPolicy = true; setExecuteExistingDelayedTasksAfterShutdownPolicy(false) }
    private val dispatcher = executor.asCoroutineDispatcher()
    private val http = client.newBuilder().followRedirects(false).followSslRedirects(false).cookieJar(CookieJar.NO_COOKIES).cache(null)
        .connectTimeout(15, TimeUnit.SECONDS).readTimeout(60, TimeUnit.SECONDS).writeTimeout(60, TimeUnit.SECONDS).build()
    private val inbox = ConcurrentLinkedQueue<String>()
    private val queued = AtomicBoolean()
    private val calls = ConcurrentHashMap<Long, Call>()
    private val sockets = ConcurrentHashMap<Long, WebSocket>()
    private val random = SecureRandom()
    private var timer: ScheduledFuture<*>? = null
    private var engine: QuickJs? = null
    private var turn: ByteArray? = null
    @Volatile private var closed = false

    /** Queues a message for the session. Safe from any thread. */
    fun send(message: JsonObject) = enqueue(buildJsonObject { put("kind", "message"); put("message", message) })

    fun close() {
        if (closed) return
        closed = true
        calls.values.forEach { it.cancel() }
        sockets.values.forEach { it.cancel() }
        runCatching {
            executor.execute {
                timer?.cancel(false)
                engine?.close()
                engine = null
                executor.shutdownNow()
            }
        }
    }

    private fun enqueue(event: JsonObject) {
        if (closed) return
        inbox.add(event.toString())
        wake()
    }

    private fun wake() {
        if (!closed && queued.compareAndSet(false, true)) runCatching { executor.execute(::run) }
    }

    private fun run() {
        queued.set(false)
        if (closed) return
        val js = try { engine ?: open().also { engine = it } } catch (_: Exception) {
            inbox.clear()
            closed = true
            executor.shutdown()
            failed()
            return
        }
        // A rejected promise belongs to the operation that created it. It never stops the session.
        runCatching { runBlocking(Dispatchers.Unconfined) { js.evaluate<Any?>(turn!!) } }
    }

    private fun open(): QuickJs = runBlocking(Dispatchers.Unconfined) {
        val js = QuickJs.create(dispatcher)
        try {
            js.memoryLimit = 96L shl 20
            js.maxStackSize = 2L shl 20
            bind(js)
            js.evaluate<Any?>(script(), "friends.js")
            turn = js.compile("__wake()", "turn.js")
            js
        } catch (error: Throwable) {
            js.close()
            throw error
        }
    }

    private fun bind(js: QuickJs) {
        js.function("__next") { inbox.poll() ?: "" }
        js.function("__send") { args ->
            val message = Json.parseToJsonElement(args[0] as String).jsonObject
            if (!closed) receive(message)
        }
        js.function("__timer") { args ->
            timer?.cancel(false)
            val delay = (args[0] as Number).toLong()
            timer = if (delay < 0 || closed) null else executor.schedule(::wake, delay, TimeUnit.MILLISECONDS)
        }
        js.function("__base64") { args ->
            val text = args[0] as String
            if (args[1] == true) Base64.getEncoder().encodeToString(text.toByteArray(Charsets.ISO_8859_1))
            else String(Base64.getMimeDecoder().decode(text), Charsets.ISO_8859_1)
        }
        js.function("__encode") { args -> (args[0] as String).toByteArray() }
        js.function("__decode") { args -> String(args[0] as ByteArray, Charsets.UTF_8) }
        js.function("__random") { args -> ByteArray((args[0] as Number).toInt().coerceIn(0, 65_536)).also(random::nextBytes) }
        js.function("__digest") { args -> MessageDigest.getInstance("SHA-256").digest(args[0] as ByteArray) }
        js.function("__cipher") { args ->
            try {
                Cipher.getInstance("AES/GCM/NoPadding").run {
                    init(if (args[0] == true) Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE,
                        SecretKeySpec(args[1] as ByteArray, "AES"), GCMParameterSpec(128, args[2] as ByteArray))
                    updateAAD(args[3] as ByteArray)
                    doFinal(args[4] as ByteArray)
                }
            } catch (_: GeneralSecurityException) { null }
        }
        js.function("__fetch") { args -> fetch((args[0] as Number).toLong(), args[1] as String, args[2] as String, args[3] as String) }
        js.function("__abort") { args -> calls.remove((args[0] as Number).toLong())?.cancel() }
        js.function("__socket") { args -> connect((args[0] as Number).toLong(), args[1] as String) }
        js.function("__socketSend") { args -> sockets[(args[0] as Number).toLong()]?.send(args[1] as String) }
        js.function("__socketClose") { args -> sockets.remove((args[0] as Number).toLong())?.close(1000, null) }
    }

    private fun address(value: String): HttpUrl? {
        val url = value.replaceFirst("wss:", "https:").replaceFirst("ws:", "http:").toHttpUrlOrNull() ?: return null
        val local = allowLocal && url.host == "127.0.0.1"
        return url.takeIf { it.username.isEmpty() && it.password.isEmpty() && (it.isHttps || local) }
    }

    private fun fetch(id: Long, address: String, headers: String, body: String) {
        fun fail() = enqueue(buildJsonObject { put("kind", "http"); put("id", id); put("failed", true) })
        val url = address(address) ?: return fail()
        val request = Request.Builder().url(url).header("User-Agent", "Openfy/Android").post(body.toByteArray().toRequestBody())
        Json.parseToJsonElement(headers).jsonObject.forEach { (name, value) -> request.header(name, value.jsonPrimitive.content) }
        val call = http.newCall(request.build())
        calls[id] = call
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) { if (calls.remove(id) != null) fail() }
            override fun onResponse(call: Call, response: Response) {
                val text = try {
                    response.use {
                        val source = it.body!!.source()
                        source.request(MAX_RESPONSE + 1)
                        if (it.isRedirect || source.buffer.size > MAX_RESPONSE) null else source.readUtf8()
                    }
                } catch (_: IOException) { null }
                if (calls.remove(id) == null) return
                if (text == null) fail()
                else enqueue(buildJsonObject { put("kind", "http"); put("id", id); put("status", response.code); put("body", text) })
            }
        })
    }

    private fun connect(id: Long, address: String) {
        fun ended(code: Int) {
            sockets.remove(id)
            enqueue(buildJsonObject { put("kind", "close"); put("id", id); put("code", code) })
        }
        val url = address(address) ?: return ended(1006)
        sockets[id] = http.newWebSocket(Request.Builder().url(url).header("User-Agent", "Openfy/Android").build(), object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) = enqueue(buildJsonObject { put("kind", "open"); put("id", id) })
            override fun onMessage(webSocket: WebSocket, text: String) =
                enqueue(buildJsonObject { put("kind", "text"); put("id", id); put("data", text) })
            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { webSocket.close(1000, null); ended(code) }
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) = ended(1006)
        })
    }

    private companion object { const val MAX_RESPONSE = 16L shl 20 }
}

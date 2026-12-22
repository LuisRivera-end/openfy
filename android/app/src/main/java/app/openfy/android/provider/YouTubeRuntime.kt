package app.openfy.android.provider

import com.dokar.quickjs.QuickJs
import com.dokar.quickjs.binding.asyncFunction
import com.dokar.quickjs.binding.function
import com.dokar.quickjs.evaluate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Response
import java.io.IOException
import kotlin.coroutines.resumeWithException
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Shared by the Android APK and the JVM integration smoke. No Node, loopback or PC service. */
/** The provider exceeded its deadline: a failure the caller can retry, never a cancellation. */
class ProviderTimeoutException(val method: String) : IOException("El catálogo tardó demasiado en responder. Reintenta.")

/** Structured provider failure preserving the JS `MusicProviderError` code and HTTP status code. */
class ProviderException(
    val code: String?,
    override val message: String,
    val statusCode: Int? = null,
    val availability: String? = null,
    val accessReason: String? = null,
) : IOException(message)

@Serializable
data class YouTubeArtistRef(val id: String? = null, val name: String)

@Serializable
data class YouTubeVideoItem(
    val videoId: String,
    val title: String,
    val artists: List<String> = emptyList(),
    val album: String? = null,
    val artwork: String? = null,
    val duration: Double? = null,
    val artistRefs: List<YouTubeArtistRef> = emptyList(),
    val albumId: String? = null,
    val videoType: String? = null,
    val views: String? = null,
)

@Serializable
data class YouTubeVideoPage(
    val videos: List<YouTubeVideoItem> = emptyList(),
    val nextCursor: String? = null,
)

@Serializable
data class YouTubeSongRef(
    val videoId: String,
    val title: String,
    val artists: List<String> = emptyList(),
    val album: String? = null,
    val artwork: String? = null,
    val duration: Double? = null,
    val artistRefs: List<YouTubeArtistRef>? = null,
    val albumId: String? = null,
    val videoType: String? = null,
)

@Serializable
data class MusicVideoMatch(
    val videoId: String? = null,
    val duration: Double? = null,
    val kind: String? = null,
)

@Serializable
data class ResolvedYouTubeVideo(
    val url: String,
    val mime: String,
    val height: Int,
    val bytes: Long? = null,
    val expires: Long,
    val resource: String? = null,
)

private val ALLOWED_METHODS = setOf(
    "probe", "probeAudio", "prepareAudio", "prepareVideo", "search", "searchSuggestions", "resolve", "artist", "album",
    "artistSongs", "artistReleases", "lyrics", "recommendations", "spotifyMatch", "recognizeMatch",
    "searchVideos", "artistVideos", "resolveMusicVideo", "resolveVideo",
)

// QuickJS evaluates behind a single mutex on one thread; resolveMusicVideo chains up to
// four network calls when pre-resolving ahead of playback, so cap it at 15 s to prevent
// starving foreground catalog navigation or stream resolution waiting on the mutex.
private const val MUSIC_VIDEO_TIMEOUT_MILLIS = 15_000L
private const val VM_INIT_TIMEOUT_MILLIS = 45_000L

class YouTubeRuntime(
    private val sources: () -> Pair<String,String>,
    private val callTimeoutMillis: Long = 60_000,
    baseHttpClient: OkHttpClient? = null,
    audioCacheDirectory: java.io.File? = null,
) {
    private val sdkCache = audioCacheDirectory?.let(::AudioSdkCache)
    constructor(polyfills: String, bundle: String) : this({ polyfills to bundle })
    private val mutex = Mutex()
    // QuickJS evaluates on the caller's thread; callers include Dispatchers.Main (ANR on search).
    // One owned thread keeps the VM off the UI and on the thread it was created on (QuickJS
    // derives its stack limit from it), with the same 8 MB stack the bundle had on the main thread.
    private val thread = Executors.newSingleThreadExecutor { task ->
        Thread(null,task,"openfy-quickjs",8L shl 20).apply { isDaemon = true }
    }.asCoroutineDispatcher()
    private val json = Json { ignoreUnknownKeys = true }
    private val client = (baseHttpClient?.newBuilder() ?: OkHttpClient.Builder())
        .connectTimeout(15,TimeUnit.SECONDS)
        .readTimeout(15,TimeUnit.SECONDS)
        .callTimeout(30,TimeUnit.SECONDS)
        .build()
    private var vm: QuickJs? = null
    private var returned = ""
    // Opt-in instrumentation. Never include request data, hosts, media IDs or exception text.
    @Volatile internal var timing: ((String) -> Unit)? = null

    private suspend fun machine(): QuickJs {
        vm?.let { return it }
        val next = QuickJs.create(Dispatchers.Default)
        next.evaluationTimeoutMillis = 45_000
        next.function("__result") { args -> returned = args[0].toString() }
        sdkCache?.let { cache ->
            next.function("__audioCache") { args ->
                val operation = args[0].toString()
                val result = cache.access(operation, args[1].toString(), args[2].toString())
                timing?.invoke("phase=sdkCache action=$operation hit=${result.isNotEmpty()}")
                result
            }
        }
        next.function("__uuid") { UUID.randomUUID().toString() }
        next.function("__random") { args ->
            val count = (args[0] as Number).toInt(); require(count in 0..65536)
            val bytes = ByteArray(count); SecureRandom().nextBytes(bytes)
            bytes.joinToString(prefix="[",postfix="]") { (it.toInt() and 255).toString() }
        }
        next.function("__sha1") { args -> MessageDigest.getInstance("SHA-1")
            .digest(args[0].toString().toByteArray()).joinToString("") { "%02x".format(it) } }
        next.function("__base64") { args -> if(args[1] == true) Base64.getEncoder().encodeToString(args[0].toString().toByteArray(Charsets.ISO_8859_1))
            else String(Base64.getDecoder().decode(args[0].toString()),Charsets.ISO_8859_1) }
        next.function("__utf8") { args -> if(args[1] == true) Base64.getEncoder().encodeToString(args[0].toString().toByteArray(Charsets.UTF_8))
            else String(Base64.getDecoder().decode(args[0].toString()),Charsets.UTF_8) }
        next.function("__bytes64") { args ->
            @Suppress("UNCHECKED_CAST") val bytes = (args[0] as List<Number>).map { it.toByte() }.toByteArray()
            Base64.getEncoder().encodeToString(bytes)
        }
        next.asyncFunction("__http") { args -> request(args[0].toString()) }
        next.asyncFunction("__decipher") { args ->
            val sandbox = QuickJs.create(Dispatchers.Default)
            sandbox.evaluationTimeoutMillis = 1_000
            try {
                val env = json.parseToJsonElement(args[1].toString()).jsonObject
                val declarations = env.entries.joinToString("\n") { (key,value) -> "globalThis[${Json.encodeToString(key)}]=$value;" }
                withTimeout(1500) { sandbox.evaluate<String>("$declarations\nJSON.stringify((function(){\n${args[0]}\n})())") }
            } finally { sandbox.close() }
        }
        try {
            val (polyfills,bundle) = sources()
            next.evaluate<Any?>(polyfills)
            next.evaluate<Any?>(bundle)
            vm = next
            return next
        } catch (error: Throwable) { next.close(); throw error }
    }

    /** Evaluates the bundle ahead of the first call so the first song starts sooner. Makes no network request. */
    suspend fun warm() = withContext(thread) { mutex.withLock { machine(); Unit } }

    private fun defaultTimeout(method: String): Long =
        when (method) {
            "resolveMusicVideo" -> minOf(callTimeoutMillis, MUSIC_VIDEO_TIMEOUT_MILLIS)
            "searchSuggestions" -> minOf(callTimeoutMillis, 2_500L)
            else -> callTimeoutMillis
        }

    suspend fun call(
        method: String,
        params: JsonObject,
        timeoutMillis: Long = defaultTimeout(method),
    ): JsonObject = callValue(method, params, timeoutMillis).jsonObject

    suspend fun searchSuggestions(query: String): List<String> = withContext(thread) {
        // Never queue speculative work behind another evaluation on the single VM thread.
        if (mutex.isLocked) return@withContext emptyList()
        val value = callValue("searchSuggestions", buildJsonObject { put("query", query) })
        json.decodeFromJsonElement<List<String>>(value)
    }

    private suspend fun callValue(
        method: String,
        params: JsonObject,
        timeoutMillis: Long = defaultTimeout(method),
    ): JsonElement {
        require(method in ALLOWED_METHODS)
        val started = System.nanoTime()
        val envelope = withContext(thread) { mutex.withLock {
            val acquired = System.nanoTime()
            val cold = vm == null
            try {
                // Boot the QuickJS VM under its own startup budget before starting the per-call deadline,
                // so slow devices parsing the ~2 MB bundle do not hit a timeout -> close VM -> re-parse spiral.
                val instance = withTimeoutOrNull(VM_INIT_TIMEOUT_MILLIS) { machine() } ?: run {
                    withContext(NonCancellable) { vm?.close(); vm = null }
                    throw ProviderTimeoutException(method)
                }
                timing?.invoke("phase=providerReady method=$method ms=${(System.nanoTime()-started)/1000000} waitMs=${(acquired-started)/1000000} cold=$cold")
                // withTimeoutOrNull keeps the provider's deadline apart from the caller's cancellation:
                // a TimeoutCancellationException reaches callers as a cancellation and ends their job silently.
                withTimeoutOrNull(timeoutMillis) {
                    try {
                        returned = ""
                        instance.evaluate<Any?>(
                            """
                            try {
                              __result(JSON.stringify({ ok: true, value: await openfy.$method($params) }));
                            } catch (e) {
                              __result(JSON.stringify({
                                ok: false,
                                code: e && typeof e === 'object' && typeof e.code === 'string' ? e.code : null,
                                availability: e?.details?.providerStatus ?? null,
                                accessReason: e?.details?.accessReason ?? null,
                                statusCode: e && typeof e === 'object' && typeof e.statusCode === 'number' ? e.statusCode : null,
                                message: e && typeof e === 'object' && e.message != null ? String(e.message) : String(e ?? 'Provider error')
                              }));
                            }
                            """.trimIndent(),
                            asModule = true,
                        )
                        json.parseToJsonElement(returned).jsonObject
                    } finally {
                        returned = ""
                    }
                } ?: run {
                    withContext(NonCancellable) { vm?.close(); vm=null }
                    throw ProviderTimeoutException(method)
                }
            } catch(error: CancellationException) {
                // Interrupted SDK promises/cursors cannot be reused by a later navigation.
                timing?.invoke("phase=providerCancelled method=$method")
                withContext(NonCancellable) { vm?.close(); vm=null }
                throw error
            }
        } }
        val status = envelope["availability"]?.jsonPrimitive?.contentOrNull?.takeIf { it.matches(Regex("[A-Z_]{1,40}")) }
        val reason = envelope["accessReason"]?.jsonPrimitive?.contentOrNull?.takeIf {
            it in setOf("HUMAN_CHECK", "AGE_CHECK", "PRIVATE", "MEMBERS_ONLY", "SIGN_IN", "OTHER", "UNSPECIFIED")
        }
        timing?.let { report ->
            report("phase=providerDone method=$method ms=${(System.nanoTime()-started)/1000000} ok=${envelope["ok"]} availability=$status reason=$reason")
        }
        if (envelope["ok"]?.jsonPrimitive?.booleanOrNull == false) {
            throw ProviderException(
                code = envelope["code"]?.jsonPrimitive?.contentOrNull,
                message = envelope["message"]?.jsonPrimitive?.contentOrNull ?: "Provider error",
                statusCode = envelope["statusCode"]?.jsonPrimitive?.intOrNull,
                availability = status,
                accessReason = reason,
            )
        }
        return envelope.getValue("value")
    }

    suspend fun searchVideos(query: String, cursor: String? = null): YouTubeVideoPage {
        val response = call("searchVideos", buildJsonObject {
            put("query", query)
            if (cursor != null) put("cursor", cursor)
        })
        return json.decodeFromJsonElement(response)
    }

    suspend fun artistVideos(id: String, cursor: String? = null): YouTubeVideoPage {
        val response = call("artistVideos", buildJsonObject {
            put("id", id)
            if (cursor != null) put("cursor", cursor)
        })
        return json.decodeFromJsonElement(response)
    }

    suspend fun resolveMusicVideo(song: YouTubeSongRef): MusicVideoMatch =
        resolveMusicVideo(json.encodeToJsonElement(song).jsonObject)

    suspend fun resolveMusicVideo(song: JsonObject): MusicVideoMatch {
        // Explicit <= 15 s cap so multi-request counterpart discovery cannot stall the QuickJS mutex.
        val response = call(
            "resolveMusicVideo",
            buildJsonObject { put("song", song) },
            timeoutMillis = minOf(callTimeoutMillis, MUSIC_VIDEO_TIMEOUT_MILLIS),
        )
        return json.decodeFromJsonElement(response)
    }

    suspend fun resolveVideo(id: String, quality: Int = 1080, renew: Boolean = false): ResolvedYouTubeVideo {
        val normalizedQuality = if (quality == 360) 360 else 1080
        val response = call("resolveVideo", buildJsonObject {
            put("id", id)
            put("quality", normalizedQuality)
            put("renew", renew)
        })
        return json.decodeFromJsonElement(response)
    }

    private suspend fun request(serialized: String): String = withContext(Dispatchers.IO) {
        val start = System.nanoTime()
        val data = json.parseToJsonElement(serialized).jsonObject
        val address = data.getValue("url").jsonPrimitive.content
        val uri = java.net.URI(address)
        require(uri.scheme == "https" && uri.userInfo == null && uri.port == -1 && allowedHost(uri.host)) { "Provider host rejected" }
        val method = data["method"]?.jsonPrimitive?.content ?: "GET"
        val body = data["body"]?.takeUnless { it is JsonNull }?.let {
            if(it is JsonObject) Base64.getDecoder().decode(it.getValue("base64").jsonPrimitive.content)
            else it.jsonPrimitive.content.toByteArray()
        }
        val builder = Request.Builder().url(address)
        data["headers"]?.jsonObject?.forEach { (key,value) -> builder.header(key,value.jsonPrimitive.content) }
        builder.method(method, if(method in setOf("GET","HEAD")) null else (body ?: ByteArray(0)).toRequestBody())
        client.newCall(builder.build()).awaitResponse().use { response ->
            val stream = response.body?.byteStream()
            val bytes = stream?.readBounded(16 * 1024 * 1024) ?: ByteArray(0)
            require(bytes.size <= 16 * 1024 * 1024) { "Provider response exceeds metadata limit" }
            timing?.invoke("phase=metadataHttp ms=${(System.nanoTime()-start)/1000000} status=${response.code} size=${bytes.size}")
            buildJsonObject {
                put("status",response.code); put("statusText",response.message); put("url",response.request.url.toString())
                put("headers",buildJsonObject { response.headers.names().forEach { put(it,response.header(it).orEmpty()) } })
                put("base64",Base64.getEncoder().encodeToString(bytes))
            }.toString()
        }
    }

    private fun allowedHost(host: String) = listOf("youtube.com","youtubei.googleapis.com","googlevideo.com","ytimg.com","ggpht.com","googleusercontent.com")
        .any { host == it || host.endsWith(".$it") }
    suspend fun close() = withContext(thread) { mutex.withLock { vm?.close(); vm = null } }
}

private suspend fun Call.awaitResponse(): Response = suspendCancellableCoroutine { continuation ->
    continuation.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call,e: IOException) { if(continuation.isActive) continuation.resumeWithException(e) }
        override fun onResponse(call: Call,response: Response) { continuation.resume(response) { _,value,_ -> value.close() } }
    })
}

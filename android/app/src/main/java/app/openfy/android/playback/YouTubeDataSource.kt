package app.openfy.android.playback

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.datasource.*
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.datasource.cache.Cache
import androidx.media3.datasource.cache.ContentMetadataMutations
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy.LoadErrorInfo
import app.openfy.android.data.DiagnosticsLog
import app.openfy.android.provider.ProviderException
import app.openfy.android.provider.YouTubeRuntime
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import okhttp3.OkHttpClient
import java.io.IOException

internal data class AudioLoginRequirement(val mediaId: String, val reason: String?, val requestedId: String? = null) {
    // The audio for a music video can have a different ID from the item in the queue.
    fun verificationUrlFor(currentId: String?): String? {
        if (reason != "HUMAN_CHECK" || currentId != mediaId || !mediaId.startsWith("youtube:")) return null
        val id = requestedId ?: mediaId.removePrefix("youtube:")
        if (!id.matches(Regex("[A-Za-z0-9_-]{11}"))) return null
        return "https://www.youtube.com/watch?v=$id"
    }

    val notice: String get() = when (reason) {
        "HUMAN_CHECK" -> "YouTube solicita iniciar sesión para comprobar que no eres un robot."
        "AGE_CHECK" -> "YouTube solicita iniciar sesión para confirmar tu edad."
        "PRIVATE" -> "YouTube indica que este contenido es privado."
        "MEMBERS_ONLY" -> "YouTube restringe este contenido a miembros del canal."
        else -> "YouTube solicita iniciar sesión para reproducir esta canción."
    }
}

internal fun terminalAudioFailure(error: Throwable): ProviderException? =
    generateSequence(error) { it.cause }.take(8).filterIsInstance<ProviderException>().firstOrNull {
        when (it.code) {
            "INVALID_ID", "UNSUPPORTED_FORMAT" -> true
            "UNAVAILABLE" -> it.availability in setOf("LOGIN_REQUIRED", "UNPLAYABLE", "AGE_CHECK_REQUIRED")
            else -> false
        }
    }

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
internal fun isAudioTransportError(error: Throwable): Boolean =
    generateSequence(error) { it.cause }.take(8).any { cause ->
        when (cause) {
            is HttpDataSource.InvalidResponseCodeException -> cause.responseCode in 500..599 || cause.responseCode == 408
            is ProviderException -> cause.code == "AUDIO_UNAVAILABLE" || cause.statusCode in 500..599
            is app.openfy.android.provider.ProviderTimeoutException,
            is java.net.UnknownHostException, is java.net.SocketTimeoutException, is java.net.SocketException -> true
            is DataSourceException -> cause.reason == androidx.media3.common.PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED ||
                cause.reason == androidx.media3.common.PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT
            else -> false
        }
    }

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
internal class AudioLoadPolicy : DefaultLoadErrorHandlingPolicy() {
    override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorInfo): Long {
        if (terminalAudioFailure(loadErrorInfo.exception) != null) return C.TIME_UNSET
        // PlaybackService owns recovery for online audio. Do not multiply transport retries here.
        if (loadErrorInfo.loadEventInfo.dataSpec.uri.scheme == "openfy" && isAudioTransportError(loadErrorInfo.exception)) return C.TIME_UNSET
        return super.getRetryDelayMsFor(loadErrorInfo)
    }
}

/**
 * Routes `openfy://` URIs through [cachedFactory] (downloads cache + YouTube upstream) and all
 * local URIs (`file://`, `content://`, etc.) directly to [localFactory] so local playback never
 * touches `SimpleCache` or fails if the downloads cache had an initialization error.
 */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class SchemeRoutingDataSource(
    private val cachedFactory: DataSource.Factory,
    private val localFactory: DataSource.Factory,
) : DataSource {
    private var delegate: DataSource? = null
    private val listeners = mutableListOf<TransferListener>()

    override fun addTransferListener(listener: TransferListener) {
        listeners += listener
        delegate?.addTransferListener(listener)
    }

    override fun open(spec: DataSpec): Long {
        val target = if (spec.uri.scheme == "openfy") cachedFactory.createDataSource() else localFactory.createDataSource()
        listeners.forEach(target::addTransferListener)
        delegate = target
        return target.open(spec)
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int =
        delegate?.read(buffer, offset, length) ?: C.RESULT_END_OF_INPUT

    override fun getUri(): Uri? = delegate?.uri

    override fun getResponseHeaders(): Map<String, List<String>> = delegate?.responseHeaders ?: emptyMap()

    override fun close() {
        try {
            delegate?.close()
        } finally {
            delegate = null
        }
    }
}

/** Bounded GoogleVideo ranges, including seek and a single URL renewal at the same byte. */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class YouTubeDataSource(
    private val provider: YouTubeRuntime,
    private val http: DataSource.Factory,
    private val cache: Cache,
    private val onLoudness: (String, Double) -> Unit = { _, _ -> },
    private val writeCacheMetadata: Boolean = true,
) : DataSource {
    private var upstream: DataSource? = null
    private var uri: Uri? = null
    private var position = 0L
    private var end = 0L
    private var partRemaining = 0L
    private var audio: JsonObject? = null
    private var id = ""
    private var renewed = false
    private val listeners = mutableListOf<TransferListener>()

    override fun addTransferListener(listener: TransferListener) { listeners += listener }
    override fun open(spec: DataSpec): Long {
        uri = spec.uri; id = spec.uri.lastPathSegment ?: throw IOException("Missing video ID")
        provider.timing?.invoke("phase=audioOpen position=${spec.position}")
        position = spec.position; renewed = false
        audio = resolve(false)
        audio!!["loudnessDb"]?.jsonPrimitive?.doubleOrNull?.takeIf { it.isFinite() }?.let { runCatching { onLoudness(id, it) } }
        val key=spec.key ?: "youtube:$id"
        val resource=audio!!["resource"]?.jsonPrimitive?.contentOrNull
        if (writeCacheMetadata) {
            val prior=cache.getContentMetadata(key).get("openfy.resource",null as String?)
            AudioResource.requireSame(prior,resource,cache.getCachedSpans(key).isNotEmpty())
            if(resource!=null && resource!=prior) cache.applyContentMetadataMutations(key,ContentMetadataMutations().set("openfy.resource",resource))
        }
        val total = audio!!.getValue("bytes").jsonPrimitive.long
        if(position >= total) throw IOException("Position outside audio")
        end = if(spec.length == C.LENGTH_UNSET.toLong()) total else minOf(total,position+spec.length)
        try { openPart() } catch(error: IOException) {
            DiagnosticsLog.warn(TAG, "openPart failed for id=$id, renewing stream", error)
            renew(error)
            openPart()
        }
        return end-position
    }
    // Pass timeout inside YouTubeRuntime.call so mutex wait and cold VM boot do not cancel and destroy the QuickJS VM.
    private fun resolve(renew: Boolean): JsonObject = try { runBlocking {
        provider.call("resolve",buildJsonObject { put("id",id); put("renew",renew) },timeoutMillis = RESOLVE_TIMEOUT_MS)
    } } catch(error: Exception) {
        provider.timing?.invoke("phase=audioError status=${(error as? ProviderException)?.statusCode}")
        val failure = error as? ProviderException
        DiagnosticsLog.warn(TAG, "resolve failed for id=$id renew=$renew availability=${failure?.availability} reason=${failure?.accessReason}", error)
        throw IOException("No se pudo resolver el audio de YouTube",error)
    }
    private fun renew(error: IOException) {
        provider.timing?.let { report ->
            val status = (error as? HttpDataSource.InvalidResponseCodeException)?.responseCode
            report("phase=audioRenew position=$position remaining=$partRemaining status=$status error=${error.javaClass.simpleName} cause=${error.cause?.javaClass?.simpleName}")
        }
        if(renewed) throw IOException("No se pudo renovar el audio")
        renewed=true
        val prior=audio!!; val replacement=resolve(true)
        if(replacement["bytes"]!=prior["bytes"] || replacement["mime"]!=prior["mime"]) throw IOException("Audio format changed; restart playback")
        AudioResource.requireSame(prior["resource"]?.jsonPrimitive?.contentOrNull,replacement["resource"]?.jsonPrimitive?.contentOrNull,true)
        audio=replacement
    }
    private fun openPart() {
        upstream?.close()
        val length = minOf(1024L*1024,end-position)
        if(length<=0) return
        val url = audio!!.getValue("url").jsonPrimitive.content
        val source = http.createDataSource()
        listeners.forEach(source::addTransferListener)
        upstream = source
        val started = System.nanoTime()
        source.open(DataSpec.Builder().setUri(url).setPosition(position).setLength(length)
            .setHttpRequestHeaders(mapOf("Origin" to "https://www.youtube.com","Referer" to "https://www.youtube.com/","Accept-Encoding" to "identity")).build())
        provider.timing?.invoke("phase=audioHeaders ms=${(System.nanoTime()-started)/1000000} position=$position")
        partRemaining = length
    }
    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if(length==0) return 0
        if(position>=end) return C.RESULT_END_OF_INPUT
        return try {
            if(partRemaining==0L) openPart()
            val count = upstream!!.read(buffer,offset,minOf(length.toLong(),partRemaining).toInt())
            if(count == C.RESULT_END_OF_INPUT) throw IOException("Truncated audio range")
            position += count; partRemaining -= count
            count
        } catch(error: IOException) {
            if(renewed) throw error
            renew(error); openPart(); read(buffer,offset,length)
        }
    }
    override fun getUri(): Uri? = uri
    override fun getResponseHeaders(): Map<String,List<String>> = upstream?.responseHeaders ?: emptyMap()
    override fun close() { upstream?.close(); upstream=null }

    class Factory(
        private val provider: YouTubeRuntime,
        client: OkHttpClient,
        private val cache: Cache,
        private val onLoudness: (String, Double) -> Unit = { _, _ -> },
        private val writeCacheMetadata: Boolean = true,
    ) : DataSource.Factory {
        private val http = OkHttpDataSource.Factory(client).setUserAgent("Openfy/Android")
        override fun createDataSource(): DataSource = YouTubeDataSource(provider,http,cache,onLoudness,writeCacheMetadata)
    }
}

private const val TAG = "OpenfyYouTubeAudio"
private const val RESOLVE_TIMEOUT_MS = 25_000L

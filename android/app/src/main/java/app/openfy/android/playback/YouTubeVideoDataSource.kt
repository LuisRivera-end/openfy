package app.openfy.android.playback

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.okhttp.OkHttpDataSource
import app.openfy.android.provider.ProviderException
import app.openfy.android.provider.ResolvedYouTubeVideo
import app.openfy.android.provider.YouTubeRuntime
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import java.io.IOException
import java.net.URI

data class ParsedVideoUri(val videoId: String, val quality: Int)

private val VIDEO_ID_REGEX = Regex("^[A-Za-z0-9_-]{11}$")
private val SIGNED_URL_REGEX = Regex("https?://\\S+")
private val QUERY_OR_SIG_REGEX = Regex("(?:\\?[^\\s,\\]]*|sig=[^\\s&,\\]]*)")

fun normalizeVideoQuality(quality: Int?): Int = if (quality == 360) 360 else 1080

fun buildVideoUriString(videoId: String, quality: Int = 1080): String {
    require(VIDEO_ID_REGEX.matches(videoId)) { "Invalid video ID" }
    return "openfy://youtube-video/$videoId/${normalizeVideoQuality(quality)}"
}

fun parseVideoUri(rawUri: String): ParsedVideoUri {
    val parsed = try {
        URI(rawUri)
    } catch (error: Exception) {
        throw IllegalArgumentException("Invalid video URI", error)
    }
    require(parsed.scheme == "openfy" && parsed.host == "youtube-video") { "Unsupported video URI scheme or host" }
    require(parsed.rawQuery == null && parsed.rawFragment == null) { "Video URI must not contain query or fragment" }
    val segments = (parsed.path ?: "").trim('/').split('/').filter { it.isNotEmpty() }
    require(segments.size in 1..2) { "Video URI path must be /<id> or /<id>/<q>" }
    val videoId = segments[0]
    require(VIDEO_ID_REGEX.matches(videoId)) { "Invalid video ID" }
    val quality = when (val q = segments.getOrNull(1)) {
        null -> 1080
        "1080" -> 1080
        "360" -> 360
        else -> throw IllegalArgumentException("Unsupported video quality: $q")
    }
    return ParsedVideoUri(videoId, quality)
}

fun redactVideoUri(videoId: String, quality: Int = 1080): String =
    if (VIDEO_ID_REGEX.matches(videoId)) buildVideoUriString(videoId, quality)
    else "openfy://youtube-video/unknown/${normalizeVideoQuality(quality)}"

/**
 * Redacts signed GoogleVideo URLs, query parameters, and `DataSpec` strings down to
 * `openfy://youtube-video/<id>/<q>` so secrets never appear in logs or exceptions.
 */
fun redactVideoDataSpec(raw: String?, videoId: String, quality: Int = 1080): String {
    val safeUri = redactVideoUri(videoId, quality)
    if (raw.isNullOrBlank()) return safeUri
    return if (
        raw.contains("DataSpec", ignoreCase = true) ||
        raw.contains("googlevideo", ignoreCase = true) ||
        raw.contains("sig=", ignoreCase = true) ||
        raw.contains("?") ||
        SIGNED_URL_REGEX.containsMatchIn(raw)
    ) {
        safeUri
    } else {
        raw.replace(QUERY_OR_SIG_REGEX, "").ifBlank { safeUri }
    }
}

/**
 * Sanitized [IOException] replacing a [ProviderException] so raw QuickJS / signed-URL messages
 * never reach Media3 logs or exceptions while preserving redacted `code` and `statusCode`.
 */
internal class RedactedVideoException(
    message: String,
    val code: String? = null,
    val statusCode: Int? = null,
) : IOException(message)

/**
 * Uncached, bounded-range Media3 [DataSource] for `openfy://youtube-video/<id>/<q>`.
 * Renews signed GoogleVideo URLs on expiration (<= 5 min) or HTTP 403/410 failures and
 * never logs or exposes signed URLs or raw `DataSpec` instances.
 */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class YouTubeVideoDataSource(
    private val provider: YouTubeRuntime,
    private val http: DataSource.Factory,
    private val clock: () -> Long = System::currentTimeMillis,
) : DataSource {
    private var upstream: DataSource? = null
    private var uri: Uri? = null
    private var position = 0L
    private var end = 0L
    private var partRemaining = 0L
    private var video: ResolvedYouTubeVideo? = null
    private var id = ""
    private var quality = 1080
    private var renewed = false
    private val listeners = mutableListOf<TransferListener>()

    override fun addTransferListener(listener: TransferListener) {
        listeners += listener
    }

    override fun open(spec: DataSpec): Long {
        val parsed = try {
            parseVideoUri(spec.uri.toString())
        } catch (error: IllegalArgumentException) {
            throw IOException("Invalid video URI", error)
        }
        uri = spec.uri
        id = parsed.videoId
        quality = parsed.quality
        position = spec.position
        renewed = false

        val resolved = resolve(false)
        video = resolved
        val total = resolved.bytes?.takeIf { it > 0L }
        if (total != null && position >= total) {
            throw IOException("Position outside video (${redactVideoUri(id, quality)})")
        }
        end = when {
            total != null && spec.length == C.LENGTH_UNSET.toLong() -> total
            total != null -> minOf(total, position + spec.length)
            spec.length == C.LENGTH_UNSET.toLong() -> C.LENGTH_UNSET.toLong()
            else -> position + spec.length
        }

        try {
            openPart()
        } catch (error: ProviderException) {
            throw sanitizeProviderFailure("No se pudo abrir el vídeo", error)
        } catch (error: IOException) {
            if (error is RedactedVideoException) throw error
            if (renewed) throw sanitizeStreamFailure("No se pudo abrir el vídeo", error)
            renew()
            try {
                openPart()
            } catch (retryError: ProviderException) {
                throw sanitizeProviderFailure("No se pudo abrir el vídeo", retryError)
            } catch (retryError: IOException) {
                throw sanitizeStreamFailure("No se pudo abrir el vídeo", retryError)
            }
        }
        return if (end == C.LENGTH_UNSET.toLong()) C.LENGTH_UNSET.toLong() else end - position
    }

    private fun resolve(renew: Boolean): ResolvedYouTubeVideo = try {
        runBlocking { provider.resolveVideo(id, quality, renew) }
    } catch (error: ProviderException) {
        throw sanitizeProviderFailure("No se pudo resolver el vídeo de YouTube", error)
    } catch (error: Exception) {
        throw IOException("No se pudo resolver el vídeo de YouTube (${redactVideoUri(id, quality)})")
    }

    private fun renew() {
        if (renewed) throw IOException("No se pudo renovar el vídeo (${redactVideoUri(id, quality)})")
        renewed = true
        val prior = video ?: throw IOException("Video not resolved (${redactVideoUri(id, quality)})")
        val replacement = resolve(true)
        if (replacement.bytes != prior.bytes || replacement.mime != prior.mime) {
            throw IOException("Video format changed; restart playback (${redactVideoUri(id, quality)})")
        }
        if (!prior.resource.isNullOrEmpty() && !replacement.resource.isNullOrEmpty() && prior.resource != replacement.resource) {
            throw IOException("Video resource changed; restart playback (${redactVideoUri(id, quality)})")
        }
        video = replacement
    }

    private fun openPart() {
        upstream?.close()
        upstream = null
        val current = video ?: throw IOException("Video not resolved (${redactVideoUri(id, quality)})")
        if (clock() >= current.expires && !renewed) {
            renew()
        }
        val active = video!!
        val remaining = if (end == C.LENGTH_UNSET.toLong()) Long.MAX_VALUE else end - position
        val length = minOf(CHUNK_BYTES, remaining)
        if (length <= 0L) return

        val source = http.createDataSource()
        listeners.forEach(source::addTransferListener)
        upstream = source
        source.open(
            DataSpec.Builder()
                .setUri(active.url)
                .setPosition(position)
                .setLength(length)
                .setHttpRequestHeaders(
                    mapOf(
                        "Origin" to "https://www.youtube.com",
                        "Referer" to "https://www.youtube.com/",
                        "Accept-Encoding" to "identity",
                    )
                )
                .build()
        )
        partRemaining = length
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (end != C.LENGTH_UNSET.toLong() && position >= end) return C.RESULT_END_OF_INPUT
        return try {
            if (partRemaining == 0L) openPart()
            val count = upstream!!.read(buffer, offset, minOf(length.toLong(), partRemaining).toInt())
            if (count == C.RESULT_END_OF_INPUT) {
                if (end == C.LENGTH_UNSET.toLong()) return C.RESULT_END_OF_INPUT
                throw IOException("Truncated video range (${redactVideoUri(id, quality)})")
            }
            position += count
            partRemaining -= count
            if (count > 0 && video?.let { clock() < it.expires } == true) {
                renewed = false
            }
            count
        } catch (error: ProviderException) {
            throw sanitizeProviderFailure("No se pudo leer el vídeo", error)
        } catch (error: IOException) {
            if (error is RedactedVideoException) throw error
            if (renewed) throw sanitizeStreamFailure("No se pudo leer el vídeo", error)
            renew()
            try {
                openPart()
                read(buffer, offset, length)
            } catch (retryError: ProviderException) {
                throw sanitizeProviderFailure("No se pudo leer el vídeo", retryError)
            } catch (retryError: IOException) {
                throw sanitizeStreamFailure("No se pudo leer el vídeo", retryError)
            }
        }
    }

    private fun sanitizeProviderFailure(prefix: String, error: ProviderException): IOException {
        val parts = buildList {
            error.statusCode?.let { add("HTTP $it") }
            error.code?.takeIf { it.isNotBlank() }?.let { add(it) }
        }
        val detail = if (parts.isNotEmpty()) " (${parts.joinToString(", ")})" else ""
        return RedactedVideoException(
            message = "$prefix (${redactVideoUri(id, quality)})$detail",
            code = error.code,
            statusCode = error.statusCode,
        )
    }

    private fun sanitizeStreamFailure(prefix: String, error: IOException): IOException {
        if (error is RedactedVideoException) return error
        if (error is ProviderException) return sanitizeProviderFailure(prefix, error)
        val code = (error as? HttpDataSource.InvalidResponseCodeException)?.responseCode
        val detail = code?.let { " (HTTP $it)" } ?: ""
        return IOException("$prefix (${redactVideoUri(id, quality)})$detail")
    }

    override fun getUri(): Uri? = uri
    override fun getResponseHeaders(): Map<String, List<String>> = upstream?.responseHeaders ?: emptyMap()
    override fun close() {
        upstream?.close()
        upstream = null
    }

    class Factory(
        private val provider: YouTubeRuntime,
        client: OkHttpClient,
    ) : DataSource.Factory {
        private val http = OkHttpDataSource.Factory(client).setUserAgent("Openfy/Android")
        override fun createDataSource(): DataSource = YouTubeVideoDataSource(provider, http)
    }

    companion object {
        private const val CHUNK_BYTES = 1024L * 1024L
    }
}

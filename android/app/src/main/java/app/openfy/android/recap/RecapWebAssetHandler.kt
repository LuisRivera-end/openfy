package app.openfy.android.recap

import android.content.Context
import android.net.Uri
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import app.openfy.android.provider.readBounded
import app.openfy.android.ui.ArtworkUrls
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.ByteArrayInputStream
import java.io.File
import java.net.URI
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.util.Locale

/**
 * Intercepts all requests made by the Recap WebView so only bundled `recap-player` assets,
 * validated local/allowlisted artwork, and cached standalone motion files are served from
 * the same virtual origin (`https://recap.openfy.local`). External origins return `403`.
 */
internal class RecapWebAssetHandler(
    private val context: Context,
    baseHttpClient: OkHttpClient,
    private val audioProvider: (String) -> java.io.InputStream? = { null },
    private val motionFileProvider: (String) -> File? = { null },
) {
    private val http: OkHttpClient = baseHttpClient.newBuilder()
        .followRedirects(false)
        .followSslRedirects(false)
        .build()

    private val allowedArtworkRoots: List<File> by lazy {
        listOfNotNull(
            runCatching { File(context.filesDir, "artwork").canonicalFile }.getOrNull(),
            runCatching { File(context.cacheDir, "artwork").canonicalFile }.getOrNull(),
        )
    }

    private val allowedMotionRoots: List<File> by lazy {
        listOfNotNull(
            runCatching { File(context.cacheDir, "motion-video").canonicalFile }.getOrNull(),
            runCatching { File(context.filesDir, "motion").canonicalFile }.getOrNull(),
        )
    }

    fun resolveMotionUrl(trackKey: String?): String? {
        val key = trackKey?.takeIf(String::isNotBlank) ?: return null
        val file = resolveMotionFile(key) ?: return null
        if (!file.isFile || !file.canRead()) return null
        val encoded = URLEncoder.encode(key, StandardCharsets.UTF_8.name())
        return "$RECAP_VIRTUAL_ORIGIN/motion?key=$encoded"
    }

    fun resolveMotionFile(key: String): File? {
        if (!isSafeMotionKey(key)) return null
        val candidate = runCatching { motionFileProvider(key)?.canonicalFile }.getOrNull() ?: return null
        if (!candidate.isFile || !candidate.canRead()) return null
        val insideRoot = allowedMotionRoots.any { root -> candidate.toPath().startsWith(root.toPath()) }
        if (!insideRoot) return null
        return candidate.takeIf { motionMimeForFile(it) != null }
    }

    fun shouldInterceptRequest(request: WebResourceRequest): WebResourceResponse {
        val uri = request.url ?: return errorResponse(400, "Bad Request")
        if (!isVirtualOrigin(uri)) {
            return errorResponse(403, "Forbidden")
        }
        if (request.method != null && !request.method.equals("GET", ignoreCase = true) && !request.method.equals("HEAD", ignoreCase = true)) {
            return errorResponse(405, "Method Not Allowed")
        }

        val path = uri.path ?: "/"
        return when {
            path == "/" || path == "/index.html" -> serveAsset("recap-player/index.html", "text/html", "utf-8")
            path == "/recap-player.js" -> serveAsset("recap-player/recap-player.js", "application/javascript", "utf-8")
            path == "/recap-player.css" -> serveAsset("recap-player/recap-player.css", "text/css", "utf-8")
            path.startsWith("/fonts/") -> serveFont(path.removePrefix("/fonts/"))
            path == "/audio" -> {
                val input = runCatching { audioProvider(uri.getQueryParameter("key").orEmpty()) }.getOrNull()
                    ?: return errorResponse(404, "Not Found")
                WebResourceResponse("application/octet-stream", null, 200, "OK", baseHeaders("no-store"), input)
            }
            path == "/artwork" -> serveArtwork(uri)
            path == "/motion" -> serveMotion(uri)
            else -> errorResponse(404, "Not Found")
        }
    }

    private fun isVirtualOrigin(uri: Uri): Boolean {
        val scheme = uri.scheme?.lowercase(Locale.ROOT) ?: return false
        val host = uri.host?.lowercase(Locale.ROOT) ?: return false
        val port = uri.port
        return scheme == "https" && host == VIRTUAL_HOST && (port == -1 || port == 443)
    }

    private fun serveAsset(assetPath: String, mime: String, encoding: String?): WebResourceResponse {
        return try {
            val stream = context.assets.open(assetPath)
            WebResourceResponse(
                mime,
                encoding,
                200,
                "OK",
                baseHeaders("private, max-age=3600"),
                stream,
            )
        } catch (_: Exception) {
            errorResponse(404, "Not Found")
        }
    }

    private fun serveFont(name: String): WebResourceResponse {
        if (!isSafeFontName(name)) {
            return errorResponse(403, "Forbidden")
        }
        val mime = when (name.substringAfterLast('.', "").lowercase(Locale.ROOT)) {
            "ttf" -> "font/ttf"
            "woff2" -> "font/woff2"
            "woff" -> "font/woff"
            "otf" -> "font/otf"
            else -> return errorResponse(404, "Not Found")
        }
        return serveAsset("recap-player/fonts/$name", mime, null)
    }

    private fun serveArtwork(uri: Uri): WebResourceResponse {
        val rawSrc = uri.getQueryParameter("src")?.trim().orEmpty()
        if (rawSrc.isEmpty() || rawSrc.contains('\u0000')) {
            return errorResponse(404, "Not Found")
        }
        val requestedSize = uri.getQueryParameter("size")?.toIntOrNull()?.let(::normalizeArtworkSize) ?: 512

        return when {
            rawSrc.startsWith("file://", ignoreCase = true) || rawSrc.startsWith("/") -> {
                if (rawSrc.startsWith("//") || rawSrc.startsWith("/api/artwork/")) {
                    errorResponse(404, "Not Found")
                } else {
                    serveLocalArtwork(rawSrc)
                }
            }

            rawSrc.startsWith("https://", ignoreCase = true) -> serveRemoteArtwork(rawSrc, requestedSize)
            else -> errorResponse(403, "Forbidden")
        }
    }

    private fun serveLocalArtwork(rawSrc: String): WebResourceResponse {
        val filePath = if (rawSrc.startsWith("file://", ignoreCase = true)) {
            val parsed = runCatching { URI(rawSrc) }.getOrNull() ?: return errorResponse(403, "Forbidden")
            if (!parsed.host.isNullOrEmpty() || parsed.path.isNullOrEmpty()) return errorResponse(403, "Forbidden")
            parsed.path
        } else {
            rawSrc
        }
        if (filePath.contains('\u0000')) return errorResponse(403, "Forbidden")

        val canonical = runCatching { File(filePath).canonicalFile }.getOrNull() ?: return errorResponse(403, "Forbidden")
        val insideRoot = allowedArtworkRoots.any { root -> canonical.toPath().startsWith(root.toPath()) }
        if (!insideRoot) return errorResponse(403, "Forbidden")
        if (!canonical.isFile || !canonical.canRead()) return errorResponse(404, "Not Found")
        val length = canonical.length()
        if (length <= 0L || length > MAX_ARTWORK_BYTES) return errorResponse(404, "Not Found")

        val bytes = runCatching {
            canonical.inputStream().use { it.readBounded(MAX_ARTWORK_BYTES) }
        }.getOrNull() ?: return errorResponse(404, "Not Found")
        val mime = sniffImageMime(bytes) ?: imageMimeForExtension(canonical.extension) ?: return errorResponse(415, "Unsupported Media Type")
        return WebResourceResponse(
            mime,
            null,
            200,
            "OK",
            baseHeaders("private, max-age=3600"),
            ByteArrayInputStream(bytes),
        )
    }

    private fun serveRemoteArtwork(rawSrc: String, size: Int): WebResourceResponse {
        val initial = rawSrc.toHttpUrlOrNull() ?: return errorResponse(403, "Forbidden")
        if (!isAllowedArtworkUrl(initial)) return errorResponse(403, "Forbidden")

        val sized = ArtworkUrls.sized(rawSrc, size) ?: rawSrc
        val candidates = listOfNotNull(sized, ArtworkUrls.fallback(sized), rawSrc).distinct()

        for (candidate in candidates) {
            val url = candidate.toHttpUrlOrNull() ?: continue
            if (!isAllowedArtworkUrl(url)) continue
            val payload = fetchAllowlistedImage(url) ?: continue
            return WebResourceResponse(
                payload.mime,
                null,
                200,
                "OK",
                baseHeaders("private, max-age=3600"),
                ByteArrayInputStream(payload.bytes),
            )
        }
        return errorResponse(404, "Not Found")
    }

    private data class ImagePayload(val bytes: ByteArray, val mime: String)

    private fun fetchAllowlistedImage(startUrl: HttpUrl): ImagePayload? {
        var current = startUrl
        repeat(MAX_REDIRECTS + 1) {
            if (!isAllowedArtworkUrl(current)) return null
            val request = Request.Builder().url(current).get().build()
            val outcome = runCatching {
                http.newCall(request).execute().use { response ->
                    if (response.isRedirect) {
                        val location = response.header("Location") ?: return@use RedirectResult.Abort
                        val next = current.resolve(location) ?: return@use RedirectResult.Abort
                        if (!isAllowedArtworkUrl(next)) return@use RedirectResult.Abort
                        return@use RedirectResult.Next(next)
                    }
                    if (!response.isSuccessful) return@use RedirectResult.Abort
                    val body = response.body ?: return@use RedirectResult.Abort
                    val bytes = body.byteStream().use { it.readBounded(MAX_ARTWORK_BYTES) }
                    if (bytes.isEmpty()) return@use RedirectResult.Abort
                    val headerMime = response.header("Content-Type")
                        ?.substringBefore(';')
                        ?.trim()
                        ?.lowercase(Locale.ROOT)
                        ?.takeIf { it.startsWith("image/") }
                    val mime = sniffImageMime(bytes) ?: headerMime ?: return@use RedirectResult.Abort
                    RedirectResult.Done(ImagePayload(bytes, mime))
                }
            }.getOrNull() ?: return null

            when (outcome) {
                is RedirectResult.Done -> return outcome.payload
                is RedirectResult.Next -> current = outcome.url
                RedirectResult.Abort -> return null
            }
        }
        return null
    }

    private sealed interface RedirectResult {
        data class Done(val payload: ImagePayload) : RedirectResult
        data class Next(val url: HttpUrl) : RedirectResult
        data object Abort : RedirectResult
    }

    private fun serveMotion(uri: Uri): WebResourceResponse {
        val key = uri.getQueryParameter("key")?.trim().orEmpty()
        // MotionRepository caches Apple Music HLS streams inside Media3 SimpleCache rather than
        // standalone MP4 files, so only validated single cached media files are served here.
        val file = resolveMotionFile(key) ?: return errorResponse(404, "Not Found")
        val mime = motionMimeForFile(file) ?: return errorResponse(404, "Not Found")
        val stream = runCatching { file.inputStream() }.getOrNull() ?: return errorResponse(404, "Not Found")
        val headers = baseHeaders("private, max-age=600").toMutableMap().apply {
            put("Accept-Ranges", "none")
        }
        return WebResourceResponse(mime, null, 200, "OK", headers, stream)
    }

    private fun baseHeaders(cacheControl: String): Map<String, String> = mapOf(
        "Cache-Control" to cacheControl,
        "X-Content-Type-Options" to "nosniff",
    )

    private fun errorResponse(status: Int, reason: String): WebResourceResponse =
        WebResourceResponse(
            "text/plain",
            "utf-8",
            status,
            reason,
            baseHeaders("no-store"),
            ByteArrayInputStream(ByteArray(0)),
        )

    companion object {
        private const val VIRTUAL_HOST = "recap.openfy.local"
        private const val MAX_ARTWORK_BYTES = 8 * 1024 * 1024
        private const val MAX_REDIRECTS = 3
        private val ALLOWED_ARTWORK_DOMAINS = listOf("ytimg.com", "googleusercontent.com", "ggpht.com")
        private val SAFE_FONT_NAME = Regex("^[A-Za-z0-9._\\[\\]-]+$")

        internal fun isSafeFontName(name: String): Boolean =
            name.isNotEmpty() &&
                !name.contains("..") &&
                !name.contains('/') &&
                !name.contains('\\') &&
                !name.contains('\u0000') &&
                SAFE_FONT_NAME.matches(name)

        internal fun isSafeMotionKey(key: String): Boolean =
            key.isNotEmpty() &&
                key.length <= 256 &&
                !key.contains("..") &&
                !key.contains('/') &&
                !key.contains('\\') &&
                !key.contains('\u0000')

        internal fun isAllowedArtworkUrl(url: HttpUrl): Boolean {
            if (!url.isHttps || url.port != 443) return false
            if (url.username.isNotEmpty() || url.password.isNotEmpty()) return false
            val host = url.host.lowercase(Locale.ROOT)
            return ALLOWED_ARTWORK_DOMAINS.any { domain -> host == domain || host.endsWith(".$domain") }
        }

        private fun normalizeArtworkSize(px: Int): Int = when {
            px <= 128 -> 128
            px <= 512 -> 512
            else -> 1024
        }

        private fun imageMimeForExtension(ext: String): String? = when (ext.lowercase(Locale.ROOT)) {
            "jpg", "jpeg" -> "image/jpeg"
            "png" -> "image/png"
            "webp" -> "image/webp"
            "gif" -> "image/gif"
            else -> null
        }

        private fun motionMimeForFile(file: File): String? = when (file.extension.lowercase(Locale.ROOT)) {
            "mp4" -> "video/mp4"
            "webm" -> "video/webm"
            "m3u8" -> "application/vnd.apple.mpegurl"
            else -> null
        }

        private fun sniffImageMime(bytes: ByteArray): String? {
            if (bytes.size >= 3 &&
                bytes[0] == 0xFF.toByte() &&
                bytes[1] == 0xD8.toByte() &&
                bytes[2] == 0xFF.toByte()
            ) return "image/jpeg"
            if (bytes.size >= 8 &&
                bytes[0] == 0x89.toByte() &&
                bytes[1] == 0x50.toByte() &&
                bytes[2] == 0x4E.toByte() &&
                bytes[3] == 0x47.toByte() &&
                bytes[4] == 0x0D.toByte() &&
                bytes[5] == 0x0A.toByte() &&
                bytes[6] == 0x1A.toByte() &&
                bytes[7] == 0x0A.toByte()
            ) return "image/png"
            if (bytes.size >= 12 &&
                bytes[0] == 'R'.code.toByte() &&
                bytes[1] == 'I'.code.toByte() &&
                bytes[2] == 'F'.code.toByte() &&
                bytes[3] == 'F'.code.toByte() &&
                bytes[8] == 'W'.code.toByte() &&
                bytes[9] == 'E'.code.toByte() &&
                bytes[10] == 'B'.code.toByte() &&
                bytes[11] == 'P'.code.toByte()
            ) return "image/webp"
            if (bytes.size >= 6 &&
                bytes[0] == 'G'.code.toByte() &&
                bytes[1] == 'I'.code.toByte() &&
                bytes[2] == 'F'.code.toByte() &&
                bytes[3] == '8'.code.toByte()
            ) return "image/gif"
            return null
        }
    }
}

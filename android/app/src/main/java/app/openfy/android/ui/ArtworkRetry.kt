package app.openfy.android.ui

import coil3.network.HttpException
import java.io.FileNotFoundException
import java.io.IOException
import javax.net.ssl.SSLException

/** Retry temporary network failures on the visible rendition only. */
internal fun artworkRetryDelay(request: String, failure: Throwable, attempt: Int): Long? {
    if (!request.startsWith("https://")) return null
    val transient = when (failure) {
        is HttpException -> when (failure.response.code) {
            408, 500, 502, 503, 504 -> true
            else -> false
        }
        is FileNotFoundException, is SSLException -> false
        is IOException -> true
        else -> false
    }
    if (!transient) return null
    return when (attempt) {
        0 -> 1_000L
        1 -> 3_000L
        else -> null
    }
}

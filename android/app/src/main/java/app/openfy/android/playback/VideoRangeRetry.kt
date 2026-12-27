package app.openfy.android.playback

/** One budget per original range, even when a retry delivers a few bytes. */
internal class VideoRangeRetry {
    data class Attempt(val renew: Boolean, val waitMs: Long)
    private var attempts = 0
    var renewed = false
        private set

    fun markRenewed() { renewed = true }

    fun next(status: Int?): Attempt? {
        val expired = status == 401 || status == 403 || status == 410
        if (attempts >= 4 || (expired && renewed)) return null
        if (status != null && !expired && status != 408 && status !in 500..599) return null
        val wait = if (expired) 0L else 50L shl attempts
        attempts++
        return Attempt(!renewed && (expired || attempts >= 2), wait)
    }
}

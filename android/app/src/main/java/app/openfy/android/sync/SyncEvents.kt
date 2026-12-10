package app.openfy.android.sync

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException

class SyncEvents(private val baseHttp: OkHttpClient) {
    suspend fun listen(
        host: String,
        port: Int,
        pin: String,
        token: String,
        onConnectedChanged: (Boolean) -> Unit,
        onSyncAvailable: () -> Unit,
        onUnauthorized: () -> Unit,
        onPinMismatch: () -> Unit,
    ) {
        var backoffMs = INITIAL_BACKOFF_MS
        while (true) {
            currentCoroutineContext().ensureActive()
            val tls = runCatching { PinnedTls.pinnedClient(baseHttp, pin, connectTimeoutSeconds = 10, readTimeoutSeconds = SSE_READ_TIMEOUT_SECONDS) }
                .getOrElse {
                    onConnectedChanged(false)
                    return
                }
            var activeCall: Call? = null
            var shouldStop = false
            try {
                withContext(Dispatchers.IO) {
                    val request = Request.Builder()
                        .url("https://$host:$port$PATH_EVENTS")
                        .header("Authorization", "Bearer $token")
                        .header("Accept", "text/event-stream")
                        .get()
                        .build()
                    val call = tls.client.newCall(request)
                    activeCall = call
                    call.execute().use { response ->
                        if (response.code == 401) {
                            onConnectedChanged(false)
                            onUnauthorized()
                            shouldStop = true
                            return@withContext
                        }
                        if (!response.isSuccessful) {
                            throw IOException("SSE failed with HTTP ${response.code}")
                        }
                        backoffMs = INITIAL_BACKOFF_MS
                        onConnectedChanged(true)
                        val source = response.body?.source() ?: throw IOException("Empty SSE body")
                        var eventName: String? = null
                        val dataLines = ArrayList<String>(4)
                        while (true) {
                            currentCoroutineContext().ensureActive()
                            val line = source.readUtf8Line() ?: break
                            if (line.isEmpty()) {
                                if (dataLines.isNotEmpty()) {
                                    val data = dataLines.joinToString("\n")
                                    if (isSyncAvailableEvent(eventName, data)) {
                                        onSyncAvailable()
                                    }
                                }
                                eventName = null
                                dataLines.clear()
                            } else if (line.startsWith(':')) {
                                // Keep-alive comment (e.g. ": ping")
                            } else if (line.startsWith("event:")) {
                                eventName = line.substring(6).trim()
                            } else if (line.startsWith("data:")) {
                                dataLines.add(line.substring(5).trimStart())
                            }
                        }
                    }
                }
                onConnectedChanged(false)
                if (shouldStop) return
            } catch (error: CancellationException) {
                activeCall?.cancel()
                onConnectedChanged(false)
                throw error
            } catch (error: Exception) {
                activeCall?.cancel()
                onConnectedChanged(false)
                if (tls.isPinMismatch(error)) {
                    onPinMismatch()
                    return
                }
            } finally {
                activeCall = null
            }

            delay(backoffMs)
            backoffMs = (backoffMs * 2).coerceAtMost(MAX_BACKOFF_MS)
        }
    }

    companion object {
        // The server pings every 25 s; silence beyond this means a half-open connection.
        private const val SSE_READ_TIMEOUT_SECONDS = 60L
        private const val INITIAL_BACKOFF_MS = 1_000L
        private const val MAX_BACKOFF_MS = 60_000L

        internal fun isSyncAvailableEvent(eventName: String?, data: String): Boolean {
            if (eventName == "syncAvailable") return true
            val obj = runCatching { Json.parseToJsonElement(data) as? JsonObject }.getOrNull() ?: return false
            return (obj["type"] as? JsonPrimitive)?.contentOrNull == "syncAvailable"
        }
    }
}

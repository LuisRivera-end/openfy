package app.openfy.android.recognize

import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import app.openfy.android.BuildConfig
import app.openfy.android.preferences
import app.openfy.android.OpenfyApplication
import java.io.IOException
import java.util.TimeZone
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.*
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody

internal object RecognitionClient {
    private val installation = stringPreferencesKey("recognition.installation")
    private val client = OkHttpClient.Builder()
        .followRedirects(false).followSslRedirects(false).retryOnConnectionFailure(false)
        .callTimeout(10, TimeUnit.SECONDS).build()

    suspend fun identify(app: OpenfyApplication, samples: ShortArray): IdentifiedTrack? = withContext(Dispatchers.Default) {
        val prefs = app.preferences.edit {
            if (it[installation] == null) it[installation] = UUID.randomUUID().toString()
        }
        val id = UUID.fromString(prefs[installation])
        val uri = Fingerprint.create(samples) ?: throw MicrophoneError()
        val payload = signatureRequest(uri, samples.size, System.currentTimeMillis(), TimeZone.getDefault().id)
        val request = Request.Builder().url(endpoint(id))
            .header("User-Agent", "Openfy/${BuildConfig.VERSION_NAME} (Android)")
            .post(payload.toString().toRequestBody("application/json".toMediaType())).build()
        ensureActive()
        suspendCancellableCoroutine { continuation ->
            val call = client.newCall(request)
            continuation.invokeOnCancellation { call.cancel() }
            call.enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) { continuation.resumeWithException(e) }
                override fun onResponse(call: Call, response: Response) {
                    val result = runCatching {
                        response.use {
                            if (it.code == 429) throw ServiceLimit()
                            check(it.code == 200)
                            val source = checkNotNull(it.body).source()
                            check(!source.request(1_048_577L))
                            parseIdentification(source.readUtf8())
                        }
                    }
                    continuation.resumeWith(result)
                }
            })
        }
    }
}

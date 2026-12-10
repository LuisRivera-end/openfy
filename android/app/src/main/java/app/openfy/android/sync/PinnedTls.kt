package app.openfy.android.sync

import okhttp3.ConnectionSpec
import okhttp3.OkHttpClient
import java.security.SecureRandom
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import javax.net.ssl.HostnameVerifier
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager

class PinMismatchException(
    val expectedPin: String,
    val actualPin: String,
) : CertificateException("TLS certificate pin mismatch")

class PinnedTlsHandle(
    val client: OkHttpClient,
    private val observedPinRef: AtomicReference<String?>,
    private val mismatchRef: AtomicReference<PinMismatchException?>,
) {
    val observedPin: String?
        get() = observedPinRef.get()

    fun resetVerificationState() {
        mismatchRef.set(null)
    }

    fun isPinMismatch(error: Throwable): Boolean {
        if (mismatchRef.get() != null) return true
        var current: Throwable? = error
        while (current != null) {
            if (current is PinMismatchException) return true
            current = current.cause
        }
        return false
    }
}

object PinnedTls {
    private data class CacheKey(val base: OkHttpClient, val pin: String, val connect: Long, val read: Long)

    private val cache = ConcurrentHashMap<CacheKey, PinnedTlsHandle>()

    /**
     * Returns a cached handle per pin and timeouts, so connections and the SSL context are reused.
     * Callers reset the verification state before a new logical request.
     */
    fun pinnedClient(
        base: OkHttpClient,
        expectedPin: String,
        connectTimeoutSeconds: Long = 15,
        readTimeoutSeconds: Long = 15,
    ): PinnedTlsHandle {
        require(isValidSpkiPin(expectedPin)) { "Invalid SPKI pin" }
        if (cache.size >= MAX_CACHED_CLIENTS) cache.clear()
        val handle = cache.getOrPut(CacheKey(base, expectedPin, connectTimeoutSeconds, readTimeoutSeconds)) {
            buildClient(
                base = base,
                expectedPin = expectedPin,
                connectTimeoutSeconds = connectTimeoutSeconds,
                readTimeoutSeconds = readTimeoutSeconds,
            )
        }
        handle.resetVerificationState()
        return handle
    }

    /** Trust-on-first-use TLS client used exclusively during initial code/manual pairing. */
    fun tofuClient(
        base: OkHttpClient,
        connectTimeoutSeconds: Long = 15,
        readTimeoutSeconds: Long = 15,
    ): PinnedTlsHandle = buildClient(
        base = base,
        expectedPin = null,
        connectTimeoutSeconds = connectTimeoutSeconds,
        readTimeoutSeconds = readTimeoutSeconds,
    )

    private const val MAX_CACHED_CLIENTS = 8

    private fun buildClient(
        base: OkHttpClient,
        expectedPin: String?,
        connectTimeoutSeconds: Long,
        readTimeoutSeconds: Long,
    ): PinnedTlsHandle {
        val observedPinRef = AtomicReference<String?>(null)
        val mismatchRef = AtomicReference<PinMismatchException?>(null)

        val trustManager = object : X509TrustManager {
            override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {
                throw CertificateException("Client certificates are not supported")
            }

            override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
                val leaf = chain?.firstOrNull()
                    ?: throw CertificateException("Server presented an empty certificate chain")
                val actualPin = spkiPin(leaf)
                if (expectedPin != null) {
                    if (actualPin != expectedPin) {
                        val ex = PinMismatchException(expectedPin, actualPin)
                        mismatchRef.set(ex)
                        throw ex
                    }
                    observedPinRef.set(actualPin)
                } else {
                    observedPinRef.set(actualPin)
                }
            }

            override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
        }

        val sslContext = SSLContext.getInstance("TLS").apply {
            init(null, arrayOf(trustManager), SecureRandom())
        }

        val hostnameVerifier = HostnameVerifier { _, session ->
            val leaf = runCatching { session.peerCertificates.firstOrNull() as? X509Certificate }.getOrNull()
                ?: return@HostnameVerifier false
            val actualPin = spkiPin(leaf)
            val targetPin = expectedPin ?: observedPinRef.get() ?: return@HostnameVerifier false
            val matched = actualPin == targetPin
            if (!matched && expectedPin != null) {
                mismatchRef.compareAndSet(null, PinMismatchException(expectedPin, actualPin))
            }
            matched
        }

        val client = base.newBuilder()
            .followRedirects(false)
            .followSslRedirects(false)
            .connectionSpecs(listOf(ConnectionSpec.MODERN_TLS)) // TLS 1.3 and 1.2 only
            .connectTimeout(connectTimeoutSeconds, TimeUnit.SECONDS)
            .readTimeout(readTimeoutSeconds, TimeUnit.SECONDS)
            .sslSocketFactory(sslContext.socketFactory, trustManager)
            .hostnameVerifier(hostnameVerifier)
            .build()

        return PinnedTlsHandle(
            client = client,
            observedPinRef = observedPinRef,
            mismatchRef = mismatchRef,
        )
    }
}

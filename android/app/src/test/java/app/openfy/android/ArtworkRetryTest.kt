package app.openfy.android

import app.openfy.android.ui.artworkRetryDelay
import coil3.network.HttpException
import coil3.network.NetworkResponse
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import javax.net.ssl.SSLHandshakeException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ArtworkRetryTest {
    private val image = "https://lh3.googleusercontent.com/artist=w512-h512"

    @Test fun retriesOfflineCacheMissesAndTransientFailuresTwice() {
        for (error in listOf(UnknownHostException(), SocketTimeoutException(),
            HttpException(NetworkResponse(code = 504)), HttpException(NetworkResponse(code = 503)))) {
            assertEquals(1_000L, artworkRetryDelay(image, error, 0))
            assertEquals(3_000L, artworkRetryDelay(image, error, 1))
            assertNull(artworkRetryDelay(image, error, 2))
        }
    }

    @Test fun avoidsLocalPermanentAndRateLimitedRequests() {
        assertNull(artworkRetryDelay("/local/cover.jpg", SocketTimeoutException(), 0))
        assertNull(artworkRetryDelay(image, SSLHandshakeException("certificate"), 0))
        assertNull(artworkRetryDelay(image, IllegalArgumentException("bad image"), 0))
        for (code in listOf(403, 404, 429)) {
            assertNull(artworkRetryDelay(image, HttpException(NetworkResponse(code = code)), 0))
        }
    }
}

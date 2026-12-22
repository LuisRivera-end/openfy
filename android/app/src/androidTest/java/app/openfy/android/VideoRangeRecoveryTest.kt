package app.openfy.android

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener
import app.openfy.android.playback.YouTubeVideoDataSource
import app.openfy.android.playback.buildVideoUriString
import app.openfy.android.provider.YouTubeRuntime
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.IOException

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class VideoRangeRecoveryTest {
    @Test fun truncatedReadsResumeAtTheNextByteWithoutChangingTheRangeEnd() {
        val provider = YouTubeRuntime("void 0", """
            globalThis.openfy = {
              resolveVideo: async ({renew}) => ({
                url: renew ? 'https://fixture.invalid/fresh' : 'https://fixture.invalid/original',
                mime: 'video/mp4', height: 1080, bytes: 128, expires: 9999999999999, resource: 'same'
              })
            }
        """.trimIndent())
        val requests = mutableListOf<Triple<Long, Long, String?>>()
        var closed = 0
        val source = YouTubeVideoDataSource(provider, DataSource.Factory {
            object : DataSource {
                var pos = 0L
                var sent = false
                override fun addTransferListener(transferListener: TransferListener) = Unit
                override fun getUri(): Uri? = null
                override fun open(dataSpec: DataSpec): Long {
                    pos = dataSpec.position
                    requests += Triple(pos, dataSpec.length, dataSpec.uri.lastPathSegment)
                    return dataSpec.length
                }
                override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                    if (sent && requests.size == 1) return C.RESULT_END_OF_INPUT
                    if (sent && requests.size == 2) throw IOException("Connection reset")
                    val count = minOf(length, 9)
                    repeat(count) { buffer[offset + it] = (pos++).toByte() }
                    sent = true
                    return count
                }
                override fun close() { closed++ }
            }
        })
        try {
            val uri = buildVideoUriString("abcdefghijk")
            assertEquals(48L, source.open(DataSpec.Builder().setUri(uri).setPosition(20).setLength(48).build()))
            val data = ByteArray(48)
            var offset = 0
            while (offset < data.size) {
                val count = source.read(data, offset, data.size - offset)
                check(count > 0)
                offset += count
            }
            assertEquals(C.RESULT_END_OF_INPUT, source.read(data, 0, 1))
            assertArrayEquals(ByteArray(48) { (20 + it).toByte() }, data)
            assertEquals(listOf(Triple(20L, 48L, "original"), Triple(29L, 39L, "original"),
                Triple(38L, 30L, "fresh")), requests)
        } finally {
            source.close()
            runBlocking { provider.close() }
        }
        assertEquals(3, closed)
    }
}

package app.openfy.android.playback

import android.media.MediaDataSource
import android.net.Uri
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import java.io.IOException

/**
 * Ranged, in-memory view of a YouTube song for `MediaExtractor`. Reads the explicit download when it exists and
 * never writes to disk; [allowed] stops the traffic when the network changes or the analysis is cancelled.
 */
@androidx.annotation.OptIn(UnstableApi::class)
internal class StreamMixSource(
    private val factory: DataSource.Factory,
    videoId: String,
    private val allowed: () -> Boolean,
) : MediaDataSource() {
    private val uri = Uri.parse("openfy://youtube/$videoId")
    private val key = "youtube:$videoId"
    private val chunks = HashMap<Long, ByteArray>()
    private var downloaded = 0
    private val total: Long by lazy {
        val source = factory.createDataSource()
        try {
            source.open(DataSpec.Builder().setUri(uri).setKey(key).build())
        } finally {
            source.close()
        }
    }

    override fun getSize(): Long = total

    @Synchronized
    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
        if (position >= total) return -1
        val index = position / CHUNK_BYTES
        val chunk = chunks.getOrPut(index) { load(index * CHUNK_BYTES) }
        val from = (position - index * CHUNK_BYTES).toInt()
        val count = minOf(size, chunk.size - from)
        System.arraycopy(chunk, from, buffer, offset, count)
        return count
    }

    private fun load(start: Long): ByteArray {
        if (!allowed()) throw IOException("Analysis stopped")
        val bytes = ByteArray(minOf(CHUNK_BYTES.toLong(), total - start).toInt())
        downloaded += bytes.size
        if (downloaded > MAX_COMPRESSED_BYTES) throw IOException("Analysis over its memory limit")
        val source = factory.createDataSource()
        try {
            source.open(DataSpec.Builder().setUri(uri).setKey(key).setPosition(start).setLength(bytes.size.toLong()).build())
            var filled = 0
            while (filled < bytes.size) {
                if (!allowed()) throw IOException("Analysis stopped")
                val read = source.read(bytes, filled, bytes.size - filled)
                if (read == C.RESULT_END_OF_INPUT) throw IOException("Incomplete audio")
                filled += read
            }
        } finally {
            source.close()
        }
        return bytes
    }

    @Synchronized
    override fun close() = chunks.clear()

    private companion object {
        const val CHUNK_BYTES = 256 * 1024
        const val MAX_COMPRESSED_BYTES = 8 * 1024 * 1024
    }
}

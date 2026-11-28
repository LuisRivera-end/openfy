package app.openfy.android.playback

import java.io.File
import java.io.RandomAccessFile
import java.nio.charset.Charset

/** Track ReplayGain read from a file's tags: gain in dB (relative to -18 LUFS) and linear sample peak. */
data class ReplayGain(val trackGainDb: Double?, val trackPeak: Double?) {
    val hasGain get() = trackGainDb != null && trackGainDb.isFinite()
}

/**
 * Minimal readers for the three tag families the importer accepts: ID3v2 TXXX frames (MP3), Vorbis comments (FLAC) and iTunes
 * freeform atoms (M4A/AAC in MP4). Nothing here throws on damaged files: any problem simply means "no ReplayGain".
 */
object ReplayGainTags {
    private const val GAIN = "REPLAYGAIN_TRACK_GAIN"
    private const val PEAK = "REPLAYGAIN_TRACK_PEAK"
    private const val MAX_TAG_BYTES = 8 * 1024 * 1024

    fun read(file: File): ReplayGain? = try {
        RandomAccessFile(file, "r").use { raf ->
            val head = ByteArray(10).also { raf.seek(0); raf.readFully(it, 0, minOf(10L, raf.length()).toInt()) }
            when {
                head.startsWith("ID3") -> id3(raf, head)
                head.startsWith("fLaC") -> flac(raf)
                else -> mp4(raf) ?: run {
                    // AAC or MP3 with an ID3 tag appended after a leading frame is not supported; a plain ADTS file has no tags.
                    null
                }
            }
        }
    } catch (_: Exception) { null }

    /** Builds the result from a bag of (name, value) pairs; names are matched case-insensitively. */
    internal fun fromPairs(pairs: List<Pair<String, String>>): ReplayGain? {
        var gain: Double? = null
        var peak: Double? = null
        for ((name, value) in pairs) {
            when (name.trim().uppercase()) {
                GAIN -> if (gain == null) gain = parseNumber(value)
                PEAK -> if (peak == null) peak = parseNumber(value)
            }
        }
        return if (gain == null) null else ReplayGain(gain, peak?.takeIf { it > 0 })
    }

    private val number = Regex("[-+]?\\d+(?:[.,]\\d+)?")
    internal fun parseNumber(text: String): Double? =
        number.find(text)?.value?.replace(',', '.')?.toDoubleOrNull()?.takeIf { it.isFinite() }

    // ---- ID3v2 ----

    private fun id3(raf: RandomAccessFile, head: ByteArray): ReplayGain? {
        val size = synchsafe(head, 6)
        if (size <= 0 || size > MAX_TAG_BYTES) return null
        val body = ByteArray(size)
        raf.seek(10)
        raf.readFully(body, 0, minOf(size.toLong(), raf.length() - 10).toInt())
        return fromPairs(id3Frames(head[3].toInt(), head[5].toInt(), body))
    }

    /** TXXX / TXX frames of an ID3v2 tag body as (description, value) pairs. */
    internal fun id3Frames(major: Int, flags: Int, body: ByteArray): List<Pair<String, String>> {
        val result = ArrayList<Pair<String, String>>()
        var position = 0
        if (major >= 3 && flags and 0x40 != 0 && body.size >= 4) {
            position = if (major == 3) 4 + int32(body, 0) else synchsafe(body, 0)
        }
        val idLength = if (major == 2) 3 else 4
        val headerLength = if (major == 2) 6 else 10
        while (position + headerLength <= body.size) {
            if (body[position].toInt() == 0) break
            val id = String(body, position, idLength, Charsets.ISO_8859_1)
            val frameSize = when (major) {
                2 -> (body[position + 3].toInt() and 0xFF shl 16) or (body[position + 4].toInt() and 0xFF shl 8) or (body[position + 5].toInt() and 0xFF)
                3 -> int32(body, position + 4)
                else -> synchsafe(body, position + 4)
            }
            val start = position + headerLength
            if (frameSize < 0 || start + frameSize > body.size) break
            if (id == "TXXX" || id == "TXX") text(body, start, frameSize)?.let { result += it }
            position = start + frameSize
        }
        return result
    }

    private fun text(body: ByteArray, start: Int, length: Int): Pair<String, String>? {
        if (length < 2) return null
        val encoding = body[start].toInt()
        val charset: Charset = when (encoding) { 1 -> Charsets.UTF_16; 2 -> Charsets.UTF_16BE; 3 -> Charsets.UTF_8; else -> Charsets.ISO_8859_1 }
        val wide = encoding == 1 || encoding == 2
        var end = start + 1
        val limit = start + length
        while (end < limit) {
            if (wide) { if (end + 1 < limit && body[end].toInt() == 0 && body[end + 1].toInt() == 0 && (end - (start + 1)) % 2 == 0) break; end++ }
            else { if (body[end].toInt() == 0) break; end++ }
        }
        if (end >= limit) return null
        val description = String(body, start + 1, end - start - 1, charset)
        val valueStart = end + if (wide) 2 else 1
        if (valueStart > limit) return null
        val value = String(body, valueStart, limit - valueStart, charset).trimEnd('\u0000')
        return description.trimEnd('\u0000') to value
    }

    // ---- FLAC / Vorbis comments ----

    private fun flac(raf: RandomAccessFile): ReplayGain? {
        var position = 4L
        val header = ByteArray(4)
        while (position + 4 <= raf.length()) {
            raf.seek(position); raf.readFully(header)
            val last = header[0].toInt() and 0x80 != 0
            val type = header[0].toInt() and 0x7F
            val length = (header[1].toInt() and 0xFF shl 16) or (header[2].toInt() and 0xFF shl 8) or (header[3].toInt() and 0xFF)
            if (type == 4) {
                if (length > MAX_TAG_BYTES) return null
                val body = ByteArray(length).also { raf.readFully(it) }
                return fromPairs(vorbisComments(body))
            }
            if (last) break
            position += 4L + length
        }
        return null
    }

    /** KEY=value entries of a Vorbis comment block body (little-endian lengths). */
    internal fun vorbisComments(body: ByteArray): List<Pair<String, String>> {
        val result = ArrayList<Pair<String, String>>()
        var position = 0
        fun le32(): Int { val v = (body[position].toInt() and 0xFF) or (body[position + 1].toInt() and 0xFF shl 8) or (body[position + 2].toInt() and 0xFF shl 16) or (body[position + 3].toInt() and 0xFF shl 24); position += 4; return v }
        if (body.size < 8) return result
        val vendor = le32()
        if (vendor < 0 || position + vendor + 4 > body.size) return result
        position += vendor
        val count = le32()
        repeat(count) {
            if (position + 4 > body.size) return result
            val length = le32()
            if (length < 0 || position + length > body.size) return result
            val entry = String(body, position, length, Charsets.UTF_8)
            position += length
            val split = entry.indexOf('=')
            if (split > 0) result += entry.substring(0, split) to entry.substring(split + 1)
        }
        return result
    }

    // ---- MP4 / iTunes freeform atoms ----

    private fun mp4(raf: RandomAccessFile): ReplayGain? {
        var position = 0L
        val length = raf.length()
        val header = ByteArray(16)
        while (position + 8 <= length) {
            raf.seek(position)
            raf.readFully(header, 0, 8)
            var size = int32(header, 0).toLong() and 0xFFFFFFFFL
            val type = String(header, 4, 4, Charsets.ISO_8859_1)
            var headerSize = 8
            if (size == 1L) { raf.readFully(header, 8, 8); size = java.nio.ByteBuffer.wrap(header, 8, 8).long; headerSize = 16 }
            else if (size == 0L) size = length - position
            if (size < headerSize) return null
            if (type == "moov") {
                val bodySize = size - headerSize
                if (bodySize > MAX_TAG_BYTES * 4L) return null
                val body = ByteArray(bodySize.toInt()).also { raf.seek(position + headerSize); raf.readFully(it) }
                return fromPairs(mp4Freeform(body))
            }
            position += size
        }
        return null
    }

    /** (name, value) of every iTunes freeform atom found under moov/udta/meta/ilst. */
    internal fun mp4Freeform(moov: ByteArray): List<Pair<String, String>> {
        val result = ArrayList<Pair<String, String>>()
        fun children(start: Int, end: Int, visit: (type: String, bodyStart: Int, bodyEnd: Int) -> Unit) {
            var p = start
            while (p + 8 <= end) {
                val size = int32(moov, p)
                val type = String(moov, p + 4, 4, Charsets.ISO_8859_1)
                if (size < 8 || p + size > end) return
                visit(type, p + 8, p + size)
                p += size
            }
        }
        children(0, moov.size) { type, s, e ->
            if (type != "udta") return@children
            children(s, e) { t2, s2, e2 ->
                if (t2 != "meta") return@children
                // meta is a full box: four bytes of version and flags precede its children.
                children(s2 + 4, e2) { t3, s3, e3 ->
                    if (t3 != "ilst") return@children
                    children(s3, e3) { t4, s4, e4 ->
                        if (t4 != "----") return@children
                        var name: String? = null
                        var value: String? = null
                        children(s4, e4) { t5, s5, e5 ->
                            when (t5) {
                                "name" -> if (e5 - s5 > 4) name = String(moov, s5 + 4, e5 - s5 - 4, Charsets.UTF_8)
                                "data" -> if (e5 - s5 > 8) value = String(moov, s5 + 8, e5 - s5 - 8, Charsets.UTF_8)
                            }
                        }
                        if (name != null && value != null) result += name!! to value!!
                    }
                }
            }
        }
        return result
    }

    private fun ByteArray.startsWith(prefix: String): Boolean =
        size >= prefix.length && prefix.indices.all { this[it] == prefix[it].code.toByte() }
    private fun int32(b: ByteArray, o: Int) = (b[o].toInt() and 0xFF shl 24) or (b[o + 1].toInt() and 0xFF shl 16) or (b[o + 2].toInt() and 0xFF shl 8) or (b[o + 3].toInt() and 0xFF)
    private fun synchsafe(b: ByteArray, o: Int) = (b[o].toInt() and 0x7F shl 21) or (b[o + 1].toInt() and 0x7F shl 14) or (b[o + 2].toInt() and 0x7F shl 7) or (b[o + 3].toInt() and 0x7F)
}

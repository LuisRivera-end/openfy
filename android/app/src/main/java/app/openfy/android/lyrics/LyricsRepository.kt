package app.openfy.android.lyrics

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import app.openfy.android.BuildConfig
import app.openfy.android.OpenfyApplication
import app.openfy.android.data.LibraryDao
import app.openfy.android.data.LyricsRow
import app.openfy.android.data.Song
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.Call
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import java.io.File
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import kotlin.math.ceil
import kotlin.random.Random

object Lrc {
    private val stamp = Regex("\\[(\\d+):(\\d{2})(?:[.:](\\d{1,3}))?]")
    private val wordStamp = Regex("<(\\d+):(\\d{2})(?:[.:](\\d{1,3}))?>")
    private val spaces = Regex("\\s+")

    private fun seconds(match: MatchResult, offset: Double): Double =
        match.groupValues[1].toDouble() * 60 +
            match.groupValues[2].toDouble() +
            ("0." + match.groupValues[3]).toDouble() +
            offset

    private fun timedLine(time: Double, body: String, offset: Double): LyricsLine {
        val lineTime = time.coerceAtLeast(0.0)
        val tags = wordStamp.findAll(body).filter { (it.groupValues[2].toIntOrNull() ?: 99) < 60 }.toList()
        val clean = if (tags.isEmpty()) body.trim() else body.replace(wordStamp, "").replace(spaces, " ").trim()
        val fallback = LyricsLine(lineTime, clean)
        if (tags.isEmpty()) return fallback
        val fragments = mutableListOf<LyricsWord>()
        val lead = body.substring(0, tags.first().range.first)
        if (lead.isNotBlank()) fragments.add(LyricsWord(lineTime, lead))
        tags.forEachIndexed { index, tag ->
            val start = tag.range.last + 1
            val end = tags.getOrNull(index + 1)?.range?.first ?: body.length
            fragments.add(LyricsWord(seconds(tag, offset), body.substring(start, end)))
        }
        val timed = wordLine(fragments, lineTime)
        return if (timed != null && timed.text.replace(spaces, " ") == clean) timed else fallback
    }

    fun parse(text: String): List<LyricsLine> {
        val offset = Regex("\\[offset:\\s*([+-]?\\d+)\\s*]", RegexOption.IGNORE_CASE)
            .find(text)?.groupValues?.get(1)?.toDouble()?.div(1000.0) ?: 0.0
        val parsed = text.removePrefix("\uFEFF").lineSequence().flatMap { line ->
            val stamps = stamp.findAll(line).filter { (it.groupValues[2].toIntOrNull() ?: 99) < 60 }.toList()
            if (stamps.isEmpty()) return@flatMap emptySequence()
            val body = line.substring(stamps.last().range.last + 1)
            stamps.asSequence().map { match -> timedLine(seconds(match, offset), body, offset) }
        }.sortedBy { it.time }.toList()
        return checkWordTiming(parsed, allowLineEndOverlap = false)
    }
}

internal interface LyricsStore {
    suspend fun lyrics(id: String): LyricsRow?
    suspend fun putLyrics(row: LyricsRow)
}

private class RoomLyricsStore(private val dao: LibraryDao) : LyricsStore {
    override suspend fun lyrics(id: String): LyricsRow? = dao.lyrics(id)
    override suspend fun putLyrics(row: LyricsRow) = dao.putLyrics(row)
}

internal fun hasInternetConnection(context: Context): Boolean {
    val connectivity = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return false
    val network = connectivity.activeNetwork ?: return false
    val caps = connectivity.getNetworkCapabilities(network) ?: return false
    return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
}

private class LyricsUnavailableException(message: String) : IllegalStateException(message)

class LyricsRepository internal constructor(
    private val store: LyricsStore,
    private val http: Call.Factory,
    private val hasInternet: () -> Boolean,
    private val embeddedReader: (File) -> String? = EmbeddedLyrics::read,
    private val youtubeFallback: suspend (Song) -> String? = { null },
    private val now: () -> Long = System::currentTimeMillis,
    private val delayFn: suspend (Long) -> Unit = { delay(it) },
    private val jitter: () -> Double = { Random.nextDouble(0.0, 0.3) },
    private val lrclibBaseUrl: String = "https://lrclib.net/api/get",
    private val userAgent: String = "Openfy/${BuildConfig.VERSION_NAME} (https://github.com/LuisRivera-end/openfy)"
) {
    constructor(app: OpenfyApplication) : this(
        store = RoomLyricsStore(app.database.library()),
        http = app.http,
        hasInternet = { hasInternetConnection(app) },
        youtubeFallback = { song ->
            val fallback = app.provider.call("lyrics", buildJsonObject { put("id", song.id.removePrefix("youtube:")) })
            fallback["plainText"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() }
        }
    )

    private val inFlightMutex = Mutex()
    private val inFlight = mutableMapOf<String, Deferred<LyricsRow>>()
    private val lrcMutex = Mutex()
    private var lastLrcRequestAt = 0L
    private var blockedUntil = 0L

    suspend fun resolve(song: Song, refresh: Boolean = false): LyricsRow {
        if (!refresh) {
            val active = inFlightMutex.withLock { inFlight[song.id] }
            if (active != null) return active.await()
        }
        val deferred = CompletableDeferred<LyricsRow>()
        val registered = if (!refresh) {
            inFlightMutex.withLock {
                val existing = inFlight[song.id]
                if (existing != null) return existing.await()
                inFlight[song.id] = deferred
                true
            }
        } else false

        return try {
            val result = withContext(Dispatchers.IO) { resolveInternal(song, refresh) }
            if (registered) deferred.complete(result)
            result
        } catch (error: Throwable) {
            if (registered) deferred.completeExceptionally(error)
            throw error
        } finally {
            if (registered) {
                inFlightMutex.withLock {
                    if (inFlight[song.id] === deferred) inFlight.remove(song.id)
                }
            }
        }
    }

    private suspend fun resolveInternal(song: Song, refresh: Boolean): LyricsRow {
        val currentNow = now()
        val previous = store.lyrics(song.id)
        if (previous != null && !refresh) {
            if (!hasInternet() && previous.status != "error") return previous
            if (!needsRefresh(previous, song, currentNow)) return previous
        }

        val embedded = song.path?.let { embeddedReader(File(it)) }
        val embeddedLines = embedded?.let(Lrc::parse).orEmpty()
        if (embeddedLines.isNotEmpty()) {
            return store(song.id, "synced", embedded!!, embeddedLines, "embedded")
        }

        if (!hasInternet()) {
            if (isUseful(previous)) return previous!!
            if (embedded != null) return ephemeral(song.id, "plain", embedded, "embedded", format = 2)
            return errorRow(song.id)
        }

        return try {
            val response = fetchLrc(song)
            if (response?.get("instrumental")?.jsonPrimitive?.booleanOrNull == true) {
                return store(song.id, "instrumental", "", emptyList(), "lrclib")
            }

            val hasWordSync = response?.get("hasWordSync")?.jsonPrimitive?.booleanOrNull
            val lyricsfileRaw = response?.get("lyricsfile")?.jsonPrimitive?.contentOrNull
            val synced = response?.get("syncedLyrics")?.jsonPrimitive?.contentOrNull
            val plain = response?.get("plainLyrics")?.jsonPrimitive?.contentOrNull

            val parsedYaml = if (!lyricsfileRaw.isNullOrBlank() && (hasWordSync != false || synced.isNullOrBlank())) {
                Lyricsfile.parse(lyricsfileRaw)
            } else null
            val yamlLines = parsedYaml?.lines?.takeIf { lines -> lines.any { it.text.isNotEmpty() } }.orEmpty()
            val yamlHasWords = yamlLines.any { it.words.isNotEmpty() }

            val lrcLinesAll = if (!yamlHasWords && !synced.isNullOrBlank()) Lrc.parse(synced) else emptyList()
            val lrcLines = lrcLinesAll.takeIf { lines -> lines.any { it.text.isNotEmpty() } }.orEmpty()
            val lrcHasWords = lrcLines.any { it.words.isNotEmpty() }

            val chosenLines = when {
                yamlHasWords -> yamlLines
                lrcHasWords -> lrcLines
                lrcLines.isNotEmpty() -> lrcLines
                else -> yamlLines
            }
            val plainText = plain?.trim()?.takeIf { it.isNotEmpty() }
                ?: parsedYaml?.plainText?.takeIf { it.isNotEmpty() }
                ?: chosenLines.joinToString("\n") { it.text }.trim()
            val yamlInstrumental = parsedYaml?.instrumental == true && chosenLines.isEmpty() && plainText.isEmpty()

            if (chosenLines.isNotEmpty()) {
                return store(song.id, "synced", plainText, chosenLines, "lrclib")
            }
            if (embedded != null) {
                return store(song.id, "plain", embedded, emptyList(), "embedded")
            }
            if (yamlInstrumental) {
                return store(song.id, "instrumental", "", emptyList(), "lrclib")
            }
            if (plainText.isNotEmpty()) {
                if (previous != null && previous.status == "synced" && song.offlineReady) {
                    return preserveUseful(previous)
                }
                return store(song.id, "plain", plainText, emptyList(), "lrclib")
            }

            if (song.source == "youtube") {
                val youtubeText = youtubeFallback(song)?.trim()?.takeIf { it.isNotEmpty() }
                if (youtubeText != null) {
                    if (previous != null && previous.status == "synced" && song.offlineReady) {
                        return preserveUseful(previous)
                    }
                    return store(song.id, "plain", youtubeText, emptyList(), "youtube")
                }
            }

            if (isUseful(previous) && (song.offlineReady || previous!!.format != LYRICS_FORMAT)) {
                return preserveUseful(previous!!)
            }
            store(song.id, "not_found", "", emptyList(), "")
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            if (isUseful(previous)) return previous!!
            if (embedded != null) return ephemeral(song.id, "plain", embedded, "embedded", format = 2)
            errorRow(song.id)
        }
    }

    private suspend fun fetchLrc(song: Song): JsonObject? {
        if (song.title.isBlank() || song.artist.isBlank() || song.artist == "Artista desconocido") {
            return null
        }
        return lrcMutex.withLock {
            val checkNow = now()
            if (blockedUntil > checkNow) {
                throw LyricsUnavailableException("LRCLIB cooldown active")
            }
            val wait = lastLrcRequestAt + LRCLIB_MIN_SPACING_MS - checkNow
            if (wait > 0L) delayFn(wait)
            lastLrcRequestAt = now()

            val builder = lrclibBaseUrl.toHttpUrl().newBuilder()
                .addQueryParameter("track_name", song.title)
                .addQueryParameter("artist_name", song.artist)
            if (song.album.isNotBlank()) builder.addQueryParameter("album_name", song.album)
            if (song.duration >= 1000L) builder.addQueryParameter("duration", (song.duration / 1000L).toString())

            val request = Request.Builder()
                .url(builder.build())
                .header("User-Agent", userAgent)
                .header("Accept", "application/json")
                .build()

            http.newCall(request).execute().use { response ->
                if (response.code == 404) return@withLock null
                if (response.code == 429 || response.code == 503) {
                    val retryNow = now()
                    val retrySeconds = parseRetryAfterSeconds(response.header("Retry-After"), retryNow)
                    blockedUntil = retryNow + ceil(retrySeconds * (1.0 + jitter().coerceIn(0.0, 0.3))).toLong() * 1000L
                    throw LyricsUnavailableException("Lyrics provider busy (${response.code})")
                }
                if (!response.isSuccessful) throw LyricsUnavailableException("Lyrics unavailable (${response.code})")
                val body = response.body?.string() ?: throw LyricsUnavailableException("Empty lyrics response")
                Json.parseToJsonElement(body).jsonObject
            }
        }
    }

    private suspend fun preserveUseful(previous: LyricsRow): LyricsRow {
        val currentNow = now()
        val updated = previous.copy(
            fetchedAt = currentNow,
            expiresAt = expiry(previous.status, currentNow),
            format = LYRICS_FORMAT
        )
        store.putLyrics(updated)
        return updated
    }

    private suspend fun store(id: String, status: String, text: String, lines: List<LyricsLine>, source: String): LyricsRow {
        val currentNow = now()
        val plain = if (lines.isEmpty()) text else lines.joinToString("\n") { it.text }.trim()
        val result = LyricsRow(
            id = id,
            status = status,
            plainText = plain,
            lines = Json.encodeToString(lines),
            source = source,
            fetchedAt = currentNow,
            expiresAt = expiry(status, currentNow),
            format = LYRICS_FORMAT
        )
        store.putLyrics(result)
        return result
    }

    private fun ephemeral(id: String, status: String, text: String, source: String, format: Int): LyricsRow {
        val currentNow = now()
        return LyricsRow(
            id = id,
            status = status,
            plainText = text,
            lines = "[]",
            source = source,
            fetchedAt = currentNow,
            expiresAt = currentNow,
            format = format
        )
    }

    private fun errorRow(id: String): LyricsRow =
        LyricsRow(id, "error", plainText = "No se pudieron consultar las letras. Reintenta cuando tengas conexión.")

    companion object {
        private const val LRCLIB_MIN_SPACING_MS = 300L
        private const val POSITIVE_TTL_MS = 30L * 86_400_000L
        private const val NOT_FOUND_TTL_MS = 86_400_000L

        fun isUseful(row: LyricsRow?): Boolean =
            row != null && row.status != "not_found" && row.status != "error"

        fun needsRefresh(row: LyricsRow?, song: Song, now: Long = System.currentTimeMillis()): Boolean {
            if (row == null) return true
            if (row.status == "error") return true
            if (row.format != LYRICS_FORMAT) return true
            if (row.status == "not_found") return row.expiresAt <= now
            if (song.offlineReady) return false
            return row.expiresAt <= now
        }

        internal fun expiry(status: String, now: Long): Long =
            now + if (status == "not_found") NOT_FOUND_TTL_MS else POSITIVE_TTL_MS

        internal fun parseRetryAfterSeconds(header: String?, nowMs: Long): Long {
            val trimmed = header?.trim()
            if (!trimmed.isNullOrEmpty()) {
                trimmed.toLongOrNull()?.let { if (it > 0) return it }
                runCatching {
                    val targetMs = ZonedDateTime.parse(trimmed, DateTimeFormatter.RFC_1123_DATE_TIME)
                        .toInstant().toEpochMilli()
                    val delta = ceil((targetMs - nowMs) / 1000.0).toLong()
                    if (delta > 0) return delta
                }
            }
            return 30L
        }
    }
}

/** Bounded tag readers; never load the audio body just to find lyrics. */
object EmbeddedLyrics {
    fun read(file: File): String? = runCatching {
        when (file.extension.lowercase()) {
            "mp3", "aac" -> id3(file)
            "flac" -> flac(file)
            "m4a" -> mp4(file)
            else -> null
        }
    }.getOrNull()?.trim()?.takeIf { it.isNotEmpty() }

    private fun size(bytes: ByteArray, sync: Boolean = false): Int =
        bytes.fold(0) { n, b -> (n shl if (sync) 7 else 8) or (b.toInt() and if (sync) 127 else 255) }

    private fun id3(file: File): String? = java.io.RandomAccessFile(file, "r").use { input ->
        val header = ByteArray(10); input.readFully(header)
        if (String(header, 0, 3) != "ID3") return null
        val version = header[3].toInt()
        val end = minOf(file.length(), 10L + size(header.copyOfRange(6, 10), true), 4L * 1024 * 1024)
        if (header[5].toInt() and 64 != 0) return null
        var plain: String? = null
        while (input.filePointer + 10 <= end) {
            val tag = ByteArray(10); input.readFully(tag); val length = size(tag.copyOfRange(4, 8), version == 4)
            if (length <= 0 || input.filePointer + length > end) break
            if (String(tag, 0, 4) == "USLT") {
                val bytes = ByteArray(length); input.readFully(bytes)
                val charset = when (bytes[0].toInt()) {
                    1 -> Charsets.UTF_16; 2 -> Charsets.UTF_16BE; 3 -> Charsets.UTF_8; else -> Charsets.ISO_8859_1
                }
                val decoded = String(bytes, 4, bytes.size - 4, charset)
                plain = decoded.substringAfter('\u0000', decoded)
            } else if (String(tag, 0, 4) == "SYLT") {
                val bytes = ByteArray(length); input.readFully(bytes)
                synchronizedId3(bytes)?.let { return it }
            } else {
                input.seek(input.filePointer + length)
            }
        }
        plain
    }

    private fun synchronizedId3(bytes: ByteArray): String? {
        if (bytes.size < 8 || bytes[4].toInt() != 2) return null
        val encoding = bytes[0].toInt()
        val charset = when (encoding) {
            1 -> Charsets.UTF_16; 2 -> Charsets.UTF_16BE; 3 -> Charsets.UTF_8; else -> Charsets.ISO_8859_1
        }
        val terminator = if (encoding in 1..2) 2 else 1
        var at = 6
        fun text(): String {
            val start = at
            while (at + terminator <= bytes.size && !(bytes[at] == 0.toByte() && (terminator == 1 || bytes[at + 1] == 0.toByte()))) at += terminator
            val result = String(bytes, start, at - start, charset)
            at += terminator
            return result
        }
        text() // descriptor
        val entries = mutableListOf<Pair<Long, String>>()
        while (at < bytes.size) {
            val value = text()
            if (at + 4 > bytes.size) break
            val time = size(bytes.copyOfRange(at, at + 4)).toLong() and 0xffffffffL; at += 4
            entries += time to value
        }
        if (entries.isEmpty()) return null
        fun stamp(ms: Long) = String.format(java.util.Locale.US, "%02d:%02d.%03d", ms / 60000, ms / 1000 % 60, ms % 1000)
        val breaks = entries.count { it.second.contains('\n') }
        val fragments = breaks > 0 && breaks < entries.size * .7 && entries.any { !it.second.contains('\n') && it.second.isNotBlank() }
        if (!fragments) return entries.joinToString("\n") { "[${stamp(it.first)}]${it.second}" }
        val lines = mutableListOf<String>(); var line = StringBuilder(); var start = 0L
        fun flush() { if (line.isNotEmpty()) { lines += "[${stamp(start)}]$line"; line = StringBuilder() } }
        entries.forEach { (time, value) ->
            value.split('\n').forEachIndexed { index, part ->
                if (index > 0) flush()
                if (part.isNotEmpty() || value.isEmpty()) { if (line.isEmpty()) start = time; line.append("<${stamp(time)}>$part") }
            }
        }
        flush(); return lines.joinToString("\n")
    }

    private fun flac(file: File): String? = java.io.RandomAccessFile(file, "r").use { input ->
        val signature = ByteArray(4); input.readFully(signature); if (String(signature) != "fLaC") return null
        while (input.filePointer + 4 < file.length()) {
            val flag = input.readUnsignedByte()
            val length = (input.readUnsignedByte() shl 16) or (input.readUnsignedByte() shl 8) or input.readUnsignedByte()
            if (length > 4 * 1024 * 1024) return null
            if (flag and 127 == 4) {
                val bytes = ByteArray(length); input.readFully(bytes)
                val data = java.nio.ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN)
                val vendor = data.int; if (vendor < 0 || vendor > data.remaining()) return null; data.position(data.position() + vendor)
                val count = data.int
                repeat(count.coerceIn(0, 10000)) {
                    val n = data.int; if (n < 0 || n > data.remaining()) return null
                    val value = ByteArray(n); data.get(value); val tag = String(value, Charsets.UTF_8)
                    if (tag.substringBefore('=').uppercase() in setOf("LYRICS", "UNSYNCEDLYRICS")) return tag.substringAfter('=')
                }
            } else input.seek(input.filePointer + length)
            if (flag and 128 != 0) break
        }
        null
    }

    private fun mp4(file: File): String? = java.io.RandomAccessFile(file, "r").use { input ->
        fun atoms(end: Long, depth: Int): String? {
            if (depth > 8) return null
            while (input.filePointer + 8 <= end) {
                val start = input.filePointer; var length = input.readInt().toLong() and 0xffffffffL
                val type = ByteArray(4); input.readFully(type); val name = String(type, Charsets.ISO_8859_1)
                if (length == 1L) length = input.readLong()
                if (length < 8 || start + length > end) return null
                if (name in setOf("moov", "udta", "meta", "ilst", "©lyr")) {
                    if (name == "meta") input.skipBytes(4)
                    if (name == "©lyr") {
                        if (length <= 1024 * 1024) {
                            input.skipBytes(16); val bytes = ByteArray((start + length - input.filePointer).toInt()); input.readFully(bytes)
                            return String(bytes, Charsets.UTF_8)
                        }
                    } else atoms(start + length, depth + 1)?.let { return it }
                }
                input.seek(start + length)
            }
            return null
        }
        atoms(input.length(), 0)
    }
}

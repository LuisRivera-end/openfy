package app.openfy.android.sync

import androidx.room.withTransaction
import app.openfy.android.OpenfyApplication
import app.openfy.android.data.LibraryDatabase
import app.openfy.android.data.ListeningRow
import app.openfy.android.data.ListeningSessionRow
import app.openfy.android.data.Song
import app.openfy.android.data.SyncMeta
import app.openfy.android.playback.ListeningClock
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import java.net.URI
import java.time.Instant
import java.time.LocalDate
import java.util.Locale
import java.util.UUID

internal interface TelemetryStore {
    suspend fun <T> withTransaction(block: suspend () -> T): T
    suspend fun meta(key: String): String?
    suspend fun putMeta(row: SyncMeta)
    suspend fun session(id: String): ListeningSessionRow?
    suspend fun upsertSession(row: ListeningSessionRow)
    suspend fun pendingSessions(limit: Int): List<ListeningSessionRow>
    suspend fun remoteSessions(): List<ListeningSessionRow>
    suspend fun ownSessions(): List<ListeningSessionRow>
    suspend fun deleteRemoteSessions()
    suspend fun resetSyncedSequences()
    suspend fun acknowledgeSession(id: String, sequence: Int)
    suspend fun listening(id: String): ListeningRow?
    suspend fun listeningRows(): List<ListeningRow>
    suspend fun putListening(row: ListeningRow)
    suspend fun deleteListening(id: String)
    suspend fun songs(): List<Song>
    suspend fun songByHash(hash: String): Song?
    /** Ids of playlists that never leave this phone; their context must not reach the PC. */
    suspend fun localOnlyPlaylistIds(): Set<String> = emptySet()
}

private class RoomTelemetryStore(private val db: LibraryDatabase) : TelemetryStore {
    private val dao = db.library()
    override suspend fun <T> withTransaction(block: suspend () -> T): T = db.withTransaction { block() }
    override suspend fun meta(key: String): String? = dao.meta(key)
    override suspend fun putMeta(row: SyncMeta) = dao.putMeta(row)
    override suspend fun session(id: String): ListeningSessionRow? = dao.session(id)
    override suspend fun upsertSession(row: ListeningSessionRow) = dao.upsertSession(row)
    override suspend fun pendingSessions(limit: Int): List<ListeningSessionRow> = dao.pendingSessions(limit)
    override suspend fun remoteSessions(): List<ListeningSessionRow> = dao.remoteSessions()
    override suspend fun ownSessions(): List<ListeningSessionRow> = dao.ownSessions()
    override suspend fun deleteRemoteSessions() = dao.deleteRemoteSessions()
    override suspend fun resetSyncedSequences() = dao.resetSyncedSequences()
    override suspend fun acknowledgeSession(id: String, sequence: Int) = dao.acknowledgeSession(id, sequence)
    override suspend fun listening(id: String): ListeningRow? = dao.listening(id)
    override suspend fun listeningRows(): List<ListeningRow> = dao.listeningRows()
    override suspend fun putListening(row: ListeningRow) = dao.putListening(row)
    override suspend fun deleteListening(id: String) = dao.deleteListening(id)
    override suspend fun songs(): List<Song> = dao.songs()
    override suspend fun songByHash(hash: String): Song? = dao.songByHash(hash)
    override suspend fun localOnlyPlaylistIds(): Set<String> =
        dao.playlists().filter { it.localOnly }.map { it.id }.toSet()
}

internal object TelemetryCodec {
    private val YOUTUBE_VIDEO_ID = Regex("^[A-Za-z0-9_-]{11}$")
    private val VALID_VIDEO_TYPES = setOf("ATV", "OMV", "UGC")
    private val JSON = Json { ignoreUnknownKeys = true }

    fun listeningDay(epochMs: Long): String =
        Instant.ofEpochMilli(epochMs).atZone(ListeningClock.ZONE).toLocalDate().toString()

    fun dayStartMs(day: LocalDate): Long =
        day.atStartOfDay(ListeningClock.ZONE).toInstant().toEpochMilli()

    fun dayEndMs(day: LocalDate): Long =
        day.plusDays(1).atStartOfDay(ListeningClock.ZONE).toInstant().toEpochMilli() - 1L

    fun parseJsonObject(raw: String?): JsonObject? =
        raw?.let { runCatching { JSON.parseToJsonElement(it) as? JsonObject }.getOrNull() }

    fun decodeDays(daysJson: String): Map<String, Long> {
        val obj = parseJsonObject(daysJson) ?: return emptyMap()
        val out = LinkedHashMap<String, Long>(obj.size)
        for ((day, elem) in obj) {
            val ms = (elem as? JsonPrimitive)?.longOrNull ?: continue
            if (ms >= 0L) out[day] = ms
        }
        return out
    }

    fun encodeDays(days: Map<String, Long>): String =
        buildJsonObject {
            days.entries.sortedBy { it.key }.forEach { (day, ms) ->
                put(day, ms.coerceAtLeast(0L))
            }
        }.toString()

    fun isValidYouTubeArtwork(url: String?): Boolean {
        val raw = url?.trim()?.takeIf { it.isNotEmpty() && it.length <= 4000 } ?: return false
        val parsed = runCatching { URI(raw) }.getOrNull() ?: return false
        if (!parsed.scheme.equals("https", ignoreCase = true)) return false
        val host = parsed.host?.lowercase(Locale.ROOT) ?: return false
        return host == "ytimg.com" || host.endsWith(".ytimg.com") ||
            host == "googleusercontent.com" || host.endsWith(".googleusercontent.com") ||
            host == "ggpht.com" || host.endsWith(".ggpht.com")
    }

    fun portableEntry(
        hash: String,
        title: String,
        artist: String,
        album: String?,
        durationMs: Long?,
    ): JsonObject {
        val cleanHash = hash.trim().lowercase(Locale.ROOT)
        val cleanTitle = title.trim().ifEmpty { "Sin título" }.take(1000)
        val cleanArtist = artist.trim().take(1000)
        val cleanAlbum = album?.trim()?.takeIf { it.isNotEmpty() }?.take(1000)
        val cleanDuration = durationMs?.takeIf { it in 1L..86_400_000L }
        return buildJsonObject {
            put("source", "portable")
            put("hash", cleanHash)
            put("title", cleanTitle)
            put("artist", cleanArtist)
            put("album", cleanAlbum?.let(::JsonPrimitive) ?: JsonNull)
            put("durationMs", cleanDuration?.let(::JsonPrimitive) ?: JsonNull)
        }
    }

    fun youtubeSongEntry(song: Song): JsonObject? {
        val videoId = song.id.removePrefix("youtube:")
        if (!YOUTUBE_VIDEO_ID.matches(videoId)) return null
        val meta = parseJsonObject(song.metadata)
        val title = (meta?.get("title") as? JsonPrimitive)?.contentOrNull?.trim()
            ?.takeIf { it.isNotEmpty() }?.take(1000)
            ?: song.title.trim().ifEmpty { videoId }.take(1000)

        val metaArtists = (meta?.get("artists") as? JsonArray).orEmpty().mapNotNull { elem ->
            (elem as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }?.take(1000)
        }.take(50)
        val artists = if (metaArtists.isNotEmpty()) {
            metaArtists
        } else {
            song.artist.trim().takeIf { it.isNotEmpty() }?.let { listOf(it.take(1000)) }.orEmpty()
        }

        val album = ((meta?.get("album") as? JsonPrimitive)?.contentOrNull
            ?: song.album.takeIf { it.isNotBlank() })?.take(1000)

        val rawArtwork = (meta?.get("artwork") as? JsonPrimitive)?.contentOrNull ?: song.artwork
        val artwork = rawArtwork?.takeIf(::isValidYouTubeArtwork)

        val metaDuration = (meta?.get("duration") as? JsonPrimitive)?.doubleOrNull
            ?.takeIf { it.isFinite() && it in 0.0..86_400.0 }
        val duration = metaDuration ?: song.duration.takeIf { it > 0L }
            ?.let { (it / 1000.0).coerceAtMost(86_400.0) }

        val genres = (meta?.get("genres") as? JsonArray)?.mapNotNull { elem ->
            (elem as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }?.take(200)
        }?.take(30)

        val artistRefs = (meta?.get("artistRefs") as? JsonArray)?.mapNotNull { elem ->
            val obj = elem as? JsonObject ?: return@mapNotNull null
            val name = (obj["name"] as? JsonPrimitive)?.contentOrNull?.trim()
                ?.takeIf { it.isNotEmpty() }?.take(1000) ?: return@mapNotNull null
            val id = (obj["id"] as? JsonPrimitive)?.contentOrNull?.take(300)
            buildJsonObject {
                put("id", id?.let(::JsonPrimitive) ?: JsonNull)
                put("name", name)
            }
        }?.take(50)

        val albumId = ((meta?.get("albumId") as? JsonPrimitive)?.contentOrNull ?: song.albumId)?.take(300)
        val hasAlbumId = meta?.containsKey("albumId") == true || song.albumId != null
        val videoType = (meta?.get("videoType") as? JsonPrimitive)?.contentOrNull
            ?.takeIf { it in VALID_VIDEO_TYPES }

        val songObj = buildJsonObject {
            if (!genres.isNullOrEmpty()) put("genres", JsonArray(genres.map(::JsonPrimitive)))
            put("videoId", videoId)
            put("title", title)
            put("artists", JsonArray(artists.map(::JsonPrimitive)))
            put("album", album?.let(::JsonPrimitive) ?: JsonNull)
            put("artwork", artwork?.let(::JsonPrimitive) ?: JsonNull)
            put("duration", duration?.let(::JsonPrimitive) ?: JsonNull)
            if (!artistRefs.isNullOrEmpty()) put("artistRefs", JsonArray(artistRefs))
            if (hasAlbumId) put("albumId", albumId?.let(::JsonPrimitive) ?: JsonNull)
            if (videoType != null) put("videoType", videoType)
        }
        return buildJsonObject {
            put("source", "youtube")
            put("song", songObj)
        }
    }

    fun trackEntryForSong(song: Song, durationOverrideMs: Long? = null): Pair<String, JsonObject>? {
        if (song.source == "youtube" || song.id.startsWith("youtube:")) {
            val entry = youtubeSongEntry(song) ?: return null
            return "youtube:${song.id.removePrefix("youtube:")}" to entry
        }
        val hash = song.hash?.trim()?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() } ?: return null
        val dur = durationOverrideMs?.takeIf { it in 1L..86_400_000L }
            ?: song.duration.takeIf { it in 1L..86_400_000L }
        return "portable:$hash" to portableEntry(hash, song.title, song.artist, song.album, dur)
    }

    fun sanitizeWireContext(rawContextJson: String?, localOnlyPlaylistIds: Set<String> = emptySet()): String? {
        val obj = parseJsonObject(rawContextJson) ?: return null
        val kind = (obj["kind"] as? JsonPrimitive)?.contentOrNull ?: return null
        return when (kind) {
            "song" -> buildJsonObject { put("kind", "song") }.toString()
            "favorites" -> buildJsonObject { put("kind", "favorites") }.toString()
            "playlist" -> {
                val id = (obj["id"] as? JsonPrimitive)?.contentOrNull?.trim()
                    ?.takeIf { it.isNotEmpty() && !it.startsWith("local:") }?.take(512)
                    ?: return null
                if (id in localOnlyPlaylistIds) return null
                buildJsonObject {
                    put("kind", "playlist")
                    put("id", id)
                }.toString()
            }
            "album", "artist" -> {
                val id = (obj["id"] as? JsonPrimitive)?.contentOrNull?.trim()
                    ?.takeIf { it.isNotEmpty() && !it.startsWith("local:") }?.take(512)
                    ?: return null
                val title = (obj["title"] as? JsonPrimitive)?.contentOrNull?.take(500).orEmpty()
                val subtitle = (obj["subtitle"] as? JsonPrimitive)?.contentOrNull?.take(500).orEmpty()
                val artwork = (obj["artwork"] as? JsonPrimitive)?.contentOrNull
                    ?.takeIf { it.startsWith("https://") && it.length <= 2048 }
                buildJsonObject {
                    put("kind", kind)
                    put("id", id)
                    put("title", title)
                    put("subtitle", subtitle)
                    if (artwork != null) put("artwork", artwork)
                }.toString()
            }
            else -> null
        }
    }

    fun sanitizeWireEntry(rawEntryJson: String): JsonObject? {
        val obj = parseJsonObject(rawEntryJson) ?: return null
        return when ((obj["source"] as? JsonPrimitive)?.contentOrNull) {
            "portable" -> {
                val hash = (obj["hash"] as? JsonPrimitive)?.contentOrNull
                    ?.trim()?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() } ?: return null
                val title = (obj["title"] as? JsonPrimitive)?.contentOrNull.orEmpty()
                val artist = (obj["artist"] as? JsonPrimitive)?.contentOrNull.orEmpty()
                val album = (obj["album"] as? JsonPrimitive)?.contentOrNull
                val durationMs = (obj["durationMs"] as? JsonPrimitive)?.longOrNull
                portableEntry(hash, title, artist, album, durationMs)
            }
            "youtube" -> obj
            else -> null
        }
    }

    fun toWireJson(row: ListeningSessionRow, localOnlyPlaylistIds: Set<String> = emptySet()): JsonObject? {
        val entry = sanitizeWireEntry(row.entryJson) ?: return null
        val days = decodeDays(row.daysJson)
        val contextObj = row.contextJson?.let { sanitizeWireContext(it, localOnlyPlaylistIds) }?.let(::parseJsonObject)
        return buildJsonObject {
            put("id", row.id)
            put("deviceId", row.deviceId)
            put("sequence", row.sequence)
            put("entry", entry)
            put("startedAt", row.startedAt)
            put("updatedAt", row.updatedAt)
            put("durationMs", row.durationMs?.let(::JsonPrimitive) ?: JsonNull)
            put("listenedMs", row.listenedMs)
            put("days", buildJsonObject {
                days.entries.sortedBy { it.key }.forEach { (day, ms) -> put(day, ms) }
            })
            put("qualifiedAt", row.qualifiedAt?.let(::JsonPrimitive) ?: JsonNull)
            if (contextObj != null) put("context", contextObj)
        }
    }

    fun extractTrackKey(entry: JsonObject): String? =
        when ((entry["source"] as? JsonPrimitive)?.contentOrNull) {
            "youtube" -> {
                val videoId = (entry["song"] as? JsonObject)?.get("videoId")
                    ?.let { (it as? JsonPrimitive)?.contentOrNull }
                    ?.takeIf { YOUTUBE_VIDEO_ID.matches(it) } ?: return null
                "youtube:$videoId"
            }
            "portable" -> {
                val hash = (entry["hash"] as? JsonPrimitive)?.contentOrNull
                    ?.trim()?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() } ?: return null
                "portable:$hash"
            }
            else -> null
        }
}

class TelemetrySync internal constructor(private val store: TelemetryStore) {
    constructor(app: OpenfyApplication) : this(RoomTelemetryStore(app.database))

    private val deviceMutex = Mutex()
    private val backfillMutex = Mutex()
    private val _localChanges = MutableSharedFlow<Unit>(
        extraBufferCapacity = 16,
        onBufferOverflow = BufferOverflow.DROP_OLDEST,
    )
    val localChanges: SharedFlow<Unit> = _localChanges.asSharedFlow()

    internal fun notifyLocalChange() {
        _localChanges.tryEmit(Unit)
    }

    suspend fun listeningDeviceId(): String = deviceMutex.withLock {
        store.withTransaction { ensureDeviceIdLocked() }
    }

    private suspend fun ensureDeviceIdLocked(): String {
        val existing = store.meta(DEVICE_ID_KEY)
        if (existing != null && runCatching { UUID.fromString(existing) }.isSuccess) {
            return existing
        }
        val created = UUID.randomUUID().toString()
        store.putMeta(SyncMeta(DEVICE_ID_KEY, created))
        return created
    }

    suspend fun pending(limit: Int = 100): List<JsonObject> {
        val safeLimit = limit.coerceAtLeast(1)
        val localOnly = store.localOnlyPlaylistIds()
        return store.pendingSessions(safeLimit).mapNotNull { TelemetryCodec.toWireJson(it, localOnly) }
    }

    suspend fun acknowledge(accepted: List<Pair<String, Int>>) {
        if (accepted.isEmpty()) return
        store.withTransaction {
            for ((id, sequence) in accepted) {
                if (sequence >= 1) store.acknowledgeSession(id, sequence)
            }
        }
    }

    suspend fun applyRemote(sessions: List<JsonObject>) {
        if (sessions.isEmpty()) return
        store.withTransaction {
            val ownDeviceId = ensureDeviceIdLocked()
            val hashSongCache = HashMap<String, String?>()

            suspend fun targetSongIdFor(trackKey: String): String {
                if (!trackKey.startsWith("portable:")) return trackKey
                val hash = trackKey.removePrefix("portable:")
                return hashSongCache.getOrPut(hash) { store.songByHash(hash)?.id } ?: trackKey
            }

            for (obj in sessions) {
                val id = (obj["id"] as? JsonPrimitive)?.contentOrNull ?: continue
                if (runCatching { UUID.fromString(id) }.isFailure) continue
                val deviceId = (obj["deviceId"] as? JsonPrimitive)?.contentOrNull ?: continue
                if (deviceId == ownDeviceId || runCatching { UUID.fromString(deviceId) }.isFailure) continue
                val sequence = (obj["sequence"] as? JsonPrimitive)?.intOrNull ?: continue
                if (sequence < 1) continue
                val entry = obj["entry"] as? JsonObject ?: continue
                val trackKey = TelemetryCodec.extractTrackKey(entry) ?: continue
                val startedAt = (obj["startedAt"] as? JsonPrimitive)?.longOrNull ?: continue
                val updatedAt = (obj["updatedAt"] as? JsonPrimitive)?.longOrNull ?: continue
                if (updatedAt < startedAt) continue
                val durationMs = (obj["durationMs"] as? JsonPrimitive)?.longOrNull?.takeIf { it in 1L..86_400_000L }
                val listenedMs = (obj["listenedMs"] as? JsonPrimitive)?.longOrNull ?: continue
                val daysObj = obj["days"] as? JsonObject ?: continue
                val days = LinkedHashMap<String, Long>(daysObj.size)
                for ((day, elem) in daysObj) {
                    val ms = (elem as? JsonPrimitive)?.longOrNull ?: continue
                    if (ms >= 0L) days[day] = ms
                }
                val qualifiedAt = (obj["qualifiedAt"] as? JsonPrimitive)?.longOrNull
                val contextJson = (obj["context"] as? JsonObject)?.toString()?.let(TelemetryCodec::sanitizeWireContext)

                val previous = store.session(id)
                if (previous != null && !previous.remote) continue
                if (previous != null && previous.sequence >= sequence) continue

                val priorDays = previous?.let { TelemetryCodec.decodeDays(it.daysJson) } ?: emptyMap()
                val priorPlayDay = previous?.qualifiedAt?.let(TelemetryCodec::listeningDay)
                val playDay = qualifiedAt?.let(TelemetryCodec::listeningDay)
                val targetSongId = targetSongIdFor(trackKey)

                val allDays = priorDays.keys + days.keys + listOfNotNull(priorPlayDay, playDay)
                for (day in allDays) {
                    val deltaMs = (days[day] ?: 0L) - (priorDays[day] ?: 0L)
                    val deltaPlays = (if (day == playDay) 1 else 0) - (if (day == priorPlayDay) 1 else 0)
                    if (deltaMs == 0L && deltaPlays == 0) continue

                    val key = "$day:$targetSongId"
                    val current = store.listening(key) ?: ListeningRow(key, targetSongId, day)
                    val nextMs = (current.listenedMs + deltaMs).coerceAtLeast(0L)
                    val nextPlays = (current.plays + deltaPlays).coerceAtLeast(0)
                    if (nextMs <= 0L && nextPlays <= 0) {
                        if (store.listening(key) != null) store.deleteListening(key)
                    } else {
                        store.putListening(
                            current.copy(
                                listenedMs = nextMs,
                                plays = nextPlays,
                                lastPlayedAt = maxOf(current.lastPlayedAt, updatedAt),
                            )
                        )
                    }
                }

                val normalizedEntry = TelemetryCodec.sanitizeWireEntry(entry.toString()) ?: entry
                store.upsertSession(
                    ListeningSessionRow(
                        id = id,
                        deviceId = deviceId,
                        sequence = sequence,
                        trackKey = trackKey,
                        entryJson = normalizedEntry.toString(),
                        startedAt = startedAt,
                        updatedAt = updatedAt,
                        durationMs = durationMs,
                        listenedMs = listenedMs,
                        daysJson = TelemetryCodec.encodeDays(days),
                        qualifiedAt = qualifiedAt,
                        contextJson = contextJson,
                        synthetic = false,
                        remote = true,
                        syncedSequence = sequence,
                    )
                )
            }
        }
    }

    suspend fun purgeRemote() {
        store.withTransaction {
            val remotes = store.remoteSessions()
            if (remotes.isEmpty()) return@withTransaction

            val hashSongCache = HashMap<String, String?>()
            suspend fun localSongIdForHash(hash: String): String? =
                hashSongCache.getOrPut(hash) { store.songByHash(hash)?.id }

            // Track own last-played timestamps so remaining local rows keep their local timestamp.
            val ownLastPlayed = HashMap<Pair<String, String>, Long>()
            for (own in store.ownSessions()) {
                val resolvedSongId = if (own.trackKey.startsWith("portable:")) {
                    localSongIdForHash(own.trackKey.removePrefix("portable:")) ?: own.trackKey
                } else own.trackKey
                val days = TelemetryCodec.decodeDays(own.daysJson)
                for (day in days.keys) {
                    val key = resolvedSongId to day
                    ownLastPlayed[key] = maxOf(ownLastPlayed[key] ?: 0L, own.updatedAt)
                    if (resolvedSongId != own.trackKey) {
                        val rawKey = own.trackKey to day
                        ownLastPlayed[rawKey] = maxOf(ownLastPlayed[rawKey] ?: 0L, own.updatedAt)
                    }
                }
            }

            for (remote in remotes) {
                val days = TelemetryCodec.decodeDays(remote.daysJson)
                val playDay = remote.qualifiedAt?.let(TelemetryCodec::listeningDay)
                val candidates = if (remote.trackKey.startsWith("portable:")) {
                    listOfNotNull(
                        localSongIdForHash(remote.trackKey.removePrefix("portable:")),
                        remote.trackKey,
                    ).distinct()
                } else {
                    listOf(remote.trackKey)
                }
                val allDays = days.keys + listOfNotNull(playDay)
                for (day in allDays) {
                    var remMs = days[day] ?: 0L
                    var remPlays = if (day == playDay) 1 else 0
                    if (remMs == 0L && remPlays == 0) continue

                    for (candidateId in candidates) {
                        val key = "$day:$candidateId"
                        val row = store.listening(key) ?: continue
                        val subMs = minOf(remMs, row.listenedMs)
                        val subPlays = minOf(remPlays, row.plays)
                        if (subMs == 0L && subPlays == 0) continue
                        val nextMs = row.listenedMs - subMs
                        val nextPlays = row.plays - subPlays
                        remMs -= subMs
                        remPlays -= subPlays
                        if (nextMs <= 0L && nextPlays <= 0) {
                            store.deleteListening(key)
                        } else {
                            val ownUpdated = ownLastPlayed[candidateId to day]
                                ?: ownLastPlayed[remote.trackKey to day]
                            store.putListening(
                                row.copy(
                                    listenedMs = nextMs,
                                    plays = nextPlays,
                                    lastPlayedAt = ownUpdated ?: row.lastPlayedAt,
                                )
                            )
                        }
                        if (remMs == 0L && remPlays == 0) break
                    }
                }
            }

            store.deleteRemoteSessions()
        }
    }

    suspend fun resetSent() {
        store.withTransaction { store.resetSyncedSequences() }
    }

    suspend fun ensureBackfill() = backfillMutex.withLock {
        store.withTransaction {
            if (store.meta(BACKFILL_META_KEY) != null) return@withTransaction
            val deviceId = ensureDeviceIdLocked()
            val songsById = store.songs().associateBy { it.id }
            val existingSessions = store.ownSessions() + store.remoteSessions()
            val repairing = store.meta("telemetry:backfill:v1") != null
            val syntheticByDay = existingSessions.filter { it.synthetic && !it.remote && it.deviceId == deviceId }
                .groupBy { it.trackKey to TelemetryCodec.listeningDay(it.startedAt) }

            val coveredMs = HashMap<Pair<String, String>, Long>()
            val coveredPlays = HashMap<Pair<String, String>, Int>()
            for (session in existingSessions) {
                for ((day, ms) in TelemetryCodec.decodeDays(session.daysJson)) {
                    val k = session.trackKey to day
                    coveredMs[k] = (coveredMs[k] ?: 0L) + ms
                }
                val qDay = session.qualifiedAt?.let(TelemetryCodec::listeningDay)
                if (qDay != null) {
                    val k = session.trackKey to qDay
                    coveredPlays[k] = (coveredPlays[k] ?: 0) + 1
                }
            }

            val rows = store.listeningRows().sortedWith(compareBy({ it.day }, { it.songId }))
            for (row in rows) {
                if (row.songId.startsWith("portable:")) continue
                val song = songsById[row.songId] ?: if (row.songId.startsWith("youtube:")) {
                    // A deleted track can still have history. Never insert this placeholder into the library.
                    Song(id = row.songId, title = row.songId.removePrefix("youtube:"))
                } else continue
                val (trackKey, entryObj) = TelemetryCodec.trackEntryForSong(song) ?: continue
                val date = runCatching { LocalDate.parse(row.day) }.getOrNull() ?: continue
                val key = trackKey to row.day
                val remMs = (row.listenedMs - (coveredMs[key] ?: 0L)).coerceAtLeast(0L)
                var remPlays = (row.plays - (coveredPlays[key] ?: 0)).coerceAtLeast(0)
                val previous = syntheticByDay[key].orEmpty()
                if (repairing) {
                    // Upgrade the same snapshots so a paired PC applies only the missing play delta.
                    for (session in previous.sortedBy { it.startedAt }) {
                        if (remPlays == 0) break
                        if (session.qualifiedAt != null || session.listenedMs <= 0) continue
                        store.upsertSession(session.copy(
                            sequence = session.sequence + 1,
                            durationMs = historicalDuration(session.durationMs, session.listenedMs),
                            qualifiedAt = session.updatedAt,
                        ))
                        remPlays--
                    }
                    // v1 already processed known tracks. Never replay newer, live listening data.
                    if (previous.isNotEmpty() || songsById.containsKey(row.songId)) continue
                }
                if (remMs <= 0L) continue

                val durationMs = song.duration.takeIf { it in 1L..86_400_000L }
                val synthesized = synthesizeDaySessions(
                    day = row.day,
                    date = date,
                    deviceId = deviceId,
                    trackKey = trackKey,
                    entryJson = entryObj.toString(),
                    durationMs = durationMs,
                    totalListenedMs = remMs,
                    plays = remPlays,
                )
                for (session in synthesized) {
                    store.upsertSession(session)
                }
            }

            store.putMeta(SyncMeta(BACKFILL_META_KEY, "1"))
        }
    }

    companion object {
        internal const val DEVICE_ID_KEY = "listeningDeviceId"
        internal const val BACKFILL_META_KEY = "telemetry:backfill:v2"

        // Legacy daily totals preserve the play count but not the duration at playback time.
        // Only synthetic snapshots need an estimate. Keep the catalog duration in entryJson.
        private fun historicalDuration(durationMs: Long?, listenedMs: Long): Long =
            durationMs?.takeIf { listenedMs >= it * 0.9 } ?: listenedMs

        internal fun synthesizeDaySessions(
            day: String,
            date: LocalDate,
            deviceId: String,
            trackKey: String,
            entryJson: String,
            durationMs: Long?,
            totalListenedMs: Long,
            plays: Int,
        ): List<ListeningSessionRow> {
            val dayStart = TelemetryCodec.dayStartMs(date)
            val dayEnd = TelemetryCodec.dayEndMs(date)
            val cappedTotal = totalListenedMs.coerceIn(0L, dayEnd - dayStart)
            if (cappedTotal <= 0L) return emptyList()

            val count = plays.coerceIn(1, cappedTotal.toInt())
            val base = cappedTotal / count
            val rem = (cappedTotal % count).toInt()
            var cursor = dayStart

            return (0 until count).map { index ->
                val ms = base + if (index < rem) 1L else 0L
                val startedAt = cursor
                val updatedAt = startedAt + ms
                cursor = updatedAt
                val qualifiedAt = updatedAt.takeIf { plays > 0 }
                val id = UUID.nameUUIDFromBytes(
                    "openfy:backfill:$day:$trackKey:$index".toByteArray(Charsets.UTF_8)
                ).toString()
                ListeningSessionRow(
                    id = id,
                    deviceId = deviceId,
                    sequence = 1,
                    trackKey = trackKey,
                    entryJson = entryJson,
                    startedAt = startedAt,
                    updatedAt = updatedAt,
                    durationMs = if (qualifiedAt != null) historicalDuration(durationMs, ms) else durationMs,
                    listenedMs = ms,
                    daysJson = TelemetryCodec.encodeDays(mapOf(day to ms)),
                    qualifiedAt = qualifiedAt,
                    contextJson = null,
                    synthetic = true,
                    remote = false,
                    syncedSequence = 0,
                )
            }
        }
    }
}

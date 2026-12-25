package app.openfy.android.data

import androidx.room.withTransaction
import kotlinx.serialization.json.*

/** A saved album ready for the library: its row plus the parsed tracks. */
data class SavedAlbum(val row: SavedAlbumRow, val songs: List<Song>) {
    val id get() = row.id
    val songIds: Set<String> = songs.mapTo(HashSet()) { it.id }
    val artist: String get() = SavedAlbums.artistNames(row)
}

/** Rules shared with the other clients via tests/fixtures/saved-albums-contract.json. */
object SavedAlbums {
    /** Each entry carries its whole track list and the PC limits the request body. */
    const val BATCH = 10

    /** Always newer than the stored change, so a phone with a slow clock can still edit it. */
    fun nextStamp(now: Long, stored: Long?): Long = if (stored == null) now else maxOf(now, stored + 1)

    /** The last change wins; a tie keeps what is stored. */
    fun accepts(stored: Long?, incoming: Long): Boolean = stored == null || incoming > stored

    /** A library group is the same album when every one of its songs belongs to the saved one. */
    fun coversGroup(albumId: String, songIds: Set<String>, group: List<Song>): Boolean =
        group.isNotEmpty() && group.all { it.source == "youtube" && (it.albumId == albumId || it.id in songIds) }

    fun newestFirst(albums: List<SavedAlbumRow>): List<SavedAlbumRow> =
        albums.sortedWith(compareByDescending<SavedAlbumRow> { it.savedAt }.thenBy { it.id })

    fun artistNames(row: SavedAlbumRow): String = Json.parseToJsonElement(row.artists).jsonArray
        .mapNotNull { it.jsonObject["name"]?.jsonPrimitive?.contentOrNull }.joinToString(", ")

    /** Stored tracks always carry the album they belong to, whatever the provider omitted. */
    fun snapshot(id: String, title: String, artwork: String?, songs: List<JsonObject>): JsonArray =
        JsonArray(songs.distinctBy { it.getValue("videoId") }.map { song ->
            fun text(key: String) = song[key]?.jsonPrimitive?.contentOrNull?.takeIf(String::isNotEmpty)
            JsonObject(song + mapOf(
                "album" to JsonPrimitive(text("album") ?: title),
                "albumId" to JsonPrimitive(text("albumId") ?: id),
                "artwork" to JsonPrimitive(text("artwork") ?: artwork),
                "duration" to (song["duration"] ?: JsonNull),
            ))
        })

    fun toWire(row: SavedAlbumRow): JsonObject = buildJsonObject {
        put("id", row.id); put("title", row.title)
        put("artists", Json.parseToJsonElement(row.artists))
        put("artwork", row.artwork); put("year", row.year)
        put("songs", if (row.deleted) JsonArray(emptyList()) else Json.parseToJsonElement(row.songs))
        put("savedAt", row.savedAt); put("updatedAt", row.updatedAt); put("deleted", row.deleted)
    }

    fun fromWire(value: JsonObject, updatedAt: Long = value.getValue("updatedAt").jsonPrimitive.long, dirty: Boolean = false): SavedAlbumRow {
        val deleted = value["deleted"]?.jsonPrimitive?.booleanOrNull ?: false
        val songs = value.getValue("songs").jsonArray
        songs.forEach { require(it.jsonObject.getValue("videoId").jsonPrimitive.content.matches(videoId)) }
        require(deleted || songs.isNotEmpty())
        return SavedAlbumRow(value.getValue("id").jsonPrimitive.content, value.getValue("title").jsonPrimitive.content,
            value.getValue("artists").jsonArray.toString(), value["artwork"]?.jsonPrimitive?.contentOrNull,
            value["year"]?.jsonPrimitive?.intOrNull, if (deleted) "[]" else songs.toString(),
            value.getValue("savedAt").jsonPrimitive.long, updatedAt, deleted, dirty)
    }

    private val videoId = Regex("[A-Za-z0-9_-]{11}")
}

/** Keeps the whole album in the library; it neither downloads audio nor adds loose songs. */
suspend fun LibraryRepository.saveAlbum(id: String, title: String, artists: JsonArray, artwork: String?, year: Int?,
    songs: List<JsonObject>, savedAt: Long? = null, now: Long = System.currentTimeMillis()) {
    require(songs.isNotEmpty())
    db.withTransaction {
        val stored = dao.savedAlbum(id)
        dao.putSavedAlbum(SavedAlbumRow(id, title, artists.toString(), artwork, year,
            SavedAlbums.snapshot(id, title, artwork, songs).toString(),
            if (stored?.deleted == false) stored.savedAt else savedAt ?: now,
            SavedAlbums.nextStamp(now, stored?.updatedAt), deleted = false, dirty = true))
    }
    onChanged()
}

suspend fun LibraryRepository.removeSavedAlbum(id: String, now: Long = System.currentTimeMillis()) {
    db.withTransaction {
        val stored = dao.savedAlbum(id)?.takeUnless { it.deleted } ?: return@withTransaction
        dao.putSavedAlbum(stored.copy(songs = "[]", updatedAt = SavedAlbums.nextStamp(now, stored.updatedAt), deleted = true, dirty = true))
    }
    onChanged()
}

/** Applies the PC's answer. Returns whether another round is needed. */
suspend fun LibraryRepository.applySavedAlbums(exchange: JsonObject): Boolean = db.withTransaction {
    val accepted = exchange["accepted"]?.jsonArray.orEmpty().map { it.jsonObject }
    for (ack in accepted) dao.acknowledgeSavedAlbum(ack.getValue("id").jsonPrimitive.content, ack.getValue("updatedAt").jsonPrimitive.long)
    for (change in exchange["changes"]?.jsonArray.orEmpty()) {
        // One malformed album must not stop favorites, playlists or the rest.
        val row = runCatching { SavedAlbums.fromWire(change.jsonObject) }.getOrNull() ?: continue
        if (SavedAlbums.accepts(dao.savedAlbum(row.id)?.updatedAt, row.updatedAt)) dao.putSavedAlbum(row)
    }
    exchange["cursor"]?.jsonPrimitive?.longOrNull?.let { dao.putMeta(SyncMeta("savedAlbumsCursor", it.toString())) }
    exchange["hasMore"]?.jsonPrimitive?.booleanOrNull == true || accepted.isNotEmpty() && dao.pendingSavedAlbums(1).isNotEmpty()
}

package app.openfy.android.data

import androidx.room.withTransaction
import kotlinx.serialization.json.*
import java.util.UUID

internal fun backupIds(value: JsonElement): List<String> =
    value.jsonArray.map { it.jsonPrimitive.content }.distinct()

suspend fun LibraryRepository.exportLibrary(): String = db.withTransaction {
    val lists = dao.playlists()
    val all = dao.songs()
    val favorites = all.filter { it.favorite }.map { it.id }
    val ids = favorites.toSet() + lists.flatMap { CollectionRules.entries(it.entries) }
    buildJsonObject {
        put("version", 1)
        putJsonObject("library") {
            put("favorites", JsonArray(favorites.map(::JsonPrimitive)))
            put("songs", JsonArray(all.filter { it.source == "youtube" && it.id in ids }
                .map { Json.parseToJsonElement(it.metadata) }))
            put("playlists", JsonArray(lists.map { row -> buildJsonObject {
                put("id", row.id)
                put("name", row.name)
                put("trackIds", Json.parseToJsonElement(row.entries))
            } }))
        }
    }.toString()
}

suspend fun LibraryRepository.importLibrary(text: String) {
    val backup = Json.parseToJsonElement(text).jsonObject.getValue("library").jsonObject
    val favorites = backupIds(backup.getValue("favorites")).toSet()
    val lists = backup.getValue("playlists").jsonArray.map { it.jsonObject }
    val songs = backup.getValue("songs").jsonArray.associateBy { "youtube:" + it.jsonObject.getValue("videoId").jsonPrimitive.content }
    val ids = favorites + lists.flatMap { backupIds(it.getValue("trackIds")) }
    db.withTransaction {
        val available = mutableSetOf<String>()
        for (id in ids) {
            val song = dao.song(id) ?: if (id.startsWith("youtube:")) saveRemote(songs.getValue(id).jsonObject) else continue
            available.add(id)
            if (id in favorites && !song.favorite) favorite(song)
            else if (!song.saved) dao.save(id)
        }
        for (list in lists) {
            val id = list.getValue("id").jsonPrimitive.content
            require(UUID.fromString(id).toString() == id.lowercase())
            val name = list.getValue("name").jsonPrimitive.content.trim()
            require(name.length in 1..100)
            val prior = dao.playlist(id)
            val row = prior ?: PlaylistRow(id, name)
            val entries = CollectionRules.entries(row.entries)
            val merged = (entries + backupIds(list.getValue("trackIds")).filter { it in available }).distinct()
            if (prior == null || entries != merged) savePlaylist(row.copy(entries = CollectionRules.encode(merged)))
        }
    }
    onChanged()
}

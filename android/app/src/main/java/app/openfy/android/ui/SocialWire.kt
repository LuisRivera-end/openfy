package app.openfy.android.ui

import java.net.URI
import java.util.UUID
import kotlinx.serialization.json.*

internal object SocialWire {
    const val ORIGIN = "https://social.openfy.invalid"
    const val PAGE = ORIGIN + "/index.html"
    const val DRAWER_WIDTH = 408
    const val CLIP_SECONDS = 30
    const val PROGRESS_MS = 125
    fun validCue(seconds: Int) = seconds in 0..(86400 - CLIP_SECONDS)
    fun validVideo(value: String) = video.matches(value)
    fun newToken() = UUID.randomUUID().toString().replace("-", "")
    val process = UUID.randomUUID().toString().replace("-", "")
    val service: UUID = UUID.fromString("e8c70319-bc3b-458c-bfc8-1d580e7ffa14")
    val characteristic: UUID = UUID.fromString("f56f102a-de51-4d88-9746-3b2fba8729f0")
    private val id = Regex("[a-f0-9]{32}")
    private val link = Regex("openfy-social://(?:profile|playlist)/[a-f0-9]{32}")
    fun socialLink(value: String) = link.matches(value)
    private val video = Regex("[A-Za-z0-9_-]{11}")
    fun cover(value: String) = runCatching {
        val uri = java.net.URI(value)
        uri.scheme == "https" && uri.userInfo == null && uri.port == -1 &&
            listOf(".ytimg.com", ".googleusercontent.com", ".ggpht.com").any { uri.host?.endsWith(it, true) == true }
    }.getOrDefault(false)
    private val allowedSongKeys = setOf("videoId", "title", "artists", "artwork", "duration", "album")
    fun invitation(raw: String) = raw.startsWith("openfy-social:v1:") && id.matches(raw.removePrefix("openfy-social:v1:"))
    fun bytes(value: String): ByteArray? = if (id.matches(value)) value.chunked(2).map { it.toInt(16).toByte() }.toByteArray() else null
    fun oauth(raw: String) = runCatching {
        val uri = URI(raw)
        uri.scheme == "https" && uri.rawAuthority == "accounts.google.com" && uri.rawPath == "/o/oauth2/v2/auth" && uri.query != null
    }.getOrDefault(false)

    fun song(value: JsonObject): JsonObject? {
        if ((value["source"]?.jsonPrimitive?.contentOrNull ?: "youtube") != "youtube") return null
        if (!video.matches(value["videoId"]?.jsonPrimitive?.contentOrNull.orEmpty())) return null
        if (value["title"]?.jsonPrimitive?.contentOrNull.isNullOrBlank()) return null
        return JsonObject(value.filterKeys { it in allowedSongKeys })
    }

    fun catalog(value: JsonObject): JsonObject {
        val raw = value["library"]?.jsonObject ?: value
        val songs = raw["songs"]?.jsonArray.orEmpty().mapNotNull { song(it.jsonObject) }
        val keys = songs.map { "youtube:" + it.getValue("videoId").jsonPrimitive.content }.toSet()
        fun filtered(ids: List<JsonElement>) = JsonArray(ids.filter { it.jsonPrimitive.content in keys }.distinct())
        val lists = raw["playlists"]?.jsonArray.orEmpty().mapNotNull {
            val list = it.jsonObject
            val original = list.getValue("trackIds").jsonArray
            val copy = filtered(original)
            if (original.isNotEmpty() && copy.isEmpty()) return@mapNotNull null
            buildJsonObject {
                put("id", list.getValue("id"))
                put("name", list.getValue("name"))
                put("trackIds", copy)
            }
        }
        val albums = raw["savedAlbums"]?.jsonArray.orEmpty().mapNotNull {
            val album = it.jsonObject
            val entries = album["songs"]?.jsonArray.orEmpty().mapNotNull { row -> song(row.jsonObject) }
            if (entries.isEmpty()) return@mapNotNull null
            JsonObject(album + ("songs" to JsonArray(entries)))
        }
        return buildJsonObject {
            put("favorites", filtered(raw["favorites"]?.jsonArray.orEmpty()))
            put("songs", JsonArray(songs))
            put("playlists", JsonArray(lists))
            put("savedAlbums", JsonArray(albums))
        }
    }
}

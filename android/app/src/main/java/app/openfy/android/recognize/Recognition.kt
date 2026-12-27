package app.openfy.android.recognize

import java.util.UUID
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.firstOrNull
import kotlinx.coroutines.flow.mapNotNull
import kotlinx.serialization.json.*

internal object Fingerprint {
    init { System.loadLibrary("openfy_recognition") }
    external fun create(samples: ShortArray): String?
}

internal const val SAMPLE_RATE = 16_000
internal const val CHUNK = 2 * SAMPLE_RATE
internal const val MAX_SAMPLES = 12 * SAMPLE_RATE

internal data class IdentifiedTrack(val title: String, val artist: String, val album: String?, val isrc: String?, val durationMs: Long?) {
    fun params() = buildJsonObject {
        put("title", title)
        putJsonArray("artists") { add(artist) }
        album?.let { put("album", it) }
        isrc?.let { put("isrc", it) }
        durationMs?.let { put("durationMs", it) }
    }
}

internal class ServiceLimit : Exception()
internal class MicrophoneError : Exception()

internal fun parseIdentification(response: String): IdentifiedTrack? {
    val json = Json.parseToJsonElement(response).jsonObject
    val track = json["track"] as? JsonObject ?: run {
        require((json["matches"] as? JsonArray)?.isEmpty() == true)
        return null
    }
    fun field(obj: JsonObject, name: String) = (obj[name] as? JsonPrimitive)?.takeIf { it.isString }
        ?.content?.trim()?.takeIf { it.length in 1..512 }
    val album = (track["sections"] as? JsonArray).orEmpty().filterIsInstance<JsonObject>()
        .flatMap { (it["metadata"] as? JsonArray).orEmpty() }.filterIsInstance<JsonObject>()
        .firstOrNull { field(it, "title") == "Album" }?.let { field(it, "text") }
    return IdentifiedTrack(requireNotNull(field(track, "title")), requireNotNull(field(track, "subtitle")),
        album, field(track, "isrc"), (track["durationMs"] as? JsonPrimitive)?.longOrNull)
}

internal fun signatureRequest(uri: String, count: Int, now: Long, timezone: String) = buildJsonObject {
    put("timestamp", now)
    put("timezone", timezone)
    putJsonObject("signature") {
        put("uri", uri)
        put("timestamp", now)
        put("samplems", count / 16)
    }
}

internal fun endpoint(installation: UUID) =
    "https://amp.shazam.com/discovery/v5/en/US/android/-/tag/$installation/${UUID.randomUUID()}" +
        "?sync=true&webv3=true&sampling=true&connected=&shazamapiversion=v3&sharehub=true&video=v3"

internal suspend fun identifyFirst(
    samples: Flow<ShortArray>,
    identify: suspend (ShortArray) -> IdentifiedTrack?
): IdentifiedTrack? = samples.mapNotNull {
    require(it.size in CHUNK..MAX_SAMPLES && (it.size % CHUNK == 0 || it.size > MAX_SAMPLES - CHUNK))
    identify(it)
}.firstOrNull()

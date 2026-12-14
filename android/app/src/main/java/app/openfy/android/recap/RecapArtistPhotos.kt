package app.openfy.android.recap

import android.content.Context
import app.openfy.android.lyrics.hasInternetConnection
import app.openfy.android.provider.YouTubeRuntime
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import java.text.Normalizer
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

internal data class ArtistPhotoResult(
    val id: String?,
    val artwork: String?,
)

/**
 * Resolves artist portrait URLs via the in-process [YouTubeRuntime], matching `server/utils/recap.ts`.
 * Android stores no local artist portraits; lookups are bounded by timeout and cached in memory.
 * When a portrait cannot be resolved, callers render the artist initial over a gradient (never an album cover).
 */
internal object RecapArtistPhotos {
    private const val TIMEOUT_MS = 4_000L
    private const val FAILURE_TTL_MS = 60 * 60_000L
    private const val CACHE_LIMIT = 512

    private data class CacheEntry(val result: ArtistPhotoResult?, val expiresAt: Long)

    private val cache = ConcurrentHashMap<String, CacheEntry>()
    private val inFlight = ConcurrentHashMap<String, CompletableDeferred<ArtistPhotoResult?>>()
    private val marksRegex = Regex("\\p{M}+")
    private val validChannelId = Regex("^UC[A-Za-z0-9_-]{20,}$")

    private fun normalizeName(name: String): String =
        Normalizer.normalize(name, Normalizer.Form.NFD)
            .replace(marksRegex, "")
            .trim()
            .lowercase(Locale.ROOT)

    private fun cacheKey(name: String, id: String?): String =
        if (!id.isNullOrBlank() && validChannelId.matches(id)) "id:$id" else "name:${normalizeName(name)}"

    fun cachedPortrait(name: String, id: String?): String? {
        val entry = cache[cacheKey(name, id)] ?: return null
        if (entry.expiresAt <= System.currentTimeMillis()) return null
        return entry.result?.artwork
    }

    suspend fun resolveTopArtists(
        context: Context,
        provider: YouTubeRuntime,
        artists: List<RecapGroup>,
        onUpdate: (Map<String, String>) -> Unit = {},
    ): Map<String, String> {
        if (artists.isEmpty()) return emptyMap()
        val resolved = linkedMapOf<String, String>()
        for (group in artists) {
            cachedPortrait(group.name, group.id)?.let { resolved[group.name] = it }
        }
        if (resolved.isNotEmpty()) {
            onUpdate(resolved.toMap())
        }
        if (!hasInternetConnection(context)) {
            return resolved
        }
        // Resolve sequentially behind QuickJS's single mutex so later artists never starve behind earlier timeouts.
        for (group in artists) {
            if (group.name in resolved) continue
            val photo = resolveArtistPhoto(provider, group.name, group.id)
            val art = photo?.artwork
            if (!art.isNullOrBlank()) {
                resolved[group.name] = art
                onUpdate(resolved.toMap())
            }
        }
        return resolved
    }

    suspend fun resolveArtistPhoto(
        provider: YouTubeRuntime,
        name: String,
        id: String?,
    ): ArtistPhotoResult? {
        if (name.isBlank() && id.isNullOrBlank()) return null
        val key = cacheKey(name, id)
        val now = System.currentTimeMillis()
        cache[key]?.let { hit ->
            if (hit.expiresAt > now) return hit.result
        }

        val deferred = CompletableDeferred<ArtistPhotoResult?>()
        val existing = inFlight.putIfAbsent(key, deferred)
        if (existing != null) {
            return existing.await()
        }

        var outcome: ArtistPhotoResult? = null
        try {
            outcome = lookupArtistPhoto(provider, name, id)
            if (cache.size >= CACHE_LIMIT) {
                cache.clear()
            }
            val ttl = if (outcome?.artwork != null) Long.MAX_VALUE else System.currentTimeMillis() + FAILURE_TTL_MS
            cache[key] = CacheEntry(outcome, ttl)
            deferred.complete(outcome)
            return outcome
        } catch (error: CancellationException) {
            deferred.cancel(error)
            throw error
        } catch (_: Throwable) {
            cache[key] = CacheEntry(null, System.currentTimeMillis() + FAILURE_TTL_MS)
            deferred.complete(null)
            return null
        } finally {
            inFlight.remove(key, deferred)
        }
    }

    private suspend fun lookupArtistPhoto(
        provider: YouTubeRuntime,
        name: String,
        id: String?,
    ): ArtistPhotoResult? {
        if (!id.isNullOrBlank() && validChannelId.matches(id)) {
            val profile = provider.call("artist", buildJsonObject { put("id", id) }, timeoutMillis = TIMEOUT_MS)
            val artwork = profile["artwork"]?.jsonPrimitive?.contentOrNull?.takeIf(String::isNotBlank)
            return ArtistPhotoResult(id = id, artwork = artwork)
        }
        val wanted = normalizeName(name)
        if (wanted.isEmpty()) return null
        val searchResult = provider.call(
            "search",
            buildJsonObject {
                put("query", name)
                put("kind", "artists")
            },
            timeoutMillis = TIMEOUT_MS,
        )
        val artistsArray = searchResult["artists"] as? JsonArray ?: return null
        val match = artistsArray
            .mapNotNull { it as? JsonObject }
            .firstOrNull { item ->
                val itemName = item["name"]?.jsonPrimitive?.contentOrNull.orEmpty()
                normalizeName(itemName) == wanted
            } ?: return null
        val matchId = match["id"]?.jsonPrimitive?.contentOrNull?.takeIf(String::isNotBlank)
        val searchArt = match["artwork"]?.jsonPrimitive?.contentOrNull?.takeIf(String::isNotBlank)
        if (searchArt != null) {
            return ArtistPhotoResult(id = matchId, artwork = searchArt)
        }
        if (matchId == null) return null
        val profile = runCatching {
            provider.call("artist", buildJsonObject { put("id", matchId) }, timeoutMillis = TIMEOUT_MS)
        }.getOrNull()
        val profileArt = profile?.get("artwork")?.jsonPrimitive?.contentOrNull?.takeIf(String::isNotBlank)
        return ArtistPhotoResult(id = matchId, artwork = profileArt)
    }
}

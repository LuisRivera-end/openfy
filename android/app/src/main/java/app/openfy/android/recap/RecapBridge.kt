package app.openfy.android.recap

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

const val RECAP_BRIDGE_PROTOCOL = 1
const val RECAP_VIRTUAL_ORIGIN = "https://recap.openfy.local"
const val RECAP_ENTRY_URL = "$RECAP_VIRTUAL_ORIGIN/index.html"
const val RECAP_JS_INTERFACE_NAME = "OpenfyRecapHost"

data class RecapSafeAreaInsets(
    val top: Double = 0.0,
    val bottom: Double = 0.0,
    val left: Double = 0.0,
    val right: Double = 0.0,
)

data class RecapCapabilities(
    val share: Boolean? = null,
    val motionArt: Boolean? = null,
    val audio: Boolean? = null,
    val keyboardHints: Boolean? = null,
)

data class RecapInitPayload(
    val summary: JsonObject,
    val locale: String,
    val platform: String,
    val reducedMotion: Boolean? = null,
    val safeArea: RecapSafeAreaInsets? = null,
    val initialSlideIndex: Int? = null,
    val initialPaused: Boolean? = null,
    val audioStarted: Boolean? = null,
    val audioMuted: Boolean? = null,
    val capabilities: RecapCapabilities? = null,
)

sealed interface RecapCommand {
    data object Next : RecapCommand
    data object Prev : RecapCommand
    data object TogglePause : RecapCommand
    data object ToggleMute : RecapCommand
    data object Share : RecapCommand
    data object Close : RecapCommand
    data class SeekSlide(
        val index: Int,
        val settled: Boolean,
        val animateEntrance: Boolean? = null,
    ) : RecapCommand
}

sealed interface RecapHostToPlayerMessage {
    data class Init(val payload: RecapInitPayload) : RecapHostToPlayerMessage
    data class UpdateSummary(val summary: JsonObject) : RecapHostToPlayerMessage
    data class AudioState(
        val started: Boolean,
        val muted: Boolean,
        val playing: Boolean? = null,
    ) : RecapHostToPlayerMessage

    data class SetPaused(
        val paused: Boolean,
        val reason: String? = null,
    ) : RecapHostToPlayerMessage

    data class MotionResolved(
        val slideId: String,
        val trackKey: String?,
        val url: String?,
        val width: Int? = null,
        val height: Int? = null,
    ) : RecapHostToPlayerMessage

    data class ShareResult(
        val requestId: String,
        val ok: Boolean,
        val error: String? = null,
    ) : RecapHostToPlayerMessage

    data class Command(val command: RecapCommand) : RecapHostToPlayerMessage
}

sealed interface RecapPlayerToHostMessage {
    data object Ready : RecapPlayerToHostMessage
    data class SlideChanged(
        val index: Int,
        val total: Int,
        val slideId: String,
        val trackKey: String?,
        val contiguousDwellMs: Long,
        val announcement: String,
        val cue: Int? = null,
        val positionMs: Int? = null,
    ) : RecapPlayerToHostMessage

    data class Seen(val periodId: String) : RecapPlayerToHostMessage
    data class PlaybackPaused(val paused: Boolean) : RecapPlayerToHostMessage
    data object ToggleMute : RecapPlayerToHostMessage
    data class RequestMotionArt(
        val slideId: String,
        val trackKey: String?,
    ) : RecapPlayerToHostMessage

    data class ShareChunk(val requestId: String, val filename: String, val offset: Int, val last: Boolean, val base64: String) : RecapPlayerToHostMessage

    data class SharePng(
        val requestId: String,
        val slideId: String,
        val filename: String,
        val title: String,
        val mime: String,
        val base64: String,
    ) : RecapPlayerToHostMessage

    data class Close(val reason: String) : RecapPlayerToHostMessage
    data class Error(
        val code: String,
        val message: String,
    ) : RecapPlayerToHostMessage
}

/**
 * Codec and validator for the shared v1 Recap WebView bridge protocol
 * (`tests/fixtures/recap-bridge-contract.json` and `recap-player/src/bridge/protocol.ts`).
 */
object RecapBridge {
    private val json = Json { encodeDefaults = true }
    private val validLocales = setOf("es-MX", "en-US")
    private val validPlatforms = setOf("web", "windows", "android", "ios")
    private val validPauseReasons = setOf("manual", "background", "host", "share")
    private val validCloseReasons = setOf("user", "escape", "done", "error")

    /**
     * Converts an Android [RecapSummary] to the canonical JSON object expected by `recap-player`.
     * Portable tracks are normalized to `"local"` because the bridge contract only allows
     * `"local"` or `"youtube"`.
     */
    fun toCanonicalSummaryJson(
        summary: RecapSummary,
        artistPortraits: Map<String, String> = emptyMap(),
    ): JsonObject = buildJsonObject {
        summary.highlight?.let { h ->
            put("highlight", buildJsonObject {
                put("kind", h.kind)
                put("track", trackToJson(h.track))
                put("plays", h.plays)
                put("previousPlays", h.previousPlays)
                put("from", h.from)
                put("to", h.to)
                h.firstListenMs?.let { put("firstListenMs", it) }
            })
        }
        summary.artistTracks?.let { put("artistTracks", it) }
        if (summary.soundtrack.isNotEmpty()) put("soundtrack", buildJsonArray {
            summary.soundtrack.forEach { song -> add(buildJsonObject {
                put("key", song.key)
                put("title", song.title)
                put("artist", song.artist)
                put("album", song.album)
                put("plays", song.plays)
                put("genres", buildJsonArray { song.genres.forEach { add(JsonPrimitive(it)) } })
            }) }
        })
        put("version", summary.version)
        put("periodId", summary.periodId)
        put("kind", if (summary.kind == RecapKind.Month) "month" else "year")
        put("from", summary.from)
        put("to", summary.to)
        put("timezone", summary.timezone)
        put("partial", summary.partial)
        putNullableString("dataFrom", summary.dataFrom)
        put("generatedAt", summary.generatedAt)
        put("totals", buildJsonObject {
            put("listenedMs", summary.totals.listenedMs)
            put("plays", summary.totals.plays)
            put("distinctTracks", summary.totals.distinctTracks)
            put("distinctArtists", summary.totals.distinctArtists)
            put("activeDays", summary.totals.activeDays)
        })
        put("top", buildJsonObject {
            put("tracks", buildJsonArray {
                summary.top.tracks.forEach { add(trackToJson(it)) }
            })
            put("artists", buildJsonArray {
                summary.top.artists.forEach { group ->
                    val portrait = artistPortraits[group.name]?.takeIf(String::isNotBlank) ?: group.artwork
                    add(groupToJson(group, portrait))
                }
            })
            put("albums", buildJsonArray {
                summary.top.albums.forEach { add(groupToJson(it, it.artwork)) }
            })
            put("genres", buildJsonArray {
                summary.top.genres.forEach { genre ->
                    add(buildJsonObject {
                        put("name", genre.name)
                        put("listenedMs", genre.listenedMs)
                    })
                }
            })
        })
        put("habits", buildJsonObject {
            put("hours", buildJsonArray {
                summary.habits.hours.forEach { add(JsonPrimitive(it)) }
            })
            put("weekdays", buildJsonArray {
                summary.habits.weekdays.forEach { add(JsonPrimitive(it)) }
            })
            if (summary.habits.favoriteHour != null) {
                put("favoriteHour", summary.habits.favoriteHour)
            } else {
                put("favoriteHour", JsonNull)
            }
            if (summary.habits.favoriteWeekday != null) {
                put("favoriteWeekday", summary.habits.favoriteWeekday)
            } else {
                put("favoriteWeekday", JsonNull)
            }
            val streak = summary.habits.longestStreak
            if (streak != null) {
                put("longestStreak", buildJsonObject {
                    put("days", streak.days)
                    put("from", streak.from)
                    put("to", streak.to)
                })
            } else {
                put("longestStreak", JsonNull)
            }
            val biggest = summary.habits.biggestDay
            if (biggest != null) {
                put("biggestDay", buildJsonObject {
                    put("day", biggest.day)
                    put("listenedMs", biggest.listenedMs)
                })
            } else {
                put("biggestDay", JsonNull)
            }
        })
        put("discoveries", buildJsonObject {
            put("newTracks", summary.discoveries.newTracks)
            put("newArtists", summary.discoveries.newArtists)
            put("topNew", buildJsonArray {
                summary.discoveries.topNew.forEach { add(trackToJson(it)) }
            })
        })
    }

    fun encodeHostMessageJson(msg: RecapHostToPlayerMessage): JsonObject = buildJsonObject {
        put("protocol", RECAP_BRIDGE_PROTOCOL)
        when (msg) {
            is RecapHostToPlayerMessage.Init -> {
                put("type", "init")
                put("payload", encodeInitPayload(msg.payload))
            }

            is RecapHostToPlayerMessage.UpdateSummary -> {
                put("type", "updateSummary")
                put("summary", msg.summary)
            }

            is RecapHostToPlayerMessage.AudioState -> {
                put("type", "audioState")
                put("started", msg.started)
                put("muted", msg.muted)
                msg.playing?.let { put("playing", it) }
            }

            is RecapHostToPlayerMessage.SetPaused -> {
                put("type", "setPaused")
                put("paused", msg.paused)
                msg.reason?.let { put("reason", it) }
            }

            is RecapHostToPlayerMessage.MotionResolved -> {
                put("type", "motionResolved")
                put("slideId", msg.slideId)
                putNullableString("trackKey", msg.trackKey)
                putNullableString("url", msg.url)
                msg.width?.let { put("width", it) }
                msg.height?.let { put("height", it) }
            }

            is RecapHostToPlayerMessage.ShareResult -> {
                put("type", "shareResult")
                put("requestId", msg.requestId)
                put("ok", msg.ok)
                msg.error?.let { put("error", it) }
            }

            is RecapHostToPlayerMessage.Command -> {
                put("type", "command")
                put("command", encodeCommand(msg.command))
            }
        }
    }

    fun encodeHostMessage(msg: RecapHostToPlayerMessage): String =
        json.encodeToString(JsonObject.serializer(), encodeHostMessageJson(msg))

    fun decodeHostMessage(raw: String): RecapHostToPlayerMessage? {
        val obj = runCatching { json.parseToJsonElement(raw) as? JsonObject }.getOrNull() ?: return null
        return decodeHostMessageJson(obj)
    }

    fun decodeHostMessageJson(obj: JsonObject): RecapHostToPlayerMessage? {
        if (obj.strictInt("protocol") != RECAP_BRIDGE_PROTOCOL) return null
        return when (obj.strictString("type")) {
            "init" -> {
                val payloadObj = obj["payload"] as? JsonObject ?: return null
                val payload = decodeInitPayload(payloadObj) ?: return null
                RecapHostToPlayerMessage.Init(payload)
            }

            "updateSummary" -> {
                val summaryObj = obj["summary"] as? JsonObject ?: return null
                if (!isValidSummaryJson(summaryObj)) return null
                RecapHostToPlayerMessage.UpdateSummary(summaryObj)
            }

            "audioState" -> {
                val started = obj.strictBoolean("started") ?: return null
                val muted = obj.strictBoolean("muted") ?: return null
                val playing = obj.optionalStrictBoolean("playing") ?: return null
                RecapHostToPlayerMessage.AudioState(started, muted, playing.value)
            }

            "setPaused" -> {
                val paused = obj.strictBoolean("paused") ?: return null
                val reason = obj.optionalStrictString("reason") ?: return null
                if (reason.value != null && reason.value !in validPauseReasons) return null
                RecapHostToPlayerMessage.SetPaused(paused, reason.value)
            }

            "motionResolved" -> {
                val slideId = obj.strictString("slideId") ?: return null
                val trackKey = obj.nullableStrictString("trackKey") ?: return null
                val url = obj.nullableStrictString("url") ?: return null
                val width = obj.optionalStrictInt("width") ?: return null
                val height = obj.optionalStrictInt("height") ?: return null
                RecapHostToPlayerMessage.MotionResolved(slideId, trackKey.value, url.value, width.value, height.value)
            }

            "shareResult" -> {
                val requestId = obj.strictString("requestId") ?: return null
                val ok = obj.strictBoolean("ok") ?: return null
                val error = obj.optionalStrictString("error") ?: return null
                RecapHostToPlayerMessage.ShareResult(requestId, ok, error.value)
            }

            "command" -> {
                val cmdObj = obj["command"] as? JsonObject ?: return null
                val cmd = decodeCommand(cmdObj) ?: return null
                RecapHostToPlayerMessage.Command(cmd)
            }

            else -> null
        }
    }

    fun encodePlayerMessageJson(msg: RecapPlayerToHostMessage): JsonObject = buildJsonObject {
        put("protocol", RECAP_BRIDGE_PROTOCOL)
        when (msg) {
            RecapPlayerToHostMessage.Ready -> put("type", "ready")
            is RecapPlayerToHostMessage.SlideChanged -> {
                put("type", "slideChanged")
                put("index", msg.index)
                put("total", msg.total)
                put("slideId", msg.slideId)
                putNullableString("trackKey", msg.trackKey)
                put("contiguousDwellMs", msg.contiguousDwellMs)
                put("announcement", msg.announcement)
                msg.cue?.let { put("cue", it) }
                msg.positionMs?.let { put("positionMs", it) }
            }
            is RecapPlayerToHostMessage.ShareChunk -> {
                put("type", "shareChunk")
                put("requestId", msg.requestId)
                put("filename", msg.filename)
                put("offset", msg.offset)
                put("last", msg.last)
                put("base64", msg.base64)
            }

            is RecapPlayerToHostMessage.Seen -> {
                put("type", "seen")
                put("periodId", msg.periodId)
            }

            is RecapPlayerToHostMessage.PlaybackPaused -> {
                put("type", "playbackPaused")
                put("paused", msg.paused)
            }

            RecapPlayerToHostMessage.ToggleMute -> put("type", "toggleMute")
            is RecapPlayerToHostMessage.RequestMotionArt -> {
                put("type", "requestMotionArt")
                put("slideId", msg.slideId)
                putNullableString("trackKey", msg.trackKey)
            }

            is RecapPlayerToHostMessage.SharePng -> {
                put("type", "sharePng")
                put("requestId", msg.requestId)
                put("slideId", msg.slideId)
                put("filename", msg.filename)
                put("title", msg.title)
                put("mime", msg.mime)
                put("base64", msg.base64)
            }

            is RecapPlayerToHostMessage.Close -> {
                put("type", "close")
                put("reason", msg.reason)
            }

            is RecapPlayerToHostMessage.Error -> {
                put("type", "error")
                put("code", msg.code)
                put("message", msg.message)
            }
        }
    }

    fun encodePlayerMessage(msg: RecapPlayerToHostMessage): String =
        json.encodeToString(JsonObject.serializer(), encodePlayerMessageJson(msg))

    fun decodePlayerMessage(raw: String): RecapPlayerToHostMessage? {
        val obj = runCatching { json.parseToJsonElement(raw) as? JsonObject }.getOrNull() ?: return null
        return decodePlayerMessageJson(obj)
    }

    fun decodePlayerMessageJson(obj: JsonObject): RecapPlayerToHostMessage? {
        if (obj.strictInt("protocol") != RECAP_BRIDGE_PROTOCOL) return null
        return when (obj.strictString("type")) {
            "ready" -> RecapPlayerToHostMessage.Ready
            "toggleMute" -> RecapPlayerToHostMessage.ToggleMute
            "slideChanged" -> {
                val index = obj.strictInt("index") ?: return null
                val total = obj.strictInt("total") ?: return null
                val slideId = obj.strictString("slideId") ?: return null
                val trackKey = obj.nullableStrictString("trackKey") ?: return null
                val dwellMs = obj.strictLong("contiguousDwellMs") ?: return null
                val announcement = obj.strictString("announcement") ?: return null
                val cue = obj.optionalStrictInt("cue") ?: return null
                val positionMs = obj.optionalStrictInt("positionMs") ?: return null
                RecapPlayerToHostMessage.SlideChanged(index, total, slideId, trackKey.value, dwellMs, announcement, cue.value, positionMs.value)
            }
            "shareChunk" -> {
                RecapPlayerToHostMessage.ShareChunk(
                    obj.strictString("requestId") ?: return null, obj.strictString("filename") ?: return null,
                    obj.strictInt("offset")?.takeIf { it >= 0 } ?: return null, obj.strictBoolean("last") ?: return null,
                    obj.strictString("base64")?.takeIf { it.length <= 524288 } ?: return null,
                )
            }

            "seen" -> {
                val periodId = obj.strictString("periodId") ?: return null
                RecapPlayerToHostMessage.Seen(periodId)
            }

            "playbackPaused" -> {
                val paused = obj.strictBoolean("paused") ?: return null
                RecapPlayerToHostMessage.PlaybackPaused(paused)
            }

            "requestMotionArt" -> {
                val slideId = obj.strictString("slideId") ?: return null
                val trackKey = obj.nullableStrictString("trackKey") ?: return null
                RecapPlayerToHostMessage.RequestMotionArt(slideId, trackKey.value)
            }

            "sharePng" -> {
                val requestId = obj.strictString("requestId") ?: return null
                val slideId = obj.strictString("slideId") ?: return null
                val filename = obj.strictString("filename") ?: return null
                val title = obj.strictString("title") ?: return null
                val mime = obj.strictString("mime") ?: return null
                if (mime != "image/png") return null
                val base64 = obj.strictString("base64") ?: return null
                RecapPlayerToHostMessage.SharePng(requestId, slideId, filename, title, mime, base64)
            }

            "close" -> {
                val reason = obj.strictString("reason") ?: return null
                if (reason !in validCloseReasons) return null
                RecapPlayerToHostMessage.Close(reason)
            }

            "error" -> {
                val code = obj.strictString("code") ?: return null
                val message = obj.strictString("message") ?: return null
                RecapPlayerToHostMessage.Error(code, message)
            }

            else -> null
        }
    }

    /**
     * Builds a safe `evaluateJavascript` expression passing the message as a JSON-escaped string
     * literal so untrusted metadata can never break out into executable JavaScript.
     */
    fun buildReceiveScript(msg: RecapHostToPlayerMessage): String {
        val rawJson = encodeHostMessage(msg)
        val quoted = json.encodeToString(JsonPrimitive.serializer(), JsonPrimitive(rawJson))
            .replace("\u2028", "\\u2028")
            .replace("\u2029", "\\u2029")
        return "window.__OPENFY_RECAP__&&window.__OPENFY_RECAP__.receive($quoted);"
    }

    fun isValidSummaryJson(obj: JsonObject): Boolean {
        if (obj.strictInt("version") != 1) return false
        if (obj.strictString("periodId") == null) return false
        val kind = obj.strictString("kind")
        if (kind != "month" && kind != "year") return false
        if (obj.strictString("from") == null || obj.strictString("to") == null || obj.strictString("timezone") == null) {
            return false
        }
        if (obj.strictBoolean("partial") == null) return false
        if (obj.nullableStrictString("dataFrom") == null) return false
        if (obj.strictDouble("generatedAt") == null) return false

        val totals = obj["totals"] as? JsonObject ?: return false
        if (
            totals.strictDouble("listenedMs") == null ||
            totals.strictDouble("plays") == null ||
            totals.strictDouble("distinctTracks") == null ||
            totals.strictDouble("distinctArtists") == null ||
            totals.strictDouble("activeDays") == null
        ) return false

        val top = obj["top"] as? JsonObject ?: return false
        val tracks = top["tracks"] as? JsonArray ?: return false
        val artists = top["artists"] as? JsonArray ?: return false
        val albums = top["albums"] as? JsonArray ?: return false
        val genres = top["genres"] as? JsonArray ?: return false
        if (!tracks.all { it is JsonObject && isValidTrackJson(it) }) return false
        if (!artists.all { it is JsonObject && isValidGroupJson(it) }) return false
        if (!albums.all { it is JsonObject && isValidGroupJson(it) }) return false
        if (!genres.all { elem ->
                val g = elem as? JsonObject ?: return@all false
                g.strictString("name") != null && g.strictDouble("listenedMs") != null
            }
        ) return false

        val habits = obj["habits"] as? JsonObject ?: return false
        val hours = habits["hours"] as? JsonArray ?: return false
        val weekdays = habits["weekdays"] as? JsonArray ?: return false
        if (!hours.all { it.isStrictFiniteNumber() } || !weekdays.all { it.isStrictFiniteNumber() }) return false
        if (habits.nullableStrictDouble("favoriteHour") == null) return false
        if (habits.nullableStrictDouble("favoriteWeekday") == null) return false
        val streakElem = habits["longestStreak"] ?: return false
        if (streakElem !== JsonNull) {
            val s = streakElem as? JsonObject ?: return false
            if (s.strictDouble("days") == null || s.strictString("from") == null || s.strictString("to") == null) {
                return false
            }
        }
        val biggestElem = habits["biggestDay"] ?: return false
        if (biggestElem !== JsonNull) {
            val b = biggestElem as? JsonObject ?: return false
            if (b.strictString("day") == null || b.strictDouble("listenedMs") == null) return false
        }

        val discoveries = obj["discoveries"] as? JsonObject ?: return false
        val topNew = discoveries["topNew"] as? JsonArray ?: return false
        return discoveries.strictDouble("newTracks") != null &&
            discoveries.strictDouble("newArtists") != null &&
            topNew.all { it is JsonObject && isValidTrackJson(it) }
    }

    private fun isValidTrackJson(obj: JsonObject): Boolean {
        val source = obj.strictString("source")
        val item = obj["item"] ?: return false
        return obj.strictString("key") != null &&
            obj.strictString("title") != null &&
            obj.strictString("artist") != null &&
            obj.nullableStrictString("album") != null &&
            obj.nullableStrictString("artwork") != null &&
            (source == "local" || source == "youtube") &&
            obj.strictDouble("listenedMs") != null &&
            obj.strictDouble("plays") != null &&
            (item === JsonNull || item is JsonObject)
    }

    private fun isValidGroupJson(obj: JsonObject): Boolean =
        obj.strictString("name") != null &&
            obj.strictString("subtitle") != null &&
            obj.nullableStrictString("id") != null &&
            obj.nullableStrictString("artwork") != null &&
            obj.strictDouble("listenedMs") != null &&
            obj.strictDouble("plays") != null &&
            obj.nullableStrictString("trackKey") != null

    private fun trackToJson(track: RecapTrack): JsonObject = buildJsonObject {
        put("key", track.key)
        put("title", track.title)
        put("artist", track.artist)
        putNullableString("album", track.album)
        putNullableString("artwork", track.artwork)
        put("source", if (track.source == "youtube") "youtube" else "local")
        put("listenedMs", track.listenedMs)
        put("plays", track.plays)
        put("item", JsonNull)
    }

    private fun groupToJson(group: RecapGroup, artworkOverride: String?): JsonObject = buildJsonObject {
        put("name", group.name)
        put("subtitle", group.subtitle)
        putNullableString("id", group.id)
        putNullableString("artwork", artworkOverride)
        put("listenedMs", group.listenedMs)
        put("plays", group.plays)
        putNullableString("trackKey", group.trackKey)
    }

    private fun encodeInitPayload(payload: RecapInitPayload): JsonObject = buildJsonObject {
        put("summary", payload.summary)
        put("locale", payload.locale)
        put("platform", payload.platform)
        payload.reducedMotion?.let { put("reducedMotion", it) }
        payload.safeArea?.let { insets ->
            put("safeArea", buildJsonObject {
                put("top", compactNumber(insets.top))
                put("bottom", compactNumber(insets.bottom))
                put("left", compactNumber(insets.left))
                put("right", compactNumber(insets.right))
            })
        }
        payload.initialSlideIndex?.let { put("initialSlideIndex", it) }
        payload.initialPaused?.let { put("initialPaused", it) }
        payload.audioStarted?.let { put("audioStarted", it) }
        payload.audioMuted?.let { put("audioMuted", it) }
        payload.capabilities?.let { caps ->
            put("capabilities", buildJsonObject {
                caps.share?.let { put("share", it) }
                caps.motionArt?.let { put("motionArt", it) }
                caps.audio?.let { put("audio", it) }
                caps.keyboardHints?.let { put("keyboardHints", it) }
            })
        }
    }

    private fun decodeInitPayload(obj: JsonObject): RecapInitPayload? {
        val summary = obj["summary"] as? JsonObject ?: return null
        if (!isValidSummaryJson(summary)) return null
        val locale = obj.strictString("locale")?.takeIf { it in validLocales } ?: return null
        val platform = obj.strictString("platform")?.takeIf { it in validPlatforms } ?: return null
        val reducedMotion = obj.optionalStrictBoolean("reducedMotion") ?: return null
        val safeArea = if (!obj.containsKey("safeArea")) {
            null
        } else {
            val s = obj["safeArea"] as? JsonObject ?: return null
            val top = s.strictDouble("top") ?: return null
            val bottom = s.strictDouble("bottom") ?: return null
            val left = s.strictDouble("left") ?: return null
            val right = s.strictDouble("right") ?: return null
            RecapSafeAreaInsets(top, bottom, left, right)
        }
        val initialSlideIndex = obj.optionalStrictInt("initialSlideIndex") ?: return null
        val initialPaused = obj.optionalStrictBoolean("initialPaused") ?: return null
        val audioStarted = obj.optionalStrictBoolean("audioStarted") ?: return null
        val audioMuted = obj.optionalStrictBoolean("audioMuted") ?: return null
        val capabilities = if (!obj.containsKey("capabilities")) {
            null
        } else {
            val c = obj["capabilities"] as? JsonObject ?: return null
            val share = c.optionalStrictBoolean("share") ?: return null
            val motionArt = c.optionalStrictBoolean("motionArt") ?: return null
            val audio = c.optionalStrictBoolean("audio") ?: return null
            val keyboardHints = c.optionalStrictBoolean("keyboardHints") ?: return null
            RecapCapabilities(share.value, motionArt.value, audio.value, keyboardHints.value)
        }
        return RecapInitPayload(
            summary = summary,
            locale = locale,
            platform = platform,
            reducedMotion = reducedMotion.value,
            safeArea = safeArea,
            initialSlideIndex = initialSlideIndex.value,
            initialPaused = initialPaused.value,
            audioStarted = audioStarted.value,
            audioMuted = audioMuted.value,
            capabilities = capabilities,
        )
    }

    private fun encodeCommand(command: RecapCommand): JsonObject = buildJsonObject {
        when (command) {
            RecapCommand.Next -> put("type", "next")
            RecapCommand.Prev -> put("type", "prev")
            RecapCommand.TogglePause -> put("type", "togglePause")
            RecapCommand.ToggleMute -> put("type", "toggleMute")
            RecapCommand.Share -> put("type", "share")
            RecapCommand.Close -> put("type", "close")
            is RecapCommand.SeekSlide -> {
                put("type", "seekSlide")
                put("index", command.index)
                put("settled", command.settled)
                command.animateEntrance?.let { put("animateEntrance", it) }
            }
        }
    }

    private fun decodeCommand(obj: JsonObject): RecapCommand? = when (obj.strictString("type")) {
        "next" -> RecapCommand.Next
        "prev" -> RecapCommand.Prev
        "togglePause" -> RecapCommand.TogglePause
        "toggleMute" -> RecapCommand.ToggleMute
        "share" -> RecapCommand.Share
        "close" -> RecapCommand.Close
        "seekSlide" -> {
            val index = obj.strictInt("index") ?: return null
            val settled = obj.strictBoolean("settled") ?: return null
            val animate = obj.optionalStrictBoolean("animateEntrance") ?: return null
            RecapCommand.SeekSlide(index, settled, animate.value)
        }

        else -> null
    }
}

private data class Opt<T>(val value: T?)

private fun kotlinx.serialization.json.JsonObjectBuilder.putNullableString(key: String, value: String?) {
    if (value != null) put(key, value) else put(key, JsonNull)
}

private fun compactNumber(value: Double): JsonPrimitive =
    if (value.isFinite() && value % 1.0 == 0.0 && value >= Long.MIN_VALUE.toDouble() && value <= Long.MAX_VALUE.toDouble()) {
        JsonPrimitive(value.toLong())
    } else {
        JsonPrimitive(value)
    }

private fun JsonElement.isStrictFiniteNumber(): Boolean {
    val p = this as? JsonPrimitive ?: return false
    if (p.isString) return false
    val d = p.content.toDoubleOrNull() ?: return false
    return d.isFinite()
}

private fun JsonObject.strictString(key: String): String? {
    val p = get(key) as? JsonPrimitive ?: return null
    return if (p.isString) p.content else null
}

private fun JsonObject.nullableStrictString(key: String): Opt<String>? {
    val elem = get(key) ?: return null
    if (elem === JsonNull) return Opt(null)
    val p = elem as? JsonPrimitive ?: return null
    return if (p.isString) Opt(p.content) else null
}

private fun JsonObject.optionalStrictString(key: String): Opt<String>? {
    if (!containsKey(key)) return Opt(null)
    val p = get(key) as? JsonPrimitive ?: return null
    return if (p.isString) Opt(p.content) else null
}

private fun JsonObject.strictBoolean(key: String): Boolean? {
    val p = get(key) as? JsonPrimitive ?: return null
    if (p.isString) return null
    return when (p.content) {
        "true" -> true
        "false" -> false
        else -> null
    }
}

private fun JsonObject.optionalStrictBoolean(key: String): Opt<Boolean>? {
    if (!containsKey(key)) return Opt(null)
    val b = strictBoolean(key) ?: return null
    return Opt(b)
}

private fun JsonObject.strictDouble(key: String): Double? {
    val p = get(key) as? JsonPrimitive ?: return null
    if (p.isString) return null
    return p.content.toDoubleOrNull()?.takeIf(Double::isFinite)
}

private fun JsonObject.nullableStrictDouble(key: String): Opt<Double>? {
    val elem = get(key) ?: return null
    if (elem === JsonNull) return Opt(null)
    val p = elem as? JsonPrimitive ?: return null
    if (p.isString) return null
    return p.content.toDoubleOrNull()?.takeIf(Double::isFinite)?.let(::Opt)
}

private fun JsonObject.strictInt(key: String): Int? {
    val d = strictDouble(key) ?: return null
    if (d % 1.0 != 0.0 || d < Int.MIN_VALUE || d > Int.MAX_VALUE) return null
    return d.toInt()
}

private fun JsonObject.optionalStrictInt(key: String): Opt<Int>? {
    if (!containsKey(key)) return Opt(null)
    val i = strictInt(key) ?: return null
    return Opt(i)
}

private fun JsonObject.strictLong(key: String): Long? {
    val p = get(key) as? JsonPrimitive ?: return null
    if (p.isString) return null
    return p.content.toLongOrNull() ?: strictDouble(key)?.takeIf { it % 1.0 == 0.0 }?.toLong()
}

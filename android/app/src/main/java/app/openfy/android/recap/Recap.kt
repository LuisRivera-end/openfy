package app.openfy.android.recap

import app.openfy.android.data.ListeningRow
import app.openfy.android.data.ListeningSessionRow
import app.openfy.android.data.Song
import app.openfy.android.playback.ListeningClock
import app.openfy.android.sync.TelemetryCodec
import app.openfy.android.ui.ArtworkUrls
import app.openfy.android.ui.OpenfyStrings
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.text.Collator
import java.text.NumberFormat
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.TextStyle
import java.util.Locale
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * On-device annual Recap engine matching `shared/utils/recap.ts` and `app/lib/recap-format.ts`.
 *
 * Timezone note:
 * Android's [ListeningClock] stores `ListeningRow.day` using `ListeningClock.ZONE`
 * (`America/Mexico_City`, UTC-6, no DST), identical to `LISTENING_TIMEZONE` on server/web.
 *
 * Room `listening` rows are aggregates per `(songId, day)` without individual session `startedAt`
 * timestamps (`lastPlayedAt` is only the day's final timestamp, not each session's start hour).
 * Therefore, summaries built solely from [ListeningRow] cannot compute hourly breakdowns (`habits.hours`
 * stays zeroed and `habits.favoriteHour` is `null`), whereas [buildRecapFromLibrary] uses non-synthetic
 * [ListeningSessionRow] entries (both local and remote) when available for `habits.hours` and
 * `habits.favoriteHour`, and also resolves `portable:<hash>` metadata when no local [Song] matches.
 */
object RecapConfig {
    const val MIN_ACTIVE_DAYS = 3
    const val MIN_LISTENED_MS = 30 * 60_000L
    const val MIN_DISTINCT_TRACKS = 5
    const val TOP_COUNT = 5
    const val TOP_NEW_COUNT = 3
    const val TIMEZONE_ID = "America/Mexico_City"
    val ZONE: ZoneId = ListeningClock.ZONE
}

enum class RecapKind {
    Month,
    Year,
}

data class RecapTotalsLite(
    val listenedMs: Long,
    val plays: Int,
    val distinctTracks: Int,
    val activeDays: Int,
)

data class RecapTotals(
    val listenedMs: Long,
    val plays: Int,
    val distinctTracks: Int,
    val distinctArtists: Int,
    val activeDays: Int,
)

data class RecapTrack(
    val key: String,
    val title: String,
    val artist: String,
    val album: String?,
    val artwork: String?,
    val source: String,
    val listenedMs: Long,
    val plays: Int,
    val song: Song? = null,
)

data class RecapGroup(
    val name: String,
    val subtitle: String,
    val id: String?,
    val artwork: String?,
    val listenedMs: Long,
    val plays: Int,
    val trackKey: String?,
)

data class RecapGenre(
    val name: String,
    val listenedMs: Long,
)

data class RecapTop(
    val tracks: List<RecapTrack>,
    val artists: List<RecapGroup>,
    val albums: List<RecapGroup>,
    val genres: List<RecapGenre>,
)

data class RecapStreak(
    val days: Int,
    val from: String,
    val to: String,
)

data class RecapBiggestDay(
    val day: String,
    val listenedMs: Long,
)

data class RecapHabits(
    val hours: List<Int>,
    val weekdays: List<Long>,
    val favoriteHour: Int?,
    val favoriteWeekday: Int?,
    val longestStreak: RecapStreak?,
    val biggestDay: RecapBiggestDay?,
)

data class RecapDiscoveries(
    val newTracks: Int,
    val newArtists: Int,
    val topNew: List<RecapTrack>,
)

data class RecapSong(val key: String, val title: String, val artist: String, val album: String, val genres: List<String>, val plays: Int)

data class RecapSummary(
    val version: Int = 1,
    val periodId: String,
    val kind: RecapKind,
    val from: String,
    val to: String,
    val timezone: String = RecapConfig.TIMEZONE_ID,
    val partial: Boolean,
    val dataFrom: String?,
    val generatedAt: Long,
    val totals: RecapTotals,
    val top: RecapTop,
    val habits: RecapHabits,
    val discoveries: RecapDiscoveries,
    val soundtrack: List<RecapSong> = emptyList(),
    val artistTracks: Int? = null,
    val highlight: RecapHighlight? = null,
)

data class RecapPeriod(
    val id: String,
    val kind: RecapKind,
    val partial: Boolean,
    val listenedMs: Long,
    val activeDays: Int,
)

data class RecapTrackMeta(
    val title: String,
    val artists: List<String>,
    val artistIds: List<String?>? = null,
    val album: String? = null,
    val albumId: String? = null,
    val artwork: String? = null,
    val genres: List<String> = emptyList(),
    val source: String = "youtube",
    val song: Song? = null,
)

/**
 * Input unit for [buildRecap].
 * - From session logs (contract tests): [startedAt] and [qualifiedAt] are epoch millis, [playsByDay] is null.
 * - From Room `ListeningRow` (on-device): [startedAt] and [qualifiedAt] are null, and [playsByDay] carries
 *   the day's qualified play count (`day -> plays`).
 */
data class RecapSessionInput(
    val trackKey: String,
    val startedAt: Long? = null,
    val qualifiedAt: Long? = null,
    val days: Map<String, Long>,
    val playsByDay: Map<String, Int>? = null,
)

data class RecapPeriodBounds(
    val kind: RecapKind,
    val from: String,
    val to: String,
)

private val PERIOD_PATTERN = Regex("^(\\d{4})(?:-(0[1-9]|1[0-2]))?$")
private val SPANISH_COLLATOR: Collator = Collator.getInstance(Locale.forLanguageTag("es"))
private val METADATA_JSON = Json { ignoreUnknownKeys = true }

fun isRecapPeriodId(value: String): Boolean = PERIOD_PATTERN.matches(value)

fun listeningDay(epochMillis: Long): String =
    Instant.ofEpochMilli(epochMillis).atZone(RecapConfig.ZONE).toLocalDate().toString()

fun listeningHour(epochMillis: Long): Int =
    Instant.ofEpochMilli(epochMillis).atZone(RecapConfig.ZONE).hour

/** 0 = Sunday .. 6 = Saturday, matching JS `Date.getUTCDay()`. */
fun weekdayOf(day: String): Int = LocalDate.parse(day).dayOfWeek.value % 7

private fun nextDay(day: String): String = LocalDate.parse(day).plusDays(1).toString()

/** Annual season `YYYY` runs from Dec 1 of `YYYY-1` through Nov 30 of `YYYY`. */
fun periodBounds(periodId: String): RecapPeriodBounds {
    val match = PERIOD_PATTERN.matchEntire(periodId)
        ?: throw IllegalArgumentException("Período de resumen no válido: $periodId")
    val year = match.groupValues[1].toInt()
    val month = match.groupValues[2]
    if (month.isEmpty()) {
        return RecapPeriodBounds(
            kind = RecapKind.Year,
            from = "${year - 1}-12-01",
            to = if (year == 2026) "2026-12-23" else "$year-11-30",
        )
    }
    val m = month.toInt()
    val last = YearMonth.of(year, m).lengthOfMonth()
    val mm = month.padStart(2, '0')
    return RecapPeriodBounds(
        kind = RecapKind.Month,
        from = "$year-$mm-01",
        to = "$year-$mm-${last.toString().padStart(2, '0')}",
    )
}

/** A month opens after it closes; an annual season opens on Dec 1 of its year. */
fun isPeriodAvailable(periodId: String, now: Long = System.currentTimeMillis()): Boolean {
    val today = listeningDay(now)
    val bounds = periodBounds(periodId)
    return if (bounds.kind == RecapKind.Month) today > bounds.to else today >= "$periodId-12-01"
}

fun isPeriodClosed(periodId: String, now: Long = System.currentTimeMillis()): Boolean =
    listeningDay(now) > periodBounds(periodId).to

private fun inRange(day: String, from: String, to: String): Boolean = day >= from && day <= to

private fun seasonOf(day: String): String {
    val year = day.substring(0, 4).toInt()
    return if (day.substring(5, 7) == "12") (year + 1).toString() else year.toString()
}

private fun firstListeningDay(sessions: List<RecapSessionInput>): String? {
    var first: String? = null
    for (session in sessions) {
        for ((day, ms) in session.days) {
            if (ms > 0L && (first == null || day < first)) {
                first = day
            }
        }
    }
    return first
}

private fun isPartial(periodId: String, firstDay: String?): Boolean {
    val bounds = periodBounds(periodId)
    return firstDay != null && firstDay > bounds.from
}

fun meetsThreshold(totals: RecapTotalsLite): Boolean =
    totals.activeDays >= RecapConfig.MIN_ACTIVE_DAYS &&
        totals.listenedMs >= RecapConfig.MIN_LISTENED_MS &&
        totals.distinctTracks >= RecapConfig.MIN_DISTINCT_TRACKS

fun periodTotals(sessions: List<RecapSessionInput>, periodId: String): RecapTotalsLite {
    val bounds = periodBounds(periodId)
    val tracks = HashSet<String>()
    val days = HashSet<String>()
    var listenedMs = 0L
    var plays = 0
    for (session in sessions) {
        var ms = 0L
        for ((day, value) in session.days) {
            if (value > 0L && inRange(day, bounds.from, bounds.to)) {
                ms += value
                days.add(day)
            }
        }
        if (ms > 0L) {
            listenedMs += ms
            tracks.add(session.trackKey)
        }
        if (session.playsByDay != null) {
            for ((day, count) in session.playsByDay) {
                if (count > 0 && inRange(day, bounds.from, bounds.to)) {
                    plays += count
                }
            }
        } else if (session.qualifiedAt != null && inRange(listeningDay(session.qualifiedAt), bounds.from, bounds.to)) {
            plays += 1
        }
    }
    return RecapTotalsLite(
        listenedMs = listenedMs,
        plays = plays,
        distinctTracks = tracks.size,
        activeDays = days.size,
    )
}

/** All periods (closed months and Dec-onward annual seasons) meeting threshold, newest first. */
fun availablePeriods(
    sessions: List<RecapSessionInput>,
    now: Long = System.currentTimeMillis(),
): List<RecapPeriod> {
    val months = HashSet<String>()
    val seasons = HashSet<String>()
    for (session in sessions) {
        for ((day, ms) in session.days) {
            if (ms > 0L && day.length >= 7) {
                months.add(day.substring(0, 7))
                seasons.add(seasonOf(day))
                if (day in "2026-12-01".."2026-12-23") seasons.add("2026")
            }
        }
    }
    val candidates = (months + seasons).filter { isPeriodAvailable(it, now) }
    val first = firstListeningDay(sessions)
    return candidates.mapNotNull { id ->
        val totals = periodTotals(sessions, id)
        if (!meetsThreshold(totals)) return@mapNotNull null
        RecapPeriod(
            id = id,
            kind = periodBounds(id).kind,
            partial = isPartial(id, first),
            listenedMs = totals.listenedMs,
            activeDays = totals.activeDays,
        )
    }.sortedWith { a, b ->
        val endCmp = periodBounds(b.id).to.compareTo(periodBounds(a.id).to)
        if (endCmp != 0) endCmp else a.id.length.compareTo(b.id.length)
    }
}

fun availableAnnualPeriods(
    rows: List<ListeningRow>,
    now: Long = System.currentTimeMillis(),
): List<RecapPeriod> = availablePeriods(fromListeningRows(rows), now).filter { it.kind == RecapKind.Year }

fun fromListeningRows(rows: List<ListeningRow>): List<RecapSessionInput> =
    rows.mapNotNull { row ->
        if (row.songId.isBlank() || row.day.length < 10) return@mapNotNull null
        if (row.listenedMs <= 0L && row.plays <= 0) return@mapNotNull null
        RecapSessionInput(
            trackKey = row.songId,
            startedAt = null,
            qualifiedAt = null,
            days = mapOf(row.day to row.listenedMs.coerceAtLeast(0L)),
            playsByDay = mapOf(row.day to row.plays.coerceAtLeast(0)),
        )
    }

fun songToRecapMeta(song: Song): RecapTrackMeta {
    val metaObj = runCatching {
        METADATA_JSON.parseToJsonElement(song.metadata) as? JsonObject
    }.getOrNull()
    val genres = (metaObj?.get("genres") as? JsonArray).orEmpty().mapNotNull {
        it.jsonPrimitive.contentOrNull?.trim()?.takeIf(String::isNotEmpty)
    }
    val artists: List<String>
    val artistIds: List<String?>?
    if (song.source == "youtube") {
        val rawArtists = (metaObj?.get("artists") as? JsonArray).orEmpty().mapNotNull {
            it.jsonPrimitive.contentOrNull?.trim()?.takeIf(String::isNotEmpty)
        }
        val refs = (metaObj?.get("artistRefs") as? JsonArray).orEmpty().mapNotNull { elem ->
            val obj = elem as? JsonObject ?: return@mapNotNull null
            val name = obj["name"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf(String::isNotEmpty)
                ?: return@mapNotNull null
            val id = obj["id"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf(String::isNotEmpty)
            name to id
        }
        artists = when {
            rawArtists.isNotEmpty() -> rawArtists
            refs.isNotEmpty() -> refs.map { it.first }
            song.artist.isNotBlank() -> listOf(song.artist.trim())
            else -> emptyList()
        }
        artistIds = when {
            refs.any { it.second != null } -> artists.map { name -> refs.firstOrNull { it.first == name }?.second }
            artists.size == 1 && !song.artistId.isNullOrBlank() -> listOf(song.artistId)
            else -> null
        }
    } else {
        artists = listOfNotNull(song.artist.trim().takeIf(String::isNotEmpty))
        artistIds = null
    }
    return RecapTrackMeta(
        title = song.title.ifBlank { song.id },
        artists = artists,
        artistIds = artistIds,
        album = song.album.trim().takeIf(String::isNotEmpty),
        albumId = song.albumId?.trim()?.takeIf(String::isNotEmpty),
        artwork = song.artwork?.trim()?.takeIf(String::isNotEmpty),
        genres = genres,
        source = song.source,
        song = song,
    )
}

private fun <T> listeningComparator(
    listenedMs: (T) -> Long,
    plays: (T) -> Int,
    name: (T) -> String,
    key: (T) -> String,
): Comparator<T> = Comparator { a, b ->
    val msCmp = listenedMs(b).compareTo(listenedMs(a))
    if (msCmp != 0) return@Comparator msCmp
    val playsCmp = plays(b).compareTo(plays(a))
    if (playsCmp != 0) return@Comparator playsCmp
    val nameCmp = SPANISH_COLLATOR.compare(name(a), name(b))
    if (nameCmp != 0) return@Comparator nameCmp
    key(a).compareTo(key(b))
}

private fun argmaxLong(values: LongArray): Int? {
    var bestIdx = -1
    var bestVal = 0L
    for (i in values.indices) {
        if (values[i] > bestVal) {
            bestVal = values[i]
            bestIdx = i
        }
    }
    return if (bestIdx >= 0) bestIdx else null
}

private data class TrackAccum(var listenedMs: Long = 0L, var plays: Int = 0)

private data class ArtistAccum(
    val name: String,
    var id: String? = null,
    var listenedMs: Long = 0L,
    var plays: Int = 0,
    var trackKey: String? = null,
    var firstDay: String,
)

private data class AlbumAccum(
    val name: String,
    val subtitle: String,
    val id: String?,
    var artwork: String? = null,
    var listenedMs: Long = 0L,
    var plays: Int = 0,
    var trackKey: String? = null,
)

fun buildRecap(
    sessions: List<RecapSessionInput>,
    periodId: String,
    resolve: (String) -> RecapTrackMeta?,
    now: Long = System.currentTimeMillis(),
    orderedSessions: List<RecapSessionInput> = sessions,
): RecapSummary {
    val bounds = periodBounds(periodId)
    val from = bounds.from
    val to = bounds.to
    val tracks = LinkedHashMap<String, TrackAccum>()
    val firstDay = HashMap<String, String>()
    val perDay = HashMap<String, Long>()
    val hoursMs = LongArray(24)
    val weekdaysMs = LongArray(7)

    for (session in sessions) {
        val key = session.trackKey
        var ms = 0L
        for ((day, value) in session.days) {
            if (value <= 0L) continue
            val existingFirst = firstDay[key]
            if (existingFirst == null || day < existingFirst) {
                firstDay[key] = day
            }
            if (!inRange(day, from, to)) continue
            ms += value
            perDay[day] = (perDay[day] ?: 0L) + value
            weekdaysMs[weekdayOf(day)] += value
        }
        val sessionPlays = if (session.playsByDay != null) {
            session.playsByDay.entries.sumOf { (day, count) ->
                if (count > 0 && inRange(day, from, to)) count else 0
            }
        } else {
            if (session.qualifiedAt != null && inRange(listeningDay(session.qualifiedAt), from, to)) 1 else 0
        }
        if (ms == 0L && sessionPlays == 0) continue
        if (session.startedAt != null && ms > 0L) {
            hoursMs[listeningHour(session.startedAt)] += ms
        }
        val acc = tracks.getOrPut(key) { TrackAccum() }
        acc.listenedMs += ms
        acc.plays += sessionPlays
    }

    val artists = LinkedHashMap<String, ArtistAccum>()
    val albums = LinkedHashMap<String, AlbumAccum>()
    val genres = LinkedHashMap<String, Long>()
    val ranked = ArrayList<RecapTrack>(tracks.size)
    val isNew = HashSet<String>()
    val resolvedMeta = HashMap<String, RecapTrackMeta>()

    for ((key, stats) in tracks) {
        val meta = resolve(key) ?: continue
        resolvedMeta[key] = meta
        val first = firstDay[key] ?: from
        if (first >= from && stats.listenedMs > 0L) {
            isNew.add(key)
        }
        val cleanArtists = meta.artists.filter { it.isNotBlank() }
        ranked.add(
            RecapTrack(
                key = key,
                title = meta.title,
                artist = cleanArtists.joinToString(", ").ifEmpty { "Artista desconocido" },
                album = meta.album,
                artwork = meta.artwork,
                source = meta.source,
                listenedMs = stats.listenedMs,
                plays = stats.plays,
                song = meta.song,
            )
        )
        for (name in cleanArtists.toSet()) {
            val group = artists[name]
            if (group == null) {
                artists[name] = ArtistAccum(
                    name = name,
                    listenedMs = stats.listenedMs,
                    plays = stats.plays,
                    firstDay = first,
                )
            } else {
                group.listenedMs += stats.listenedMs
                group.plays += stats.plays
                if (first < group.firstDay) group.firstDay = first
            }
        }
        if (!meta.album.isNullOrBlank()) {
            val firstArtist = meta.artists.firstOrNull().orEmpty()
            val albumKey = meta.albumId ?: "${meta.album}|$firstArtist"
            val group = albums.getOrPut(albumKey) {
                AlbumAccum(
                    name = meta.album,
                    subtitle = firstArtist,
                    id = meta.albumId,
                )
            }
            group.listenedMs += stats.listenedMs
            group.plays += stats.plays
        }
        for (genre in meta.genres.filter { it.isNotBlank() }.toSet()) {
            genres[genre] = (genres[genre] ?: 0L) + stats.listenedMs
        }
    }

    ranked.sortWith(listeningComparator({ it.listenedMs }, { it.plays }, { it.title }, { it.key }))

    // Groups inherit id, artwork and trackKey from their highest-ranked track.
    for (track in ranked) {
        val meta = resolvedMeta[track.key] ?: continue
        meta.artists.forEachIndexed { index, name ->
            val group = artists[name] ?: return@forEachIndexed
            if (group.id == null) group.id = meta.artistIds?.getOrNull(index)
            if (group.trackKey == null) group.trackKey = track.key
        }
        if (!meta.album.isNullOrBlank()) {
            val firstArtist = meta.artists.firstOrNull().orEmpty()
            val albumKey = meta.albumId ?: "${meta.album}|$firstArtist"
            val group = albums[albumKey]
            if (group != null) {
                if (group.artwork == null) group.artwork = track.artwork
                if (group.trackKey == null) group.trackKey = track.key
            }
        }
    }

    val groupOrder = listeningComparator<RecapGroup>(
        { it.listenedMs },
        { it.plays },
        { it.name },
        { "${it.name}|${it.subtitle}" },
    )
    val artistGroups = artists.values.map {
        RecapGroup(
            name = it.name,
            subtitle = "",
            id = it.id,
            artwork = null,
            listenedMs = it.listenedMs,
            plays = it.plays,
            trackKey = it.trackKey,
        )
    }.sortedWith(groupOrder)
    val albumGroups = albums.values.map {
        RecapGroup(
            name = it.name,
            subtitle = it.subtitle,
            id = it.id,
            artwork = it.artwork,
            listenedMs = it.listenedMs,
            plays = it.plays,
            trackKey = it.trackKey,
        )
    }.sortedWith(groupOrder)
    val genreList = genres.entries.map { RecapGenre(it.key, it.value) }
        .sortedWith(listeningComparator({ it.listenedMs }, { 0 }, { it.name }, { it.name }))

    val activeDays = perDay.keys.sorted()
    var longestStreak: RecapStreak? = null
    var idx = 0
    while (idx < activeDays.size) {
        var end = idx
        while (end + 1 < activeDays.size && activeDays[end + 1] == nextDay(activeDays[end])) {
            end++
        }
        val days = end - idx + 1
        if (longestStreak == null || days > longestStreak.days) {
            longestStreak = RecapStreak(days, activeDays[idx], activeDays[end])
        }
        idx = end + 1
    }
    var biggestDay: RecapBiggestDay? = null
    for (day in activeDays) {
        val ms = perDay[day] ?: 0L
        if (biggestDay == null || ms > biggestDay.listenedMs) {
            biggestDay = RecapBiggestDay(day, ms)
        }
    }

    val totals = periodTotals(sessions, periodId)
    val dataFrom = firstListeningDay(sessions)
    val hoursRounded = hoursMs.map { (it / 60_000.0).roundToInt() }

    val candidates = ranked.filter { it.listenedMs > 0 }
    val leader = artistGroups.firstOrNull()?.name
    val artistSongs = candidates.filter { leader != null && resolvedMeta[it.key]?.artists?.contains(leader) == true }
    val genre = genreList.firstOrNull()?.name
    val selected = (candidates.take(24) + artistSongs.take(3) +
        candidates.filter { genre != null && resolvedMeta[it.key]?.genres?.contains(genre) == true }.take(3) +
        candidates.filter { it.album == albumGroups.firstOrNull()?.name }.take(3) +
        candidates.sortedByDescending { it.plays }.take(2)).map { it.key }.toSet()
    return RecapSummary(
        highlight = annualHighlight(sessions, orderedSessions, ranked, firstDay, bounds, now),
        artistTracks = artistSongs.size,
        soundtrack = candidates.filter { it.key in selected }.map {
            RecapSong(it.key, it.title, it.artist, it.album.orEmpty(), resolvedMeta[it.key]?.genres.orEmpty(), it.plays)
        },
        version = 1,
        periodId = periodId,
        kind = bounds.kind,
        from = from,
        to = to,
        timezone = RecapConfig.TIMEZONE_ID,
        partial = isPartial(periodId, dataFrom),
        dataFrom = dataFrom,
        generatedAt = now,
        totals = RecapTotals(
            listenedMs = totals.listenedMs,
            plays = totals.plays,
            distinctTracks = totals.distinctTracks,
            distinctArtists = artists.values.count { it.listenedMs > 0L },
            activeDays = totals.activeDays,
        ),
        top = RecapTop(
            tracks = ranked.take(RecapConfig.TOP_COUNT),
            artists = artistGroups.take(RecapConfig.TOP_COUNT),
            albums = albumGroups.take(RecapConfig.TOP_COUNT),
            genres = genreList.take(RecapConfig.TOP_COUNT),
        ),
        habits = RecapHabits(
            hours = hoursRounded,
            weekdays = weekdaysMs.toList(),
            favoriteHour = argmaxLong(hoursMs),
            favoriteWeekday = argmaxLong(weekdaysMs),
            longestStreak = longestStreak,
            biggestDay = biggestDay,
        ),
        discoveries = RecapDiscoveries(
            newTracks = isNew.size,
            newArtists = artists.values.count { it.firstDay >= from && it.listenedMs > 0L },
            topNew = ranked.filter { it.key in isNew }.take(RecapConfig.TOP_NEW_COUNT),
        ),
    )
}

fun sessionEntryToRecapMeta(entryJson: String): RecapTrackMeta? {
    val obj = runCatching { METADATA_JSON.parseToJsonElement(entryJson) as? JsonObject }.getOrNull() ?: return null
    return when (obj["source"]?.jsonPrimitive?.contentOrNull) {
        "portable" -> {
            val hash = obj["hash"]?.jsonPrimitive?.contentOrNull?.trim()?.lowercase(Locale.ROOT)
                ?.takeIf { it.isNotEmpty() } ?: return null
            val title = obj["title"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
                ?: "portable:$hash"
            val artist = obj["artist"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
            val album = obj["album"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
            RecapTrackMeta(
                title = title,
                artists = listOfNotNull(artist),
                album = album,
                source = "portable",
                song = null,
            )
        }
        "youtube" -> {
            val songObj = obj["song"] as? JsonObject ?: return null
            val videoId = songObj["videoId"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
                ?: return null
            val genres = (songObj["genres"] as? JsonArray).orEmpty().mapNotNull {
                it.jsonPrimitive.contentOrNull?.trim()?.takeIf(String::isNotEmpty)
            }
            val rawArtists = (songObj["artists"] as? JsonArray).orEmpty().mapNotNull {
                it.jsonPrimitive.contentOrNull?.trim()?.takeIf(String::isNotEmpty)
            }
            val refs = (songObj["artistRefs"] as? JsonArray).orEmpty().mapNotNull { elem ->
                val refObj = elem as? JsonObject ?: return@mapNotNull null
                val name = refObj["name"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf(String::isNotEmpty)
                    ?: return@mapNotNull null
                val id = refObj["id"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf(String::isNotEmpty)
                name to id
            }
            val artists = if (rawArtists.isNotEmpty()) rawArtists else refs.map { it.first }
            val artistIds = if (refs.any { it.second != null }) {
                artists.map { name -> refs.firstOrNull { it.first == name }?.second }
            } else null
            RecapTrackMeta(
                title = songObj["title"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
                    ?: "youtube:$videoId",
                artists = artists,
                artistIds = artistIds,
                album = songObj["album"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf(String::isNotEmpty),
                albumId = songObj["albumId"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf(String::isNotEmpty),
                artwork = songObj["artwork"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf(String::isNotEmpty),
                genres = genres,
                source = "youtube",
                song = null,
            )
        }
        else -> null
    }
}

fun buildRecapFromLibrary(
    rows: List<ListeningRow>,
    songMap: Map<String, Song>,
    periodId: String,
    now: Long = System.currentTimeMillis(),
    sessions: List<ListeningSessionRow> = emptyList(),
): RecapSummary? {
    if (!isRecapPeriodId(periodId) || !isPeriodAvailable(periodId, now)) return null
    val inputs = fromListeningRows(rows)
    if (!meetsThreshold(periodTotals(inputs, periodId))) return null
    val fallbackMeta = HashMap<String, RecapTrackMeta>()
    for (session in sessions) {
        if (session.trackKey !in songMap && session.trackKey !in fallbackMeta) {
            sessionEntryToRecapMeta(session.entryJson)?.let { fallbackMeta[session.trackKey] = it }
        }
    }
    val resolve: (String) -> RecapTrackMeta? = { key -> songMap[key]?.let(::songToRecapMeta) ?: fallbackMeta[key] }
    // Room daily totals include legacy listens. Only individual events can prove a run.
    val realSessions = sessions.filterNot { it.synthetic }.map {
        RecapSessionInput(it.trackKey, it.startedAt, it.qualifiedAt, TelemetryCodec.decodeDays(it.daysJson))
    }
    val base = buildRecap(inputs, periodId, resolve, now, orderedSessions = realSessions)
    if (realSessions.isEmpty()) return base
    val bounds = periodBounds(periodId)
    val hoursMs = LongArray(24)
    for (session in realSessions) {
        val days = session.days
        var ms = 0L
        for ((day, value) in days) {
            if (value > 0L && inRange(day, bounds.from, bounds.to)) {
                ms += value
            }
        }
        if (ms > 0L) {
            hoursMs[listeningHour(requireNotNull(session.startedAt))] += ms
        }
    }
    val favoriteHour = argmaxLong(hoursMs) ?: return base
    return base.copy(
        habits = base.habits.copy(
            hours = hoursMs.map { (it / 60_000.0).roundToInt() },
            favoriteHour = favoriteHour,
        )
    )
}

// ---------------------------------------------------------------------------
// Story slide specs, home eligibility & formatting (port of recap-format.ts)
// ---------------------------------------------------------------------------

enum class StoryTone {
    Emerald,
    Violet,
    Indigo,
    Crimson,
    Forest,
    Amber,
    Ocean,
    Signature,
}

enum class RecapSlideKind(val id: String) {
    Intro("intro"),
    Minutes("minutes"),
    TopTrack("topTrack"),
    TopTracks("topTracks"),
    TopArtist("topArtist"),
    TopArtists("topArtists"),
    TopAlbum("topAlbum"),
    TopAlbums("topAlbums"),
    TopGenres("topGenres"),
    Hour("hour"),
    Weekday("weekday"),
    Streak("streak"),
    Discoveries("discoveries"),
    Summary("summary"),
}

data class RecapSlideSpec(
    val id: RecapSlideKind,
    val tone: StoryTone,
    val dwellMs: Long?,
    val trackKey: String?,
)

fun isHomePeriodEligible(period: RecapPeriod, now: Long = System.currentTimeMillis()): Boolean {
    if (period.kind != RecapKind.Year) return false
    val year = parsePeriodParts(period.id).year
    val today = listeningDay(now)
    return today >= "$year-12-01" && today <= "$year-12-31"
}

fun isFirstHistoryPeriod(summary: RecapSummary): Boolean =
    summary.dataFrom != null && summary.dataFrom >= summary.from

fun hasDiscoveries(summary: RecapSummary): Boolean {
    if (summary.highlight != null) return true
    if (isFirstHistoryPeriod(summary)) return false
    val d = summary.discoveries
    return d.newTracks > 0 || d.newArtists > 0 || d.topNew.isNotEmpty()
}

fun buildStorySlides(summary: RecapSummary): List<RecapSlideSpec> {
    val leadKey = summary.top.tracks.firstOrNull()?.key
    val artist = summary.top.artists.firstOrNull()
    val album = summary.top.albums.firstOrNull()
    val slides = mutableListOf(
        RecapSlideSpec(RecapSlideKind.Intro, StoryTone.Emerald, 5_200L, leadKey),
        RecapSlideSpec(RecapSlideKind.Minutes, StoryTone.Violet, 6_000L, leadKey),
    )
    if (summary.top.tracks.isNotEmpty()) {
        slides += RecapSlideSpec(RecapSlideKind.TopTrack, StoryTone.Emerald, 6_000L, leadKey)
    }
    if (summary.top.tracks.size > 1) {
        slides += RecapSlideSpec(RecapSlideKind.TopTracks, StoryTone.Ocean, 6_000L, leadKey)
    }
    if (artist != null) {
        slides += RecapSlideSpec(RecapSlideKind.TopArtist, StoryTone.Indigo, 9_000L, artist.trackKey)
    }
    if (summary.top.artists.isNotEmpty()) {
        slides += RecapSlideSpec(RecapSlideKind.TopArtists, StoryTone.Indigo, 6_000L, artist?.trackKey)
    }
    if (album != null) {
        slides += RecapSlideSpec(RecapSlideKind.TopAlbum, StoryTone.Crimson, 9_000L, album.trackKey)
    }
    if (summary.top.albums.isNotEmpty()) {
        slides += RecapSlideSpec(RecapSlideKind.TopAlbums, StoryTone.Crimson, 6_000L, album?.trackKey)
    }
    if (summary.top.genres.isNotEmpty()) {
        slides += RecapSlideSpec(RecapSlideKind.TopGenres, StoryTone.Forest, 6_000L, null)
    }
    if (summary.habits.favoriteHour != null) {
        slides += RecapSlideSpec(RecapSlideKind.Hour, StoryTone.Violet, 6_000L, null)
    }
    if (summary.habits.favoriteWeekday != null) {
        slides += RecapSlideSpec(RecapSlideKind.Weekday, StoryTone.Indigo, 6_000L, null)
    }
    if (summary.habits.longestStreak != null || summary.habits.biggestDay != null) {
        slides += RecapSlideSpec(RecapSlideKind.Streak, StoryTone.Forest, 6_000L, null)
    }
    if (hasDiscoveries(summary)) {
        slides += RecapSlideSpec(RecapSlideKind.Discoveries, StoryTone.Amber,
            if (summary.highlight != null) 8_500L else 6_000L, summary.highlight?.track?.key)
    }
    slides += RecapSlideSpec(RecapSlideKind.Summary, StoryTone.Signature, null, leadKey)
    return slides
}

fun contiguousTrackDwellMs(slides: List<RecapSlideSpec>, index: Int): Long {
    val current = slides.getOrNull(index) ?: return 0L
    val key = current.trackKey ?: return 0L
    val dwell = current.dwellMs ?: return 0L
    var total = dwell
    for (i in (index + 1) until slides.size) {
        val next = slides[i]
        if (next.trackKey != key || next.dwellMs == null) break
        total += next.dwellMs
    }
    return total
}

data class RecapPeriodParts(val kind: RecapKind, val year: Int, val month: Int?)

fun parsePeriodParts(periodId: String): RecapPeriodParts {
    val match = PERIOD_PATTERN.matchEntire(periodId)
        ?: return RecapPeriodParts(RecapKind.Year, LocalDate.now(RecapConfig.ZONE).year, null)
    val year = match.groupValues[1].toInt()
    val m = match.groupValues[2].takeIf { it.isNotEmpty() }?.toInt()
    return RecapPeriodParts(if (m != null) RecapKind.Month else RecapKind.Year, year, m)
}

fun minutesFromMs(ms: Long): Int =
    if (ms <= 0L) 0 else (ms / 60_000.0).roundToInt()

fun formatInteger(value: Int, localeTag: String): String =
    NumberFormat.getIntegerInstance(Locale.forLanguageTag(localeTag)).format(value)

fun formatMinutes(ms: Long, localeTag: String): String =
    formatInteger(minutesFromMs(ms), localeTag)

internal fun formatMinutesText(minutes: Int, localeTag: String, strings: OpenfyStrings): String =
    strings.tp("recap.meta.minuteFull", minutes, "count" to formatInteger(minutes, localeTag))

data class HoursMinutesParts(
    val hasHours: Boolean,
    val hoursText: String,
    val minutesText: String,
)

internal fun formatHoursMinutesParts(ms: Long, localeTag: String, strings: OpenfyStrings): HoursMinutesParts {
    val total = minutesFromMs(ms)
    val hours = total / 60
    val mins = total % 60
    return HoursMinutesParts(
        hasHours = hours > 0,
        hoursText = strings.tp("recap.meta.hourFull", hours, "count" to formatInteger(hours, localeTag)),
        minutesText = formatMinutesText(mins, localeTag, strings),
    )
}

fun formatHourLabel(hour: Int): String {
    val normalized = ((hour % 24) + 24) % 24
    return "${normalized.toString().padStart(2, '0')}:00"
}

fun capitalizeFirst(value: String, localeTag: String): String {
    if (value.isEmpty()) return value
    val locale = Locale.forLanguageTag(localeTag)
    return value.substring(0, 1).uppercase(locale) + value.substring(1)
}

fun monthName(year: Int, month: Int, localeTag: String, short: Boolean = false): String {
    val locale = Locale.forLanguageTag(localeTag)
    val style = if (short) TextStyle.SHORT else TextStyle.FULL
    val raw = LocalDate.of(year, month, 15).month.getDisplayName(style, locale)
    return if (short) raw.trimEnd('.') else raw
}

internal fun formatPeriodLabel(periodId: String, partial: Boolean, localeTag: String, strings: OpenfyStrings): String {
    val parts = parsePeriodParts(periodId)
    if (parts.kind == RecapKind.Year || parts.month == null) {
        return if (partial) strings.t("recap.partialTitle", "year" to parts.year) else parts.year.toString()
    }
    val name = capitalizeFirst(monthName(parts.year, parts.month, localeTag), localeTag)
    return "$name ${parts.year}"
}

fun formatPeriodReadySubject(periodId: String, localeTag: String): String {
    val parts = parsePeriodParts(periodId)
    if (parts.kind == RecapKind.Year || parts.month == null) return parts.year.toString()
    val raw = monthName(parts.year, parts.month, localeTag)
    return if (localeTag.startsWith("en")) capitalizeFirst(raw, localeTag)
    else raw.lowercase(Locale.forLanguageTag(localeTag))
}

fun formatDayMonth(isoDay: String, localeTag: String, compact: Boolean = false): String {
    val date = LocalDate.parse(isoDay)
    val m = monthName(date.year, date.monthValue, localeTag, short = compact)
    return if (localeTag.startsWith("es")) {
        if (compact) "${date.dayOfMonth} $m" else "${date.dayOfMonth} de $m"
    } else {
        "$m ${date.dayOfMonth}"
    }
}

fun formatDateRange(from: String, to: String, localeTag: String, compact: Boolean = false): String {
    val start = LocalDate.parse(from)
    val end = LocalDate.parse(to)
    val sameYear = start.year == end.year
    val sameMonth = sameYear && start.monthValue == end.monthValue
    if (localeTag.startsWith("es")) {
        if (sameMonth) {
            val m = monthName(start.year, start.monthValue, localeTag)
            return if (compact) "${start.dayOfMonth} al ${end.dayOfMonth} de $m"
            else "Del ${start.dayOfMonth} al ${end.dayOfMonth} de $m de ${start.year}"
        }
        val startLabel = formatDayMonth(from, localeTag, compact)
        val endLabel = formatDayMonth(to, localeTag, compact)
        return if (compact) "$startLabel – $endLabel" else "Del $startLabel al $endLabel de ${end.year}"
    }
    if (sameMonth) {
        val m = monthName(start.year, start.monthValue, localeTag, short = compact)
        return if (compact) "$m ${start.dayOfMonth}–${end.dayOfMonth}"
        else "$m ${start.dayOfMonth}–${end.dayOfMonth}, ${start.year}"
    }
    val startLabel = formatDayMonth(from, localeTag, compact = true)
    val endLabel = formatDayMonth(to, localeTag, compact = true)
    return if (compact) "$startLabel – $endLabel" else "$startLabel – $endLabel, ${end.year}"
}

fun formatStreakSpan(from: String, to: String, localeTag: String, compact: Boolean = false): Pair<String, String> {
    val start = LocalDate.parse(from)
    val end = LocalDate.parse(to)
    return if (localeTag.startsWith("es") && start.year == end.year && start.monthValue == end.monthValue) {
        start.dayOfMonth.toString() to formatDayMonth(to, localeTag, compact)
    } else {
        formatDayMonth(from, localeTag, compact) to formatDayMonth(to, localeTag, compact)
    }
}

data class StreakCalendarMonth(val year: Int, val month: Int, val count: Int)

fun streakCalendarMonth(summary: RecapSummary): StreakCalendarMonth {
    val parts = parsePeriodParts(summary.periodId)
    val refIso = summary.habits.longestStreak?.from ?: summary.habits.biggestDay?.day ?: summary.from
    val refDate = runCatching { LocalDate.parse(refIso) }.getOrNull()
    val year = if (parts.month != null) parts.year else (refDate?.year ?: parts.year)
    val month = parts.month ?: refDate?.monthValue ?: 1
    return StreakCalendarMonth(year, month, YearMonth.of(year, month).lengthOfMonth())
}

fun collectCoverUrls(summary: RecapSummary?, size: Int = 512, max: Int = 4): List<String> {
    if (summary == null) return emptyList()
    val seen = LinkedHashSet<String>()
    val urls = mutableListOf<String>()
    val candidates = buildList {
        addAll(summary.top.tracks.map { it.artwork })
        addAll(summary.top.albums.map { it.artwork })
        addAll(summary.top.artists.map { it.artwork })
        addAll(summary.discoveries.topNew.map { it.artwork })
    }
    for (raw in candidates) {
        if (raw.isNullOrBlank()) continue
        val resolved = ArtworkUrls.sized(raw, size) ?: continue
        if (seen.add(resolved)) {
            urls.add(resolved)
            if (urls.size >= max) break
        }
    }
    return urls
}

// ---------------------------------------------------------------------------
// Gradient color helpers (port of clampGradientColor / normalizeTrackGradientColor)
// ---------------------------------------------------------------------------

private const val OPENFY_GRADIENT_ACCENT = "#1ed760"
private val HEX_COLOR_PATTERN = Regex("^#?([0-9a-fA-F]{6})$")

private fun parseHexRgbTriplet(hexColor: String): Triple<Int, Int, Int>? {
    val match = HEX_COLOR_PATTERN.matchEntire(hexColor.trim()) ?: return null
    val value = match.groupValues[1].toInt(16)
    return Triple((value shr 16) and 255, (value shr 8) and 255, value and 255)
}

private data class HslColor(val h: Double, val s: Double, val l: Double, val d: Double)

private fun rgbToHsl(r: Int, g: Int, b: Int): HslColor {
    val nr = r / 255.0
    val ng = g / 255.0
    val nb = b / 255.0
    val max = maxOf(nr, ng, nb)
    val min = minOf(nr, ng, nb)
    val d = max - min
    val l = (max + min) / 2.0
    var h = 0.0
    var s = 0.0
    if (d != 0.0) {
        s = if (l > 0.5) d / (2.0 - max - min) else d / (max + min)
        h = when (max) {
            nr -> ((ng - nb) / d + (if (ng < nb) 6.0 else 0.0)) / 6.0
            ng -> ((nb - nr) / d + 2.0) / 6.0
            else -> ((nr - ng) / d + 4.0) / 6.0
        }
    }
    return HslColor(h, s, l, d)
}

private fun hslToHex(h: Double, s: Double, l: Double, useFloor: Boolean = false): String {
    val q = if (l < 0.5) l * (1.0 + s) else l + s - l * s
    val p = 2.0 * l - q
    fun hue2rgb(t: Double): Double {
        var n = t
        if (n < 0.0) n += 1.0
        if (n > 1.0) n -= 1.0
        return when {
            n < 1.0 / 6.0 -> p + (q - p) * 6.0 * n
            n < 0.5 -> q
            n < 2.0 / 3.0 -> p + (q - p) * (2.0 / 3.0 - n) * 6.0
            else -> p
        }
    }
    val outR = if (s == 0.0) l else hue2rgb(h + 1.0 / 3.0)
    val outG = if (s == 0.0) l else hue2rgb(h)
    val outB = if (s == 0.0) l else hue2rgb(h - 1.0 / 3.0)
    fun toByteHex(c: Double): String {
        val scaled = c.coerceIn(0.0, 1.0) * 255.0
        val v = if (useFloor) floor(scaled).toInt() else scaled.roundToInt()
        return v.coerceIn(0, 255).toString(16).padStart(2, '0')
    }
    return "#${toByteHex(outR)}${toByteHex(outG)}${toByteHex(outB)}"
}

fun clampGradientColor(hexColor: String, maxLightness: Double = 0.35): String {
    val rgb = parseHexRgbTriplet(hexColor) ?: return hexColor
    val (h, s, l, _) = rgbToHsl(rgb.first, rgb.second, rgb.third)
    if (l <= maxLightness) return "#${hexColor.trim().removePrefix("#").lowercase(Locale.ROOT)}"
    return hslToHex(h, s, max(0.0, maxLightness), useFloor = true)
}

fun normalizeTrackGradientColor(
    hexColor: String,
    minSaturation: Double = 0.55,
    minLightness: Double = 0.28,
    maxLightness: Double = 0.40,
    grayAccent: String = OPENFY_GRADIENT_ACCENT,
): String {
    val rgb = parseHexRgbTriplet(hexColor) ?: return hexColor
    var hsl = rgbToHsl(rgb.first, rgb.second, rgb.third)
    if (hsl.s < 0.12 || hsl.d < 0.035) {
        val accentRgb = parseHexRgbTriplet(grayAccent) ?: parseHexRgbTriplet(OPENFY_GRADIENT_ACCENT)!!
        hsl = rgbToHsl(accentRgb.first, accentRgb.second, accentRgb.third)
    }
    val targetS = min(1.0, max(hsl.s, minSaturation + 0.01))
    val guardL = if (maxLightness - minLightness >= 0.02) 0.005 else 0.0
    val targetL = min(maxLightness - guardL, max(minLightness + guardL, hsl.l))
    return hslToHex(hsl.h, targetS, targetL)
}

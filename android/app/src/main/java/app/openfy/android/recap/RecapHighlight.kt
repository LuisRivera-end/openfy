package app.openfy.android.recap

import java.time.LocalDate

data class RecapHighlight(
    val kind: String,
    val track: RecapTrack,
    val plays: Int,
    val previousPlays: Int,
    val from: String,
    val to: String,
    val firstListenMs: Long? = null,
)

internal fun annualHighlight(
    sessions: List<RecapSessionInput>,
    orderedSessions: List<RecapSessionInput>,
    tracks: List<RecapTrack>,
    first: Map<String, String>,
    period: RecapPeriodBounds,
    now: Long,
): RecapHighlight? {
    if (period.kind != RecapKind.Year || tracks.isEmpty() || first.isEmpty()) return null
    val from = maxOf(period.from, first.values.minOrNull() ?: return null)
    val to = minOf(period.to, listeningDay(now))
    val byKey = tracks.associateBy { it.key }
    val initial = mutableMapOf<String, RecapSessionInput>()
    val events = orderedSessions.asSequence()
        .filter { it.startedAt != null && it.playsByDay == null }
        .filter { it.days.any { (day, ms) -> day in from..to && ms > 0 } ||
            it.qualifiedAt?.let { at -> listeningDay(at) in from..to } == true }
        .sortedWith(compareBy({ it.startedAt }, { it.trackKey }))
    var runKey = ""
    var runFrom = ""
    var run = 0
    var best: RecapHighlight? = null
    for (session in events) {
        val key = session.trackKey
        initial.putIfAbsent(key, session)
        if (key != runKey) {
            runKey = key
            run = 0
        }
        val day = session.qualifiedAt?.let(::listeningDay) ?: continue
        if (day !in from..to) continue
        val track = byKey[key] ?: continue
        if (run == 0) runFrom = day
        run++
        if (run >= 3 && run > (best?.plays ?: 0)) {
            best = RecapHighlight("loop", track, run, 0, runFrom, day)
        }
    }
    if (best != null) return best

    val earliest = LocalDate.parse(from).toEpochDay()
    val end = LocalDate.parse(to).toEpochDay()
    if (end < earliest + 13) return null
    val daily = mutableMapOf<String, MutableMap<Long, Int>>()
    fun add(key: String, day: String, count: Int) {
        if (count <= 0 || day !in from..to || key !in byKey) return
        val counts = daily.getOrPut(key) { mutableMapOf() }
        val n = LocalDate.parse(day).toEpochDay()
        counts[n] = (counts[n] ?: 0) + count
    }
    for (session in sessions) {
        if (session.playsByDay != null) {
            session.playsByDay.forEach { (day, count) -> add(session.trackKey, day, count) }
        } else {
            session.qualifiedAt?.let { add(session.trackKey, listeningDay(it), 1) }
        }
    }
    for ((key, counts) in daily) {
        var plays = 0
        var previous = 0
        val last = minOf(end, counts.keys.maxOrNull()!! + 6)
        for (i in counts.keys.minOrNull()!!..last) {
            val outgoing = counts[i - 7] ?: 0
            plays += (counts[i] ?: 0) - outgoing
            previous += outgoing - (counts[i - 14] ?: 0)
            if (i < earliest + 13 || plays <= previous) continue
            val day = LocalDate.ofEpochDay(i).toString()
            val old = best
            if (old != null) {
                val gain = plays - previous
                val prior = old.plays - old.previousPlays
                if (gain < prior || (gain == prior && (plays < old.plays ||
                        (plays == old.plays && (day > old.to || (day == old.to && key >= old.track.key)))))) continue
            }
            val start = LocalDate.ofEpochDay(i - 6).toString()
            val short = initial[key]?.let {
                val firstDay = listeningDay(requireNotNull(it.startedAt))
                if (it.qualifiedAt == null && firstDay == first[key] && firstDay < start) {
                    it.days.values.sum().takeIf { ms -> ms in 1000L until 30000L }
                } else null
            }
            best = RecapHighlight("obsession", byKey.getValue(key), plays, previous, start, day, short)
        }
    }
    return best
}

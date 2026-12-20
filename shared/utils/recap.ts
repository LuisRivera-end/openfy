import type { LibraryItem } from '../types/music'
import type { ListeningSession } from '../types/telemetry'
import type { RecapGroup, RecapHighlight, RecapKind, RecapPeriodId, RecapSummary, RecapTrack } from '../types/recap'
import { LISTENING_TIMEZONE, listeningDay } from './telemetry'
import { playbackKey } from './playback'

/** Minimum listening for a period to get a recap. Pinned by tests/fixtures/recap-contract.json. */
export const RECAP_THRESHOLD = { activeDays: 3, listenedMs: 30 * 60000, distinctTracks: 5 } as const
export const RECAP_TOP = 5
export const RECAP_TOP_NEW = 3

/** What a track key resolves to. `artists` are credited one by one; `artistIds`, when present, is parallel to `artists` (YouTube channel ids, null when unknown). */
export interface RecapTrackMeta {
  title: string; artists: string[]; artistIds?: (string | null)[]; album: string | null; albumId: string | null; artwork: string | null
  genres: string[]; source: 'local' | 'youtube'; item: LibraryItem | null
}
export type RecapResolver = (key: string) => RecapTrackMeta | null

const periodPattern = /^(\d{4})(?:-(0[1-9]|1[0-2]))?$/
export function isRecapPeriodId(value: string): value is RecapPeriodId { return periodPattern.test(value) }

/** A year is the annual season: December 1 of YYYY-1 through November 30 of YYYY, extended once through December 23 in 2026. */
export function periodBounds(periodId: RecapPeriodId): { kind: RecapKind; from: string; to: string } {
  const match = periodPattern.exec(periodId)
  if (!match) throw new Error('Período de resumen no válido.')
  const [, year, month] = match
  if (!month) return { kind: 'year', from: `${Number(year) - 1}-12-01`, to: year === '2026' ? '2026-12-23' : `${year}-11-30` }
  const last = new Date(Date.UTC(Number(year), Number(month), 0)).getUTCDate()
  return { kind: 'month', from: `${year}-${month}-01`, to: `${year}-${month}-${String(last).padStart(2, '0')}` }
}

/** A month opens once it has closed; a season opens on its December 1 (the day after November 30 closes it). */
export function isPeriodAvailable(periodId: RecapPeriodId, now = Date.now()) {
  const today = listeningDay(now)
  const { kind, to } = periodBounds(periodId)
  return kind === 'month' ? today > to : today >= `${periodId}-12-01`
}
export function isPeriodClosed(periodId: RecapPeriodId, now = Date.now()) { return listeningDay(now) > periodBounds(periodId).to }

const inRange = (day: string, from: string, to: string) => day >= from && day <= to

export interface RecapTotalsLite { listenedMs: number; plays: number; distinctTracks: number; activeDays: number }
/** Totals that need no metadata: enough for the threshold and the period list. */
export function periodTotals(sessions: readonly ListeningSession[], periodId: RecapPeriodId): RecapTotalsLite {
  const { from, to } = periodBounds(periodId)
  const tracks = new Set<string>(); const days = new Set<string>()
  let listenedMs = 0; let plays = 0
  for (const session of sessions) {
    let ms = 0
    for (const [day, value] of Object.entries(session.days)) if (value > 0 && inRange(day, from, to)) { ms += value; days.add(day) }
    if (ms > 0) { listenedMs += ms; tracks.add(playbackKey(session.entry)) }
    if (session.qualifiedAt !== null && inRange(listeningDay(session.qualifiedAt), from, to)) plays++
  }
  return { listenedMs, plays, distinctTracks: tracks.size, activeDays: days.size }
}
export function meetsThreshold(totals: RecapTotalsLite) {
  return totals.activeDays >= RECAP_THRESHOLD.activeDays && totals.listenedMs >= RECAP_THRESHOLD.listenedMs && totals.distinctTracks >= RECAP_THRESHOLD.distinctTracks
}

/** Every period (closed months, December-onward years) that currently qualifies, newest first. */
export function availablePeriods(sessions: readonly ListeningSession[], now = Date.now()) {
  const months = new Set<string>(); const seasons = new Set<string>()
  for (const session of sessions) for (const [day, ms] of Object.entries(session.days)) {
    if (ms <= 0) continue
    months.add(day.slice(0, 7))
    seasons.add(seasonOf(day))
    // The extended season overlaps the normal opening of 2027.
    if (day >= '2026-12-01' && day <= '2026-12-23') seasons.add('2026')
  }
  const candidates = new Set<string>([...months, ...seasons])
  const first = firstListeningDay(sessions)
  return [...candidates].filter(id => isPeriodAvailable(id, now)).map(id => {
    const totals = periodTotals(sessions, id)
    return { id, kind: periodBounds(id).kind, partial: isPartial(id, first), listenedMs: totals.listenedMs, activeDays: totals.activeDays, totals }
  }).filter(period => meetsThreshold(period.totals))
    .sort((a, b) => periodEnd(b.id).localeCompare(periodEnd(a.id)) || a.id.length - b.id.length)
    .map(({ totals: _, ...period }) => period)
}
const periodEnd = (id: string) => periodBounds(id).to
function firstListeningDay(sessions: readonly ListeningSession[]) {
  let first: string | null = null
  for (const session of sessions) for (const [day, ms] of Object.entries(session.days)) if (ms > 0 && (!first || day < first)) first = day
  return first
}
/** Partial when listening data begins after the period starts. */
function isPartial(periodId: string, first: string | null) {
  const { from } = periodBounds(periodId)
  return first !== null && first > from
}

/** The annual season a listening day belongs to: December days open the next season. */
function seasonOf(day: string) {
  const year = Number(day.slice(0, 4))
  return day.slice(5, 7) === '12' ? String(year + 1) : day.slice(0, 4)
}

const hourFormat = new Intl.DateTimeFormat('en-US', { timeZone: LISTENING_TIMEZONE, hour: 'numeric', hourCycle: 'h23' })
export function listeningHour(at: number) { return Number(hourFormat.formatToParts(at).find(part => part.type === 'hour')!.value) % 24 }
export function weekdayOf(day: string) { return new Date(day + 'T12:00:00Z').getUTCDay() }
function nextDay(day: string) { const date = new Date(day + 'T12:00:00Z'); date.setUTCDate(date.getUTCDate() + 1); return date.toISOString().slice(0, 10) }

/** Deterministic ranking: minutes, then plays, then name, then key. */
function byListening<T extends { listenedMs: number; plays?: number }>(name: (value: T) => string, key: (value: T) => string) {
  return (a: T, b: T) => b.listenedMs - a.listenedMs || (b.plays || 0) - (a.plays || 0) || name(a).localeCompare(name(b), 'es') || key(a).localeCompare(key(b))
}
const argmax = (values: number[]) => values.some(value => value > 0) ? values.indexOf(Math.max(...values)) : null

/** Rank real consecutive plays first, then the largest gain over the preceding seven days. */
function annualHighlight(sessions: readonly ListeningSession[], tracks: RecapTrack[], first: Map<string, string>,
  from: string, to: string, now: number): RecapHighlight | undefined {
  const byKey = new Map(tracks.map(track => [track.key, track]))
  const firstDay = [...first.values()].sort()[0]
  if (!firstDay || !tracks.length) return
  const dayIndex = (day: string) => Date.parse(day) / 86400000
  const date = (day: number) => new Date(day * 86400000).toISOString().slice(0, 10)
  const end = Math.min(dayIndex(to), dayIndex(listeningDay(now)))
  const earliest = Math.max(dayIndex(from), dayIndex(firstDay))
  const daily = new Map<string, Map<number, number>>()
  const initial = new Map<string, ListeningSession>()
  let best: RecapHighlight | undefined
  let runKey = '', runFrom = '', count = 0
  const events = sessions.filter(s => Object.entries(s.days).some(([day, ms]) => ms > 0 && inRange(day, from, to))
      || (s.qualifiedAt !== null && inRange(listeningDay(s.qualifiedAt), from, to)))
    .map(session => ({ session, key: playbackKey(session.entry) }))
    .sort((a, b) => a.session.startedAt - b.session.startedAt || (a.key < b.key ? -1 : a.key > b.key ? 1 : 0))
  for (const { session, key } of events) {
    if (!initial.has(key)) initial.set(key, session)
    // A skipped different track still interrupts a run.
    if (runKey !== key) { runKey = key; count = 0 }
    const track = byKey.get(key)
    if (!track || session.qualifiedAt === null) continue
    const day = listeningDay(session.qualifiedAt)
    const n = dayIndex(day)
    if (n < earliest || n > end) continue
    const counts = daily.get(key) ?? new Map<number, number>()
    counts.set(n, (counts.get(n) ?? 0) + 1)
    daily.set(key, counts)
    if (!count) runFrom = day
    count++
    if (count >= 3 && count > (best?.plays ?? 0)) {
      best = { kind: 'loop', track, plays: count, previousPlays: 0, from: runFrom, to: day }
    }
  }
  if (best || end < earliest + 13) return best
  for (const [key, counts] of daily) {
    let plays = 0, previousPlays = 0
    const days = [...counts.keys()]
    const last = Math.min(Math.max(...days) + 6, end)
    for (let i = Math.min(...days); i <= last; i++) {
      const outgoing = counts.get(i - 7) ?? 0
      plays += (counts.get(i) ?? 0) - outgoing
      previousPlays += outgoing - (counts.get(i - 14) ?? 0)
      if (i < earliest + 13 || plays <= previousPlays) continue
      if (best) {
        const gain = plays - previousPlays, prior = best.plays - best.previousPlays
        if (gain < prior || (gain === prior && (plays < best.plays
          || (plays === best.plays && (i > dayIndex(best.to) || (i === dayIndex(best.to) && key >= best.track.key)))))) continue
      }
      best = { kind: 'obsession', track: byKey.get(key)!, plays, previousPlays, from: date(i - 6), to: date(i) }
      const firstSession = initial.get(key)!
      const start = listeningDay(firstSession.startedAt)
      if (firstSession.qualifiedAt === null && first.get(key) === start && start < best.from
        && firstSession.listenedMs >= 1000 && firstSession.listenedMs < 30000) best.firstListenMs = firstSession.listenedMs
    }
  }
  return best
}

export function buildRecap(sessions: readonly ListeningSession[], periodId: RecapPeriodId, resolve: RecapResolver, now = Date.now()): RecapSummary {
  const { kind, from, to } = periodBounds(periodId)
  const tracks = new Map<string, { listenedMs: number; plays: number }>()
  const firstDay = new Map<string, string>()
  const perDay = new Map<string, number>()
  const hours = Array<number>(24).fill(0); const weekdays = Array<number>(7).fill(0)
  for (const session of sessions) {
    const key = playbackKey(session.entry)
    let ms = 0
    for (const [day, value] of Object.entries(session.days)) {
      if (value <= 0) continue
      if (!firstDay.has(key) || day < firstDay.get(key)!) firstDay.set(key, day)
      if (!inRange(day, from, to)) continue
      ms += value; perDay.set(day, (perDay.get(day) || 0) + value); weekdays[weekdayOf(day)]! += value
    }
    const played = session.qualifiedAt !== null && inRange(listeningDay(session.qualifiedAt), from, to)
    if (!ms && !played) continue
    // A session is one track, so crediting it to its start hour stays within one song of the truth.
    hours[listeningHour(session.startedAt)]! += ms
    const stats = tracks.get(key) || { listenedMs: 0, plays: 0 }
    stats.listenedMs += ms; stats.plays += Number(played)
    tracks.set(key, stats)
  }

  const artists = new Map<string, RecapGroup & { first: string }>()
  const albums = new Map<string, RecapGroup>()
  const genres = new Map<string, number>()
  const ranked: RecapTrack[] = []
  const isNew = new Set<string>()
  for (const [key, stats] of tracks) {
    const meta = resolve(key)
    if (!meta) continue
    const first = firstDay.get(key) || from
    if (first >= from && stats.listenedMs > 0) isNew.add(key)
    ranked.push({ key, title: meta.title, artist: meta.artists.join(', ') || 'Artista desconocido', album: meta.album, artwork: meta.artwork, source: meta.source, item: meta.item, ...stats })
    for (const name of new Set(meta.artists.filter(Boolean))) {
      const group = artists.get(name) || { name, subtitle: '', id: null, artwork: null, listenedMs: 0, plays: 0, trackKey: null, first }
      group.listenedMs += stats.listenedMs; group.plays += stats.plays; if (first < group.first) group.first = first
      artists.set(name, group)
    }
    if (meta.album) {
      const albumKey = meta.albumId || `${meta.album}|${meta.artists[0] || ''}`
      const group = albums.get(albumKey) || { name: meta.album, subtitle: meta.artists[0] || '', id: meta.albumId, artwork: null, listenedMs: 0, plays: 0, trackKey: null }
      group.listenedMs += stats.listenedMs; group.plays += stats.plays
      albums.set(albumKey, group)
    }
    for (const genre of new Set(meta.genres.filter(Boolean))) genres.set(genre, (genres.get(genre) || 0) + stats.listenedMs)
  }
  const trackOrder = byListening<RecapTrack>(track => track.title, track => track.key)
  ranked.sort(trackOrder)
  // Groups follow their best-ranked track, so the order above decides their id, artwork and trackKey.
  // Artists take no artwork (the server resolves their portrait); albums take their best track's artwork.
  for (const track of ranked) {
    const meta = resolve(track.key)!
    meta.artists.forEach((name, index) => {
      const group = artists.get(name)
      if (!group) return
      if (!group.id) group.id = meta.artistIds?.[index] ?? null
      if (!group.trackKey) group.trackKey = track.key
    })
    if (meta.album) {
      const group = albums.get(meta.albumId || `${meta.album}|${meta.artists[0] || ''}`)
      if (group && !group.artwork) group.artwork = track.artwork
      if (group && !group.trackKey) group.trackKey = track.key
    }
  }
  const groupOrder = byListening<RecapGroup>(group => group.name, group => `${group.name}|${group.subtitle}`)
  const artistList = [...artists.values()]

  let longestStreak: RecapSummary['habits']['longestStreak'] = null
  let biggestDay: RecapSummary['habits']['biggestDay'] = null
  const activeDays = [...perDay.keys()].sort()
  for (let index = 0; index < activeDays.length;) {
    let end = index
    while (end + 1 < activeDays.length && activeDays[end + 1] === nextDay(activeDays[end]!)) end++
    const days = end - index + 1
    if (!longestStreak || days > longestStreak.days) longestStreak = { days, from: activeDays[index]!, to: activeDays[end]! }
    index = end + 1
  }
  for (const day of activeDays) if (!biggestDay || perDay.get(day)! > biggestDay.listenedMs) biggestDay = { day, listenedMs: perDay.get(day)! }

  const totals = periodTotals(sessions, periodId)
  const leader = artistList.sort(groupOrder)[0]?.name
  const candidates = ranked.filter(track => track.listenedMs > 0)
  const artistSongs = candidates.filter(track => leader && resolve(track.key)?.artists.includes(leader))
  const bestGenre = [...genres].sort((a,b) => b[1]-a[1])[0]?.[0]
  const bestAlbum = [...albums.values()].sort(groupOrder)[0]
  const selected = new Set([...candidates.slice(0, 24), ...artistSongs.slice(0, 3),
    ...candidates.filter(t => bestGenre && resolve(t.key)?.genres.includes(bestGenre)).slice(0, 3),
    ...candidates.filter(t => t.album === bestAlbum?.name).slice(0, 3),
    ...[...candidates].sort((a,b) => b.plays-a.plays).slice(0, 2)])
  return {
    highlight: kind === 'year' ? annualHighlight(sessions, ranked, firstDay, from, to, now) : undefined,
    artistTracks: artistSongs.length,
    soundtrack: candidates.filter(t => selected.has(t)).map(({ key, title, artist, album, plays }) =>
      ({ key, title, artist, album: album ?? '', plays, genres: resolve(key)?.genres ?? [] })),
    version: 1, periodId, kind, from, to, timezone: LISTENING_TIMEZONE,
    partial: isPartial(periodId, firstListeningDay(sessions)), dataFrom: firstListeningDay(sessions), generatedAt: now,
    totals: { listenedMs: totals.listenedMs, plays: totals.plays, distinctTracks: totals.distinctTracks, distinctArtists: artistList.filter(group => group.listenedMs > 0).length, activeDays: totals.activeDays },
    top: {
      tracks: ranked.slice(0, RECAP_TOP),
      artists: artistList.sort(groupOrder).slice(0, RECAP_TOP).map(({ first: _, ...group }) => group),
      albums: [...albums.values()].sort(groupOrder).slice(0, RECAP_TOP),
      genres: [...genres].map(([name, listenedMs]) => ({ name, listenedMs })).sort(byListening(genre => genre.name, genre => genre.name)).slice(0, RECAP_TOP),
    },
    habits: { hours: hours.map(ms => Math.round(ms / 60000)), weekdays, favoriteHour: argmax(hours), favoriteWeekday: argmax(weekdays), longestStreak, biggestDay },
    discoveries: {
      newTracks: isNew.size,
      newArtists: artistList.filter(group => group.first >= from && group.listenedMs > 0).length,
      topNew: ranked.filter(track => isNew.has(track.key)).slice(0, RECAP_TOP_NEW),
    },
  }
}

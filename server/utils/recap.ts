import { readLibrary } from './library'
import { listeningGeneration, listeningItems, readListeningSessions } from './telemetry'
import { availablePeriods, buildRecap, isPeriodAvailable, meetsThreshold, periodBounds, periodTotals, type RecapTrackMeta } from '../../shared/utils/recap'
import { listeningDay } from '../../shared/utils/telemetry'
import { playbackKey } from '../../shared/utils/playback'
import type { LibraryItem } from '../../shared/types/music'
import type { RecapPeriodId, RecapPeriods, RecapSummary } from '../../shared/types/recap'

// Invalidated by any ingest, a new local day (a month can close overnight) and every 10 minutes (library metadata such as genres).
const cache = new Map<string, RecapSummary | RecapPeriods | null>()
function cached<T extends RecapSummary | RecapPeriods | null>(key: string, now: number, build: () => T): T {
  const full = `${listeningGeneration()}|${listeningDay(now)}|${Math.floor(now / 600000)}|${key}`
  if (cache.has(full)) return cache.get(full) as T
  if (cache.size > 64) cache.clear()
  const value = build()
  cache.set(full, value)
  return value
}

/** For tests that rewrite listening tables directly. */
export function clearRecapCache() { cache.clear() }

export function recapPeriods(now = Date.now()): RecapPeriods {
  return cached('periods', now, () => ({ periods: availablePeriods(readListeningSessions().map(row => row.snapshot), now) }))
}

function meta(item: LibraryItem): RecapTrackMeta {
  const entry = item.entry
  const artists = entry.source === 'youtube' ? entry.song.artists.filter(Boolean) : [item.artist].filter(Boolean)
  const albumId = item.albumId || (entry.source === 'youtube' ? entry.song.albumId || null : null)
  return { title: item.title, artists, album: (entry.source === 'youtube' ? entry.song.album : item.album) || null, albumId, artwork: item.artwork, genres: item.genres || [], source: item.source, item }
}

/** null when the period is not open yet or has too little listening. */
export function recapSummary(periodId: RecapPeriodId, now = Date.now()): RecapSummary | null {
  return cached(`summary|${periodId}`, now, () => {
    if (!isPeriodAvailable(periodId, now)) return null
    const rows = readListeningSessions()
    const sessions = rows.map(row => row.snapshot)
    if (!meetsThreshold(periodTotals(sessions, periodId))) return null
    const { from, to } = periodBounds(periodId)
    const keys = new Set<string>()
    for (const session of sessions) if (Object.entries(session.days).some(([day, ms]) => ms > 0 && day >= from && day <= to)) keys.add(playbackKey(session.entry))
    const items = listeningItems(readLibrary('on-demand'), rows, keys)
    return buildRecap(sessions, periodId, key => { const item = items.get(key); return item ? meta(item) : null }, now)
  })
}

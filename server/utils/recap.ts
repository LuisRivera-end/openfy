import { readLibrary } from './library'
import { listeningGeneration, listeningItems, readListeningSessions } from './telemetry'
import { availablePeriods, buildRecap, isPeriodAvailable, meetsThreshold, periodBounds, periodTotals, type RecapTrackMeta } from '../../shared/utils/recap'
import { listeningDay } from '../../shared/utils/telemetry'
import { playbackKey } from '../../shared/utils/playback'
import { portableKey } from '../../shared/utils/lan-sync'
import { getDatabase } from '../database'
import { tracks } from '../database/schema'
import type { LibraryItem } from '../../shared/types/music'
import type { ListeningSession, StoredListeningSession } from '../../shared/types/telemetry'
import type { RecapPeriodId, RecapPeriods, RecapSummary } from '../../shared/types/recap'
import { getYouTubeArtist, searchYouTubeArtists } from './youtube-catalog'
import { validArtistId } from './music-normalize'

// Invalidated by any ingest, a new local day (a month can close overnight) and every 10 minutes (library metadata such as genres).
const cache = new Map<string, RecapSummary | RecapPeriods | null>()
let cacheVersion = ''
function cached<T extends RecapSummary | RecapPeriods | null>(key: string, now: number, build: () => T): T {
  const version = `${listeningGeneration()}|${listeningDay(now)}|${Math.floor(now / 600000)}`
  // Older generations can never be reused after a listening checkpoint.
  if (version !== cacheVersion) { cache.clear(); cacheVersion = version }
  if (cache.has(key)) return cache.get(key) as T
  if (cache.size > 64) cache.clear()
  const value = build()
  cache.set(key, value)
  return value
}

/** For tests that rewrite listening tables directly. */
export function clearRecapCache() { cache.clear() }

function resolvePortableSessions(sessions: StoredListeningSession[], hashMap?: Map<string, string>): ListeningSession[] {
  let lazyMap = hashMap
  return sessions.map(session => {
    if (session.entry.source !== 'portable') return session as ListeningSession
    if (!lazyMap) {
      lazyMap = new Map(getDatabase().select({ id: tracks.id, hash: tracks.hash }).from(tracks).all().map(row => [row.hash.toLowerCase(), row.id]))
    }
    const resolved = lazyMap.get(session.entry.hash.toLowerCase()) ?? portableKey(session.entry.hash)
    return { ...session, entry: { source: 'local', trackId: resolved } }
  })
}

export function recapPeriods(now = Date.now()): RecapPeriods {
  return cached('periods', now, () => ({ periods: availablePeriods(resolvePortableSessions(readListeningSessions().map(row => row.snapshot)), now) }))
}

function meta(item: LibraryItem): RecapTrackMeta {
  const entry = item.entry
  const artists = entry.source === 'youtube' ? entry.song.artists.filter(Boolean) : [item.artist].filter(Boolean)
  const albumId = item.albumId || (entry.source === 'youtube' ? entry.song.albumId || null : null)
  // Aligned with `artists` by name; omitted entirely when the song carries no channel ids.
  const refs = entry.source === 'youtube' ? entry.song.artistRefs : undefined
  const artistIds = refs?.some(ref => ref.id) ? artists.map(name => refs.find(ref => ref.name === name)?.id ?? null) : undefined
  return { title: item.title, artists, ...(artistIds ? { artistIds } : {}), album: (entry.source === 'youtube' ? entry.song.album : item.album) || null, albumId, artwork: item.artwork, genres: item.genres || [], source: item.source, item }
}

interface ArtistPhoto { id: string | null; artwork: string | null }
// Successes stay for the process lifetime (bounded by the artists in the recap); failures expire so a flaky lookup is retried.
const artistPhotos = new Map<string, { photo: ArtistPhoto | null; expires: number }>()
// Concurrent requests for the same artist share one running lookup.
const artistPhotoLookups = new Map<string, Promise<ArtistPhoto | null>>()
const ARTIST_PHOTO_FAILURE_TTL = 60 * 60000
const ARTIST_PHOTO_CACHE_LIMIT = 512
// The recap must answer promptly; a slower lookup counts as a failure and leaves the portrait empty.
const ARTIST_PHOTO_TIMEOUT_MS = 2500
const normalizeArtistName = (name: string) => name.normalize('NFD').replace(/[\u0300-\u036f]/g, '').trim().toLowerCase()

function withTimeout<T>(work: Promise<T>, ms: number): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined
  const expired = new Promise<never>((_, reject) => { timer = setTimeout(() => reject(new Error('La b\u00fasqueda de la foto del artista ha tardado demasiado.')), ms) })
  return Promise.race([work, expired]).finally(() => clearTimeout(timer))
}

async function lookupArtistPhoto(name: string, id: string | null): Promise<ArtistPhoto | null> {
  if (id && validArtistId(id)) return { id, artwork: (await getYouTubeArtist(id)).artwork }
  const wanted = normalizeArtistName(name)
  const match = (await searchYouTubeArtists(name)).artists.find(artist => normalizeArtistName(artist.name) === wanted)
  if (!match) return null
  // A search card that already carries the portrait saves the profile request.
  return { id: match.id, artwork: match.artwork || (await getYouTubeArtist(match.id).catch(() => null))?.artwork || null }
}

function resolveArtistPhoto(name: string, id: string | null): Promise<ArtistPhoto | null> {
  const key = id && validArtistId(id) ? `id:${id}` : `name:${normalizeArtistName(name)}`
  const hit = artistPhotos.get(key)
  if (hit && hit.expires > Date.now()) return Promise.resolve(hit.photo)
  const running = artistPhotoLookups.get(key)
  if (running) return running
  const lookup = withTimeout(lookupArtistPhoto(name, id), ARTIST_PHOTO_TIMEOUT_MS)
    .catch((): ArtistPhoto | null => null)
    .then(photo => {
      if (artistPhotos.size >= ARTIST_PHOTO_CACHE_LIMIT) artistPhotos.clear()
      artistPhotos.set(key, { photo, expires: photo ? Number.POSITIVE_INFINITY : Date.now() + ARTIST_PHOTO_FAILURE_TTL })
      return photo
    })
    .finally(() => artistPhotoLookups.delete(key))
  artistPhotoLookups.set(key, lookup)
  return lookup
}

/**
 * Adds YouTube portraits (and ids for name-only artists) to the top artists of yearly recaps; monthly summaries are returned unchanged.
 * Never throws; a failed or slow lookup leaves the artwork null. Returns a copy.
 */
export async function withArtistPhotos(summary: RecapSummary): Promise<RecapSummary> {
  if (summary.kind !== 'year' || process.env.OPENFY_ARTIST_PHOTOS === 'off') return { ...summary }
  const artists = await Promise.allSettled(summary.top.artists.map(async group => {
    const photo = await resolveArtistPhoto(group.name, group.id)
    return { ...group, id: photo?.id ?? group.id, artwork: photo?.artwork ?? null }
  }))
  return {
    ...summary,
    top: { ...summary.top, artists: artists.map((result, index) => result.status === 'fulfilled' ? result.value : { ...summary.top.artists[index]!, artwork: null }) },
  }
}

/** null when the period is not open yet or has too little listening. */
export function recapSummary(periodId: RecapPeriodId, now = Date.now()): RecapSummary | null {
  return cached(`summary|${periodId}`, now, () => {
    if (!isPeriodAvailable(periodId, now)) return null
    const rows = readListeningSessions()
    const library = readLibrary('on-demand')
    const byHash = new Map<string, string>()
    for (const track of library.tracks) {
      if (track.original?.hash) byHash.set(track.original.hash.toLowerCase(), track.id)
    }
    const sessions = resolvePortableSessions(rows.map(row => row.snapshot), byHash)
    if (!meetsThreshold(periodTotals(sessions, periodId))) return null
    const { kind, from, to } = periodBounds(periodId)
    const through = kind === 'year' ? periodId + '-12-31' : to
    const keys = new Set<string>()
    for (const session of sessions) if (Object.entries(session.days).some(([day, ms]) => ms > 0 && day >= from && day <= through)) keys.add(playbackKey(session.entry))
    const items = listeningItems(library, rows, keys)
    const resolve = (key: string) => {
      const item = items.get(key)
      return item ? meta(item) : null
    }
    const summary = buildRecap(sessions, periodId, resolve, now)
    // December is an independent bonus chapter. Never double-count it in the season.
    if (kind === 'year') {
      const december = buildRecap(sessions, periodId + '-12', resolve, now)
      if (december.discoveries.topNew.length) summary.decemberDiscoveries = december.discoveries
    }
    return summary
  })
}

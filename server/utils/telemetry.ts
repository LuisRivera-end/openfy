import { and, eq, gte, lt, lte } from 'drizzle-orm'
import { z } from 'zod'
import { getDatabase } from '../database'
import { listeningChanges, listeningDays, listeningSessions, tracks } from '../database/schema'
import { youtubeSongSchema } from './youtube-schemas'
import { readLibrary } from './library'
import { collectionMap } from '../../shared/utils/collections'
import { describePlayback, playbackKey } from '../../shared/utils/playback'
import { portableKey } from '../../shared/utils/lan-sync'
import { listeningDay, periodStart } from '../../shared/utils/telemetry'
import { contextKey } from '../../shared/utils/recent'
import { defaultLibraryFilters, filterLibrary } from '../../shared/utils/library-filters'
import type { Library, Track } from '../../shared/types/music'
import type { PortableLocalEntry } from '../../shared/types/sync'
import type { LibraryFilters, ListeningPeriod, ListeningStats, MostPlayedPage, RecentCard, RecentListening, StoredListeningEntry, StoredListeningSession, TrackStatistics } from '../../shared/types/telemetry'

const timestamp = z.number().int().nonnegative().max(8640000000000000)
export const listeningPeriodSchema = z.enum(['7d', '30d', 'year', 'all'])
const contextId = z.string().min(1).max(512)
const contextMetadata = { id: contextId, title: z.string().max(500), subtitle: z.string().max(500), artwork: z.string().max(2048).nullable().optional() }
export const listeningContextSchema = z.discriminatedUnion('kind', [
  z.object({ kind: z.literal('song') }), z.object({ kind: z.literal('favorites') }),
  z.object({ kind: z.literal('playlist'), id: contextId }),
  z.object({ kind: z.literal('album'), ...contextMetadata }), z.object({ kind: z.literal('artist'), ...contextMetadata }),
])

const sessionFields = {
  id: z.string().uuid(),
  deviceId: z.string().uuid(),
  sequence: z.number().int().min(1).max(Number.MAX_SAFE_INTEGER),
  startedAt: timestamp,
  updatedAt: timestamp,
  durationMs: z.number().int().positive().max(86400000).nullable(),
  listenedMs: z.number().int().nonnegative().max(Number.MAX_SAFE_INTEGER),
  days: z.record(z.string().regex(/^\d{4}-\d{2}-\d{2}$/), z.number().int().nonnegative().max(86400000)),
  qualifiedAt: timestamp.nullable(),
  context: listeningContextSchema.optional(),
}

function validateSessionRules(
  value: {
    startedAt: number
    updatedAt: number
    durationMs: number | null
    listenedMs: number
    days: Record<string, number>
    qualifiedAt: number | null
  },
  context: z.RefinementCtx,
) {
  const days = Object.entries(value.days)
  const fail = (message: string) => context.addIssue({ code: 'custom', message })
  if (value.updatedAt < value.startedAt || value.updatedAt > Date.now() + 300000 || value.listenedMs > value.updatedAt - value.startedAt + 1000) fail('Reloj de escucha no válido.')
  if (days.length > 3660 || days.reduce((sum, [, ms]) => sum + ms, 0) !== value.listenedMs) fail('Acumulados de escucha no válidos.')
  if (days.some(([day]) => !Number.isFinite(Date.parse(day + 'T12:00:00Z')) || new Date(day + 'T12:00:00Z').toISOString().slice(0, 10) !== day || day < listeningDay(value.startedAt) || day > listeningDay(value.updatedAt))) fail('Día de escucha no válido.')
  if (value.qualifiedAt !== null && (!value.durationMs || value.listenedMs < value.durationMs * .9 || value.qualifiedAt < value.startedAt || value.qualifiedAt > value.updatedAt)) fail('La reproducción requiere escuchar el 90 % del audio.')
}

export const listeningSessionSchema = z.object({
  ...sessionFields,
  entry: z.discriminatedUnion('source', [
    z.object({ source: z.literal('local'), trackId: z.string().uuid() }),
    z.object({ source: z.literal('youtube'), song: youtubeSongSchema }),
  ]),
}).superRefine(validateSessionRules)

export const portableEntrySchema = z.object({
  source: z.literal('portable'),
  hash: z.string().regex(/^[0-9a-f]{64}$/i).transform(value => value.toLowerCase()),
  title: z.string().trim().min(1).max(1000),
  artist: z.string().max(1000),
  album: z.string().max(1000).nullable(),
  durationMs: z.number().int().positive().max(86400000).nullable(),
}).strict()

export const wireListeningSessionSchema = z.object({
  ...sessionFields,
  entry: z.discriminatedUnion('source', [
    z.object({ source: z.literal('youtube'), song: youtubeSongSchema }),
    portableEntrySchema,
  ]),
}).superRefine(validateSessionRules)

export const listeningBatchSchema = z.object({ sessions: z.array(listeningSessionSchema).min(1).max(100) })

let generation = 0
/** Increases on every listening write, so derived caches (recaps) know they are stale. */
export function listeningGeneration() { return generation }
export function bumpListeningGeneration() { generation++ }

export function sessionTrackKey(entry: StoredListeningEntry): string {
  return entry.source === 'portable' ? portableKey(entry.hash) : playbackKey(entry)
}

/** Atomic replacement by monotonic version; rollups receive only the delta. */
export function ingestListeningDetailed(
  sessions: StoredListeningSession[],
  options: { tolerateInvalid?: boolean } = {},
) {
  const db = getDatabase()
  generation++
  return db.transaction(tx => {
    const accepted: { id: string; sequence: number }[] = []
    let applied = 0
    for (const snapshot of sessions) {
      const trackKey = sessionTrackKey(snapshot.entry)
      const previous = tx.select().from(listeningSessions).where(eq(listeningSessions.id, snapshot.id)).get()?.snapshot
      if (previous && (previous.deviceId !== snapshot.deviceId || sessionTrackKey(previous.entry) !== trackKey || previous.startedAt !== snapshot.startedAt)) {
        if (!options.tolerateInvalid) throw new Error('La identidad de la sesión no puede cambiar.')
        console.warn('[telemetry] Skipping session with changed identity', { sessionId: snapshot.id, sequence: snapshot.sequence })
        accepted.push({ id: snapshot.id, sequence: snapshot.sequence })
        continue
      }
      if (previous && previous.sequence >= snapshot.sequence) { accepted.push({ id: snapshot.id, sequence: previous.sequence }); continue }
      if (previous && (snapshot.listenedMs < previous.listenedMs || snapshot.updatedAt < previous.updatedAt || Object.entries(previous.days).some(([day, ms]) => (snapshot.days[day] || 0) < ms))) {
        if (!options.tolerateInvalid) throw new Error('La escucha acumulada no puede retroceder.')
        console.warn('[telemetry] Skipping session with regressing cumulative listening', { sessionId: snapshot.id, sequence: snapshot.sequence })
        accepted.push({ id: snapshot.id, sequence: snapshot.sequence })
        continue
      }
      const priorPlayDay = previous?.qualifiedAt ? listeningDay(previous.qualifiedAt) : null
      const playDay = snapshot.qualifiedAt ? listeningDay(snapshot.qualifiedAt) : null
      const days = new Set([...Object.keys(snapshot.days), ...(priorPlayDay ? [priorPlayDay] : []), ...(playDay ? [playDay] : [])])
      for (const day of days) {
        const deltaMs = (snapshot.days[day] || 0) - (previous?.days[day] || 0)
        const deltaPlays = Number(day === playDay) - Number(day === priorPlayDay)
        if (!deltaMs && !deltaPlays) continue
        const key = `${trackKey}|${day}`
        const row = tx.select().from(listeningDays).where(eq(listeningDays.key, key)).get()
        const values = { key, trackKey, day, listenedMs: (row?.listenedMs || 0) + deltaMs, plays: (row?.plays || 0) + deltaPlays,
          lastPlayedAt: Math.max(row?.lastPlayedAt || 0, snapshot.updatedAt) }
        tx.insert(listeningDays).values(values).onConflictDoUpdate({ target: listeningDays.key, set: values }).run()
      }
      tx.insert(listeningSessions).values({ id: snapshot.id, trackKey, snapshot }).onConflictDoUpdate({ target: listeningSessions.id, set: { snapshot } }).run()
      const inserted = tx.insert(listeningChanges)
        .values({ sessionId: snapshot.id, deviceId: snapshot.deviceId })
        .returning({ cursor: listeningChanges.cursor })
        .get()
      if (inserted) {
        // Keep only the latest change row per session_id while advancing the autoincrement cursor.
        tx.delete(listeningChanges)
          .where(and(eq(listeningChanges.sessionId, snapshot.id), lt(listeningChanges.cursor, inserted.cursor)))
          .run()
      }
      applied++
      accepted.push({ id: snapshot.id, sequence: snapshot.sequence })
    }
    return { accepted, applied }
  })
}

export function ingestListening(sessions: StoredListeningSession[]) {
  const { accepted } = ingestListeningDetailed(sessions)
  return { accepted }
}

function hashToTrackIdMap() {
  const rows = getDatabase().select({ id: tracks.id, hash: tracks.hash }).from(tracks).all()
  return new Map(rows.map(row => [row.hash.toLowerCase(), row.id]))
}

export function listeningStats(period: ListeningPeriod = '30d', now = Date.now()): ListeningStats {
  const rows = getDatabase().select().from(listeningDays).where(and(gte(listeningDays.day, periodStart(period, now)), lte(listeningDays.day, listeningDay(now)))).all()
  const hashMap = rows.some(row => row.trackKey.startsWith('portable:')) ? hashToTrackIdMap() : undefined
  const byTrack: Record<string, TrackStatistics> = {}
  for (const row of rows) {
    const resolvedKey = row.trackKey.startsWith('portable:') ? (hashMap?.get(row.trackKey.slice(9).toLowerCase()) ?? row.trackKey) : row.trackKey
    const stats = byTrack[resolvedKey] ||= { listenedMs: 0, plays: 0, lastPlayedAt: 0 }
    stats.listenedMs += row.listenedMs; stats.plays += row.plays; stats.lastPlayedAt = Math.max(stats.lastPlayedAt, row.lastPlayedAt)
  }
  const values = Object.values(byTrack)
  return { period, byTrack, listenedMs: values.reduce((sum, value) => sum + value.listenedMs, 0), plays: values.reduce((sum, value) => sum + value.plays, 0), lastPlayedAt: Math.max(0, ...values.map(value => value.lastPlayedAt)) }
}

export function readListeningSessions() {
  return getDatabase().select({ trackKey: listeningSessions.trackKey, snapshot: listeningSessions.snapshot }).from(listeningSessions).all()
}

function portableLibraryItem(entry: PortableLocalEntry, key: string) {
  return {
    id: key,
    source: 'local' as const,
    title: entry.title,
    artist: entry.artist || 'Artista desconocido',
    album: entry.album || '',
    artwork: null,
    palette: ['#28483e', '#18212e', '#111113'],
    duration: entry.durationMs ? entry.durationMs / 1000 : 0,
    favorite: false,
    format: 'Audio local',
    genres: [],
    entry: { source: 'local' as const, trackId: key },
  }
}

export function listeningItems(library: Library = readLibrary(), sessions = readListeningSessions(), keys?: ReadonlySet<string>) {
  const byHash = new Map<string, Track>()
  for (const track of library.tracks) {
    if (track.original?.hash) byHash.set(track.original.hash.toLowerCase(), track)
  }
  const resolvedLocalKeys = new Set<string>(keys || [])
  if (keys) {
    for (const key of keys) {
      if (key.startsWith('portable:')) {
        const local = byHash.get(key.slice(9).toLowerCase())
        if (local) resolvedLocalKeys.add(local.id)
      }
    }
  }
  const items = keys
    ? collectionMap(
        library.tracks.filter(track => resolvedLocalKeys.has(track.id)),
        library.youtubeSongs?.filter(saved => keys.has(`youtube:${saved.song.videoId}`)),
      )
    : collectionMap(library.tracks, library.youtubeSongs)
  if (keys) {
    for (const key of keys) {
      if (key.startsWith('portable:')) {
        const local = byHash.get(key.slice(9).toLowerCase())
        const localItem = local ? items.get(local.id) : undefined
        if (localItem) items.set(key, localItem)
      }
    }
  }
  if (keys && items.size === keys.size) return items
  const locals = new Map<string, Track>()
  // History has its own references. Listening must never implicitly save a favorite.
  for (const { snapshot } of sessions) {
    if (snapshot.entry.source === 'local') continue
    if (snapshot.entry.source === 'portable') {
      const key = portableKey(snapshot.entry.hash)
      const local = byHash.get(snapshot.entry.hash.toLowerCase())
      if (local) {
        if (keys?.has(key) && !items.has(key)) {
          const localItem = items.get(local.id)
          if (localItem) items.set(key, localItem)
        }
        continue
      }
      if (items.has(key) || (keys && !keys.has(key))) continue
      items.set(key, portableLibraryItem(snapshot.entry, key))
      if (keys && items.size === keys.size) break
      continue
    }
    const key = playbackKey(snapshot.entry)
    if (items.has(key) || (keys && !keys.has(key))) continue
    const item = describePlayback(snapshot.entry, locals)
    if (item) items.set(key, { ...item, genres: snapshot.entry.song.genres || [], entry: snapshot.entry })
    if (keys && items.size === keys.size) break
  }
  return items
}

export function recentlyPlayed(limit = 12): RecentListening {
  const sessions = readListeningSessions()
  const library = readLibrary('on-demand')
  const byHash = new Map<string, string>()
  for (const track of library.tracks) {
    if (track.original?.hash) byHash.set(track.original.hash.toLowerCase(), track.id)
  }
  const groups = new Map<string, { trackKey: string; snapshot: StoredListeningSession }>()
  for (const row of sessions) {
    if (!row.snapshot.context || row.snapshot.listenedMs <= 0) continue
    const resolvedTrackKey = row.snapshot.entry.source === 'portable'
      ? (byHash.get(row.snapshot.entry.hash.toLowerCase()) ?? row.trackKey)
      : row.trackKey
    const key = contextKey(row.snapshot.context, resolvedTrackKey)
    if (!groups.has(key) || groups.get(key)!.snapshot.updatedAt < row.snapshot.updatedAt) {
      groups.set(key, { trackKey: resolvedTrackKey, snapshot: row.snapshot })
    }
  }
  const lists = new Map(library.playlists.map(list => [list.id, list]))
  const locals = new Set(library.tracks.map(track => track.id))
  const selected = [...groups].filter(([, { trackKey, snapshot }]) => {
    const context = snapshot.context!
    if (context.kind === 'playlist') return lists.has(context.id)
    return context.kind !== 'song' || snapshot.entry.source === 'youtube' || snapshot.entry.source === 'portable' || locals.has(trackKey)
  }).sort(([keyA, a], [keyB, b]) => b.snapshot.updatedAt - a.snapshot.updatedAt || keyA.localeCompare(keyB)).slice(0, limit)
  const trackKeys = new Set<string>()
  for (const [, { trackKey, snapshot }] of selected) {
    const context = snapshot.context!
    if (context.kind === 'song') trackKeys.add(trackKey)
    else if (context.kind === 'playlist') for (const id of lists.get(context.id)!.trackIds) trackKeys.add(id)
  }
  const music = listeningItems(library, sessions, trackKeys)
  const favoriteCount = library.tracks.filter(track => track.favorite).length + (library.youtubeSongs?.filter(saved => saved.favorite).length ?? 0)
  const cards: RecentCard[] = []
  for (const [key, { trackKey, snapshot }] of selected) {
    const context = snapshot.context!
    const base = { kind: context.kind, key, lastPlayedAt: snapshot.updatedAt }
    if (context.kind === 'song') {
      const item = music.get(trackKey)
      if (item) cards.push({ ...base, id: item.id, title: item.title, subtitle: item.artist, artwork: item.artwork, item })
    } else if (context.kind === 'playlist') {
      const list = lists.get(context.id)
      if (!list) continue
      let artwork: string | null = null
      for (const id of list.trackIds) if ((artwork = music.get(id)?.artwork || null)) break
      cards.push({ ...base, id: list.id, title: list.name, subtitle: 'Playlist', artwork, item: null })
    } else if (context.kind === 'favorites') {
      cards.push({ ...base, id: null, title: 'Tus favoritas', subtitle: `${favoriteCount} canciones`, artwork: null, item: null })
    } else {
      cards.push({ ...base, id: context.id, title: context.title, subtitle: context.subtitle || (context.kind === 'artist' ? 'Artista' : ''), artwork: context.artwork ?? null, item: null })
    }
  }
  return { items: cards }
}

export function mostPlayed(period: ListeningPeriod, offset = 0, limit = 50, sort: 'plays' | 'minutes' = 'plays', filters: Partial<LibraryFilters> = {}): MostPlayedPage {
  const stats = listeningStats(period)
  const items = filterLibrary([...listeningItems().values()].filter(item => (stats.byTrack[item.id]?.plays || 0) > 0 || sort === 'minutes' && (stats.byTrack[item.id]?.listenedMs || 0) > 0), { ...defaultLibraryFilters(), ...filters, sort: 'default' })
    .map(item => ({ item, ...stats.byTrack[item.id]! }))
    .sort((a, b) => (sort === 'minutes' ? b.listenedMs - a.listenedMs : b.plays - a.plays) || b.listenedMs - a.listenedMs || a.item.title.localeCompare(b.item.title, 'es') || a.item.id.localeCompare(b.item.id))
  return { items: items.slice(offset, offset + limit), total: items.length, offset, limit }
}

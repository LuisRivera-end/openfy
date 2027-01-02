import type { SavedAlbum, YouTubeSong } from '../../shared/types/music'

export type CatalogList = { id: string, name: string, trackIds: string[] }
export const listSnapshot = (p: Pick<CatalogList, 'name' | 'trackIds'>) => JSON.stringify([p.name, p.trackIds])
export interface Catalog {
  favorites: string[]
  songs: YouTubeSong[]
  playlists: CatalogList[]
  savedAlbums: SavedAlbum[]
}
export const emptyCatalog = (): Catalog => ({ favorites: [], songs: [], playlists: [], savedAlbums: [] })
export const isVideo = (v: unknown): v is string => typeof v === 'string' && /^[\w-]{11}$/.test(v)
export const isTrack = (v: unknown): v is string => typeof v === 'string' && /^youtube:[\w-]{11}$/.test(v)
export const isUuid = (v: unknown): v is string => typeof v === 'string' && /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(v)
export const trackKey = (song: YouTubeSong) => 'youtube:' + song.videoId
export const unique = <T>(items: T[]) => Array.from(new Set(items))
export function cleanText(v: unknown, max = 100) {
  return typeof v === 'string' ? v.replace(/[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/g, ' ').trim().slice(0, max) : ''
}
export const catalogArt = (url: unknown): string | null => {
  if (typeof url !== 'string' || url.length > 2048) return null
  try {
    const u = new URL(url)
    if (u.protocol !== 'https:' || u.port || u.username || u.password ||
      !/(^|\.)(ytimg\.com|googleusercontent\.com|ggpht\.com)$/i.test(u.hostname)) return null
    return u.origin + u.pathname
  } catch { return null }
}
export function record(v: unknown): Record<string, unknown> {
  return v && typeof v === 'object' && !Array.isArray(v) ? v as Record<string, unknown> : {}
}
export function array(v: unknown): unknown[] { return Array.isArray(v) ? v : [] }
function valid<T>(v: T | null): v is T { return v !== null }
function textList(v: unknown) {
  return array(v).slice(0, 50).map(item => cleanText(item, 160)).filter(Boolean)
}
// Rebuild every field. Neither a backup file nor a local playback entry is a wire payload.
export function portableSong(value: unknown): YouTubeSong | null {
  const item = record(value)
  if (item.source != null && item.source !== 'youtube') return null
  const song = item.source === 'youtube' && item.song ? record(item.song) : item
  const title = cleanText(song.title, 300)
  if (!isVideo(song.videoId) || !title || (song.source != null && song.source !== 'youtube')) return null
  const duration = typeof song.duration === 'number' && song.duration >= 0 && song.duration <= 86400 ? song.duration : null
  return { videoId: song.videoId, title, artists: textList(song.artists), album: cleanText(song.album, 300) || null,
    artwork: catalogArt(song.artwork), duration }
}
function album(value: unknown): SavedAlbum | null {
  const a = record(value)
  const songs = array(a.songs).map(portableSong).filter(valid).slice(0, 1000)
  const title = cleanText(a.title, 300)
  if (!songs.length || !title || a.deleted || typeof a.id !== 'string' || !/^[\w-]{1,300}$/.test(a.id)) return null
  const artists = array(a.artists).slice(0, 50).map(record).map(x => ({
    name: cleanText(x.name, 160), id: typeof x.id === 'string' && /^[\w-]{1,300}$/.test(x.id) ? x.id : null,
  })).filter(x => x.name)
  return { id: a.id, title, artists, artwork: catalogArt(a.artwork), songs,
    year: typeof a.year === 'number' && a.year >= 0 && a.year <= 9999 && Number.isInteger(a.year) ? a.year : null,
    savedAt: typeof a.savedAt === 'number' && Number.isSafeInteger(a.savedAt) && a.savedAt >= 0 && a.savedAt < 8640000000000000 ? a.savedAt : 0 }
}
export function catalog(value: unknown): Catalog {
  const raw = record(value)
  const data = raw.library ? record(raw.library) : raw
  const songs = new Map<string, YouTubeSong>()
  for (const v of array(data.songs)) {
    const s = portableSong(v)
    if (s) songs.set(trackKey(s), s)
  }
  const ids = (input: unknown) => unique(array(input).filter(isTrack).filter(key => songs.has(key)))
  const favorites = ids(data.favorites)
  const playlists = new Map<string, CatalogList>()
  const used = new Set(favorites)
  for (const row of array(data.playlists).map(record)) {
    const name = cleanText(row.name)
    const trackIds = ids(row.trackIds)
    // Omit a local-only playlist, including its name and original item count.
    if (!isUuid(row.id) || !name || (array(row.trackIds).length && !trackIds.length)) continue
    const id = row.id.toLowerCase()
    playlists.set(id, { id, name, trackIds })
    trackIds.forEach(key => used.add(key))
  }
  const savedAlbums = new Map<string, SavedAlbum>()
  for (const a of array(data.savedAlbums).map(album).filter(valid)) savedAlbums.set(a.id, a)
  return { favorites, playlists: [...playlists.values()], savedAlbums: [...savedAlbums.values()],
    songs: [...used].map(key => songs.get(key)!) }
}
export function playlistTracks(c: Catalog, p: CatalogList): YouTubeSong[] {
  const songs = new Map(c.songs.map(s => [trackKey(s), s]))
  return p.trackIds.map(k => songs.get(k)).filter((s): s is YouTubeSong => !!s)
}
export function mergeCatalog(remote: Catalog, local: Catalog): Catalog {
  const playlists = new Map(remote.playlists.map(p => [p.id, p]))
  for (const p of local.playlists) {
    const old = playlists.get(p.id)
    playlists.set(p.id, old ? { ...old, trackIds: unique([...old.trackIds, ...p.trackIds]) } : p)
  }
  return catalog({ favorites: unique([...remote.favorites, ...local.favorites]), playlists: [...playlists.values()],
    songs: [...local.songs, ...remote.songs], savedAlbums: [...local.savedAlbums, ...remote.savedAlbums] })
}
// Three-way sync. Only apply changes made since this device last saw its own snapshot.
// A stale device cannot resurrect a remote deletion or silently reorder a conflicting playlist.
export function reconcile(remote: Catalog, previous: Catalog, current: Catalog) {
  const next = mergeCatalog(remote, current)
  const old = new Map(previous.playlists.map(p => [p.id, p]))
  const local = new Map(current.playlists.map(p => [p.id, p]))
  const lists = new Map(remote.playlists.map(p => [p.id, p]))
  const conflicts: string[] = []
  const eq = (x?: CatalogList, y?: CatalogList) => JSON.stringify(x) === JSON.stringify(y)
  for (const id of unique([...old.keys(), ...local.keys()])) {
    const was = old.get(id), edit = local.get(id), live = lists.get(id)
    if (eq(was, edit) || eq(live, edit)) continue
    if (eq(live, was)) {
      if (edit) lists.set(id, edit)
      else lists.delete(id)
    } else conflicts.push(id)
  }
  const delta = (r: string[], p: string[], c: string[]) => {
    const past = new Set(p), now = new Set(c)
    return unique([...r.filter(k => !past.has(k) || now.has(k)), ...c.filter(k => !past.has(k))])
  }
  const albums = delta(...([remote, previous, current].map(v => v.savedAlbums.map(a => a.id)) as [string[], string[], string[]]))
  return { conflicts, value: catalog({ ...next, playlists: [...lists.values()],
    favorites: delta(remote.favorites, previous.favorites, current.favorites),
    savedAlbums: next.savedAlbums.filter(a => albums.includes(a.id)) }) }
}
export type ConflictChoice = 'remote' | 'local' | 'both'
export type ListConflict = { id: string, key: string, remote?: CatalogList, local?: CatalogList }
export function resolveConflicts(merged: Catalog, local: Catalog, conflicts: ListConflict[],
  choices: Record<string, ConflictChoice>, newId: () => string) {
  const rows = new Map(merged.playlists.map(p => [p.id, p]))
  for (const conflict of conflicts) {
    const choice = choices[conflict.key]
    if (choice === 'remote') continue
    if (choice === 'local') {
      if (conflict.local) rows.set(conflict.id, conflict.local)
      else rows.delete(conflict.id)
    } else if (choice === 'both' && conflict.local && conflict.remote) {
      const id = newId()
      rows.set(id, { ...conflict.local, id, name: conflict.local.name.slice(0, 80) + ' · Este equipo' })
    } else throw new Error('Revisa cada lista antes de continuar.')
  }
  return catalog({ ...merged, songs: [...local.songs, ...merged.songs], playlists: [...rows.values()] })
}

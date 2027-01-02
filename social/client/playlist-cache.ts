import type { YouTubeSong } from '../../shared/types/music'
import { isVideo, portableSong } from '../shared/catalog'
import { PLAYLIST_CACHE_ENTRIES, PLAYLIST_CACHE_TRACKS, type PlaylistResponse, type Publication } from '../shared/policy'
import { SocialError } from './transport'

type Snapshot = { owner: string, version: number, songs: YouTubeSong[] }
function invalid(): never { throw new SocialError('catalog', 'La playlist cambió. Vuelve a abrirla para actualizarla.') }

// Deliberately store only song metadata, never a permission, a list name or an
// offline grant. A caller always needs a new authorized response to read it.
function materialize(row: PlaylistResponse, old?: Snapshot) {
  let songs: YouTubeSong[]
  if (old && (old.owner !== row.owner || row.version < old.version)) return invalid()
  if (row.unchanged || row.order) {
    if (!old) return invalid()
    if (row.unchanged) songs = old.songs
    else {
      const byId = new Map(old.songs.map(song => [song.videoId, song]))
      for (const item of row.songs ?? []) {
        const song = portableSong(item)
        if (!song) return invalid()
        byId.set(song.videoId, song)
      }
      songs = row.order!.map(id => isVideo(id) && byId.get(id) || invalid())
    }
  } else {
    if (!Array.isArray(row.songs)) return invalid()
    songs = row.songs.map(item => portableSong(item) ?? invalid())
  }
  if (songs.length !== row.count || !songs.length || songs.length > PLAYLIST_CACHE_TRACKS ||
      songs !== old?.songs && new Set(songs.map(t => t.videoId)).size !== songs.length) return invalid()
  return songs
}

export class PlaylistCache {
  private scope = ''
  private entries = new Map<string, Snapshot>()
  private reading = new Map<string, object>()
  clear() {
    this.entries.clear()
    this.reading.clear()
  }
  async read(scope: string, id: string, request: (version?: number) => Promise<PlaylistResponse>): Promise<Publication> {
    if (scope !== this.scope) { this.clear(); this.scope = scope }
    const previous = this.entries.get(id)
    const ticket = {}
    this.reading.set(id, ticket)
    try {
      const row = await request(previous?.version)
      if (this.reading.get(id) !== ticket) throw new SocialError('changed', 'La solicitud de la playlist se sustituyó.')
      if (row.id !== id || !Number.isSafeInteger(row.version) || row.version < 1) return invalid()
      const songs = materialize(row, previous)
      this.entries.delete(id)
      this.entries.set(id, { owner: row.owner, version: row.version, songs })
      let count = 0
      for (const entry of this.entries.values()) count += entry.songs.length
      for (const [key, entry] of this.entries) {
        if (count <= PLAYLIST_CACHE_TRACKS && this.entries.size <= PLAYLIST_CACHE_ENTRIES) break
        this.entries.delete(key)
        count -= entry.songs.length
      }
      const { order, unchanged, ...info } = row
      return { ...info, songs }
    } catch (error) {
      if (this.reading.get(id) === ticket) this.entries.delete(id)
      throw error
    } finally {
      if (this.reading.get(id) === ticket) this.reading.delete(id)
    }
  }
}

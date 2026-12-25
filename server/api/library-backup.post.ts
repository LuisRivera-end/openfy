import { eq } from 'drizzle-orm'
import { z } from 'zod'
import { getDatabase, libraryConnection } from '../database'
import { playlists, tracks, youtubeSongs } from '../database/schema'
import { capturePlaylist } from '../utils/device-sync'
import { collectionIdSchema, saveYouTubeSong, setYouTubeFavorite } from '../utils/saved-music'
import { readSavedAlbums, saveAlbum, savedAlbumSchema } from '../utils/saved-albums'
import { youtubeSongSchema } from '../utils/youtube-schemas'

const backupSchema = z.object({
  favorites: z.array(collectionIdSchema),
  songs: z.array(z.preprocess(value => ({ album: null, artwork: null, duration: null, ...(value as object) }), youtubeSongSchema)),
  playlists: z.array(z.object({
    id: z.string().uuid(), name: z.string().trim().min(1).max(100), trackIds: z.array(collectionIdSchema),
  })),
  savedAlbums: z.array(savedAlbumSchema).default([]),
})

export default defineEventHandler(async event => {
  const backup = await readValidatedBody(event, backupSchema.parse)
  const db = getDatabase()
  return libraryConnection().transaction(() => {
    const songs = new Map(backup.songs.map(song => ['youtube:' + song.videoId, song]))
    const known = new Map(db.select({ id: youtubeSongs.videoId, favorite: youtubeSongs.favorite }).from(youtubeSongs).all()
      .map(row => ['youtube:' + row.id, row.favorite]))
    const locals = new Set(db.select({ id: tracks.id }).from(tracks).all().map(row => row.id))
    const favorites = new Set(backup.favorites)
    const ids = new Set([...favorites, ...backup.playlists.flatMap(list => list.trackIds)])
    for (const id of ids) {
      if (!id.startsWith('youtube:')) {
        if (favorites.has(id)) db.update(tracks).set({ favorite: true }).where(eq(tracks.id, id)).run()
      } else if (!known.has(id)) {
        const song = songs.get(id)
        if (!song) throw createError({ statusCode: 400, message: 'Faltan datos de una canción.' })
        saveYouTubeSong({ song, favorite: favorites.has(id) })
      } else if (favorites.has(id) && !known.get(id)) setYouTubeFavorite(id.slice(8), true)
    }
    for (const list of backup.playlists) {
      const existing = db.select().from(playlists).where(eq(playlists.id, list.id)).get()
      const trackIds = [...new Set([...(existing?.trackIds ?? []), ...list.trackIds.filter(id => id.startsWith('youtube:') || locals.has(id))])]
      if (existing && existing.trackIds.length === trackIds.length) continue
      const changes = { trackIds, updatedAt: Date.now(), revision: (existing?.revision ?? 0) + 1 }
      if (existing) db.update(playlists).set(changes).where(eq(playlists.id, list.id)).run()
      else db.insert(playlists).values({ ...list, ...changes }).run()
      capturePlaylist(list.id)
    }
    const albums = new Set(readSavedAlbums().map(album => album.id))
    for (const { id, savedAt, ...album } of backup.savedAlbums) if (!albums.has(id)) saveAlbum(id, album, savedAt)
    return { ok: true }
  })()
})

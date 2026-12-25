import { asc, eq, gt, sql } from 'drizzle-orm'
import { z } from 'zod'
import { getDatabase, libraryConnection } from '../database'
import { savedAlbums } from '../database/schema'
import type { SavedAlbum, SavedAlbumRecord } from '../../shared/types/music'
import type { SyncSavedAlbumsExchange } from '../../shared/types/sync'
import { acceptsAlbumChange, albumSnapshot, newestAlbumsFirst, nextAlbumStamp } from '../../shared/utils/saved-albums'
import { youtubeSongSchema } from './youtube-schemas'

/** Each entry carries its whole track list, so pages stay small. */
const PAGE = 20
const timestamp = z.number().int().nonnegative().max(8640000000000000)
export const albumIdSchema = z.string().regex(/^[\w-]{1,300}$/)

const contents = {
  title: z.string().trim().min(1).max(1000),
  artists: z.array(z.object({ id: z.string().max(300).nullish().transform(value => value ?? null), name: z.string().trim().min(1).max(1000) })).max(50),
  artwork: youtubeSongSchema.shape.artwork.optional().transform(value => value ?? null),
  year: z.number().int().min(0).max(9999).nullish().transform(value => value ?? null),
}
export const albumInputSchema = z.object({ ...contents, songs: z.array(youtubeSongSchema).min(1).max(1000) })
export const savedAlbumSchema = albumInputSchema.extend({ id: albumIdSchema, savedAt: timestamp })
const recordSchema = z.object({ ...contents, id: albumIdSchema, songs: z.array(youtubeSongSchema).max(1000),
  savedAt: timestamp, updatedAt: timestamp, deleted: z.boolean() })
  .refine(album => album.deleted || album.songs.length > 0, 'El álbum no tiene canciones.')
const acknowledgement = z.object({ id: z.string().min(1).max(300), updatedAt: timestamp })

function write(album: SavedAlbumRecord) {
  const cursor = sql<number>`(SELECT COALESCE(MAX(cursor), 0) + 1 FROM saved_albums)`
  const { id, ...values } = album.deleted ? { ...album, songs: [] } : album
  getDatabase().insert(savedAlbums).values({ id, ...values, cursor })
    .onConflictDoUpdate({ target: savedAlbums.id, set: { ...values, cursor } }).run()
}

const stored = (id: string) => getDatabase().select().from(savedAlbums).where(eq(savedAlbums.id, id)).get()

export function readSavedAlbums(): SavedAlbum[] {
  return getDatabase().select({ id: savedAlbums.id, title: savedAlbums.title, artists: savedAlbums.artists, artwork: savedAlbums.artwork,
    year: savedAlbums.year, songs: savedAlbums.songs, savedAt: savedAlbums.savedAt })
    .from(savedAlbums).where(eq(savedAlbums.deleted, false)).all().sort(newestAlbumsFirst)
}

export function saveAlbum(id: string, input: z.infer<typeof albumInputSchema>, savedAt?: number, now = Date.now()): SavedAlbum {
  return libraryConnection().transaction(() => {
    const previous = stored(id)
    const album = { ...albumSnapshot({ id, ...input }), savedAt: previous && !previous.deleted ? previous.savedAt : savedAt ?? now }
    write({ ...album, updatedAt: nextAlbumStamp(now, previous?.updatedAt), deleted: false })
    return album
  })()
}

export function removeAlbum(id: string, now = Date.now()) {
  return libraryConnection().transaction(() => {
    const previous = stored(id)
    if (!previous || previous.deleted) return false
    const { cursor: _cursor, ...album } = previous
    write({ ...album, updatedAt: nextAlbumStamp(now, previous.updatedAt), deleted: true })
    return true
  })()
}

/** Merges a phone's changes and returns what it has not seen. Invalid entries never block the rest. */
export function exchangeSavedAlbums(incoming: unknown[], cursor: number): { exchange: SyncSavedAlbumsExchange; applied: number } {
  return libraryConnection().transaction(() => {
    const accepted: SyncSavedAlbumsExchange['accepted'] = []
    let applied = 0
    for (const raw of incoming) {
      const parsed = recordSchema.safeParse(raw)
      const identity = acknowledgement.safeParse(raw)
      if (identity.success) accepted.push(identity.data)
      if (!parsed.success) {
        console.warn('[sync-library] Skipping invalid saved album', { issues: parsed.error.issues.map(issue => issue.path.join('.') || 'album') })
        continue
      }
      if (!acceptsAlbumChange(stored(parsed.data.id)?.updatedAt, parsed.data.updatedAt)) continue
      write(parsed.data)
      applied++
    }
    const rows = getDatabase().select().from(savedAlbums).where(gt(savedAlbums.cursor, cursor)).orderBy(asc(savedAlbums.cursor)).limit(PAGE + 1).all()
    const page = rows.slice(0, PAGE)
    return { applied, exchange: { accepted, changes: page.map(({ cursor: _cursor, ...album }) => album),
      cursor: page.at(-1)?.cursor ?? cursor, hasMore: rows.length > PAGE } }
  })()
}

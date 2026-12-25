import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest'
import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { randomUUID } from 'node:crypto'
import Database from 'better-sqlite3'
import { closeDatabase, dataPaths, libraryConnection, librarySchema } from '../../server/database'
import { createPairing, exchangeSync, pairDevice } from '../../server/utils/device-sync'
import { readSavedAlbums, removeAlbum, saveAlbum } from '../../server/utils/saved-albums'
import { readLibrary } from '../../server/utils/library'
import { acceptsAlbumChange, albumSnapshot, coversAlbumGroup, newestAlbumsFirst, nextAlbumStamp } from '../../shared/utils/saved-albums'
import type { SavedAlbumRecord } from '../../shared/types/music'
import lan from '../fixtures/lan-sync-contract.json'
import contract from '../fixtures/saved-albums-contract.json'

describe('saved albums contract', () => {
  it.each(contract.stamps)('stamp: $name', ({ now, stored, expected }) => expect(nextAlbumStamp(now, stored ?? undefined)).toBe(expected))
  it.each(contract.merges)('merge: $name', ({ stored, incoming, accepted }) => expect(acceptsAlbumChange(stored ?? undefined, incoming)).toBe(accepted))
  it.each(contract.groups)('group: $name', ({ album, videoIds, songs, covered }) =>
    expect(coversAlbumGroup({ id: album, videoIds: new Set(videoIds) }, songs.map(song => ({ ...song, videoId: song.videoId ?? undefined })))).toBe(covered))
  it('orders the most recently saved first', () => expect([...contract.order.albums].sort(newestAlbumsFirst).map(album => album.id)).toEqual(contract.order.expected))
  it('fills in the album of every stored song once', () => {
    const song = { videoId: 'aaaaaaaaaaa', title: 'Uno', artists: ['A'], album: null, artwork: null, duration: 1 }
    const album = albumSnapshot({ id: 'MPREb_x', title: 'Disco', artists: [], artwork: 'cover', year: null, songs: [song, song] })
    expect(album.songs).toEqual([{ ...song, album: 'Disco', albumId: 'MPREb_x', artwork: 'cover' }])
  })
})

describe('saved albums on the server', () => {
  let root: string, token: string
  const deviceId = randomUUID()
  const wire = contract.wire as SavedAlbumRecord
  const { id, savedAt: _savedAt, updatedAt: _updatedAt, deleted: _deleted, ...input } = wire
  const exchange = (savedAlbums: unknown[] | undefined, savedAlbumsCursor: number | undefined, extra = {}) =>
    exchangeSync(deviceId, token, 0, [], { savedAlbums, savedAlbumsCursor, ...extra })

  beforeAll(async () => {
    root = await mkdtemp(join(tmpdir(), 'openfy-saved-albums-'))
    vi.stubEnv('OPENFY_DATA_DIR', root)
    vi.stubEnv('OPENFY_SYNC_LAN', 'desktop')
    vi.stubEnv('OPENFY_SYNC_SERVICE_ID', randomUUID())
    vi.stubEnv('OPENFY_SYNC_PIN', lan.pin.cases[0]!.pin)
    vi.stubEnv('OPENFY_SYNC_PORT', '37421')
    vi.stubEnv('OPENFY_SYNC_NAME', 'PC de prueba')
    token = pairDevice(createPairing().code, deviceId, 'Teléfono').token
  })
  afterAll(async () => {
    closeDatabase()
    vi.unstubAllEnvs()
    await rm(root, { recursive: true, force: true })
  })

  it('migrates a schema 11 library without touching it', () => {
    libraryConnection()
    const file = join(dataPaths().root, 'openfy.sqlite')
    closeDatabase()
    const old = new Database(file)
    old.exec('DROP TABLE saved_albums; PRAGMA user_version = 11;'); old.close()
    expect(librarySchema()).toBe(13)
    expect(readSavedAlbums()).toEqual([])
  })

  it('saves an album without adding loose songs, and keeps its date when saved again', () => {
    expect(saveAlbum(id, input, undefined, 1000).savedAt).toBe(1000)
    expect(saveAlbum(id, input, undefined, 5000).savedAt).toBe(1000)
    expect(readSavedAlbums().map(album => album.songs.length)).toEqual([2])
    expect(readLibrary().youtubeSongs).toEqual([])
  })

  it('stays silent for phones that do not know about saved albums', () => {
    expect(exchange(undefined, undefined)).not.toHaveProperty('savedAlbums')
  })

  it('pages changes, applies the newest one and sends removals', () => {
    const first = exchange([], 0).savedAlbums!
    expect(first.changes).toEqual([expect.objectContaining({ id, deleted: false, updatedAt: 5000 })])
    expect(exchange([], first.cursor).savedAlbums!.changes).toEqual([])

    const stale = exchange([{ ...wire, updatedAt: 4000, title: 'Viejo' }], first.cursor).savedAlbums!
    expect(stale.accepted).toEqual([{ id, updatedAt: 4000 }])
    expect(readSavedAlbums()[0]!.title).toBe(wire.title)

    exchange([{ ...wire, updatedAt: 6000, title: 'Nuevo' }], first.cursor)
    expect(readSavedAlbums()[0]!.title).toBe('Nuevo')

    removeAlbum(id, 10)
    const removed = exchange([], first.cursor).savedAlbums!
    expect(removed.changes).toEqual([expect.objectContaining({ id, deleted: true, updatedAt: 6001, songs: [] })])
    expect(readSavedAlbums()).toEqual([])
  })

  it('acknowledges an invalid entry without losing the valid ones', () => {
    const other = { ...wire, id: 'MPREb_other', updatedAt: 7000 }
    const result = exchange([{ ...wire, updatedAt: 9000, songs: [] }, other], 0).savedAlbums!
    expect(result.accepted).toHaveLength(2)
    expect(readSavedAlbums().map(album => album.id)).toEqual(['MPREb_other'])
  })

  it('accepts songs and albums with omitted optional fields', () => {
    const { year: _year, artwork: _artwork, ...partial } = wire
    exchange([{ ...partial, id: 'MPREb_partial', updatedAt: 1, artists: [{ name: 'Sin id' }] }], 0)
    expect(readSavedAlbums().find(album => album.id === 'MPREb_partial')).toMatchObject({ year: null, artwork: null, artists: [{ id: null, name: 'Sin id' }] })
  })

  it('pages many albums', () => {
    const many = Array.from({ length: 25 }, (_, index) => ({ ...wire, id: `MPREb_many${index}`, updatedAt: 1 }))
    exchange(many, 0)
    let cursor = 0, more = true
    const seen = new Set<string>()
    while (more) {
      const page = exchange([], cursor).savedAlbums!
      for (const album of page.changes) seen.add(album.id)
      cursor = page.cursor; more = page.hasMore
    }
    expect(seen.size).toBeGreaterThanOrEqual(27)
  })

  it('respects the library synchronization preference', () => {
    const preferences = { syncLibrary: false, syncTelemetry: false, telemetryConfirmedAt: 0, preferencesUpdatedAt: Date.now() }
    expect(exchange([{ ...wire, id: 'MPREb_off', updatedAt: 1 }], 0, { preferences })).not.toHaveProperty('savedAlbums')
    expect(readSavedAlbums().some(album => album.id === 'MPREb_off')).toBe(false)
  })
})

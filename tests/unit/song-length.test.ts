import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { closeDatabase, getDatabase, libraryConnection } from '../../server/database'
import { assets, playlists, youtubeAudio, youtubeSongs } from '../../server/database/schema'
import { capturePlaylist, repairDoubledLengths, seedSync } from '../../server/utils/device-sync'
import { saveYouTubeSong } from '../../server/utils/saved-music'
import { isDoubledLength, realLength } from '../../shared/utils/song-length'
import type { YouTubeSong } from '../../shared/types/music'
import contract from '../fixtures/song-length-contract.json'

let root: string
const make = (videoId: string, duration: number | null): YouTubeSong => ({ videoId, title: videoId, artists: ['Openfy'], album: null, artwork: null, duration })
const length = (videoId: string) => (JSON.parse((libraryConnection().prepare('SELECT song FROM youtube_songs WHERE video_id=?').get(videoId) as { song: string }).song) as YouTubeSong).duration
const synced = (id: string) => libraryConnection().prepare('SELECT revision,payload FROM sync_entities WHERE entity_id=?').get(id) as { revision: number; payload: string }
beforeAll(async () => { root = await mkdtemp(join(tmpdir(), 'openfy-length-')); process.env.OPENFY_DATA_DIR = root })
afterAll(async () => { closeDatabase(); delete process.env.OPENFY_DATA_DIR; await rm(root, { recursive: true, force: true }) })

describe('song length', () => {
  it.each(contract.cases)('$name', ({ seconds, known, doubled }) => {
    expect(isDoubledLength(seconds, known)).toBe(doubled)
    if (seconds !== null) expect(realLength(seconds, known)).toBe(doubled ? known : seconds)
  })

  it('never replaces a known length with twice it, and accepts the real one', () => {
    saveYouTubeSong({ song: make('LengthSave1', 191), favorite: true })
    saveYouTubeSong({ song: make('LengthSave1', 381) })
    expect(length('LengthSave1')).toBe(191)
    saveYouTubeSong({ song: make('LengthSave1', 191.2) })
    expect(length('LengthSave1')).toBe(191.2)
    saveYouTubeSong({ song: make('LengthSave2', 520.97) })
    saveYouTubeSong({ song: make('LengthSave2', 260.5) })
    expect(length('LengthSave2')).toBe(260.5)
  })

  it('repairs songs already saved at twice the length of their file and sends them to the phones once', () => {
    const db = getDatabase()
    const add = (id: string, saved: number, file?: number) => {
      db.insert(youtubeSongs).values({ videoId: id, song: make(id, saved), favorite: true, addedAt: 1 }).run()
      if (file === undefined) return
      db.insert(assets).values({ id, filename: `${id}.m4a`, mime: 'audio/mp4', bytes: 1, hash: id, variant: 'original' }).run()
      db.insert(youtubeAudio).values({ videoId: id, assetId: id, duration: file, artwork: null, palette: [], downloadedAt: 1 }).run()
    }
    add('LengthFix01', 520.9750566893424, 260.5511111111111); add('LengthFix02', 468, 467.6); add('LengthFix03', 400)
    db.insert(playlists).values({ id: 'length-list', name: 'Lista', trackIds: ['youtube:LengthFix01'], revision: 1, updatedAt: 1 }).run()
    seedSync(); capturePlaylist('length-list')
    const before = synced('youtube:LengthFix01').revision

    expect(repairDoubledLengths()).toBe(1)
    expect([length('LengthFix01'), length('LengthFix02'), length('LengthFix03')]).toEqual([260.5511111111111, 468, 400])
    expect(synced('youtube:LengthFix01').revision).toBe(before + 1)
    expect(JSON.parse(synced('youtube:LengthFix01').payload).song.duration).toBe(260.5511111111111)
    expect(JSON.parse(synced('length-list').payload).songs[0].duration).toBe(260.5511111111111)
    expect(repairDoubledLengths()).toBe(0)
    expect(synced('youtube:LengthFix01').revision).toBe(before + 1)
  })
})

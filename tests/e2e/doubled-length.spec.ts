import { test, expect } from '@playwright/test'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { generateAudio } from '../helpers/audio'
import type { YouTubeSong } from '../../shared/types/music'

test.use({ serviceWorkers: 'block' })
const make = (videoId: string, title: string): YouTubeSong => ({ videoId, title, artists: ['Duración Openfy'], album: 'Duración', albumId: null, artwork: null, duration: 12 })
const first = make('DoubleLen01', 'Duración primera'), second = make('DoubleLen02', 'Duración segunda')
let directory: string, playlistId: string
test.beforeAll(async ({ request }) => {
  directory = await mkdtemp(join(tmpdir(), 'openfy-doubled-length-'))
  // 12 s of song inside a longer file: like the silence Safari goes on playing after the song.
  const audio = join(directory, 'long.m4a'); generateAudio(audio, { duration: 24, format: 'aac', frequency: 337 })
  for (const song of [first, second]) expect((await request.post(`/__test/youtube-audio?videoId=${song.videoId}`, { data: await readFile(audio) })).ok()).toBe(true)
  for (const song of [first, second]) expect((await request.put('/api/music/saved', { data: { song, favorite: true } })).ok()).toBe(true)
  const playlist = await (await request.post('/api/playlists', { data: { name: 'Duración doble' } })).json()
  playlistId = playlist.id
  expect((await request.put(`/api/playlists/${playlist.id}`, { data: { ...playlist, trackIds: [`youtube:${first.videoId}`, `youtube:${second.videoId}`] } })).ok()).toBe(true)
})
test.afterAll(async () => { await rm(directory, { recursive: true, force: true }) })

test('ends the song at its real length when the browser reports twice as much, and never saves it', async ({ page, request }) => {
  await page.addInitScript(() => localStorage.setItem('openfy-audio-effects', JSON.stringify({ transitionMode: 'off' })))
  await page.goto(`/playlist/${playlistId}`)
  await page.getByRole('button', { name: 'Reproducir esta colección', exact: true }).click()
  const stored = () => page.evaluate(() => new Promise<{ title: string, durations: number[] }>((resolve, reject) => {
    const open = indexedDB.open('openfy'); open.onerror = () => reject(open.error)
    open.onsuccess = () => {
      const db = open.result, get = db.transaction('snapshots').objectStore('snapshots').get('playback')
      get.onerror = () => reject(get.error)
      get.onsuccess = () => {
        const value = get.result?.value
        resolve({ title: value?.queue[value.index]?.song?.title, durations: value?.queue.map((entry: { song: { duration: number } }) => entry.song.duration) ?? [] })
        db.close()
      }
    }
  }))
  await expect.poll(async () => (await stored()).title).toBe(first.title)
  // It moves on after 12 s and the margin, long before the 24 s the element reports.
  await expect.poll(async () => (await stored()).title, { timeout: 20_000 }).toBe(second.title)
  expect((await stored()).durations).toEqual([12, 12])
  const saved = (await (await request.get('/api/library')).json()).youtubeSongs as { song: YouTubeSong }[]
  expect(saved.find(item => item.song.videoId === first.videoId)!.song.duration).toBe(12)
})

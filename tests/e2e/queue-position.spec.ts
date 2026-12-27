import { test, expect, type Page } from '@playwright/test'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { generateAudio } from '../helpers/audio'
import type { PlaybackSnapshotV3, YouTubeSong } from '../../shared/types/music'
import { addToQueue } from '../helpers/ui'

test.use({ serviceWorkers: 'block' })
const make = (videoId: string, title: string): YouTubeSong => ({ videoId, title, artists: ['Cola Openfy'], album: 'Cola', albumId: null, artwork: null, duration: 30 })
const first = make('QueuePos001', 'Cola primera'), second = make('QueuePos002', 'Cola segunda'), added = make('QueuePos003', 'Cola añadida')
let directory: string, playlistId: string
test.beforeAll(async ({ request }) => {
  directory = await mkdtemp(join(tmpdir(), 'openfy-queue-position-'))
  const audio = join(directory, 'queue.m4a'); generateAudio(audio, { duration: 30, format: 'aac', frequency: 337 })
  // These favorites can also be shuffled by later specs sharing the server.
  const data = await readFile(audio)
  for (const { videoId } of [first, second, added]) {
    expect((await request.post('/__test/youtube-audio?videoId=' + videoId, { data })).ok()).toBe(true)
  }
  for (const song of [first, second]) expect((await request.put('/api/music/saved', { data: { song, favorite: true } })).ok()).toBe(true)
  const playlist = await (await request.post('/api/playlists', { data: { name: 'Cola de prueba' } })).json()
  playlistId = playlist.id
  expect((await request.put(`/api/playlists/${playlist.id}`, { data: { ...playlist, trackIds: [`youtube:${first.videoId}`, `youtube:${second.videoId}`] } })).ok()).toBe(true)
})
test.afterAll(async () => { await rm(directory, { recursive: true, force: true }) })

async function snapshot(page: Page) {
  return page.evaluate(() => new Promise<PlaybackSnapshotV3>((resolve, reject) => {
    const open = indexedDB.open('openfy'); open.onerror = () => reject(open.error)
    open.onsuccess = () => { const db = open.result, get = db.transaction('snapshots').objectStore('snapshots').get('playback'); get.onsuccess = () => { resolve(get.result?.value); db.close() }; get.onerror = () => reject(get.error) }
  }))
}
async function queuedTitles(page: Page) {
  return (await snapshot(page)).queue.map(entry => entry.source === 'youtube' ? entry.song?.title : entry.trackId)
}
async function addWhilePlayingPlaylist(page: Page, info: Parameters<typeof addToQueue>[1]) {
  await page.route('**/api/music/recommendations**', route => route.fulfill({ json: { songs: [], generatedAt: 0, stale: false, error: null } }))
  await page.route('**/api/music/search**', route => {
    const type = new URL(route.request().url()).searchParams.get('type')
    return route.fulfill({ json: type === 'artist' ? { artists: [], nextCursor: null } : type === 'album' ? { albums: [], nextCursor: null } : type === 'video' ? { videos: [], nextCursor: null } : { songs: [added], nextCursor: null } })
  })
  await page.goto(`/playlist/${playlistId}`)
  await page.getByRole('button', { name: 'Reproducir esta colección', exact: true }).click()
  await expect.poll(async () => (await snapshot(page))?.queue.length).toBe(2)
  await page.goto('/search')
  await page.getByRole('tab', { name: 'Canciones', exact: true }).click()
  await page.getByRole('textbox', { name: 'Buscar en YouTube Music', exact: true }).fill(added.title)
  await addToQueue(page, info, added.title)
  await expect.poll(async () => (await snapshot(page))?.queue.length).toBe(3)
}

test('adds to the end of the queue by default', async ({ page }, info) => {
  await addWhilePlayingPlaylist(page, info)
  expect(await queuedTitles(page)).toEqual([first.title, second.title, added.title])
})

test('adds after the current song when the setting says so', async ({ page }, info) => {
  await page.addInitScript(() => localStorage.setItem('openfy-queue-position', 'next'))
  await addWhilePlayingPlaylist(page, info)
  expect(await queuedTitles(page)).toEqual([first.title, added.title, second.title])
})
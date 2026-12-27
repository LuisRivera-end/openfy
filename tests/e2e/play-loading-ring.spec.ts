import { test, expect, type APIRequestContext, type Page } from '@playwright/test'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve, sep } from 'node:path'
import { generateAudio } from '../helpers/audio'
import type { Library, Track, YouTubeSong } from '../../shared/types/music'
import { importButton } from '../helpers/ui'

test.use({ serviceWorkers: 'block' })

let directory = ''
let localTrack: Track
let audio = Buffer.alloc(0)
const videoSong: YouTubeSong = {
  videoId: 'ringvideo01',
  title: 'Canción con vídeo',
  artists: ['Openfy'],
  album: 'Pruebas',
  artwork: null,
  duration: 20,
}

async function importLocal(request: APIRequestContext) {
  const path = join(directory, 'Anillo local.m4a')
  generateAudio(path, { duration: 20, format: 'aac', frequency: 390 })
  audio = await readFile(path)
  const res = await request.post('/api/imports?filename=Anillo%20local.m4a', {
    data: audio,
    headers: { 'Content-Type': 'application/octet-stream' },
  })
  expect(res.status()).toBe(202)
  await expect.poll(async () =>
    ((await (await request.get('/api/library')).json()) as Library).tracks.some(t => t.title === 'Anillo local')
  ).toBe(true)
  localTrack = ((await (await request.get('/api/library')).json()) as Library).tracks.find(t => t.title === 'Anillo local')!
}

async function setAudioBuffering(page: Page, active: boolean) {
  await page.getByTestId('audio-engine').evaluate((el, buffering) => {
    el.dispatchEvent(new Event(buffering ? 'waiting' : 'playing'))
  }, active)
}

test.beforeAll(async ({ request }) => {
  directory = await mkdtemp(join(tmpdir(), 'openfy-ring-e2e-'))
  await importLocal(request)
  expect((await request.post(`/__test/youtube-audio?videoId=${videoSong.videoId}&contentType=audio%2Fmp4`, { data: audio })).ok()).toBeTruthy()
  expect((await request.post('/__test/music-video', { data: { songVideoId: videoSong.videoId, result: { videoId: videoSong.videoId, duration: 20, kind: 'self' } } })).ok()).toBeTruthy()
})

test.afterAll(async () => {
  if (!directory) return
  expect(resolve(directory).startsWith(resolve(tmpdir()) + sep)).toBe(true)
  await rm(directory, { recursive: true, force: true })
})

test('shows Spotify-style loading ring around play/pause in PlayerBar and ImmersivePlayer without hiding glyph', async ({ page }) => {
  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  await page.getByRole('button', { name: `Reproducir ${localTrack.title}`, exact: true }).click()

  const playerBar = page.getByRole('contentinfo', { name: 'Reproductor' })
  const barPlay = playerBar.locator('.play-button')
  await expect(barPlay).toBeVisible()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((el: HTMLAudioElement) => !el.paused && el.currentTime > 0.2)).toBe(true)

  await setAudioBuffering(page, true)
  await expect(barPlay).toHaveAttribute('data-buffering', 'true')
  await expect(barPlay.locator('.play-loading-ring')).toBeVisible()
  // The play/pause icon remains visible inside the button instead of being replaced by a spinner icon.
  await expect(barPlay.locator('[data-icon="loading"]')).toHaveCount(0)
  await expect(barPlay.locator('[data-icon="pause"], [data-icon="play"]')).toHaveCount(1)

  // Verify Minimal theme uses the rounded-rect ring variant in PlayerBar.
  await page.evaluate(() => {
    document.documentElement.dataset.theme = 'minimal'
    document.documentElement.dataset.mode = 'dark'
  })
  await expect(barPlay.locator('.play-loading-ring-rect.play-loading-ring-arc')).toBeVisible()
  await expect(barPlay.locator('.play-loading-ring-circle.play-loading-ring-arc')).toBeHidden()
  await page.evaluate(() => {
    document.documentElement.dataset.theme = 'classic'
  })

  // Open expanded player / Big Picture and verify the ring renders around its primary button too.
  await page.getByRole('button', { name: 'Abrir reproductor ampliado', exact: true }).click()
  const dialog = page.getByRole('dialog', { name: 'Reproductor ampliado' })
  await expect(dialog).toBeVisible()
  const expandedPlay = dialog.locator('.immersive-transport .play-button')
  await expect(expandedPlay).toHaveAttribute('data-buffering', 'true')
  await expect(expandedPlay.locator('.play-loading-ring')).toBeVisible()
  await expect(expandedPlay.locator('.play-loading-ring-circle.play-loading-ring-arc')).toBeVisible()
  await expect(expandedPlay.locator('[data-icon="pause"], [data-icon="play"]')).toHaveCount(1)

  await setAudioBuffering(page, false)
  await expect(expandedPlay).not.toHaveAttribute('data-buffering', 'true')
  await expect(expandedPlay.locator('.play-loading-ring')).toHaveCount(0)
  await expect(barPlay.locator('.play-loading-ring')).toHaveCount(0)
})

test('shows loading ring around play/pause in MusicVideoStage', async ({ page }) => {
  await page.route('**/api/music/search?*', route => {
    const type = new URL(route.request().url()).searchParams.get('type')
    return route.fulfill({
      json: type === 'video' ? { videos: [], nextCursor: null }
        : type === 'artist' ? { artists: [], nextCursor: null }
          : type === 'album' ? { albums: [], nextCursor: null }
            : { songs: [videoSong], nextCursor: null },
    })
  })
  await page.goto('/search')
  await expect(importButton(page)).toBeEnabled()
  await page.getByRole('textbox', { name: 'Buscar en YouTube Music' }).fill('Canción')
  await page.getByRole('tab', { name: 'Canciones', exact: true }).click()
  await page.getByRole('button', { name: `Reproducir ${videoSong.title}`, exact: true }).click()

  await page.getByRole('button', { name: 'Abrir reproductor ampliado', exact: true }).click()
  const dialog = page.getByRole('dialog', { name: 'Reproductor ampliado' })
  await expect(dialog).toBeVisible()
  const videoRadio = dialog.getByRole('radio', { name: 'Vídeo', exact: true })
  await expect(videoRadio).toBeVisible()
  await videoRadio.click()

  const stagePlay = dialog.locator('.video-stage .play-button, .video-stage .video-stage-play').first()
  await expect(stagePlay).toBeVisible()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((el: HTMLAudioElement) => !el.paused && el.currentTime > 0.2)).toBe(true)
  await setAudioBuffering(page, true)
  await expect(stagePlay).toHaveAttribute('data-buffering', 'true')
  await expect(stagePlay.locator('.play-loading-ring')).toBeVisible()

  await setAudioBuffering(page, false)
  await expect(stagePlay).not.toHaveAttribute('data-buffering', 'true')
  await expect(stagePlay.locator('.play-loading-ring')).toHaveCount(0)
})

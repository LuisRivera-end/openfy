import { test, expect, type APIRequestContext, type Page } from '@playwright/test'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve, sep } from 'node:path'
import { generateAudio } from '../helpers/audio'
import type { YouTubeSong, YouTubeVideo } from '../../shared/types/music'
import { importButton } from '../helpers/ui'

test.use({ serviceWorkers: 'block' })

const song = (videoId: string): YouTubeSong => ({ videoId, title: 'Horizonte remoto', artists: ['Openfy'], album: 'Pruebas', artwork: null, duration: 20 })
const counterpart = { videoId: 'omvfixtr001', duration: 40, kind: 'counterpart' as const }
const video: YouTubeVideo = { ...song('omvfixtr001'), title: 'Horizonte remoto — video oficial', videoType: 'OMV', views: '1 M vistas' }
let directory = ''
let audio = Buffer.alloc(0)

async function boot(page: Page, path = '/search') {
  await page.goto(path)
  await expect(importButton(page)).toBeEnabled()
  await expect(page.getByRole('textbox', { name: 'Buscar en YouTube Music' })).toBeVisible()
}
async function installAudio(request: APIRequestContext, videoId: string) {
  expect((await request.post(`/__test/youtube-audio?videoId=${videoId}&contentType=audio%2Fmpeg`, { data: audio })).ok()).toBeTruthy()
}
async function installMatch(request: APIRequestContext, songVideoId: string, result: unknown) {
  expect((await request.post('/__test/music-video', { data: { songVideoId, result } })).ok()).toBeTruthy()
}
async function mockSearch(page: Page, songs: YouTubeSong[], videos: YouTubeVideo[] = []) {
  await page.route('**/api/music/search?*', route => {
    const type = new URL(route.request().url()).searchParams.get('type')
    return route.fulfill({ json: type === 'video' ? { videos, nextCursor: null } : type === 'artist' ? { artists: [], nextCursor: null } : type === 'album' ? { albums: [], nextCursor: null } : { songs, nextCursor: null } })
  })
}
async function playSearchSong(page: Page, item: YouTubeSong) {
  await mockSearch(page, [item])
  await boot(page)
  await page.getByRole('textbox', { name: 'Buscar en YouTube Music' }).fill('Horizonte')
  await page.getByRole('tab', { name: 'Canciones', exact: true }).click()
  await page.getByRole('button', { name: `Reproducir ${item.title}`, exact: true }).click()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((el: HTMLAudioElement) => !el.paused && el.currentTime > 0.3)).toBe(true)
}
async function openExpanded(page: Page) {
  const open = page.getByRole('button', { name: 'Abrir reproductor ampliado', exact: true })
  if (await open.isVisible()) await open.click()
  await expect(page.getByRole('dialog', { name: 'Reproductor ampliado' })).toBeVisible()
}

test.beforeAll(async () => {
  directory = await mkdtemp(join(tmpdir(), 'openfy-music-video-'))
  const path = join(directory, 'fixture.mp3')
  generateAudio(path, { duration: 30, format: 'mp3', frequency: 370 })
  audio = await readFile(path)
})
test.afterAll(async () => {
  if (!directory) return
  expect(resolve(directory).startsWith(resolve(tmpdir()) + sep)).toBe(true)
  await rm(directory, { recursive: true, force: true })
})

test('asks before streaming a clip on mobile data', async ({ page, request }) => {
  await page.addInitScript(() => Object.defineProperty(navigator, 'connection', { configurable: true, value: Object.assign(new EventTarget(), { type: 'cellular', saveData: false }) }))
  const item = song('meteredsng1')
  await installAudio(request, item.videoId)
  await installMatch(request, item.videoId, counterpart)
  const clips: string[] = []
  page.on('request', sent => { if (sent.url().includes(`/youtube/${counterpart.videoId}/`)) clips.push(sent.url()) })
  await playSearchSong(page, item)
  await openExpanded(page)
  await page.getByRole('radio', { name: 'Vídeo', exact: true }).click()
  await expect(page.getByText('¿Permitir el uso de datos móviles para los vídeos?')).toBeVisible()
  expect(clips).toEqual([])
  const clip = page.locator('dialog video')
  await expect(clip).toHaveCount(0)
  await page.getByRole('button', { name: 'Permitir', exact: true }).click()
  // WebKit's media stack hides its requests from Playwright: check the clip itself, in the low quality.
  await expect(clip).toHaveAttribute('src', new RegExp(`/youtube/${counterpart.videoId}/video\\?q=360$`))
})

test('keeps the expanded player in song mode when no video match exists', async ({ page, request }) => {
  const item = song('nomatch0001')
  await installMatch(request, item.videoId, { videoId: null, duration: null, kind: null })
  await installAudio(request, item.videoId)
  await playSearchSong(page, item)
  await openExpanded(page)
  await expect(page.locator('.playback-mode')).toHaveCount(0)
})

test('switches a counterpart in proportion, follows seeks, pauses and restores the song', async ({ page, request }, info) => {
  const item = song('counter0011')
  await installAudio(request, item.videoId)
  await installAudio(request, counterpart.videoId)
  await installMatch(request, item.videoId, counterpart)
  await playSearchSong(page, item)
  await openExpanded(page)
  await expect(page.locator('.playback-mode')).toBeVisible()
  if (info.project.name === 'chromium') await page.screenshot({ path: 'output/playwright/music-videos/player-song-desktop.png' })

  const engine = page.getByTestId('audio-engine')
  await engine.evaluate((el: HTMLAudioElement) => { el.currentTime = 4 })
  await expect.poll(() => engine.evaluate((el: HTMLAudioElement) => el.currentTime)).toBeGreaterThan(3.8)
  await page.getByRole('radio', { name: 'Vídeo', exact: true }).click()
  await expect.poll(() => engine.getAttribute('src')).toContain(`/api/music/youtube/${counterpart.videoId}/stream`)
  await expect.poll(() => engine.evaluate((el: HTMLAudioElement) => el.currentTime)).toBeGreaterThan(7)
  await expect.poll(() => engine.evaluate((el: HTMLAudioElement) => Math.abs(el.currentTime - 8) < 1.5)).toBe(true)
  const musicVideo = page.locator('video.music-video')
  await expect(musicVideo).toHaveAttribute('src', new RegExp(`/api/music/youtube/${counterpart.videoId}/video\\?q=(1080|360)`))
  await expect.poll(() => musicVideo.evaluate((el: HTMLVideoElement) => el.readyState >= 2)).toBe(true, { timeout: 15000 })
  if (info.project.name === 'chromium') await page.screenshot({ path: 'output/playwright/music-videos/player-video-desktop.png' })
  if (info.project.name === 'mobile-webkit') await page.screenshot({ path: 'output/playwright/music-videos/player-video-mobile.png' })

  const expanded = page.getByRole('dialog', { name: 'Reproductor ampliado' })
  await expanded.hover()
  await expanded.getByRole('button', { name: 'Pausar en reproductor ampliado', exact: true }).click()
  await expect(engine).toHaveJSProperty('paused', true)
  await expanded.getByRole('button', { name: 'Reproducir en reproductor ampliado', exact: true }).click()
  await expect.poll(() => engine.evaluate((el: HTMLAudioElement) => !el.paused)).toBe(true)
  await engine.evaluate((el: HTMLAudioElement) => { el.currentTime = 12 })
  await expect.poll(() => page.evaluate(() => {
    const picture = document.querySelector<HTMLVideoElement>('video.music-video')
    const sound = document.querySelector<HTMLAudioElement>('[data-testid="audio-engine"]')
    return !!picture && !!sound && Math.abs(picture.currentTime - sound.currentTime) < 1.5
  })).toBe(true)
  await page.getByRole('radio', { name: 'Canción', exact: true }).click()
  await expect.poll(() => engine.getAttribute('src')).toContain(`/api/music/youtube/${item.videoId}/stream`)
  await expect.poll(() => engine.evaluate((el: HTMLAudioElement) => el.currentTime)).toBeGreaterThan(5)
  await expect.poll(() => page.locator('video.music-video').evaluateAll(elements => elements[0]?.getAttribute('src') ?? null)).toBeNull()

  await page.getByRole('radio', { name: 'Vídeo', exact: true }).click()
  await expect(musicVideo).toHaveAttribute('src', /\/video\?q=/)
  const close = page.getByRole('button', { name: 'Cerrar reproductor ampliado', exact: true })
  if (await close.isVisible()) await close.click()
  else await page.getByRole('button', { name: 'Salir de Big Picture', exact: true }).click()
  await expect.poll(() => page.locator('video.music-video').evaluateAll(elements => elements[0]?.getAttribute('src') ?? null)).toBeNull()
  await expect(engine).toHaveJSProperty('paused', false)
})

test('retries a transient video failure until the clip plays', async ({ page, request }) => {
  const item = song('retryvid001')
  const flaky = { ...counterpart, videoId: 'omvflaky001' }
  await installAudio(request, item.videoId)
  await installAudio(request, flaky.videoId)
  await installMatch(request, item.videoId, flaky)
  // The first two picture requests answer 503, as when YouTube fails for a moment.
  await request.post('/__test/music-video', { data: { videoId: flaky.videoId, failTimes: 2 } })
  await playSearchSong(page, item)
  await openExpanded(page)
  await page.getByRole('radio', { name: 'Vídeo', exact: true }).click()
  await expect(page.locator('.video-stage')).toBeVisible()
  await expect.poll(() => page.locator('video.music-video').evaluate((el: HTMLVideoElement) => el.readyState >= 2), { timeout: 30000 }).toBe(true)
  await expect(page.locator('.video-stage-notice')).toHaveCount(0)
  await expect(page.getByTestId('audio-engine')).toHaveJSProperty('paused', false)
})

test('shows the video failure notice after the retries while the audio keeps playing', async ({ page, request }) => {
  test.setTimeout(90000)
  const item = song('failvid0001')
  // A clip of its own: the fixture server is shared by both projects, so a failure must not leak into later tests.
  const broken = { ...counterpart, videoId: 'omvbroken01' }
  await installAudio(request, item.videoId)
  await installAudio(request, broken.videoId)
  await installMatch(request, item.videoId, broken)
  await request.post('/__test/music-video', { data: { videoId: broken.videoId, fail: true } })
  await playSearchSong(page, item)
  await openExpanded(page)
  await page.getByRole('radio', { name: 'Vídeo', exact: true }).click()
  // Five retries (1 + 2 + 4 + 6 + 8 s) before the notice stays.
  await expect(page.locator('.video-stage-notice')).toBeVisible({ timeout: 45000 })
  await expect(page.getByRole('status').filter({ hasText: 'No se pudo cargar el vídeo' })).toHaveCount(1)
  await expect(page.locator('.video-stage')).toBeVisible()
  await expect(page.getByTestId('audio-engine')).toHaveJSProperty('paused', false)
})

test('does not offer a failed clip again after the audio falls back to the song', async ({ page, request }, info) => {
  test.setTimeout(120000)
  const item = song('failctr0001')
  // A counterpart of its own: its picture always fails, so the deck must hand the audio back to the song.
  const broken = { videoId: 'omvfailc001', duration: 40, kind: 'counterpart' as const }
  await installAudio(request, item.videoId)
  await installAudio(request, broken.videoId)
  await installMatch(request, item.videoId, broken)
  await request.post('/__test/music-video', { data: { videoId: broken.videoId, fail: true } })
  const clipRequests: string[] = []
  page.on('request', req => { if (req.url().includes(`/api/music/youtube/${broken.videoId}/video`)) clipRequests.push(req.url()) })
  await playSearchSong(page, item)
  await openExpanded(page)
  await page.getByRole('radio', { name: 'Vídeo', exact: true }).click()
  // Five retries (1 + 2 + 4 + 6 + 8 s) before the notice stays; the song takes over the audio.
  await expect(page.locator('.video-stage-notice')).toBeVisible({ timeout: 45000 })
  await expect(page.getByRole('status').filter({ hasText: 'No se pudo cargar el vídeo' })).toHaveCount(1)
  await expect.poll(() => page.getByTestId('audio-engine').getAttribute('src')).toContain(`/api/music/youtube/${item.videoId}/stream`)
  await expect(page.getByTestId('audio-engine')).toHaveJSProperty('paused', false)
  const failedAttempts = clipRequests.length
  // WebKit's media stack fetches the clip outside Playwright's request events (see tests/helpers/server.mjs), so only Chromium counts them.
  const countsClips = info.project.name === 'chromium'
  // The error event and the rejected play() promise must not count twice.
  if (countsClips) expect(failedAttempts).toBe(6)

  // Leave the player and start the same song again: its failed clip is not offered, so no picture is requested.
  const close = page.getByRole('button', { name: 'Cerrar reproductor ampliado', exact: true })
  if (await close.isVisible()) await close.click()
  else await page.getByRole('button', { name: 'Salir de Big Picture', exact: true }).click()
  await page.getByRole('button', { name: `Reproducir ${item.title}`, exact: true }).click()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((el: HTMLAudioElement) => !el.paused && el.currentTime > 0.3)).toBe(true)
  await expect(page.getByTestId('audio-engine')).toHaveAttribute('src', new RegExp(`/api/music/youtube/${item.videoId}/stream`))
  await expect(page.locator('video.music-video')).toHaveCount(0)
  await expect(page.locator('.video-stage')).toHaveCount(0)
  if (countsClips) expect(clipRequests.length).toBe(failedAttempts)
})

for (const delayTrack of ['stream', 'video']) {
  test(`starts both clocks together when ${delayTrack} arrives late`, async ({ page, request }) => {
    const clip = { ...video, videoId: delayTrack === 'stream' ? 'latesound01' : 'latevideo01' }
    await installAudio(request, clip.videoId)
    await request.post('/__test/music-video', { data: { videoId: clip.videoId, delayTrack } })
    await mockSearch(page, [], [clip])
    await boot(page)
    await page.getByRole('textbox', { name: 'Buscar en YouTube Music' }).fill('Horizonte')
    await page.getByRole('tab', { name: 'Vídeos', exact: true }).click()
    await page.locator('.video-card').click()
    const start = await page.evaluate(async () => {
      const audio = document.querySelector<HTMLAudioElement>('[data-testid="audio-engine"]')!
      const deadline = performance.now() + 5000
      while (performance.now() < deadline) {
        const picture = document.querySelector<HTMLVideoElement>('video.music-video')
        if (picture && (audio.currentTime > 0.04 || picture.currentTime > 0.04)) {
          return { drift: Math.abs(picture.currentTime - audio.currentTime), opacity: Number(getComputedStyle(picture).opacity),
            audioRate: audio.playbackRate, playing: !picture.paused && !audio.paused }
        }
        await new Promise(requestAnimationFrame)
      }
      throw new Error('Neither clock started')
    })
    expect(start).toMatchObject({ opacity: 1, audioRate: 1, playing: true })
    expect(start.drift).toBeLessThan(0.1)
    await expect.poll(() => page.evaluate(() => {
      const audio = document.querySelector<HTMLAudioElement>('[data-testid="audio-engine"]')!
      const picture = document.querySelector<HTMLVideoElement>('video.music-video')!
      return Math.min(audio.currentTime, picture.currentTime)
    })).toBeGreaterThan(0.6)
  })
}

test('prepares only the focused clip without fetching media and plays even if preparation fails', async ({ page, request }) => {
  const hints: (string | null)[] = []
  const media: string[] = []
  await page.route('**/api/music/video/prepare*', route => {
    const id = new URL(route.request().url()).searchParams.get('videoId')
    hints.push(id)
    return route.fulfill({ status: id ? 503 : 204 })
  })
  page.on('request', request => {
    if (/\/youtube\/[^/]+\/(stream|video)\b/.test(request.url())) media.push(request.url())
  })
  await installAudio(request, video.videoId)
  await installMatch(request, video.videoId, { videoId: video.videoId, duration: 20, kind: 'self' })
  await mockSearch(page, [], [video, { ...video, videoId: 'otheromv001' }])
  await boot(page)
  await page.getByRole('textbox', { name: 'Buscar en YouTube Music' }).fill('Horizonte')
  await page.getByRole('tab', { name: 'Vídeos', exact: true }).click()
  const cards = page.locator('.video-card')
  await expect(cards).toHaveCount(2)
  await expect.poll(() => hints).toEqual([null])
  await cards.last().evaluate(el => { el.focus(); el.blur() })
  await cards.first().focus()
  await expect.poll(() => hints).toEqual([null, video.videoId])
  expect(media).toHaveLength(0)
  await cards.first().click()
  await expect(page.locator('video.music-video')).toHaveClass(/is-ready/)
  expect(hints).toEqual([null, video.videoId])
})

test('never streams a clip under data saver', async ({ page, request }) => {
  await page.addInitScript(() => Object.defineProperty(navigator, 'connection', { value: { saveData: true } }))
  const hints: string[] = []
  page.on('request', request => { if (request.url().includes('/api/music/video/prepare')) hints.push(request.url()) })
  await installAudio(request, video.videoId)
  await installMatch(request, video.videoId, { videoId: video.videoId, duration: 20, kind: 'self' })
  await mockSearch(page, [], [video])
  await boot(page)
  await page.getByRole('textbox', { name: 'Buscar en YouTube Music' }).fill('Horizonte')
  await page.getByRole('tab', { name: 'Vídeos', exact: true }).click()
  await expect(page.locator('.video-card')).toBeDisabled()
  await expect(page.locator('video.music-video')).toHaveCount(0)
  expect(hints).toHaveLength(0)
})

test('opens search videos straight into the video player, with lyrics only as captions', async ({ page, request }, info) => {
  const first = { ...video, videoId: 'firstomv001', title: 'OMV primero', videoType: 'OMV' as const }
  const second: YouTubeVideo = { ...video, videoId: 'seconduc001', title: 'Otro video', videoType: 'UGC' }
  await installAudio(request, first.videoId)
  await installMatch(request, first.videoId, { videoId: first.videoId, duration: 20, kind: 'self' })
  await page.route('**/api/lyrics/resolve', route => route.fulfill({ json: {
    key: 'fixture', signature: { title: first.title, artists: first.artists, album: null, duration: 20 }, status: 'synced', source: 'lrclib',
    attribution: 'LRCLIB', sourceUrl: null, fetchedAt: Date.now(), expiresAt: Date.now() + 60_000, format: 4,
    plainText: 'Primera línea\nSegunda línea', lines: [{ time: 0, text: 'Primera línea' }, { time: 60, text: 'Segunda línea' }],
  } }))
  await mockSearch(page, [], [first, second])
  await boot(page)
  await page.getByRole('textbox', { name: 'Buscar en YouTube Music' }).fill('Horizonte')
  await page.getByRole('tab', { name: 'Vídeos', exact: true }).click()
  const cards = page.locator('.video-card')
  await expect(cards).toHaveCount(2)
  await expect(cards.first()).toHaveAccessibleName('Reproducir el v\u00eddeo OMV primero')
  if (info.project.name === 'chromium') await page.screenshot({ path: 'output/playwright/music-videos/search-videos-desktop.png', fullPage: true })
  if (info.project.name === 'mobile-webkit') await page.screenshot({ path: 'output/playwright/music-videos/search-videos-mobile.png', fullPage: true })
  await cards.first().click()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((el: HTMLAudioElement) => !el.paused && el.currentTime > 0.2)).toBe(true)
  const expanded = page.getByRole('dialog', { name: 'Reproductor ampliado' })
  await expect(expanded).toBeVisible()
  const stage = expanded.getByRole('region', { name: 'Reproductor de vídeo' })
  await expect(stage).toBeVisible()
  await expect(stage.getByRole('radio', { name: 'Vídeo', exact: true })).toHaveAttribute('aria-checked', 'true')
  await expect.poll(() => page.locator('video.music-video').evaluate((el: HTMLVideoElement) => el.readyState >= 2), { timeout: 15000 }).toBe(true)
  // No lyrics column in the video player: the synced lyrics are opt-in captions.
  await expect(expanded.getByRole('region', { name: 'Letras' })).toHaveCount(0)
  const captions = stage.getByRole('button', { name: 'Subtítulos', exact: true })
  await expect(captions).toHaveAttribute('aria-pressed', 'false')
  await expect(page.locator('.video-stage-caption')).toHaveCount(0)
  await captions.click()
  await expect(captions).toHaveAttribute('aria-pressed', 'true')
  await expect(page.locator('.video-stage-caption')).toHaveText('Primera línea')
  if (info.project.name === 'chromium') {
    await page.screenshot({ path: 'output/playwright/music-videos/video-stage-desktop.png' })
    // Leaving the pointer idle over the bottom controls (including hovering a button) still hides chrome and cursor.
    await captions.hover()
    await expect(stage).toHaveClass(/is-chrome-hidden/, { timeout: 8000 })
    await expect(captions).toHaveCSS('cursor', 'none')
    await page.mouse.move(720, 460)
    await expect(stage).not.toHaveClass(/is-chrome-hidden/)
  }
  if (info.project.name === 'mobile-webkit') {
    await page.screenshot({ path: 'output/playwright/music-videos/video-stage-mobile.png' })
    // Landscape on a touch screen: the controls float and hide; a tap on the clip brings them back, a second tap hides them.
    await page.setViewportSize({ width: 844, height: 390 })
    await expect(stage).not.toHaveClass(/is-portrait/)
    // The emulated click on «Subtítulos» left the mouse over the controls; move it off them.
    await page.mouse.move(420, 160)
    await expect(stage).toHaveClass(/is-chrome-hidden/, { timeout: 8000 })
    await page.screenshot({ path: 'output/playwright/music-videos/video-stage-mobile-landscape.png' })
    await page.locator('.video-stage-screen').tap({ position: { x: 420, y: 160 } })
    await expect(stage).not.toHaveClass(/is-chrome-hidden/)
    await page.locator('.video-stage-screen').tap({ position: { x: 420, y: 160 } })
    await expect(stage).toHaveClass(/is-chrome-hidden/)
    await page.locator('.video-stage-screen').tap({ position: { x: 420, y: 160 } })
    await expect(stage).not.toHaveClass(/is-chrome-hidden/)
    await page.setViewportSize({ width: 390, height: 664 })
  }
  await captions.click()
  await expect(page.locator('.video-stage-caption')).toHaveCount(0)
})

test('moves the playback mode radio group with arrow keys', async ({ page, request }) => {
  const item = song('keyvid00001')
  await installAudio(request, item.videoId)
  await installMatch(request, item.videoId, counterpart)
  await playSearchSong(page, item)
  await openExpanded(page)
  const group = page.getByRole('radiogroup', { name: 'Modo de reproducción' })
  await expect(group.getByRole('radio', { name: 'Canción' })).toHaveAttribute('aria-checked', 'true')
  await group.getByRole('radio', { name: 'Canción' }).focus()
  await page.keyboard.press('ArrowRight')
  await expect(group.getByRole('radio', { name: 'Vídeo' })).toHaveAttribute('aria-checked', 'true')
  await expect(group.getByRole('radio', { name: 'Vídeo' })).toBeFocused()
})

test('captures the mobile WebKit expanded player with a synthetic clip', async ({ page, request }, info) => {
  test.skip(info.project.name !== 'mobile-webkit', 'Mobile screenshot.')
  const item = song('mobvid00001')
  await installAudio(request, item.videoId)
  await installAudio(request, counterpart.videoId)
  await installMatch(request, item.videoId, counterpart)
  await mockSearch(page, [item])
  await boot(page)
  await page.getByRole('textbox', { name: 'Buscar en YouTube Music' }).fill('Horizonte')
  await page.getByRole('tab', { name: 'Canciones', exact: true }).click()
  await page.getByRole('button', { name: `Reproducir ${item.title}`, exact: true }).click()
  await expect(page.getByTestId('audio-engine')).toHaveJSProperty('paused', false)
  const resolution = page.waitForResponse(response => response.url().includes('/api/music/video/resolve') && response.request().method() === 'POST')
  await openExpanded(page)
  expect((await resolution).ok()).toBeTruthy()
  await expect(page.locator('.playback-mode')).toBeVisible()
  await page.screenshot({ path: 'output/playwright/music-videos/player-song-mobile.png' })
  await page.getByRole('radio', { name: 'Vídeo', exact: true }).click()
  const picture = page.locator('video.music-video')
  await expect(picture).toHaveAttribute('src', /\/video\?q=/)
  await expect.poll(() => picture.evaluate((el: HTMLVideoElement) => el.readyState >= 2), { timeout: 15000 }).toBe(true)
  await page.screenshot({ path: 'output/playwright/music-videos/player-video-mobile.png' })
})

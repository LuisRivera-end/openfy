import { test, expect, type APIRequestContext, type Page } from '@playwright/test'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve, sep } from 'node:path'
import { generateAudio } from '../helpers/audio'
import type { PlaybackEntry, YouTubeSong, YouTubeVideo } from '../../shared/types/music'
import { importButton, isPhone } from '../helpers/ui'

test.use({ serviceWorkers: 'block' })

let directory = ''
let audio = Buffer.alloc(0)

async function installAudio(request: APIRequestContext, videoId: string) {
  expect((await request.post(`/__test/youtube-audio?videoId=${videoId}&contentType=audio%2Fmpeg`, { data: audio })).ok()).toBeTruthy()
}

async function installMatch(request: APIRequestContext, songVideoId: string, result: unknown) {
  expect((await request.post('/__test/music-video', { data: { songVideoId, result } })).ok()).toBeTruthy()
}

async function seedQueue(page: Page, queue: PlaybackEntry[]) {
  await page.goto('/api/status')
  await page.evaluate(async entries => {
    const db = await new Promise<IDBDatabase>((resolve, reject) => {
      const req = indexedDB.open('openfy')
      req.onsuccess = () => resolve(req.result)
      req.onerror = () => reject(req.error)
    })
    const tx = db.transaction('snapshots', 'readwrite')
    tx.objectStore('snapshots').put({
      key: 'playback',
      value: {
        version: 3,
        queue: entries,
        originalOrder: entries.map(e => e.queueId),
        index: 0,
        position: 2,
        volume: 0.6,
        repeat: 'off',
        shuffle: false,
      },
    })
    await new Promise<void>((resolve, reject) => {
      tx.oncomplete = () => resolve()
      tx.onerror = () => reject(tx.error)
    })
    db.close()
  }, queue)
}

async function openExpanded(page: Page) {
  const open = page.getByRole('button', { name: 'Abrir reproductor ampliado', exact: true })
  await expect(open).toBeVisible()
  await open.click()
  const dialog = page.getByRole('dialog', { name: 'Reproductor ampliado' })
  await expect(dialog).toBeVisible()
  return dialog
}

test.beforeAll(async () => {
  directory = await mkdtemp(join(tmpdir(), 'openfy-bp-queue-'))
  const path = join(directory, 'fixture.mp3')
  generateAudio(path, { duration: 25, format: 'mp3', frequency: 330 })
  audio = await readFile(path)
})

test.afterAll(async () => {
  if (!directory) return
  expect(resolve(directory).startsWith(resolve(tmpdir()) + sep)).toBe(true)
  await rm(directory, { recursive: true, force: true })
})

test('opens song queue inside Big Picture via button, chevron and wheel without leaving Big Picture', async ({ page, request }, info) => {
  const songs: YouTubeSong[] = [
    { videoId: 'bpqsong0001', title: 'Tema Inicial', artists: ['Openfy'], album: 'Disco', artwork: null, duration: 25 },
    { videoId: 'bpqsong0002', title: 'Segunda Pista', artists: ['Openfy'], album: 'Disco', artwork: null, duration: 25 },
    { videoId: 'bpqsong0003', title: 'Tercera Pista', artists: ['Openfy'], album: 'Disco', artwork: null, duration: 25 },
  ]
  for (const s of songs) await installAudio(request, s.videoId)

  await page.goto('/')
  await expect(importButton(page)).toBeEnabled()
  await seedQueue(page, songs.map((song, i) => ({ source: 'youtube', queueId: `bpq-${i}`, song })))
  await page.goto('/')
  const dialog = await openExpanded(page)

  // 1. Existing queue button must keep Big Picture open and display the song list inside the drawer.
  await dialog.getByRole('button', { name: 'Abrir cola desde reproductor ampliado', exact: true }).click()
  await expect(dialog).toBeVisible()
  const drawer = dialog.getByRole('dialog', { name: 'Cola de reproducción' })
  await expect(drawer).toBeVisible()
  await expect(drawer.locator('.queue-sheet-body')).toBeVisible()
  await expect(drawer.getByText('2 canciones pendientes')).toBeVisible()
  if (isPhone(info)) {
    await expect(drawer.locator('.bp-queue-handle-pill')).toBeVisible()
    await expect(drawer.locator('.bp-queue-chevron')).toHaveCount(0)
    await page.waitForTimeout(380)
    await page.screenshot({ path: 'output/playwright/big-picture-queue/song-queue-open-mobile.png' })
  } else {
    await expect(drawer.locator('.bp-queue-chevron')).toBeVisible()
    await expect(drawer.locator('.bp-queue-handle-pill')).toHaveCount(0)
  }

  // Escape closes the queue drawer first without closing Big Picture.
  await page.keyboard.press('Escape')
  await expect(drawer).toBeHidden()
  await expect(dialog).toBeVisible()

  // 2. Centered chevron ^ opens the drawer and v closes it.
  await dialog.getByRole('button', { name: 'Mostrar siguientes canciones', exact: true }).click()
  await expect(drawer).toBeVisible()
  await drawer.getByRole('button', { name: 'Ocultar siguientes canciones', exact: true }).click()
  await expect(drawer).toBeHidden()
  await expect(dialog).toBeVisible()

  // 3. Desktop wheel transitions closed -> peek -> open -> closed; mobile uses touch swipe-up/down.
  if (!isPhone(info)) {
    const stage = dialog.locator('.picture-stage')
    const box = (await stage.boundingBox())!
    await page.mouse.move(box.x + box.width * 0.25, box.y + box.height * 0.45)
    await page.mouse.wheel(0, 120)
    await expect(dialog.locator('.bp-queue-layer')).toHaveClass(/is-peek/)
    await expect(dialog).toBeVisible()

    // Wait past wheel cooldown and scroll again to expand fully.
    await page.waitForTimeout(430)
    await page.mouse.wheel(0, 120)
    await expect(dialog.locator('.bp-queue-layer')).toHaveClass(/is-open/)

    // Clicking a song jumps to it and closes the drawer while staying in Big Picture.
    await drawer.getByRole('button', { name: 'Escuchar Segunda Pista', exact: true }).click()
    await expect(drawer).toBeHidden()
    await expect(dialog).toBeVisible()
    await expect(dialog.getByRole('heading', { name: 'Segunda Pista' })).toBeVisible()
  } else {
    // Touch swipe-up opens the drawer; swipe-down on handle closes it.
    const stage = dialog.locator('.picture-stage')
    const box = (await stage.boundingBox())!
    const cx = box.x + box.width / 2
    await stage.dispatchEvent('pointerdown', { pointerType: 'touch', pointerId: 11, isPrimary: true, clientX: cx, clientY: box.y + box.height * 0.72 })
    await stage.dispatchEvent('pointermove', { pointerType: 'touch', pointerId: 11, isPrimary: true, clientX: cx, clientY: box.y + box.height * 0.42 })
    await stage.dispatchEvent('pointerup', { pointerType: 'touch', pointerId: 11, isPrimary: true, clientX: cx, clientY: box.y + box.height * 0.42 })
    await expect(dialog.locator('.bp-queue-layer')).toHaveClass(/is-open/)
    await expect(drawer).toBeVisible()

    const handle = drawer.locator('.bp-queue-handle-bar')
    const hbox = (await handle.boundingBox())!
    await handle.dispatchEvent('pointerdown', { pointerType: 'touch', pointerId: 12, isPrimary: true, clientX: hbox.x + hbox.width / 2, clientY: hbox.y + 10 })
    await handle.dispatchEvent('pointermove', { pointerType: 'touch', pointerId: 12, isPrimary: true, clientX: hbox.x + hbox.width / 2, clientY: hbox.y + 140 })
    await handle.dispatchEvent('pointerup', { pointerType: 'touch', pointerId: 12, isPrimary: true, clientX: hbox.x + hbox.width / 2, clientY: hbox.y + 140 })
    await expect(drawer).toBeHidden()
    await expect(dialog).toBeVisible()
  }
})

test('shows 16:9 video cards and audio-only fallback inside Video Big Picture queue drawer', async ({ page, request }, info) => {
  const thumb1 = 'https://i.ytimg.com/vi/vidq0000001/hqdefault.jpg'
  const thumb2 = 'https://i.ytimg.com/vi/vidq0000002/hqdefault.jpg'
  const first: YouTubeVideo = {
    videoId: 'vidq0000001',
    title: 'Clip Actual',
    artists: ['Openfy'],
    album: null,
    artwork: thumb1,
    duration: 25,
    videoType: 'OMV',
    views: '1 M vistas',
  }
  const second: YouTubeVideo = {
    videoId: 'vidq0000002',
    title: 'Siguiente Clip 16:9',
    artists: ['Openfy'],
    album: null,
    artwork: thumb2,
    duration: 25,
    videoType: 'OMV',
    views: '500 k vistas',
  }
  const audioOnly: YouTubeSong = {
    videoId: 'audq0000003',
    title: 'Canción Solo Audio',
    artists: ['Artista Acústico'],
    album: 'Sesión',
    artwork: null,
    duration: 25,
    videoType: 'ATV',
  }

  for (const id of [first.videoId, second.videoId, audioOnly.videoId]) await installAudio(request, id)
  await installMatch(request, first.videoId, { videoId: first.videoId, duration: 25, kind: 'self' })
  await installMatch(request, second.videoId, { videoId: second.videoId, duration: 25, kind: 'self' })
  await installMatch(request, audioOnly.videoId, { videoId: null, duration: null, kind: null })

  // Stub external ytimg requests with a tiny valid 1x1 PNG so 16:9 thumbnails load reliably offline.
  const png1x1 = Buffer.from(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7+8y0AAAAASUVORK5CYII=',
    'base64',
  )
  await page.route('https://i.ytimg.com/**', route => route.fulfill({ contentType: 'image/png', body: png1x1 }))

  await page.route('**/api/music/search?*', route => {
    const type = new URL(route.request().url()).searchParams.get('type')
    return route.fulfill({
      json: type === 'video' ? { videos: [first, second], nextCursor: null } : { songs: [], nextCursor: null },
    })
  })

  await page.goto('/search')
  await expect(importButton(page)).toBeEnabled()
  await page.getByRole('textbox', { name: 'Buscar en YouTube Music' }).fill('Clip')
  await page.getByRole('tab', { name: 'Vídeos', exact: true }).click()
  await page.locator('.video-card').first().click()

  const dialog = page.getByRole('dialog', { name: 'Reproductor ampliado' })
  const stage = dialog.getByRole('region', { name: 'Reproductor de vídeo' })
  await expect(stage).toBeVisible()

  // Open queue directly via the Video stage queue button — must NOT exit Video Big Picture!
  await stage.getByRole('button', { name: 'Abrir cola desde reproductor ampliado', exact: true }).click()
  await expect(dialog).toBeVisible()
  await expect(stage).toBeVisible()

  const drawer = dialog.getByRole('dialog', { name: 'Cola de reproducción' })
  await expect(drawer).toBeVisible()
  await expect(drawer.locator('.video-queue-grid')).toBeVisible()
  const videoCard = drawer.locator('.video-queue-card').first()
  await expect(videoCard).toHaveAttribute('data-card-kind', 'video')
  await expect(videoCard).toContainText('Siguiente Clip 16:9')

  // Verify 16:9 aspect ratio on the card frame.
  const frameBox = (await videoCard.locator('.video-queue-frame').boundingBox())!
  expect(frameBox.width / frameBox.height).toBeGreaterThan(1.6)
  expect(frameBox.width / frameBox.height).toBeLessThan(1.9)

  // Now test mixed queue with an audio-only track by seeding a mixed queue and switching to Video mode.
  await drawer.getByRole('button', { name: 'Ocultar siguientes canciones', exact: true }).click()
  await expect(drawer).toBeHidden()
  await seedQueue(page, [
    { source: 'youtube', queueId: 'mix-0', song: first },
    { source: 'youtube', queueId: 'mix-1', song: second },
    { source: 'youtube', queueId: 'mix-2', song: audioOnly },
  ])
  await page.goto('/')
  const dialog2 = await openExpanded(page)
  await dialog2.getByRole('radio', { name: 'Vídeo', exact: true }).click()
  const stage2 = dialog2.getByRole('region', { name: 'Reproductor de vídeo' })
  await expect(stage2).toBeVisible()

  // Open with centered ^ chevron on the video bar.
  await stage2.getByRole('button', { name: 'Mostrar siguientes canciones', exact: true }).click()
  const drawer2 = dialog2.getByRole('dialog', { name: 'Cola de reproducción' })
  await expect(drawer2).toBeVisible()

  const cards = drawer2.locator('.video-queue-card')
  await expect(cards).toHaveCount(2)
  await expect(cards.nth(0)).toHaveAttribute('data-card-kind', 'video')
  await expect(cards.nth(1)).toHaveAttribute('data-card-kind', 'audio')
  await expect(cards.nth(1)).toContainText('Solo audio')
  await expect(cards.nth(1)).toContainText('Canción Solo Audio')

  if (info.project.name === 'chromium') {
    await page.screenshot({ path: 'output/playwright/big-picture-queue/video-queue-open-desktop.png' })
  }

  // Clicking the second video jumps to it and closes the drawer while keeping Video Big Picture open.
  await cards.nth(0).locator('.video-queue-trigger').click()
  await expect(drawer2).toBeHidden()
  await expect(dialog2).toBeVisible()
  await expect(stage2).toBeVisible()
  await expect(stage2.getByRole('heading', { name: 'Siguiente Clip 16:9' })).toBeVisible()
})

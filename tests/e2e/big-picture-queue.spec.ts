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

test('scrolls continuously 1:1 in Video Mode to reveal 16:9 video cards and audio-only fallback', async ({ page, request }, info) => {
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
  // Video Mode uses native continuous vertical scroll instead of Song Mode's slide-up drawer.
  await expect(dialog.locator('.bp-queue-layer')).toHaveCount(0)

  const scroller = stage.locator('.video-stage-scroller')
  const below = stage.getByRole('region', { name: 'Cola de reproducción' })
  await expect.poll(() => scroller.evaluate(el => el.scrollTop)).toBe(0)

  // 1. Clicking the queue button scrolls down smoothly to reveal the 16:9 queue without leaving Video Mode.
  await stage.getByRole('button', { name: 'Abrir cola desde reproductor ampliado', exact: true }).click()
  await expect(dialog).toBeVisible()
  await expect(stage).toBeVisible()
  await expect(stage).toHaveClass(/is-queue-revealed/)
  await expect.poll(() => scroller.evaluate(el => el.scrollTop)).toBeGreaterThan(0)
  await expect(below.locator('.video-queue-grid')).toBeVisible()

  const videoCard = below.locator('.video-queue-card').first()
  await expect(videoCard).toHaveAttribute('data-card-kind', 'video')
  await expect(videoCard).toContainText('Siguiente Clip 16:9')

  // Verify 16:9 aspect ratio on the card frame.
  const frameBox = (await videoCard.locator('.video-queue-frame').boundingBox())!
  expect(frameBox.width / frameBox.height).toBeGreaterThan(1.6)
  expect(frameBox.width / frameBox.height).toBeLessThan(1.9)

  // 2. Pressing Escape while scrolled down scrolls back to top without closing Big Picture.
  await page.keyboard.press('Escape')
  await expect.poll(() => scroller.evaluate(el => el.scrollTop)).toBe(0)
  await expect(stage).not.toHaveClass(/is-queue-revealed/)
  await expect(dialog).toBeVisible()

  // 3. Intermediate 1:1 scroll position stays where the user scrolled (no forced snap or drawer).
  const intermediateTarget = await scroller.evaluate(el => {
    const target = Math.min(Math.round(el.clientHeight * 0.25), el.scrollHeight - el.clientHeight)
    el.scrollTop = target
    return target
  })
  expect(intermediateTarget).toBeGreaterThan(24)
  await expect(stage).toHaveClass(/is-queue-revealed/)
  await page.waitForTimeout(180)
  const settledOffset = await scroller.evaluate(el => el.scrollTop)
  expect(Math.abs(settledOffset - intermediateTarget)).toBeLessThanOrEqual(2)

  // 4. Test mixed queue with an audio-only track by seeding a mixed queue and switching to Video mode.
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
  const scroller2 = stage2.locator('.video-stage-scroller')
  const below2 = stage2.getByRole('region', { name: 'Cola de reproducción' })

  // Click centered ^ chevron on the video bar to scroll down to the below-the-fold queue.
  await stage2.getByRole('button', { name: 'Mostrar siguientes canciones', exact: true }).click()
  await expect(stage2).toHaveClass(/is-queue-revealed/)
  await expect.poll(() => scroller2.evaluate(el => el.scrollTop)).toBeGreaterThan(0)

  const cards = below2.locator('.video-queue-card')
  await expect(cards).toHaveCount(2)
  await expect(cards.nth(0)).toHaveAttribute('data-card-kind', 'video')
  await expect(cards.nth(1)).toHaveAttribute('data-card-kind', 'audio')
  await expect(cards.nth(1)).toContainText('Solo audio')
  await expect(cards.nth(1)).toContainText('Canción Solo Audio')

  if (info.project.name === 'chromium') {
    await page.screenshot({ path: 'output/playwright/big-picture-queue/video-queue-open-desktop.png' })
  }

  // Clicking the second video jumps to it and scrolls cleanly back to top while keeping Video Mode open.
  await cards.nth(0).locator('.video-queue-trigger').click()
  await expect.poll(() => scroller2.evaluate(el => el.scrollTop)).toBe(0)
  await expect(stage2).not.toHaveClass(/is-queue-revealed/)
  await expect(dialog2).toBeVisible()
  await expect(stage2).toBeVisible()
  await expect(stage2.getByRole('heading', { name: 'Siguiente Clip 16:9' })).toBeVisible()
})

test('renders unresolved ATV queue cards as pending without the audio-only badge until resolution finishes', async ({ page, request }) => {
  const thumb1 = 'https://i.ytimg.com/vi/vidp0000001/hqdefault.jpg'
  const thumb2 = 'https://i.ytimg.com/vi/vidp0000002/hqdefault.jpg'
  const current: YouTubeVideo = {
    videoId: 'vidp0000001',
    title: 'Clip Activo',
    artists: ['Openfy'],
    album: null,
    artwork: thumb1,
    duration: 25,
    videoType: 'OMV',
    views: '1 M vistas',
  }
  const nextVideo: YouTubeVideo = {
    videoId: 'vidp0000002',
    title: 'Segundo Clip',
    artists: ['Openfy'],
    album: null,
    artwork: thumb2,
    duration: 25,
    videoType: 'OMV',
    views: '500 k vistas',
  }
  const pendingSong: YouTubeSong = {
    videoId: 'pndq0000003',
    title: 'Pista Pendiente',
    artists: ['Artista Pendiente'],
    album: 'Disco',
    artwork: null,
    duration: 25,
    videoType: 'ATV',
  }

  for (const id of [current.videoId, nextVideo.videoId, pendingSong.videoId]) await installAudio(request, id)
  await installMatch(request, current.videoId, { videoId: current.videoId, duration: 25, kind: 'self' })
  await installMatch(request, nextVideo.videoId, { videoId: nextVideo.videoId, duration: 25, kind: 'self' })
  await installMatch(request, pendingSong.videoId, { videoId: null, duration: null, kind: null })

  const png1x1 = Buffer.from(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7+8y0AAAAASUVORK5CYII=',
    'base64',
  )
  await page.route('https://i.ytimg.com/**', route => route.fulfill({ contentType: 'image/png', body: png1x1 }))

  // Hold the resolution request for pendingSong (index 2, resolved lazily by BigPictureVideoQueue)
  // so we can observe the pending card state before it settles.
  let requested = false
  let releasePendingResolve: (() => void) | undefined
  const pendingGate = new Promise<void>(done => { releasePendingResolve = done })
  await page.route('**/api/music/video/resolve', async route => {
    const body = route.request().postDataJSON() as { song?: { videoId?: string } } | null
    if (body?.song?.videoId === pendingSong.videoId) {
      requested = true
      await pendingGate
      await route.fulfill({ json: { videoId: null, duration: null, kind: null } })
      return
    }
    await route.continue()
  })

  try {
    await page.goto('/')
    await expect(importButton(page)).toBeEnabled()
    await seedQueue(page, [
      { source: 'youtube', queueId: 'pnd-0', song: current },
      { source: 'youtube', queueId: 'pnd-1', song: nextVideo },
      { source: 'youtube', queueId: 'pnd-2', song: pendingSong },
    ])
    await page.goto('/')
    const dialog = await openExpanded(page)
    await dialog.getByRole('radio', { name: 'Vídeo', exact: true }).click()
    const stage = dialog.getByRole('region', { name: 'Reproductor de vídeo' })
    await expect(stage).toBeVisible()

    await stage.getByRole('button', { name: 'Mostrar siguientes canciones', exact: true }).click()
    await expect(stage).toHaveClass(/is-queue-revealed/)

    const below = stage.getByRole('region', { name: 'Cola de reproducción' })
    const card = below.locator('.video-queue-card').nth(1)
    await expect.poll(() => requested).toBe(true)

    // While resolution is in flight, the card stays pending without the «Solo audio» badge.
    await expect(card).toHaveAttribute('data-card-kind', 'pending')
    await expect(card.locator('.video-queue-badge')).toHaveCount(0)
    await expect(card).not.toContainText('Solo audio')

    // Once resolution returns null, the card settles to audio-only with the badge.
    releasePendingResolve?.()
    await expect(card).toHaveAttribute('data-card-kind', 'audio')
    await expect(card.locator('.video-queue-badge')).toHaveCount(1)
    await expect(card).toContainText('Solo audio')
  } finally {
    releasePendingResolve?.()
  }
})

test('keeps turned-stage video queue cards layered and stable at the scroll margin', async ({ page, request }, info) => {
  test.skip(!isPhone(info), 'Installed phone PWA turned stage')
  await page.addInitScript(() => {
    const match = window.matchMedia.bind(window)
    window.matchMedia = query => {
      const result = match(query)
      if (query === '(display-mode: standalone)') Object.defineProperty(result, 'matches', { value: true })
      return result
    }
    Object.defineProperty(document, 'fullscreenEnabled', { value: false, configurable: true })
    if (screen.orientation) Object.defineProperty(screen.orientation, 'lock', {
      value: () => Promise.reject(new DOMException('Locked')),
    })
  })

  const png1x1 = Buffer.from(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7+8y0AAAAASUVORK5CYII=',
    'base64',
  )
  await page.route('https://i.ytimg.com/**', route => route.fulfill({ contentType: 'image/png', body: png1x1 }))
  await page.route('**/api/artwork/remote*', route => route.fulfill({ contentType: 'image/png', body: png1x1 }))

  const songs: YouTubeSong[] = [
    { videoId: 'turn0000000', title: 'Clip Actual', artists: ['Openfy'], album: null, artwork: 'https://i.ytimg.com/vi/turn0000000/hqdefault.jpg', duration: 60, videoType: 'OMV' },
    { videoId: 'turn0000001', title: 'Audio Uno', artists: ['Artista'], album: 'Disco', artwork: 'https://lh3.googleusercontent.com/turn-cover-1=w512-h512', duration: 95, videoType: 'ATV' },
    { videoId: 'turn0000002', title: 'Audio Dos', artists: ['Artista'], album: 'Disco', artwork: 'https://lh3.googleusercontent.com/turn-cover-2=w512-h512', duration: 149, videoType: 'ATV' },
    { videoId: 'turn0000003', title: 'Video Tres', artists: ['Openfy'], album: null, artwork: 'https://i.ytimg.com/vi/turn0000003/hqdefault.jpg', duration: 180, videoType: 'OMV' },
    { videoId: 'turn0000004', title: 'Audio Cuatro', artists: ['Artista'], album: 'Disco', artwork: 'https://lh3.googleusercontent.com/turn-cover-4=w512-h512', duration: 226, videoType: 'ATV' },
    { videoId: 'turn0000005', title: 'Audio Cinco', artists: ['Artista'], album: 'Disco', artwork: 'https://lh3.googleusercontent.com/turn-cover-5=w512-h512', duration: 145, videoType: 'ATV' },
  ]
  for (const s of songs) await installAudio(request, s.videoId)
  await installMatch(request, songs[0]!.videoId, { videoId: songs[0]!.videoId, duration: 60, kind: 'self' })
  await installMatch(request, songs[3]!.videoId, { videoId: songs[3]!.videoId, duration: 180, kind: 'self' })
  for (const idx of [1, 2, 4, 5]) {
    await installMatch(request, songs[idx]!.videoId, { videoId: null, duration: null, kind: null })
  }

  let releaseSecondAudio: (() => void) | undefined
  const secondGate = new Promise<void>(done => { releaseSecondAudio = done })
  const resolveCounts = new Map<string, number>()
  await page.route('**/api/music/video/resolve', async route => {
    const body = route.request().postDataJSON() as { song?: { videoId?: string } } | null
    const id = body?.song?.videoId || ''
    resolveCounts.set(id, (resolveCounts.get(id) ?? 0) + 1)
    if (id === songs[2]!.videoId) await secondGate
    await route.continue()
  })

  try {
    await page.goto('/')
    await expect(importButton(page)).toBeEnabled()
    await seedQueue(page, songs.map((song, i) => ({ source: 'youtube', queueId: `turn-${i}`, song })))
    await page.goto('/')

    const dialog = await openExpanded(page)
    await dialog.getByRole('button', { name: 'Abrir Big Picture' }).tap()
    await expect(dialog).toHaveClass(/picture-turned/)
    await dialog.getByRole('radio', { name: 'Vídeo', exact: true }).tap()
    const stage = dialog.getByRole('region', { name: 'Reproductor de vídeo' })
    await expect(stage).toBeVisible()

    const scroller = stage.locator('.video-stage-scroller')
    const below = stage.getByRole('region', { name: 'Cola de reproducción' })
    await scroller.evaluate(el => { el.scrollTop = el.clientHeight })
    await expect(stage).toHaveClass(/is-queue-revealed/)

    const firstCard = below.locator('.video-queue-card').nth(0)
    const secondCard = below.locator('.video-queue-card').nth(1)
    await expect(firstCard).toHaveAttribute('data-card-kind', 'audio')
    await expect(secondCard).toHaveAttribute('data-card-kind', 'pending')

    // Measure card frame box while pending, then resolve to audio and confirm frame size is invariant.
    const boxBefore = (await secondCard.locator('.video-queue-frame').boundingBox())!
    releaseSecondAudio?.()
    await expect(secondCard).toHaveAttribute('data-card-kind', 'audio')
    const boxAfter = (await secondCard.locator('.video-queue-frame').boundingBox())!
    expect(Math.abs(boxAfter.width - boxBefore.width)).toBeLessThanOrEqual(1)
    expect(Math.abs(boxAfter.height - boxBefore.height)).toBeLessThanOrEqual(1)

    // Verify explicit stacking isolation and layer order so the blurred backdrop cannot occlude cover or badge.
    const layers = await firstCard.evaluate(card => {
      const frame = card.querySelector<HTMLElement>('.video-queue-frame')!
      const backdrop = card.querySelector<HTMLElement>('.video-queue-backdrop')!
      const cover = card.querySelector<HTMLElement>('.video-queue-audio-cover')!
      const badge = card.querySelector<HTMLElement>('.video-queue-badge')!
      return {
        frameIsolation: getComputedStyle(frame).isolation,
        backdropZ: getComputedStyle(backdrop).zIndex,
        coverPosition: getComputedStyle(cover).position,
        coverZ: getComputedStyle(cover).zIndex,
        badgeZ: getComputedStyle(badge).zIndex,
      }
    })
    expect(layers).toEqual({
      frameIsolation: 'isolate',
      backdropZ: '0',
      coverPosition: 'absolute',
      coverZ: '2',
      badgeZ: '3',
    })

    // Observe card kind and img src attributes over 2 s at the settled scroll position: zero flicker/mutations.
    const snapshotBefore = await below.locator('.video-queue-card').evaluateAll(els =>
      els.map(el => ({
        id: (el as HTMLElement).dataset.queueId,
        kind: (el as HTMLElement).dataset.cardKind,
        srcs: Array.from(el.querySelectorAll('img')).map(img => img.getAttribute('src')),
      })),
    )

    await page.evaluate(() => {
      const grid = document.querySelector('.video-queue-grid')!
      const tracked: Array<{ attr: string | null; target: string }> = []
      ;(window as unknown as Record<string, unknown>).__queueMutations = tracked
      const mo = new MutationObserver(list => {
        for (const m of list) {
          if (m.attributeName === 'data-card-kind' || m.attributeName === 'src') {
            tracked.push({ attr: m.attributeName, target: (m.target as HTMLElement).className })
          }
        }
      })
      mo.observe(grid, { attributes: true, subtree: true, attributeFilter: ['data-card-kind', 'src'] })
    })

    await page.waitForTimeout(2000)

    const mutations = await page.evaluate(() => (window as unknown as Record<string, unknown>).__queueMutations as unknown[])
    const snapshotAfter = await below.locator('.video-queue-card').evaluateAll(els =>
      els.map(el => ({
        id: (el as HTMLElement).dataset.queueId,
        kind: (el as HTMLElement).dataset.cardKind,
        srcs: Array.from(el.querySelectorAll('img')).map(img => img.getAttribute('src')),
      })),
    )

    expect(mutations).toEqual([])
    expect(snapshotAfter).toEqual(snapshotBefore)
    for (const count of resolveCounts.values()) expect(count).toBeLessThanOrEqual(1)
  } finally {
    releaseSecondAudio?.()
  }
})

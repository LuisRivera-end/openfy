import { test, expect, type Page } from '@playwright/test'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve, sep } from 'node:path'
import sharp from 'sharp'
import { generateAudio } from '../helpers/audio'
import { importButton, isPhone } from '../helpers/ui'
import type { Library, Track } from '../../shared/types/music'
import type { LyricsResult } from '../../shared/types/lyrics'

// «Escenas» Big Picture: kinetic word stack over a generative scene (docs/superpowers/specs/2026-11-27-big-picture-escenas-design.md).
let directory: string, tracks: Track[]
test.beforeAll(async ({ request }) => {
  directory = await mkdtemp(join(tmpdir(), 'openfy-big-picture-scenes-'))
  tracks = []
  for (const [i, name] of ['Escenas primera', 'Escenas siguiente'].entries()) {
    const artwork = join(directory, `cover-${i}.jpg`)
    await sharp({ create: { width: 600, height: 600, channels: 3, background: i ? '#944e69' : '#3b7481' } }).jpeg().toFile(artwork)
    const filename = `${name}.m4a`, path = join(directory, filename)
    // One line per second ("Verso N", with semantic icon words on lines 12-13): sections change every 8 lines (BIG_PICTURE_SCENES.sectionLines).
    const lyrics = Array.from({ length: 30 }, (_, line) => {
      if (line === 12) return '[00:12.00]missing my stars and corazón'
      if (line === 13) return '[00:13.00]my fuego fuego'
      return `[00:${String(line).padStart(2, '0')}.00]Verso ${line + 1}`
    }).join('\n')
    generateAudio(path, { duration: 30, format: 'aac', artwork, frequency: 320 + i * 80, lyrics })
    const response = await request.post(`/api/imports?filename=${encodeURIComponent(filename)}`, { data: await readFile(path), headers: { 'Content-Type': 'application/octet-stream' } })
    expect(response.status()).toBe(202)
    await expect.poll(async () => ((await (await request.get('/api/library')).json()) as Library).tracks.some(t => t.title === name)).toBe(true)
    tracks.push(((await (await request.get('/api/library')).json()) as Library).tracks.find(t => t.title === name)!)
  }
})
test.afterAll(async () => {
  expect(resolve(directory).startsWith(resolve(tmpdir()) + sep)).toBe(true)
  await rm(directory, { recursive: true, force: true })
})

async function open(page: Page, style: 'classic' | 'scenes' | null) {
  if (style) await page.addInitScript(value => localStorage.setItem('openfy-big-picture-style', value), style)
  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  await page.evaluate(async tracks => {
    const db = await new Promise<IDBDatabase>((resolve, reject) => {
      const request = indexedDB.open('openfy'); request.onsuccess = () => resolve(request.result); request.onerror = () => reject(request.error)
    })
    const queue = tracks.map((track, i) => ({ source: 'local', trackId: track.id, queueId: `scenes-${i}` }))
    const tx = db.transaction('snapshots', 'readwrite')
    tx.objectStore('snapshots').put({ key: 'playback', value: { version: 3, queue, originalOrder: queue.map(e => e.queueId), index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false } })
    await new Promise<void>((resolve, reject) => { tx.oncomplete = () => resolve(); tx.onerror = () => reject(tx.error) }); db.close()
  }, tracks)
  await page.reload()
  await page.getByRole('button', { name: 'Abrir reproductor ampliado', exact: true }).click()
  return page.getByRole('dialog', { name: 'Reproductor ampliado' })
}

async function lyricsAs(page: Page, status: LyricsResult['status']) {
  await page.route('**/api/lyrics/resolve', async route => {
    const response = await route.fetch(), json = await response.json() as LyricsResult
    return route.fulfill({ response, json: status === 'synced' ? json : { ...json, status, lines: [], plainText: status === 'plain' ? json.plainText || 'Verso sin tiempos' : '' } })
  })
}

// The dock goes compact (and the seek bar inert) after 4 s of inactivity; real movement brings it back.
let pointer = 0
async function wake(page: Page) {
  pointer = (pointer + 1) % 2
  await page.mouse.move(200 + pointer * 40, 200)
  await expect(page.getByRole('dialog', { name: 'Reproductor ampliado' })).toHaveAttribute('data-controls', 'full')
}
async function seek(page: Page, seconds: number) {
  await wake(page)
  await page.getByRole('slider', { name: 'Posición en reproductor ampliado' }).fill(String(seconds))
}

/** Installed iPhone PWA (display-mode standalone, no fullscreen, orientation lock refused), as in big-picture.spec.ts. */
async function installPhonePwa(page: Page) {
  await page.addInitScript(() => {
    const match = window.matchMedia.bind(window)
    window.matchMedia = query => {
      const result = match(query)
      if (query === '(display-mode: standalone)') Object.defineProperty(result, 'matches', { value: true })
      return result
    }
    Object.defineProperty(document, 'fullscreenEnabled', { value: false, configurable: true })
    if (screen.orientation) Object.defineProperty(screen.orientation, 'lock', { value: () => Promise.reject(new DOMException('Locked')) })
  })
}

test.describe('Big Picture «Escenas» in the installed phone PWA', () => {
  test.use({ serviceWorkers: 'block' })
  test.beforeEach(({}, info) => { test.skip(!isPhone(info), 'Installed phone PWA') })

  for (const turned of [false, true]) {
    test(`sings the stack inside the stage ${turned ? 'turned in portrait' : 'in landscape'}`, async ({ page }) => {
      await installPhonePwa(page)
      const dialog = await open(page, 'scenes')
      if (turned) {
        await dialog.getByRole('button', { name: 'Abrir Big Picture' }).tap()
        await expect(dialog).toHaveClass(/picture-turned/)
      } else {
        await page.setViewportSize({ width: 844, height: 390 })
        await expect(dialog).toHaveClass(/mobile-picture/)
      }
      await expect(dialog.locator('.scenes')).toBeVisible()
      await expect(dialog.locator('.immersive-content')).toHaveClass(/is-scenes-lyrics/)
      const current = dialog.locator('.scenes-word.is-current')
      await expect(current).toHaveAttribute('data-line', '0')
      await expect(current).toContainText('Verso')
      const viewport = page.viewportSize()!, box = (await current.boundingBox())!
      expect(box.x).toBeGreaterThanOrEqual(0); expect(box.y).toBeGreaterThanOrEqual(0)
      expect(box.x + box.width).toBeLessThanOrEqual(viewport.width + .5); expect(box.y + box.height).toBeLessThanOrEqual(viewport.height + .5)
      // The stage's short side is the viewport height in landscape and its width when turned (the stage rotates 90°).
      const stageShort = Math.min(viewport.width, viewport.height), wordShort = turned ? box.width : box.height
      expect(wordShort / stageShort).toBeGreaterThan(.15)
      await expect(dialog.getByRole('button', { name: 'Cambiar estilo de Big Picture' })).toHaveAttribute('aria-pressed', 'true')
      await page.screenshot({ path: `output/big-picture-scenes/web-phone-${turned ? 'turned' : 'landscape'}.png` })
    })
  }
})

test.describe('Big Picture «Escenas»', () => {
  test.use({ serviceWorkers: 'block', viewport: { width: 1538, height: 750 } })
  test.beforeEach(({}, info) => { test.skip(isPhone(info), 'Desktop Big Picture only') })

  test('persists the style chosen in settings', async ({ page }) => {
    await page.goto('/settings/playback')
    const group = page.getByRole('radiogroup', { name: 'Estilo de Big Picture' })
    await expect(group.locator('[data-value="classic"]')).toHaveAttribute('aria-checked', 'true')
    await group.locator('[data-value="scenes"]').click()
    await page.reload()
    await expect(page.getByRole('radiogroup', { name: 'Estilo de Big Picture' }).locator('[data-value="scenes"]')).toHaveAttribute('aria-checked', 'true')
    expect(await page.evaluate(() => localStorage.getItem('openfy-big-picture-style'))).toBe('scenes')
  })

  test('keeps the classic layout by default and for unknown stored values', async ({ page }) => {
    await page.addInitScript(() => localStorage.setItem('openfy-big-picture-style', 'karaoke'))
    const dialog = await open(page, null)
    await expect(dialog).toHaveClass(/big-picture/)
    await expect(dialog.locator('.scenes')).toHaveCount(0)
    await expect(dialog.getByRole('region', { name: 'Letras' })).toBeVisible()
    await expect(dialog.getByRole('button', { name: 'Cambiar estilo de Big Picture' })).toHaveAttribute('aria-pressed', 'false')
  })

  test('sings interpolated words over the scene and changes scene per section', async ({ page }) => {
    const dialog = await open(page, 'scenes')
    const scenes = dialog.locator('.scenes')
    await expect(scenes).toBeVisible()
    await expect(dialog.locator('.immersive-content')).toHaveClass(/is-scenes-lyrics/)
    await expect(dialog.locator('.immersive-artwork')).toBeHidden()
    await expect(dialog.getByRole('region', { name: 'Letras' })).toHaveCount(0)
    // The song stays as a compact line with its favourite over the dock (Puerta 2), clear of the stack.
    await expect(dialog.locator('.immersive-info h1')).toHaveText(tracks[0]!.title)
    await expect(dialog.getByRole('button', { name: 'Añadir a favoritas' }).or(dialog.getByRole('button', { name: 'Quitar de favoritas' }))).toBeVisible()
    // Measured with the full dock (idle lowers the stack's limit, so a slow run that went idle measured another state),
    // against the words actually drawn rather than the stack's container box.
    await wake(page)
    await seek(page, 10.05)
    await expect(dialog.locator('.scenes-word.is-current')).toHaveAttribute('data-line', '10')
    const line = (await dialog.locator('.immersive-info-slot').boundingBox())!
    const wordsBottom = Math.max(...(await dialog.locator('.scenes-word').evaluateAll(words =>
      words.map(word => word.getBoundingClientRect().bottom))))
    expect(line.y).toBeGreaterThanOrEqual(wordsBottom - 1)
    // The dock stays.
    await wake(page)
    await expect(dialog.getByRole('slider', { name: 'Posición en reproductor ampliado' })).toBeVisible()

    // "Verso 11" starts at 10 s; its words are interpolated ("Verso" then "11").
    await seek(page, 10.05)
    const current = dialog.locator('.scenes-word.is-current')
    await expect(current).toHaveAttribute('data-line', '10')
    await expect(current).toHaveAttribute('data-word', '0')
    await expect(current).toContainText('Verso')
    await expect(dialog.locator('.scenes-word.is-next')).toContainText('11')
    await expect(dialog.locator('.scenes-word.is-prev')).toContainText('10')
    await expect(dialog.locator('.scenes .sr-only')).toHaveText('Verso 11')

    await seek(page, 2.5)
    await expect(scenes).toHaveAttribute('data-section', '0')
    const first = await scenes.getAttribute('data-scene')
    await seek(page, 9.5)
    await expect(scenes).toHaveAttribute('data-section', '1')
    expect(await scenes.getAttribute('data-scene')).not.toBe(first)

    // Line 12 ("missing my stars and corazón", 12..13 s): "missing" has no icon, "stars" gets star, "corazón" gets heart.
    await seek(page, 12.05)
    await expect(current).toHaveAttribute('data-line', '12')
    await expect(current).toContainText('missing')
    await expect(current).not.toHaveAttribute('data-style', 'icon')
    await expect(current.locator('.scenes-icon')).toHaveCount(0)

    await seek(page, 12.45)
    await expect(current).toHaveAttribute('data-line', '12')
    await expect(current).toContainText('stars')
    await expect(current).toHaveAttribute('data-style', 'icon')
    await expect(current.locator('.scenes-icon')).toHaveAttribute('data-icon', 'star')
    await page.screenshot({ path: 'output/big-picture-scenes/web-scenes-1538.png' })

    await seek(page, 12.82)
    await expect(current).toHaveAttribute('data-line', '12')
    await expect(current).toContainText('corazón')
    await expect(current).toHaveAttribute('data-style', 'icon')
    await expect(current.locator('.scenes-icon')).toHaveAttribute('data-icon', 'heart')

    // Line 13 ("my fuego fuego"): first "fuego" gets fire icon, second consecutive "fuego" degrades to accent.
    await seek(page, 13.45)
    await expect(current).toHaveAttribute('data-line', '13')
    await expect(current).toContainText('fuego')
    await expect(current).toHaveAttribute('data-style', 'icon')
    await expect(current.locator('.scenes-icon')).toHaveAttribute('data-icon', 'fire')
    await page.screenshot({ path: 'output/big-picture-scenes/web-scenes-fire.png' })

    await seek(page, 13.85)
    await expect(current).toHaveAttribute('data-line', '13')
    await expect(current).toContainText('fuego')
    await expect(current).toHaveAttribute('data-style', 'accent')
    await expect(current.locator('.scenes-icon')).toHaveCount(0)
  })

  test('switches between styles from the header', async ({ page }) => {
    const dialog = await open(page, 'scenes')
    await wake(page)
    const toggle = dialog.getByRole('button', { name: 'Cambiar estilo de Big Picture' })
    await expect(toggle).toHaveAttribute('aria-pressed', 'true')
    await toggle.click()
    await expect(dialog.locator('.scenes')).toHaveCount(0)
    await expect(dialog.getByRole('region', { name: 'Letras' })).toBeVisible()
    expect(await page.evaluate(() => localStorage.getItem('openfy-big-picture-style'))).toBe('classic')
    await toggle.click()
    await expect(dialog.locator('.scenes')).toBeVisible()
    await expect(dialog.locator('.immersive-artwork')).toBeHidden()
  })

  test('keeps the centred song over the scene without synced lyrics', async ({ page }) => {
    await lyricsAs(page, 'plain')
    const dialog = await open(page, 'scenes')
    await expect(dialog.locator('.scenes')).toBeVisible()
    await expect(dialog.locator('.scenes-word')).toHaveCount(0)
    const content = dialog.locator('.immersive-content')
    await expect(content).toHaveAttribute('data-layout', 'cover')
    await expect(content).toHaveClass(/is-docked/)
    await expect(content).not.toHaveClass(/is-scenes-lyrics/)
    await expect(dialog.locator('.immersive-artwork')).toBeVisible()
    await expect(dialog.locator('.immersive-info h1')).toHaveText(tracks[0]!.title)
  })

  test('swaps words without movement under reduced motion', async ({ page }) => {
    await page.emulateMedia({ reducedMotion: 'reduce' })
    const dialog = await open(page, 'scenes')
    await seek(page, 4.05)
    const current = dialog.locator('.scenes-word.is-current')
    await expect(current).toHaveAttribute('data-line', '4')
    const moving = await dialog.locator('.scenes-word').evaluateAll(words => words.some(word =>
      word.getAnimations().some(animation => JSON.stringify((animation.effect as KeyframeEffect | null)?.getKeyframes() ?? []).match(/transform|translate|scale/))))
    expect(moving).toBe(false)
  })

  test('renders the current word at the reference scale', async ({ page }) => {
    const dialog = await open(page, 'scenes')
    await seek(page, 6.05)
    const current = dialog.locator('.scenes-word.is-current')
    await expect(current).toBeVisible()
    const box = (await current.boundingBox())!
    // The word dominates the stage like the reference (~20 % of the height).
    expect(box.height / 750).toBeGreaterThan(.15)
  })
})


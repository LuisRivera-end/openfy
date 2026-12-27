import { test, expect, type Locator, type Page } from '@playwright/test'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve, sep } from 'node:path'
import sharp from 'sharp'
import contract from '../fixtures/scenes-studio-contract.json' with { type: 'json' }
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
    if (i === 0) {
      await sharp({ create: { width: 600, height: 600, channels: 3, background: '#3b7481' } }).jpeg().toFile(artwork)
    } else {
      const warmCover = Buffer.from(
        '<svg xmlns="http://www.w3.org/2000/svg" width="600" height="600"><defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0%" stop-color="#d9482b"/><stop offset="55%" stop-color="#e03e52"/><stop offset="100%" stop-color="#f59e0b"/></linearGradient></defs><rect width="600" height="600" fill="url(#g)"/><circle cx="430" cy="180" r="170" fill="#fbbf24" fill-opacity="0.72"/></svg>',
      )
      await sharp(warmCover).jpeg({ quality: 92 }).toFile(artwork)
    }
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

async function open(page: Page, style: 'classic' | 'scenes' | null, trackIndex = 0) {
  if (style) await page.addInitScript(value => localStorage.setItem('openfy-big-picture-style', value), style)
  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  await page.evaluate(async ({ tracks, trackIndex }) => {
    const db = await new Promise<IDBDatabase>((resolve, reject) => {
      const request = indexedDB.open('openfy'); request.onsuccess = () => resolve(request.result); request.onerror = () => reject(request.error)
    })
    const queue = tracks.map((track, i) => ({ source: 'local', trackId: track.id, queueId: `scenes-${i}` }))
    const tx = db.transaction('snapshots', 'readwrite')
    tx.objectStore('snapshots').put({ key: 'playback', value: { version: 3, queue, originalOrder: queue.map(e => e.queueId), index: trackIndex, position: 0, volume: 0, repeat: 'off', shuffle: false } })
    await new Promise<void>((resolve, reject) => { tx.oncomplete = () => resolve(); tx.onerror = () => reject(tx.error) }); db.close()
  }, { tracks, trackIndex })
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
  const dialog = page.getByRole('dialog', { name: 'Reproductor ampliado' })
  await expect.poll(async () => {
    pointer = (pointer + 1) % 8
    await page.mouse.move(160 + pointer * 45, 180 + (pointer % 3) * 35)
    return dialog.getAttribute('data-controls')
  }, { timeout: 15000 }).toBe('full')
}
async function seek(page: Page, seconds: number) {
  const slider = page.getByRole('slider', { name: 'Posición en reproductor ampliado' })
  for (let attempt = 0; attempt < 3; attempt++) {
    await wake(page)
    try {
      await expect(slider).toBeEnabled({ timeout: 3000 })
      await slider.fill(String(seconds), { timeout: 3000 })
      return
    } catch (error) {
      if (attempt === 2) throw error
    }
  }
}
async function clickHeaderButton(page: Page, name: string) {
  const dialog = page.getByRole('dialog', { name: 'Reproductor ampliado' })
  const button = dialog.getByRole('button', { name })
  for (let attempt = 0; attempt < 3; attempt++) {
    await wake(page)
    try {
      await button.click({ timeout: 4000 })
      return button
    } catch (error) {
      if (attempt === 2) throw error
    }
  }
  return button
}
async function openPicker(page: Page) {
  const dialog = page.getByRole('dialog', { name: 'Reproductor ampliado' })
  const menu = dialog.getByRole('dialog', { name: 'Elegir escena' })
  for (let attempt = 0; attempt < 3; attempt++) {
    await wake(page)
    try {
      await dialog.getByRole('button', { name: 'Elegir escena' }).click({ timeout: 4000 })
      await expect(menu).toBeVisible({ timeout: 4000 })
      return menu
    } catch (error) {
      if (attempt === 2) throw error
    }
  }
  return menu
}

async function expectBareHud(hud: Locator) {
  await expect(hud).toBeVisible()
  await expect.poll(() => hud.evaluate(el => {
    const css = getComputedStyle(el)
    return {
      color: css.backgroundColor, image: css.backgroundImage, border: css.borderTopWidth,
      shadow: css.boxShadow, filter: css.backdropFilter || css.getPropertyValue('-webkit-backdrop-filter'),
      rim: getComputedStyle(el, '::before').content,
    }
  })).toEqual({ color: 'rgba(0, 0, 0, 0)', image: 'none', border: '0px', shadow: 'none', filter: 'none', rim: 'none' })
}

async function assertScenesClearance(dialog: ReturnType<Page['getByRole']>, options: { checkSeek?: boolean; turned?: boolean } = {}) {
  const { checkSeek = true, turned = false } = options
  await expect(dialog.locator('.immersive-info-slot')).toHaveCount(0)
  await expect(dialog.locator('.scenes-eq')).toHaveCount(0)
  const track = dialog.locator('.scenes-header-track')
  await expect(track).toBeVisible()
  const trackBox = (await track.boundingBox())!
  const obstacleRects = await dialog.locator('.scenes-word, .scenes-context').evaluateAll(elements =>
    elements.filter(el => getComputedStyle(el).display !== 'none' && getComputedStyle(el).visibility !== 'hidden')
      .map(el => el.getBoundingClientRect())
      .filter(rect => rect.width > 0 && rect.height > 0)
      .map(rect => ({ left: rect.left, right: rect.right, top: rect.top, bottom: rect.bottom })))
  expect(obstacleRects.length).toBeGreaterThan(0)
  if (turned) {
    // The turned stage rotates +90deg clockwise: stage "+y" points along viewport "-x" (header right, seek left), "+x" points along "+y".
    const wordsRight = Math.max(...obstacleRects.map(rect => rect.right))
    const wordsLeft = Math.min(...obstacleRects.map(rect => rect.left))
    expect(trackBox.x).toBeGreaterThanOrEqual(wordsRight - 1)
    if (checkSeek) {
      const toolsBox = (await dialog.locator('.immersive-header-tools').boundingBox())!
      expect(trackBox.y + trackBox.height).toBeLessThanOrEqual(toolsBox.y + 1)
      const seekBox = (await dialog.locator('.immersive-seek').boundingBox())!
      expect(seekBox.x + seekBox.width).toBeLessThanOrEqual(wordsLeft + 1)
    }
  } else {
    const wordsTop = Math.min(...obstacleRects.map(rect => rect.top))
    const wordsBottom = Math.max(...obstacleRects.map(rect => rect.bottom))
    expect(wordsTop).toBeGreaterThanOrEqual(trackBox.y + trackBox.height - 1)
    if (checkSeek) {
      const toolsBox = (await dialog.locator('.immersive-header-tools').boundingBox())!
      expect(trackBox.x + trackBox.width).toBeLessThanOrEqual(toolsBox.x + 1)
      const seekBox = (await dialog.locator('.immersive-seek').boundingBox())!
      expect(seekBox.y).toBeGreaterThanOrEqual(wordsBottom - 1)
    }
  }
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

  test('keeps the preview in view while editing at phone width without overflowing', async ({ page }) => {
    await installPhonePwa(page)
    await page.goto('/settings/playback')
    await page.getByTestId('big-picture-style').locator('[data-value="scenes"]').tap()
    await page.getByTestId('scene-tile-horizon').tap()
    await page.getByTestId('studio-preset-cosmic-eclipse').tap()
    await expect(page.getByTestId('studio-preset-cosmic-eclipse')).toBeChecked()
    await page.getByTestId('studio-preset-midnight-beacon').tap()
    await expect(page.getByTestId('studio-preset-midnight-beacon')).toBeChecked()
    await page.screenshot({ path: 'output/big-picture-scenes/web-phone-variants.png' })
    const preview = page.getByTestId('scenes-studio-preview')
    await expect(preview).toHaveAttribute('data-scene', 'horizon')
    await expect(preview).toHaveAttribute('data-variant', 'midnight-beacon')
    const toggle = page.getByTestId('scene-spatial-3d')
    await page.locator('label.scene-toggle', { has: toggle }).tap()
    await expect(toggle).toBeChecked()
    await expect(preview).toBeInViewport({ ratio: .95 })
    await page.getByTestId('studio-tab-style').tap()
    await page.getByTestId('scene-motion-speed-calm').tap()
    await expect(preview).toHaveAttribute('data-motion-speed', 'calm')
    await page.getByTestId('scene-hud-style-minimal').tap()
    await expectBareHud(page.locator('.scenes-studio-preview-hud'))
    await expect(preview).toBeInViewport({ ratio: .95 })
    const studio = page.locator('.scenes-studio')
    expect(await studio.evaluate(el => el.scrollWidth - el.clientWidth)).toBeLessThanOrEqual(1)
    await page.screenshot({ path: 'output/big-picture-scenes/web-phone-settings.png' })
  })

  for (const turned of [false, true]) {
    test(`sings the stack inside the stage ${turned ? 'turned in portrait' : 'in landscape'}`, async ({ page }) => {
      test.slow()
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
      await page.mouse.move(180, 140)
      if ((await dialog.getAttribute('data-controls')) !== 'full') await page.touchscreen.tap(180, 140)
      await expect(dialog).toHaveAttribute('data-controls', 'full')
      const viewport = page.viewportSize()!, box = (await current.boundingBox())!
      expect(box.x).toBeGreaterThanOrEqual(0); expect(box.y).toBeGreaterThanOrEqual(0)
      expect(box.x + box.width).toBeLessThanOrEqual(viewport.width + .5); expect(box.y + box.height).toBeLessThanOrEqual(viewport.height + .5)
      // The stage's short side is the viewport height in landscape and its width when turned (the stage rotates 90°).
      const stageShort = Math.min(viewport.width, viewport.height), wordShort = turned ? box.width : box.height
      expect(wordShort / stageShort).toBeGreaterThan(.15)
      await assertScenesClearance(dialog, { checkSeek: true, turned })
      const track = dialog.locator('.scenes-header-track')
      const miniBox = (await track.locator('.scenes-mini-cover').boundingBox())!
      expect(Math.abs(miniBox.width - miniBox.height)).toBeLessThanOrEqual(1)
      await expect(track.locator('h1')).toHaveText(tracks[0]!.title)
      await expect(track.locator('.scenes-header-progress')).toBeVisible()
      await page.mouse.move(215, 165)
      if ((await dialog.getAttribute('data-controls')) !== 'full') await page.touchscreen.tap(180, 140)
      await expect(dialog).toHaveAttribute('data-controls', 'full')
      await expect(dialog.getByRole('button', { name: 'Cambiar estilo de Big Picture' })).toHaveAttribute('aria-pressed', 'true')
      await page.waitForTimeout(350)
      await page.screenshot({ path: `output/big-picture-scenes/web-phone-${turned ? 'turned' : 'landscape'}.png` })
      await dialog.getByRole('button', { name: 'Elegir escena' }).tap()
      const editor = dialog.getByRole('dialog', { name: 'Elegir escena' })
      await expect(editor).toBeVisible()
      const bounds = (await editor.boundingBox())!
      expect(bounds.x).toBeGreaterThanOrEqual(0)
      expect(bounds.y).toBeGreaterThanOrEqual(0)
      expect(bounds.x + bounds.width).toBeLessThanOrEqual(viewport.width + 1)
      expect(bounds.y + bounds.height).toBeLessThanOrEqual(viewport.height + 1)
      await page.screenshot({ path: `output/big-picture-scenes/web-panel-${turned ? 'turned' : 'landscape'}.png` })
      await editor.getByTestId('scene-tile-horizon').tap()
      await editor.getByTestId('popover-preset-cosmic-eclipse').tap()
      await expect(dialog.locator('.scenes')).toHaveAttribute('data-variant', 'cosmic-eclipse')
      await editor.getByTestId('studio-tab-color').tap()
      const hue = editor.getByTestId('popover-hue-shift')
      await hue.scrollIntoViewIfNeeded()
      const slider = (await hue.boundingBox())!
      await page.touchscreen.tap(slider.x + slider.width * (turned ? .5 : .75), slider.y + slider.height * (turned ? .75 : .5))
      await expect.poll(async () => Number(await hue.inputValue())).toBeGreaterThan(15)
      await page.keyboard.press('Escape')
      await expect(editor).toHaveCount(0)
      await expect(dialog).toBeVisible()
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
    await expect(page.getByTestId('big-picture-scene-mode')).toHaveCount(0)
    await expect(page.getByTestId('scenes-context-line')).toHaveCount(0)
    await group.locator('[data-value="scenes"]').click()
    await expect(page.getByTestId('scene-mode-auto')).toHaveAttribute('aria-pressed', 'true')
    const contextToggle = page.getByTestId('scenes-context-line')
    await page.getByTestId('scene-mode-single').click()
    await page.getByTestId('scene-tile-prism').click()
    await page.getByTestId('studio-tab-style').click()
    await expect(contextToggle).toBeChecked()
    await page.locator('label.scene-toggle', { has: contextToggle }).click()
    await expect(contextToggle).not.toBeChecked()
    await page.reload()
    await expect(page.getByRole('radiogroup', { name: 'Estilo de Big Picture' }).locator('[data-value="scenes"]')).toHaveAttribute('aria-checked', 'true')
    await expect(page.getByTestId('scene-mode-single')).toHaveAttribute('aria-pressed', 'true')
    await expect(page.getByTestId('scene-tile-prism')).toHaveAttribute('aria-checked', 'true')
    await page.getByTestId('studio-tab-style').click()
    await expect(page.getByTestId('scenes-context-line')).not.toBeChecked()
    expect(await page.evaluate(() => localStorage.getItem('openfy-big-picture-style'))).toBe('scenes')
    expect(await page.evaluate(() => localStorage.getItem('openfy-big-picture-scene-mode'))).toBe('single')
    expect(await page.evaluate(() => localStorage.getItem('openfy-big-picture-scene'))).toBe('prism')
    expect(await page.evaluate(() => localStorage.getItem('openfy-scenes-context-line'))).toBe('off')
  })

  test('supports single-scene lock and custom multi-scene selection in settings', async ({ page }) => {
    test.slow()
    await page.goto('/settings/playback')
    await page.getByRole('radiogroup', { name: 'Estilo de Big Picture' }).locator('[data-value="scenes"]').click()
    await page.getByTestId('scene-mode-single').click()
    await page.getByTestId('scene-tile-horizon').click()
    await expect(page.getByTestId('studio-preset-original')).toBeChecked()
    await page.getByTestId('scene-variants-back').click()
    await expect(page.getByTestId('scene-tile-horizon')).toBeFocused()
    await expect(page.getByTestId('scene-tile-horizon')).toHaveAttribute('aria-checked', 'true')
    await page.reload()
    await expect(page.getByTestId('scene-mode-single')).toHaveAttribute('aria-pressed', 'true')
    await expect(page.getByTestId('scene-tile-horizon')).toHaveAttribute('aria-checked', 'true')
    expect(await page.evaluate(() => localStorage.getItem('openfy-big-picture-scene-mode'))).toBe('single')
    expect(await page.evaluate(() => localStorage.getItem('openfy-big-picture-scene'))).toBe('horizon')

    // Single scene stays locked across sections in Big Picture.
    const dialog = await open(page, null)
    const scenes = dialog.locator('.scenes')
    await seek(page, 2.5)
    await expect(scenes).toHaveAttribute('data-section', '0')
    await expect(scenes).toHaveAttribute('data-scene', 'horizon')
    await seek(page, 9.5)
    await expect(scenes).toHaveAttribute('data-section', '1')
    await expect(scenes).toHaveAttribute('data-scene', 'horizon')

    // Switch to custom multi-scene selection and keep only orbit + velvet.
    await page.goto('/settings/playback')
    await page.getByTestId('scene-mode-custom').click()
    await expect(page.getByTestId('scene-pool-all')).toBeDisabled()
    for (const id of ['aurora', 'relief', 'contours', 'nebula', 'prism', 'horizon', 'caustics']) {
      await page.getByTestId(`scene-tile-${id}`).click()
    }
    await expect(page.getByTestId('scene-tile-orbit')).toHaveAttribute('aria-checked', 'true')
    await expect(page.getByTestId('scene-tile-velvet')).toHaveAttribute('aria-checked', 'true')

    // Cannot uncheck the last remaining scene.
    await page.getByTestId('scene-tile-orbit').click()
    await expect(page.getByTestId('scene-tile-orbit')).toHaveAttribute('aria-checked', 'false')
    await expect(page.getByTestId('scene-tile-velvet')).toBeDisabled()
    await page.getByTestId('scene-tile-velvet').press('Space')
    await expect(page.getByTestId('scene-tile-velvet')).toHaveAttribute('aria-checked', 'true')

    // Re-enable orbit so custom pool has { orbit, velvet } and persists across reload.
    await page.getByTestId('scene-tile-orbit').click()
    await expect(page.getByTestId('scene-pool-all')).toBeEnabled()
    await page.getByTestId('scene-mode-single').click()
    await page.getByTestId('scene-tile-horizon').click()
    await page.getByTestId('studio-preset-cosmic-eclipse').click()
    await page.getByTestId('scene-mode-auto').click()
    await expect(page.getByTestId('scenes-studio-preview')).toHaveAttribute('data-blend-mode', 'none')
    await page.getByTestId('scene-mode-custom').click()
    await page.reload()
    await expect(page.getByTestId('scene-mode-custom')).toHaveAttribute('aria-pressed', 'true')
    await expect(page.getByTestId('scene-tile-orbit')).toHaveAttribute('aria-checked', 'true')
    await expect(page.getByTestId('scene-tile-velvet')).toHaveAttribute('aria-checked', 'true')
    await expect(page.getByTestId('scene-tile-aurora')).toHaveAttribute('aria-checked', 'false')
    expect(await page.evaluate(() => JSON.parse(localStorage.getItem('openfy-big-picture-scene-pool') || '[]'))).toEqual(['orbit', 'velvet'])

    await page.locator('.scenes-gallery').scrollIntoViewIfNeeded()
    await page.waitForTimeout(200)
    await page.screenshot({ path: 'output/big-picture-scenes/web-settings-scenes.png' })

    // Big Picture rotates strictly within { orbit, velvet } across sections.
    const customDialog = await open(page, null)
    const customScenes = customDialog.locator('.scenes')
    await seek(page, 2.5)
    await expect(customScenes).toHaveAttribute('data-section', '0')
    const sectionZero = await customScenes.getAttribute('data-scene')
    expect(['orbit', 'velvet']).toContain(sectionZero)
    await seek(page, 9.5)
    await expect(customScenes).toHaveAttribute('data-section', '1')
    const sectionOne = await customScenes.getAttribute('data-scene')
    expect(['orbit', 'velvet']).toContain(sectionOne)
    expect(sectionOne).not.toBe(sectionZero)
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
    // The song stays in the centered header capsule with its favourite, clear of the kinetic stack and dock.
    await expect(dialog.locator('.immersive-info-slot')).toHaveCount(0)
    await expect(dialog.locator('.scenes-eq')).toHaveCount(0)
    await expect(dialog.locator('.scenes-header-track h1')).toHaveText(tracks[0]!.title)
    await expect(dialog.locator('.scenes-header-track').getByRole('button', { name: 'Añadir a favoritas' }).or(dialog.locator('.scenes-header-track').getByRole('button', { name: 'Quitar de favoritas' }))).toBeVisible()
    // Measured with the full dock against the words actually drawn rather than the stack's container box.
    await wake(page)
    await seek(page, 10.05)
    await expect(dialog.locator('.scenes-word.is-current')).toHaveAttribute('data-line', '10')
    await assertScenesClearance(dialog, { checkSeek: true })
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
    await clickHeaderButton(page, 'Cambiar estilo de Big Picture')
    await expect(dialog.locator('.scenes')).toHaveCount(0)
    await expect(dialog.getByRole('region', { name: 'Letras' })).toBeVisible()
    expect(await page.evaluate(() => localStorage.getItem('openfy-big-picture-style'))).toBe('classic')
    await clickHeaderButton(page, 'Cambiar estilo de Big Picture')
    await expect(dialog.locator('.scenes')).toBeVisible()
    await expect(dialog.locator('.immersive-artwork')).toBeHidden()
  })

  test('keeps the centred song over the scene without synced lyrics', async ({ page }) => {
    await page.addInitScript(() => localStorage.setItem('openfy-transparency', 'off'))
    await lyricsAs(page, 'plain')
    const dialog = await open(page, 'scenes')
    await expect(dialog.locator('.scenes')).toBeVisible()
    await expect(dialog.locator('.scenes-word')).toHaveCount(0)
    await expect(dialog.locator('.scenes-header-track')).toHaveCount(0)
    await expect(dialog.locator('.scenes-mini-cover')).toHaveCount(0)
    const content = dialog.locator('.immersive-content')
    await expect(content).toHaveAttribute('data-layout', 'cover')
    await expect(content).toHaveClass(/is-docked/)
    await expect(content).toHaveClass(/is-scenes-stage/)
    await expect(content).not.toHaveClass(/is-scenes-lyrics/)
    await expect(dialog.locator('.immersive-artwork')).toBeVisible()
    await expect(dialog.locator('.immersive-info h1')).toHaveText(tracks[0]!.title)
    await wake(page)
    await page.waitForTimeout(600)
    const stagePill = await dialog.locator('.is-scenes-stage').evaluate(content => ({
      infoBg: getComputedStyle(content.querySelector('.immersive-info')!).backgroundColor,
      slotBg: getComputedStyle(content.querySelector('.immersive-info-slot')!).backgroundColor,
    }))
    expect(stagePill.infoBg).not.toBe('rgba(0, 0, 0, 0)')
    expect(stagePill.infoBg).not.toBe('transparent')
    expect(stagePill.slotBg).toBe('rgba(0, 0, 0, 0)')
    const info = dialog.locator('.immersive-info')
    await expect(info).toHaveCSS('backdrop-filter', 'none')
    await expect(info).toHaveCSS('background-image', /radial-gradient/)
    await expect(info).toHaveCSS('--scenes-primary', /rgb\(/)
    await page.screenshot({ path: 'output/big-picture-scenes/web-scenes-no-lyrics.png' })
    const menu = await openPicker(page)
    await menu.getByTestId('studio-tab-style').click()
    await menu.getByTestId('popover-hud-style-minimal').click()
    await page.keyboard.press('Escape')
    await expectBareHud(info)
    await expect(info.locator('h1')).toHaveText(tracks[0]!.title)
    await expect(info.locator('div').first()).toHaveCSS('display', 'flex')
  })

  test('keeps the scene tint with transparency off and toggles the context line', async ({ page }) => {
    await page.addInitScript(() => localStorage.setItem('openfy-transparency', 'off'))
    const dialog = await open(page, 'scenes')
    await wake(page)
    await seek(page, 12.45)
    await expect(dialog.locator('.scenes-word.is-current')).toContainText('stars')
    await expect(dialog.locator('.immersive-artwork')).toBeHidden()
    await expect(dialog.locator('.immersive-info-slot')).toHaveCount(0)
    await expect(dialog.locator('.scenes-eq')).toHaveCount(0)
    const headerTrack = dialog.locator('.scenes-header-track')
    await expect(headerTrack).toBeVisible()
    await expect(headerTrack).toHaveCSS('backdrop-filter', 'none')
    await expect(headerTrack).toHaveCSS('background-image', /radial-gradient/)
    const surface = () => headerTrack.evaluate(el => getComputedStyle(el).backgroundColor)
    const initialTint = await surface()
    const headerBox = (await dialog.locator('.immersive-content > header').boundingBox())!
    const trackBox = (await headerTrack.boundingBox())!
    expect(Math.abs((trackBox.x + trackBox.width / 2) - (headerBox.x + headerBox.width / 2))).toBeLessThanOrEqual(8)
    const miniCover = headerTrack.locator('.scenes-mini-cover')
    await expect(miniCover).toBeVisible()
    const miniBox = (await miniCover.boundingBox())!
    expect(Math.abs(miniBox.width - miniBox.height)).toBeLessThanOrEqual(1)
    expect(miniBox.width).toBeGreaterThanOrEqual(32)
    expect(miniBox.width).toBeLessThanOrEqual(48)
    await expect(headerTrack.locator('h1')).toHaveText(tracks[0]!.title)
    await expect(headerTrack.locator('.scenes-header-heart')).toBeVisible()
    await expect(headerTrack.locator('.scenes-header-progress')).toBeVisible()
    const context = dialog.locator('.scenes-context')
    await expect(context).toBeVisible()
    await expect(context).toContainText('missing my stars and corazón')
    await expect(context.locator('.is-active-token')).toHaveText('stars')

    await assertScenesClearance(dialog, { checkSeek: true })

    const menu = await openPicker(page)
    await menu.getByTestId('studio-tab-style').click()
    const toggle = menu.getByRole('checkbox', { name: 'Verso de contexto' })
    await expect(toggle).toBeChecked()
    await menu.locator('label.scene-toggle', { has: page.getByTestId('scenes-context-line') }).click()
    await expect(toggle).not.toBeChecked()
    await expect(context).toHaveCount(0)
    expect(await page.evaluate(() => localStorage.getItem('openfy-scenes-context-line'))).toBe('off')
    await menu.locator('label.scene-toggle', { has: page.getByTestId('scenes-context-line') }).click()
    await expect(toggle).toBeChecked()
    await expect(context).toBeVisible()
    expect(await page.evaluate(() => localStorage.getItem('openfy-scenes-context-line'))).toBe('on')

    await menu.getByTestId('studio-tab-scenes').click()
    await menu.getByTestId('scene-tile-horizon').click()
    await menu.getByTestId('popover-preset-cosmic-eclipse').click()
    await expect.poll(surface).not.toBe(initialTint)
    await expect(headerTrack).toHaveCSS('backdrop-filter', 'none')
    await menu.getByTestId('studio-tab-style').click()
    await menu.getByTestId('popover-hud-style-minimal').click()
    await page.keyboard.press('Escape')
    await expectBareHud(headerTrack)
  })

  test('picks scenes from the header popover, persists selection, and closes on Escape', async ({ page }) => {
    test.slow()
    const dialog = await open(page, 'scenes')
    const scenes = dialog.locator('.scenes')
    const choices: Array<{ id: 'aurora' | 'relief' | 'contours' | 'nebula' | 'prism' | 'horizon' | 'caustics' | 'orbit' | 'velvet'; label: string }> = [
      { id: 'aurora', label: 'Aurora' },
      { id: 'relief', label: 'Relieve' },
      { id: 'contours', label: 'Contornos' },
      { id: 'nebula', label: 'Nebulosa' },
      { id: 'prism', label: 'Prisma' },
      { id: 'horizon', label: 'Horizonte' },
      { id: 'caustics', label: 'Cáusticas' },
      { id: 'orbit', label: 'Órbita' },
      { id: 'velvet', label: 'Terciopelo' },
    ]
    await seek(page, 12.45)
    for (const choice of choices) {
      const menu = await openPicker(page)
      await menu.getByRole('radio', { name: choice.label }).click()
      if (choice.id in contract.navigation.variants) {
        await expect(menu.getByTestId('popover-preset-original')).toBeChecked()
        await page.keyboard.press('Escape')
        await expect(menu.getByTestId('scene-tile-' + choice.id)).toBeFocused()
        await page.keyboard.press('Escape')
      }
      await expect(menu).toHaveCount(0)
      await expect(scenes).toHaveAttribute('data-scene', choice.id)
      expect(await page.evaluate(() => localStorage.getItem('openfy-big-picture-scene-mode'))).toBe('single')
      expect(await page.evaluate(() => localStorage.getItem('openfy-big-picture-scene'))).toBe(choice.id)
      await page.waitForTimeout(950)
      await page.screenshot({ path: `output/big-picture-scenes/web-scenes-${choice.id}.png` })
    }

    // Reloading keeps the last chosen scene (velvet).
    await page.reload()
    await page.getByRole('button', { name: 'Abrir reproductor ampliado', exact: true }).click()
    await expect(dialog).toBeVisible()
    await expect(scenes).toHaveAttribute('data-scene', 'velvet')

    // Choosing nebula also persists.
    const nebulaMenu = await openPicker(page)
    await nebulaMenu.getByRole('radio', { name: 'Nebulosa' }).click()
    await expect(scenes).toHaveAttribute('data-scene', 'nebula')
    expect(await page.evaluate(() => localStorage.getItem('openfy-big-picture-scene'))).toBe('nebula')

    // All nine scenes have variants. Escape backs out before closing the menu.
    await expect(nebulaMenu.getByTestId('popover-preset-original')).toBeChecked()
    await page.keyboard.press('Escape')
    await expect(nebulaMenu.getByTestId('scene-tile-nebula')).toBeFocused()
    await page.keyboard.press('Escape')
    await expect(nebulaMenu).toHaveCount(0)
    await expect(dialog).toBeVisible()
    await expect(scenes).toBeVisible()

    // Switching back to Automático restores auto mode.
    const autoMenu = await openPicker(page)
    await autoMenu.getByRole('button', { name: 'Automático' }).click()
    expect(await page.evaluate(() => localStorage.getItem('openfy-big-picture-scene-mode'))).toBe('auto')
    expect(await page.evaluate(() => localStorage.getItem('openfy-big-picture-scene'))).toBe('auto')
  })

  test('adapts scene lighting vividly to a warm vibrant album cover', async ({ page }) => {
    test.slow()
    const dialog = await open(page, 'scenes', 1)
    const scenes = dialog.locator('.scenes')
    await expect(scenes).toBeVisible()
    await seek(page, 12.45)
    await expect(dialog.locator('.scenes-word.is-current')).toContainText('stars')
    const menu = await openPicker(page)
    await menu.getByRole('radio', { name: 'Horizonte' }).click()
    await expect(scenes).toHaveAttribute('data-scene', 'horizon')
    await page.waitForTimeout(950)
    const primaryChannels = await scenes.evaluate(el => {
      const value = getComputedStyle(el).getPropertyValue('--scenes-primary').trim()
      return (value.match(/[\d.]+/g) || []).slice(0, 3).map(Number)
    })
    expect(primaryChannels.length).toBe(3)
    expect(primaryChannels[0]!).toBeGreaterThan(primaryChannels[2]! + 40)
    await wake(page)
    await assertScenesClearance(dialog, { checkSeek: true })
    await page.screenshot({ path: 'output/big-picture-scenes/web-scenes-vibrant-cover.png' })
  })

  test('renders the compact idle HUD clear of the kinetic stack', async ({ page }) => {
    const dialog = await open(page, 'scenes')
    await seek(page, 12.45)
    await expect(dialog.locator('.scenes-word.is-current')).toContainText('stars')
    await expect(dialog).toHaveAttribute('data-controls', 'compact', { timeout: 8000 })
    await page.waitForTimeout(400)
    await expect(dialog.locator('.immersive-info-slot')).toHaveCount(0)
    const headerTrack = dialog.locator('.scenes-header-track')
    await expect(headerTrack).toBeVisible()
    await expect(headerTrack.locator('.scenes-mini-cover')).toBeVisible()
    const idleOpacity = await headerTrack.evaluate(el => Number(getComputedStyle(el).opacity))
    expect(idleOpacity).toBeGreaterThan(0.95)
    await assertScenesClearance(dialog, { checkSeek: false })
    await page.screenshot({ path: 'output/big-picture-scenes/web-scenes-idle.png' })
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

  test('previews independently, supports keyboard editing and keeps a still after WebGL context loss', async ({ page }) => {
    test.slow()
    await page.goto('/settings/playback')
    await page.getByRole('radiogroup', { name: 'Estilo de Big Picture' }).locator('[data-value="scenes"]').click()
    const preview = page.getByTestId('scenes-studio-preview')
    await expect(preview).toHaveAttribute('data-renderer', 'webgl', { timeout: 30000 })
    await expect(preview).toHaveAttribute('data-scene', 'aurora')
    await page.getByRole('button', { name: 'Ver escena siguiente' }).click()
    await expect(preview).toHaveAttribute('data-scene', 'relief')
    await page.getByRole('button', { name: 'Reproducir vista previa' }).click()
    await expect(preview.locator('.scenes-word.is-current')).not.toHaveText(/estrellas/i)
    await page.getByRole('button', { name: 'Pausar vista previa' }).click()
    await expect.poll(() => page.evaluate(() => [...document.querySelectorAll('audio')].every(a => a.paused))).toBe(true)
    await page.getByTestId('studio-tab-scenes').press('ArrowRight')
    await expect(page.getByTestId('studio-tab-color')).toBeFocused()
    await page.getByTestId('studio-tab-color').press('Home')
    await page.getByTestId('scene-tile-aurora').press('ArrowDown')
    await expect(preview).toHaveAttribute('data-scene', 'nebula')
    await preview.locator('canvas').evaluate(canvas => {
      const gl = (canvas as HTMLCanvasElement).getContext('webgl2')
      gl!.getExtension('WEBGL_lose_context')!.loseContext()
    })
    await expect(preview).toHaveAttribute('data-renderer', 'css')
    await page.getByTestId('scene-tile-horizon').click()
    await page.getByTestId('studio-preset-cosmic-eclipse').click()
    const layers = preview.locator('.scenes-still img')
    await expect(layers).toHaveCount(1)
    await expect(layers).toHaveAttribute('src', '/scenes/cosmic-eclipse.webp')
    await expect.poll(() => layers.evaluate(i => (i as HTMLImageElement).naturalWidth)).toBeGreaterThanOrEqual(960)
    await page.getByTestId('studio-tab-color').click()
    await page.getByTestId('scene-hue-shift').fill('30')
    await expect(layers).toHaveCount(1)
    await expect(layers).toHaveAttribute('src', '/scenes/cosmic-eclipse.webp')
    await expect(layers).not.toHaveClass(/is-graded/)
    await expect(layers).toHaveCSS('mix-blend-mode', 'luminosity')
    await expect.poll(() => layers.evaluateAll(images => images.every(i => (i as HTMLImageElement).naturalWidth > 0))).toBe(true)
  })

  test('nests only the current scene variants and restores independent edits after reload', async ({ page }) => {
    test.slow()
    await page.goto('/settings/playback')
    await page.getByTestId('big-picture-style').locator('[data-value="scenes"]').click()
    const studio = page.locator('.scenes-studio')
    const preview = page.getByTestId('scenes-studio-preview')
    const back = studio.getByTestId('scene-variants-back')
    await expect(studio.getByRole('tab')).toHaveCount(contract.navigation.tabs.length)
    for (const id of contract.navigation.tabs) await expect(studio.getByTestId('studio-tab-' + id)).toBeVisible()
    await expect(studio.getByRole('tab', { name: 'Mezcla' })).toHaveCount(0)
    await expect(studio.locator('[data-testid^="studio-preset-"]')).toHaveCount(0)
    await page.getByTestId('studio-tab-style').click()
    await page.getByTestId('scene-typography-mono').click()
    await page.getByTestId('studio-tab-scenes').click()
    await page.getByTestId('scene-tile-horizon').click()
    const original = studio.getByTestId('studio-preset-original')
    const eclipse = studio.getByTestId('studio-preset-cosmic-eclipse')
    await expect(original).toBeFocused()
    await expect(studio.getByTestId('scene-variants').getByRole('radio')).toHaveCount(1 + contract.navigation.variants.horizon.length)
    await expect(preview).toHaveAttribute('data-variant', 'original')
    await original.press('ArrowDown')
    await expect(studio.getByTestId('studio-preset-solar-highway')).toBeChecked()
    await page.keyboard.press('ArrowLeft')
    await expect(eclipse).toBeChecked()
    await expect(page.locator('.scene-preview-controls')).toContainText('Eclipse Cósmico')
    await expect(page.locator('.scene-preview-controls')).not.toContainText('Órbita')
    await page.getByTestId('studio-tab-color').click()
    await page.getByTestId('scene-color-preset-electric-neon').click()
    await page.reload()
    await expect(preview).toHaveAttribute('data-variant', 'cosmic-eclipse')
    await expect(page.getByTestId('scene-tile-horizon')).toContainText('Eclipse Cósmico')
    await page.getByTestId('scene-tile-horizon').click()
    await expect(eclipse).toBeChecked()
    await original.click()
    await expect(preview).toHaveAttribute('data-blend-mode', 'none')
    await expect(preview).toHaveAttribute('data-typography', 'mono')
    await expect(preview).toHaveAttribute('data-color-mode', 'album')
    await eclipse.click()
    await page.getByTestId('studio-tab-color').click()
    await expect(page.getByTestId('scene-color-preset-electric-neon')).toHaveAttribute('aria-pressed', 'true')
    await page.getByTestId('studio-tab-scenes').click()
    await page.getByTestId('scene-tile-horizon').click()
    await back.click()
    await page.getByTestId('scene-tile-aurora').click()
    await expect(studio.getByTestId('scene-variants').getByRole('radio')).toHaveCount(1 + contract.navigation.variants.aurora.length)
    await expect(preview).toHaveAttribute('data-variant', 'original')
    await expect(preview).toHaveAttribute('data-blend-mode', 'none')
    await expect(preview).toHaveAttribute('data-typography', 'mono')
    await page.reload()
    await expect(preview).toHaveAttribute('data-scene', 'aurora')
    await expect(preview).toHaveAttribute('data-variant', 'original')
  })

  test('migrates a customized eclipse once and drops unrecognized global layers', async ({ page }) => {
    await page.goto('/settings/playback')
    await page.evaluate(() => {
      localStorage.setItem('openfy-big-picture-style', 'scenes')
      localStorage.setItem('openfy-big-picture-scene', 'horizon')
      localStorage.setItem('openfy-scenes-blend-mode', 'screen')
      localStorage.setItem('openfy-scenes-blend-scene', 'orbit')
      localStorage.setItem('openfy-scenes-layout', 'cinema')
      localStorage.removeItem('openfy-scenes-variant')
    })
    const preview = page.getByTestId('scenes-studio-preview')
    await page.reload()
    await expect(preview).toHaveAttribute('data-variant', 'cosmic-eclipse')
    await expect(preview).toHaveAttribute('data-layout', 'cinema')
    await page.getByTestId('scene-tile-horizon').click()
    await page.getByTestId('studio-preset-original').click()
    await page.reload()
    await expect(preview).toHaveAttribute('data-variant', 'original')
    await page.evaluate(() => {
      localStorage.removeItem('openfy-scenes-variant')
      localStorage.setItem('openfy-scenes-blend-mode', 'duet')
      localStorage.setItem('openfy-scenes-blend-scene', 'aurora')
    })
    await page.reload()
    await expect(preview).toHaveAttribute('data-blend-mode', 'none')
    expect(await page.evaluate(() => localStorage.getItem('openfy-scenes-blend-scene'))).toBeNull()
  })

  test('applies a variant in settings with live preview and persists across reload', async ({ page }) => {
    test.slow()
    await page.goto('/settings/playback')
    await page.getByRole('radiogroup', { name: 'Estilo de Big Picture' }).locator('[data-value="scenes"]').click()
    const preview = page.getByTestId('scenes-studio-preview')
    await expect(preview).toBeVisible()

    await page.getByTestId('scene-tile-horizon').click()
    await page.getByTestId('studio-preset-cosmic-eclipse').click()
    await expect(preview).toHaveAttribute('data-scene', 'horizon')
    await expect(preview).toHaveAttribute('data-blend-mode', 'screen')
    await expect(preview).toHaveAttribute('data-blend-scene', 'orbit')
    await expect(preview).toHaveAttribute('data-layout', 'poster')
    await expect(preview).toHaveAttribute('data-typography', 'condensed')
    await expect(preview).toHaveAttribute('data-motion-style', 'elastic')

    await preview.scrollIntoViewIfNeeded()
    await page.waitForTimeout(250)
    await page.screenshot({ path: 'output/big-picture-scenes/web-settings-scenes-studio.png' })

    const dialog = await open(page, null)
    const scenes = dialog.locator('.scenes')
    await seek(page, 12.45)
    await expect(scenes).toHaveAttribute('data-scene', 'horizon')
    await expect(scenes).toHaveAttribute('data-blend-mode', 'screen')
    await expect(scenes).toHaveAttribute('data-blend-scene', 'orbit')
    await expect(scenes).toHaveAttribute('data-layout', 'poster')
    await expect(scenes).toHaveAttribute('data-typography', 'condensed')
    await expect(scenes).toHaveAttribute('data-motion-style', 'elastic')
    await expect(scenes).toHaveAttribute('data-color-mode', 'preset')
    await page.waitForTimeout(950)
    await wake(page)
    await assertScenesClearance(dialog, { checkSeek: true })
    await page.screenshot({ path: 'output/big-picture-scenes/web-scenes-combo-eclipse.png' })

    // Reloading persists the full Studio Preset state cleanly.
    await page.reload()
    await page.getByRole('button', { name: 'Abrir reproductor ampliado', exact: true }).click()
    await expect(dialog).toBeVisible()
    await expect(scenes).toHaveAttribute('data-scene', 'horizon')
    await expect(scenes).toHaveAttribute('data-blend-mode', 'screen')
    await expect(scenes).toHaveAttribute('data-blend-scene', 'orbit')
    await expect(scenes).toHaveAttribute('data-layout', 'poster')
    await expect(scenes).toHaveAttribute('data-typography', 'condensed')
    await expect(scenes).toHaveAttribute('data-motion-style', 'elastic')
  })

  test('renders all nine 3D scenes, saved selections and their variant thumbnails', async ({ page }) => {
    test.slow()
    await page.addInitScript(key => {
      localStorage.setItem('openfy-big-picture-style', 'scenes')
      localStorage.setItem(key, 'on')
    }, contract.spatial3D.migrate)
    await page.goto('/settings/playback')
    const preview = page.getByTestId('scenes-studio-preview')
    const toggle = page.getByTestId('scene-spatial-3d')
    await expect(toggle).toBeChecked()
    await expect(preview).toHaveAttribute('data-spatial', '3d', { timeout: 30000 })
    const frames = new Set<string>()
    await page.getByTestId('scene-mode-single').click()
    for (const id of contract.scenes) {
      const tile = page.getByTestId('scene-tile-' + id)
      await expect(tile.locator('img')).toHaveAttribute('src', '/scenes/3d-' + id + '.webp')
      await tile.click()
      await expect(preview).toHaveAttribute('data-scene', id)
      await expect(preview).toHaveAttribute('data-spatial', '3d', { timeout: 20000 })
      const frame = await preview.locator('canvas').evaluate(node => {
        const gl = (node as HTMLCanvasElement).getContext('webgl2')!
        const image = (node as HTMLCanvasElement).toDataURL()
        return { ok: gl.getError() === gl.NO_ERROR, length: image.length, sample: image.slice(7000, 7130) }
      })
      expect(frame.ok, id).toBe(true)
      expect(frame.length, id).toBeGreaterThan(8000)
      frames.add(frame.sample)
      if (id in contract.navigation.variants) await page.getByTestId('scene-variants-back').click()
    }
    expect(frames.size).toBe(contract.scenes.length)
    await page.getByTestId('scene-mode-custom').click()
    await page.getByTestId('scene-tile-aurora').click()
    await expect(preview).toHaveAttribute('data-scene', 'relief')
    await expect(preview).toHaveAttribute('data-spatial', '3d')
    // A running preview copies the opaque framebuffer to crossfade into the next scene.
    await page.getByRole('button', { name: 'Reproducir vista previa' }).click()
    await page.getByRole('button', { name: 'Ver escena siguiente' }).click()
    await expect(preview).toHaveAttribute('data-scene', 'contours')
    await expect(preview).toHaveAttribute('data-spatial', '3d')
    expect(await preview.locator('canvas').evaluate(node => (node as HTMLCanvasElement).getContext('webgl2')!.getError())).toBe(0)
    await page.getByRole('button', { name: 'Pausar vista previa' }).click()
    await page.getByTestId('scene-mode-single').click()
    for (const preset of contract.presets.filter(p => p.mode === 'single')) {
      await page.getByTestId('scene-tile-' + preset.base).click()
      const tile = page.getByTestId('studio-preset-' + preset.id)
      await expect(tile.locator('img')).toHaveAttribute('src', '/scenes/3d-' + preset.id + '.webp')
      await tile.click()
      await expect(preview).toHaveAttribute('data-scene', preset.base)
      await expect(preview).toHaveAttribute('data-variant', preset.id)
      await page.getByTestId('scene-variants-back').click()
      await expect(preview).toHaveAttribute('data-spatial', '3d')
      expect(await preview.locator('canvas').evaluate(node => (node as HTMLCanvasElement).getContext('webgl2')!.getError())).toBe(0)
    }
    await page.locator('label.scene-toggle', { has: toggle }).click()
    await expect(toggle).not.toBeChecked()
    await page.reload()
    await expect(toggle).not.toBeChecked()
    await expect(page.getByTestId('scene-tile-prism').locator('img')).toHaveAttribute('src', '/scenes/prism.webp')
  })

  test('restores the saved original when a retired studio style was active', async ({ page }) => {
    await page.addInitScript(() => {
      localStorage.setItem('openfy-big-picture-style', 'scenes')
      localStorage.setItem('openfy-big-picture-scene', 'velvet')
      localStorage.setItem('openfy-scenes-variant', 'opera')
      localStorage.setItem('openfy-scenes-look-opera', '{}')
      localStorage.setItem('openfy-scenes-look-original', JSON.stringify({ typography: 'mono' }))
    })
    await page.goto('/settings/playback')
    const preview = page.getByTestId('scenes-studio-preview')
    await expect(preview).toHaveAttribute('data-scene', 'velvet')
    await expect(preview).toHaveAttribute('data-variant', 'original')
    await expect(preview).toHaveAttribute('data-typography', 'mono')
    await page.getByTestId('scene-tile-velvet').click()
    await expect(page.getByTestId('studio-preset-opera')).toHaveCount(0)
    expect(await page.evaluate(() => [
      localStorage.getItem('openfy-scenes-variant'), localStorage.getItem('openfy-scenes-look-opera'),
    ])).toEqual(['original', null])
  })

  test('renders the dedicated posters per scene and keeps their identity through 3D, reload and playback', async ({ page }) => {
    test.slow()
    await page.goto('/settings/playback')
    await page.getByTestId('big-picture-style').locator('[data-value="scenes"]').click()
    const preview = page.getByTestId('scenes-studio-preview')
    const canvas = preview.locator('canvas')
    const toggle = page.locator('label.scene-toggle', { has: page.getByTestId('scene-spatial-3d') })
    for (const [base, ids] of Object.entries(contract.navigation.variants)) {
      await page.getByTestId('scene-tile-' + base).click()
      const group = page.getByTestId('scene-variants')
      await expect(group.getByRole('radio')).toHaveCount(ids.length + 1)
      const frames = new Set<string>()
      const artwork = ids.filter(id => contract.presets.find(p => p.id === id)?.artwork)
      for (const id of artwork) {
        const tile = group.getByTestId('studio-preset-' + id)
        await expect(tile.locator('img')).toHaveAttribute('src', '/scenes/' + id + '.webp')
        await tile.click()
        await expect(tile).toBeChecked()
        await expect(preview).toHaveAttribute('data-variant', id)
        await expect(preview).toHaveAttribute('data-blend-mode', 'none')
        await expect(preview).toHaveAttribute('data-renderer', 'webgl', { timeout: 30000 })
        const frame = await canvas.evaluate(el => {
          const gl = (el as HTMLCanvasElement).getContext('webgl2')!
          const program = gl.getParameter(gl.CURRENT_PROGRAM) as WebGLProgram
          return { time: !!gl.getUniformLocation(program, 'uTime'), error: gl.getError(),
            pixels: (el as HTMLCanvasElement).toDataURL().slice(5000, 5600) }
        })
        expect(frame.time, id).toBe(true)
        expect(frame.error, id).toBe(0)
        expect(frame.pixels.length, id).toBe(600)
        frames.add(frame.pixels)
      }
      expect(frames.size, base).toBe(artwork.length)
      await page.getByTestId('scene-variants-back').click()
    }
    await page.getByTestId('scene-tile-nebula').click()
    await page.getByTestId('studio-preset-pulsar').click()
    await toggle.click()
    await expect(preview).toHaveAttribute('data-spatial', '3d', { timeout: 30000 })
    await expect(preview).toHaveAttribute('data-variant', 'pulsar')
    await page.getByTestId('studio-tab-style').click()
    await page.getByTestId('scene-typography-serif').click()
    await page.reload()
    await expect(preview).toHaveAttribute('data-variant', 'pulsar')
    await expect(preview).toHaveAttribute('data-typography', 'serif')
    await expect(preview).toHaveAttribute('data-spatial', '3d', { timeout: 30000 })
    const dialog = await open(page, 'scenes')
    const live = dialog.locator('.scenes')
    await expect(live).toHaveAttribute('data-variant', 'pulsar')
    const menu = await openPicker(page)
    await menu.getByTestId('scene-tile-nebula').click()
    await expect(menu.getByTestId('popover-preset-pulsar')).toBeChecked()
    await menu.getByTestId('popover-preset-spiral-galaxy').click()
    await expect(live).toHaveAttribute('data-variant', 'spiral-galaxy')
    await expect(live).toHaveAttribute('data-spatial', '3d', { timeout: 30000 })
    await page.keyboard.press('Escape')
    await page.keyboard.press('Escape')
    await expect(dialog).toBeVisible()
    await page.screenshot({ path: 'output/big-picture-scenes/web-studio-spiral.png' })
  })

  test('renders every dedicated 3D style with a different composition from 2D', async ({ page }) => {
    test.slow()
    await page.addInitScript(() => {
      localStorage.setItem('openfy-big-picture-style', 'scenes')
      localStorage.setItem('openfy-big-picture-scene-mode', 'single')
    })
    await page.goto('/settings/playback')
    const preview = page.getByTestId('scenes-studio-preview')
    const toggle = page.locator('label.scene-toggle', { has: page.getByTestId('scene-spatial-3d') })
    const pixels = () => preview.locator('canvas').evaluate(el => {
      const canvas = el as HTMLCanvasElement
      const small = document.createElement('canvas')
      small.width = 36
      small.height = 20
      const ctx = small.getContext('2d')!
      ctx.drawImage(canvas, 0, 0, 36, 20)
      const rgb = Array.from(ctx.getImageData(0, 0, 36, 20).data).filter((_, i) => i % 4 !== 3)
      return { rgb, error: canvas.getContext('webgl2')!.getError() }
    })
    for (const base of contract.scenes) {
      await page.getByTestId('scene-tile-' + base).click()
      for (const { id } of contract.presets.filter(p => p.base === base && p.artwork)) {
        await page.getByTestId('studio-preset-' + id).click()
        await expect(preview).toHaveAttribute('data-variant', id)
        await expect(preview).toHaveAttribute('data-renderer', 'webgl', { timeout: 30000 })
        const flat = await pixels()
        await toggle.click()
        await expect(preview).toHaveAttribute('data-spatial', '3d', { timeout: 30000 })
        const spatial = await pixels()
        expect([flat.error, spatial.error], id).toEqual([0, 0])
        const difference = flat.rgb.reduce((sum, n, i) => sum + Math.abs(n - spatial.rgb[i]!), 0) / flat.rgb.length
        expect(difference, id).toBeGreaterThan(10)
        await toggle.click()
        await expect(preview).not.toHaveAttribute('data-spatial', '3d')
      }
      await page.getByTestId('scene-variants-back').click()
    }
  })

  test('renders distinct 3D compositions that move and then hold on pause', async ({ page }) => {
    test.slow()
    await page.addInitScript(() => {
      localStorage.setItem('openfy-big-picture-style', 'scenes')
      localStorage.setItem('openfy-big-picture-scene-mode', 'single')
    })
    await page.goto('/settings/playback')
    const preview = page.getByTestId('scenes-studio-preview')
    const toggle = page.locator('label.scene-toggle', { has: page.getByTestId('scene-spatial-3d') })
    // Compare downsampled colours so a change in noise or antialiasing alone cannot pass.
    const pixels = () => preview.locator('canvas').evaluate(el => {
      const copy = document.createElement('canvas')
      copy.width = 48
      copy.height = 27
      const ctx = copy.getContext('2d')!
      ctx.drawImage(el as HTMLCanvasElement, 0, 0, copy.width, copy.height)
      return Array.from(ctx.getImageData(0, 0, copy.width, copy.height).data).filter((_, i) => i % 4 !== 3)
    })
    const distance = (a: number[], b: number[]) =>
      a.reduce((sum, n, i) => sum + Math.abs(n - b[i]!), 0) / a.length
    for (const name of ['aurora', 'nebula', 'prism', 'caustics']) {
      await page.getByTestId('scene-tile-' + name).click()
      await expect(preview).toHaveAttribute('data-scene', name)
      await expect(preview).toHaveAttribute('data-renderer', 'webgl', { timeout: 30000 })
      // The previous shader can stay on screen briefly while its replacement links.
      await expect.poll(() => preview.locator('canvas').evaluate(el => {
        const gl = (el as HTMLCanvasElement).getContext('webgl2')!
        const program = gl.getParameter(gl.CURRENT_PROGRAM) as WebGLProgram | null
        const target = program && gl.getUniformLocation(program, 'uSceneTo')
        return target && program ? gl.getUniform(program, target) : null
      }), { timeout: 30000 }).toBe(contract.scenes.indexOf(name))
      const flat = await pixels()
      await toggle.click()
      await expect(preview).toHaveAttribute('data-spatial', '3d', { timeout: 30000 })
      await expect(preview.locator('canvas')).toHaveCount(1)
      const spatial = await pixels()
      expect(distance(flat, spatial), name).toBeGreaterThan(10)
      await page.getByRole('button', { name: 'Reproducir vista previa' }).click()
      await expect.poll(async () => distance(spatial, await pixels()), { message: name }).toBeGreaterThan(.8)
      await page.getByRole('button', { name: 'Pausar vista previa' }).click()
      await expect(page.getByRole('button', { name: 'Reproducir vista previa' })).toBeVisible()
      await page.waitForTimeout(200)
      const paused = await pixels()
      await page.waitForTimeout(240)
      expect(distance(paused, await pixels()), name).toBe(0)
      await toggle.click()
      await expect(preview).toHaveAttribute('data-renderer', 'webgl', { timeout: 30000 })
      if (name in contract.navigation.variants) await page.getByTestId('scene-variants-back').click()
    }
  })

  test('recovers from a failed 3D allocation and retains a 3D still on context loss', async ({ page }) => {
    test.slow()
    await page.addInitScript(key => {
      localStorage.setItem('openfy-big-picture-style', 'scenes')
      localStorage.setItem(key, 'on')
    }, contract.spatial3D.storage)
    await page.goto('/settings/playback')
    const preview = page.getByTestId('scenes-studio-preview')
    const canvas = preview.locator('canvas')
    await expect(preview).toHaveAttribute('data-spatial', '3d', { timeout: 30000 })
    await page.getByTestId('scene-mode-single').click()
    // Fail the next allocation only. Nebula needs a texture for the volume.
    await canvas.evaluate(el => {
      const gl = (el as HTMLCanvasElement).getContext('webgl2')!
      Object.defineProperty(gl, 'createTexture', {
        configurable: true,
        value() {
          Reflect.deleteProperty(gl, 'createTexture')
          return null
        },
      })
    })
    await page.getByTestId('scene-tile-nebula').click()
    await expect(preview).toHaveAttribute('data-spatial', 'fallback')
    await expect.poll(() => canvas.evaluate(el => {
      const gl = (el as HTMLCanvasElement).getContext('webgl2')!
      const program = gl.getParameter(gl.CURRENT_PROGRAM) as WebGLProgram | null
      return !!program && !!gl.getUniformLocation(program, 'uBlendMode')
    }), { timeout: 30000 }).toBe(true)
    await expect(preview).toHaveAttribute('data-renderer', 'webgl')
    await expect(page.getByTestId('scene-spatial-3d')).toBeChecked()
    await page.getByTestId('scene-variants-back').click()
    await page.getByTestId('scene-tile-prism').click()
    await expect(preview).toHaveAttribute('data-spatial', '3d')
    await canvas.evaluate(el => (el as HTMLCanvasElement).getContext('webgl2')!.getExtension('WEBGL_lose_context')!.loseContext())
    await expect(preview).toHaveAttribute('data-renderer', 'css')
    await expect(preview.locator('.scenes-still img')).toHaveAttribute('src', '/scenes/3d-prism.webp')
  })

  test('compares the optional 3D eclipse in preview and playback and restores the original mix', async ({ page }) => {
    test.slow()
    await page.goto('/settings/playback')
    await page.getByTestId('big-picture-style').locator('[data-value="scenes"]').click()
    const preview = page.getByTestId('scenes-studio-preview')
    const toggle = page.getByTestId('scene-spatial-3d')
    await expect(toggle).not.toBeChecked()
    await page.getByTestId('scene-tile-horizon').click()
    await page.getByTestId('studio-preset-cosmic-eclipse').click()
    await expect(toggle).not.toBeChecked()
    await expect(preview).toHaveAttribute('data-renderer', 'webgl', { timeout: 30000 })
    const canvas = preview.locator('canvas')
    const still = () => canvas.evaluate(el => (el as HTMLCanvasElement).toDataURL())
    const before = await still()
    await page.locator('label.scene-toggle', { has: toggle }).click()
    await expect(preview).toHaveAttribute('data-spatial', '3d', { timeout: 30000 })
    await expect(canvas).toHaveCount(1)
    const after = await still()
    expect(after !== before).toBe(true)
    await expect(page.getByRole('button', { name: 'Reproducir vista previa' })).toBeVisible()
    await page.waitForTimeout(220)
    expect(await still() === after).toBe(true)
    await page.getByRole('button', { name: 'Reproducir vista previa' }).click()
    await expect.poll(async () => await still() !== after).toBe(true)
    await page.getByRole('button', { name: 'Pausar vista previa' }).click()
    await preview.scrollIntoViewIfNeeded()
    await page.screenshot({ path: 'output/big-picture-scenes/web-eclipse-3d-preview.png' })

    const dialog = await open(page, null)
    const scene = dialog.locator('.scenes')
    await expect(scene).toHaveAttribute('data-spatial', '3d', { timeout: 30000 })
    await seek(page, 12.45)
    await expect(scene.locator('.scenes-word.is-current')).toContainText('stars')
    await assertScenesClearance(dialog, { checkSeek: true })
    await page.screenshot({ path: 'output/big-picture-scenes/web-eclipse-3d.png' })
    const menu = await openPicker(page)
    const live = menu.getByTestId('popover-spatial-3d')
    await expect(live).toBeChecked()
    await menu.locator('label.scene-toggle', { has: page.getByTestId('popover-spatial-3d') }).click()
    await expect(scene).not.toHaveAttribute('data-spatial', '3d')
    await expect(scene).toHaveAttribute('data-renderer', 'webgl', { timeout: 30000 })
    await expect.poll(() => scene.locator('canvas').evaluate(el => {
      const gl = (el as HTMLCanvasElement).getContext('webgl2')!
      const program = gl.getParameter(gl.CURRENT_PROGRAM) as WebGLProgram | null
      return !!program && !!gl.getUniformLocation(program, 'uBlendMode')
    })).toBe(true)
    await expect(scene).toHaveAttribute('data-blend-scene', 'orbit')
    await menu.locator('label.scene-toggle', { has: page.getByTestId('popover-spatial-3d') }).click()
    await expect(scene).toHaveAttribute('data-spatial', '3d')
    await menu.getByTestId('scene-tile-caustics').click()
    await menu.getByTestId('popover-preset-crystal-ocean').click()
    await expect(live).toBeChecked()
    await expect(scene).toHaveAttribute('data-scene', 'caustics')
    await expect(scene).toHaveAttribute('data-spatial', '3d')
    await menu.getByTestId('popover-studio-reset').click()
    await expect(live).not.toBeChecked()
    expect(await page.evaluate(key => localStorage.getItem(key), contract.spatial3D.storage)).toBe('off')
  })

  test('controls variants, color, layout, typography, and custom harmony in the live picker', async ({ page }) => {
    test.slow()
    const dialog = await open(page, 'scenes')
    const scenes = dialog.locator('.scenes')
    await seek(page, 12.45)
    await expect(dialog.locator('.scenes-word.is-current')).toContainText('stars')

    // Apply Liquid Neon preset live from the Director popover and capture Color tab.
    let menu = await openPicker(page)
    await menu.getByTestId('scene-tile-prism').click()
    await menu.getByTestId('popover-preset-liquid-neon').click()
    await expect(dialog.locator('.scene-picker-label')).toHaveText('Neón Líquido')
    await expect(scenes).toHaveAttribute('data-scene', 'prism')
    await expect(scenes).toHaveAttribute('data-blend-mode', 'screen')
    await expect(scenes).toHaveAttribute('data-blend-scene', 'nebula')
    await expect(scenes).toHaveAttribute('data-layout', 'center')
    await expect(scenes).toHaveAttribute('data-typography', 'mono')
    await expect(scenes).toHaveAttribute('data-motion-style', 'kinetic')
    await menu.getByTestId('studio-tab-color').click()
    await page.waitForTimeout(800)
    await page.screenshot({ path: 'output/big-picture-scenes/web-scenes-studio-popover.png' })

    await page.keyboard.press('Escape')
    await expect(menu).toHaveCount(0)
    await expect(dialog).toBeVisible()
    await page.waitForTimeout(500)
    await page.screenshot({ path: 'output/big-picture-scenes/web-scenes-combo-neon.png' })

    // The curated Cinema Noir look is the only source of its second layer.
    menu = await openPicker(page)
    await menu.getByRole('radio', { name: 'Terciopelo' }).click()
    await expect(scenes).toHaveAttribute('data-blend-mode', 'none')
    await menu.getByTestId('popover-preset-cinema-noir').click()
    await menu.getByTestId('studio-tab-color').click()
    await menu.getByTestId('popover-color-mode-preset').click()
    await menu.getByTestId('popover-color-preset-crimson-velvet').click()
    await menu.getByTestId('studio-tab-style').click()
    await menu.getByTestId('popover-layout-cinema').click()
    await menu.getByTestId('popover-typography-serif').click()
    await page.keyboard.press('Escape')
    await expect(menu).toHaveCount(0)

    await expect(scenes).toHaveAttribute('data-scene', 'velvet')
    await expect(scenes).toHaveAttribute('data-blend-mode', 'duet')
    await expect(scenes).toHaveAttribute('data-blend-scene', 'contours')
    await expect(scenes).toHaveAttribute('data-layout', 'cinema')
    await expect(scenes).toHaveAttribute('data-typography', 'serif')
    await page.waitForTimeout(950)
    await wake(page)
    await assertScenesClearance(dialog, { checkSeek: true })
    await page.screenshot({ path: 'output/big-picture-scenes/web-scenes-layout-cinema-serif.png' })

    // Switch to custom color + triadic harmony + hue shift + poster layout and verify WCAG contrast >= 7.0.
    menu = await openPicker(page)
    await menu.getByTestId('studio-tab-color').click()
    await menu.getByTestId('popover-color-mode-custom').click()
    await menu.getByTestId('popover-custom-primary').fill('#ff2e93')
    await menu.getByTestId('popover-harmony-triadic').click()
    await menu.getByTestId('popover-hue-shift').fill('24')
    await menu.getByTestId('studio-tab-style').click()
    await menu.getByTestId('popover-layout-poster').click()
    await page.keyboard.press('Escape')
    await expect(menu).toHaveCount(0)

    await expect(scenes).toHaveAttribute('data-color-mode', 'custom')
    await expect(scenes).toHaveAttribute('data-layout', 'poster')
    await page.waitForTimeout(950)
    const contrast = await scenes.evaluate(el => {
      const parse = (prop: string) => (getComputedStyle(el).getPropertyValue(prop).match(/[\d.]+/g) || []).slice(0, 3).map(v => Number(v) / 255)
      const lum = (rgb: number[]) => {
        const lin = rgb.map(c => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4))
        return 0.2126 * lin[0]! + 0.7152 * lin[1]! + 0.0722 * lin[2]!
      }
      const l1 = lum(parse('--scenes-accent')), l2 = lum(parse('--scenes-deep'))
      return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05)
    })
    expect(contrast).toBeGreaterThanOrEqual(7.0)
    await page.screenshot({ path: 'output/big-picture-scenes/web-scenes-custom-color.png' })
  })

  test('keeps words strictly opacity-only under reduced motion even with elastic or kinetic motion styles', async ({ page }) => {
    await page.emulateMedia({ reducedMotion: 'reduce' })
    await page.addInitScript(() => localStorage.setItem('openfy-scenes-motion-style', 'kinetic'))
    const dialog = await open(page, 'scenes')
    const scenes = dialog.locator('.scenes')
    await expect(scenes).toHaveAttribute('data-reduced-motion', 'true')
    await expect(scenes).toHaveAttribute('data-motion-style', 'kinetic')
    await seek(page, 4.05)
    await expect(dialog.locator('.scenes-word.is-current')).toHaveAttribute('data-line', '4')
    const kineticMoving = await dialog.locator('.scenes-word').evaluateAll(words => words.some(word =>
      word.getAnimations().some(animation => JSON.stringify((animation.effect as KeyframeEffect | null)?.getKeyframes() ?? []).match(/transform|translate|scale|filter/))))
    expect(kineticMoving).toBe(false)

    const menu = await openPicker(page)
    await menu.getByTestId('studio-tab-style').click()
    await menu.getByTestId('popover-motion-style-elastic').click()
    await page.keyboard.press('Escape')
    await expect(scenes).toHaveAttribute('data-motion-style', 'elastic')
    await seek(page, 6.05)
    await expect(dialog.locator('.scenes-word.is-current')).toHaveAttribute('data-line', '6')
    const elasticMoving = await dialog.locator('.scenes-word').evaluateAll(words => words.some(word =>
      word.getAnimations().some(animation => JSON.stringify((animation.effect as KeyframeEffect | null)?.getKeyframes() ?? []).match(/transform|translate|scale|filter/))))
    expect(elasticMoving).toBe(false)
  })

  test('configures header now-playing styles, scrubs via top progress bar, and toggles idle visibility', async ({ page }) => {
    test.slow()
    await page.addInitScript(() => localStorage.setItem('openfy-transparency', 'on'))
    const dialog = await open(page, 'scenes')
    const track = dialog.locator('.scenes-header-track')
    const content = dialog.locator('.immersive-content')
    await seek(page, 12.45)
    await expect(dialog.locator('.scenes-word.is-current')).toContainText('stars')
    await expect(track).toHaveAttribute('data-hud-style', 'glass')
    await expect(content).toHaveAttribute('data-hud-style', 'glass')
    await expect(track).toHaveCSS('backdrop-filter', /blur\(/)
    await expect(track).toHaveCSS('background-image', /radial-gradient/)
    const primary = await dialog.locator('.scenes').evaluate(el => getComputedStyle(el).getPropertyValue('--scenes-primary'))
    expect(primary).toMatch(/rgb\(/)
    await expect(track).toHaveCSS('--scenes-primary', primary)
    await page.screenshot({ path: 'output/big-picture-scenes/web-scenes-hud-glass.png' })

    // Scrub directly via the integrated top progress bar.
    await wake(page)
    await track.locator('.scenes-header-progress-input').fill('13.45')
    await expect(dialog.locator('.scenes-word.is-current')).toContainText('fuego')
    await track.locator('.scenes-header-progress-input').fill('12.45')
    await expect(dialog.locator('.scenes-word.is-current')).toContainText('stars')

    // Switch to Floating (containerless) style from the Director popover.
    let menu = await openPicker(page)
    await menu.getByTestId('studio-tab-style').click()
    await menu.getByTestId('popover-hud-style-floating').click()
    await page.keyboard.press('Escape')
    await expect(menu).toHaveCount(0)
    await expect(track).toHaveAttribute('data-hud-style', 'floating')
    await expectBareHud(track)
    await wake(page)
    await assertScenesClearance(dialog, { checkSeek: true })
    await page.waitForTimeout(350)
    await page.screenshot({ path: 'output/big-picture-scenes/web-scenes-hud-floating.png' })

    // Minimal keeps the same bare surface with the title and artist on one line.
    menu = await openPicker(page)
    await menu.getByTestId('studio-tab-style').click()
    await menu.getByTestId('popover-hud-style-minimal').click()
    await page.keyboard.press('Escape')
    await expect(menu).toHaveCount(0)
    await expect(track).toHaveAttribute('data-hud-style', 'minimal')
    await expectBareHud(track)
    await expect(track.locator('.scenes-mini-cover')).toHaveCSS('width', '26px')
    await expect(track.locator('.scenes-header-track-copy')).toHaveCSS('display', 'flex')
    await expect(track.locator('.scenes-header-heart')).toBeVisible()
    await track.locator('.scenes-header-progress-input').fill('13.45')
    await expect(dialog.locator('.scenes-word.is-current')).toContainText('fuego')
    const minimalBox = (await track.boundingBox())!
    expect(minimalBox.height).toBeLessThanOrEqual(52)
    await wake(page)
    await assertScenesClearance(dialog, { checkSeek: true })
    await page.waitForTimeout(350)
    await page.screenshot({ path: 'output/big-picture-scenes/web-scenes-hud-minimal.png' })

    // Toggle "Visible en reposo" OFF and confirm the top controls hide when idle.
    menu = await openPicker(page)
    await menu.getByTestId('studio-tab-style').click()
    const idleToggle = menu.getByTestId('popover-hud-idle')
    await expect(idleToggle).toBeChecked()
    await menu.locator('label.scene-toggle', { has: page.getByTestId('popover-hud-idle') }).click()
    await expect(idleToggle).not.toBeChecked()
    expect(await page.evaluate(() => localStorage.getItem('openfy-scenes-hud-idle'))).toBe('off')
    await page.keyboard.press('Escape')
    await expect(menu).toHaveCount(0)
    await wake(page)
    await expect(dialog).toHaveAttribute('data-controls', 'compact', { timeout: 8000 })
    await page.waitForTimeout(450)
    const hiddenInIdle = await track.evaluate(el => {
      const style = getComputedStyle(el)
      return style.visibility === 'hidden' || Number(style.opacity) < 0.05
    })
    expect(hiddenInIdle).toBe(true)

    // Verify Settings UI reflects and persists HUD style + idle visibility across reload.
    await page.goto('/settings/playback')
    await page.getByTestId('studio-tab-style').click()
    await expect(page.getByTestId('scene-hud-style-minimal')).toHaveAttribute('aria-checked', 'true')
    await expect(page.getByTestId('scenes-hud-in-idle')).not.toBeChecked()
    const hud = page.locator('.scenes-studio-preview-hud')
    await expect(hud).toHaveAttribute('data-hud-style', 'minimal')
    await expectBareHud(hud)
    await page.getByTestId('scene-hud-style-glass').click()
    await expect(hud).toHaveCSS('backdrop-filter', /blur\(/)
    await expect(hud).toHaveCSS('--scenes-primary', /rgb\(/)

    await page.getByTestId('scene-hud-style-floating').click()
    await page.locator('label.scene-toggle', { has: page.getByTestId('scenes-hud-in-idle') }).click()
    await page.reload()
    await page.getByTestId('studio-tab-style').click()
    await expect(page.getByTestId('scene-hud-style-floating')).toHaveAttribute('aria-checked', 'true')
    await expect(page.getByTestId('scenes-hud-in-idle')).toBeChecked()
    await expect(page.locator('.scenes-studio-preview-hud')).toHaveAttribute('data-hud-style', 'floating')
    await expectBareHud(hud)
    expect(await page.evaluate(() => localStorage.getItem('openfy-scenes-hud-style'))).toBe('floating')
    expect(await page.evaluate(() => localStorage.getItem('openfy-scenes-hud-idle'))).toBe('on')
  })
})


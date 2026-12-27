import { test, expect, type Page } from '@playwright/test'
import { mkdir, mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve, sep } from 'node:path'
import sharp from 'sharp'
import { generateAudio } from '../helpers/audio'
import { importButton } from '../helpers/ui'
import type { Library, Track } from '../../shared/types/music'
import { mixArrange } from '../../shared/utils/mix-scene'

test.use({ serviceWorkers: 'block', trace: 'off' })
let directory: string
let tracks: Track[] = []
const titles = ['Cruce primera', 'Cruce siguiente']
const output = 'output/cruce-port/qa-web'

test.beforeAll(async ({ request }) => {
  directory = await mkdtemp(join(tmpdir(), 'openfy-cruce-e2e-'))
  tracks = []
  for (const [i, title] of titles.entries()) {
    const artwork = join(directory, `cover-${i}.jpg`)
    await sharp({ create: { width: 600, height: 600, channels: 3, background: i ? '#944e69' : '#3b7481' } }).jpeg().toFile(artwork)
    const filename = `${title}.m4a`, path = join(directory, filename)
    generateAudio(path, { duration: 20, format: 'aac', artwork, frequency: 300 + i * 80 })
    expect((await request.post(`/api/imports?filename=${encodeURIComponent(filename)}`, { data: await readFile(path), headers: { 'Content-Type': 'application/octet-stream' } })).status()).toBe(202)
    await expect.poll(async () => ((await (await request.get('/api/library')).json()) as Library).tracks.some(t => t.title === title)).toBe(true)
    tracks.push(((await (await request.get('/api/library')).json()) as Library).tracks.find(t => t.title === title)!)
  }
})
test.afterAll(async () => {
  expect(resolve(directory).startsWith(resolve(tmpdir()) + sep)).toBe(true)
  await rm(directory, { recursive: true, force: true })
})

async function open(page: Page, mode: 'crossfade' | 'automix' = 'crossfade', crossfadeSeconds = 6) {
  await page.route('**/api/library', async route => {
    const response = await route.fetch()
    const body = await response.json() as Library
    await route.fulfill({ response, json: { ...body, tracks: body.tracks.map(t => ({ ...t, mixAnalysis: null })) } })
  })
  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  await page.evaluate(async ({ tracks, mode, crossfadeSeconds }) => {
    const db = await new Promise<IDBDatabase>((resolve, reject) => {
      const req = indexedDB.open('openfy'); req.onsuccess = () => resolve(req.result); req.onerror = () => reject(req.error)
    })
    const queue = tracks.map((track, i) => ({ source: 'local', trackId: track.id, queueId: `cruce-${i}` }))
    const tx = db.transaction('snapshots', 'readwrite')
    tx.objectStore('snapshots').put({ key: 'playback', value: { version: 3, queue, originalOrder: queue.map(e => e.queueId), index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false } })
    tx.objectStore('snapshots').put({ key: 'audio-effects', value: { equalizer: { enabled: false, presetId: 'flat', bands: new Array(10).fill(0), preamp: 0 }, customPresets: [], normalize: false, transitionMode: mode, crossfadeSeconds, smartDuration: false } })
    await new Promise<void>((resolve, reject) => { tx.oncomplete = () => resolve(); tx.onerror = () => reject(tx.error) }); db.close()
  }, { tracks, mode, crossfadeSeconds })
  await page.reload()
  await page.getByRole('button', { name: 'Abrir reproductor ampliado', exact: true }).click()
  const dialog = page.getByRole('dialog', { name: 'Reproductor ampliado' })
  await dialog.getByRole('button', { name: 'Reproducir en reproductor ampliado' }).click()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => !a.paused && a.currentTime > 0)).toBe(true)
  return dialog
}
async function start(page: Page, position = 13) {
  await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement, value) => { a.currentTime = value }, position)
  await expect(page.locator('.mix-cross-scene')).toBeVisible({ timeout: 15000 })
}
async function countdown(page: Page, seconds: number) {
  await page.waitForFunction(limit => {
    const text = document.querySelector('.mix-cross-figure')?.textContent || ''
    return parseFloat(text.replace(',', '.')) <= limit
  }, seconds, { timeout: 10000, polling: 'raf' })
}

test('Crossfade shows, lands and retains the new song', async ({ page }, info) => {
  if (info.project.name === 'chromium') await page.setViewportSize({ width: 1920, height: 1080 })
  const dialog = await open(page)
  await start(page)
  const desktop = info.project.name === 'chromium'
  if (desktop) await page.screenshot({ path: `${output}/web-crossfade-enter.png` })
  await expect(page.locator('.mix-cross-label')).toHaveText('CROSSFADE')
  await expect(page.locator('.mix-cross-figure')).toHaveText(/^\d+[.,]\d s$/)
  await countdown(page, 4.8)
  const out = page.locator('.mix-cross-cover-out'), incoming = page.locator('.mix-cross-cover-in'), bridge = page.locator('.mix-cross-bridge')
  await expect(out).toBeVisible(); await expect(incoming).toBeVisible(); await expect(bridge).toBeVisible()
  await expect(page.locator('.next-card')).toHaveCount(0)
  if (!desktop) {
    const a = (await out.boundingBox())!, b = (await incoming.boundingBox())!, c = (await bridge.boundingBox())!
    expect(a.x + a.width).toBeLessThan(b.x)
    expect(c.y).toBeGreaterThan(a.y + a.height)
    await expect(dialog.getByRole('button', { name: 'Pausar en reproductor ampliado' })).toBeVisible()
  }
  await page.screenshot({ path: `${output}/${desktop ? 'web-crossfade-pair' : 'web-portrait-pair'}.png` })
  await page.waitForFunction(() => {
    const bridge = document.querySelector('.mix-cross-bridge')
    return !bridge || Number(getComputedStyle(bridge).opacity) === 0
  }, undefined, { timeout: 10000, polling: 'raf' })
  await page.screenshot({ path: `${output}/${desktop ? 'web-crossfade-landing' : 'web-portrait-landing'}.png` })
  await expect(page.locator('.mix-cross-scene')).toHaveCount(0, { timeout: 10000 })
  await expect(dialog).toContainText(titles[1]!)
  if (desktop) await page.screenshot({ path: `${output}/web-crossfade-done.png` })
})

test('late crossfade under 1.5 seconds shows both covers and lands on the incoming track', async ({ page }) => {
  const dialog = await open(page, 'crossfade', 2)
  // Seek late so the scheduled mix is shorter than the old 1.5 s threshold.
  await start(page, 18.65)
  await expect(page.locator('.mix-cross-cover-out')).toBeVisible()
  await expect(page.locator('.mix-cross-cover-in')).toBeVisible()
  await expect(page.locator('.mix-cross-scene')).toHaveCount(0)
  await expect(dialog).toContainText(titles[1]!)
})

test('pausing aborts the scene and restores the player', async ({ page }) => {
  const dialog = await open(page)
  await start(page)
  await page.mouse.move(100, 100)
  await dialog.getByRole('button', { name: 'Pausar en reproductor ampliado' }).click()
  await expect(page.locator('.mix-cross-scene')).toHaveCount(0)
  await expect(dialog.getByRole('button', { name: 'Reproducir en reproductor ampliado' })).toBeVisible()
  await expect(dialog.locator('.immersive-artwork')).toBeVisible()
})

test('reduced motion suppresses the scene while the mix completes', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' })
  const dialog = await open(page)
  await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => { a.currentTime = 13 })
  await expect.poll(() => page.getByTestId('audio-engine-standby').evaluate((a: HTMLAudioElement) => !a.paused), { timeout: 15000 }).toBe(true)
  await expect(page.locator('.mix-cross-scene')).toHaveCount(0)
  await expect(dialog).toContainText(titles[1]!, { timeout: 15000 })
  await expect.poll(() => page.evaluate(() => (globalThis as Record<string, () => { mixActive: boolean }>).__openfyAudioGraph().mixActive), { timeout: 15000 }).toBe(false)
  await expect(page.locator('.mix-cross-scene')).toHaveCount(0)
})

test('AutoMix without BPM identifies the automatic mix', async ({ page }) => {
  await open(page, 'automix')
  await start(page)
  await expect(page.locator('.mix-cross-label')).toHaveText('AUTOMIX')
  await expect(page.locator('.mix-cross-note')).toHaveText('Mezcla automática')
})

for (const layout of ['pair', 'diagonal', 'stacked'] as const) {
  test(`layout ${layout} follows the measured scene`, async ({ page }, info) => {
    const portrait = info.project.name === 'mobile-webkit'
    const androidSize = portrait && process.env.OPENFY_CRUCE_ANDROID_SIZE === '1'
    await page.setViewportSize(portrait ? (androidSize ? { width: 412, height: 915 } : { width: 390, height: 844 }) : { width: 1920, height: 1080 })
    await page.addInitScript(value => {
      if (!sessionStorage.getItem('cruce-layout-set')) {
        localStorage.setItem('openfy-mix-layout', value)
        localStorage.setItem('openfy-immersive-lyrics', 'off')
        sessionStorage.setItem('cruce-layout-set', '1')
      }
    }, layout)
    const dialog = await open(page, 'crossfade', 10)
    await start(page, 9)
    const scene = page.locator('.mix-cross-scene')
    await expect(scene).toHaveAttribute('data-mix-layout', layout)
    await expect(scene.locator('.mix-cross-caption-role')).toHaveCount(layout === 'diagonal' ? 2 : 0)
    if (layout === 'diagonal') await expect(scene.locator('.mix-cross-caption-role')).toHaveText(['Sale', 'Entra'])
    const target = 'output/cruce-modes/web'
    await mkdir(target, { recursive: true })
    const view = portrait ? (androidSize ? 'android-viewport' : 'iphone') : 'big-picture'
    if (layout === 'diagonal') {
      await countdown(page, 7)
      await expect(scene).toHaveAttribute('data-incoming-front', 'false')
      if (process.env.OPENFY_CRUCE_CAPTURE === '1') await page.screenshot({ path: `${target}/web-${layout}-${view}-30.png` })
    }
    await countdown(page, 5)
    if (process.env.OPENFY_CRUCE_CAPTURE === '1') await page.screenshot({ path: `${target}/web-${layout}-${view}.png` })
    if (layout === 'diagonal') {
      await countdown(page, 3)
      await expect(scene).toHaveAttribute('data-incoming-front', 'true')
      if (process.env.OPENFY_CRUCE_CAPTURE === '1') await page.screenshot({ path: `${target}/web-${layout}-${view}-70.png` })
    }
    const geometry = await scene.evaluate((el, portrait) => {
      const stage = el.parentElement!
      const sr = stage.getBoundingClientRect()
      const content = stage.querySelector('.immersive-content')!
      const header = content.querySelector(':scope > header')?.getBoundingClientRect()
      const dock = (content.querySelector('.immersive-seek') || content.querySelector('.immersive-transport')) as HTMLElement | null
      const dockRect = dock?.getBoundingClientRect()
      const translate = dock ? new DOMMatrixReadOnly(getComputedStyle(dock).transform).m42 : 0
      const top = header ? header.bottom - sr.top : 0
      const idle = el.closest('dialog')?.classList.contains('is-idle') && el.closest('dialog')?.classList.contains('big-picture')
      const bottom = idle ? innerHeight - 24 : dockRect ? dockRect.top - (portrait ? sr.top : 0) - translate : innerHeight - 24
      const box = (selector: string) => {
        const r = el.querySelector(selector)!.getBoundingClientRect()
        return { x: r.left - (portrait ? sr.left : 0), y: r.top - (portrait ? sr.top : 0), width: r.width, height: r.height }
      }
      const width = portrait ? stage.clientWidth : innerWidth
      return { stage: { x: 0, y: top, width, height: Math.max(120, bottom - top) }, width,
        left: box('.mix-cross-caption-out'), right: box('.mix-cross-caption-in'), bridge: box('.mix-cross-bridge'), out: box('.mix-cross-cover-out'), incoming: box('.mix-cross-cover-in') }
    }, portrait)
    const arranged = mixArrange(layout, portrait, geometry.stage, geometry.width)
    for (const [actual, expected] of [[geometry.left, arranged.leftCaption], [geometry.right, arranged.rightCaption], [geometry.bridge, arranged.bridge]] as const) {
      const inset = actual === geometry.bridge && !portrait && layout === 'pair' ? 12 : 0
      expect(Math.abs(actual.x - expected.x - inset)).toBeLessThanOrEqual(2)
      expect(Math.abs(actual.y - expected.y)).toBeLessThanOrEqual(2)
      expect(Math.abs(actual.width - expected.width + 2 * inset)).toBeLessThanOrEqual(2)
      expect(Math.abs(actual.height - expected.height)).toBeLessThanOrEqual(2)
    }
    for (const [actual, expected] of [[geometry.out, arranged.left], [geometry.incoming, arranged.right]] as const) {
      expect(Math.abs(actual.x + actual.width / 2 - expected.x - expected.width / 2)).toBeLessThanOrEqual(2)
      expect(Math.abs(actual.y + actual.height / 2 - expected.y - expected.height / 2)).toBeLessThanOrEqual(2)
      expect(actual.width).toBeGreaterThanOrEqual(expected.width * 0.87)
      expect(actual.width).toBeLessThanOrEqual(expected.width * 1.05)
    }
    const transport = await dialog.locator('.immersive-transport').boundingBox()
    const compact = await dialog.getAttribute('data-controls') === 'compact'
    for (const selector of ['.mix-cross-caption-out', '.mix-cross-caption-in', '.mix-cross-bridge']) {
      const box = await scene.locator(selector).boundingBox()
      if (box && transport && !compact) expect(box.y + box.height).toBeLessThanOrEqual(transport.y + 2)
    }
  })
}

test('mix layout appears in Reproducción y apariencia', async ({ page }) => {
  await page.goto('/settings/playback')
  await expect(page.getByTestId('mix-layout')).toHaveAccessibleName('Diseño de la mezcla')
})

test('mix layout setting persists and unknown values fall back to pair', async ({ page }) => {
  await page.goto('/settings/playback')
  const group = page.getByTestId('mix-layout')
  await expect(group).toHaveAccessibleName('Diseño de la mezcla')
  await group.locator('[data-value="stacked"]').click()
  await expect.poll(() => page.evaluate(() => localStorage.getItem('openfy-mix-layout'))).toBe('stacked')
  await page.reload()
  await expect(group.locator('[data-value="stacked"]')).toHaveAttribute('aria-checked', 'true')
  await page.evaluate(() => localStorage.setItem('openfy-mix-layout', 'unknown'))
  await page.reload()
  await expect(group.locator('[data-value="pair"]')).toHaveAttribute('aria-checked', 'true')
})

import { test, expect, type Page } from '@playwright/test'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve, sep } from 'node:path'
import sharp from 'sharp'
import { generateAudio } from '../helpers/audio'
import { importButton } from '../helpers/ui'
import type { Library, Track } from '../../shared/types/music'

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

async function open(page: Page, mode: 'crossfade' | 'automix' = 'crossfade') {
  await page.route('**/api/library', async route => {
    const response = await route.fetch()
    const body = await response.json() as Library
    await route.fulfill({ response, json: { ...body, tracks: body.tracks.map(t => ({ ...t, mixAnalysis: null })) } })
  })
  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  await page.evaluate(async ({ tracks, mode }) => {
    const db = await new Promise<IDBDatabase>((resolve, reject) => {
      const req = indexedDB.open('openfy'); req.onsuccess = () => resolve(req.result); req.onerror = () => reject(req.error)
    })
    const queue = tracks.map((track, i) => ({ source: 'local', trackId: track.id, queueId: `cruce-${i}` }))
    const tx = db.transaction('snapshots', 'readwrite')
    tx.objectStore('snapshots').put({ key: 'playback', value: { version: 3, queue, originalOrder: queue.map(e => e.queueId), index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false } })
    tx.objectStore('snapshots').put({ key: 'audio-effects', value: { equalizer: { enabled: false, presetId: 'flat', bands: new Array(10).fill(0), preamp: 0 }, customPresets: [], normalize: false, transitionMode: mode, crossfadeSeconds: 6, smartDuration: false } })
    await new Promise<void>((resolve, reject) => { tx.oncomplete = () => resolve(); tx.onerror = () => reject(tx.error) }); db.close()
  }, { tracks, mode })
  await page.reload()
  await page.getByRole('button', { name: 'Abrir reproductor ampliado', exact: true }).click()
  const dialog = page.getByRole('dialog', { name: 'Reproductor ampliado' })
  await dialog.getByRole('button', { name: 'Reproducir en reproductor ampliado' }).click()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => !a.paused && a.currentTime > 0)).toBe(true)
  return dialog
}
async function start(page: Page) {
  await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => { a.currentTime = 13 })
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

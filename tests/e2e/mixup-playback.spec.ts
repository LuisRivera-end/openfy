import { test, expect, type Page, type TestInfo } from '@playwright/test'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve, sep } from 'node:path'
import { generateAudio } from '../helpers/audio'
import { importButton, isPhone } from '../helpers/ui'
import type { Library, PlaybackSnapshotV3, Track } from '../../shared/types/music'

test.use({ serviceWorkers: 'block' })

let directory: string
let tracks: Track[] = []
const titles = ['Mezcla uno', 'Mezcla dos', 'Mezcla tres']

test.beforeAll(async ({ request }) => {
  directory = await mkdtemp(join(tmpdir(), 'openfy-mixup-e2e-'))
  tracks = []
  for (const [i, title] of titles.entries()) {
    const filename = `${title}.m4a`
    const filePath = join(directory, filename)
    generateAudio(filePath, { duration: 20, format: 'aac', frequency: 260 + i * 70 })
    const res = await request.post(`/api/imports?filename=${encodeURIComponent(filename)}`, {
      data: await readFile(filePath),
      headers: { 'Content-Type': 'application/octet-stream' },
    })
    expect(res.status()).toBe(202)
    await expect.poll(async () => ((await (await request.get('/api/library')).json()) as Library).tracks.some(t => t.title === title)).toBe(true)
    const lib = (await (await request.get('/api/library')).json()) as Library
    tracks.push(lib.tracks.find(t => t.title === title)!)
  }
})

test.afterAll(async () => {
  if (!directory) return
  expect(resolve(directory).startsWith(resolve(tmpdir()) + sep)).toBe(true)
  await rm(directory, { recursive: true, force: true })
})

async function seed(page: Page, entries: Record<string, unknown>) {
  await page.evaluate(async data => {
    const db = await new Promise<IDBDatabase>((resolve, reject) => {
      const req = indexedDB.open('openfy')
      req.onsuccess = () => resolve(req.result)
      req.onerror = () => reject(req.error)
    })
    const tx = db.transaction('snapshots', 'readwrite')
    for (const [key, value] of Object.entries(data)) tx.objectStore('snapshots').put({ key, value })
    await new Promise<void>((resolve, reject) => {
      tx.oncomplete = () => resolve()
      tx.onerror = () => reject(tx.error)
    })
    db.close()
  }, entries)
}

const stored = <T>(page: Page, key: string) => page.evaluate(k => new Promise<T | undefined>((resolve, reject) => {
  const req = indexedDB.open('openfy')
  req.onerror = () => reject(req.error)
  req.onsuccess = () => {
    const db = req.result
    const get = db.transaction('snapshots').objectStore('snapshots').get(k)
    get.onsuccess = () => { resolve(get.result?.value); db.close() }
    get.onerror = () => reject(get.error)
  }
}), key)

const playbackEvents = (page: Page) => page.evaluate(() => new Promise<{ type: string; detail?: string }[]>((resolve, reject) => {
  const req = indexedDB.open('openfy')
  req.onerror = () => reject(req.error)
  req.onsuccess = () => {
    const get = req.result.transaction('events').objectStore('events').getAll()
    get.onsuccess = () => { resolve(get.result); req.result.close() }
    get.onerror = () => reject(get.error)
  }
}))

async function shuffleControl(page: Page, info: TestInfo) {
  if (!isPhone(info)) return page.locator('.player-bar').getByRole('button', { name: /^Aleatorio:/ })
  const dialog = page.getByRole('dialog', { name: 'Reproductor ampliado' })
  if (!(await dialog.isVisible())) await page.getByRole('button', { name: 'Abrir reproductor ampliado', exact: true }).click()
  return dialog.getByRole('button', { name: /^Aleatorio:/ })
}

test('cycles 3-state shuffle (off -> shuffle -> smart -> off) and persists across reload', async ({ page }, info) => {
  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  const queue = tracks.map((track, i) => ({ source: 'local', trackId: track.id, queueId: `mix-shuffle-${i}` }))
  await seed(page, {
    playback: { version: 3, queue, originalOrder: queue.map(item => item.queueId), index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false },
  })
  await page.reload()

  const button = await shuffleControl(page, info)
  await expect(button).toHaveAttribute('data-shuffle-mode', 'off')
  await expect(button).toHaveAttribute('aria-pressed', 'false')
  await expect(button).toHaveAttribute('aria-label', 'Aleatorio: Desactivado')
  await expect(button.locator('svg')).toHaveAttribute('data-icon', 'shuffle')

  await button.click()
  await expect(button).toHaveAttribute('data-shuffle-mode', 'shuffle')
  await expect(button).toHaveAttribute('aria-pressed', 'true')
  await expect(button).toHaveAttribute('aria-label', 'Aleatorio: Activado')
  await expect(button.locator('svg')).toHaveAttribute('data-icon', 'shuffle')

  await button.click()
  await expect(button).toHaveAttribute('data-shuffle-mode', 'smart')
  await expect(button).toHaveAttribute('aria-pressed', 'true')
  await expect(button).toHaveAttribute('aria-label', 'Aleatorio: Inteligente')
  await expect(button.locator('svg')).toHaveAttribute('data-icon', 'shuffleSmart')

  await expect.poll(async () => {
    const snap = await stored<PlaybackSnapshotV3>(page, 'playback')
    return snap ? { shuffle: snap.shuffle, shuffleMode: snap.shuffleMode } : null
  }).toEqual({ shuffle: true, shuffleMode: 'smart' })

  await page.reload()
  const reloadedButton = await shuffleControl(page, info)
  await expect(reloadedButton).toHaveAttribute('data-shuffle-mode', 'smart')
  await expect(reloadedButton).toHaveAttribute('aria-pressed', 'true')
  await expect(reloadedButton).toHaveAttribute('aria-label', 'Aleatorio: Inteligente')
  await expect(reloadedButton.locator('svg')).toHaveAttribute('data-icon', 'shuffleSmart')

  await reloadedButton.click()
  await expect(reloadedButton).toHaveAttribute('data-shuffle-mode', 'off')
  await expect(reloadedButton).toHaveAttribute('aria-pressed', 'false')
  await expect(reloadedButton).toHaveAttribute('aria-label', 'Aleatorio: Desactivado')
  await expect.poll(async () => (await stored<PlaybackSnapshotV3>(page, 'playback'))?.shuffleMode).toBe('off')
})

test('configures Transitions & Mixing in /settings/transitions, updates Hub summary, and persists', async ({ page }) => {
  await page.goto('/settings')
  const row = page.locator('.settings-category-row', { hasText: 'Transiciones y mezclas' })
  await expect(row).toBeVisible()
  await expect(row.locator('.settings-category-summary')).toHaveText('Desactivado')
  await expect(row.locator('.settings-category-summary')).not.toHaveClass(/is-accent/)

  await row.click()
  await expect(page).toHaveURL(/\/settings\/transitions$/)
  await expect(page.getByRole('heading', { level: 1, name: 'Transiciones y mezclas', exact: true })).toBeVisible()

  const section = page.locator('#transiciones')
  await expect(section).toBeVisible()
  const modeGroup = section.locator('#transitions-mode')
  const smartSwitch = section.getByRole('switch', { name: 'Duración inteligente' })
  const durationSlider = section.locator('#transitions-duration')
  const readout = section.locator('.duration-value')

  await expect(modeGroup.locator('[data-value="off"]')).toHaveAttribute('aria-checked', 'true')
  await expect(smartSwitch).toBeChecked()
  await expect(smartSwitch).toBeDisabled()
  await expect(durationSlider).toBeDisabled()
  await expect(readout).toHaveText('6 s')
  await expect(section.locator('.transitions-hint')).toHaveCount(0)

  await modeGroup.locator('[data-value="crossfade"]').click()
  await expect(smartSwitch).toBeEnabled()
  await expect(smartSwitch).toBeChecked()
  await expect(durationSlider).toBeDisabled()
  await expect(readout).toHaveText('Automática')

  await page.locator('.settings-detail-bar .detail-back').click()
  await expect(page).toHaveURL(/\/settings$/)
  await expect(row.locator('.settings-category-summary')).toHaveText('Crossfade · Auto')
  await expect(row.locator('.settings-category-summary')).toHaveClass(/is-accent/)

  await row.click()
  await smartSwitch.click()
  await expect(smartSwitch).not.toBeChecked()
  await expect(durationSlider).toBeEnabled()
  await expect(readout).toHaveText('6 s')

  await durationSlider.evaluate((el: HTMLInputElement) => {
    el.value = '8.5'
    el.dispatchEvent(new Event('input', { bubbles: true }))
  })
  await expect(readout).toHaveText('8.5 s')
  await durationSlider.dblclick()
  await expect(durationSlider).toHaveValue('6')
  await expect(readout).toHaveText('6 s')

  await modeGroup.locator('[data-value="automix"]').click()
  await expect(section.locator('.transitions-hint')).toBeVisible()
  await expect.poll(async () => {
    const effects = await stored<{ transitionMode: string; crossfadeSeconds: number; smartDuration: boolean }>(page, 'audio-effects')
    return effects ? { mode: effects.transitionMode, seconds: effects.crossfadeSeconds, smart: effects.smartDuration } : null
  }).toEqual({ mode: 'automix', seconds: 6, smart: false })

  await page.reload()
  await expect(modeGroup.locator('[data-value="automix"]')).toHaveAttribute('aria-checked', 'true')
  await expect(smartSwitch).not.toBeChecked()
  await expect(durationSlider).toHaveValue('6')
  await expect(section.locator('.transitions-hint')).toBeVisible()

  await smartSwitch.click()
  await expect(smartSwitch).toBeChecked()
  await expect(readout).toHaveText('Automática')
  await expect.poll(async () => (await stored<{ smartDuration: boolean }>(page, 'audio-effects'))?.smartDuration).toBe(true)

  await page.locator('.settings-detail-bar .detail-back').click()
  await expect(row.locator('.settings-category-summary')).toHaveText('AutoMix · Auto')
  await expect(row.locator('.settings-category-summary')).toHaveClass(/is-accent/)

  await page.reload()
  await expect(row.locator('.settings-category-summary')).toHaveText('AutoMix · Auto')
})

test('executes AutoMix/crossfade transition cleanly across dual decks without errors', async ({ page }) => {
  const pageErrors: string[] = []
  const consoleErrors: string[] = []
  page.on('pageerror', err => pageErrors.push(err.message))
  page.on('console', msg => { if (msg.type() === 'error') consoleErrors.push(msg.text()) })

  await page.route('**/api/library', async route => {
    const response = await route.fetch()
    const body = await response.json() as Library
    await route.fulfill({
      response,
      json: {
        ...body,
        tracks: body.tracks.map(t => {
          if (t.id === tracks[0]!.id) {
            return { ...t, mixAnalysis: { bpm: 120, beatOffsetMs: 0, camelot: '8A', outroStartMs: 14000, analyzedAt: 1 } }
          }
          if (t.id === tracks[1]!.id) {
            return { ...t, mixAnalysis: { bpm: 122, beatOffsetMs: 0, camelot: '8A', introEndMs: 0, analyzedAt: 1 } }
          }
          return t
        }),
      },
    })
  })

  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  const queue = tracks.slice(0, 2).map((track, i) => ({ source: 'local', trackId: track.id, queueId: `mix-play-${i}` }))
  await seed(page, {
    'audio-effects': {
      equalizer: { enabled: false, presetId: 'flat', bands: new Array(10).fill(0), preamp: 0 },
      customPresets: [],
      normalize: false,
      transitionMode: 'automix',
      crossfadeSeconds: 4,
      smartDuration: false,
    },
    playback: { version: 3, queue, originalOrder: queue.map(item => item.queueId), index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false },
  })
  await page.reload()

  await expect(page.getByTestId('audio-engine')).toHaveJSProperty('paused', true)
  await page.getByRole('button', { name: 'Reproducir', exact: true }).first().click()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => !a.paused && a.currentTime > 0)).toBe(true)

  // Seek just ahead of outgoingStartSec (14 s) so preload finishes and crossfade triggers naturally.
  await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => {
    a.currentTime = 9
  })
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => a.currentTime)).toBeGreaterThanOrEqual(9)

  await expect(page.getByRole('button', { name: 'Abrir reproductor ampliado' })).toContainText(titles[1]!, { timeout: 15000 })
  await expect(page.getByTestId('audio-engine')).toHaveJSProperty('paused', false)
  await expect(page.getByTestId('audio-engine-standby')).toBeAttached()

  const webAudio = await page.evaluate(() => typeof AudioContext !== 'undefined')
  if (webAudio) {
    await expect.poll(() => page.evaluate(() => {
      const state = (globalThis as Record<string, () => { activeDeck: string; mixActive: boolean; active: boolean; limiter: boolean }>).__openfyAudioGraph()
      return { activeDeck: state.activeDeck, mixActive: state.mixActive, active: state.active, limiter: state.limiter }
    }), { timeout: 10000 }).toEqual({ activeDeck: 'b', mixActive: false, active: false, limiter: false })
  }

  expect(pageErrors).toEqual([])
  expect(consoleErrors).toEqual([])
})

test('aborts active beatmatch crossfade mid-transition, pausing standby and restoring rate and graph state', async ({ page }) => {
  const pageErrors: string[] = []
  const consoleErrors: string[] = []
  page.on('pageerror', err => pageErrors.push(err.message))
  page.on('console', msg => { if (msg.type() === 'error') consoleErrors.push(msg.text()) })

  await page.route('**/api/library', async route => {
    const response = await route.fetch()
    const body = await response.json() as Library
    await route.fulfill({
      response,
      json: {
        ...body,
        tracks: body.tracks.map(t => {
          if (t.id === tracks[0]!.id) {
            return { ...t, mixAnalysis: { bpm: 120, beatOffsetMs: 0, camelot: '8A', outroStartMs: 14000, analyzedAt: 1 } }
          }
          if (t.id === tracks[1]!.id) {
            return { ...t, mixAnalysis: { bpm: 126, beatOffsetMs: 0, camelot: '8A', introBpm: 126, introDownbeatMs: 0, introGridConfidence: 0.9, introEndMs: 0, analyzedAt: 1 } }
          }
          return t
        }),
      },
    })
  })

  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  const queue = tracks.slice(0, 2).map((track, i) => ({ source: 'local', trackId: track.id, queueId: `mix-abort-${i}` }))
  await seed(page, {
    'audio-effects': {
      equalizer: { enabled: false, presetId: 'flat', bands: new Array(10).fill(0), preamp: 0 },
      customPresets: [],
      normalize: false,
      transitionMode: 'automix',
      crossfadeSeconds: 6,
      smartDuration: false,
    },
    playback: { version: 3, queue, originalOrder: queue.map(item => item.queueId), index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false },
  })
  await page.reload()

  await page.getByRole('button', { name: 'Reproducir', exact: true }).first().click()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => !a.paused && a.currentTime > 0)).toBe(true)

  await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => {
    a.currentTime = 13
  })

  // Wait until transition has started and both decks are active mid-crossfade
  await expect(page.getByRole('button', { name: 'Abrir reproductor ampliado' })).toContainText(titles[1]!, { timeout: 15000 })
  await expect.poll(() => page.getByTestId('audio-engine-standby').evaluate((a: HTMLAudioElement) => !a.paused)).toBe(true)

  const webAudio = await page.evaluate(() => typeof AudioContext !== 'undefined')
  if (webAudio) {
    const midState = await page.evaluate(() => (globalThis as Record<string, () => { mixActive: boolean }>).__openfyAudioGraph())
    expect(midState.mixActive).toBe(true)
  }

  // Abort active transition via pause control
  await page.getByRole('button', { name: 'Pausar', exact: true }).first().click()

  await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => ({ paused: a.paused, playbackRate: a.playbackRate }))).toEqual({ paused: true, playbackRate: 1 })
  await expect.poll(() => page.getByTestId('audio-engine-standby').evaluate((a: HTMLAudioElement) => ({ paused: a.paused, playbackRate: a.playbackRate }))).toEqual({ paused: true, playbackRate: 1 })

  if (webAudio) {
    await expect.poll(() => page.evaluate(() => (globalThis as Record<string, () => { mixActive: boolean }>).__openfyAudioGraph().mixActive)).toBe(false)
  }

  expect(pageErrors).toEqual([])
  expect(consoleErrors).toEqual([])
})

test('executes AutoMix transition cleanly with smartDuration enabled', async ({ page }) => {
  const pageErrors: string[] = []
  const consoleErrors: string[] = []
  page.on('pageerror', err => pageErrors.push(err.message))
  page.on('console', msg => { if (msg.type() === 'error') consoleErrors.push(msg.text()) })

  await page.route('**/api/library', async route => {
    const response = await route.fetch()
    const body = await response.json() as Library
    await route.fulfill({
      response,
      json: {
        ...body,
        tracks: body.tracks.map(t => {
          if (t.id === tracks[0]!.id) {
            return { ...t, mixAnalysis: { bpm: 120, beatOffsetMs: 0, camelot: '8A', outroStartMs: 14000, analyzedAt: 1 } }
          }
          if (t.id === tracks[1]!.id) {
            return { ...t, mixAnalysis: { bpm: 120, beatOffsetMs: 0, camelot: '9A', introEndMs: 3000, analyzedAt: 1 } }
          }
          return t
        }),
      },
    })
  })

  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  const queue = tracks.slice(0, 2).map((track, i) => ({ source: 'local', trackId: track.id, queueId: `mix-smart-dur-${i}` }))
  await seed(page, {
    'audio-effects': {
      equalizer: { enabled: false, presetId: 'flat', bands: new Array(10).fill(0), preamp: 0 },
      customPresets: [],
      normalize: false,
      transitionMode: 'automix',
      crossfadeSeconds: 6,
      smartDuration: true,
    },
    playback: { version: 3, queue, originalOrder: queue.map(item => item.queueId), index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false },
  })
  await page.reload()

  await page.getByRole('button', { name: 'Reproducir', exact: true }).first().click()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => !a.paused && a.currentTime > 0)).toBe(true)

  await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => {
    a.currentTime = 13
  })

  await expect(page.getByRole('button', { name: 'Abrir reproductor ampliado' })).toContainText(titles[1]!, { timeout: 15000 })
  await expect(page.getByTestId('audio-engine')).toHaveJSProperty('paused', false)
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => a.playbackRate)).toBe(1)

  const webAudio = await page.evaluate(() => typeof AudioContext !== 'undefined')
  if (webAudio) {
    await expect.poll(() => page.evaluate(() => {
      const state = (globalThis as Record<string, () => { activeDeck: string; mixActive: boolean; active: boolean; limiter: boolean }>).__openfyAudioGraph()
      return { activeDeck: state.activeDeck, mixActive: state.mixActive, active: state.active, limiter: state.limiter }
    }), { timeout: 12000 }).toEqual({ activeDeck: 'b', mixActive: false, active: false, limiter: false })
  }

  expect(pageErrors).toEqual([])
  expect(consoleErrors).toEqual([])
})

test('holds beatmatch rate through overlap and recovers linearly after outgoing finishes (M1 + M4)', async ({ page }) => {
  const pageErrors: string[] = []
  const consoleErrors: string[] = []
  page.on('pageerror', err => pageErrors.push(err.message))
  page.on('console', msg => { if (msg.type() === 'error') consoleErrors.push(msg.text()) })

  await page.route('**/api/library', async route => {
    const response = await route.fetch()
    const body = await response.json() as Library
    await route.fulfill({
      response,
      json: {
        ...body,
        tracks: body.tracks.map(t => {
          if (t.id === tracks[0]!.id) {
            return { ...t, albumId: 'album-a', disc: 1, trackNumber: 1, mixAnalysis: { bpm: 120, beatOffsetMs: 0, camelot: '8A', outroBpm: 120, outroDownbeatMs: 0, outroGridConfidence: 0.9, outroStartMs: 18000, analyzedAt: 1 } }
          }
          if (t.id === tracks[1]!.id) {
            return { ...t, albumId: 'album-b', disc: 1, trackNumber: 1, mixAnalysis: { bpm: 126, beatOffsetMs: 0, camelot: '8A', introBpm: 126, introDownbeatMs: 0, introGridConfidence: 0.9, introEndMs: 0, analyzedAt: 1 } }
          }
          return t
        }),
      },
    })
  })

  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  const queue = tracks.slice(0, 2).map((track, i) => ({ source: 'local', trackId: track.id, queueId: `mix-m1-${i}` }))
  await seed(page, {
    'audio-effects': {
      equalizer: { enabled: false, presetId: 'flat', bands: new Array(10).fill(0), preamp: 0 },
      customPresets: [],
      normalize: false,
      transitionMode: 'automix',
      crossfadeSeconds: 4,
      smartDuration: false,
    },
    playback: { version: 3, queue, originalOrder: queue.map(item => item.queueId), index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false },
  })
  await page.reload()

  await page.getByRole('button', { name: 'Reproducir', exact: true }).first().click()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => !a.paused && a.currentTime > 0)).toBe(true)

  await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => {
    a.currentTime = 13
  })

  // Transition starts: incoming deck holds initialPlaybackRate (~120/126 = 0.9524) during the 4 s overlap, give or take the 2 % that aligns both decks.
  await expect(page.getByRole('button', { name: 'Abrir reproductor ampliado' })).toContainText(titles[1]!, { timeout: 15000 })
  const rateDuringOverlap = await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => a.playbackRate)
  expect(rateDuringOverlap).toBeLessThan(0.98)
  expect(rateDuringOverlap).toBeGreaterThan(0.93)

  // Wait for the 4 s overlap to finish (outgoing deck retired, mixActive becomes false).
  const webAudio = await page.evaluate(() => typeof AudioContext !== 'undefined')
  if (webAudio) {
    await expect.poll(() => page.evaluate(() => (globalThis as Record<string, () => { mixActive: boolean; activeDeck: string }>).__openfyAudioGraph()), { timeout: 10000 })
      .toMatchObject({ mixActive: false, activeDeck: 'b' })
  }

  // Both decks were measured after the first quarter and ended on the beat.
  const events = await playbackEvents(page)
  expect(events.find(event => event.type === 'mix-transition')?.detail).toMatch(/^kind=beatmatch reason=beat /)
  if (webAudio) {
    const align = events.find(event => event.type === 'mix-align')?.detail
    expect(Math.abs(Number.parseInt(align ?? '', 10))).toBeLessThanOrEqual(40)
  }

  // M1: immediately after outgoing finishes, recovery ramp (8 s) is still in progress (rate < 0.99).
  const rateAfterOverlap = await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => a.playbackRate)
  expect(rateAfterOverlap).toBeLessThan(0.99)

  // Recovery ramp completes back to 1.0 over rateRecoverSec (8 s).
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => a.playbackRate), { timeout: 12000 }).toBe(1)

  expect(pageErrors).toEqual([])
  expect(consoleErrors).toEqual([])
})

test('preloads and switches gaplessly on standby deck when transitionMode is off (M3)', async ({ page }) => {
  const pageErrors: string[] = []
  const consoleErrors: string[] = []
  page.on('pageerror', err => pageErrors.push(err.message))
  page.on('console', msg => { if (msg.type() === 'error') consoleErrors.push(msg.text()) })

  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  const queue = tracks.slice(0, 2).map((track, i) => ({ source: 'local', trackId: track.id, queueId: `mix-gapless-${i}` }))
  await seed(page, {
    'audio-effects': {
      equalizer: { enabled: false, presetId: 'flat', bands: new Array(10).fill(0), preamp: 0 },
      customPresets: [],
      normalize: false,
      transitionMode: 'off',
      crossfadeSeconds: 6,
      smartDuration: true,
    },
    playback: { version: 3, queue, originalOrder: queue.map(item => item.queueId), index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false },
  })
  await page.reload()

  await page.getByRole('button', { name: 'Reproducir', exact: true }).first().click()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => !a.paused && a.currentTime > 0)).toBe(true)

  // Seek inside GAPLESS_PRELOAD_SECONDS (10 s before end of 20 s track) so standby preloads at position 0.
  await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => {
    a.currentTime = 12
  })
  await expect.poll(() => page.getByTestId('audio-engine-standby').evaluate((a: HTMLAudioElement) => ({
    hasSrc: !!a.getAttribute('src'),
    ready: a.readyState >= 2,
    paused: a.paused,
    currentTime: a.currentTime,
  })), { timeout: 10000 }).toEqual({ hasSrc: true, ready: true, paused: true, currentTime: 0 })

  // Seek close to end so gapless switch fires and swaps decks without reloading.
  await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => {
    a.currentTime = 19.3
  })

  await expect(page.getByRole('button', { name: 'Abrir reproductor ampliado' })).toContainText(titles[1]!, { timeout: 10000 })
  await expect(page.getByTestId('audio-engine')).toHaveJSProperty('paused', false)

  const webAudio = await page.evaluate(() => typeof AudioContext !== 'undefined')
  if (webAudio) {
    await expect.poll(() => page.evaluate(() => {
      const state = (globalThis as Record<string, () => { activeDeck: string; mixActive: boolean; active: boolean; limiter: boolean }>).__openfyAudioGraph()
      return { activeDeck: state.activeDeck, mixActive: state.mixActive, active: state.active, limiter: state.limiter }
    }), { timeout: 5000 }).toEqual({ activeDeck: 'b', mixActive: false, active: false, limiter: false })
  }

  expect(pageErrors).toEqual([])
  expect(consoleErrors).toEqual([])
})

test('uses gapless instead of mixing for consecutive album tracks played in order (M5 + R2)', async ({ page }) => {
  const pageErrors: string[] = []
  const consoleErrors: string[] = []
  page.on('pageerror', err => pageErrors.push(err.message))
  page.on('console', msg => { if (msg.type() === 'error') consoleErrors.push(msg.text()) })

  await page.route('**/api/library', async route => {
    const response = await route.fetch()
    const body = await response.json() as Library
    await route.fulfill({
      response,
      json: {
        ...body,
        tracks: body.tracks.map(t => {
          if (t.id === tracks[0]!.id) {
            return { ...t, albumId: 'album-continuous', disc: 1, trackNumber: 1, mixAnalysis: { bpm: 120, beatOffsetMs: 0, camelot: '8A', outroStartMs: 14000, analyzedAt: 1 } }
          }
          if (t.id === tracks[1]!.id) {
            return { ...t, albumId: 'album-continuous', disc: 1, trackNumber: 2, mixAnalysis: { bpm: 122, beatOffsetMs: 0, camelot: '8A', introEndMs: 0, analyzedAt: 1 } }
          }
          return t
        }),
      },
    })
  })

  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  const queue = tracks.slice(0, 2).map((track, i) => ({ source: 'local', trackId: track.id, queueId: `mix-album-${i}` }))
  await seed(page, {
    'audio-effects': {
      equalizer: { enabled: false, presetId: 'flat', bands: new Array(10).fill(0), preamp: 0 },
      customPresets: [],
      normalize: false,
      transitionMode: 'automix',
      crossfadeSeconds: 6,
      smartDuration: false,
    },
    playback: { version: 3, queue, originalOrder: queue.map(item => item.queueId), index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false },
  })
  await page.reload()

  await page.getByRole('button', { name: 'Reproducir', exact: true }).first().click()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => !a.paused && a.currentTime > 0)).toBe(true)

  // Seek past where AutoMix would have started (14 s); album continuation keeps track 1 playing without mixing.
  await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => {
    a.currentTime = 15.5
  })
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => a.currentTime)).toBeGreaterThanOrEqual(16)
  await expect(page.getByRole('button', { name: 'Abrir reproductor ampliado' })).toContainText(titles[0]!)
  await expect.poll(() => page.getByTestId('audio-engine-standby').evaluate((a: HTMLAudioElement) => a.readyState >= 2 && a.paused)).toBe(true)

  // Near the end, switches gaplessly to track 2 on deck b.
  await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => {
    a.currentTime = 19.3
  })
  await expect(page.getByRole('button', { name: 'Abrir reproductor ampliado' })).toContainText(titles[1]!, { timeout: 10000 })
  await expect(page.getByTestId('audio-engine')).toHaveJSProperty('paused', false)

  expect(pageErrors).toEqual([])
  expect(consoleErrors).toEqual([])
})

test('advances queue cleanly if standby play() rejects after concurrent error invalidation', async ({ page }) => {
  const pageErrors: string[] = []
  const consoleErrors: string[] = []
  page.on('pageerror', err => pageErrors.push(err.message))
  page.on('console', msg => { if (msg.type() === 'error') consoleErrors.push(msg.text()) })

  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  const queue = tracks.slice(0, 2).map((track, i) => ({ source: 'local', trackId: track.id, queueId: `mix-fail-play-${i}` }))
  await seed(page, {
    'audio-effects': {
      equalizer: { enabled: false, presetId: 'flat', bands: new Array(10).fill(0), preamp: 0 },
      customPresets: [],
      normalize: false,
      transitionMode: 'off',
      crossfadeSeconds: 6,
      smartDuration: true,
    },
    playback: { version: 3, queue, originalOrder: queue.map(item => item.queueId), index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false },
  })
  await page.reload()

  await page.getByRole('button', { name: 'Reproducir', exact: true }).first().click()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => !a.paused && a.currentTime > 0)).toBe(true)

  // Seek inside GAPLESS_PRELOAD_SECONDS so standby preloads track 2.
  await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => {
    a.currentTime = 12
  })
  await expect.poll(() => page.getByTestId('audio-engine-standby').evaluate((a: HTMLAudioElement) => a.readyState >= 2 && a.paused), { timeout: 10000 }).toBe(true)

  // Simulate standby error firing before play() rejects (e.g. YouTube 403/network failure):
  // error -> handlePreparedError -> invalidatePreparedNext() bumps preparedGeneration while transitionStarting is true.
  await page.getByTestId('audio-engine-standby').evaluate((standby: HTMLAudioElement) => {
    const origPlay = standby.play.bind(standby)
    let intercepted = false
    standby.play = () => {
      if (intercepted) return origPlay()
      intercepted = true
      ;(globalThis as Record<string, unknown>).__openfyPlayFailIntercepted = true
      standby.dispatchEvent(new Event('error'))
      return Promise.reject(new DOMException('Simulated stream failure', 'NotSupportedError'))
    }
  })

  // Seek close to end so startGaplessTransition triggers, hits the simulated race, and falls back to advance(1, true).
  await page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => {
    a.currentTime = 19.3
  })

  await expect.poll(() => page.evaluate(() => Boolean((globalThis as Record<string, unknown>).__openfyPlayFailIntercepted)), { timeout: 10000 }).toBe(true)
  await expect(page.getByRole('button', { name: 'Abrir reproductor ampliado' })).toContainText(titles[1]!, { timeout: 10000 })
  await expect(page.getByTestId('audio-engine')).toHaveJSProperty('paused', false)
  await expect.poll(() => page.getByTestId('audio-engine-standby').evaluate((a: HTMLAudioElement) => a.paused && !a.getAttribute('src'))).toBe(true)

  expect(pageErrors).toEqual([])
  expect(consoleErrors).toEqual([])
})

test('brings the next song in when a song without cues goes quiet before its end', async ({ page, request }) => {
  test.setTimeout(90_000)
  const title = 'Mezcla final callado', path = join(directory, `${title}.m4a`)
  generateAudio(path, { duration: 70, format: 'aac', frequency: 300, quietAfter: 50 })
  expect((await request.post(`/api/imports?filename=${encodeURIComponent(`${title}.m4a`)}`, {
    data: await readFile(path), headers: { 'Content-Type': 'application/octet-stream' },
  })).status()).toBe(202)
  const find = async () => ((await (await request.get('/api/library')).json()) as Library).tracks.find(t => t.title === title)
  await expect.poll(async () => !!(await find())).toBe(true)
  const quiet = (await find())!
  await page.route('**/api/library', async route => {
    const response = await route.fetch()
    const body = await response.json() as Library
    await route.fulfill({ response, json: { ...body, tracks: body.tracks.map(t => ({ ...t, mixAnalysis: null })) } })
  })

  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  test.skip(await page.evaluate(() => typeof AudioContext === 'undefined'), 'Needs Web Audio to hear the level')
  const queue = [quiet, tracks[1]!].map((track, i) => ({ source: 'local', trackId: track.id, queueId: `mix-quiet-${i}` }))
  await seed(page, {
    'audio-effects': {
      equalizer: { enabled: false, presetId: 'flat', bands: new Array(10).fill(0), preamp: 0 },
      customPresets: [], normalize: false, transitionMode: 'automix', crossfadeSeconds: 6, smartDuration: true,
    },
    playback: { version: 3, queue, originalOrder: queue.map(item => item.queueId), index: 0, position: 0, volume: 0.5, repeat: 'off', shuffle: false },
  })
  await page.reload()
  await page.getByRole('button', { name: 'Reproducir', exact: true }).first().click()
  const engine = page.getByTestId('audio-engine')
  await expect.poll(() => engine.evaluate((a: HTMLAudioElement) => !a.paused && a.currentTime > 0)).toBe(true)
  await engine.evaluate((a: HTMLAudioElement) => { a.currentTime = 36 })

  // Turning the volume down is not an ending: the song keeps playing until it is really quiet, at 50 s.
  await expect.poll(() => engine.evaluate((a: HTMLAudioElement) => a.currentTime), { timeout: 20_000 }).toBeGreaterThan(47)
  await engine.evaluate((a: HTMLAudioElement) => { a.volume = 0.05 })
  await expect.poll(() => engine.evaluate((a: HTMLAudioElement) => a.currentTime), { timeout: 10_000 }).toBeGreaterThan(49.7)
  await expect(page.getByRole('button', { name: 'Abrir reproductor ampliado' })).toContainText(title)
  await expect(page.getByRole('button', { name: 'Abrir reproductor ampliado' })).toContainText(titles[1]!, { timeout: 6000 })
  expect((await playbackEvents(page)).find(event => event.type === 'mix-transition')?.detail).toMatch(/^kind=fade reason=watcher durationSec=3 /)
})

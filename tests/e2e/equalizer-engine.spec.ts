import { test, expect, type Page } from '@playwright/test'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { generateAudio } from '../helpers/audio'
import { importButton } from '../helpers/ui'
import { limiterMakeupGain } from '../../app/lib/limiter-curve'
import type { Library, Track, YouTubeSong } from '../../shared/types/music'
import { EQ_PRESETS } from '../../shared/utils/equalizer'

test.use({ serviceWorkers: 'block' })

interface GraphState { connected: boolean, active: boolean, bands: number[], preamp: number, normalizationDb: number, limiter: boolean }
type Settings = { equalizer: { enabled: boolean, presetId: string, bands: number[], preamp: number }, customPresets: unknown[], normalize: boolean }

const song: YouTubeSong = { videoId: 'abcdefghijk', title: 'Horizonte', artists: ['Artista'], album: 'Álbum', duration: 20, artwork: null }
const flat = new Array(10).fill(0)
let directory: string, track: Track
// Measured integrated -20 LUFS and true peak -10 dBTP: the gain is min(-16 + 20, -1 + 10, +6) = +4 dB.
const loudness = { integrated: -20, truePeak: -10 }

test.beforeAll(async ({ request }) => {
  directory = await mkdtemp(join(tmpdir(), 'openfy-eq-engine-'))
  const path = join(directory, 'Motor del ecualizador.m4a')
  generateAudio(path, { duration: 20, format: 'aac', frequency: 440 })
  await request.post('/__test/youtube-audio', { data: await readFile(path) })
  const response = await request.post('/api/imports?filename=Motor%20del%20ecualizador.m4a', { data: await readFile(path), headers: { 'Content-Type': 'application/octet-stream' } })
  expect(response.status()).toBe(202)
  await expect.poll(async () => ((await (await request.get('/api/library')).json()) as Library).tracks.some(t => t.title === 'Motor del ecualizador')).toBe(true)
  track = ((await (await request.get('/api/library')).json()) as Library).tracks.find(t => t.title === 'Motor del ecualizador')!
})
test.afterAll(async () => { await rm(directory, { recursive: true, force: true }) })

async function seed(page: Page, entries: Record<string, unknown>) {
  await page.evaluate(async entries => {
    const db = await new Promise<IDBDatabase>((resolve, reject) => {
      const request = indexedDB.open('openfy'); request.onsuccess = () => resolve(request.result); request.onerror = () => reject(request.error)
    })
    const tx = db.transaction('snapshots', 'readwrite')
    for (const [key, value] of Object.entries(entries)) tx.objectStore('snapshots').put({ key, value })
    await new Promise<void>((resolve, reject) => { tx.oncomplete = () => resolve(); tx.onerror = () => reject(tx.error) }); db.close()
  }, entries)
}
const stored = (page: Page, key: string) => page.evaluate(key => new Promise<unknown>((resolve, reject) => {
  const open = indexedDB.open('openfy'); open.onerror = () => reject(open.error)
  open.onsuccess = () => { const db = open.result, get = db.transaction('snapshots').objectStore('snapshots').get(key); get.onsuccess = () => { resolve(get.result?.value); db.close() }; get.onerror = () => reject(get.error) }
}), key)
/** The Playwright WebKit build used here has no Web Audio at all: playback must go on and the graph stays unattached. */
const hasWebAudio = (page: Page) => page.evaluate(() => typeof AudioContext !== 'undefined')
const graph = (page: Page) => page.evaluate(() => (globalThis as unknown as { __openfyAudioGraph: () => GraphState }).__openfyAudioGraph())
/** Live access to the effects store of the running app. */
const effects = <T>(page: Page, action: string, ...args: unknown[]) => page.evaluate(([action, args]) => {
  const pinia = (document.querySelector('#__nuxt') as unknown as { __vue_app__: { config: { globalProperties: { $pinia: { _s: Map<string, Record<string, (...a: unknown[]) => unknown>> } } } } }).__vue_app__.config.globalProperties.$pinia
  return pinia._s.get('audio-effects')![action as string]!(...(args as unknown[])) as T
}, [action, args] as const)

async function openLocal(page: Page, settings: Settings) {
  await page.route('**/api/library', async route => {
    const response = await route.fetch(), body = await response.json() as Library
    await route.fulfill({ response, json: { ...body, tracks: body.tracks.map(t => t.id === track.id ? { ...t, loudness } : t) } })
  })
  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  const queue = [{ source: 'local', trackId: track.id, queueId: 'eq-engine-0' }]
  await seed(page, { 'audio-effects': settings, playback: { version: 3, queue, originalOrder: ['eq-engine-0'], index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false } })
  await page.reload()
  await expect(page.getByTestId('audio-engine')).toHaveJSProperty('paused', true)
  await page.getByRole('button', { name: 'Reproducir', exact: true }).first().click()
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((audio: HTMLAudioElement) => !audio.paused && audio.currentTime > 0)).toBe(true)
}
const settingsWith = (patch: Partial<Settings['equalizer']>, normalize = false): Settings =>
  ({ equalizer: { enabled: true, presetId: 'manual', bands: flat, preamp: 0, ...patch }, customPresets: [], normalize })

test('keeps the plain analyser path when nothing is enabled', async ({ page }) => {
  await openLocal(page, settingsWith({ enabled: false, bands: [3, 0, 0, 0, 0, 0, 0, 0, 0, -3] }))
  if (!await hasWebAudio(page)) { expect((await graph(page)).connected).toBe(false); return }
  await expect.poll(() => graph(page)).toMatchObject({ connected: true, active: false, limiter: false, normalizationDb: 0, preamp: 0 })
  expect((await graph(page)).bands).toEqual(flat)
  // Enabled but with every band and the preamp at 0 is also a passthrough.
  await effects(page, 'setEnabled', true)
  await effects(page, 'resetBands')
  await expect.poll(() => graph(page)).toMatchObject({ active: false, limiter: false })
  // Turning an effect on mid-track rewires through a short fade and playback keeps going.
  await effects(page, 'setBand', 2, 3)
  await expect.poll(() => graph(page)).toMatchObject({ active: true, limiter: true })
  await expect(page.getByTestId('audio-engine')).toHaveJSProperty('paused', false)
})

test('applies saved bands and preamp, then follows live changes and persists them', async ({ page }) => {
  const bands = [4, 3, 2, 1, 0, -1, -2, -3, -4, -5]
  await openLocal(page, settingsWith({ bands, preamp: -3 }))
  const webAudio = await hasWebAudio(page)
  if (webAudio) await expect.poll(() => graph(page)).toMatchObject({ connected: true, active: true, limiter: true, bands, preamp: -3, normalizationDb: 0 })
  else expect((await graph(page)).connected).toBe(false)

  await effects(page, 'setBand', 5, 6)
  await effects(page, 'setPreamp', 2)
  if (webAudio) await expect.poll(async () => { const state = await graph(page); return [state.bands[5], state.preamp] }).toEqual([6, 2])
  expect(await effects(page, 'selectPreset', 'rock')).toBe(true)
  if (webAudio) {
    await expect.poll(async () => (await graph(page)).bands).toEqual([...EQ_PRESETS.find(preset => preset.id === 'rock')!.bands])
    await expect.poll(async () => (await graph(page)).preamp).toBe(0)
  }

  // The debounced save lands in the existing snapshots table.
  await expect.poll(async () => ((await stored(page, 'audio-effects')) as Settings | undefined)?.equalizer.presetId).toBe('rock')

  // Back to flat: the effect nodes leave the path once the gains have settled.
  await effects(page, 'selectPreset', 'flat')
  if (webAudio) await expect.poll(() => graph(page)).toMatchObject({ active: false, limiter: false, bands: flat })
  await expect(page.getByTestId('audio-engine')).toHaveJSProperty('paused', false)
})

test('normalizes a local track from its measured loudness and releases it when switched off', async ({ page }) => {
  await openLocal(page, settingsWith({ enabled: false }, true))
  if (!await hasWebAudio(page)) { expect((await graph(page)).connected).toBe(false); return }
  await expect.poll(() => graph(page)).toMatchObject({ active: true, limiter: true, normalizationDb: 4, bands: flat })
  await effects(page, 'setNormalize', false)
  await expect.poll(() => graph(page)).toMatchObject({ normalizationDb: 0, active: false, limiter: false })
  await effects(page, 'setNormalize', true)
  await expect.poll(() => graph(page)).toMatchObject({ normalizationDb: 4, active: true })
})

test('starts a YouTube song immediately and ramps once its loudness arrives', async ({ page }) => {
  const library: Library = { tracks: [], youtubeSongs: [{ song, favorite: false, addedAt: 1 }], playlists: [] }
  let release!: () => void
  const gate = new Promise<void>(resolve => { release = resolve })
  let fetched = 0
  await page.route('**/api/library', route => route.fulfill({ json: library }))
  await page.route('**/api/music/youtube/abcdefghijk/loudness', async route => { fetched++; await gate; await route.fulfill({ json: { loudnessDb: 4 } }) })
  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  const queue = [{ source: 'youtube', song, queueId: 'eq-engine-yt' }]
  await seed(page, { 'audio-effects': settingsWith({ enabled: false }, true), playback: { version: 3, queue, originalOrder: ['eq-engine-yt'], index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false } })
  await page.reload()
  await expect(page.getByTestId('audio-engine')).toHaveJSProperty('paused', true)
  await page.getByRole('button', { name: 'Reproducir', exact: true }).first().click()
  // Playback is not held back by the pending loudness answer.
  await expect.poll(() => page.getByTestId('audio-engine').evaluate((audio: HTMLAudioElement) => !audio.paused && audio.currentTime > 0)).toBe(true)
  await expect.poll(() => fetched).toBeGreaterThan(0)
  const webAudio = await hasWebAudio(page)
  // With the setting on, the effect path is wired from the load with neutral gains, so the late answer only ramps a gain.
  if (webAudio) expect(await graph(page)).toMatchObject({ normalizationDb: 0, active: true, limiter: true })
  release()
  // -14 reference + 4 dB = -10 LUFS, true peak unknown: the song is attenuated by 6 dB, never boosted.
  if (webAudio) {
    await expect.poll(() => graph(page)).toMatchObject({ normalizationDb: -6, active: true, limiter: true })
    // No rewire mid-track: the path stays wired through the answer.
    expect((await graph(page)).active).toBe(true)
  }
  await expect.poll(async () => ((await stored(page, 'youtube-loudness')) as Array<[string, number]> | undefined)?.[0]).toEqual(['abcdefghijk', 4])
})

test('web audio chain: peaking gain, unity below the limiter threshold and peaks held at the ceiling', async ({ page }) => {
  await page.goto('/')
  test.skip(!await hasWebAudio(page), 'This WebKit build has no Web Audio (no OfflineAudioContext).')
  const makeup = limiterMakeupGain({ thresholdDb: -1, kneeDb: 0, ratio: 20 })
  const result = await page.evaluate(async makeup => {
    const rate = 44100
    const render = async (amplitude: number, build: (context: OfflineAudioContext, input: AudioNode) => AudioNode) => {
      const context = new OfflineAudioContext(1, rate * 2, rate)
      const oscillator = context.createOscillator(); oscillator.frequency.value = 1000
      const gain = context.createGain(); gain.gain.value = amplitude
      oscillator.connect(gain); build(context, gain).connect(context.destination); oscillator.start()
      const data = (await context.startRendering()).getChannelData(0).slice(rate)
      let rms = 0, peak = 0
      for (const sample of data) { rms += sample * sample; peak = Math.max(peak, Math.abs(sample)) }
      return { rmsDb: 10 * Math.log10(rms / data.length * 2 / (amplitude * amplitude)), peakDb: 20 * Math.log10(peak) }
    }
    const ceiling = 10 ** (-1 / 20)
    const clipCurve = new Float32Array(65537).map((_, i) => Math.max(-ceiling, Math.min(ceiling, -1 + 2 * i / 65536)))
    const limiter = (context: OfflineAudioContext, input: AudioNode, trim: number, clip = false) => {
      const node = context.createDynamicsCompressor()
      node.threshold.value = -1; node.knee.value = 0; node.ratio.value = 20; node.attack.value = 0.005; node.release.value = 0.1
      const gain = context.createGain(); gain.gain.value = trim
      input.connect(node); node.connect(gain)
      if (!clip) return gain
      const shaper = context.createWaveShaper(); shaper.curve = clipCurve; shaper.oversample = 'none'
      gain.connect(shaper)
      return shaper
    }
    const peaking = await render(0.1, (context, input) => {
      const filter = context.createBiquadFilter(); filter.type = 'peaking'; filter.frequency.value = 1000; filter.Q.value = 1.41; filter.gain.value = 6
      input.connect(filter); return filter
    })
    const bare = await render(0.1, (context, input) => limiter(context, input, 1))
    const trimmed = await render(0.1, (context, input) => limiter(context, input, 1 / makeup, true))
    const full = await render(1, (context, input) => limiter(context, input, 1 / makeup, true))
    const hot = await render(2, (context, input) => limiter(context, input, 1 / makeup, true))
    return { peaking: peaking.rmsDb, nodeMakeupDb: bare.rmsDb, belowThresholdDb: trimmed.rmsDb, fullScalePeakDb: full.peakDb, plusSixPeakDb: hot.peakDb }
  }, makeup)
  console.log('web audio chain measurements', JSON.stringify(result), 'expected makeup dB', 20 * Math.log10(makeup))
  expect(Math.abs(result.peaking - 6)).toBeLessThanOrEqual(0.3)
  // The node's automatic makeup gain is what the spec formula predicts, and the trim cancels it.
  expect(Math.abs(result.nodeMakeupDb - 20 * Math.log10(makeup))).toBeLessThanOrEqual(0.1)
  expect(Math.abs(result.belowThresholdDb)).toBeLessThanOrEqual(0.01)
  // Ratio 20 alone is not a brick wall (about -0.9 and -0.4 dBFS here); the safety clip guarantees the -1 dBFS ceiling.
  expect(result.fullScalePeakDb).toBeLessThanOrEqual(-1 + 1e-4)
  expect(result.plusSixPeakDb).toBeLessThanOrEqual(-1 + 1e-4)
})

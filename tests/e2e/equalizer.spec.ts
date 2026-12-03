import { test, expect, type Page } from '@playwright/test'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { generateAudio } from '../helpers/audio'
import { EQ_PRESETS } from '../../shared/utils/equalizer'

test.use({ serviceWorkers: 'block' })
const section = (page: Page) => page.locator('#ecualizador')
const bands = (page: Page) => section(page).locator('.equalizer-band-editor [role=slider], .equalizer-band-range')
const toggle = (page: Page) => section(page).getByRole('switch', { name: 'Ecualizador', exact: true })
async function open(page: Page) { await page.goto('/settings/equalizer'); await expect(section(page)).toBeVisible() }
async function saveDialog(page: Page) { await section(page).getByRole('button', { name: 'Guardar como preajuste' }).click(); return page.getByRole('dialog') }
async function saveName(page: Page, name: string) { const dialog = await saveDialog(page); await dialog.locator('#equalizer-preset-name').fill(name); await dialog.getByRole('button', { name: 'Guardar', exact: true }).click() }

test('section, switch, preset, keyboard, reset and persistence', async ({ page }, info) => {
  await open(page)
  await expect(page.getByRole('heading', { level: 1, name: 'Ecualizador', exact: true })).toBeVisible()
  await expect(section(page).getByRole('heading', { level: 2, name: 'Ecualizador', exact: true })).toBeVisible()
  await expect(toggle(page)).not.toBeChecked()
  await expect(bands(page).first()).toHaveAccessibleDescription(/Desactivado/i)
  await toggle(page).press('Space')
  await toggle(page).press('Space')
  await section(page).locator('select').selectOption('rock')
  await expect(toggle(page)).toBeChecked()
  if (info.project.name === 'chromium') {
    // A graph is connected only after playback; the engine suite tests its live gains.
    const state = await page.evaluate(() => (globalThis as any).__openfyAudioGraph())
    expect(state).toBeTruthy()
  }
  const rock = EQ_PRESETS.find(p => p.id === 'rock')!
  for (let i = 0; i < 10; i++) { if (info.project.name === 'mobile-webkit') await expect(bands(page).nth(i)).toHaveAttribute('aria-valuenow', String(rock.bands[i])); else await expect(bands(page).nth(i)).toHaveValue(String(rock.bands[i])) }
  const first = bands(page).first()
  await first.press('Home')
  await first.press('ArrowUp')
  if (info.project.name === 'mobile-webkit') await expect(first).toHaveAttribute('aria-valuenow', '0.5')
  else await expect(first).toHaveValue('0.5')
  await first.press('PageUp')
  if (info.project.name === 'mobile-webkit') await expect(first).toHaveAttribute('aria-valuenow', '3.5')
  else await expect(first).toHaveValue('3.5')
  await first.press('Home')
  if (info.project.name === 'mobile-webkit') await expect(first).toHaveAttribute('aria-valuenow', '0')
  else await expect(first).toHaveValue('0')
  await section(page).getByRole('button', { name: 'Restablecer' }).click()
  await expect(toggle(page)).toBeChecked()
  await toggle(page).press('Space')
  await section(page).getByRole('button', { name: 'Restablecer' }).click()
  await expect(toggle(page)).not.toBeChecked()
  await section(page).locator('#equalizer-preamp').press('ArrowUp')
  await expect(toggle(page)).toBeChecked()
  await toggle(page).press('Space')
  await first.press('ArrowUp')
  await expect(toggle(page)).toBeChecked()
  const normalize = section(page).getByRole('switch', { name: 'Ajustar volumen' })
  await normalize.press('Space')
  await expect(normalize).toBeChecked()
  await section(page).locator('select').selectOption('rock')
  await expect.poll(() => page.evaluate(() => new Promise(resolve => { const req = indexedDB.open('openfy'); req.onsuccess = () => { const db = req.result; const get = db.transaction('snapshots').objectStore('snapshots').get('audio-effects'); get.onsuccess = () => { const v = get.result?.value; resolve(v ? { presetId: v.equalizer?.presetId, normalize: v.normalize } : null); db.close() } } }))).toEqual({ presetId: 'rock', normalize: true })
  await page.reload()
  await expect(section(page).locator('select')).toHaveValue('rock')
  await expect(toggle(page)).toBeChecked()
  await expect(normalize).toBeChecked()
})

test('custom preset validation and lifecycle', async ({ page }) => {
  await open(page)
  const dialog = await saveDialog(page)
  await dialog.getByRole('button', { name: 'Guardar', exact: true }).click()
  await expect(dialog.getByRole('alert')).toContainText('Escribe un nombre')
  for (const name of ['Plano', 'clasica', 'Manual']) {
    await dialog.locator('input').fill(name)
    await dialog.getByRole('button', { name: 'Guardar', exact: true }).click()
    await expect(dialog.getByRole('alert')).toContainText('Ya tienes un preajuste')
  }
  await dialog.locator('input').fill('Prueba')
  await dialog.getByRole('button', { name: 'Guardar', exact: true }).click()
  await expect(toggle(page)).toBeChecked()
  await section(page).getByRole('button', { name: 'Editar nombre' }).click()
  await page.getByRole('dialog').locator('input').fill('Renombrado')
  await page.getByRole('dialog').getByRole('button', { name: 'Guardar', exact: true }).click()
  await expect(section(page).locator('select')).toContainText('Renombrado')
  await section(page).getByRole('button', { name: 'Eliminar' }).click()
  await page.getByRole('dialog').getByRole('button', { name: 'Eliminar' }).click()
  await expect(section(page).locator('select')).not.toContainText('Renombrado')
  for (let i = 1; i <= 12; i++) await saveName(page, `Personal ${i}`)
  await saveName(page, 'Personal 13')
  await expect(page.getByRole('dialog').getByRole('alert')).toContainText('hasta 12')
})

test('mobile chart fits and all handles are in viewport', async ({ page }, info) => {
  test.skip(info.project.name !== 'mobile-webkit', 'Phone layout')
  await open(page)
  const chart = section(page).locator('.equalizer-chart')
  expect(await chart.evaluate(el => el.scrollWidth <= el.clientWidth)).toBe(true)
  await expect(bands(page)).toHaveCount(10)
  for (const handle of await bands(page).all()) {
    const box = await handle.boundingBox()
    expect(box!.x).toBeGreaterThanOrEqual(0)
    expect(box!.x + box!.width).toBeLessThanOrEqual(page.viewportSize()!.width)
  }
})


test('expanded player opens the equalizer in view', async ({ page }) => {
  await page.goto('/settings/equalizer')
  await expect(section(page)).toBeVisible()
  await page.evaluate(async () => {
    const db = await new Promise<IDBDatabase>((resolve, reject) => { const req = indexedDB.open('openfy'); req.onsuccess = () => resolve(req.result); req.onerror = () => reject(req.error) })
    const queue = [{ source: 'youtube', queueId: 'eq-ui', song: { videoId: 'abcdefghijk', title: 'Prueba', artists: ['Openfy'], album: null, artwork: null, duration: 120 } }]
    const tx = db.transaction('snapshots', 'readwrite')
    tx.objectStore('snapshots').put({ key: 'playback', value: { version: 3, queue, originalOrder: ['eq-ui'], index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false } })
    await new Promise<void>((resolve, reject) => { tx.oncomplete = () => resolve(); tx.onerror = () => reject(tx.error) }); db.close()
  })
  await page.goto('/library')
  await page.getByRole('button', { name: 'Abrir reproductor ampliado' }).click()
  await page.getByRole('button', { name: 'Opciones de la canción en reproductor ampliado' }).click()
  await page.getByRole('button', { name: 'Abrir ecualizador' }).click()
  await expect(page).toHaveURL(/\/settings\/equalizer$/)
  await expect(section(page)).toBeInViewport()
})

test('theme screenshots', async ({ page }, info) => {
  test.setTimeout(120000)
  await open(page)
  for (const theme of ['classic', 'lilac-glass', 'lilac-clay']) for (const mode of ['light', 'dark']) {
    await page.evaluate(([theme, mode]) => { localStorage.setItem('openfy-theme', theme!); localStorage.setItem('openfy-theme-mode', mode!) }, [theme, mode])
    await page.reload()
    await expect(section(page)).toBeVisible()
    if (await toggle(page).isChecked()) await toggle(page).press('Space')
    await section(page).screenshot({ path: `output/colorful-qa/audio-effects/terra/pwa/${info.project.name}-${theme}-${mode}-off.png`, animations: 'disabled', style: '.mobile-nav, .skip-link { visibility: hidden !important; }' })
    await section(page).locator('select').selectOption('rock')
    await section(page).screenshot({ path: `output/colorful-qa/audio-effects/terra/pwa/${info.project.name}-${theme}-${mode}-rock.png`, animations: 'disabled', style: '.mobile-nav, .skip-link { visibility: hidden !important; }' })
  }
})


test('phone band touch targets are tall and as wide as ten visible bands allow', async ({ page }, info) => {
  test.skip(info.project.name !== 'mobile-webkit', 'Coarse phone pointer')
  // Ten bands must fit with no horizontal scroll, so a lane cannot reach 44 CSS px on a 390 px phone;
  // the whole plot height is the target on the vertical axis and the lanes tile the chart without gaps.
  await open(page)
  const boxes = []
  for (const handle of await bands(page).all()) boxes.push((await handle.boundingBox())!)
  for (const box of boxes) { expect(box.height).toBeGreaterThanOrEqual(44); expect(box.width).toBeGreaterThanOrEqual(30) }
  for (let i = 1; i < boxes.length; i++) expect(boxes[i]!.x - (boxes[i - 1]!.x + boxes[i - 1]!.width)).toBeLessThanOrEqual(1)
  info.annotations.push({ type: 'lane-width', description: String(boxes[0]!.width) })
})


test('preset selection updates the playing audio graph', async ({ page, request }, info) => {
  test.skip(info.project.name !== 'chromium', 'WebKit test build has no AudioContext')
  const directory = await mkdtemp(join(tmpdir(), 'openfy-eq-ui-'))
  try {
    const file = join(directory, 'EQ UI.m4a')
    generateAudio(file, { duration: 20, format: 'aac', frequency: 523 }) // unlike equalizer-engine.spec (440 Hz): the importer drops identical files as duplicates
    expect((await request.post('/api/imports?filename=EQ%20UI.m4a', { data: await readFile(file), headers: { 'Content-Type': 'application/octet-stream' } })).status()).toBe(202)
    let id = ''
    await expect.poll(async () => { const library = await (await request.get('/api/library')).json(); id = library.tracks.find((t: { title: string }) => t.title === 'EQ UI')?.id; return !!id }).toBe(true)
    await open(page)
    await page.evaluate(async id => {
      const db = await new Promise<IDBDatabase>((resolve, reject) => { const req = indexedDB.open('openfy'); req.onsuccess = () => resolve(req.result); req.onerror = () => reject(req.error) })
      const tx = db.transaction('snapshots', 'readwrite')
      tx.objectStore('snapshots').put({ key: 'playback', value: { version: 3, queue: [{ source: 'local', trackId: id, queueId: 'eq-graph' }], originalOrder: ['eq-graph'], index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false } })
      await new Promise<void>((resolve, reject) => { tx.oncomplete = () => resolve(); tx.onerror = () => reject(tx.error) }); db.close()
    }, id)
    await page.reload()
    await page.getByRole('button', { name: 'Reproducir', exact: true }).first().click()
    await expect.poll(() => page.getByTestId('audio-engine').evaluate((a: HTMLAudioElement) => !a.paused && a.currentTime > 0)).toBe(true)
    await section(page).locator('select').selectOption('rock')
    await expect(toggle(page)).toBeChecked()
    await expect.poll(() => page.evaluate(() => (globalThis as any).__openfyAudioGraph().bands)).toEqual([...EQ_PRESETS.find(p => p.id === 'rock')!.bands])
  } finally { await rm(directory, { recursive: true, force: true }) }
})



import { test, expect, type Page, type APIRequestContext } from '@playwright/test'
import { randomUUID } from 'node:crypto'
import { readFile, mkdtemp, rm } from 'node:fs/promises'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { generateAudio } from '../helpers/audio'
import type { RecapPeriods, RecapSummary } from '../../shared/types/recap'

test.use({ serviceWorkers: 'block' })

const token = randomUUID().replaceAll('-', '').slice(0, 8)
const videoIds = Array.from({ length: 8 }, (_, index) => `r${token}${String(index).padStart(2, '0')}`)
const songTitles = ['Luz de invierno', 'Vértigo azul', 'Cielo abierto', 'Punto de fuga', 'Otra ciudad', 'A media voz', 'Días claros', 'Norte']

// Keep the browser in December so the annual recap is always considered released.
// The E2E server uses its real clock; season 2026 is open there from December 1, 2026.
const season = { id: '2026', year: 2026, month: 10 }
const seasonPath = new RegExp(`/recap/${season.id}$`)
const fixedTime = new Date('2026-12-10T18:00:00Z')

async function seedRecap(request: APIRequestContext) {
  const sessions = []
  // Seed the season boundary alongside the active days so the year is never marked partial.
  for (let dayOffset = 0; dayOffset < 20; dayOffset++) {
    const day = 1 + Math.floor(dayOffset * 1.3)
    const base = dayOffset === 0 ? Date.UTC(2025, 11, 1, 14, 0, 0) : Date.UTC(season.year, season.month, day, 14, 0, 0)
    for (let play = 0; play < 2; play++) {
      const index = (dayOffset * 2 + play) % videoIds.length
      const startedAt = base + (play ? 6 : 0) * 60 * 60 * 1000
      const listenedMs = 2_100_000 + ((dayOffset + play) % 4) * 300_000
      sessions.push({
        id: randomUUID(), deviceId: randomUUID(), sequence: 1,
        entry: { source: 'youtube' as const, song: {
          videoId: videoIds[index]!, title: songTitles[index]!, artists: [`Artista ${String.fromCharCode(65 + index % 5)}`],
          album: `Sesiones de ${season.id}`, albumId: `album-${token}-${index}`, artwork: null,
          duration: listenedMs / 1000, genres: [index % 2 ? 'Indie pop' : 'Electrónica'],
        } },
        startedAt, updatedAt: startedAt + listenedMs, durationMs: listenedMs, listenedMs,
        days: { [new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Mexico_City', year: 'numeric', month: '2-digit', day: '2-digit' }).format(startedAt)]: listenedMs },
        qualifiedAt: startedAt + listenedMs,
      })
    }
  }
  for (let offset = 0; offset < sessions.length; offset += 100) {
    const response = await request.post('/api/telemetry/listening', { data: { sessions: sessions.slice(offset, offset + 100) } })
    expect(response.ok(), await response.text()).toBeTruthy()
  }
}

let fixtureAudio: Buffer
test.beforeAll(async ({ request }) => {
  await seedRecap(request)
  const dir = await mkdtemp(join(tmpdir(), 'openfy-recap-audio-'))
  try {
    const file = join(dir, 'preview.mp3')
    generateAudio(file, { duration: 26 })
    fixtureAudio = await readFile(file)
  } finally {
    await rm(dir, { recursive: true, force: true })
  }
})

type CapturedError = { text: string; url: string }

test.beforeEach(async ({ page }) => {
  await page.clock.install({ time: fixedTime })
  // A retried worker can see earlier workers' seeded recordings. Serve all fixture
  // tracks locally so every expected media request must succeed.
  await page.route(/\/api\/music\/youtube\/r[0-9a-f]{8}\d{2}\/stream/, route => {
    const range = /^bytes=(\d+)-(\d*)/.exec(route.request().headers().range ?? '')
    const start = Number(range?.[1] ?? 0)
    const end = Math.min(Number(range?.[2] || fixtureAudio.length - 1), fixtureAudio.length - 1)
    const headers: Record<string, string> = { 'accept-ranges': 'bytes' }
    if (range) headers['content-range'] = 'bytes ' + start + '-' + end + '/' + fixtureAudio.length
    return route.fulfill({ status: range ? 206 : 200, contentType: 'audio/mpeg', headers, body: fixtureAudio.subarray(start, end + 1) })
  })
  const errors: CapturedError[] = []
  page.on('pageerror', err => errors.push({ text: `pageerror: ${err.message}`, url: '' }))
  page.on('console', (msg) => {
    if (msg.type() === 'error') {
      errors.push({ text: `console.error: ${msg.text()}`, url: msg.location().url || '' })
    }
  })
  ;(page as Page & { __recapConsoleErrors?: CapturedError[] }).__recapConsoleErrors = errors
})

test.afterEach(async ({ page }, testInfo) => {
  const errors = (page as Page & { __recapConsoleErrors?: CapturedError[] }).__recapConsoleErrors ?? []
  const unexpected = errors.filter((err) => {
    // WebKit raises a pageerror when closing the active SSE stream during navigation.
    if (/\/api\/activity due to access control checks\./.test(err.text)) return false
    // The monthly not-found route intentionally requests an unavailable period.
    if (testInfo.title.includes('not-found') && err.text.includes('404')) return false
    return true
  })
  expect(unexpected.map(e => `${e.text} (${e.url})`), 'Unexpected runtime errors').toEqual([])
})

async function openSummary(page: Page) {
  await page.goto(`/recap/${season.id}`)
  await expect(page.getByRole('heading', { level: 1 }).first()).toBeVisible()
}

test('recap API exposes the season and rejects malformed periods', async ({ request }) => {
  const periods = await (await request.get('/api/recap')).json() as RecapPeriods
  expect(periods.periods.some(item => item.id === season.id)).toBe(true)
  expect((await request.get('/api/recap/no-es-un-periodo')).status()).toBe(400)
})

test('the list offers annual seasons only, opens the story and marks it seen', async ({ page }) => {
  await page.goto('/recap')
  const rows = page.locator('a.recap-row')
  await expect(rows.first()).toBeVisible()
  const hrefs = await rows.evaluateAll(links => links.map(link => link.getAttribute('href')))
  for (const href of hrefs) expect(href).toMatch(/^\/recap\/\d{4}$/)

  await page.locator(`a[href="/recap/${season.id}"]`).click()
  const dialog = page.getByRole('dialog')
  await expect(dialog).toBeVisible()
  await expect(dialog.locator('.recap-cinema-root')).toBeVisible()
  await expect(dialog.getByRole('heading', { level: 1 })).toBeVisible()
  const progress = dialog.getByRole('progressbar')
  const shownSlides = dialog.locator('.story-seg')
  await expect(shownSlides).toHaveCount(14)
  await expect(dialog.locator('.rowSave').nth(12).locator('..')).toContainText(/Tu mayor obsesión|Tu canción en bucle/)
  await expect(progress).toHaveAttribute('aria-valuemax', '14')
  await page.keyboard.press('ArrowRight')
  await expect(progress).toHaveAttribute('aria-valuenow', '2')
  await page.keyboard.press('ArrowLeft')
  await expect(progress).toHaveAttribute('aria-valuenow', '1')
  await page.keyboard.press('Escape')
  await expect(dialog).toBeHidden()
  const watch = page.getByRole('button', { name: 'Ver historia' })
  await expect(page.locator('.recap-story-overlay')).toBeHidden()
  await watch.click()
  await expect(dialog).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(dialog).toBeHidden()
  expect(await page.evaluate(id => JSON.parse(localStorage.getItem('openfy-recap-seen') || '[]').includes(id), season.id)).toBe(true)
})

test('the home card stays after the season is viewed and offers «Volver a ver»', async ({ page }) => {
  await page.goto('/')
  const card = page.locator('.recap-home-card')
  await expect(card).toBeVisible()
  await expect(card).not.toContainText('Volver a ver')
  await card.click()
  await expect(page).toHaveURL(seasonPath)
  const dialog = page.getByRole('dialog')
  await expect(dialog).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(dialog).toBeHidden()
  await page.goto('/')
  await expect(card).toBeVisible()
  await expect(card).toContainText('Volver a ver')
})

test('monthly recap URLs show the not-found state', async ({ page }) => {
  await page.goto(`/recap/${season.year}-11`)
  await expect(page.getByText('Aún no hay resumen para este período.')).toBeVisible()
})

test('returns focus to “Ver historia” after the story closes', async ({ page }) => {
  await page.addInitScript(id => localStorage.setItem('openfy-recap-seen', JSON.stringify([id])), season.id)
  await openSummary(page)
  const watch = page.getByRole('button', { name: 'Ver historia' })
  await watch.click()
  await expect(page.getByRole('dialog')).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(page.getByRole('dialog')).toBeHidden()
  await expect(watch).toBeFocused()
})

test('closing the story again and again while it loads leaves a single working player', async ({ page }) => {
  await page.addInitScript(id => localStorage.setItem('openfy-recap-seen', JSON.stringify([id])), season.id)
  await openSummary(page)
  const watch = page.getByRole('button', { name: 'Ver historia' })
  const dialog = page.getByRole('dialog')
  for (let round = 0; round < 5; round++) {
    await watch.click()
    await expect(dialog).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(dialog).toBeHidden()
    await expect(page.locator('.recap-cinema-root')).toHaveCount(0)
  }
  await watch.click()
  await expect(page.locator('.recap-cinema-root')).toHaveCount(1)
  const progress = dialog.getByRole('progressbar')
  await expect(progress).toHaveAttribute('aria-valuenow', '1')
  // A player left behind would answer the same key and skip a story.
  await page.keyboard.press('ArrowRight')
  await expect(progress).toHaveAttribute('aria-valuenow', '2')
})

test('reopens the story from the summary and reduced motion prevents auto-advance', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' })
  await page.addInitScript(id => localStorage.setItem('openfy-recap-seen', JSON.stringify([id])), season.id)
  await openSummary(page)
  await expect(page.getByRole('dialog')).toHaveCount(0)
  await page.getByRole('button', { name: 'Ver historia' }).click()
  const progress = page.getByRole('dialog').getByRole('progressbar')
  await expect(progress).toHaveAttribute('aria-valuenow', '1')
  await page.waitForTimeout(8000)
  await expect(progress).toHaveAttribute('aria-valuenow', '1')
})

test('the mute button toggles aria-pressed', async ({ page }) => {
  await page.addInitScript(id => localStorage.setItem('openfy-recap-seen', JSON.stringify([id])), season.id)
  await openSummary(page)
  await page.getByRole('button', { name: 'Ver historia' }).click()
  const dialog = page.getByRole('dialog')
  const mute = dialog.locator('.story-controls button').first()
  await expect(mute).toHaveAttribute('aria-pressed', 'false')
  await mute.click()
  await expect(mute).toHaveAttribute('aria-pressed', 'true')
})

test('shows the artist and album stories in order', async ({ page }) => {
  await page.addInitScript(id => localStorage.setItem('openfy-recap-seen', JSON.stringify([id])), season.id)
  await openSummary(page)
  await page.getByRole('button', { name: 'Ver historia' }).click()
  const dialog = page.getByRole('dialog')
  const progress = dialog.getByRole('progressbar')

  for (let index = 0; index < 4; index++) await page.keyboard.press('ArrowRight')
  await expect(progress).toHaveAttribute('aria-valuenow', '5')
  await expect(dialog.locator('[aria-live="polite"]')).toContainText('Tu artista del año')
  await page.keyboard.press('ArrowRight')
  await expect(progress).toHaveAttribute('aria-valuenow', '6')
  await expect(dialog.locator('.announce')).toContainText('Tus 5 artistas del año')
  await page.keyboard.press('ArrowRight')
  await expect(progress).toHaveAttribute('aria-valuenow', '7')
  await expect(dialog.locator('[aria-live="polite"]')).toContainText('Tu disco del año')
  await page.keyboard.press('ArrowRight')
  await expect(progress).toHaveAttribute('aria-valuenow', '8')
  await expect(dialog.locator('.announce')).toContainText('Tus 5 discos del año')
})

test('reduced motion shows the artist spotlight and allows saving even if a font fails', async ({ page }) => {
  await page.addInitScript(() => {
    const load = document.fonts.load.bind(document.fonts)
    document.fonts.load = (font, text) => font.includes('Anton')
      ? Promise.reject(new Error('Font unavailable'))
      : load(font, text)
  })
  await page.emulateMedia({ reducedMotion: 'reduce' })
  await page.addInitScript(id => localStorage.setItem('openfy-recap-seen', JSON.stringify([id])), season.id)
  await openSummary(page)
  await page.getByRole('button', { name: 'Ver historia' }).click()
  for (let index = 0; index < 4; index++) await page.keyboard.press('ArrowRight')

  const spotlight = page.locator('canvas[data-slide="topArtist"]')
  await expect(spotlight).toBeVisible()
  await expect(spotlight).toHaveAttribute('data-settled', 'true')
  await expect(spotlight).toHaveAttribute('aria-label', /Tu artista del año/)
  await page.locator('.rowSave').nth(5).click()
  await expect(page.locator('#saveCount')).toContainText('06')
  await expect(page.locator('#saveSheet button[data-format]')).toHaveCount(5)
  const [file] = await Promise.all([page.waitForEvent('download'), page.locator('[data-format="png"]').click()])
  expect(file.suggestedFilename()).toMatch(/-06\.png$/)
  await page.keyboard.press('Escape')
  await expect(spotlight).toBeVisible()
})

for (const kind of ['obsession', 'loop'] as const) {
  test('shows and saves the personal highlight for ' + kind, async ({ page }) => {
    await page.emulateMedia({ reducedMotion: 'reduce' })
    await page.route('**/api/recap/2026', async route => {
      const response = await route.fetch()
      const summary: RecapSummary = await response.json()
      summary.highlight = {
        kind, track: { ...summary.top.tracks[0]!, title: 'Satélites' },
        from: '2026-11-25', to: '2026-12-01', plays: 5, previousPlays: 0,
        ...(kind === 'obsession' ? { firstListenMs: 2035 } : {}),
      }
      await route.fulfill({ response, json: summary })
    })
    await page.addInitScript(id => localStorage.setItem('openfy-recap-seen', JSON.stringify([id])), season.id)
    await openSummary(page)
    await page.getByRole('button', { name: 'Ver historia' }).click()
    for (let i = 0; i < 12; i++) await page.keyboard.press('ArrowRight')
    const canvas = page.locator('canvas[data-slide="discoveries"]')
    await expect(canvas).toBeVisible()
    await expect(canvas).toHaveAttribute('aria-label', kind === 'loop'
      ? /Tu canción en bucle.*Satélites.*5 veces seguidas/
      : /Tu mayor obsesión.*Satélites.*De 0 a 5/)
    await page.locator('.rowSave').nth(12).click()
    await expect(page.locator('#saveCount')).toContainText('13')
    const [file] = await Promise.all([page.waitForEvent('download'), page.locator('[data-format="png"]').click()])
    expect(file.suggestedFilename()).toMatch(/-13\.png$/)
    await page.keyboard.press('Escape')
    await expect(canvas).toBeVisible()
  })
}

test('links from most played to the recap list', async ({ page }) => {
  await page.goto('/most-played')
  const recapLink = page.getByRole('link', { name: 'Tu resumen' })
  await expect(recapLink).toBeVisible()
  await recapLink.click()
  await expect(page).toHaveURL(/\/recap$/)
})

test('shares the summary as a PNG using the browser platform flow', async ({ page, browserName }) => {
  if (browserName === 'webkit') {
    await page.addInitScript(() => {
      Object.defineProperty(navigator, 'canShare', { configurable: true, value: (data: ShareData) => Array.isArray(data.files) && data.files.length === 1 })
      Object.defineProperty(navigator, 'share', { configurable: true, value: async (data: ShareData) => {
        const file = data.files?.[0]
        ;(window as Window & { __openfyShared?: { count: number; name: string; type: string; size: number } }).__openfyShared = file ? { count: data.files?.length || 0, name: file.name, type: file.type, size: file.size } : undefined
      } })
    })
    await page.addInitScript(id => localStorage.setItem('openfy-recap-seen', JSON.stringify([id])), season.id)
    await openSummary(page)
    await page.getByRole('button', { name: 'Compartir' }).click()
    await expect.poll(() => page.evaluate(() => (window as Window & { __openfyShared?: { count: number; type: string; size: number } }).__openfyShared)).toMatchObject({ count: 1, type: 'image/png' })
    expect(await page.evaluate(() => (window as Window & { __openfyShared?: { size: number } }).__openfyShared?.size || 0)).toBeGreaterThan(0)
  } else {
    await page.addInitScript(id => localStorage.setItem('openfy-recap-seen', JSON.stringify([id])), season.id)
    await openSummary(page)
    const download = page.waitForEvent('download')
    await page.getByRole('button', { name: 'Compartir' }).click()
    const file = await download
    expect(file.suggestedFilename()).toMatch(/^openfy-resumen-.*\.png$/)
  }
})

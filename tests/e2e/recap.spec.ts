import { test, expect, type Page, type APIRequestContext } from '@playwright/test'
import { randomUUID } from 'node:crypto'
import type { RecapPeriods } from '../../shared/types/recap'

test.use({ serviceWorkers: 'block' })

const token = randomUUID().replaceAll('-', '').slice(0, 8)
const videoIds = Array.from({ length: 8 }, (_, index) => `r${token}${String(index).padStart(2, '0')}`)
const songTitles = ['Luz de invierno', 'Vértigo azul', 'Cielo abierto', 'Punto de fuga', 'Otra ciudad', 'A media voz', 'Días claros', 'Norte']

// The annual recap is released on December 1 (America/Mexico_City), so these tests run only in December.
const mexicoParts = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Mexico_City', year: 'numeric', month: '2-digit' }).formatToParts(new Date())
const currentYear = Number(mexicoParts.find(part => part.type === 'year')!.value)
const currentMonth = Number(mexicoParts.find(part => part.type === 'month')!.value)
// Season YYYY runs from December 1 (YYYY-1) to November 30 (YYYY), so the seeds land in its last month, November.
const season = { id: String(currentYear), year: currentYear, month: 10 }
const seasonPath = new RegExp(`/recap/${season.id}$`)

async function seedRecap(request: APIRequestContext) {
  const sessions = []
  // Twenty listening days across November, including a deterministic four-day streak.
  for (let dayOffset = 0; dayOffset < 20; dayOffset++) {
    const day = 1 + Math.floor(dayOffset * 1.3)
    const base = Date.UTC(season.year, season.month, day, 14, 0, 0)
    for (let play = 0; play < 2; play++) {
      const index = (dayOffset * 2 + play) % videoIds.length
      const startedAt = base + (play ? 6 : 0) * 60 * 60 * 1000
      const listenedMs = 2_100_000 + ((dayOffset + play) % 4) * 300_000
      sessions.push({
        id: randomUUID(), deviceId: randomUUID(), sequence: 1,
        entry: { source: 'youtube' as const, song: {
          videoId: videoIds[index]!, title: songTitles[index]!, artists: [`Artista ${String.fromCharCode(65 + index % 4)}`],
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

test.beforeAll(async ({ request }) => {
  if (currentMonth === 12) await seedRecap(request)
})

test.beforeEach(() => {
  test.skip(currentMonth !== 12, 'El resumen anual se publica el 1 de diciembre.')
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
  const progress = dialog.getByRole('progressbar')
  const shownSlides = dialog.locator('.story-seg')
  await expect(shownSlides).toHaveCount(13)
  await expect(progress).toHaveAttribute('aria-valuemax', '13')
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
  await page.goto(`/recap/${currentYear}-11`)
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

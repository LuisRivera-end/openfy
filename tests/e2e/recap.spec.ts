import { test, expect, type Page, type APIRequestContext } from '@playwright/test'
import { randomUUID } from 'node:crypto'
import type { RecapPeriods } from '../../shared/types/recap'

test.use({ serviceWorkers: 'block' })

const token = randomUUID().replaceAll('-', '').slice(0, 8)
const videoIds = Array.from({ length: 8 }, (_, index) => `r${token}${String(index).padStart(2, '0')}`)
const songTitles = ['Luz de invierno', 'Vértigo azul', 'Cielo abierto', 'Punto de fuga', 'Otra ciudad', 'A media voz', 'Días claros', 'Norte']

function previousMexicoMonth(now = new Date()) {
  const parts = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Mexico_City', year: 'numeric', month: '2-digit' }).formatToParts(now)
  const currentYear = Number(parts.find(part => part.type === 'year')!.value)
  const currentMonth = Number(parts.find(part => part.type === 'month')!.value)
  const date = new Date(Date.UTC(currentYear, currentMonth - 2, 1, 18))
  return { id: `${date.getUTCFullYear()}-${String(date.getUTCMonth() + 1).padStart(2, '0')}`, year: date.getUTCFullYear(), month: date.getUTCMonth() }
}

const period = previousMexicoMonth()
const activeYearId = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Mexico_City', year: 'numeric' }).format(new Date())

async function seedRecap(request: APIRequestContext) {
  const sessions = []
  // Twenty listening days across the closed month, including a deterministic four-day streak.
  for (let dayOffset = 0; dayOffset < 20; dayOffset++) {
    const day = 1 + Math.floor(dayOffset * 1.3)
    const base = Date.UTC(period.year, period.month, day, 14, 0, 0)
    for (let play = 0; play < 2; play++) {
      const index = (dayOffset * 2 + play) % videoIds.length
      const startedAt = base + (play ? 6 : 0) * 60 * 60 * 1000
      const listenedMs = 2_100_000 + ((dayOffset + play) % 4) * 300_000
      sessions.push({
        id: randomUUID(), deviceId: randomUUID(), sequence: 1,
        entry: { source: 'youtube' as const, song: {
          videoId: videoIds[index]!, title: songTitles[index]!, artists: [`Artista ${String.fromCharCode(65 + index % 4)}`],
          album: `Sesiones de ${period.id}`, albumId: `album-${token}-${index}`, artwork: null,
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

test.beforeAll(async ({ request }) => { await seedRecap(request) })

async function openSummary(page: Page) {
  await page.goto(`/recap/${period.id}`)
  await expect(page.getByRole('heading', { level: 1 }).first()).toBeVisible()
}

test('recap API exposes the previous closed month and rejects unavailable or malformed periods', async ({ request }) => {
  const periods = await (await request.get('/api/recap')).json() as RecapPeriods
  expect(periods.periods.some(item => item.id === period.id)).toBe(true)
  expect((await request.get('/api/recap/no-es-un-periodo')).status()).toBe(400)
  const current = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Mexico_City', year: 'numeric', month: '2-digit' }).format(new Date())
  expect((await request.get(`/api/recap/${current}`)).status()).toBe(404)
})

test('lists the month, opens stories, navigates slides, restores focus and marks it seen', async ({ page }) => {
  // The current year recap is available from December 1; keep this test focused on the previous month.
  await page.addInitScript(year => localStorage.setItem('openfy-recap-seen', JSON.stringify([year, `${year}~partial`])), activeYearId)
  await page.goto('/recap')
  const periodLink = page.locator(`a[href="/recap/${period.id}"]`)
  await expect(periodLink).toBeVisible()
  await periodLink.click()
  const dialog = page.getByRole('dialog')
  await expect(dialog).toBeVisible()
  const progress = dialog.getByRole('progressbar')
  const shownSlides = dialog.locator('.story-seg')
  await expect(shownSlides).toHaveCount(12)
  await expect(progress).toHaveAttribute('aria-valuemax', '12')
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
  expect(await page.evaluate(id => JSON.parse(localStorage.getItem('openfy-recap-seen') || '[]').includes(id), period.id)).toBe(true)
  await page.goto('/')
  await expect(page.locator('.recap-home-card')).toHaveCount(0)
  await page.goto('/most-played')
  const recapLink = page.getByRole('link', { name: 'Tu resumen' })
  await expect(recapLink).toBeVisible()
  await recapLink.click()
  await expect(page).toHaveURL(/\/recap$/)
})

test('returns focus to “Ver historia” after the story closes', async ({ page }) => {
  await page.addInitScript(ids => localStorage.setItem('openfy-recap-seen', JSON.stringify(ids)), [period.id, activeYearId, `${activeYearId}~partial`])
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
  await page.addInitScript(id => localStorage.setItem('openfy-recap-seen', JSON.stringify([id])), period.id)
  await openSummary(page)
  await expect(page.getByRole('dialog')).toHaveCount(0)
  await page.getByRole('button', { name: 'Ver historia' }).click()
  const progress = page.getByRole('dialog').getByRole('progressbar')
  await expect(progress).toHaveAttribute('aria-valuenow', '1')
  await page.waitForTimeout(8000)
  await expect(progress).toHaveAttribute('aria-valuenow', '1')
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
    await page.addInitScript(id => localStorage.setItem('openfy-recap-seen', JSON.stringify([id])), period.id)
    await openSummary(page)
    await page.getByRole('button', { name: 'Compartir' }).click()
    await expect.poll(() => page.evaluate(() => (window as Window & { __openfyShared?: { count: number; type: string; size: number } }).__openfyShared)).toMatchObject({ count: 1, type: 'image/png' })
    expect(await page.evaluate(() => (window as Window & { __openfyShared?: { size: number } }).__openfyShared?.size || 0)).toBeGreaterThan(0)
  } else {
    await page.addInitScript(id => localStorage.setItem('openfy-recap-seen', JSON.stringify([id])), period.id)
    await openSummary(page)
    const download = page.waitForEvent('download')
    await page.getByRole('button', { name: 'Compartir' }).click()
    const file = await download
    expect(file.suggestedFilename()).toMatch(/^openfy-resumen-.*\.png$/)
  }
})

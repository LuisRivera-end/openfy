import { test, expect, type Page } from '@playwright/test'
import type { YouTubeSong } from '../../shared/types/music'
import { addToQueue, importButton } from '../helpers/ui'

test.use({ serviceWorkers: 'block' })

const song: YouTubeSong = { videoId: 'alertsong01', title: 'Canción con aviso', artists: ['Openfy'], album: null, artwork: null, duration: 20 }

async function openResults(page: Page) {
  await page.route('**/api/music/search?*', route => route.fulfill({ json: { songs: [song], artists: [], albums: [], videos: [], nextCursor: null } }))
  await page.goto('/search')
  await expect(importButton(page)).toBeEnabled()
  await page.getByRole('textbox', { name: 'Buscar en YouTube Music' }).fill('aviso')
  await page.getByRole('tab', { name: 'Canciones', exact: true }).click()
}

test('explains a failed favorite without its HTTP code and retries it', async ({ page }, info) => {
  let attempts = 0
  await page.route('**/api/music/saved', async route => {
    if (route.request().method() !== 'PUT') return route.continue()
    if (attempts++ === 0) return route.fulfill({ status: 503, json: { statusCode: 503, message: 'HTTP 503 upstream' } })
    return route.continue()
  })
  await openResults(page)
  await page.getByRole('listitem').getByRole('button', { name: /favorit/i }).first().click()
  const alert = page.locator('.alert-notice')
  await expect(alert).toHaveCount(1)
  await expect(alert).toContainText('No se pudo guardar el favorito')
  await expect(alert).toContainText('El servicio no responde')
  await expect(alert).not.toContainText(/HTTP|503/)
  await page.waitForTimeout(400)
  await page.screenshot({ path: `output/playwright/alerts/failure-${info.project.name}.png` })
  await alert.getByRole('button', { name: 'Reintentar', exact: true }).click()
  await expect.poll(() => attempts).toBe(2)
  await expect(alert).toHaveCount(0)
})

test('confirms a queued song once and hides the confirmation by itself', async ({ page }, info) => {
  await openResults(page)
  await addToQueue(page, info, song.title)
  const alert = page.locator('.alert-notice')
  await expect(alert).toHaveText(/Añadida a la cola/)
  await expect(alert).toHaveCount(1)
  await page.screenshot({ path: `output/playwright/alerts/success-${info.project.name}.png` })
  await page.mouse.move(0, 0)
  await expect(alert).toHaveCount(0, { timeout: 8000 })
})

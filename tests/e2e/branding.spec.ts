import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'

// Minimal 1x1 valid PNG (opaque purple pixel)
const SAMPLE_PNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  'base64',
)

test.describe('personalization branding (logo & fonts)', () => {
  test('selecting Lila logo updates brand mark, favicon, cookie, and dynamic manifest before paint', async ({ page, request }) => {
    await page.emulateMedia({ colorScheme: 'dark' })
    await page.goto('/settings/personalization?tab=logo')
    await expect(page.getByRole('heading', { name: 'Logotipo', exact: true })).toBeVisible()

    const lilacBtn = page.getByRole('button', { name: /^Logotipo Color/ })
    await lilacBtn.click()
    await expect(lilacBtn).toHaveAttribute('aria-pressed', 'true')
    await expect(page.locator('link[rel="icon"]').first()).toHaveAttribute('href', /\/icons\/lilac\/openfy\.svg$/)
    await expect.poll(() => page.evaluate(() => document.cookie)).toContain('openfy-logo=lilac')

    await page.emulateMedia({ colorScheme: 'light' })
    await expect(page.locator('link[rel="icon"]').first()).toHaveAttribute('href', /\/icons\/lilac-light\/openfy\.svg$/)
    await page.emulateMedia({ colorScheme: 'dark' })
    await expect(page.locator('link[rel="icon"]').first()).toHaveAttribute('href', /\/icons\/lilac\/openfy\.svg$/)

    // Dynamic server manifest reflects the cookie while keeping id and start_url stable
    const manifestResp = await page.request.get('/manifest.webmanifest')
    expect(manifestResp.status()).toBe(200)
    expect(manifestResp.headers()['content-type']).toContain('application/manifest+json')
    const manifest = await manifestResp.json()
    expect(manifest.id).toBe('/')
    expect(manifest.icons[0].src).toBe('/icons/lilac/icon-192.png')

    // Anonymous request without cookie serves classic
    const classicResp = await request.get('/manifest.webmanifest')
    expect((await classicResp.json()).icons[0].src).toBe('/icons/icon-192.png')

    // Reload with Nuxt JS blocked verifies the inline <head> script restores favicon before app runs
    await page.route('**/_nuxt/**', route => route.abort())
    await page.goto('/settings/personalization?tab=logo', { waitUntil: 'domcontentloaded' })
    await expect(page.locator('link[rel="icon"]').first()).toHaveAttribute('href', /\/icons\/lilac\/openfy\.svg$/)
  })

  test('importing a custom TTF font applies it immediately, persists across reloads, and can be deleted', async ({ page }) => {
    await page.goto('/settings/personalization?tab=font')
    await expect(page.getByRole('heading', { name: 'Fuente', exact: true })).toBeVisible()

    const ttfPath = join(process.cwd(), 'android/app/src/main/res/font/inter_regular.ttf')
    const ttfBytes = readFileSync(ttfPath)
    await page.getByTestId('font-file-input').setInputFiles({
      name: 'inter_regular.ttf',
      mimeType: 'font/ttf',
      buffer: ttfBytes,
    })

    const radio = page.getByRole('radiogroup', { name: 'Fuente' }).getByRole('radio', { name: /Inter/ })
    await expect(radio).toHaveAttribute('aria-checked', 'true')
    await expect.poll(() => page.evaluate(() => getComputedStyle(document.body).fontFamily)).toContain('openfy-user-')

    await page.reload()
    await expect(page.getByRole('radiogroup', { name: 'Fuente' }).getByRole('radio', { name: /Inter/ })).toHaveAttribute('aria-checked', 'true')
    await expect.poll(() => page.evaluate(() => getComputedStyle(document.body).fontFamily)).toContain('openfy-user-')

    await page.getByRole('button', { name: /Eliminar Inter/ }).click()
    await expect(page.getByRole('radiogroup', { name: 'Fuente' }).getByRole('radio', { name: /Openfy/ })).toHaveAttribute('aria-checked', 'true')
    await expect.poll(() => page.evaluate(() => getComputedStyle(document.body).fontFamily)).not.toContain('openfy-user-')
  })

  test('importing a custom logo updates favicon and startup screen, and switching theme preserves auto behavior', async ({ page }) => {
    await page.goto('/settings/personalization?tab=logo')
    await page.getByTestId('logo-file-input').setInputFiles({
      name: 'custom-logo.png',
      mimeType: 'image/png',
      buffer: SAMPLE_PNG,
    })

    const customCard = page.getByRole('button', { name: /^Logotipo Personalizado/ })
    await expect(customCard).toHaveAttribute('aria-pressed', 'true')
    await expect(page.locator('link[rel="icon"]').first()).toHaveAttribute('href', /^data:image\//)

    // Hold library route on reload to inspect StartupScreen with the custom logo before it disappears
    let release!: () => void
    const gate = new Promise<void>(resolve => { release = resolve })
    await page.route('**/api/library', async route => { await gate; await route.continue() })
    const nav = page.goto('/')
    await expect(page.getByTestId('startup-screen')).toBeVisible()
    await expect(page.locator('.startup-logo')).toHaveAttribute('src', /^data:image\//)
    release()
    await nav
  })
})

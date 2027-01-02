import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'

test.describe('personalization branding (automatic logo & fonts)', () => {
  test('the logo follows the style, ignores old choices, and is restored before paint', async ({ page }) => {
    await page.addInitScript(() => {
      if (sessionStorage.getItem('seeded')) return
      sessionStorage.setItem('seeded', '1')
      localStorage.setItem('openfy-theme', 'glass')
      localStorage.setItem('openfy-theme-mode', 'dark')
      localStorage.setItem('openfy-logo', 'custom')
      localStorage.setItem('openfy-logo-custom', 'data:image/png;base64,AAAA')
      document.cookie = 'openfy-logo=lilac; Path=/'
    })
    const favicon = page.locator('link[rel="icon"]').first()
    await page.goto('/settings/personalization?tab=logo')
    await expect(page.getByRole('tab', { name: 'Tema' })).toHaveAttribute('aria-selected', 'true')
    await expect(page.getByRole('tab', { name: 'Logotipo' })).toHaveCount(0)
    await expect(favicon).toHaveAttribute('href', /^data:image\/svg\+xml/)
    expect(await page.evaluate(() => [localStorage.getItem('openfy-logo'), localStorage.getItem('openfy-logo-custom')])).toEqual([null, null])
    expect(await page.evaluate(() => document.cookie)).not.toContain('openfy-logo')

    const manifest = await (await page.request.get('/manifest.webmanifest')).json()
    expect(manifest.icons[0].src).toBe('/icons/icon-192.png')

    // With the app blocked, the inline <head> script alone restores the tinted favicon.
    const href = await favicon.getAttribute('href')
    await page.route('**/_nuxt/**', route => route.abort())
    await page.goto('/settings/personalization', { waitUntil: 'domcontentloaded' })
    await expect(favicon).toHaveAttribute('href', href!)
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
})

import { test, expect } from '@playwright/test'

test.describe('Locale support (es-MX & en-US)', () => {
  test('switches language in settings and persists across reload', async ({ browser }) => {
    const context = await browser.newContext({ locale: 'es-MX' })
    const page = await context.newPage()

    await page.goto('/settings/personalization?tab=language')
    await expect(page.locator('html')).toHaveAttribute('lang', 'es-MX')
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Personalización')

    const languageGroup = page.getByRole('radiogroup', { name: 'Idioma' })
    await expect(languageGroup.locator('[data-value="system"]')).toHaveAttribute('aria-checked', 'true')

    await languageGroup.locator('[data-value="en-US"]').click()
    await expect(page.locator('html')).toHaveAttribute('lang', 'en-US')
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Personalization')
    await expect(page.getByRole('link', { name: 'Home', exact: true })).toBeVisible()

    await page.reload()
    await expect(page.locator('html')).toHaveAttribute('lang', 'en-US')
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Personalization')
    await expect(page.getByRole('radiogroup', { name: 'Language' }).locator('[data-value="en-US"]')).toHaveAttribute('aria-checked', 'true')

    await page.getByRole('radiogroup', { name: 'Language' }).locator('[data-value="es-MX"]').click()
    await expect(page.locator('html')).toHaveAttribute('lang', 'es-MX')
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Personalización')

    await context.close()
  })

  test('detects English system locale automatically when set to system', async ({ browser }) => {
    const context = await browser.newContext({ locale: 'en-US' })
    const page = await context.newPage()
    await page.addInitScript(() => {
      Object.defineProperty(navigator, 'language', { get: () => 'en-US' })
      Object.defineProperty(navigator, 'languages', { get: () => ['en-US', 'en'] })
    })

    await page.goto('/settings/personalization?tab=language')
    await expect(page.locator('html')).toHaveAttribute('lang', 'en-US')
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Personalization')
    await expect(page.getByRole('radiogroup', { name: 'Language' }).locator('[data-value="system"]')).toHaveAttribute('aria-checked', 'true')

    await context.close()
  })
})

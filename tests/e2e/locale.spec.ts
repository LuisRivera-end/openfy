import { test, expect } from '@playwright/test'

test.describe('Locale support (es-MX & en-US)', () => {
  test('switches language in settings and persists across reload', async ({ browser }) => {
    const context = await browser.newContext({ locale: 'es-MX' })
    const page = await context.newPage()

    await page.goto('/settings/personalization?tab=language')
    await expect(page.locator('html')).toHaveAttribute('lang', 'es-MX')
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Personalización')

    const select = page.getByRole('combobox', { name: 'Idioma' })
    await expect(select).toHaveValue('system')

    await select.selectOption('en-US')
    await expect(page.locator('html')).toHaveAttribute('lang', 'en-US')
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Personalization')
    await expect(page.getByRole('link', { name: 'Home', exact: true })).toBeVisible()

    await page.reload()
    await expect(page.locator('html')).toHaveAttribute('lang', 'en-US')
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Personalization')
    await expect(page.getByRole('combobox', { name: 'Language' })).toHaveValue('en-US')

    await page.getByRole('combobox', { name: 'Language' }).selectOption('es-MX')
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
    await expect(page.getByRole('combobox', { name: 'Language' })).toHaveValue('system')

    await context.close()
  })
})

import { test, expect } from '@playwright/test'

test.describe('Locale support (es-MX & en-US)', () => {
  test('switches language in settings and persists across reload', async ({ browser }) => {
    const context = await browser.newContext({ locale: 'es-MX' })
    const page = await context.newPage()

    await page.goto('/settings')
    await expect(page.locator('html')).toHaveAttribute('lang', 'es-MX')
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Ajustes')

    const select = page.getByLabel('Idioma')
    await expect(select).toHaveValue('system')

    await select.selectOption('en-US')
    await expect(page.locator('html')).toHaveAttribute('lang', 'en-US')
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Settings')
    await expect(page.getByRole('link', { name: 'Home', exact: true })).toBeVisible()

    await page.reload()
    await expect(page.locator('html')).toHaveAttribute('lang', 'en-US')
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Settings')
    await expect(page.getByLabel('Language')).toHaveValue('en-US')

    await page.getByLabel('Language').selectOption('es-MX')
    await expect(page.locator('html')).toHaveAttribute('lang', 'es-MX')
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Ajustes')

    await context.close()
  })

  test('detects English system locale automatically when set to system', async ({ browser }) => {
    const context = await browser.newContext({ locale: 'en-US' })
    const page = await context.newPage()
    await page.addInitScript(() => {
      Object.defineProperty(navigator, 'language', { get: () => 'en-US' })
      Object.defineProperty(navigator, 'languages', { get: () => ['en-US', 'en'] })
    })

    await page.goto('/settings')
    await expect(page.locator('html')).toHaveAttribute('lang', 'en-US')
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Settings')
    await expect(page.getByLabel('Language')).toHaveValue('system')

    await context.close()
  })
})

import { test, expect, type Page, type TestInfo } from '@playwright/test'
import session from '../fixtures/appearance-session.json' with { type: 'json' }

// The phone stylesheet paints html and body with --surface (main.css), so the page colour seen there is the surface token.
function paints(info: TestInfo) {
  return info.project.name === 'mobile-webkit'
    ? { classic: 'rgb(21, 21, 24)', dark: 'rgb(26, 22, 36)', light: 'rgb(255, 255, 255)' }
    : { classic: 'rgb(9, 9, 11)', dark: 'rgb(17, 14, 24)', light: 'rgb(245, 242, 250)' }
}

async function openSettings(page: Page) {
  await page.goto('/settings')
  await expect(page.getByRole('heading', { name: 'Personalización', exact: true })).toBeVisible()
}
const bodyBackground = (page: Page) => page.evaluate(() => getComputedStyle(document.body).backgroundColor)
// The boot script creates these metas before the static ones; browsers read the first of each name.
const meta = async (page: Page, name: string) => (await page.locator(`meta[name="${name}"]`).first().getAttribute('content'))?.toLowerCase()
const lila = (page: Page) => page.getByRole('button', { name: /^Lila Glass/ })
const classic = (page: Page) => page.getByRole('button', { name: /^Clásico/ })
const mode = (page: Page, name: string) => page.getByRole('radiogroup', { name: 'Modo' }).getByRole('radio', { name })

test('sits right after "Tu biblioteca personal"', async ({ page }) => {
  await openSettings(page)
  const headings = await page.locator('.settings-panel > h2').allTextContents()
  expect(headings.indexOf('Personalización')).toBeGreaterThan(-1)
  expect(headings.indexOf('Personalización')).toBe(headings.indexOf('Tu biblioteca personal') + 1)
})

test('Lila Glass paints the page in each mode and keeps the browser colours in step', async ({ page }, info) => {
  const c = paints(info)
  await page.emulateMedia({ colorScheme: 'light' })
  await openSettings(page)
  await lila(page).click()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'lilac-glass')
  await mode(page, 'Oscuro').click()
  await expect(page.locator('html')).toHaveAttribute('data-mode', 'dark')
  await expect.poll(() => bodyBackground(page)).toBe(c.dark)
  expect(await meta(page, 'theme-color')).toBe('#110e18')
  expect(await meta(page, 'color-scheme')).toBe('dark')
  await mode(page, 'Claro').click()
  await expect(page.locator('html')).toHaveAttribute('data-mode', 'light')
  await expect.poll(() => bodyBackground(page)).toBe(c.light)
  expect(await meta(page, 'theme-color')).toBe('#f5f2fa')
  expect(await meta(page, 'color-scheme')).toBe('light')
  await expect(lila(page)).toHaveAttribute('aria-pressed', 'true')
})

test('restores the theme on reload before the app scripts run', async ({ page }, info) => {
  // Recorded at DOMContentLoaded: the boot script in <head> has already run, the app bundle may not have.
  await page.addInitScript(() => {
    document.addEventListener('DOMContentLoaded', () => {
      (window as unknown as { themeAtLoad?: unknown }).themeAtLoad = { theme: document.documentElement.dataset.theme, mode: document.documentElement.dataset.mode }
    })
  })
  await page.emulateMedia({ colorScheme: 'light' })
  await openSettings(page)
  await lila(page).click()
  await mode(page, 'Oscuro').click()
  await page.reload()
  await expect.poll(() => page.evaluate(() => (window as unknown as { themeAtLoad?: unknown }).themeAtLoad)).toEqual({ theme: 'lilac-glass', mode: 'dark' })
  await expect(lila(page)).toHaveAttribute('aria-pressed', 'true')
  await expect.poll(() => bodyBackground(page)).toBe(paints(info).dark)
})

test('the boot script alone restores theme, transparency and browser colours', async ({ page }) => {
  // With the app bundle blocked, only the inline <head> script can have set these.
  await page.addInitScript(() => {
    try { localStorage.setItem('openfy-theme', 'lilac-glass'); localStorage.setItem('openfy-theme-mode', 'light'); localStorage.setItem('openfy-transparency', 'off') } catch {}
  })
  await page.route('**/_nuxt/**', route => route.abort())
  await page.goto('/settings', { waitUntil: 'domcontentloaded' })
  const html = page.locator('html')
  await expect(html).toHaveAttribute('data-theme', 'lilac-glass')
  await expect(html).toHaveAttribute('data-mode', 'light')
  await expect(html).toHaveClass(/transparency-off/)
  expect(await meta(page, 'theme-color')).toBe('#f5f2fa')
  expect(await meta(page, 'color-scheme')).toBe('light')
  expect(await meta(page, 'apple-mobile-web-app-status-bar-style')).toBe('default')
})

test('Sistema follows the operating colour scheme while the app is open', async ({ page }, info) => {
  const c = paints(info)
  await page.emulateMedia({ colorScheme: 'light' })
  await openSettings(page)
  await lila(page).click()
  await mode(page, 'Sistema').click()
  await expect(page.locator('html')).toHaveAttribute('data-mode', 'light')
  await expect.poll(() => bodyBackground(page)).toBe(c.light)
  await page.emulateMedia({ colorScheme: 'dark' })
  await expect(page.locator('html')).toHaveAttribute('data-mode', 'dark')
  await expect.poll(() => bodyBackground(page)).toBe(c.dark)
  expect(await meta(page, 'theme-color')).toBe('#110e18')
})

test('Clásico removes the attributes, locks Modo and restores the baseline', async ({ page }, info) => {
  const c = paints(info)
  await page.emulateMedia({ colorScheme: 'light' })
  await openSettings(page)
  await lila(page).click()
  await mode(page, 'Claro').click()
  await classic(page).click()
  await expect(page.locator('html')).not.toHaveAttribute('data-theme')
  await expect(page.locator('html')).not.toHaveAttribute('data-mode')
  await expect.poll(() => bodyBackground(page)).toBe(c.classic)
  expect(await meta(page, 'theme-color')).toBe('#09090b')
  expect(await meta(page, 'color-scheme')).toBe('dark')
  await expect(mode(page, 'Oscuro')).toBeDisabled()
  await expect(mode(page, 'Claro')).toBeDisabled()
  await expect(page.getByText('Clásico solo tiene modo oscuro')).toBeVisible()
  await expect(classic(page)).toHaveAttribute('aria-pressed', 'true')
  const soon = page.getByRole('group', { name: 'Tema en preparación' })
  await expect(soon).toHaveCount(2)
  for (const card of await soon.all()) await expect(card).toHaveAttribute('aria-disabled', 'true')
})

test('the mode radio group moves and selects with the arrow keys', async ({ page }) => {
  await openSettings(page)
  await lila(page).click()
  await mode(page, 'Oscuro').click()
  await mode(page, 'Oscuro').focus()
  await page.keyboard.press('ArrowRight')
  await expect(mode(page, 'Sistema')).toHaveAttribute('aria-checked', 'true')
  await expect(mode(page, 'Sistema')).toBeFocused()
  await page.keyboard.press('ArrowRight')
  await expect(mode(page, 'Claro')).toHaveAttribute('aria-checked', 'true')
})

test('transparency off still applies under Lila Glass and survives a reload', async ({ page }) => {
  await openSettings(page)
  await lila(page).click()
  await page.getByLabel('Efectos de transparencia').selectOption('off')
  await expect(page.locator('html')).toHaveClass(/transparency-off/)
  await page.reload()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'lilac-glass')
  await expect(page.locator('html')).toHaveClass(/transparency-off/)
})

test('a session without theme fields keeps the theme; one with them applies it', async ({ page }, info) => {
  await openSettings(page)
  await lila(page).click()
  const input = page.locator('input[type="file"][accept=".json,application/json"]')
  await input.setInputFiles({ name: 'old-session.json', mimeType: 'application/json', buffer: Buffer.from(JSON.stringify({ ...session, preferences: { effects: false } })) })
  await expect(lila(page)).toHaveAttribute('aria-pressed', 'true')
  await input.setInputFiles({ name: 'theme-session.json', mimeType: 'application/json', buffer: Buffer.from(JSON.stringify({ ...session, preferences: { effects: false, theme: 'lilac-glass', themeMode: 'light' } })) })
  await expect(page.locator('html')).toHaveAttribute('data-mode', 'light')
  await expect.poll(() => bodyBackground(page)).toBe(paints(info).light)
})

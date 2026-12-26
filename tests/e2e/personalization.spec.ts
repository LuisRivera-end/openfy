import { test, expect, type Page, type TestInfo } from '@playwright/test'
import { albumTint } from '../../shared/utils/album-tint'
import { clayTint } from '../../shared/utils/clay-tint'
import paletteContract from '../fixtures/palette-contract.json' with { type: 'json' }
import session from '../fixtures/appearance-session.json' with { type: 'json' }

// Clásico dark phone stylesheet paints html and body with --surface (main.css); Clásico light, Lila Glass,
// and Lila Clay paint --bg on every width, matching theme-color so the iPhone status bar blends with the page.
function paints(info: TestInfo) {
  return {
    classicDark: info.project.name === 'mobile-webkit' ? 'rgb(21, 21, 24)' : 'rgb(9, 9, 11)',
    classicLight: 'rgb(245, 245, 247)',
    dark: 'rgb(17, 14, 24)',
    light: 'rgb(245, 242, 250)',
    clayDark: 'rgb(33, 26, 48)',
    clayLight: 'rgb(233, 226, 245)',
    minimalDark: 'rgb(18, 17, 23)',
    minimalLight: 'rgb(251, 250, 253)',
  }
}

async function openSettings(page: Page) {
  await page.goto('/settings/personalization')
  await expect(page.getByRole('heading', { level: 1, name: 'Personalización', exact: true })).toBeVisible()
}
const bodyBackground = (page: Page) => page.evaluate(() => getComputedStyle(document.body).backgroundColor)
// The boot script creates these metas before the static ones; browsers read the first of each name.
const meta = async (page: Page, name: string) => (await page.locator(`meta[name="${name}"]`).first().getAttribute('content'))?.toLowerCase()
const lila = (page: Page) => page.getByRole('button', { name: /^Glass/ })
const clay = (page: Page) => page.getByRole('button', { name: /^Clay/ })
const minimal = (page: Page) => page.getByRole('button', { name: /^Minimal/ })
const classic = (page: Page) => page.getByRole('button', { name: /^Clásico/ })
const mode = (page: Page, name: string) => page.getByRole('radiogroup', { name: 'Modo' }).getByRole('radio', { name })

test('sits first in the settings hub right before "Tu biblioteca personal"', async ({ page }) => {
  await page.goto('/settings')
  await expect(page.getByRole('heading', { level: 1, name: 'Ajustes', exact: true })).toBeVisible()
  const categories = await page.locator('.settings-category-copy strong').allTextContents()
  expect(categories.indexOf('Personalización')).toBe(0)
  expect(categories.indexOf('Tu biblioteca personal')).toBe(1)
})

test('Lila Glass paints the page in each mode and keeps the browser colours in step', async ({ page }, info) => {
  const c = paints(info)
  await page.emulateMedia({ colorScheme: 'light' })
  await openSettings(page)
  await lila(page).click()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'glass')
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
  await expect.poll(() => page.evaluate(() => (window as unknown as { themeAtLoad?: unknown }).themeAtLoad)).toEqual({ theme: 'glass', mode: 'dark' })
  await expect(lila(page)).toHaveAttribute('aria-pressed', 'true')
  await expect.poll(() => bodyBackground(page)).toBe(paints(info).dark)
})

test('the boot script alone restores theme, transparency and browser colours', async ({ page }) => {
  // With the app bundle blocked, only the inline <head> script can have set these.
  await page.addInitScript(() => {
    try { localStorage.setItem('openfy-theme', 'glass'); localStorage.setItem('openfy-theme-mode', 'light'); localStorage.setItem('openfy-transparency', 'off') } catch {}
  })
  await page.route('**/_nuxt/**', route => route.abort())
  await page.goto('/settings', { waitUntil: 'domcontentloaded' })
  const html = page.locator('html')
  await expect(html).toHaveAttribute('data-theme', 'glass')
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

test('Clásico supports Claro, Oscuro and Sistema with the same mode logic as Lila Glass', async ({ page }, info) => {
  const c = paints(info)
  await page.emulateMedia({ colorScheme: 'light' })
  await openSettings(page)
  await lila(page).click()
  await mode(page, 'Claro').click()
  await classic(page).click()
  await expect(classic(page)).toHaveAttribute('aria-pressed', 'true')
  await expect(mode(page, 'Oscuro')).toBeEnabled()
  await expect(mode(page, 'Claro')).toBeEnabled()
  await expect(mode(page, 'Sistema')).toBeEnabled()
  await expect(page.getByText('Solo oscuro')).toHaveCount(0)
  await expect(page.getByText('Clásico solo tiene modo oscuro')).toHaveCount(0)

  // Claro sets data-theme="classic" + data-mode="light" and light browser colours.
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'classic')
  await expect(page.locator('html')).toHaveAttribute('data-mode', 'light')
  await expect.poll(() => bodyBackground(page)).toBe(c.classicLight)
  expect(await meta(page, 'theme-color')).toBe('#f5f5f7')
  expect(await meta(page, 'color-scheme')).toBe('light')
  expect(await meta(page, 'apple-mobile-web-app-status-bar-style')).toBe('default')

  // Oscuro removes the attributes and restores the dark Clásico baseline.
  await mode(page, 'Oscuro').click()
  await expect(page.locator('html')).not.toHaveAttribute('data-theme')
  await expect(page.locator('html')).not.toHaveAttribute('data-mode')
  await expect.poll(() => bodyBackground(page)).toBe(c.classicDark)
  expect(await meta(page, 'theme-color')).toBe('#09090b')
  expect(await meta(page, 'color-scheme')).toBe('dark')
  expect(await meta(page, 'apple-mobile-web-app-status-bar-style')).toBe('black-translucent')

  // Sistema follows the operating colour scheme while the app is open.
  await mode(page, 'Sistema').click()
  await page.emulateMedia({ colorScheme: 'light' })
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'classic')
  await expect(page.locator('html')).toHaveAttribute('data-mode', 'light')
  await expect.poll(() => bodyBackground(page)).toBe(c.classicLight)
  await page.emulateMedia({ colorScheme: 'dark' })
  await expect(page.locator('html')).not.toHaveAttribute('data-theme')
  await expect(page.locator('html')).not.toHaveAttribute('data-mode')
  await expect.poll(() => bodyBackground(page)).toBe(c.classicDark)

  await expect(page.getByRole('group', { name: 'Tema en preparación' })).toHaveCount(0)
})

test('Lila Clay paints the page in each mode, omits data-surface, and keeps browser colours in step', async ({ page }, info) => {
  const c = paints(info)
  await page.emulateMedia({ colorScheme: 'light' })
  await openSettings(page)
  const clayButton = clay(page)
  await expect(clayButton).toContainText('Arcilla opaca con relieve táctil')
  const previewBackdrop = await clayButton.locator('.theme-preview').evaluate(el => {
    const s = getComputedStyle(el)
    return s.backdropFilter || (s as unknown as { webkitBackdropFilter?: string }).webkitBackdropFilter || 'none'
  })
  expect(previewBackdrop).toBe('none')

  await clayButton.click()
  const html = page.locator('html')
  await expect(html).toHaveAttribute('data-theme', 'clay')
  await expect(html).not.toHaveAttribute('data-surface')

  await mode(page, 'Oscuro').click()
  await expect(html).toHaveAttribute('data-mode', 'dark')
  await expect(html).not.toHaveAttribute('data-surface')
  await expect.poll(() => bodyBackground(page)).toBe(c.clayDark)
  expect(await meta(page, 'theme-color')).toBe('#211a30')
  expect(await meta(page, 'color-scheme')).toBe('dark')
  expect(await meta(page, 'apple-mobile-web-app-status-bar-style')).toBe('black-translucent')

  await mode(page, 'Claro').click()
  await expect(html).toHaveAttribute('data-mode', 'light')
  await expect(html).not.toHaveAttribute('data-surface')
  await expect.poll(() => bodyBackground(page)).toBe(c.clayLight)
  expect(await meta(page, 'theme-color')).toBe('#e9e2f5')
  expect(await meta(page, 'color-scheme')).toBe('light')
  expect(await meta(page, 'apple-mobile-web-app-status-bar-style')).toBe('default')
  await expect(clayButton).toHaveAttribute('aria-pressed', 'true')

  // F3: opaque clay, no backdrop blur on the shell, settings panel or navigation, even with transparency on.
  for (const selector of ['.app-shell', '.settings-panel', '.sidebar, .mobile-nav']) {
    const style = await page.locator(selector).first().evaluate(el => {
      const s = getComputedStyle(el)
      return { backdrop: s.backdropFilter || (s as unknown as { webkitBackdropFilter?: string }).webkitBackdropFilter || 'none' }
    })
    expect(style.backdrop, selector).toBe('none')
  }

  // F3: checked clay switches keep their translated thumb under .reduce-motion and prefers-reduced-motion.
  await page.goto('/settings/playback')
  const firstSwitch = page.locator('.switch').first()
  await expect(firstSwitch).toBeVisible()
  const checkedSwitchTrack = page.locator('.switch input:checked + span').last()
  expect(await page.locator('.switch input:checked').count()).toBeGreaterThan(0)
  await expect(page.locator('.switch input:checked').first()).toBeChecked()
  await firstSwitch.click()
  await expect(html).toHaveClass(/reduce-motion/)
  const thumbXReduceClass = await checkedSwitchTrack.evaluate(el => new DOMMatrix(getComputedStyle(el, '::before').transform).m41)
  expect(thumbXReduceClass).toBeGreaterThanOrEqual(20)
  await page.emulateMedia({ reducedMotion: 'reduce' })
  const thumbXReduceMedia = await checkedSwitchTrack.evaluate(el => new DOMMatrix(getComputedStyle(el, '::before').transform).m41)
  expect(thumbXReduceMedia).toBeGreaterThanOrEqual(20)
  await page.emulateMedia({ reducedMotion: 'no-preference' })
  await firstSwitch.click()
  await expect(html).not.toHaveClass(/reduce-motion/)

  // Switching back to a liquid theme restores data-surface="liquid".
  await openSettings(page)
  await lila(page).click()
  await expect(html).toHaveAttribute('data-surface', 'liquid')
  await clayButton.click()
  await expect(html).not.toHaveAttribute('data-surface')
})

test('the boot script alone restores Lila Clay without data-surface in dark and light modes', async ({ page }) => {
  await page.addInitScript(() => {
    try { localStorage.setItem('openfy-theme', 'clay'); localStorage.setItem('openfy-theme-mode', 'dark') } catch {}
  })
  await page.route('**/_nuxt/**', route => route.abort())
  await page.goto('/settings', { waitUntil: 'domcontentloaded' })
  const html = page.locator('html')
  await expect(html).toHaveAttribute('data-theme', 'clay')
  await expect(html).toHaveAttribute('data-mode', 'dark')
  await expect(html).not.toHaveAttribute('data-surface')
  await expect(html).toHaveAttribute('data-motion-ui', 'on')
  expect(await meta(page, 'theme-color')).toBe('#211a30')
  expect(await meta(page, 'color-scheme')).toBe('dark')

  await page.addInitScript(() => {
    try { localStorage.setItem('openfy-theme', 'clay'); localStorage.setItem('openfy-theme-mode', 'light') } catch {}
  })
  await page.goto('/settings', { waitUntil: 'domcontentloaded' })
  await expect(html).toHaveAttribute('data-theme', 'clay')
  await expect(html).toHaveAttribute('data-mode', 'light')
  await expect(html).not.toHaveAttribute('data-surface')
  await expect(html).toHaveAttribute('data-motion-ui', 'on')
  expect(await meta(page, 'theme-color')).toBe('#e9e2f5')
  expect(await meta(page, 'color-scheme')).toBe('light')
})

test('Lila Minimal paints the page in each mode, omits data-surface, and keeps browser colours in step', async ({ page }, info) => {
  const c = paints(info)
  await page.emulateMedia({ colorScheme: 'light' })
  await openSettings(page)
  const minimalButton = minimal(page)
  await expect(minimalButton).toContainText('Líneas finas, superficies planas y espacio')

  await minimalButton.click()
  const html = page.locator('html')
  await expect(html).toHaveAttribute('data-theme', 'minimal')
  await expect(html).not.toHaveAttribute('data-surface')

  await mode(page, 'Oscuro').click()
  await expect(html).toHaveAttribute('data-mode', 'dark')
  await expect(html).not.toHaveAttribute('data-surface')
  await expect.poll(() => bodyBackground(page)).toBe(c.minimalDark)
  expect(await meta(page, 'theme-color')).toBe('#121117')
  expect(await meta(page, 'color-scheme')).toBe('dark')
  expect(await meta(page, 'apple-mobile-web-app-status-bar-style')).toBe('black-translucent')

  await mode(page, 'Claro').click()
  await expect(html).toHaveAttribute('data-mode', 'light')
  await expect(html).not.toHaveAttribute('data-surface')
  await expect.poll(() => bodyBackground(page)).toBe(c.minimalLight)
  expect(await meta(page, 'theme-color')).toBe('#fbfafd')
  expect(await meta(page, 'color-scheme')).toBe('light')
  expect(await meta(page, 'apple-mobile-web-app-status-bar-style')).toBe('default')
  await expect(minimalButton).toHaveAttribute('aria-pressed', 'true')

  // Lila Minimal is one opaque plane: no element in body (including teleported popovers/dialogs/toasts) may blur.
  const blurred = await page.evaluate(() => [document.body, ...document.body.querySelectorAll('*')]
    .filter(el => {
      const s = getComputedStyle(el)
      return (s.backdropFilter || (s as unknown as { webkitBackdropFilter?: string }).webkitBackdropFilter || 'none') !== 'none'
    })
    .map(el => el.className || el.tagName))
  expect(blurred).toEqual([])

  // F3: zero decorative shadows and zero border-radius on docked chrome; selected card uses ink border without fill.
  const chromeCheck = await page.evaluate(() => {
    const pick = (sel: string) => document.querySelector<HTMLElement>(sel)
    const nav = pick('.sidebar') && getComputedStyle(pick('.sidebar')!).display !== 'none' ? pick('.sidebar') : pick('.mobile-nav')
    const playerBar = pick('.player-bar')
    const activeCard = document.querySelector<HTMLElement>('.theme-card[aria-pressed="true"]')
    const activeMode = document.querySelector<HTMLElement>('.theme-segmented button[aria-checked="true"]')
    return {
      navRadius: nav ? getComputedStyle(nav).borderRadius : null,
      navShadow: nav ? getComputedStyle(nav).boxShadow : null,
      playerRadius: playerBar ? getComputedStyle(playerBar).borderRadius : null,
      playerShadow: playerBar ? getComputedStyle(playerBar).boxShadow : null,
      cardBorder: activeCard ? getComputedStyle(activeCard).borderTopColor : null,
      cardShadow: activeCard ? getComputedStyle(activeCard).boxShadow : null,
      modeBorder: activeMode ? getComputedStyle(activeMode).borderTopColor : null,
    }
  })
  expect(chromeCheck.navRadius).toBe('0px')
  expect(chromeCheck.navShadow).toBe('none')
  expect(chromeCheck.playerRadius).toBe('0px')
  expect(chromeCheck.playerShadow).toBe('none')
  expect(chromeCheck.cardBorder).toBe('rgb(29, 26, 36)')
  expect(chromeCheck.cardShadow).toBe('none')
  expect(chromeCheck.modeBorder).toBe('rgb(29, 26, 36)')

  // F3: checked minimal switches keep their translated thumb under .reduce-motion and prefers-reduced-motion.
  // Located by their accessible names so the check does not depend on the order of the settings rows.
  await page.goto('/settings/playback')
  const firstSwitch = page.locator('label.switch', { has: page.locator('input[aria-label="Activar movimiento ambiental"]') })
  const uiMotionInput = page.locator('input[aria-label="Activar animaciones de interfaz"]')
  const checkedSwitchTrack = page.locator('label.switch', { has: uiMotionInput }).locator('input:checked + span')
  await expect(uiMotionInput).toBeChecked()
  await firstSwitch.click()
  await expect(html).toHaveClass(/reduce-motion/)
  const thumbXReduceClass = await checkedSwitchTrack.evaluate(el => new DOMMatrix(getComputedStyle(el, '::before').transform).m41)
  expect(thumbXReduceClass).toBeGreaterThanOrEqual(18)
  await page.emulateMedia({ reducedMotion: 'reduce' })
  const thumbXReduceMedia = await checkedSwitchTrack.evaluate(el => new DOMMatrix(getComputedStyle(el, '::before').transform).m41)
  expect(thumbXReduceMedia).toBeGreaterThanOrEqual(18)
  await page.emulateMedia({ reducedMotion: 'no-preference' })
  await firstSwitch.click()
  await expect(html).not.toHaveClass(/reduce-motion/)

  // F3 desktop: docked full-width player bar & pushing queue column (opaque regardless of transparency setting).
  if (info.project.name === 'chromium') {
    const transparency = page.getByRole('radiogroup', { name: 'Efectos de transparencia' })
    const initialTransparency = (await transparency.locator('[aria-checked="true"]').getAttribute('data-value')) ?? 'default'
    await transparency.locator('[data-value="on"]').click()
    const queueButton = page.getByRole('button', { name: 'Mostrar cola', exact: true })
    await queueButton.click()
    const queue = page.getByRole('complementary', { name: 'Cola de reproducción' })
    await expect(queue).toBeVisible()
    const layout = await page.evaluate(() => {
      const mainCol = document.querySelector<HTMLElement>('.main-column')!.getBoundingClientRect()
      const panel = document.querySelector<HTMLElement>('.queue-panel')!
      const panelRect = panel.getBoundingClientRect()
      const barRect = document.querySelector<HTMLElement>('.player-bar')!.getBoundingClientRect()
      const s = getComputedStyle(panel)
      return {
        mainRight: Math.round(mainCol.right),
        panelLeft: Math.round(panelRect.left),
        barWidth: Math.round(barRect.width),
        viewportWidth: window.innerWidth,
        panelBg: s.backgroundColor,
        panelBackdrop: s.backdropFilter || (s as unknown as { webkitBackdropFilter?: string }).webkitBackdropFilter || 'none',
        panelRadius: s.borderRadius,
      }
    })
    expect(layout.mainRight).toBeLessThanOrEqual(layout.panelLeft + 1)
    expect(layout.barWidth).toBe(layout.viewportWidth)
    expect(layout.panelBackdrop).toBe('none')
    expect(layout.panelRadius).toBe('0px')
    expect(layout.panelBg).toBe('rgb(255, 255, 255)')

    await transparency.locator('[data-value="off"]').click()
    const offStyle = await queue.evaluate(el => ({ bg: getComputedStyle(el).backgroundColor, backdrop: getComputedStyle(el).backdropFilter }))
    expect(offStyle.bg).toBe('rgb(255, 255, 255)')
    expect(offStyle.backdrop).toBe('none')
    await queue.getByRole('button', { name: 'Cerrar cola' }).click()
    await transparency.locator(`[data-value="${initialTransparency}"]`).click()
  }

  // Switching back to a liquid theme restores data-surface="liquid".
  await openSettings(page)
  await lila(page).click()
  await expect(html).toHaveAttribute('data-surface', 'liquid')
  await minimalButton.click()
  await expect(html).not.toHaveAttribute('data-surface')
})

test('the boot script alone restores Lila Minimal without data-surface in dark and light modes', async ({ page }) => {
  await page.addInitScript(() => {
    try { localStorage.setItem('openfy-theme', 'minimal'); localStorage.setItem('openfy-theme-mode', 'dark') } catch {}
  })
  await page.route('**/_nuxt/**', route => route.abort())
  await page.goto('/settings', { waitUntil: 'domcontentloaded' })
  const html = page.locator('html')
  await expect(html).toHaveAttribute('data-theme', 'minimal')
  await expect(html).toHaveAttribute('data-mode', 'dark')
  await expect(html).not.toHaveAttribute('data-surface')
  await expect(html).toHaveAttribute('data-motion-ui', 'on')
  expect(await meta(page, 'theme-color')).toBe('#121117')
  expect(await meta(page, 'color-scheme')).toBe('dark')

  await page.addInitScript(() => {
    try { localStorage.setItem('openfy-theme', 'minimal'); localStorage.setItem('openfy-theme-mode', 'light') } catch {}
  })
  await page.goto('/settings', { waitUntil: 'domcontentloaded' })
  await expect(html).toHaveAttribute('data-theme', 'minimal')
  await expect(html).toHaveAttribute('data-mode', 'light')
  await expect(html).not.toHaveAttribute('data-surface')
  await expect(html).toHaveAttribute('data-motion-ui', 'on')
  expect(await meta(page, 'theme-color')).toBe('#fbfafd')
  expect(await meta(page, 'color-scheme')).toBe('light')
})

test('the boot script restores Clásico Claro and Clásico Sistema before the app scripts run', async ({ page }) => {
  await page.emulateMedia({ colorScheme: 'light' })
  await page.addInitScript(() => {
    try { localStorage.setItem('openfy-theme', 'classic'); localStorage.setItem('openfy-theme-mode', 'light') } catch {}
  })
  await page.route('**/_nuxt/**', route => route.abort())
  await page.goto('/settings', { waitUntil: 'domcontentloaded' })
  const html = page.locator('html')
  await expect(html).toHaveAttribute('data-theme', 'classic')
  await expect(html).toHaveAttribute('data-mode', 'light')
  expect(await meta(page, 'theme-color')).toBe('#f5f5f7')
  expect(await meta(page, 'color-scheme')).toBe('light')
  expect(await meta(page, 'apple-mobile-web-app-status-bar-style')).toBe('default')
})

test('transparency off applies in Clásico Claro and survives reload; session import applies classic/light', async ({ page }, info) => {
  await openSettings(page)
  await classic(page).click()
  await mode(page, 'Claro').click()
  await page.goto('/settings/playback')
  await page.getByRole('radiogroup', { name: 'Efectos de transparencia' }).locator('[data-value="off"]').click()
  await expect(page.locator('html')).toHaveClass(/transparency-off/)
  await page.reload()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'classic')
  await expect(page.locator('html')).toHaveAttribute('data-mode', 'light')
  await expect(page.locator('html')).toHaveClass(/transparency-off/)
  await page.goto('/settings/windows-app')
  const input = page.locator('input[type="file"][accept=".json,application/json"]')
  await input.setInputFiles({ name: 'classic-light-session.json', mimeType: 'application/json', buffer: Buffer.from(JSON.stringify({ ...session, preferences: { effects: false, theme: 'classic', themeMode: 'light' } })) })
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'classic')
  await expect(page.locator('html')).toHaveAttribute('data-mode', 'light')
  await expect.poll(() => bodyBackground(page)).toBe(paints(info).classicLight)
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
  await page.goto('/settings/playback')
  await page.getByRole('radiogroup', { name: 'Efectos de transparencia' }).locator('[data-value="off"]').click()
  await expect(page.locator('html')).toHaveClass(/transparency-off/)
  await page.reload()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'glass')
  await expect(page.locator('html')).toHaveClass(/transparency-off/)
})

test('a session without theme fields keeps the theme; one with them applies it', async ({ page }, info) => {
  await openSettings(page)
  await lila(page).click()
  await page.goto('/settings/windows-app')
  const input = page.locator('input[type="file"][accept=".json,application/json"]')
  await input.setInputFiles({ name: 'old-session.json', mimeType: 'application/json', buffer: Buffer.from(JSON.stringify({ ...session, preferences: { effects: false } })) })
  await openSettings(page)
  await expect(lila(page)).toHaveAttribute('aria-pressed', 'true')
  await page.goto('/settings/windows-app')
  await input.setInputFiles({ name: 'theme-session.json', mimeType: 'application/json', buffer: Buffer.from(JSON.stringify({ ...session, preferences: { effects: false, theme: 'glass', themeMode: 'light' } })) })
  await expect(page.locator('html')).toHaveAttribute('data-mode', 'light')
  await expect.poll(() => bodyBackground(page)).toBe(paints(info).light)
})

test('light modes keep translucent glass panels and readable collection buttons', async ({ page }, info) => {
  test.skip(info.project.name !== 'chromium', 'Desktop side panel transparency check')
  const sampleLibrary = {
    tracks: [{ id: 'fav-1', title: 'Prueba Luz', artist: 'Openfy', album: 'Pruebas', genre: 'Pop', duration: 120, artwork: null, favorite: true, addedAt: 1, conversion: 'ready', conversionProgress: 100 }],
    playlists: [],
    youtubeSongs: [],
  }
  await page.route('**/api/library', route => route.fulfill({ json: sampleLibrary }))

  for (const variant of [
    { name: 'classic', card: classic, ink: 'rgb(24, 24, 27)' },
    { name: 'glass', card: lila, ink: 'rgb(28, 22, 40)' },
  ]) {
    await openSettings(page)
    await variant.card(page).click()
    await mode(page, 'Claro').click()
    await page.goto('/settings/playback')
    const transparency = page.getByRole('radiogroup', { name: 'Efectos de transparencia' })
    await transparency.locator('[data-value="on"]').click()
    await expect(page.locator('html')).toHaveAttribute('data-theme', variant.name)
    await expect(page.locator('html')).toHaveAttribute('data-mode', 'light')

    const queueButton = page.getByRole('button', { name: 'Mostrar cola', exact: true })
    await queueButton.click()
    const queue = page.getByRole('complementary', { name: 'Cola de reproducción' })
    await expect(queue).toBeVisible()

    const glassStyle = await queue.evaluate(el => {
      const style = getComputedStyle(el)
      const match = style.backgroundColor.match(/\/\s*([\d.]+)\s*\)$/) || style.backgroundColor.match(/rgba\([^,]+,[^,]+,[^,]+,\s*([\d.]+)\s*\)/)
      return {
        bg: style.backgroundColor,
        backdrop: style.backdropFilter || (style as unknown as { webkitBackdropFilter?: string }).webkitBackdropFilter || '',
        alpha: match?.[1] === undefined ? 1 : Number(match[1]),
      }
    })
    expect(glassStyle.backdrop).toContain('blur(')
    expect(glassStyle.alpha).toBeLessThan(0.8)

    await transparency.locator('[data-value="off"]').click()
    const solidStyle = await queue.evaluate(el => {
      const style = getComputedStyle(el)
      const match = style.backgroundColor.match(/\/\s*([\d.]+)\s*\)$/) || style.backgroundColor.match(/rgba\([^,]+,[^,]+,[^,]+,\s*([\d.]+)\s*\)/)
      return {
        bg: style.backgroundColor,
        backdrop: style.backdropFilter,
        alpha: match?.[1] === undefined ? 1 : Number(match[1]),
      }
    })
    expect(solidStyle.backdrop).toBe('none')
    expect(solidStyle.alpha).toBe(1)
    await transparency.locator('[data-value="on"]').click()
    await queue.getByRole('button', { name: 'Cerrar cola' }).click()

    await page.goto('/favorites')
    const shuffle = page.getByRole('button', { name: 'Reproducir esta colección en aleatorio', exact: true })
    const download = page.getByRole('button', { name: 'Descargar favoritas', exact: true })
    await expect(shuffle).toBeEnabled()
    await expect(download).toBeEnabled()
    expect(await shuffle.evaluate(el => getComputedStyle(el).color)).toBe(variant.ink)
    expect(await download.evaluate(el => getComputedStyle(el).color)).toBe(variant.ink)
  }
})

test('Lila Clay pairs Openfy Rubik with the default font preset and leaves other themes and presets untouched', async ({ page, browser }) => {
  const rubikRequests: string[] = []
  page.on('request', request => {
    if (request.url().includes('rubik-latin-wght')) rubikRequests.push(request.url())
  })

  // Fresh load defaults to Clásico: Rubik must never be requested during load.
  await page.emulateMedia({ colorScheme: 'dark' })
  await openSettings(page)
  await expect(page.locator('html')).not.toHaveAttribute('data-theme')
  await expect(page.locator('html')).toHaveAttribute('data-font-preset', 'openfy')
  expect(rubikRequests).toEqual([])

  // Switching to Lila Clay with the default preset exposes Openfy Rubik on --clay-font-display.
  await clay(page).click()
  await mode(page, 'Oscuro').click()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'clay')
  await expect(page.locator('html')).toHaveAttribute('data-font-preset', 'openfy')
  await expect.poll(() =>
    page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue('--clay-font-display')),
  ).toContain('Openfy Rubik')

  await mode(page, 'Claro').click()
  await expect(page.locator('html')).toHaveAttribute('data-mode', 'light')
  await expect.poll(() =>
    page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue('--clay-font-display')),
  ).toContain('Openfy Rubik')

  // Choosing any non-default font preset removes Rubik from --clay-font-display.
  await page.getByRole('tab', { name: 'Fuente', exact: true }).click()
  const fontRadio = (name: RegExp) => page.getByRole('radiogroup', { name: 'Fuente' }).getByRole('radio', { name })
  await fontRadio(/^Sistema/).click()
  await expect(page.locator('html')).toHaveAttribute('data-font-preset', 'system')
  await expect.poll(() =>
    page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue('--clay-font-display')),
  ).not.toContain('Rubik')

  // Reloading keeps the preset attribute early from the boot script and still omits Rubik.
  await page.reload()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'clay')
  await expect(page.locator('html')).toHaveAttribute('data-font-preset', 'system')
  await expect.poll(() =>
    page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue('--clay-font-display')),
  ).not.toContain('Rubik')

  // Restoring the default preset brings Openfy Rubik back; switching back to Clásico and reloading still never requests the font.
  await fontRadio(/^Openfy/).click()
  await expect(page.locator('html')).toHaveAttribute('data-font-preset', 'openfy')
  await expect.poll(() =>
    page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue('--clay-font-display')),
  ).toContain('Openfy Rubik')

  await page.getByRole('tab', { name: 'Tema', exact: true }).click()
  await classic(page).click()
  await mode(page, 'Oscuro').click()
  await expect(page.locator('html')).not.toHaveAttribute('data-theme')
  // Verify on a fresh context (no renderer MemoryCache from earlier Lila Clay steps) that Clásico never requests Rubik.
  const ctx = await browser.newContext({ baseURL: test.info().project.use.baseURL, storageState: await page.context().storageState() })
  try {
    const fresh = await ctx.newPage()
    const freshRubik: string[] = []
    fresh.on('request', r => { if (r.url().includes('rubik-latin-wght')) freshRubik.push(r.url()) })
    await fresh.emulateMedia({ colorScheme: 'dark' })
    await openSettings(fresh)
    await expect(fresh.locator('html')).not.toHaveAttribute('data-theme')
    expect(freshRubik).toEqual([])
  } finally {
    await ctx.close()
  }
})

test.describe('Lila Clay tinted album chrome', () => {
  test.use({ serviceWorkers: 'block' })

  test('Lila Clay album page chrome follows the album tint instead of fixed purple', async ({ page }, info) => {
    const hexToRgb = (hex: string) => {
      const n = Number.parseInt(hex.slice(1), 16)
      return `rgb(${(n >> 16) & 255}, ${(n >> 8) & 255}, ${n & 255})`
    }
    const expected = clayTint(albumTint('#00FF00').background)
    const expectedRaised = hexToRgb(expected.raised)
    const expectedSurface = hexToRgb(expected.surface)
    const expectedWell = hexToRgb(expected.well)

    await page.route('**/api/music/recommendations**', route => route.fulfill({ json: { songs: [], generatedAt: 0, stale: false, error: null } }))
    await page.route('**/api/music/albums/MPREclaygreen1*', route => route.fulfill({
      json: {
        id: 'MPREclaygreen1',
        title: 'Álbum Verde',
        artists: [{ id: 'UCgreen', name: 'Artista Verde' }],
        artwork: null,
        year: 2024,
        songs: [
          { videoId: 'green1', title: 'Pista Verde', artists: ['Artista Verde'], album: 'Álbum Verde', albumId: 'MPREclaygreen1', artwork: null, duration: 180 },
        ],
      },
    }))
    await page.route('**/api/albums/presentation', route => route.fulfill({
      json: {
        colors: { background: '#00FF00', text1: null, text2: null, text3: null, text4: null },
        motion: { status: 'none' },
      },
    }))

    await openSettings(page)
    await clay(page).click()

    for (const modeLabel of ['Oscuro', 'Claro'] as const) {
      await openSettings(page)
      await mode(page, modeLabel).click()
      await page.goto('/music/album/MPREclaygreen1')
      await expect(page.locator('.album-page')).toBeVisible()
      await expect(page.locator('html')).toHaveClass(/\bpage-chrome\b/)

      if (info.project.name === 'chromium') {
        const sidebar = page.locator('.sidebar')
        const topbar = page.locator('.topbar')
        await expect.poll(() => sidebar.evaluate(el => getComputedStyle(el).backgroundColor)).toBe(expectedRaised)
        await expect.poll(() => topbar.evaluate(el => getComputedStyle(el).backgroundColor)).toBe(expectedSurface)
        expect(await sidebar.evaluate(el => getComputedStyle(el).backgroundColor)).not.toBe('rgb(58, 47, 85)')
      } else {
        const dock = page.locator('.mobile-nav')
        const search = page.locator('.topbar .search-field')
        await expect.poll(() => dock.evaluate(el => getComputedStyle(el).backgroundColor)).toBe(expectedRaised)
        await expect.poll(() => search.evaluate(el => getComputedStyle(el).backgroundColor)).toBe(expectedWell)
        expect(await dock.evaluate(el => getComputedStyle(el).backgroundColor)).not.toBe('rgb(58, 47, 85)')
      }
    }
  })
})

test.describe('per-style colour palette', () => {
  const rootAccent = (page: Page) => page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue('--accent').trim().toLowerCase())
  const contractAccent = (style: string, mode: string, name: string) =>
    paletteContract.cases.find(c => c.style === style && c.mode === mode && c.name === name)!.values.accent.toLowerCase()

  test('preset recolours :root --accent, remembers colour per style, updates colour logo, and keeps >=44px targets', async ({ page }) => {
    await page.emulateMedia({ colorScheme: 'dark' })
    await openSettings(page)

    // Clásico has no colour row.
    await expect(page.getByRole('radiogroup', { name: /^Color de / })).toHaveCount(0)

    // Pick Glass -> Azul.
    await lila(page).click()
    await mode(page, 'Oscuro').click()
    const glassGroup = page.getByRole('radiogroup', { name: 'Color de Glass' })
    await expect(glassGroup).toBeVisible()
    const swatches = glassGroup.getByRole('radio')
    await expect(swatches).toHaveCount(13)

    // Touch targets must be >= 44x44 CSS px at every width.
    for (const index of [0, 2, 12]) {
      const box = (await swatches.nth(index).boundingBox())!
      expect(box.width).toBeGreaterThanOrEqual(44)
      expect(box.height).toBeGreaterThanOrEqual(44)
    }

    const expectedGlassBlue = contractAccent('glass', 'dark', 'blue')
    const expectedClayLilac = contractAccent('clay', 'dark', 'lilac')

    await glassGroup.getByRole('radio', { name: 'Azul', exact: true }).click()
    await expect(glassGroup.getByRole('radio', { name: 'Azul', exact: true })).toHaveAttribute('aria-checked', 'true')
    await expect.poll(() => rootAccent(page)).toBe(expectedGlassBlue)
    await expect(lila(page)).toContainText('Azul')
    await expect(page.locator('.color-row-active')).toHaveText('Glass: Azul')
    // Non-Lila colour logo switches favicon to an SVG data URL.
    await expect(page.locator('link[rel="icon"]').first()).toHaveAttribute('href', /^data:image\/svg\+xml;charset=utf-8,/)

    // Roving tabindex + ArrowRight moves and selects Turquesa, then ArrowLeft back to Azul.
    await glassGroup.getByRole('radio', { name: 'Azul', exact: true }).focus()
    await page.keyboard.press('ArrowRight')
    await expect(glassGroup.getByRole('radio', { name: 'Turquesa', exact: true })).toHaveAttribute('aria-checked', 'true')
    await expect(glassGroup.getByRole('radio', { name: 'Turquesa', exact: true })).toBeFocused()
    await page.keyboard.press('ArrowLeft')
    await expect(glassGroup.getByRole('radio', { name: 'Azul', exact: true })).toHaveAttribute('aria-checked', 'true')

    // Switch to Clay: still Lila (per-style memory).
    await clay(page).click()
    const clayGroup = page.getByRole('radiogroup', { name: 'Color de Clay' })
    await expect(clayGroup.getByRole('radio', { name: 'Lila', exact: true })).toHaveAttribute('aria-checked', 'true')
    await expect.poll(() => rootAccent(page)).toBe(expectedClayLilac)
    await expect(clay(page)).toContainText('Lila')
    await expect(lila(page)).toContainText('Azul')

    // Switch back to Glass: remembers Azul.
    await lila(page).click()
    await expect(glassGroup.getByRole('radio', { name: 'Azul', exact: true })).toHaveAttribute('aria-checked', 'true')
    await expect.poll(() => rootAccent(page)).toBe(expectedGlassBlue)
  })

  test('Personalizado hex apply validates input and shows the adjusted notice for #1A237E only, never for presets', async ({ page }) => {
    await page.emulateMedia({ colorScheme: 'light' })
    await openSettings(page)
    await clay(page).click()
    await mode(page, 'Claro').click()

    const clayGroup = page.getByRole('radiogroup', { name: 'Color de Clay' })
    // Even for Clay light presets where the engine adjusts contrast (e.g. Azul), the notice must NOT show.
    await clayGroup.getByRole('radio', { name: 'Azul', exact: true }).click()
    await expect(page.getByText('Ajustamos el tono para que todo se lea bien')).toHaveCount(0)

    // Open Personalizado: starts from Azul's seed.
    await clayGroup.getByRole('radio', { name: 'Personalizado', exact: true }).click()
    const hexInput = page.getByRole('textbox', { name: 'Código hex' })
    await expect(hexInput).toBeVisible()
    const beforeAccent = await rootAccent(page)

    // Invalid hex shows inline error and does not change the colour.
    await hexInput.fill('ZZZZZZ')
    await page.getByRole('button', { name: 'Aplicar', exact: true }).click()
    await expect(page.getByRole('alert')).toContainText('Escribe un color como #1A237E')
    expect(await rootAccent(page)).toBe(beforeAccent)

    // Valid custom hex #1A237E applies and shows the adjusted notice in a polite live region.
    const expectedNavyAccent = contractAccent('clay', 'light', 'navy')
    await hexInput.fill('#1A237E')
    await page.getByRole('button', { name: 'Aplicar', exact: true }).click()
    await expect.poll(() => rootAccent(page)).toBe(expectedNavyAccent)
    const liveNotice = page.locator('.custom-adjusted-region')
    await expect(liveNotice).toContainText('Ajustamos el tono para que todo se lea bien')
    await expect(clay(page)).toContainText('Personalizado')

    // Picking a preset closes the custom panel and never shows the adjusted notice.
    await clayGroup.getByRole('radio', { name: 'Menta', exact: true }).click()
    await expect(page.getByText('Ajustamos el tono para que todo se lea bien')).toHaveCount(0)
  })

  test('reloading keeps the chosen colour before hydration with #openfy-palette and no Lila flash', async ({ page }) => {
    await page.emulateMedia({ colorScheme: 'dark' })
    await openSettings(page)
    await lila(page).click()
    await mode(page, 'Oscuro').click()
    await page.getByRole('radiogroup', { name: 'Color de Glass' }).getByRole('radio', { name: 'Azul', exact: true }).click()
    const expectedAccent = contractAccent('glass', 'dark', 'blue')
    await expect.poll(() => rootAccent(page)).toBe(expectedAccent)

    // Block Nuxt JS and reload: only the boot script runs, so #openfy-palette must exist right after domcontentloaded.
    await page.route('**/_nuxt/**', route => route.abort())
    await page.goto('/settings/personalization', { waitUntil: 'domcontentloaded' })
    const earlyState = await page.evaluate(() => {
      const styleTag = document.getElementById('openfy-palette')
      return {
        hasStyle: Boolean(styleTag && styleTag.textContent && styleTag.textContent.includes('--accent:')),
        accent: getComputedStyle(document.documentElement).getPropertyValue('--accent').trim().toLowerCase(),
        theme: document.documentElement.dataset.theme,
      }
    })
    expect(earlyState.theme).toBe('glass')
    expect(earlyState.hasStyle).toBe(true)
    expect(earlyState.accent).toBe(expectedAccent)
  })
})

test('shows the Colorful credit legend in Personalización across tabs and locales', async ({ page }) => {
  await openSettings(page)
  const creditEs = page.locator('.personalization-credit')
  await expect(creditEs).toHaveText('Colorful nació de una idea de Mía Rodriz')

  await page.getByRole('tab', { name: 'Idioma' }).click()
  await expect(creditEs).toHaveText('Colorful nació de una idea de Mía Rodriz')

  await page.getByRole('radiogroup', { name: 'Idioma' }).locator('[data-value="en-US"]').click()
  await expect(creditEs).toHaveText('Colorful started from an idea by Mía Rodriz')
})

import { test, expect } from '@playwright/test'
import { isPhone } from '../helpers/ui'

test.describe('Settings hub, subpages and personalization tabs', () => {
  test('offers an editable email and a visible fallback address', async ({ page }) => {
    await page.goto('/settings')
    const report = page.getByRole('region', { name: 'Reportar un error' })
    await expect(report.getByText('leliezerrivera@gmail.com')).toBeVisible()
    const link = report.getByRole('link', { name: 'Abrir correo' })
    const url = new URL((await link.getAttribute('href'))!)
    expect(url.protocol).toEqual('mailto:')
    expect(url.pathname).toEqual('leliezerrivera@gmail.com')
    expect([...url.searchParams.keys()]).toEqual(['subject', 'body'])
    expect(url.searchParams.get('subject')).toBe('[Openfy · Web] Reportar un error')
    const release = await page.locator('.settings-version').innerText()
    expect(url.searchParams.get('body')).toContain('Web · ' + release.replace(/ · (\d+)$/, ' ($1)'))
    expect(url.searchParams.get('body')).toContain('¿Qué pasó?')
  })

  test('shows version, dynamic summaries, and navigates hub <-> subpages with DetailBar and browser history', async ({ page }, info) => {
    await page.goto('/settings')
    await expect(page.getByRole('heading', { level: 1, name: 'Ajustes', exact: true })).toBeVisible()
    await expect(page.locator('.settings-version')).toContainText('Openfy ')

    const persRow = page.locator('.settings-category-row', { hasText: 'Personalización' })
    const libRow = page.locator('.settings-category-row', { hasText: 'Tu biblioteca personal' })
    const eqRow = page.locator('.settings-category-row', { hasText: 'Ecualizador' })

    await expect(persRow.locator('.settings-category-icon svg')).toBeVisible()
    await expect(libRow.locator('.settings-category-icon svg')).toBeVisible()
    await expect(eqRow.locator('.settings-category-icon svg')).toBeVisible()
    await expect(persRow.locator('.settings-category-summary')).toHaveText('Clásico · Sistema')
    await expect(libRow.locator('.settings-category-summary')).toHaveText('Conectado')
    await expect(libRow.locator('.settings-category-summary')).toHaveClass(/is-accent/)
    await expect(eqRow.locator('.settings-category-summary')).toHaveText('Desactivado')
    await expect(eqRow.locator('.settings-category-summary')).not.toHaveClass(/is-accent/)

    // Enable equalizer with Rock preset and verify dynamic accented summary in Hub.
    await eqRow.click()
    await expect(page).toHaveURL(/\/settings\/equalizer$/)
    await expect(page.locator('.settings-detail-bar .detail-back')).toBeVisible()
    await expect(page.getByRole('heading', { level: 1, name: 'Ecualizador', exact: true })).toBeVisible()
    if (!isPhone(info)) {
      await expect(page.locator('.sidebar footer a')).toHaveClass(/current/)
    }

    await page.locator('#ecualizador select').selectOption('rock')
    await page.locator('.settings-detail-bar .detail-back').click()
    await expect(page).toHaveURL(/\/settings$/)
    await expect(eqRow.locator('.settings-category-summary')).toHaveText('Rock')
    await expect(eqRow.locator('.settings-category-summary')).toHaveClass(/is-accent/)

    // Change theme + mode and verify Personalización summary updates in Hub.
    await persRow.click()
    await expect(page).toHaveURL(/\/settings\/personalization$/)
    await page.getByRole('button', { name: /^Glass\b/ }).click()
    await page.getByRole('radiogroup', { name: 'Modo' }).getByRole('radio', { name: 'Claro' }).click()

    await page.goBack()
    await expect(page).toHaveURL(/\/settings$/)
    await expect(persRow.locator('.settings-category-summary')).toHaveText('Glass · Claro')

    await page.goForward()
    await expect(page).toHaveURL(/\/settings\/personalization$/)
  })

  test('switches Personalización tabs via ?tab= without polluting browser history', async ({ page }, info) => {
    await page.goto('/settings')
    await page.locator('.settings-category-row', { hasText: 'Personalización' }).click()
    await expect(page).toHaveURL(/\/settings\/personalization$/)

    const tabs = page.locator('.settings-personalization-tabs')
    const themeTab = tabs.getByRole('tab', { name: 'Tema' })
    const logoTab = tabs.getByRole('tab', { name: 'Logotipo' })
    const fontTab = tabs.getByRole('tab', { name: 'Fuente' })
    const languageTab = tabs.getByRole('tab', { name: 'Idioma' })

    await expect(tabs).toHaveAttribute('role', 'tablist')
    await expect(themeTab).toHaveAttribute('aria-selected', 'true')
    await expect(themeTab).toHaveAttribute('tabindex', '0')
    await expect(logoTab).toHaveAttribute('tabindex', '-1')
    await expect(page.getByRole('tabpanel')).toHaveAttribute('aria-labelledby', (await themeTab.getAttribute('id'))!)
    if (!isPhone(info)) {
      await expect(tabs.locator('> .motion-pill')).toBeAttached()
    }

    // Keyboard navigation follows WAI-ARIA tablist pattern (ArrowRight/ArrowLeft/Home/End).
    await themeTab.focus()
    await page.keyboard.press('ArrowRight')
    await expect(page).toHaveURL(/\/settings\/personalization\?tab=logo$/)
    await expect(logoTab).toHaveAttribute('aria-selected', 'true')
    await expect(logoTab).toHaveAttribute('tabindex', '0')
    await expect(logoTab).toBeFocused()

    await page.keyboard.press('End')
    await expect(page).toHaveURL(/\/settings\/personalization\?tab=language$/)
    await expect(languageTab).toHaveAttribute('aria-selected', 'true')
    await expect(languageTab).toBeFocused()

    await page.keyboard.press('Home')
    await expect(page).toHaveURL(/\/settings\/personalization\?tab=theme$/)
    await expect(themeTab).toHaveAttribute('aria-selected', 'true')
    await expect(themeTab).toBeFocused()

    // Reduced motion removes .motion-pill cleanly and restores it when motion returns.
    await page.emulateMedia({ reducedMotion: 'reduce' })
    await expect(tabs.locator('> .motion-pill')).toHaveCount(0)
    await page.emulateMedia({ reducedMotion: 'no-preference' })
    if (!isPhone(info)) {
      await expect(tabs.locator('> .motion-pill')).toBeAttached()
    }

    await logoTab.click()
    await expect(page).toHaveURL(/\/settings\/personalization\?tab=logo$/)
    await expect(page.getByRole('heading', { name: 'Logotipo', exact: true })).toBeVisible()

    await fontTab.click()
    await expect(page).toHaveURL(/\/settings\/personalization\?tab=font$/)
    await expect(page.getByRole('heading', { name: 'Fuente', exact: true })).toBeVisible()

    await languageTab.click()
    await expect(page).toHaveURL(/\/settings\/personalization\?tab=language$/)
    await expect(page.locator('.theme-live-preview')).toBeVisible()
    await expect(page.getByRole('radiogroup', { name: 'Idioma' })).toBeVisible()

    // Reloading preserves the selected tab.
    await page.reload()
    await expect(tabs.getByRole('tab', { name: 'Idioma' })).toHaveAttribute('aria-selected', 'true')
    await expect(page.getByRole('radiogroup', { name: 'Idioma' })).toBeVisible()

    // Back returns straight to /settings Hub because tabs use router.replace.
    await page.locator('.settings-detail-bar .detail-back').click()
    await expect(page).toHaveURL(/\/settings$/)
  })

  test('DetailBar falls back to /settings on cold start and returns to underlying page from expanded player', async ({ page }) => {
    await page.goto('/settings/personalization')
    const back = page.locator('.settings-detail-bar .detail-back')
    await expect(back).toContainText('Ajustes')
    await back.click()
    await expect(page).toHaveURL(/\/settings$/)

    // Opening equalizer from expanded player's SongActionsSheet replaces the overlay entry; Back returns to /library.
    await page.evaluate(async () => {
      const db = await new Promise<IDBDatabase>((resolve, reject) => {
        const req = indexedDB.open('openfy')
        req.onsuccess = () => resolve(req.result)
        req.onerror = () => reject(req.error)
      })
      const queue = [{ source: 'youtube', queueId: 'hub-eq', song: { videoId: 'abcdefghijk', title: 'Prueba Hub', artists: ['Openfy'], album: null, artwork: null, duration: 120 } }]
      const tx = db.transaction('snapshots', 'readwrite')
      tx.objectStore('snapshots').put({ key: 'playback', value: { version: 3, queue, originalOrder: ['hub-eq'], index: 0, position: 0, volume: 0, repeat: 'off', shuffle: false } })
      await new Promise<void>((resolve, reject) => { tx.oncomplete = () => resolve(); tx.onerror = () => reject(tx.error) })
      db.close()
    })
    await page.goto('/library')
    await page.getByRole('button', { name: 'Abrir reproductor ampliado' }).click()
    await page.getByRole('button', { name: 'Opciones de la canción en reproductor ampliado' }).click()
    await page.getByRole('button', { name: 'Abrir ecualizador' }).click()
    await expect(page).toHaveURL(/\/settings\/equalizer$/)
    await expect(page.locator('.settings-detail-bar .detail-back')).toContainText('Tu biblioteca')
    await page.locator('.settings-detail-bar .detail-back').click()
    await expect(page).toHaveURL(/\/library$/)
  })

  test('redirects legacy /settings#ecualizador and unknown subpages', async ({ page }) => {
    await page.goto('/settings#ecualizador')
    await expect(page).toHaveURL(/\/settings\/equalizer$/)
    await expect(page.locator('#ecualizador')).toBeVisible()

    await page.goto('/settings/does-not-exist')
    await expect(page).toHaveURL(/\/settings$/)
    await expect(page.locator('.settings-hub-card')).toBeVisible()
  })
})

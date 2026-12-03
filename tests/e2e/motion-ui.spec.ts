import { test, expect, type Page, type APIRequestContext } from '@playwright/test'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve, sep } from 'node:path'
import { generateAudio } from '../helpers/audio'
import type { Library, Track } from '../../shared/types/music'
import { importButton, isPhone } from '../helpers/ui'

let directory: string
let testTracks: Track[] = []
const titles = ['Gotas de cristal', 'Brillo líquido']

async function importTrack(request: APIRequestContext, title: string, frequency: number) {
  const filename = `${title}.m4a`
  const filePath = join(directory, filename)
  generateAudio(filePath, { format: 'aac', duration: 30, frequency })
  const response = await request.post(`/api/imports?filename=${encodeURIComponent(filename)}`, {
    data: await readFile(filePath),
    headers: { 'Content-Type': 'application/octet-stream' },
  })
  expect(response.status()).toBe(202)
  const job = await response.json()
  await expect.poll(async () => (await (await request.get('/api/imports')).json()).find((item: { id: string }) => item.id === job.id)?.state).toMatch(/complete|duplicate/)
  const library = await (await request.get('/api/library')).json() as Library
  return library.tracks.find(item => item.title === title)!
}

async function dispatchTouch(page: Page, selector: string, type: string, x: number, y: number, pointerId = 9) {
  await page.locator(selector).first().dispatchEvent(type, {
    pointerType: 'touch',
    pointerId,
    isPrimary: true,
    button: 0,
    buttons: type === 'pointerup' || type === 'pointercancel' ? 0 : 1,
    clientX: x,
    clientY: y,
    bubbles: true,
  })
}

async function waitForReady(page: Page, path: string) {
  await page.goto(path)
  await expect(importButton(page)).toBeEnabled()
  await expect(page.getByTestId('startup-screen')).toHaveCount(0)
}

async function dismissReleaseNotesIfOpen(page: Page) {
  const done = page.locator('.release-notes-done')
  if (await done.isVisible().catch(() => false)) {
    await done.click()
    await expect(done).toBeHidden()
  }
}

async function clickMotionSwitch(page: Page) {
  await dismissReleaseNotesIfOpen(page)
  const label = page.locator('label.switch', { has: page.getByLabel('Activar animaciones de interfaz') })
  await label.evaluate(el => el.scrollIntoView({ block: 'center', inline: 'nearest' }))
  await label.click()
}

test.beforeAll(async ({ request }) => {
  directory = await mkdtemp(join(tmpdir(), 'openfy-motion-e2e-'))
  testTracks = []
  for (const [i, title] of titles.entries()) {
    testTracks.push(await importTrack(request, title, 360 + i * 50))
  }
})

test.afterAll(async () => {
  if (!directory) return
  expect(resolve(directory).startsWith(resolve(tmpdir()) + sep)).toBe(true)
  await rm(directory, { recursive: true, force: true })
})

test('defaults data-motion-ui="on" and data-surface="liquid" before hydration', async ({ page }) => {
  await page.addInitScript(() => {
    document.addEventListener('DOMContentLoaded', () => {
      const ds = document.documentElement.dataset
      ;(window as unknown as { motionAtLoad?: unknown }).motionAtLoad = {
        motionUi: ds.motionUi,
        surface: ds.surface,
      }
    })
  })
  await page.route('**/_nuxt/**', route => route.abort())
  await page.goto('/settings', { waitUntil: 'domcontentloaded' })
  const atLoad = await page.evaluate(() => (window as unknown as { motionAtLoad?: unknown }).motionAtLoad)
  expect(atLoad).toEqual({ motionUi: 'on', surface: 'liquid' })
  await expect(page.locator('html')).toHaveAttribute('data-motion-ui', 'on')
  await expect(page.locator('html')).toHaveAttribute('data-surface', 'liquid')
})

test('toggles "Animaciones de interfaz" OFF, persists across reload, and restores ON', async ({ page }) => {
  await waitForReady(page, '/settings/playback')
  const toggle = page.getByLabel('Activar animaciones de interfaz')
  await expect(toggle).toBeChecked()
  await expect(page.locator('html')).toHaveAttribute('data-motion-ui', 'on')

  await clickMotionSwitch(page)
  await expect(toggle).not.toBeChecked()
  await expect(page.locator('html')).toHaveAttribute('data-motion-ui', 'off')

  await page.reload()
  await expect(importButton(page)).toBeEnabled()
  await expect(page.getByTestId('startup-screen')).toHaveCount(0)
  await expect(page.locator('html')).toHaveAttribute('data-motion-ui', 'off')
  await expect(page.getByLabel('Activar animaciones de interfaz')).not.toBeChecked()

  await clickMotionSwitch(page)
  await expect(page.locator('html')).toHaveAttribute('data-motion-ui', 'on')
})

test('survives localStorage SecurityError fallback cleanly', async ({ page }) => {
  const pageErrors: string[] = []
  page.on('pageerror', err => pageErrors.push(err.message))
  await page.addInitScript(() => {
    const err = new DOMException('Storage blocked', 'SecurityError')
    const origGet = Storage.prototype.getItem
    const origSet = Storage.prototype.setItem
    Storage.prototype.getItem = function (key: string) {
      if (key === 'openfy-motion-ui') throw err
      return origGet.call(this, key)
    }
    Storage.prototype.setItem = function (key: string, value: string) {
      if (key === 'openfy-motion-ui') throw err
      return origSet.call(this, key, value)
    }
  })
  await waitForReady(page, '/settings/playback')
  await expect(page.locator('html')).toHaveAttribute('data-motion-ui', 'on')
  await expect(page.locator('html')).toHaveAttribute('data-surface', 'liquid')
  await clickMotionSwitch(page)
  await expect(page.locator('html')).toHaveAttribute('data-motion-ui', 'off')
  expect(pageErrors).toEqual([])
})

test('respects OS prefers-reduced-motion override and restores on no-preference', async ({ page }) => {
  await waitForReady(page, '/settings/playback')
  await expect(page.locator('html')).toHaveAttribute('data-motion-ui', 'on')

  await page.emulateMedia({ reducedMotion: 'reduce' })
  await expect(page.locator('html')).toHaveAttribute('data-motion-ui', 'off')

  await page.emulateMedia({ reducedMotion: 'no-preference' })
  await expect(page.locator('html')).toHaveAttribute('data-motion-ui', 'on')
})

test('keeps data-surface="liquid" on Clásico and Lila Glass themes', async ({ page }) => {
  await waitForReady(page, '/settings/personalization')
  await expect(page.locator('html')).toHaveAttribute('data-surface', 'liquid')
  await page.getByRole('button', { name: /^Lila Glass/ }).click()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'lilac-glass')
  await expect(page.locator('html')).toHaveAttribute('data-surface', 'liquid')
  await page.getByRole('button', { name: /^Clásico/ }).click()
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'classic')
  await expect(page.locator('html')).toHaveAttribute('data-surface', 'liquid')
})

test.describe('mobile Liquid Glass droplet & touch motion', () => {
  test.use({ serviceWorkers: 'block' })
  test.beforeEach(async ({}, info) => {
    test.skip(!isPhone(info), 'Phone shell only')
  })

  test('drags Liquid Glass droplet across tabs, allows normal tap, aborts on vertical scroll, and disables when Motion UI is OFF', async ({ page }) => {
    await waitForReady(page, '/library')
    const nav = page.locator('.mobile-nav')
    const droplet = nav.locator('.nav-droplet')
    await expect(nav).toHaveClass(/has-droplet/)
    await expect(droplet).toBeVisible()
    await expect(droplet.locator('.nav-droplet-lens')).toBeAttached()
    await expect(droplet.locator('.nav-droplet-rim')).toBeAttached()
    await expect(droplet.locator('.nav-droplet-specular')).toBeAttached()

    // Ensure zero nested backdrop-filter on droplet layers.
    const dropletFilters = await droplet.evaluate(el => {
      const layers = [el, ...el.querySelectorAll('span')]
      return layers.map(node => {
        const s = getComputedStyle(node)
        return s.backdropFilter || (s as unknown as { webkitBackdropFilter?: string }).webkitBackdropFilter || 'none'
      })
    })
    for (const f of dropletFilters) expect(f).toBe('none')

    const navBox = (await nav.boundingBox())!
    const homeLink = nav.getByRole('link', { name: 'Inicio' })
    const searchLink = nav.getByRole('link', { name: 'Buscar' })
    const libraryLink = nav.getByRole('link', { name: 'Tu biblioteca' })
    const libBox = (await libraryLink.boundingBox())!
    const searchBox = (await searchLink.boundingBox())!
    const homeBox = (await homeLink.boundingBox())!

    // 1. Vertical gesture (dy > 16) aborts droplet drag cleanly and stays on /library.
    const startY = libBox.y + libBox.height / 2
    await dispatchTouch(page, '.mobile-nav', 'pointerdown', libBox.x + libBox.width / 2, startY, 11)
    await dispatchTouch(page, '.mobile-nav', 'pointermove', libBox.x + libBox.width / 2 + 2, startY - 24, 11)
    await expect(droplet).not.toHaveClass(/is-dragging/)
    await dispatchTouch(page, '.mobile-nav', 'pointerup', libBox.x + libBox.width / 2 + 2, startY - 24, 11)
    await expect(page).toHaveURL(/\/library$/)

    // 2. Horizontal drag from Tu biblioteca -> Buscar enters .is-dragging and navigates with data-nav="tab-drag".
    await dispatchTouch(page, '.mobile-nav', 'pointerdown', libBox.x + libBox.width / 2, startY, 12)
    await dispatchTouch(page, '.mobile-nav', 'pointermove', libBox.x + libBox.width / 2 - 20, startY, 12)
    await expect(droplet).toHaveClass(/is-dragging/)
    await dispatchTouch(page, '.mobile-nav', 'pointermove', searchBox.x + searchBox.width / 2, startY, 12)
    await expect(searchLink).toHaveClass(/is-hovered/)
    await dispatchTouch(page, '.mobile-nav', 'pointerup', searchBox.x + searchBox.width / 2, startY, 12)

    await expect(page).toHaveURL(/\/search$/)
    await expect(page.locator('html')).toHaveAttribute('data-nav', 'tab-drag')
    await expect(searchLink).toHaveClass(/current/)
    await expect(droplet).not.toHaveClass(/is-dragging/)

    // 3. Normal tap still works directly.
    await homeLink.click()
    await expect(page).toHaveURL(/\/$/)
    await expect(homeLink).toHaveClass(/current/)
    expect(navBox.width).toBeGreaterThan(200)
    expect(homeBox.width).toBeGreaterThanOrEqual(44)

    // 4. Turning Motion UI OFF disables and hides the droplet completely.
    await page.goto('/settings/playback')
    await clickMotionSwitch(page)
    await expect(page.locator('html')).toHaveAttribute('data-motion-ui', 'off')
    await expect(nav).not.toHaveClass(/has-droplet/)
    await expect(droplet).toBeHidden()
  })

  test('disables active well shadow/fill on compact dock in Lila Clay', async ({ page }) => {
    await waitForReady(page, '/settings/personalization')
    await page.getByRole('button', { name: /^Lila Clay/ }).click()
    await expect(page.locator('html')).toHaveAttribute('data-theme', 'lilac-clay')
    await expect(page.locator('html')).not.toHaveAttribute('data-surface')

    await waitForReady(page, '/library')
    await page.evaluate(() => document.querySelector('.app-shell')?.classList.add('dock-compact'))
    const currentTab = page.locator('.app-shell.dock-compact > .mobile-nav a.current')
    await expect(currentTab).toBeVisible()
    const styles = await currentTab.evaluate((el) => {
      const s = getComputedStyle(el)
      return { boxShadow: s.boxShadow, backgroundColor: s.backgroundColor }
    })
    expect(styles.boxShadow).toBe('none')
    expect(styles.backgroundColor).toBe('rgba(0, 0, 0, 0)')
  })

  for (const { label, themeId, variant } of [
    { label: /^Lila Clay/, themeId: 'lilac-clay', variant: 'clay' },
    { label: /^Lila Minimal/, themeId: 'lilac-minimal', variant: 'minimal' },
  ] as const) {
    test(`adapts sliding bottom-bar indicator for ${themeId} without data-surface="liquid"`, async ({ page }) => {
      await waitForReady(page, '/settings/personalization')
      await page.getByRole('button', { name: label }).click()
      await expect(page.locator('html')).toHaveAttribute('data-theme', themeId)
      await expect(page.locator('html')).not.toHaveAttribute('data-surface')
      await expect(page.locator('html')).toHaveAttribute('data-motion-ui', 'on')

      await waitForReady(page, '/library')
      await expect(page.locator('.app-shell')).not.toHaveClass(/dock-compact/)
      const nav = page.locator('.mobile-nav')
      const droplet = nav.locator('.nav-droplet')
      await expect(nav).toHaveAttribute('data-droplet-variant', variant)
      await expect(nav).toHaveClass(/has-droplet/)
      await expect(droplet).toBeVisible()
      await expect(droplet.locator('.nav-droplet-rim')).toBeHidden()
      await expect(droplet.locator('.nav-droplet-specular')).toBeHidden()

      const beforeBox = (await droplet.boundingBox())!
      const searchLink = nav.getByRole('link', { name: 'Buscar' })
      await searchLink.click()
      await expect(page).toHaveURL(/\/search$/)
      await expect(searchLink).toHaveClass(/current/)
      await expect.poll(async () => {
        const box = await droplet.boundingBox()
        return box ? Math.abs(box.x - beforeBox.x) : 0
      }).toBeGreaterThan(20)

      await waitForReady(page, '/settings/playback')
      await clickMotionSwitch(page)
      await expect(page.locator('html')).toHaveAttribute('data-motion-ui', 'off')
      await expect(nav).not.toHaveClass(/has-droplet/)
      await expect(droplet).toBeHidden()

      await clickMotionSwitch(page)
      await expect(page.locator('html')).toHaveAttribute('data-motion-ui', 'on')
    })
  }

  test('animates mobile AppDialog bottom-sheet exit, top-of-scroll body drag, and ImmersivePlayer breath/seek/exit', async ({ page }) => {
    await waitForReady(page, '/library')

    // AppDialog mobile exit & top-of-scroll drag handoff.
    await page.getByRole('button', { name: `Opciones de ${titles[0]}`, exact: true }).first().click()
    const sheet = page.getByRole('dialog', { name: titles[0] })
    await expect(sheet).toBeVisible()

    // Dragging down inside .sheet-body while scrollTop === 0 scrubs --sheet-progress and closes the sheet.
    const bodyBox = (await sheet.locator('.sheet-body').boundingBox())!
    const dragX = bodyBox.x + bodyBox.width / 2
    const dragY = bodyBox.y + 24
    await dispatchTouch(page, 'dialog[open] .sheet-body', 'pointerdown', dragX, dragY, 21)
    await dispatchTouch(page, 'dialog[open] .sheet-body', 'pointermove', dragX, dragY + 52, 21)
    const sheetProgress = await sheet.evaluate(el => el.style.getPropertyValue('--sheet-progress'))
    expect(Number(sheetProgress)).toBeGreaterThan(0)
    expect(Number(sheetProgress)).toBeLessThan(1)
    await dispatchTouch(page, 'dialog[open] .sheet-body', 'pointermove', dragX, dragY + 130, 21)
    await dispatchTouch(page, 'dialog[open] .sheet-body', 'pointerup', dragX, dragY + 130, 21)
    await expect(sheet).toBeHidden()

    // Start playback and verify mini-player swipe up + ImmersivePlayer play/pause cover breath + seek pill expansion + exit.
    await page.getByRole('button', { name: `Reproducir ${titles[0]}`, exact: true }).first().click()
    const miniBar = page.locator('.player-bar')
    await expect(miniBar).toBeVisible()
    const miniBox = (await miniBar.boundingBox())!
    const miniStartX = miniBox.x + 120
    const miniStartY = miniBox.y + miniBox.height / 2
    await dispatchTouch(page, '.player-bar', 'pointerdown', miniStartX, miniStartY, 24)
    await dispatchTouch(page, '.player-bar', 'pointermove', miniStartX, miniStartY - 64, 24)
    await dispatchTouch(page, '.player-bar', 'pointerup', miniStartX, miniStartY - 64, 24)

    const player = page.getByRole('dialog', { name: 'Reproductor ampliado' })
    await expect(player).toBeVisible()

    const seekWrap = player.locator('.immersive-seek')
    const seekInput = seekWrap.locator('input[type="range"]')
    const seekBox = (await seekInput.boundingBox())!
    await dispatchTouch(page, '.immersive-seek input[type="range"]', 'pointerdown', seekBox.x + seekBox.width / 2, seekBox.y + seekBox.height / 2, 22)
    await expect(seekWrap).toHaveClass(/is-seeking/)
    await dispatchTouch(page, '.immersive-seek input[type="range"]', 'pointerup', seekBox.x + seekBox.width / 2, seekBox.y + seekBox.height / 2, 22)
    await expect(seekWrap).not.toHaveClass(/is-seeking/)

    // Pause toggles .is-cover-paused breath state.
    const pauseBtn = player.getByRole('button', { name: 'Pausar en reproductor ampliado', exact: true })
    if (await pauseBtn.isVisible()) {
      await pauseBtn.click()
      await expect(player.locator('.immersive-content')).toHaveClass(/is-cover-paused/)
    }

    await player.getByRole('button', { name: 'Cerrar reproductor ampliado', exact: true }).click()
    await expect(player).toBeHidden()
  })
})

test.describe('desktop Motion UI exit animations', () => {
  test.beforeEach(async ({}, info) => {
    test.skip(isPhone(info), 'Desktop layout only')
  })

  test('runs AppDialog, PlaybackQueue side-panel, and ImmersivePlayer transitions cleanly', async ({ page }) => {
    await waitForReady(page, '/library')

    // Desktop AppDialog open & close.
    await page.getByRole('button', { name: 'Importar música', exact: true }).click()
    const dialog = page.getByRole('dialog', { name: 'Añade tu música' })
    await expect(dialog).toBeVisible()
    await dialog.getByRole('button', { name: 'Cerrar diálogo', exact: true }).click()
    await expect(dialog).toBeHidden()

    // Desktop PlaybackQueue side-panel open & close transition.
    await page.getByRole('button', { name: 'Mostrar cola', exact: true }).click()
    const queue = page.getByRole('complementary', { name: 'Cola de reproducción' })
    await expect(queue).toBeVisible()
    await queue.getByRole('button', { name: 'Cerrar cola', exact: true }).click()
    await expect(queue).toBeHidden()

    // Desktop ImmersivePlayer open & close transition.
    await page.getByRole('button', { name: `Reproducir ${titles[0]}`, exact: true }).first().click()
    await page.getByRole('button', { name: 'Abrir reproductor ampliado', exact: true }).click()
    const immersive = page.getByRole('dialog', { name: 'Reproductor ampliado' })
    await expect(immersive).toBeVisible()
    await immersive.getByRole('button', { name: 'Cerrar reproductor ampliado', exact: true }).click()
    await expect(immersive).toBeHidden()
  })

  test('verifies Lila Clay solid-accent toggle contrast and side-panel transitions', async ({ page }) => {
    await waitForReady(page, '/settings/personalization')
    await page.getByRole('button', { name: /^Lila Clay/ }).click()
    await expect(page.locator('html')).toHaveAttribute('data-theme', 'lilac-clay')
    await waitForReady(page, '/settings/playback')

    const toggleInfo = await page.evaluate(() => {
      const input = document.querySelector('input[aria-label="Activar animaciones de interfaz"]') as HTMLInputElement | null
      const track = input?.nextElementSibling as HTMLElement | null
      if (!input || !track) return null

      const probe = document.createElement('span')
      probe.style.backgroundColor = 'var(--accent)'
      document.body.appendChild(probe)
      const accentRgb = getComputedStyle(probe).backgroundColor
      probe.remove()

      const trackStyle = getComputedStyle(track)
      const thumbStyle = getComputedStyle(track, '::before')
      return {
        checked: input.checked,
        accentRgb,
        trackBg: trackStyle.backgroundColor,
        thumbBg: thumbStyle.backgroundColor,
        thumbBoxShadow: thumbStyle.boxShadow,
      }
    })

    expect(toggleInfo).not.toBeNull()
    expect(toggleInfo!.checked).toBe(true)
    expect(toggleInfo!.trackBg).toBe(toggleInfo!.accentRgb)
    expect(toggleInfo!.thumbBg).not.toBe(toggleInfo!.trackBg)
    expect(toggleInfo!.thumbBoxShadow).not.toContain('rgb(187, 168, 240)')

    const parseRgb = (value: string) => {
      const m = value.match(/rgba?\((\d+),\s*(\d+),\s*(\d+)/)
      return m ? [Number(m[1]), Number(m[2]), Number(m[3])] : [0, 0, 0]
    }
    const luminance = (rgb: number[]) => {
      const [r, g, b] = rgb.map((c) => {
        const s = c / 255
        return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4
      })
      return 0.2126 * r! + 0.7152 * g! + 0.0722 * b!
    }
    const la = luminance(parseRgb(toggleInfo!.trackBg))
    const lb = luminance(parseRgb(toggleInfo!.thumbBg))
    const contrast = (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05)
    expect(contrast).toBeGreaterThanOrEqual(3)

    const sidePanelTransition = await page.evaluate(() => {
      const el = document.createElement('aside')
      el.className = 'side-panel lyrics-panel side-panel-enter-active'
      document.body.appendChild(el)
      const props = getComputedStyle(el).transitionProperty.split(',').map(p => p.trim())
      el.remove()
      return props
    })
    expect(sidePanelTransition).toContain('opacity')
    expect(sidePanelTransition).toContain('transform')
  })
})

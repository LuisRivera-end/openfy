import { test, expect, type Page } from '@playwright/test'

const release = {
  tag_name: 'v9.8.7-build.123',
  html_url: 'https://github.com/LuisRivera-end/openfy/releases/tag/v9.8.7-build.123',
  published_at: '2026-11-18T07:11:38Z',
  assets: [
    { name: 'Openfy-9.8.7-123-release.apk', size: 52428800, browser_download_url: 'https://example.test/Openfy-9.8.7-123-release.apk' },
    { name: 'Openfy-ios.ipa', size: 15728640, browser_download_url: 'https://example.test/Openfy-ios.ipa' },
    { name: 'openfy-android-update.json', size: 900, browser_download_url: 'https://example.test/openfy-android-update.json' },
    { name: 'Openfy-Setup-9.8.7-123-x64.exe', size: 157286400, browser_download_url: 'https://example.test/Openfy-Setup-9.8.7-123-x64.exe' },
    { name: 'Openfy-9.8.7-123-linux-x64.tar.gz', size: 104857600, browser_download_url: 'https://example.test/Openfy-9.8.7-123-linux-x64.tar.gz' },
    { name: 'Openfy-9.8.7-123-linux-arm64.tar.gz', size: 99614720, browser_download_url: 'https://example.test/Openfy-9.8.7-123-linux-arm64.tar.gz' },
    { name: 'SHA256SUMS.txt', size: 300, browser_download_url: 'https://example.test/SHA256SUMS.txt' }
  ]
}

const API = 'https://api.github.com/repos/LuisRivera-end/openfy/releases/latest'
const BETA = /^https:\/\/api\.github\.com\/repos\/LuisRivera-end\/openfy\/releases\?per_page=30$/
const mockRelease = (page: Page) => page.route(API, route => route.fulfill({ json: release }))
// No test asks the real GitHub for the Mac beta. The ones that need it add their own route.
test.beforeEach(({ page }) => page.route(BETA, route => route.fulfill({ json: [] })))

test('Spanish page renders the hero and links to English', async ({ page }) => {
  await mockRelease(page)
  await page.goto('/')
  await expect(page.locator('html')).toHaveAttribute('lang', 'es')
  await expect(page.locator('#footer')).toContainText('Android e iOS bajo GPLv3 · Resto bajo MIT')
  await expect(page.locator('#hero-title')).toContainText('Toda tu música')
  await expect(page.locator('.nav-lang')).toHaveAttribute('href', './en/')
  for (const id of ['features', 'library', 'lyrics', 'offline', 'car', 'big-picture', 'more', 'privacy', 'how', 'download', 'faq', 'news']) await expect(page.locator(`#${id}`)).toHaveCount(1)
})

test('English page uses the English dictionary', async ({ page }) => {
  await mockRelease(page)
  await page.goto('/en/')
  await expect(page.locator('html')).toHaveAttribute('lang', 'en')
  await expect(page.locator('#footer')).toContainText('Android and iOS under GPLv3 · Rest under MIT')
  await expect(page).toHaveTitle(/Your music/)
  await expect(page.locator('#hero-title')).toContainText('All your music')
})

test('download buttons resolve the latest release assets', async ({ page }) => {
  await mockRelease(page)
  await page.goto('/')
  const download = page.locator('#download')
  await expect(download.locator('a[href="https://example.test/Openfy-Setup-9.8.7-123-x64.exe"]')).toHaveCount(1)
  await expect(download.locator('a[href="https://example.test/Openfy-9.8.7-123-release.apk"]')).toHaveCount(1)
  await expect(download.locator('.download-btn-ios')).toHaveAttribute('href', 'https://example.test/Openfy-ios.ipa')
  await expect(download.locator('.download-card-meta-ios')).toContainText('9.8.7')
  await expect(download.locator('.download-card-meta-ios')).toContainText('15 MB')
  await expect(download.locator('.download-btn-linux')).toHaveAttribute('href', 'https://example.test/Openfy-9.8.7-123-linux-x64.tar.gz')
  await expect(download.locator('a[href="https://example.test/Openfy-9.8.7-123-linux-arm64.tar.gz"]')).toHaveCount(1)
  await expect(download.locator('a[href="https://example.test/SHA256SUMS.txt"]').first()).toBeAttached()
  await expect(download).toContainText('9.8.7')
})

test('the Mac card only appears when a beta with a disk image exists', async ({ page }) => {
  await mockRelease(page)
  await page.goto('/')
  await expect(page.locator('.download-card-meta-ios')).toContainText('9.8.7')
  await expect(page.locator('.download-card-macos')).toHaveAttribute('hidden', '')
  const dmg = { name: 'Openfy-macos.dmg', size: 62914560, browser_download_url: 'https://example.test/Openfy-macos.dmg' }
  await page.route(BETA, route => route.fulfill({ json: [
    { ...release, prerelease: false, assets: [dmg] },
    { ...release, prerelease: true, tag_name: 'v9.9.0-build.1', assets: [] },
    { ...release, prerelease: true, tag_name: 'v9.8.9-build.1', assets: [dmg] }
  ] }))
  await page.goto('/')
  const card = page.locator('.download-card-macos')
  await expect(card).not.toHaveAttribute('hidden')
  // The cards fade in when the section is reached.
  await page.locator('#download').scrollIntoViewIfNeeded()
  await card.scrollIntoViewIfNeeded()
  await expect(card).toBeVisible()
  await expect(card.locator('.download-btn-macos')).toHaveAttribute('href', 'https://example.test/Openfy-macos.dmg')
  await expect(card).toContainText('Versión 9.8.9 beta')
  await expect(card).toContainText('Abrir igualmente')
  await expect(card).toContainText('60 MB')
})

test('iPhone card switches install methods via keyboard and copies the Source URL', async ({ page }) => {
  await mockRelease(page)
  await page.addInitScript(() => {
    const writes: string[] = []
    ;(window as unknown as { __copied: string[] }).__copied = writes
    Object.defineProperty(navigator, 'clipboard', {
      configurable: true,
      value: { writeText: async (text: string) => { writes.push(text) } }
    })
  })
  await page.goto('/')
  const iosCard = page.locator('.download-card-ios')
  await iosCard.scrollIntoViewIfNeeded()

  const altstoreTab = iosCard.locator('#ios-tab-altstore')
  const sidestoreTab = iosCard.locator('#ios-tab-sidestore')
  const sideloadlyTab = iosCard.locator('#ios-tab-sideloadly')

  await expect(altstoreTab).toHaveAttribute('aria-selected', 'true')
  await expect(iosCard.locator('#ios-panel-altstore')).toBeVisible()
  await expect(iosCard.locator('#ios-panel-sidestore')).toBeHidden()

  await altstoreTab.focus()
  await page.keyboard.press('ArrowRight')
  await expect(sidestoreTab).toBeFocused()
  await expect(sidestoreTab).toHaveAttribute('aria-selected', 'true')
  await expect(iosCard.locator('#ios-panel-sidestore')).toBeVisible()
  await expect(iosCard.locator('#ios-panel-altstore')).toBeHidden()

  await page.keyboard.press('ArrowRight')
  await expect(sideloadlyTab).toBeFocused()
  await expect(sideloadlyTab).toHaveAttribute('aria-selected', 'true')
  await expect(iosCard.locator('#ios-panel-sideloadly')).toBeVisible()

  await page.keyboard.press('Home')
  await expect(altstoreTab).toBeFocused()
  await expect(altstoreTab).toHaveAttribute('aria-selected', 'true')

  const copyButton = iosCard.locator('[data-copy-source]')
  await copyButton.click()
  await expect(copyButton).toContainText('Copiada')
  await expect(iosCard.locator('.download-ios-copy-status')).toContainText('Dirección de la Source copiada.')
  const copied = await page.evaluate(() => (window as unknown as { __copied: string[] }).__copied)
  expect(copied).toEqual(['https://luisrivera-end.github.io/openfy/source.json'])
})

test('copying the Source URL handles clipboard failure gracefully', async ({ page }) => {
  await mockRelease(page)
  await page.addInitScript(() => {
    Object.defineProperty(navigator, 'clipboard', {
      configurable: true,
      value: { writeText: async () => { throw new Error('blocked') } }
    })
    document.execCommand = () => false
  })
  await page.goto('/')
  const iosCard = page.locator('.download-card-ios')
  await iosCard.scrollIntoViewIfNeeded()
  await iosCard.locator('[data-copy-source]').click()
  await expect(iosCard.locator('.download-ios-copy-status')).toBeVisible()
  await expect(iosCard.locator('.download-ios-copy-status')).toContainText('No se pudo copiar')
})

test('the main downloads never point to a preview', async ({ page }) => {
  await page.route(API, route => route.fulfill({ json: { ...release, prerelease: true } }))
  await page.goto('/')
  const download = page.locator('#download')
  await expect(download.locator('a[href^="https://example.test/"]')).toHaveCount(0)
  await expect(download.locator('a[href="https://github.com/LuisRivera-end/openfy/releases/latest"]')).toHaveCount(4)
})

test('download buttons fall back to the releases page when GitHub is unreachable', async ({ page }) => {
  await page.route(API, route => route.abort())
  await page.goto('/')
  const download = page.locator('#download')
  await expect(download.locator('a[href="https://github.com/LuisRivera-end/openfy/releases/latest"]')).toHaveCount(4)
  await expect(download).toContainText('No se pudo conectar con GitHub')
})

test('download cards never clip their buttons or text', async ({ page }) => {
  test.skip(test.info().project.name !== 'chromium')
  await page.emulateMedia({ reducedMotion: 'reduce' })
  await mockRelease(page)
  for (const path of ['/', '/en/']) {
    for (const width of [320, 375, 767, 768, 900, 1024, 1280, 1440, 1920]) {
      await page.setViewportSize({ width, height: 900 })
      await page.goto(path)
      await expect(page.locator('#download')).toContainText('9.8.7')
      const clipped = await page.locator('.download-card').evaluateAll(cards => cards.flatMap(card => {
        const edge = card.getBoundingClientRect().right
        return [...card.querySelectorAll('*')].filter(child => child.getBoundingClientRect().right > edge).map(child => child.className)
      }))
      expect(clipped, `${path} at ${width}px`).toEqual([])
    }
  }
})

test('features the public release lacks are tagged as next version', async ({ page }) => {
  await page.route(API, route => route.fulfill({ json: { ...release, tag_name: 'v0.9.0-build.1' } }))
  await page.goto('/')
  const card = (name: string) => page.locator('.more-card', { hasText: name })
  // The cards appear when their grid scrolls into view.
  await page.locator('#car .more-grid').evaluate(grid => grid.scrollIntoView({ block: 'center' }))
  await expect(card('Android Auto').locator('.since')).toBeVisible()
  await expect(card('Android Auto').locator('.since')).toHaveText('Próxima versión')
  await expect(card('Ecualizador').locator('.since')).toHaveCount(0)
})

test('no next-version tags once the release includes everything', async ({ page }) => {
  await mockRelease(page)
  await page.goto('/')
  await expect(page.locator('#download')).toContainText('9.8.7')
  await expect(page.locator('.since:not([hidden])')).toHaveCount(0)
})

test('the menu opens the section links on small screens', async ({ page }) => {
  await mockRelease(page)
  await page.setViewportSize({ width: 375, height: 812 })
  await page.goto('/')
  const menu = page.locator('.nav-menu'), links = page.locator('.nav-links')
  await expect(links).toBeHidden()
  await menu.click()
  await expect(menu).toHaveAttribute('aria-expanded', 'true')
  await expect(links).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(links).toBeHidden()
  await menu.click()
  await links.locator('a[href="#car"]').click()
  await expect(links).toBeHidden()
  await expect(page.locator('#car-title')).toBeInViewport()
})

test('reduced motion shows every sequence step without pinning', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' })
  await mockRelease(page)
  await page.goto('/')
  await expect(page.locator('#features')).not.toHaveClass(/is-pinned/)
  for (const step of await page.locator('.seq-step').all()) {
    await step.scrollIntoViewIfNeeded()
    await expect(step).toBeVisible()
    expect(await step.evaluate(element => getComputedStyle(element).opacity)).toBe('1')
  }
})

test('a visible animated cover plays', async ({ page }) => {
  test.skip(test.info().project.name !== 'chromium')
  await mockRelease(page)
  await page.goto('/')
  const video = page.locator('#big-picture .motion-video')
  await video.scrollIntoViewIfNeeded()
  await expect.poll(() => video.evaluate((element: HTMLVideoElement) => element.currentTime)).toBeGreaterThan(0.3)
  await expect(video).toHaveClass(/\bis-playing\b/)

  await page.setViewportSize({ width: 390, height: 844 })
  const phoneVideo = page.locator('.seq-shot .sp-cover > .motion-video')
  await phoneVideo.scrollIntoViewIfNeeded()
  await expect.poll(() => phoneVideo.evaluate((element: HTMLVideoElement) => element.currentTime)).toBeGreaterThan(0.3)
  const radius = await phoneVideo.evaluate(element => getComputedStyle(element.parentElement!).borderTopLeftRadius)
  await expect(phoneVideo).toHaveCSS('clip-path', `inset(0px round ${radius})`)
})

test('reduced motion never plays animated covers', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' })
  await mockRelease(page)
  await page.goto('/')
  const videos = page.locator('.motion-video')
  await expect(videos.first()).toBeAttached()
  for (const video of await videos.all()) {
    if (!await video.isVisible()) continue
    await video.scrollIntoViewIfNeeded()
    await expect(video).toBeInViewport({ ratio: 0.35 })
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))))
  }
  expect(await videos.evaluateAll(elements => elements.every(video =>
    (video as HTMLVideoElement).paused && !video.hasAttribute('src')
  ))).toBe(true)
})

test('the page never scrolls horizontally', async ({ page }) => {
  await mockRelease(page)
  await page.goto('/')
  const height = await page.evaluate(() => document.documentElement.scrollHeight)
  for (let y = 0; y < height; y += 700) {
    await page.evaluate(top => window.scrollTo(0, top), y)
    expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(0)
  }
})

test('no console errors while scrolling through the page', async ({ page }) => {
  const errors: string[] = []
  page.on('pageerror', error => errors.push(error.message))
  page.on('console', message => { if (message.type() === 'error') errors.push(message.text()) })
  await mockRelease(page)
  await page.goto('/')
  const height = await page.evaluate(() => document.documentElement.scrollHeight)
  for (let y = 0; y < height; y += 900) await page.evaluate(top => window.scrollTo(0, top), y)
  expect(errors).toEqual([])
})

test('an Android-only release sends the Windows button to the release history', async ({ page }) => {
  const androidOnly = { ...release, assets: release.assets.filter(asset => !asset.name.endsWith('.exe')) }
  await page.route(API, route => route.fulfill({ json: androidOnly }))
  await page.goto('/')
  const windows = page.locator('#download .download-btn-windows')
  await expect(windows).toHaveAttribute('href', 'https://github.com/LuisRivera-end/openfy/releases')
  await expect(windows).toContainText('Todas las versiones')
  await expect(page.locator('#download .download-btn-android')).toHaveAttribute('href', 'https://example.test/Openfy-9.8.7-123-release.apk')
})

test('the scroll hint never overlaps the hero buttons', async ({ page }) => {
  test.skip(test.info().project.name !== 'chromium')
  await mockRelease(page)
  for (const viewport of [
    { width: 1280, height: 660 },
    { width: 1440, height: 900 },
    { width: 1280, height: 800 }
  ]) {
    await page.setViewportSize(viewport)
    await page.goto('/')
    await page.waitForTimeout(1800)
    const hint = await page.locator('.hero-scroll').boundingBox()
    const ctas = await page.locator('.hero-ctas').boundingBox()
    if (hint && hint.height > 0) {
      expect(ctas).not.toBeNull()
      expect(hint.y).toBeGreaterThanOrEqual(ctas!.y + ctas!.height + 8)
    }
  }
})

test('architecture section shows three pieces and presents Tailscale as optional', async ({ page }) => {
  await mockRelease(page)
  for (const [path, titles, notePattern] of [
    ['/', ['iPhone', 'Tu PC', 'Android'], /Tailscale es opcional/i],
    ['/en/', ['iPhone', 'Your PC', 'Android'], /Tailscale is optional/i]
  ] as const) {
    await page.goto(path)
    const how = page.locator('#how')
    await how.locator('.how-diagram:visible').scrollIntoViewIfNeeded()

    const visibleCards = how.locator('[data-how-piece]:visible')
    await expect(visibleCards).toHaveCount(3)
    await expect(visibleCards.locator('.how-card-title')).toHaveText([...titles])
    await expect(visibleCards.nth(1)).toHaveClass(/\bis-pc\b/)
    await expect(how.locator('.how-host-tag')).toHaveCount(0)

    const note = how.locator('.how-note')
    await expect(note).toBeVisible()
    await expect(note).toContainText(notePattern)
    await expect(note.locator('a')).toHaveAttribute('href', 'https://github.com/LuisRivera-end/openfy#iphone-fuera-de-casa-con-tailscale')
  }
})

test('FAQ section renders items and accordion opens on click', async ({ page }) => {
  await mockRelease(page)
  await page.goto('/')
  const faq = page.locator('#faq')
  await expect(faq).toHaveCount(1)

  const items = faq.locator('.faq-item')
  await expect(items).toHaveCount(10)

  await faq.scrollIntoViewIfNeeded()
  await expect(faq.locator('#faq-title')).toBeVisible()

  // Verify initial state: no item is open
  const firstItem = items.first()
  await expect(firstItem).not.toHaveAttribute('open', '')

  // Clicking summary opens the details and reveals answer
  const firstSummary = firstItem.locator('.faq-summary')
  await firstSummary.click()
  await expect(firstItem).toHaveAttribute('open', '')
  await expect(firstItem.locator('.faq-answer')).toBeVisible()
  await expect(firstItem.locator('.faq-answer-text')).not.toBeEmpty()

  // Clicking again closes it
  await firstSummary.click()
  await expect(firstItem).not.toHaveAttribute('open', '')
})

test('iPhone download card tabs fit on one row at 375px and link to tutorials and Mac guide', async ({ page }) => {
  await mockRelease(page)
  await page.setViewportSize({ width: 375, height: 812 })
  await page.goto('/')
  const iosCard = page.locator('.download-card-ios')
  await iosCard.scrollIntoViewIfNeeded()

  const tabs = iosCard.locator('[role="tab"]')
  await expect(tabs).toHaveCount(3)
  const boxes = await tabs.evaluateAll(elements => elements.map(el => {
    const r = el.getBoundingClientRect()
    // offsetHeight ignores the card's entrance scale, which would shrink a 44px target mid-animation.
    return { y: Math.round(r.y), height: (el as HTMLElement).offsetHeight, width: Math.round(r.width) }
  }))
  expect(boxes[0]!.y).toBe(boxes[1]!.y)
  expect(boxes[1]!.y).toBe(boxes[2]!.y)
  for (const box of boxes) expect(box.height).toBeGreaterThanOrEqual(44)

  // AltStore panel links to tutorial anchor, Windows guide, and Mac guide; uses "Sources" not "Fuentes"
  const altPanel = iosCard.locator('#ios-panel-altstore')
  await expect(altPanel).toContainText('Sources')
  await expect(altPanel).not.toContainText('Fuentes')
  await expect(altPanel.locator('a[href="./iphone/#altstore"]')).toHaveCount(1)
  await expect(altPanel.locator('a[href="https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows"]')).toHaveCount(1)
  await expect(altPanel.locator('a[href="https://faq.altstore.io/altstore-classic/how-to-install-altstore-macos"]')).toHaveCount(1)

  await iosCard.locator('#ios-tab-sidestore').click()
  await expect(iosCard.locator('#ios-panel-sidestore a[href="./iphone/#sidestore"]')).toHaveCount(1)

  await iosCard.locator('#ios-tab-sideloadly').click()
  await expect(iosCard.locator('#ios-panel-sideloadly a[href="./iphone/#sideloadly"]')).toHaveCount(1)
})

test('Spanish and English iPhone guide pages expose metadata, anchors, and language links', async ({ page }) => {
  await mockRelease(page)
  await page.goto('/iphone/')
  await expect(page.locator('html')).toHaveAttribute('lang', 'es')
  await expect(page).toHaveTitle(/Instalar Openfy en el iPhone/)
  await expect(page.locator('link[rel="canonical"]')).toHaveAttribute('href', 'https://luisrivera-end.github.io/openfy/iphone/')
  await expect(page.locator('link[rel="alternate"][hreflang="en"]')).toHaveAttribute('href', 'https://luisrivera-end.github.io/openfy/en/iphone/')
  await expect(page.locator('.nav-lang')).toHaveAttribute('href', '../en/iphone/')
  for (const id of ['comparar', 'altstore', 'sidestore', 'sideloadly']) {
    await expect(page.locator(`#${id}`)).toHaveCount(1)
  }
  await expect(page.locator('body')).not.toContainText(/\bordenador\b/i)

  await page.goto('/en/iphone/')
  await expect(page.locator('html')).toHaveAttribute('lang', 'en')
  await expect(page).toHaveTitle(/Install Openfy on iPhone/)
  await expect(page.locator('link[rel="canonical"]')).toHaveAttribute('href', 'https://luisrivera-end.github.io/openfy/en/iphone/')
  await expect(page.locator('link[rel="alternate"][hreflang="es"]')).toHaveAttribute('href', 'https://luisrivera-end.github.io/openfy/iphone/')
  await expect(page.locator('.nav-lang')).toHaveAttribute('href', '../../iphone/')
  for (const id of ['comparar', 'altstore', 'sidestore', 'sideloadly']) {
    await expect(page.locator(`#${id}`)).toHaveCount(1)
  }
})

test('iPhone guide resolves .ipa download, copies Source URL, and renders screenshots only where configured', async ({ page }) => {
  await mockRelease(page)
  await page.addInitScript(() => {
    const writes: string[] = []
    ;(window as unknown as { __copied: string[] }).__copied = writes
    Object.defineProperty(navigator, 'clipboard', {
      configurable: true,
      value: { writeText: async (text: string) => { writes.push(text) } }
    })
  })
  await page.goto('/iphone/')

  // Direct .ipa download buttons resolve from mocked GitHub release
  const ipaButtons = page.locator('[data-ipa-download]')
  await expect(ipaButtons.first()).toHaveAttribute('href', 'https://example.test/Openfy-ios.ipa')
  await expect(page.locator('[data-ipa-meta]').first()).toContainText('9.8.7')
  await expect(page.locator('[data-ipa-meta]').first()).toContainText('15 MB')

  // Steps with configured figures in iphone-guide.json render real non-upscaled WebP images
  const itunesStep = page.locator('[data-step-id="altstore-pc-itunes-signin"]')
  const itunesImg = itunesStep.locator('figure img')
  await expect(itunesImg).toHaveAttribute('width', '720')
  await expect(itunesImg).toHaveAttribute('height', '216')
  await expect(itunesImg).toHaveAttribute('loading', 'lazy')
  await itunesImg.scrollIntoViewIfNeeded()
  await expect.poll(() => itunesImg.evaluate((img: HTMLImageElement) => img.naturalWidth)).toBe(720)
  const itunesRendered = await itunesImg.evaluate((img: HTMLImageElement) => img.getBoundingClientRect().width)
  expect(itunesRendered).toBeLessThanOrEqual(720.5)

  const sideloadlyStep = page.locator('[data-step-id="sideloadly-pc-drag-ipa"]')
  const sideloadlyImg = sideloadlyStep.locator('figure img')
  await expect(sideloadlyImg).toHaveAttribute('width', '597')
  await expect(sideloadlyImg).toHaveAttribute('height', '229')
  await sideloadlyImg.scrollIntoViewIfNeeded()
  await expect.poll(() => sideloadlyImg.evaluate((img: HTMLImageElement) => img.naturalWidth)).toBe(597)
  const sideloadlyRendered = await sideloadlyImg.evaluate((img: HTMLImageElement) => img.getBoundingClientRect().width)
  expect(sideloadlyRendered).toBeLessThanOrEqual(597.5)

  // Steps without configured images render zero figures/placeholders and link to official guides
  for (const stepId of ['altstore-pc-install', 'sidestore-pc-iloader', 'sidestore-ios-source', 'sideloadly-ios-trust']) {
    const step = page.locator(`[data-step-id="${stepId}"]`)
    await expect(step.locator('figure')).toHaveCount(0)
    await expect(step.locator('img')).toHaveCount(0)
    await expect(step.locator('a[target="_blank"]').filter({ hasText: 'Ver este paso en la guía oficial' }).first()).toBeVisible()
  }

  // Copy Source button works
  const firstCopy = page.locator('[data-copy-source]').first()
  await firstCopy.scrollIntoViewIfNeeded()
  await firstCopy.click()
  await expect(firstCopy).toContainText('Copiada')
  const copied = await page.evaluate(() => (window as unknown as { __copied: string[] }).__copied)
  expect(copied).toEqual(['https://luisrivera-end.github.io/openfy/source.json'])
})

test('iPhone guide works without JavaScript and never overflows horizontally at 375px', async ({ browser }) => {
  const context = await browser.newContext({ javaScriptEnabled: false, viewport: { width: 375, height: 812 } })
  const page = await context.newPage()
  await page.goto('/iphone/#sidestore')

  await expect(page.locator('#guide-title')).toContainText('Instalar Openfy en el iPhone')
  await expect(page.locator('#comparar')).toBeVisible()
  await expect(page.locator('#altstore')).toBeVisible()
  await expect(page.locator('#sidestore')).toBeVisible()
  await expect(page.locator('#sideloadly')).toBeVisible()
  await expect(page.locator('[data-ipa-download]').first()).toHaveAttribute('href', 'https://github.com/LuisRivera-end/openfy/releases/latest')

  // Native <details> troubleshooting works with zero JS
  const issue = page.locator('#sidestore-issue-1')
  await issue.scrollIntoViewIfNeeded()
  await issue.locator('summary').click()
  await expect(issue).toHaveAttribute('open', '')

  // Zero horizontal scroll at 375px
  expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(0)
  await context.close()
})

test('iPhone guide has no console errors or horizontal overflow in both languages', async ({ page }) => {
  const errors: string[] = []
  page.on('pageerror', error => errors.push(error.message))
  page.on('console', message => { if (message.type() === 'error') errors.push(message.text()) })
  await mockRelease(page)
  for (const path of ['/iphone/', '/en/iphone/']) {
    for (const width of [375, 1440]) {
      await page.setViewportSize({ width, height: 900 })
      await page.goto(path)
      expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth), `${path} at ${width}px`).toBeLessThanOrEqual(0)
    }
  }
  expect(errors).toEqual([])
})

test.describe('breakpoint changes', () => {
  test.skip(({ isMobile }) => isMobile, 'desktop viewport only')

  for (const [name, change] of [
    ['shrinking to phone width', (page: Page) => page.setViewportSize({ width: 700, height: 800 })],
    ['enabling reduced motion', (page: Page) => page.emulateMedia({ reducedMotion: 'reduce' })]
  ] as const) {
    test(`${name} keeps the reader inside the pinned sequence`, async ({ page }) => {
      await page.setViewportSize({ width: 1280, height: 800 })
      await mockRelease(page)
      await page.goto('/')
      await page.waitForTimeout(800)
      await page.evaluate(() => { const el = document.getElementById('features')!; window.scrollTo(0, el.getBoundingClientRect().top + scrollY + 1500) })
      await page.waitForTimeout(800)
      await change(page)
      await page.waitForTimeout(1200)
      const rect = await page.locator('#features').evaluate(el => { const r = el.getBoundingClientRect(); return { top: r.top, bottom: r.bottom, pinned: el.classList.contains('is-pinned') } })
      expect(rect.pinned).toBe(false)
      expect(rect.top).toBeLessThanOrEqual(1)
      expect(rect.bottom).toBeGreaterThan(0)
    })
  }
})

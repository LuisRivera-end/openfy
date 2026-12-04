import { test, expect, type Page } from '@playwright/test'
import { readFileSync } from 'node:fs'

const notes = JSON.parse(readFileSync(new URL('../../shared/release-notes.json', import.meta.url), 'utf8')) as {
  releases: { version: string, intro?: string, items: { type: string, text: string }[] }[]
}
const release090 = notes.releases.find(release => release.version === '0.9.0')!
const firstThreeNew = release090.items.filter(item => item.type === 'new').slice(0, 3)

const introDialog = (page: Page) => page.getByRole('dialog', { name: 'Novedades: Colorful', exact: true })
const novedadesDialog = (page: Page) => page.getByRole('dialog', { name: 'Novedades', exact: true })

async function seedReleaseSeen(page: Page, value: string) {
  await page.addInitScript((version) => {
    if (!sessionStorage.getItem('qa-intro-seeded')) {
      localStorage.setItem('openfy-release-seen', version)
      sessionStorage.setItem('qa-intro-seeded', '1')
    }
  }, value)
}

test('shows the Colorful intro for 0.8.6 and Saltar opens Novedades', async ({ page }) => {
  await seedReleaseSeen(page, '0.8.6')
  await page.goto('/')

  const intro = introDialog(page)
  await expect(intro).toBeVisible()
  const skip = intro.getByRole('button', { name: 'Saltar' })
  await expect(skip).toBeVisible()
  await expect(skip).toBeFocused()
  await expect(novedadesDialog(page)).toBeHidden()

  const overflow = await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth)
  expect(overflow).toBe(false)

  await skip.click()
  await expect(intro).toBeHidden()
  await expect(novedadesDialog(page)).toBeVisible()
})

test('does not show intro or Novedades when 0.9.0 was already seen', async ({ page }) => {
  await seedReleaseSeen(page, '0.9.0')
  await page.goto('/')

  await expect(page.locator('#main')).toBeFocused()
  await page.waitForTimeout(400)
  await expect(introDialog(page)).toBeHidden()
  await expect(novedadesDialog(page)).toBeHidden()
})

test('shows the final frame statically with reduced motion and credit visible', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' })
  await seedReleaseSeen(page, '0.8.6')
  await page.goto('/')

  const intro = introDialog(page)
  await expect(intro).toBeVisible()

  const credit = intro.getByText('Colorful nació de una idea de mile.rodrizz')
  const explore = intro.getByRole('button', { name: 'Explorar Colorful' })
  await expect(credit).toBeVisible()
  await expect(explore).toBeVisible()
  for (const item of firstThreeNew) {
    await expect(intro.getByText(item.text)).toBeVisible()
  }

  const state = await intro.evaluate((el) => {
    const cards = [...el.querySelectorAll<HTMLElement>('.ci-card')]
    const cta = el.querySelector<HTMLElement>('.ci-cta')
    const creditEl = el.querySelector<HTMLElement>('.ci-credit')
    return {
      overflow: document.documentElement.scrollWidth > window.innerWidth,
      cardOpacities: cards.map(card => Number(getComputedStyle(card).opacity)),
      ctaOpacity: cta ? Number(getComputedStyle(cta).opacity) : 0,
      creditOpacity: creditEl ? Number(getComputedStyle(creditEl).opacity) : 0,
    }
  })
  expect(state.overflow).toBe(false)
  expect(state.cardOpacities).toEqual([1, 1, 1])
  expect(state.ctaOpacity).toBe(1)
  expect(state.creditOpacity).toBe(1)

  await explore.click()
  await expect(intro).toBeHidden()
  await expect(novedadesDialog(page)).toBeVisible()
})

test('Escape skips the intro and opens Novedades', async ({ page }) => {
  await seedReleaseSeen(page, '0.8.6')
  await page.goto('/')

  const intro = introDialog(page)
  await expect(intro).toBeVisible()
  await page.keyboard.press('Escape')

  await expect(intro).toBeHidden()
  await expect(novedadesDialog(page)).toBeVisible()
})

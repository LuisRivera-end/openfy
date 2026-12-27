// Captures review screenshots of the built site (run `npm run build` and `npx vite preview --port 5181` first).
// Usage: node tests/capture.mjs <outDir>
import { chromium } from '@playwright/test'
import { mkdir } from 'node:fs/promises'
import { resolve } from 'node:path'

const out = resolve(process.argv[2] ?? 'test-results/shots')
await mkdir(out, { recursive: true })
const base = 'http://127.0.0.1:5181'
const shots = [
  { width: 1440, height: 900, lang: '', scheme: 'dark', at: [['top', 0], ['features', 0.05], ['features', 0.8], ['library', 0.05], ['offline', 0.15], ['car', 0], ['more', 0], ['how', 0.15], ['download', 0.3], ['news', 0.05]] },
  { width: 1440, height: 900, lang: '', scheme: 'light', at: [['car', 0], ['privacy', 0.1], ['download', 0.3], ['faq', 0]] },
  { width: 1024, height: 768, lang: 'en/', scheme: 'dark', at: [['top', 0], ['features', 0.05], ['car', 0], ['download', 0.3]] },
  { width: 768, height: 1024, lang: '', scheme: 'dark', at: [['top', 0], ['features', 0.05], ['features', 0.8], ['car', 0], ['more', 0], ['how', 0.1], ['download', 0.2]] },
  { width: 375, height: 812, lang: '', scheme: 'dark', at: [['top', 0], ['car', 0], ['more', 0.1], ['how', 0.2], ['download', 0.1], ['download', 0.7], ['news', 0]] }
]

const browser = await chromium.launch()
await Promise.all(shots.map(async shot => {
  const page = await browser.newPage({ viewport: { width: shot.width, height: shot.height }, colorScheme: shot.scheme, deviceScaleFactor: 1 })
  await page.goto(base + '/' + shot.lang, { waitUntil: 'networkidle' })
  await page.waitForTimeout(2500)
  for (const [id, frac] of shot.at) {
    await page.evaluate(async ([id, frac]) => {
      const el = document.getElementById(id)
      const top = el.getBoundingClientRect().top + scrollY
      window.scrollTo(0, top + el.offsetHeight * frac)
    }, [id, frac])
    await page.waitForTimeout(2200)
    const name = `${shot.width}-${shot.scheme}-${shot.lang ? 'en' : 'es'}-${id}-${Math.round(frac * 100)}.png`
    await page.screenshot({ path: resolve(out, name) })
    console.log(name)
  }
  await page.close()
}))
await browser.close()

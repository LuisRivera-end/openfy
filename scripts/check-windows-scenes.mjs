// Compare *actual* WebView2 and Nuxt WebGL backgrounds. Never open the user's
// browser profile or the active Openfy server. Run from the workspace root.
import { spawn } from 'node:child_process'
import { mkdir, readFile, writeFile } from 'node:fs/promises'
import { createServer } from 'node:net'
import path from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { chromium } from '@playwright/test'
import sharp from 'sharp'

const json = async file => JSON.parse(await readFile(file, 'utf8'))
const dir = path.resolve(process.argv[2] ?? '.')
const out = path.join(dir, 'comparison')
const contract = await json('tests/fixtures/scenes-studio-contract.json')
const native = await json(path.join(dir, 'visual-players.json'))
if (!native.passed || !native.steps?.scenes?.frames) throw Error('Primero ejecuta --scenes-check con una biblioteca de prueba aislada.')
const snapshot = await json(path.join(dir, 'state/playback.json'))
const { width, height } = await sharp(path.join(dir, 'aurora.png')).metadata()
if (width === 320 && height === 180) throw Error('Faltan las capturas completas. Añade --scenes-full-frames al recorrido nativo.')
const metadata = await json('package.json')
const host = '127.0.0.1'
const probe = createServer().listen(0, host)
await new Promise((resolve, reject) => probe.once('listening', resolve).once('error', reject))
const port = probe.address().port
await new Promise(resolve => probe.close(resolve))
const target = `http://${host}:${port}`
const entry = process.argv[3] || '.output/server/index.mjs'
await mkdir(out, { recursive: true })
const server = spawn(process.execPath, [entry], {
  windowsHide: true, stdio: 'inherit', env: {
    ...process.env, NITRO_PORT: String(port), NITRO_HOST: host,
    OPENFY_DATA_DIR: path.join(dir, 'data'), OPENFY_METADATA_LOOKUP: 'off',
    OPENFY_LYRICS_BACKFILL: 'off', OPENFY_MOTION_ART: 'off', OPENFY_MUSIC_VIDEO: 'off', OPENFY_ARTIST_PHOTOS: 'off',
  },
})
let browser
try {
  for (let attempt = 0; ; attempt++) {
    if (server.exitCode != null || attempt >= 100) throw Error('No arrancó el servidor de prueba.')
    if ((await fetch(target + '/api/status').catch(() => null))?.ok) break
    await delay(150)
  }
  browser = await chromium.launch({ channel: 'chrome', args: [
    '--enable-gpu', '--disable-background-timer-throttling', '--disable-renderer-backgrounding',
    '--disable-backgrounding-occluded-windows',
  ] })
  const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1, locale: 'es-MX', colorScheme: 'dark' })
  await page.addInitScript(version => {
    localStorage.setItem('openfy-release-seen', version)
    localStorage.setItem('openfy-big-picture-style', 'scenes')
    localStorage.setItem('openfy-immersive-lyrics', 'on')
  }, metadata.version)
  await page.goto(target + '/library')
  await page.waitForSelector('button[aria-label="Abrir reproductor ampliado"], .album-cover')
  await page.evaluate(async value => {
    const db = await new Promise((resolve, reject) => {
      const req = indexedDB.open('openfy')
      req.onsuccess = () => resolve(req.result)
      req.onerror = () => reject(req.error)
    })
    const tx = db.transaction('snapshots', 'readwrite')
    tx.objectStore('snapshots').put({ key: 'playback', value })
    await new Promise((resolve, reject) => {
      tx.oncomplete = resolve
      tx.onabort = () => reject(tx.error)
    })
    db.close()
  }, snapshot)
  await page.reload()
  await page.getByRole('button', { name: 'Abrir reproductor ampliado', exact: true }).click()
  await page.waitForSelector('.scenes-word.is-current')
  await page.locator('.scenes-picker-button').click()
  await page.waitForFunction(t => Math.abs(document.querySelector('.scenes-header-progress-input')?.valueAsNumber - t) < .05, snapshot.position)
  const gpu = await page.evaluate(() => {
    const gl = document.querySelector('.scenes-canvas').getContext('webgl2')
    const ext = gl.getExtension('WEBGL_debug_renderer_info')
    return gl.getParameter(ext ? ext.UNMASKED_RENDERER_WEBGL : gl.RENDERER)
  })
  async function select(id) {
    await page.getByTestId(id).evaluate(button => button.click())
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => resolve()))))
  }
  const results = {}
  for (const [base, variants] of Object.entries(contract.navigation.variants)) {
    await select('scene-tile-' + base)
    for (const style of ['original', ...variants]) {
      await select('popover-preset-' + style)
      for (const spatial of [false, true]) {
        if (spatial) await select('popover-spatial-3d')
        const name = (spatial ? '3d-' : '') + (style === 'original' ? base : style)
        await page.waitForFunction(({ base, style, spatial }) => {
          const data = document.querySelector('.scenes').dataset
          return (spatial ? data.spatial === '3d' : !data.spatial) &&
            data.scene === base && data.variant === style && data.renderer === 'webgl'
        }, { base, style, spatial })
        const png = await page.evaluate(() => document.querySelector('.scenes-canvas').toDataURL().split(',')[1])
        const bytes = Buffer.from(png, 'base64')
        await writeFile(path.join(out, name + '.png'), bytes)
        const [web, win] = await Promise.all([bytes, path.join(dir, name + '.png')].map(
          input => sharp(input).removeAlpha().raw().toBuffer({ resolveWithObject: true })))
        for (const { info } of [win, web]) {
          if (info.width !== width || info.height !== height || info.channels !== 3) throw Error('Resolución distinta en ' + name)
        }
        let error = 0, max = 0, different = 0
        for (let i = 0; i < win.data.length; i++) {
          const delta = Math.abs(win.data[i] - web.data[i])
          error += delta
          max = Math.max(max, delta)
          if (delta) different++
        }
        results[name] = { mae: error / win.data.length, max, different }
        console.log(name, 'Δ', max)
        if (spatial) await select('popover-spatial-3d')
      }
    }
    await select('scene-variants-back')
  }
  const count = Object.keys(results).length
  const exact = Object.values(results).filter(result => result.max === 0).length
  const report = { width, height, position: snapshot.position, gpu, exact, count, results }
  await writeFile(path.join(out, 'results.json'), JSON.stringify(report, null, 2) + '\n')
  console.log(`${exact}/${count} fondos idénticos a ${width} × ${height} con ${gpu}`)
  if (exact !== count || count !== Object.keys(native.steps.scenes.frames).length) process.exitCode = 1
} finally {
  try { await browser?.close() } finally { server.kill() }
}

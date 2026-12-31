// Run against the built file bundle. Inspect the old document before navigating
// away so browser teardown cannot hide leaked contexts or scheduled work.
import assert from 'node:assert/strict'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { chromium } from 'playwright'

const entry = pathToFileURL(resolve(process.argv[2] || 'macos/build/scenes-player', 'index.html'))
const browser = await chromium.launch({ args: ['--enable-unsafe-swiftshader'] })
try {
  const page = await browser.newPage({ viewport: { width: 860, height: 600 } })
  const errors = []
  page.on('pageerror', error => errors.push(error.message))
  await page.addInitScript(() => {
    const contexts = new Set()
    const pending = new Set()
    const frames = new Set()
    const messages = []
    const listeners = new Set()
    const watched = (target, type) => target instanceof MediaQueryList || (target === window && type === 'storage')
    const { addEventListener, removeEventListener } = EventTarget.prototype
    EventTarget.prototype.addEventListener = function (type, listener, options) {
      if (watched(this, type)) listeners.add(listener)
      addEventListener.call(this, type, listener, options)
    }
    EventTarget.prototype.removeEventListener = function (type, listener, options) {
      if (watched(this, type)) listeners.delete(listener)
      removeEventListener.call(this, type, listener, options)
    }
    window.listenerCount = () => listeners.size
    window.webkit = { messageHandlers: { scenes: { postMessage: value => messages.push(value.type) } } }
    const get = HTMLCanvasElement.prototype.getContext
    HTMLCanvasElement.prototype.getContext = function (...args) {
      const context = get.apply(this, args)
      if (context && args[0] === 'webgl2') contexts.add(context)
      return context
    }
    for (const [start, cancel, ids, repeat] of [
      ['setTimeout', 'clearTimeout', pending, false],
      ['setInterval', 'clearInterval', pending, true],
      ['requestAnimationFrame', 'cancelAnimationFrame', frames, false],
    ]) {
      const schedule = window[start].bind(window)
      const clear = window[cancel].bind(window)
      window[start] = (callback, ...args) => {
        const id = schedule((...params) => {
          if (!repeat) ids.delete(id)
          callback(...params)
        }, ...args)
        ids.add(id)
        return id
      }
      window[cancel] = id => { ids.delete(id); clear(id) }
    }
    window.visibility = (expanded, covered = false) => window.receiveScene({
      type: 'options', expanded, covered, theme: {}, effects: true, idle: false, force24: false,
      locale: 'es-MX', motion: true, transparency: 'default',
    })
    window.wasPainted = () => messages.includes('painted')
    window.inspectScene = () => ({
      live: [...contexts].filter(context => !context.isContextLost()).length,
      timers: pending.size, frames: frames.size, failed: messages.includes('failed'),
    })
  })
  const empty = { live: 0, timers: 0, frames: 0, failed: false }
  const labels = new Set()
  for (let cycle = -5; cycle < 50; cycle++) {
    const settings = cycle !== -5 && cycle % 2 !== 0
    const spatial = Math.abs(cycle % 4) >= 2
    await page.goto(entry.href + (settings ? '#settings-mac' : '#stage-mac'))
    await page.evaluate(spatial => {
      window.receiveScene({ type: 'setup', preferences: JSON.stringify({ 'openfy-scenes-3d': spatial ? 'on' : 'off' }) })
      window.visibility(false)
      window.receiveScene({ type: 'track', track: {
        id: 'fixture', title: '', artist: '', favorite: false, artwork: null, palette: [], lines: null,
      } })
      window.receiveScene({ type: 'clock', playing: true, position: 1, duration: 30, bass: 0, mid: 0, high: 0 })
    }, spatial)
    await page.waitForFunction(() => window.wasPainted(), null, { timeout: 5000 })
    assert.deepEqual(await page.evaluate(() => window.inspectScene()), empty)
    // Hold parallel compilation open once to close mid-link, before first paint.
    if (cycle === -5) {
      await page.evaluate(() => {
        const proto = WebGL2RenderingContext.prototype
        const extension = proto.getExtension
        const completion = 0x91B1 // COMPLETION_STATUS_KHR
        // Software drivers may not expose KHR_parallel_shader_compile.
        proto.getExtension = function (name) {
          if (name === 'KHR_parallel_shader_compile') return { COMPLETION_STATUS_KHR: completion }
          return extension.call(this, name)
        }
        const read = proto.getProgramParameter
        proto.getProgramParameter = function (program, key) {
          if (key === completion) {
            window.waitingForShader = true
            return false
          }
          return read.call(this, program, key)
        }
        window.visibility(true)
      })
      await page.waitForFunction(() => window.waitingForShader && window.inspectScene().timers > 0, null, { timeout: 5000 })
      await page.evaluate(() => window.dispatchEvent(new Event('pagehide')))
      assert.deepEqual(await page.evaluate(() => window.inspectScene()), empty)
      assert.equal(await page.evaluate(() => window.listenerCount()), 0)
      assert.deepEqual(errors, [])
      await page.goto('about:blank')
      continue
    }
    await page.evaluate(() => window.visibility(true))
    const rendered = page.locator(spatial ? '[data-spatial="3d"]' : '[data-renderer="webgl"]')
    await rendered.waitFor({ timeout: 15000 })
    assert.equal((await page.evaluate(() => window.inspectScene())).live, 1)
    if (cycle === 0) {
      await page.locator('.scenes-picker-button').click()
      await page.getByRole('dialog').waitFor()
      await page.keyboard.press('Escape')
      await page.getByRole('dialog').waitFor({ state: 'detached' })
    }
    if (cycle === 1) {
      await page.getByRole('tab').first().focus()
      await page.keyboard.press('ArrowRight')
      assert.equal(await page.getByTestId('studio-tab-color').getAttribute('aria-selected'), 'true')
      await page.setViewportSize({ width: 620, height: 440 })
      await page.keyboard.press('Home')
      await page.mouse.move(300, 380)
      await page.mouse.wheel(0, 600)
      await page.waitForFunction(() => document.querySelector('.mac-editor').scrollTop > 0, null, { timeout: 5000 })
      await page.setViewportSize({ width: 860, height: 600 })
    }
    if (cycle === 0 || cycle === 2) {
      // A scene chosen in the dock keeps the document, the lyrics and the song.
      const hud = await page.evaluate(() => {
        window.receiveScene({ type: 'track', track: {
          id: 'fixture', title: 'Song', artist: 'Artist', favorite: false, artwork: null, palette: [],
          lines: [{ time: 0, end: 30, text: 'Still here' }],
        } })
        window.sameDocument = true
        window.hudLost = false
        return new Promise(resolve => requestAnimationFrame(() => {
          const stage = document.querySelector('.native-stage')
          new MutationObserver(() => { if (!document.querySelector('.native-hud h1')) window.hudLost = true })
            .observe(stage, { childList: true, subtree: true })
          resolve(document.querySelector('.native-hud h1')?.textContent)
        }))
      })
      assert.equal(hud, 'Song')
      // The capsule names the next song at once, and leaves as soon as the app says that its cover is there.
      const next = await page.evaluate(() => {
        window.receiveScene({ type: 'track', track: {
          id: 'next', title: 'Next', artist: 'Artist', favorite: false, artwork: null, palette: [], lines: null,
        } })
        return new Promise(resolve => requestAnimationFrame(() => resolve(document.querySelector('.native-hud h1')?.textContent)))
      })
      assert.equal(next, 'Next')
      assert.equal(await page.evaluate(() => window.hudLost), false)
      const handover = await page.evaluate(async () => {
        await new Promise(resolve => setTimeout(resolve, 200))
        const waiting = !!document.querySelector('.native-hud')
        window.visibility(true, true)
        await new Promise(resolve => requestAnimationFrame(() => resolve()))
        return [waiting, !!document.querySelector('.native-hud')]
      })
      assert.deepEqual(handover, [true, false], 'The capsule must wait for the cover and leave with it')
      await page.evaluate(() => window.visibility(true))
      await page.evaluate(() => {
        window.receiveScene({ type: 'track', track: {
          id: 'fixture', title: 'Song', artist: 'Artist', favorite: false, artwork: null, palette: [],
          lines: [{ time: 0, end: 30, text: 'Still here' }],
        } })
        return new Promise(resolve => requestAnimationFrame(() => { window.hudLost = false; resolve() }))
      })
      for (const [scene, variant] of [['caustics', 'original'], ['prism', 'glass-city'], ['orbit', 'original']]) {
        await page.evaluate(([scene, variant, spatial]) => window.receiveScene({ type: 'preferences', preferences: JSON.stringify({
          'openfy-big-picture-scene-mode': 'single', 'openfy-big-picture-scene': scene, 'openfy-big-picture-single-scene': scene,
          'openfy-scenes-variant': variant, 'openfy-scenes-3d': spatial ? 'on' : 'off',
        }) }), [scene, variant, spatial])
        await page.waitForFunction(([scene, variant]) => {
          const label = document.querySelector('.scene-picker-label').textContent
          const root = document.querySelector('[data-scene]')
          return label && (!root || root.dataset.scene === scene) && window.openfyStorage.getItem('openfy-scenes-variant') === variant
        }, [scene, variant], { timeout: 5000 })
        labels.add(await page.locator('.scene-picker-label').textContent())
      }
      assert.ok(await page.evaluate(() => window.sameDocument && !window.hudLost))
      assert.equal(labels.size, 3)
      await rendered.waitFor({ timeout: 15000 })
    }
    if (cycle >= 0 && cycle < 4) {
      await page.evaluate(() => window.visibility(false))
      assert.deepEqual(await page.evaluate(() => window.inspectScene()), empty)
      await page.evaluate(() => window.visibility(true))
      await rendered.waitFor()
    }
    await page.evaluate(() => window.receiveScene({ type: 'dispose' }))
    assert.deepEqual(await page.evaluate(() => window.inspectScene()), empty)
    assert.equal(await page.evaluate(() => window.listenerCount()), 0)
    assert.deepEqual(errors, [])
    if (cycle % 10 === 9) console.log(cycle + 1, 'closures')
    await page.goto('about:blank')
  }
  console.log('50 Mac closures, 0 live WebGL contexts, timers or frames')
} finally {
  await browser.close()
}

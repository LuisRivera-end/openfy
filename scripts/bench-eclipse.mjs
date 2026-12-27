// Compare both production render paths under the same camera viewport and synthetic band envelope.
// The timestamps measure submitted scene draws, not video presentation or whole-player FPS.
import { build } from 'esbuild'
import { chromium } from '@playwright/test'
import { mkdir, writeFile } from 'node:fs/promises'

const all = process.argv.includes('--all')
const software = process.argv.includes('--software')
const width = 1920, height = 1080
const out = 'output/eclipse/' + (all ? 'tour/' : '') + (software ? 'software' : 'gpu')
await mkdir(out, { recursive: true })
const { outputFiles } = await build({
  stdin: {
    contents: "export * from './app/lib/scenes-gl'; export * from './app/lib/scenes-palette'",
    resolveDir: process.cwd(),
  },
  bundle: true, write: false, minify: true, globalName: 'scenes',
})
const browser = await chromium.launch({
  args: software ? ['--use-angle=swiftshader', '--enable-unsafe-swiftshader']
    : ['--enable-gpu', ...(process.platform === 'win32' ? ['--use-angle=d3d11'] : [])],
})
try {
  const page = await browser.newPage({ viewport: { width, height } })
  page.on('console', message => { if (message.type() === 'log') console.log(message.text()) })
  page.on('pageerror', error => console.error(error.message))
  await page.setContent('<body style="margin:0"><canvas style="width:100vw;height:100vh"></canvas></body>')
  await page.addScriptTag({ content: outputFiles[0].text })
  const info = await page.evaluate(async () => {
    const canvas = document.querySelector('canvas')
    const gl = canvas.getContext('webgl2', { alpha: false, antialias: false, depth: false,
      stencil: false, powerPreference: 'low-power', preserveDrawingBuffer: true })
    if (!gl) throw Error('WebGL 2 unavailable')
    const debug = gl.getExtension('WEBGL_debug_renderer_info')
    const gpu = debug && gl.getParameter(debug.UNMASKED_RENDERER_WEBGL)
    console.log('Renderer: ' + gpu)
    const ext = gl.getExtension('EXT_disjoint_timer_query_webgl2')
    // Also time an independent 3D start, before the general program is compiled.
    // Module bytes are already in memory. This measures linking and draw submission only.
    const directCanvas = document.createElement('canvas')
    directCanvas.style.cssText = 'position:fixed;inset:0;width:100vw;height:100vh'
    document.body.appendChild(directCanvas)
    const directStart = performance.now()
    let directState = 'original'
    const direct = scenes.createScenesRenderer(directCanvas, () => { directState = 'lost' }, {
      onSpatialChange: value => { directState = value },
    })
    if (!direct) throw Error('Cannot create a second WebGL context for startup timing')
    direct.setScene('horizon', true)
    direct.setBlend('screen', 'orbit', .52, true)
    direct.setStyle({ spatial3D: true })
    direct.resize()
    direct.renderOnce()
    while (directState === 'loading' && performance.now() - directStart < 60000) await new Promise(requestAnimationFrame)
    if (directState !== '3d') throw Error('Direct startup failed: ' + directState)
    const directDrawMs = performance.now() - directStart
    console.log('Direct 3D ready: ' + Math.round(directDrawMs) + ' ms')
    direct.dispose()
    directCanvas.remove()
    const t0 = performance.now()
    let state = 'original', ready = false, current = null, query = null
    const renderer = scenes.createScenesRenderer(canvas, () => { state = 'lost' }, {
      onFirstFrame: () => { ready = true },
      onAwaitingOriginal: () => { ready = false },
      onSpatialChange: next => { state = next },
    })
    if (!renderer) throw Error('Shader link failed')
    const preset = scenes.SCENES_STUDIO_PRESETS.find(item => item.id === 'cosmic-eclipse')
    const grade = { mode: preset.colorMode, preset: preset.colorPreset, intensity: preset.colorIntensity,
      atmosphere: preset.atmosphere, hueShift: preset.hueShift }
    renderer.setScene(preset.singleScene, true)
    renderer.setPalette(scenes.resolveScenesPalette(preset.singleScene, null, null, grade), true)
    renderer.setBlend(preset.blendMode, preset.blendScene, preset.blendBalance, true)
    renderer.setStyle({ atmosphere: scenes.atmosphereGain(preset.atmosphere) })
    renderer.resize()
    const tick = () => new Promise(requestAnimationFrame)
    renderer.renderOnce()
    while (!ready && state !== 'lost' && performance.now() - t0 < 120000) await tick()
    if (!ready) throw Error('Original mix did not draw: ' + state)
    const firstDrawMs = performance.now()-t0
    console.log('Original ready: ' + Math.round(firstDrawMs) + ' ms')
    const draw = gl.drawArrays.bind(gl)
    // Time every pass submitted by one animation callback, including strips, dust and the mixer.
    const raf = window.requestAnimationFrame.bind(window)
    let counted = false
    window.requestAnimationFrame = callback => raf(now => {
      counted = false
      try { callback(now) } finally {
        if (query) {
          gl.endQuery(ext.TIME_ELAPSED_EXT)
          current.queries.push(query)
          query = null
        }
      }
    })
    gl.drawArrays = (...args) => {
      if (current && !counted) {
        counted = true
        current.draws.push(performance.now())
        current.sizes.add(canvas.width + 'x' + canvas.height)
        if (ext && current.draws.length % 5 === 0) {
          query = gl.createQuery()
          gl.beginQuery(ext.TIME_ELAPSED_EXT, query)
        }
      }
      draw(...args)
    }
    let epoch = 0
    renderer.setPulse(() => {
      const t = (performance.now() - epoch) / 1000
      return { bass: .2+.6*Math.exp(-10*(t%.5)), mid: .33+.1*Math.sin(5*t), high: .16+.08*Math.cos(12*t) }
    })
    const wait = async ms => {
      const start = performance.now()
      do {
        await tick()
        if (state === 'lost' || state === 'fallback') throw Error('Renderer ' + state)
      } while (performance.now() - start < ms)
    }
    window.prepareScene = async (id, use3D) => {
      const start = performance.now()
      const look = scenes.SCENES_STUDIO_PRESETS.find(p => p.id === id)
      const scene = look?.singleScene ?? id
      const grade = look && { mode: look.colorMode, preset: look.colorPreset, intensity: look.colorIntensity,
        atmosphere: look.atmosphere, hueShift: look.hueShift }
      // Reset the same starting time before every sample, including consecutive runs of one scene.
      renderer.setScene(scene === 'aurora' ? 'relief' : 'aurora', true)
      renderer.setScene(scene, true)
      renderer.setPalette(scenes.resolveScenesPalette(scene, null, null, grade), true)
      renderer.setBlend(look?.blendMode ?? 'none', look?.blendScene ?? 'orbit', look?.blendBalance ?? .45, true)
      const motion = scenes.motionSpeedParams(look?.motionSpeed ?? 'normal')
      renderer.setStyle({
        spatial3D: use3D, artwork: look?.artwork ?? null, atmosphere: scenes.atmosphereGain(look?.atmosphere ?? 'balanced'),
        scrimMode: look?.layout === 'cinema' ? 'bottom' : look?.layout === 'center' ? 'center' : 'left',
        speedScale: motion.timeScale, reactivity: motion.reactivity,
      })
      renderer.renderOnce()
      await tick()
      while ((!ready || state === 'loading') && performance.now() - start < 60000) await tick()
      if (!ready || state !== (use3D ? '3d' : 'original')) throw Error('Unexpected pass: ' + state + ' for ' + id)
      return performance.now() - start
    }
    window.runScene = async (sampleMs, warmupMs) => {
      epoch = performance.now()
      renderer.setActive(true)
      await wait(warmupMs)
      if (ext) gl.getParameter(ext.GPU_DISJOINT_EXT)
      const sample = { draws: [], queries: [], sizes: new Set() }
      current = sample
      await wait(sampleMs)
      current = null
      renderer.setActive(false)
      const { draws, queries } = sample
      const gpuMs = []
      const deadline = performance.now()+3000
      while (queries.length && performance.now()<deadline && !gl.getQueryParameter(queries.at(-1), gl.QUERY_RESULT_AVAILABLE)) await tick()
      const disjoint = ext && gl.getParameter(ext.GPU_DISJOINT_EXT)
      for (const q of queries) {
        if (!disjoint && gl.getQueryParameter(q,gl.QUERY_RESULT_AVAILABLE)) gpuMs.push(gl.getQueryParameter(q,gl.QUERY_RESULT)/1e6)
        gl.deleteQuery(q)
      }
      const deltas = draws.slice(1).map((t,i)=>t-draws[i])
      if (!deltas.length) throw Error('No draws')
      if (gl.getError() !== gl.NO_ERROR) throw Error('WebGL error')
      return { pass: state, sizes: [...sample.sizes], deltas, gpuMs }
    }
    return { gpu, directDrawMs, firstDrawMs, timerQuery: !!ext, userAgent: navigator.userAgent,
      scenes: [...scenes.WEB_SCENES, ...scenes.SCENES_STUDIO_PRESETS.filter(p => p.sceneMode === 'single').map(p => p.id)] }
  })
  const runs = []
  const round = x => Math.round(x*100)/100
  const pct = (arr, p) => arr.length ? round([...arr].sort((a,b)=>a-b)[Math.ceil(arr.length*p)-1]) : null
  function summary({pass, sizes, deltas, gpuMs}) {
    const ms = deltas.reduce((a,b)=>a+b,0)
    return {
      pass, sizes, frames: deltas.length, seconds: round(ms/1000), fps: round(1000*deltas.length/ms),
      p95Interval: pct(deltas,.95), gpuMedian: pct(gpuMs,.5), gpuP95: pct(gpuMs,.95), gpuSamples: gpuMs.length,
    }
  }
  const results = []
  const ids = all ? info.scenes : ['cosmic-eclipse']
  for (const id of ids) {
    for (const use3D of (all ? [false, true] : [false, true, true, false, false, true])) {
      const switchMs = await page.evaluate(([name, flag]) => window.prepareScene(name, flag), [id, use3D])
      const pass = use3D ? '3d' : 'original'
      if (!runs.some(r => r.pass === pass && r.id === id)) {
        await page.screenshot({ path: out + '/' + (all ? id + '-' : '') + pass + '.png' })
      }
      const sample = await page.evaluate(full => window.runScene(full ? 4000 : 8000, full ? 1500 : 2000), all)
      console.log(JSON.stringify({ id, ...summary(sample), switchMs: round(switchMs) }))
      runs.push({id, switchMs, ...sample})
    }
    for (const pass of ['original','3d']) {
      const group = runs.filter(r => r.id === id && r.pass === pass)
      results.push({ id, ...summary({ pass, sizes: [...new Set(group.flatMap(r=>r.sizes))],
        deltas: group.flatMap(r=>r.deltas), gpuMs: group.flatMap(r=>r.gpuMs) }) })
    }
  }
  console.table(results)
  await writeFile(out+'/result.json', JSON.stringify({ info, width, height, results, runs },null,2)+'\n')
} finally {
  await browser.close()
}

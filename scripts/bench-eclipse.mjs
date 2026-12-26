// Compare both production render paths under the same camera viewport and synthetic band envelope.
// The timestamps measure submitted scene draws, not video presentation or whole-player FPS.
import { build } from 'esbuild'
import { chromium } from '@playwright/test'
import { mkdir, writeFile } from 'node:fs/promises'

const software = process.argv.includes('--software')
const width = 1920, height = 1080
const out = 'output/eclipse/' + (software ? 'software' : 'gpu')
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
      onEclipseChange: value => { directState = value },
    })
    if (!direct) throw Error('Cannot create a second WebGL context for startup timing')
    direct.setScene('horizon', true)
    direct.setBlend('screen', 'orbit', .52, true)
    direct.setStyle({ eclipse3D: true })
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
      onEclipseChange: next => { state = next },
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
    const draw = gl.drawArrays.bind(gl), instances = gl.drawArraysInstanced.bind(gl)
    const finish = () => {
      if (!query) return
      gl.endQuery(ext.TIME_ELAPSED_EXT)
      current.queries.push(query)
      query = null
    }
    // Sample both passes of the 3D variant, including every instanced particle.
    gl.drawArrays = (...args) => {
      if (current) {
        current.draws.push(performance.now())
        current.sizes.add(canvas.width + 'x' + canvas.height)
        if (ext && current.draws.length % 5 === 0) {
          query = gl.createQuery()
          gl.beginQuery(ext.TIME_ELAPSED_EXT, query)
        }
      }
      draw(...args)
      if (state !== '3d') finish()
    }
    gl.drawArraysInstanced = (...args) => { instances(...args); finish() }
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
    window.runEclipse = async (use3D, sampleMs) => {
      const start = performance.now()
      renderer.setStyle({ eclipse3D: use3D })
      renderer.renderOnce()
      await tick()
      while (state === 'loading' && performance.now() - start < 60000) await tick()
      if (state !== (use3D ? '3d' : 'original')) throw Error('Unexpected pass: ' + state)
      const switchMs = performance.now() - start
      epoch = performance.now()
      renderer.setActive(true)
      await wait(2000)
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
      return { pass: state, switchMs, sizes: [...sample.sizes], deltas, gpuMs }
    }
    return { gpu, directDrawMs, firstDrawMs, timerQuery: !!ext, userAgent: navigator.userAgent }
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
  for (const use3D of [false, true, true, false, false, true]) {
    const sample = await page.evaluate(flag => window.runEclipse(flag, 8000), use3D)
    console.log(JSON.stringify({ ...summary(sample), switchMs: round(sample.switchMs) }))
    if (!runs.some(r => r.pass === sample.pass)) await page.screenshot({ path: out + '/' + sample.pass + '.png' })
    runs.push(sample)
  }
  const results = ['original','3d'].map(pass => {
    const group = runs.filter(r => r.pass === pass)
    return summary({ pass, sizes: [...new Set(group.flatMap(r=>r.sizes))],
      deltas: group.flatMap(r=>r.deltas), gpuMs: group.flatMap(r=>r.gpuMs) })
  })
  console.table(results)
  await writeFile(out+'/result.json', JSON.stringify({ info, width, height, results, runs },null,2)+'\n')
} finally {
  await browser.close()
}

// Bake the studio buttons and the temporary no-WebGL background from the production shader.
// Run from the repository root with the private Node runtime and the Playwright Chromium build.
import { mkdir } from 'node:fs/promises'
import { build } from 'esbuild'
import { chromium } from '@playwright/test'
import sharp from 'sharp'

const { outputFiles } = await build({
  stdin: {
    contents: "export * from './app/lib/scenes-gl'; export * from './app/lib/scenes-palette'",
    resolveDir: process.cwd(),
  },
  bundle: true,
  write: false,
  globalName: 'scenes',
})
const browser = await chromium.launch()
try {
  const page = await browser.newPage()
  // The production renderer limits the buffer to 55% of CSS size on software WebGL.
  await page.setContent('<canvas style="width:1760px;height:1056px"></canvas>')
  await page.addScriptTag({ content: outputFiles[0].text })
  const names = await page.evaluate(async () => {
    window.surface = document.querySelector('canvas')
    window.firstFrame = new Promise((resolve, reject) => {
      window.renderer = scenes.createScenesRenderer(surface, () => reject(Error('WebGL context lost')), { onFirstFrame: resolve })
    })
    if (!renderer) throw Error('WebGL2 unavailable or scene shader failed to link')
    renderer.resize()
    return [...scenes.WEB_SCENES, ...scenes.SCENES_STUDIO_PRESETS.map(p => p.id)]
  })
  await mkdir('public/scenes', { recursive: true })
  for (const name of names) {
    const { image, thumbnail } = await page.evaluate(async id => {
      const look = scenes.SCENES_STUDIO_PRESETS.find(p => p.id === id)
      const scene = look?.singleScene ?? id
      const grade = look && {
        mode: look.colorMode, preset: look.colorPreset, intensity: look.colorIntensity,
        atmosphere: look.atmosphere, hueShift: look.hueShift,
      }
      renderer.setScene(scene, true)
      renderer.setPalette(scenes.resolveScenesPalette(scene, null, null, grade), true)
      renderer.setBlend(look?.blendMode ?? 'none', look?.blendScene ?? 'orbit', look?.blendBalance ?? .45, true)
      renderer.setStyle({ atmosphere: scenes.atmosphereGain(look?.atmosphere ?? 'balanced') })
      renderer.renderOnce()
      await new Promise(requestAnimationFrame)
      await window.firstFrame
      return { image: surface.toDataURL(), thumbnail: look?.sceneMode === 'auto' }
    }, name)
    const result = await sharp(Buffer.from(image.split(',')[1], 'base64'))
      .resize(thumbnail ? 360 : 960)
      .webp({ quality: thumbnail ? 88 : 82 })
      .toFile('public/scenes/' + name + '.webp')
    console.log(name, result.width, result.height, result.size)
  }
} finally {
  await browser.close()
}

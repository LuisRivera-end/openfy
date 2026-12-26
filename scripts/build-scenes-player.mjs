import { build } from 'vite'
import tailwindcss from '@tailwindcss/vite'
import vue from '@vitejs/plugin-vue'
import AutoImport from 'unimport/unplugin'
import { copyFile, mkdir, readFile, writeFile } from 'node:fs/promises'
import { fileURLToPath } from 'node:url'
import path from 'node:path'

const root = fileURLToPath(new URL('../', import.meta.url))
const outDir = path.resolve(root, process.argv[2] || 'output/scenes-player')
const adapter = path.resolve(root, 'scenes-player/bridge.ts').replaceAll('\\', '/')
const app = path.resolve(root, 'app').replaceAll('\\', '/')

// The WinUI host serves this directory at its own HTTPS origin. Only the native
// clock, cover and audio source replace Nuxt services. Keep the lazy GPU chunks.
await build({
  root: path.join(root, 'scenes-player'),
  configFile: false,
  publicDir: false,
  define: { 'import.meta.client': 'true', 'import.meta.server': 'false' },
  resolve: { alias: [
    { find: /^(?:\.\.\/lib|\.)\/audio-graph$/, replacement: adapter },
    { find: /^\.\.\/composables\/use(?:Artwork|MobileBigPicture)$/, replacement: adapter },
  ] },
  plugins: [
    vue(), tailwindcss(),
    AutoImport.vite({ dts: false, imports: [
      ...['ref', 'shallowRef', 'computed', 'watch', 'onMounted', 'onBeforeUnmount', 'getCurrentInstance',
        'nextTick', 'useId', 'inject'].map(name => ({ from: 'vue', name })),
      { from: app + '/stores/appearance', name: 'useAppearanceStore' },
      { from: app + '/composables/useMediaQuery', name: 'useMediaQuery' },
      { from: adapter, name: 'usePlayerStore' },
      { from: adapter, name: 'useI18n' },
    ] }),
  ],
  build: {
    outDir, target: 'es2022', modulePreload: { polyfill: false },
    emptyOutDir: ['desktop/Openfy.Windows/Assets/ScenesPlayer', 'output/scenes-player']
      .some(dir => path.resolve(root, dir) === outDir),
  },
})

const fixture = JSON.parse(await readFile(path.join(root, 'tests/fixtures/scenes-studio-contract.json'), 'utf8'))
await mkdir(path.join(outDir, 'scenes'), { recursive: true })
for (const id of [...fixture.scenes, ...fixture.presets.map(preset => preset.id)]) {
  for (const prefix of ['', '3d-']) {
    const rel = path.join('scenes', prefix + id + '.webp')
    await copyFile(path.join(root, 'public', rel), path.join(outDir, rel))
  }
}
const notices = await Promise.all(['three/LICENSE', 'vue/LICENSE', 'pinia/LICENSE', '@fontsource/anton/LICENSE',
  '@lucide/vue/LICENSE', 'gsap/package.json'].map(async file => {
  const text = await readFile(path.join(root, 'node_modules', file), 'utf8')
  return file.startsWith('gsap/') ? 'GSAP ' + JSON.parse(text).version + ' · ' + JSON.parse(text).license : text
}))
await writeFile(path.join(outDir, 'NOTICE.txt'), notices.join('\n\n'))

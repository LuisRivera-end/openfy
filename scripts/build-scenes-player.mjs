import { build } from 'vite'
import { existsSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import tailwindcss from '@tailwindcss/vite'
import vue from '@vitejs/plugin-vue'
import AutoImport from 'unimport/unplugin'
import { copyFile, mkdir, readFile, writeFile } from 'node:fs/promises'
import { fileURLToPath } from 'node:url'
import path from 'node:path'

const root = fileURLToPath(new URL('../', import.meta.url))
const mobile = process.argv.includes('--mobile')
const mac = process.argv.includes('--mac')
if (mobile && mac) throw new Error('Choose either --mobile or --mac')
const local = mobile || mac
const destination = process.argv.slice(2).find(arg => !arg.startsWith('--'))
const outDir = path.resolve(root, destination || (mac ? 'macos/build/scenes-player' : 'output/scenes-player'))
const adapter = path.resolve(root, 'scenes-player/bridge.ts').replaceAll('\\', '/')
const app = path.resolve(root, 'app').replaceAll('\\', '/')

// Native CI installs with --ignore-scripts. Vue's TS transform resolves the
// Nuxt project references even when building a separate, static entry.
if (!existsSync(path.join(root, '.nuxt/tsconfig.app.json'))) {
  execFileSync(process.execPath, ['node_modules/nuxt/bin/nuxt.mjs', 'prepare'], {
    cwd: root, stdio: 'inherit', windowsHide: true,
    env: { ...process.env, OPENFY_BUILD_DIR: path.join(root, '.nuxt') },
  })
}

// WKWebView cannot load ES modules from sibling file URLs.
await build({
  root: path.join(root, 'scenes-player'),
  base: local ? './' : '/',
  configFile: false,
  publicDir: false,
  define: { 'import.meta.client': 'true', 'import.meta.server': 'false', ...(local && { localStorage: 'window.openfyStorage' }) },
  resolve: { alias: [
    ...(mac ? [{ find: '../lib/scenes-gl', replacement: path.resolve(root, 'scenes-player/mac-renderer.ts').replaceAll('\\', '/') }] : []),
    { find: /^(?:\.\.\/lib|\.)\/audio-graph$/, replacement: adapter },
    { find: /^\.\.\/composables\/use(?:Artwork|MobileBigPicture)$/, replacement: adapter },
  ] },
  plugins: [
    vue(), tailwindcss(),
    mac && {
      name: 'scenes-mac-lifetime',
      // Scope the shared modules' page-lifetime resources to this embedding.
      // Never patch the WebView globals or the other bundles.
      transform(code, id) {
        const file = id.replaceAll('\\', '/')
        if (file === app + '/lib/scenes-shader.ts') {
          return "import { schedulePoll as setTimeout } from '../../scenes-player/mac-lifetime'\n" + code
        }
        if (file === app + '/stores/appearance.ts') {
          return "import { appearanceWindow as window, mediaQuery as matchMedia } from '../../scenes-player/mac-lifetime'\n" + code
        }
      },
    },
    local && {
      name: 'scenes-local-files',
      transformIndexHtml: {
        order: 'post',
        handler(html) {
          return html.replace('type="module"', 'defer').replaceAll(' crossorigin', '')
        },
      },
    },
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
    outDir, target: mobile ? ['safari17', 'chrome74'] : mac ? 'safari17' : 'es2022', modulePreload: { polyfill: false },
    ...(local && {
      cssCodeSplit: false,
      rolldownOptions: { output: { codeSplitting: false, format: 'iife' } },
    }),
    emptyOutDir: ['desktop/Openfy.Windows/Assets/ScenesPlayer', 'output/scenes-player', 'macos/build/scenes-player', 'ios/build/scenes-player', 'android/app/build/generated/scenes-player-assets/scenes-player']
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

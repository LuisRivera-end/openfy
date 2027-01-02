import { build, normalizePath } from 'vite'
import vue from '@vitejs/plugin-vue'
import { mkdir, readFile, rm, writeFile } from 'node:fs/promises'
import { fileURLToPath } from 'node:url'
import path from 'node:path'

const root = fileURLToPath(new URL('../', import.meta.url))
const outDir = path.resolve(root, process.argv[2] || 'output/social/client')
const allowed = ['macos/build/social', 'desktop/Openfy.Windows/Assets/Social', 'ios/build/social', 'android/app/build/generated/social-assets/social', 'output/social/client',
  'desktop/Openfy.Windows/bin/Release/net10.0-windows10.0.26100.0/win-x64/Assets/Social']
if (!allowed.some(dir => path.resolve(root, dir) === outDir) && !outDir.endsWith(path.join(path.sep, 'app', 'generated', 'social-assets', 'social'))) {
  throw Error('Unknown social output location')
}
const android = outDir.endsWith(path.join(path.sep, 'social-assets', 'social'))
const mac = outDir === path.resolve(root, 'macos/build/social')
const ios = outDir === path.resolve(root, 'ios/build/social')
const windows = outDir.startsWith(path.resolve(root, 'desktop') + path.sep)
const origin = process.env.OPENFY_SOCIAL_ORIGIN || ''
if (origin && (new URL(origin).origin !== origin || !origin.startsWith('https://'))) throw Error('Expected HTTPS social origin')
// The Mac never had a page: everything is native and there is no older session to move.
if (mac) { await rm(outDir, { recursive: true, force: true }); await mkdir(outDir, { recursive: true }) }
else await build({
  root: path.resolve(root, 'social/native'),
  base: './', configFile: false, publicDir: false, envDir: false,
  // The packaged player is a single classic script. Lazy decoder imports resolve in this document.
  define: { 'import.meta.env.VITE_OPENFY_SOCIAL_ORIGIN': JSON.stringify(origin), 'import.meta.url': 'document.baseURI',
    'import.meta.resolve': 'undefined' },
  plugins: [vue(), ...(windows || android || ios ? [{
    name: 'openfy-native-forms',
    enforce: 'pre',
    resolveId(id, importer) {
      if (id === './main.ts' && importer?.endsWith('/index.html')) return normalizePath(path.join(root, 'social/windows/forms.ts'))
      if (id === './storage' && /\/(near|media)\.ts$/.test(importer || '')) return normalizePath(path.join(root, 'social/windows/form-records.ts'))
    },
  }] : []), {
    name: 'openfy-local-social',
    transformIndexHtml: {
      order: 'post',
      handler(html) { return html.replace('type="module"', 'defer').replaceAll(' crossorigin', '') },
    },
  }],
  build: { outDir, emptyOutDir: true, target: ['safari17','chrome74'], modulePreload: false, cssCodeSplit: false,
    rolldownOptions: { output: { codeSplitting: false, format: 'iife', entryFileNames: 'social.js', assetFileNames: '[name][extname]' } } },
})
const licenses = await Promise.all(['vue/LICENSE','@lucide/vue/LICENSE','qrcode/license','jsqr/LICENSE'].map(async name =>
  readFile(path.join(root, 'node_modules', name), 'utf8')))
await writeFile(path.join(outDir, 'NOTICE.txt'), licenses.join('\n\n'))

// The session runs without a page: inside Openfy's Node process on Windows, QuickJS on Android and JavaScriptCore on iOS
// and the Mac.
if (windows || android || ios || mac) {
  const { build: bundle } = await import('esbuild')
  const { copyFile } = await import('node:fs/promises')
  if (windows) await copyFile(path.join(root, 'social/windows/pipe.mjs'), path.join(outDir, 'pipe.mjs'))
  await bundle({
    ...(windows ? { entryPoints: [path.join(root, 'social/windows/node.ts')], outfile: path.join(outDir, 'session.mjs'),
      platform: 'node', target: 'node22', format: 'esm' } :
    { entryPoints: [path.join(root, `social/${ios ? 'ios' : mac ? 'mac' : 'android'}/session.ts`)], outfile: path.join(outDir, 'session.js'),
      platform: 'browser', target: ios || mac ? 'safari17' : 'es2020', format: 'iife' }),
    bundle: true, minify: true,
    define: { 'process.env.NODE_ENV': '"production"', 'navigator.onLine': 'true', 'localStorage': 'preferences', 'window.matchMedia': 'motionQuery',
      '__VUE_OPTIONS_API__': 'false', '__VUE_PROD_DEVTOOLS__': 'false', '__VUE_PROD_HYDRATION_MISMATCH_DETAILS__': 'false',
      'import.meta.env.VITE_OPENFY_SOCIAL_ORIGIN': JSON.stringify(origin) },
    banner: { js: 'const preferences = { getItem: () => null, setItem() {} }, motionQuery = () => ({ matches: globalThis.__openfyReduced === true })' +
      (windows ? '' : ', navigator = {};') },
    plugins: [{ name: 'native-storage', setup(b) {
      b.onResolve({ filter: /^\.\/storage$/ }, () => ({ path: path.join(root, 'social/windows/records.ts') }))
    } }],
  })
}

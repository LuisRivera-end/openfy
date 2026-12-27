import { build } from 'esbuild'
import { mkdir, writeFile, readFile } from 'node:fs/promises'
import { resolve, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const dest = resolve(process.argv[2] || resolve(root, 'ios/build/provider'))
await mkdir(dest, { recursive: true })

await build({
  entryPoints: [resolve(root, 'ios/provider-js/index.ts')],
  outfile: resolve(dest, 'openfy-provider.js'),
  bundle: true,
  format: 'iife',
  platform: 'browser',
  target: 'es2022',
  keepNames: true,
  minify: false,
  alias: { 'node:crypto': resolve(root, 'android/provider-js/crypto.ts') },
  plugins: [{
    name: 'ios-provider',
    setup(b) {
      b.onResolve({ filter: /^youtubei\.js$/ }, () => ({ path: resolve(root, 'android/provider-js/platform.ts') }))
      b.onResolve({ filter: /^\.\/youtube-evaluator$/ }, () => ({ path: resolve(root, 'android/provider-js/evaluator.ts') }))
    },
  }],
  define: { 'process.env.NODE_ENV': '"production"', 'process.env.OPENFY_MUSIC_VIDEO': 'undefined' },
})

await writeFile(resolve(dest, 'polyfills.js'), await readFile(resolve(root, 'android/provider-js/polyfills.js')))
await writeFile(resolve(dest, 'LICENSE-youtubei.txt'), await readFile(resolve(root, 'node_modules/youtubei.js/LICENSE')))

const iosPolyfills = `// iOS JavaScriptCore host polyfills (evaluated after polyfills.js and before openfy-provider.js).
// Timer host contract: JS delegates scheduling to __setTimeout(id, ms) and cancellation to
// __clearTimeout(id); the Swift host calls globalThis.__fireTimer(id) when a timer fires.
globalThis.navigator = { userAgent: 'Openfy iOS', platform: 'iOS' };

if (typeof globalThis.queueMicrotask !== 'function') {
  globalThis.queueMicrotask = fn => {
    Promise.resolve().then(fn);
  };
}

if (typeof globalThis.setTimeout !== 'function') {
  const timers = new Map();
  let nextTimerId = 1;

  const schedule = (fn, ms, args, interval) => {
    const id = nextTimerId++;
    const delay = Math.max(0, Number(ms) || 0);
    timers.set(id, { fn, args, interval, ms: delay });
    __setTimeout(id, delay);
    return id;
  };

  const cancel = id => {
    if (timers.delete(id)) {
      __clearTimeout(id);
    }
  };

  globalThis.setTimeout = (fn, ms = 0, ...args) => schedule(fn, ms, args, false);
  globalThis.clearTimeout = cancel;
  globalThis.setInterval = (fn, ms = 0, ...args) => schedule(fn, ms, args, true);
  globalThis.clearInterval = cancel;
  globalThis.__fireTimer = id => {
    const entry = timers.get(id);
    if (!entry) return;
    if (!entry.interval) {
      timers.delete(id);
    }
    if (typeof entry.fn === 'function') {
      entry.fn(...entry.args);
    }
    if (entry.interval && timers.has(id)) {
      __setTimeout(id, entry.ms);
    }
  };
}
`
await writeFile(resolve(dest, 'ios-polyfills.js'), iosPolyfills, 'utf8')

const notices = ['Openfy para iOS · GPLv3\n\nCódigo reutilizado bajo MIT\n' + await readFile(resolve(root, 'LICENSE'), 'utf8')]
for (const name of ['youtubei.js', 'core-js', 'web-streams-polyfill', 'fast-text-encoding', 'meriyah', '@bufbuild/protobuf', 'fflate']) {
  const dir = resolve(root, 'node_modules', name)
  const metadata = JSON.parse(await readFile(resolve(dir, 'package.json'), 'utf8'))
  let license = ''
  for (const file of ['LICENSE', 'LICENSE.txt', 'LICENSE.md', 'license', 'LICENSE-MIT']) {
    try {
      license = await readFile(resolve(dir, file), 'utf8')
      break
    } catch {}
  }
  if (name === '@bufbuild/protobuf') {
    license = await readFile(resolve(root, 'android/third-party/protobuf-es-LICENSE.txt'), 'utf8')
      + '\n\n'
      + (await readFile(resolve(dir, 'dist/esm/wire/varint.js'), 'utf8')).split('/**', 1)[0]
  }
  if (!license) throw new Error(`Missing bundled license for ${name}`)
  notices.push(`${name} ${metadata.version}\n${metadata.homepage || metadata.repository?.url || ''}\n\n${license}`)
}

const quickjsVersion = (await readFile(resolve(root, 'ios/third-party/quickjs-ng/VERSION'), 'utf8'))
  .split(/\r?\n/, 1)[0]
  .trim()
const quickjsLicense = await readFile(resolve(root, 'ios/third-party/quickjs-ng/LICENSE'), 'utf8')
notices.push(`${quickjsVersion}\n\n${quickjsLicense}`)
notices.push('Rubik (SIL Open Font License 1.1)\n\n' + await readFile(resolve(root, 'shared/fonts/rubik/OFL.txt'), 'utf8'))

notices.splice(1, 0, await readFile(resolve(root, 'mobile/recognition/NOTICE'), 'utf8'), await readFile(resolve(root, 'mobile/COPYING'), 'utf8'))
await writeFile(resolve(dest, 'NOTICE.txt'), notices.join('\n\n' + '='.repeat(64) + '\n\n'), 'utf8')
console.log('iOS provider bundled (YouTube.js + existing Openfy catalog adapter).')

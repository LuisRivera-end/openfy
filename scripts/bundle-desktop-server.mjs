import { build } from 'esbuild'
import { dirname, resolve } from 'node:path'

// Bundle only the staged Windows copy. Loading the SDK and ORM as individual
// modules opens hundreds of files before the loopback listener can start.
const entry = resolve(process.argv[2], '.output', 'server', 'index.mjs')
await build({
  absWorkingDir: dirname(entry),
  entryPoints: [entry],
  outfile: entry,
  allowOverwrite: true,
  bundle: true,
  platform: 'node',
  target: 'node22',
  format: 'esm',
  keepNames: true,
  // Nitro emits redundant side-effect imports alongside the named imports.
  logOverride: { 'ignored-bare-import': 'silent' },
  // Native libraries and the WASM loader locate assets relative to their modules.
  external: ['better-sqlite3', 'ffmpeg-static', 'sharp', 'quickjs-emscripten', 'vue', 'vue-bundle-renderer', 'unhead'],
  banner: { js: "const require = process.getBuiltinModule('node:module').createRequire(import.meta.url);" },
})

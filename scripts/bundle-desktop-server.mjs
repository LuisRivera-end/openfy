import { build } from 'esbuild'
import { readFile, writeFile } from 'node:fs/promises'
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
  // V8 keeps the source in memory. Identifiers stay readable for the error logs.
  minifyWhitespace: true,
  minifySyntax: true,
  legalComments: 'external',
  charset: 'ascii',
  // Nitro emits redundant side-effect imports alongside the named imports.
  logOverride: { 'ignored-bare-import': 'silent' },
  // Native libraries and the WASM loader locate assets relative to their modules.
  external: ['better-sqlite3', 'ffmpeg-static', 'sharp', 'quickjs-emscripten', 'vue', 'vue-bundle-renderer', 'unhead'],
  banner: { js: "const require = process.getBuiltinModule('node:module').createRequire(import.meta.url);" },
})

// esbuild leaves non-ASCII text inside regular expressions and templates. A single such character
// makes V8 store the whole source as UTF-16, twice the size.
const source = await readFile(entry, 'utf8')
if (/String\.raw`[^`]*[^\x00-\x7f]|\\[^\x00-\x7f]/.test(source)) throw new Error('String.raw o barra invertida ante un carácter no ASCII: el escape cambiaría su valor.')
await writeFile(entry, source.replace(/[^\x00-\x7f]/g, c => '\\u' + c.charCodeAt(0).toString(16).padStart(4, '0')))

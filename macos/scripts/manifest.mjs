// Writes openfy-macos-update.json, the manifest that MacUpdates.swift checks before offering a release.
// Usage: node macos/scripts/manifest.mjs <dmg> <tag> <minimum macOS> <output>
import { createHash } from 'node:crypto'
import { readFile, writeFile } from 'node:fs/promises'

const [dmg, tag, minOSVersion, output] = process.argv.slice(2)
const match = /^v(\d+\.\d+\.\d+)-build\.(\d+)$/.exec(tag ?? '')
if (!match || !/^\d+(\.\d+){0,2}$/.test(minOSVersion ?? '') || !output) throw new Error('Uso: manifest.mjs <dmg> <etiqueta> <macOS mínimo> <salida>')
const bytes = await readFile(dmg)
await writeFile(output, JSON.stringify({
  version: match[1],
  buildVersion: match[2],
  bundleIdentifier: 'app.openfy.macos',
  channel: 'beta',
  minOSVersion,
  size: bytes.length,
  sha256: createHash('sha256').update(bytes).digest('hex'),
  downloadURL: `https://github.com/LuisRivera-end/openfy/releases/download/${tag}/Openfy-macos.dmg`
}, null, 2) + '\n')

// Writes openfy-ios-source-entry.json for one unsigned .ipa (consumed by site/scripts/build-altstore-source.mjs).
// Usage: node ios/scripts/source-entry.mjs <ipa> <info-plist.json> <tag> <repo> <output>
import { createHash } from 'node:crypto'
import { readFile, stat, writeFile } from 'node:fs/promises'
import { resolve, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const [ipa, plistJson, tag, repo, output] = process.argv.slice(2)
if (!ipa || !plistJson || !tag || !repo || !output) {
  console.error('Uso: node ios/scripts/source-entry.mjs <ipa> <info-plist.json> <tag> <repo> <salida>')
  process.exit(1)
}

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const match = /^v(\d+\.\d+\.\d+)-build\.(\d+)$/.exec(tag)
if (!match) throw new Error(`Etiqueta no válida: ${tag}`)
const [, version, buildVersion] = match

const pkg = JSON.parse(await readFile(resolve(root, 'package.json'), 'utf8'))
if (pkg.version !== version) throw new Error(`package.json (${pkg.version}) no coincide con la etiqueta (${version})`)

const info = JSON.parse(await readFile(plistJson, 'utf8'))
const channel = pkg.openfyChannel || 'stable'
if (channel !== 'stable') throw new Error('El IPA requiere el canal estable')
if ((info.OpenfyChannel ?? 'stable') !== channel) throw new Error('El canal del IPA no coincide con package.json')
const notes = JSON.parse(await readFile(resolve(root, 'shared/release-notes.json'), 'utf8'))
const release = notes.releases.find(entry => entry.version === version)
if (!release) throw new Error(`Falta la entrada ${version} en shared/release-notes.json`)

const bytes = await readFile(ipa)
const privacy = Object.fromEntries(Object.entries(info)
  .filter(([key, value]) => /^NS\w+UsageDescription$/.test(key) && typeof value === 'string'))

const entry = {
  bundleIdentifier: info.CFBundleIdentifier,
  version,
  channel,
  buildVersion,
  date: new Date().toISOString().replace(/\.\d{3}Z$/, 'Z'),
  size: (await stat(ipa)).size,
  sha256: createHash('sha256').update(bytes).digest('hex'),
  minOSVersion: String(info.MinimumOSVersion || '17.0'),
  downloadURL: `https://github.com/${repo}/releases/download/${tag}/Openfy-ios.ipa`,
  localizedDescription: [release.summary, ...release.items.map(item => `• ${item.text}`)].join('\n'),
  appPermissions: { privacy },
}
await writeFile(output, JSON.stringify(entry, null, 2) + '\n')
console.log(`Entrada de la Source: ${version} (${buildVersion}), ${entry.size} bytes`)

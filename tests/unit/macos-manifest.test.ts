import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, expect, it } from 'vitest'

const script = 'macos/scripts/manifest.mjs'
let dir = ''
afterEach(() => { if (dir) rmSync(dir, { recursive: true, force: true }) })

it('writes every field the Mac updater checks', () => {
  dir = mkdtempSync(join(tmpdir(), 'openfy-dmg-'))
  const dmg = join(dir, 'Openfy-macos.dmg'), out = join(dir, 'openfy-macos-update.json')
  writeFileSync(dmg, 'imagen de prueba')
  execFileSync(process.execPath, [script, dmg, 'v1.0.0-build.1798400000', '14.0', out])
  const entry = JSON.parse(readFileSync(out, 'utf8'))
  expect(entry).toEqual({
    version: '1.0.0', buildVersion: '1798400000', bundleIdentifier: 'app.openfy.macos', channel: 'beta', minOSVersion: '14.0',
    size: 16, sha256: createHash('sha256').update('imagen de prueba').digest('hex'),
    downloadURL: 'https://github.com/LuisRivera-end/openfy/releases/download/v1.0.0-build.1798400000/Openfy-macos.dmg'
  })
  // The struct decoded by the app and this file must name the same fields.
  const fields = /struct MacRelease[^{]*\{([\s\S]*?)static let/.exec(readFileSync('macos/Openfy/Desktop/MacUpdates.swift', 'utf8'))![1]!
  expect([...fields.matchAll(/let (\w+):/g)].map(m => m[1]).sort()).toEqual(Object.keys(entry).sort())
})

it('rejects an invalid tag', () => {
  dir = mkdtempSync(join(tmpdir(), 'openfy-dmg-'))
  const dmg = join(dir, 'a.dmg')
  writeFileSync(dmg, 'x')
  expect(() => execFileSync(process.execPath, [script, dmg, 'v1.0.0', '14.0', join(dir, 'o.json')], { stdio: 'pipe' })).toThrow()
})

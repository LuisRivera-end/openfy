import { describe, expect, it } from 'vitest'
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import contract from '../fixtures/font-name-contract.json'
import { parseSfntFont } from '../../shared/utils/font-name'
import {
  DEFAULT_FONT,
  FONT_CATALOG,
  WEB_FONT_PRESETS,
  customFontIdFromChoice,
  isFontChoice,
  normalizeWebFontChoice,
  resolveChromeWebLogo,
  resolveWebLogo,
  webFontStack,
  buildWebManifest,
} from '../../shared/utils/branding'
import { colorLogo } from '../../shared/utils/theme-colors'

const root = join(import.meta.dirname, '../..')

describe('branding contract', () => {
  it('parses every TTF sample in the font-name contract', () => {
    for (const sample of contract.samples) {
      const bytes = readFileSync(join(root, sample.path))
      const parsed = parseSfntFont(bytes)
      expect(parsed.format).toBe(sample.format)
      expect(parsed.family).toBe(sample.family)
      expect(parsed.legacyFamily).toBe(sample.legacyFamily)
      expect(parsed.weight).toBe(sample.weight)
    }
  })

  it('rejects malformed, too-small, and .ttc font buffers', () => {
    expect(() => parseSfntFont(new Uint8Array(4))).toThrow()
    const ttc = new Uint8Array(32)
    ttc.set([0x74, 0x74, 0x63, 0x66]) // 'ttcf'
    expect(() => parseSfntFont(ttc)).toThrow(/collections/i)
    const bogus = new Uint8Array(32)
    bogus.set([0xde, 0xad, 0xbe, 0xef])
    expect(() => parseSfntFont(bogus)).toThrow()
  })

  it('validates the font catalog and choices', () => {
    expect(WEB_FONT_PRESETS.length).toBeGreaterThanOrEqual(13)
    expect(FONT_CATALOG.some(f => f.id === DEFAULT_FONT)).toBe(true)

    expect(isFontChoice('openfy')).toBe(true)
    expect(isFontChoice('custom:0123456789abcdef')).toBe(true)
    expect(isFontChoice('custom:bad')).toBe(false)
    expect(normalizeWebFontChoice('nonexistent')).toBe(DEFAULT_FONT)
    expect(customFontIdFromChoice('custom:0123456789abcdef')).toBe('0123456789abcdef')
    expect(webFontStack('custom:0123456789abcdef')).toContain('"openfy-user-0123456789abcdef"')

  })

  it('follows the style colour inside Openfy and keeps the original icon outside', () => {
    expect(resolveWebLogo('classic', 'dark', '#1a73e8')).toBe('/icons/openfy.svg')
    for (const theme of ['glass', 'clay', 'minimal'] as const) {
      const dark = decodeURIComponent(resolveWebLogo(theme, 'dark', '#1a73e8'))
      const light = decodeURIComponent(resolveWebLogo(theme, 'light', '#1a73e8'))
      expect(dark).toContain(colorLogo('#1a73e8').accent.toLowerCase())
      expect(light).toContain(colorLogo('#1a73e8').lightAccent.toLowerCase())
    }
    expect(buildWebManifest().id).toBe('/')
    expect(buildWebManifest().icons[0]!.src).toBe('/icons/icon-192.png')

    const base = resolveWebLogo('classic', 'light')
    expect(resolveChromeWebLogo(base, null)).toBe(base)
    // Tinted page chrome is always dark.
    const tinted = decodeURIComponent(resolveChromeWebLogo(base, '#471408'))
    expect(tinted).toContain(colorLogo('#471408').accent.toLowerCase())
    expect(tinted).toContain(colorLogo('#471408').bg.toLowerCase())
  })

  it('keeps generated web and Windows icons in sync', () => {
    expect(() => execFileSync(process.execPath, ['scripts/create-icons.mjs', '--check'], { stdio: 'pipe', cwd: root })).not.toThrow()
  })
})

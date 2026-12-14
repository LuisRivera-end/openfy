import { describe, expect, it } from 'vitest'
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import contract from '../fixtures/font-name-contract.json'
import { parseSfntFont } from '../../shared/utils/font-name'
import {
  DEFAULT_FONT,
  DEFAULT_LOGO,
  FONT_CATALOG,
  OFFICIAL_LOGOS,
  WEB_FONT_PRESETS,
  customFontIdFromChoice,
  isFontChoice,
  isLogoChoice,
  normalizeLogoChoice,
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

  it('validates logo and font catalogs and resolves web variants', () => {
    expect(OFFICIAL_LOGOS.map(l => l.id)).toEqual(['classic', 'lilac'])
    expect(WEB_FONT_PRESETS.length).toBeGreaterThanOrEqual(13)
    expect(FONT_CATALOG.some(f => f.id === DEFAULT_FONT)).toBe(true)

    expect(isLogoChoice('auto')).toBe(true)
    expect(isLogoChoice('classic')).toBe(true)
    expect(isLogoChoice('lilac')).toBe(true)
    expect(isLogoChoice('custom')).toBe(true)
    expect(isLogoChoice('yellow')).toBe(false)
    expect(normalizeLogoChoice('unknown')).toBe(DEFAULT_LOGO)

    expect(resolveWebLogo('auto', 'classic', 'dark').logoUrl).toBe('/icons/openfy.svg')
    expect(resolveWebLogo('auto', 'glass', 'dark').logoUrl).toBe('/icons/lilac/openfy.svg')
    expect(resolveWebLogo('auto', 'glass', 'light').logoUrl).toBe('/icons/lilac-light/openfy.svg')
    expect(resolveWebLogo('auto', 'clay', 'dark').logoUrl).toBe('/icons/lilac/openfy.svg')
    expect(resolveWebLogo('auto', 'clay', 'light').logoUrl).toBe('/icons/lilac-light/openfy.svg')
    expect(resolveWebLogo('auto', 'minimal', 'dark').logoUrl).toBe('/icons/lilac/openfy.svg')
    expect(resolveWebLogo('auto', 'minimal', 'light').logoUrl).toBe('/icons/lilac-light/openfy.svg')
    expect(resolveWebLogo('classic', 'glass', 'dark').logoUrl).toBe('/icons/openfy.svg')
    expect(resolveWebLogo('lilac', 'classic', 'dark').manifestLogo).toBe('lilac')
    expect(resolveWebLogo('custom', 'classic', 'dark', null).logoUrl).toBe('/icons/openfy.svg')
    expect(resolveWebLogo('custom', 'classic', 'dark', 'data:image/png;base64,abc')).toMatchObject({
      variant: 'custom',
      isCustom: true,
      logoUrl: 'data:image/png;base64,abc',
      manifestLogo: 'classic',
    })

    expect(isFontChoice('openfy')).toBe(true)
    expect(isFontChoice('custom:0123456789abcdef')).toBe(true)
    expect(isFontChoice('custom:bad')).toBe(false)
    expect(normalizeWebFontChoice('nonexistent')).toBe(DEFAULT_FONT)
    expect(customFontIdFromChoice('custom:0123456789abcdef')).toBe('0123456789abcdef')
    expect(webFontStack('custom:0123456789abcdef')).toContain('"openfy-user-0123456789abcdef"')

    const classicManifest = buildWebManifest(null)
    expect(classicManifest.id).toBe('/')
    expect(classicManifest.icons[0]!.src).toBe('/icons/icon-192.png')
    const lilacManifest = buildWebManifest('lilac')
    expect(lilacManifest.id).toBe('/')
    expect(lilacManifest.icons[0]!.src).toBe('/icons/lilac/icon-192.png')
    expect(buildWebManifest('unknown').icons[0]!.src).toBe('/icons/icon-192.png')

    const expectedTintAccent = colorLogo('#471408').accent.toLowerCase()
    for (const theme of ['classic', 'glass', 'clay', 'minimal'] as const) {
      for (const mode of ['dark', 'light'] as const) {
        const base = resolveWebLogo('auto', theme, mode)
        expect(resolveChromeWebLogo(base, 'auto', null)).toBe(base)
        const tinted = resolveChromeWebLogo(base, 'auto', '#471408')
        expect(tinted.variant).toBe('tinted')
        expect(decodeURIComponent(tinted.logoUrl)).toContain(expectedTintAccent)
        // Always renders dark variant because tinted page chrome is always dark.
        expect(decodeURIComponent(tinted.logoUrl)).toContain(colorLogo('#471408').bg.toLowerCase())
      }
    }
    const lilacBase = resolveWebLogo('lilac', 'classic', 'light')
    expect(decodeURIComponent(resolveChromeWebLogo(lilacBase, 'lilac', '#471408').logoUrl)).toContain(expectedTintAccent)
    const explicitClassic = resolveWebLogo('classic', 'clay', 'dark')
    expect(resolveChromeWebLogo(explicitClassic, 'classic', '#471408')).toBe(explicitClassic)
    const customLogo = resolveWebLogo('custom', 'clay', 'dark', 'data:image/png;base64,abc')
    expect(resolveChromeWebLogo(customLogo, 'custom', '#471408')).toBe(customLogo)
    const missingCustom = resolveWebLogo('custom', 'clay', 'dark', null)
    expect(decodeURIComponent(resolveChromeWebLogo(missingCustom, 'custom', '#471408').logoUrl)).toContain(expectedTintAccent)
  })

  it('keeps generated web, Windows, and Android branding icons and aliases in sync', () => {
    expect(() => execFileSync(process.execPath, ['scripts/create-icons.mjs', '--check'], { stdio: 'pipe', cwd: root })).not.toThrow()
  })
})

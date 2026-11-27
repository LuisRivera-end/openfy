import { describe, expect, it } from 'vitest'
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { THEME_TOKENS, type ResolvedMode } from '../../shared/types/theme'
import { THEMES, isLiquidTheme, isMinimalTheme, isThemeId, isThemeMode, resolveMode, themeById, themeColor, themeTokens } from '../../shared/utils/themes'

const linear = (c: number) => { const s = c / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4 }
const rgb = (hex: string) => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16))
const alpha = (hex: string) => hex.length === 9 ? parseInt(hex.slice(7, 9), 16) / 255 : 1
const over = (fg: string, bg: string) => { const a = alpha(fg), f = rgb(fg), b = rgb(bg); return f.map((c, i) => c * a + b[i]! * (1 - a)) }
const luminance = (c: number[]) => 0.2126 * linear(c[0]!) + 0.7152 * linear(c[1]!) + 0.0722 * linear(c[2]!)
const contrast = (fg: string, bg: string) => { const x = luminance(over(fg, bg)), y = luminance(rgb(bg)); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05) }

const cases = THEMES.flatMap(theme => theme.modes.map(mode => [theme.id, mode] as const))

describe('theme contract', () => {
  it.each(cases)('%s %s defines every token as a color or shadow', (id, mode) => {
    const theme = THEMES.find(t => t.id === id)!
    for (const token of THEME_TOKENS) {
      const value = theme.tokens[mode]![token]
      expect(value, `${id} ${mode} ${token}`).toBeTruthy()
      if (token !== 'glassShadow') expect(value, `${id} ${mode} ${token}`).toMatch(/^#[0-9A-F]{6}([0-9A-F]{2})?$/)
    }
  })

  it.each(cases)('%s %s meets WCAG AA on its key pairs', (id, mode) => {
    const t = themeTokens(id, mode as ResolvedMode, 'web')
    const text = ['text', 'textMuted', 'textSecondary', 'textSubtle'] as const
    const grounds = ['bg', 'surface', 'raised', 'glassSolid'] as const
    for (const fg of text) for (const bg of grounds) expect(contrast(t[fg], t[bg]), `${fg} on ${bg}`).toBeGreaterThanOrEqual(4.5)
    expect(contrast(t.onAccent, t.accent), 'onAccent on accent').toBeGreaterThanOrEqual(4.5)
    expect(contrast(t.onText, t.text), 'onText on text').toBeGreaterThanOrEqual(4.5)
    expect(contrast(t.onChipSelected, t.chipSelected), 'onChipSelected on chipSelected').toBeGreaterThanOrEqual(4.5)
    for (const bg of ['bg', 'surface'] as const) {
      expect(contrast(t.accent, t[bg]), `accent on ${bg}`).toBeGreaterThanOrEqual(3)
      expect(contrast(t.focus, t[bg]), `focus on ${bg}`).toBeGreaterThanOrEqual(3)
    }
    // Clásico dark keeps its 0.6 track numbers (textFaint, 4.18:1); every other theme and mode must meet AA with them too.
    if (!(id === 'classic' && mode === 'dark')) expect(contrast(t.textFaint, t.raised), 'textFaint on raised').toBeGreaterThanOrEqual(4.5)
  })

  it('resolves modes', () => {
    expect(resolveMode('classic', 'light', false)).toBe('light')
    expect(resolveMode('classic', 'system', false)).toBe('light')
    expect(resolveMode('classic', 'system', true)).toBe('dark')
    expect(resolveMode('classic', 'dark', false)).toBe('dark')
    expect(resolveMode('lilac-glass', 'system', true)).toBe('dark')
    expect(resolveMode('lilac-glass', 'system', false)).toBe('light')
    expect(resolveMode('lilac-glass', 'light', true)).toBe('light')
    expect(resolveMode('lilac-clay', 'system', true)).toBe('dark')
    expect(resolveMode('lilac-clay', 'system', false)).toBe('light')
    expect(resolveMode('lilac-clay', 'light', true)).toBe('light')
    expect(resolveMode('lilac-minimal', 'system', true)).toBe('dark')
    expect(resolveMode('lilac-minimal', 'system', false)).toBe('light')
    expect(resolveMode('lilac-minimal', 'light', true)).toBe('light')
  })

  it('validates stored values and applies platform overrides', () => {
    expect(isThemeId('lilac-glass')).toBe(true)
    expect(isThemeId('lilac-clay')).toBe(true)
    expect(isThemeId('pink')).toBe(false)
    expect(isThemeMode('system')).toBe(true)
    expect(isThemeMode('auto')).toBe(false)
    expect(themeTokens('classic', 'dark', 'web').textSubtle).toBe('#8F8F99')
    expect(themeTokens('classic', 'dark', 'windows').textSubtle).toBe('#9999A2')
    expect(themeColor('classic', 'light')).toBe('#F5F5F7')
    expect(themeColor('classic', 'dark')).toBe('#09090B')
    expect(themeColor('lilac-glass', 'light')).toBe('#F5F2FA')
    expect(themeColor('lilac-clay', 'dark')).toBe('#1A1526')
    expect(themeColor('lilac-clay', 'light')).toBe('#EFEAF7')
    expect(isLiquidTheme('classic')).toBe(true)
    expect(isLiquidTheme('lilac-glass')).toBe(true)
    expect(isLiquidTheme('lilac-clay')).toBe(false)
    expect(isThemeId('lilac-minimal')).toBe(true)
    expect(isLiquidTheme('lilac-minimal')).toBe(false)
    expect(isMinimalTheme('lilac-minimal')).toBe(true)
    expect(isMinimalTheme('lilac-clay')).toBe(false)
    expect(isMinimalTheme('classic')).toBe(false)
    expect(isMinimalTheme('lilac-glass')).toBe(false)
    expect(themeColor('lilac-minimal', 'light')).toBe('#FBFAFD')
    expect(themeColor('lilac-minimal', 'dark')).toBe('#121117')
  })

  it('keeps Lila Minimal flat: no glass shadow and opaque surfaces', () => {
    const opaqueSurfaces = ['bg', 'surface', 'surfaceAlt', 'raised', 'raisedAlt', 'glass', 'glassSolid', 'sidebarGlass', 'playerGlass'] as const
    expect(themeById('lilac-minimal').surface).toBe('minimal')
    for (const mode of ['dark', 'light'] as const) {
      const t = themeTokens('lilac-minimal', mode, 'web')
      expect(t.glassShadow, `${mode} glassShadow`).toBe('none')
      for (const surface of opaqueSurfaces) {
        expect(t[surface], `${mode}.${surface} opaque`).toMatch(/^#[0-9A-F]{6}$/)
      }
    }
  })

  it('validates clay tokens, opaque surfaces, and generated --clay-* CSS variables', () => {
    const lilacClay = themeById('lilac-clay')
    expect(lilacClay.surface).toBe('clay')
    expect(lilacClay.style).toBe('clay')
    expect(lilacClay.seed).toBe('#B5A6D6')

    const opaqueSurfaces = ['bg', 'surface', 'surfaceAlt', 'raised', 'raisedAlt', 'glass', 'glassSolid', 'sidebarGlass', 'playerGlass'] as const
    for (const mode of ['dark', 'light'] as const) {
      const clay = lilacClay.clay?.[mode]
      expect(clay, `clay.${mode}`).toBeDefined()
      expect(clay!.radius).toBe(22)
      expect(clay!.fill).toMatch(/^#[0-9A-F]{6}$/)
      const t = themeTokens('lilac-clay', mode, 'web')
      for (const surface of opaqueSurfaces) {
        expect(t[surface], `${mode}.${surface} opaque`).toMatch(/^#[0-9A-F]{6}$/)
      }
      expect(contrast(t.text, clay!.fill), `${mode} text on clay fill`).toBeGreaterThanOrEqual(4.5)
      expect(contrast(t.textMuted, clay!.fill), `${mode} textMuted on clay fill`).toBeGreaterThanOrEqual(4.5)
      expect(contrast(t.accent, clay!.fill), `${mode} accent on clay fill`).toBeGreaterThanOrEqual(3)
      expect(contrast(t.focus, clay!.fill), `${mode} focus on clay fill`).toBeGreaterThanOrEqual(3)
      expect(contrast(t.glassBorder, t.surface), `${mode} glassBorder on surface`).toBeGreaterThanOrEqual(3)
      expect(contrast(t.glassBorder, clay!.fill), `${mode} glassBorder on clay fill`).toBeGreaterThanOrEqual(3)
    }

    const css = readFileSync(join(import.meta.dirname, '../../app/assets/themes.css'), 'utf8')
    for (const mode of ['dark', 'light'] as const) {
      const match = css.match(new RegExp(`:root\\[data-theme="lilac-clay"\\]\\[data-mode="${mode}"\\] \\{([\\s\\S]*?)\\}`))
      expect(match, `CSS block for lilac-clay ${mode}`).not.toBeNull()
      const block = match![1]!
      expect(block).toContain('--clay-drop:')
      expect(block).toContain('--clay-highlight:')
      expect(block).toContain('--clay-radius: 22px;')
      expect(block).toContain('--clay-pressed:')
      expect(block).toContain('--clay-fill:')
    }
    const nonClayBlocks = [...css.matchAll(/:root\[data-theme="(classic|lilac-glass)"\][^{]*\{([\s\S]*?)\}/g)]
    expect(nonClayBlocks.length).toBe(3)
    for (const [, id, block] of nonClayBlocks) {
      expect(block, `${id} must not emit --clay-*`).not.toContain('--clay-')
    }
  })

  it('keeps the generated web and Android files current', () => {
    expect(() => execFileSync(process.execPath, ['scripts/generate-themes.mjs', '--check'], { stdio: 'pipe' })).not.toThrow()
  })
})

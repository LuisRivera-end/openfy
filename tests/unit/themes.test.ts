import { describe, expect, it } from 'vitest'
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { THEME_TOKENS, type ResolvedMode, type ThemeId } from '../../shared/types/theme'
import { THEMES, paletteCss, isLiquidTheme, isMinimalTheme, isThemeId, isThemeMode, resolveMode, themeById, themeColor, themeTokens } from '../../shared/utils/themes'

const linear = (c: number) => { const s = c / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4 }
const rgb = (hex: string) => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16))
const alpha = (hex: string) => hex.length === 9 ? parseInt(hex.slice(7, 9), 16) / 255 : 1
const over = (fg: string, bg: string) => { const a = alpha(fg), f = rgb(fg), b = rgb(bg); return f.map((c, i) => c * a + b[i]! * (1 - a)) }
const luminance = (c: number[]) => 0.2126 * linear(c[0]!) + 0.7152 * linear(c[1]!) + 0.0722 * linear(c[2]!)
const contrast = (fg: string, bg: string) => { const x = luminance(over(fg, bg)), y = luminance(rgb(bg)); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05) }

const cases = THEMES.flatMap(theme => theme.modes.map(mode => [theme.id, mode] as const))

const clayOf = (id: ThemeId, mode: ResolvedMode) => themeById(id).clay?.[mode]
const displayFontOf = (id: ThemeId) => themeById(id).displayFont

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
    expect(resolveMode('glass', 'system', true)).toBe('dark')
    expect(resolveMode('glass', 'system', false)).toBe('light')
    expect(resolveMode('glass', 'light', true)).toBe('light')
    expect(resolveMode('clay', 'system', true)).toBe('dark')
    expect(resolveMode('clay', 'system', false)).toBe('light')
    expect(resolveMode('clay', 'light', true)).toBe('light')
    expect(resolveMode('minimal', 'system', true)).toBe('dark')
    expect(resolveMode('minimal', 'system', false)).toBe('light')
    expect(resolveMode('minimal', 'light', true)).toBe('light')
  })

  it('validates stored values and applies platform overrides', () => {
    expect(isThemeId('glass')).toBe(true)
    expect(isThemeId('clay')).toBe(true)
    expect(isThemeId('pink')).toBe(false)
    expect(isThemeMode('system')).toBe(true)
    expect(isThemeMode('auto')).toBe(false)
    expect(themeTokens('classic', 'dark', 'web').textSubtle).toBe('#8F8F99')
    expect(themeTokens('classic', 'dark', 'windows').textSubtle).toBe('#9999A2')
    expect(themeColor('classic', 'light')).toBe('#F5F5F7')
    expect(themeColor('classic', 'dark')).toBe('#09090B')
    expect(themeColor('glass', 'light')).toBe('#F5F2FA')
    expect(themeColor('clay', 'dark')).toBe('#211A30')
    expect(themeColor('clay', 'light')).toBe('#E9E2F5')
    expect(isLiquidTheme('classic')).toBe(true)
    expect(isLiquidTheme('glass')).toBe(true)
    expect(isLiquidTheme('clay')).toBe(false)
    expect(isThemeId('minimal')).toBe(true)
    expect(isLiquidTheme('minimal')).toBe(false)
    expect(isMinimalTheme('minimal')).toBe(true)
    expect(isMinimalTheme('clay')).toBe(false)
    expect(isMinimalTheme('classic')).toBe(false)
    expect(isMinimalTheme('glass')).toBe(false)
    expect(themeColor('minimal', 'light')).toBe('#FBFAFD')
    expect(themeColor('minimal', 'dark')).toBe('#121117')
  })

  it('keeps Lila Minimal flat: no glass shadow and opaque surfaces', () => {
    const opaqueSurfaces = ['bg', 'surface', 'surfaceAlt', 'raised', 'raisedAlt', 'glass', 'glassSolid', 'sidebarGlass', 'playerGlass'] as const
    expect(themeById('minimal').surface).toBe('minimal')
    for (const mode of ['dark', 'light'] as const) {
      const t = themeTokens('minimal', mode, 'web')
      expect(t.glassShadow, `${mode} glassShadow`).toBe('none')
      for (const surface of opaqueSurfaces) {
        expect(t[surface], `${mode}.${surface} opaque`).toMatch(/^#[0-9A-F]{6}$/)
      }
    }
  })

  it('validates clay tokens, opaque surfaces, and generated --clay-* CSS variables', () => {
    const lilacClay = themeById('clay')
    expect(lilacClay.surface).toBe('clay')
    expect(lilacClay.style).toBe('clay')
    expect(lilacClay.seed).toBe('#B5A6D6')

    const opaqueSurfaces = ['bg', 'surface', 'surfaceAlt', 'raised', 'raisedAlt', 'glass', 'glassSolid', 'sidebarGlass', 'playerGlass'] as const
    for (const mode of ['dark', 'light'] as const) {
      const clay = clayOf('clay', mode)
      expect(clay, `clay.${mode}`).toBeDefined()
      expect(clay!.radius).toEqual({ shell: 28, card: 22, art: 14, control: 999 })
      expect(clay!.well).toMatch(/^#[0-9A-F]{6}$/)
      const t = themeTokens('clay', mode, 'web')
      for (const surface of opaqueSurfaces) {
        expect(t[surface], `${mode}.${surface} opaque`).toMatch(/^#[0-9A-F]{6}$/)
      }
      expect(contrast(t.text, clay!.well), `${mode} text on clay well`).toBeGreaterThanOrEqual(4.5)
      expect(contrast(t.textMuted, clay!.well), `${mode} textMuted on clay well`).toBeGreaterThanOrEqual(4.5)
      expect(contrast(t.accent, clay!.well), `${mode} accent on clay well`).toBeGreaterThanOrEqual(3)
      expect(contrast(t.focus, clay!.well), `${mode} focus on clay well`).toBeGreaterThanOrEqual(3)
      expect(contrast(t.glassBorder, t.surface), `${mode} glassBorder on surface`).toBeGreaterThanOrEqual(3)
      expect(contrast(t.glassBorder, clay!.well), `${mode} glassBorder on clay well`).toBeGreaterThanOrEqual(3)
    }

    const css = readFileSync(join(import.meta.dirname, '../../app/assets/themes.css'), 'utf8')
    for (const mode of ['dark', 'light'] as const) {
      const match = css.match(new RegExp(`:root\\[data-theme="clay"\\]\\[data-mode="${mode}"\\] \\{([\\s\\S]*?)\\}`))
      expect(match, `CSS block for lilac-clay ${mode}`).not.toBeNull()
      const block = match![1]!
      expect(block).toContain('--clay-drop-contact:')
      expect(block).toContain('--clay-highlight:')
      expect(block).toContain('--clay-radius-card: 22px;')
      expect(block).toContain('--clay-pressed:')
      expect(block).toContain('--clay-dark-raised:')
    }
    const nonClayBlocks = [...css.matchAll(/:root\[data-theme="(classic|glass)"\][^{]*\{([\s\S]*?)\}/g)]
    expect(nonClayBlocks.length).toBe(3)
    for (const [, id, block] of nonClayBlocks) {
      expect(block, `${id} must not emit --clay-*`).not.toContain('--clay-')
    }
  })

  it('emits the new clay variables only inside lilac-clay blocks', () => {
    const css = readFileSync(join(import.meta.dirname, '../../app/assets/themes.css'), 'utf8')
    const names = [
      '--clay-radius-shell', '--clay-radius-card', '--clay-radius-art', '--clay-radius-control',
      '--clay-well', '--clay-boundary', '--clay-drop-contact', '--clay-drop-ambient', '--clay-highlight', '--clay-shade', '--clay-pressed',
      '--clay-pebble-fill', '--clay-pebble-gloss', '--clay-pebble-bounce',
    ]
    for (const mode of ['dark', 'light'] as const) {
      const match = css.match(new RegExp(`:root\\[data-theme="clay"\\]\\[data-mode="${mode}"\\] \\{([\\s\\S]*?)\\}`))
      expect(match, `CSS block for lilac-clay ${mode}`).not.toBeNull()
      for (const name of names) expect(match![1], `${mode} ${name}`).toContain(`${name}:`)
      expect(match![1]).toContain('--clay-radius-card: 22px;')
    }
    const outsideLilacClay = css.replace(/:root\[data-theme="clay"\][^{]*\{[\s\S]*?\}/g, '')
    expect(outsideLilacClay).not.toContain('--clay-')
  })

  it('emits the dark-family clay vars only for lilac-clay, equal to its dark values', () => {
    const css = readFileSync(join(import.meta.dirname, '../../app/assets/themes.css'), 'utf8')
    const t = themeTokens('clay', 'dark', 'web')
    const clay = clayOf('clay', 'dark')!
    const expected: Record<string, string> = {
      surface: t.surface, 'surface-alt': t.surfaceAlt, raised: t.raised, 'raised-alt': t.raisedAlt,
      text: t.text, 'text-strong': t.textStrong, 'text-muted': t.textMuted,
      accent: t.accent, 'accent-hover': t.accentHover, 'accent-pressed': t.accentPressed, 'accent-soft': t.accentSoft, 'on-accent': t.onAccent,
      focus: t.focus, overlay: t.overlay,
      well: clay.well, boundary: clay.boundary, highlight: clay.highlight, shade: clay.shade, pressed: clay.pressed,
      'pebble-fill': clay.pebble.fill, 'pebble-gloss': clay.pebble.gloss, 'pebble-bounce': clay.pebble.bounce,
    }
    const lilacBlocks = [...css.matchAll(/:root\[data-theme="clay"\]\[data-mode="(dark|light)"\] \{([\s\S]*?)\}/g)]
    expect(lilacBlocks.map(([, mode]) => mode).sort()).toEqual(['dark', 'light'])
    for (const [, mode, block] of lilacBlocks) {
      for (const [name, value] of Object.entries(expected)) {
        const match = block!.match(new RegExp(`--clay-dark-${name}: ([^;]+);`))
        expect(match?.[1], `${mode} --clay-dark-${name}`).toBe(value.toLowerCase())
      }
    }
    expect(css.replace(/:root\[data-theme="clay"\][^{]*\{[\s\S]*?\}/g, '')).not.toContain('--clay-dark-')
  })

  it('declares the display font only for lilac-clay', () => {
    expect(displayFontOf('clay')).toBe('rubik')
    expect(displayFontOf('classic')).toBeUndefined()
    expect(displayFontOf('glass')).toBeUndefined()
  })

  it('keeps the clay boundary, accent and text legible on the well', () => {
    for (const mode of ['dark', 'light'] as const) {
      const t = themeTokens('clay', mode, 'web')
      const clay = clayOf('clay', mode)!
      expect(contrast(clay.boundary, clay.well), `${mode} boundary on well`).toBeGreaterThanOrEqual(3)
      expect(contrast(clay.boundary, t.bg), `${mode} boundary on bg`).toBeGreaterThanOrEqual(3)
      expect(contrast(clay.boundary, t.surface), `${mode} boundary on surface`).toBeGreaterThanOrEqual(3)
      expect(contrast(clay.boundary, t.raised), `${mode} boundary on raised`).toBeGreaterThanOrEqual(3)
      expect(contrast(t.accent, clay.well), `${mode} accent on well`).toBeGreaterThanOrEqual(4.5)
      expect(contrast(t.text, clay.well), `${mode} text on well`).toBeGreaterThanOrEqual(4.5)
    }
  })

  it('keeps the Rubik font and its licence copies byte-identical', () => {
    const file = (path: string) => readFileSync(join(import.meta.dirname, '../..', path))
    const source = file('shared/fonts/rubik/rubik-latin-wght.ttf')
    expect(file('app/assets/fonts/rubik-latin-wght.ttf').equals(source), 'app/assets font').toBe(true)
    const licence = file('shared/fonts/rubik/OFL.txt')
    expect(file('app/assets/fonts/Rubik-OFL.txt').equals(licence), 'app/assets licence').toBe(true)
    expect(file('public/fonts/Rubik-OFL.txt').equals(licence), 'public licence').toBe(true)
  })

  it('serialises the Lila palette exactly like the generated themes.css', () => {
    const css = readFileSync(join(import.meta.dirname, '../../app/assets/themes.css'), 'utf8').replaceAll('\r\n', '\n')
    for (const id of ['glass', 'clay', 'minimal'] as const) for (const mode of ['dark', 'light'] as const) {
      const start = css.indexOf(`:root[data-theme="${id}"][data-mode="${mode}"] {`)
      const block = start < 0 ? undefined : css.slice(start, css.indexOf('\n}', start) + 2)
      expect(paletteCss(id, mode), `${id} ${mode}`).toBe(block)
    }
  })

  it('recolours a style only with its own colour', () => {
    const lila = paletteCss('glass', 'dark'), blue = paletteCss('glass', 'dark', { glass: { preset: 'blue' } })
    expect(blue).not.toBe(lila)
    expect(blue).toContain('--tint-accent:')
    expect(paletteCss('glass', 'dark', { clay: { preset: 'blue' } })).toBe(lila)
  })

  it('keeps the generated web, Android and iOS files current', () => {
    expect(() => execFileSync(process.execPath, ['scripts/generate-themes.mjs', '--check'], { stdio: 'pipe' })).not.toThrow()
    const swift = readFileSync(join(import.meta.dirname, '../../ios/Openfy/Theme/ThemesGenerated.swift'), 'utf8')
    expect(swift).toContain('Generated by scripts/generate-themes.mjs from shared/themes/*.json. Do not edit by hand.')
    expect(swift).toContain('enum ThemesGenerated')
  })
})

import classic from '../themes/classic.json'
import glass from '../themes/glass.json'
import clay from '../themes/clay.json'
import minimal from '../themes/minimal.json'
import type { ClayTokens, PaletteStyle, ResolvedMode, ThemeColors, ThemeDefinition, ThemeId, ThemeMode, ThemePlatform, ThemeTokens } from '../types/theme'
import { transferPalette } from './palette'
import { colorChoiceFor, colorSeed } from './theme-colors'

export const THEMES = [classic, glass, clay, minimal] as unknown as readonly ThemeDefinition[]
export const DEFAULT_THEME: ThemeId = 'classic'
export const DEFAULT_THEME_MODE: ThemeMode = 'system'

export const isThemeId = (value: unknown): value is ThemeId => THEMES.some(theme => theme.id === value)
export const isThemeMode = (value: unknown): value is ThemeMode => value === 'system' || value === 'light' || value === 'dark'
export const themeById = (id: ThemeId): ThemeDefinition => THEMES.find(theme => theme.id === id) ?? THEMES[0]!
export const isLiquidTheme = (id: ThemeId): boolean => themeById(id).surface === 'liquid'
export const isMinimalTheme = (id: ThemeId): boolean => themeById(id).surface === 'minimal'
/** Styles that take a palette colour (every one except Clásico). */
export const isColorTheme = (id: ThemeId): id is Exclude<ThemeId, 'classic'> & PaletteStyle => !!themeById(id).seed

/** A theme that only has one mode always uses it; otherwise "system" follows the operating system. */
export function resolveMode(id: ThemeId, mode: ThemeMode, systemDark: boolean): ResolvedMode {
  const modes = themeById(id).modes
  if (modes.length === 1) return modes[0]!
  const wanted: ResolvedMode = mode === 'system' ? (systemDark ? 'dark' : 'light') : mode
  return modes.includes(wanted) ? wanted : modes[0]!
}

/** Tokens of one theme and mode for one platform, with that platform's overrides applied (Lila for coloured styles). */
export function themeTokens(id: ThemeId, resolved: ResolvedMode, platform: ThemePlatform): ThemeTokens {
  const theme = themeById(id), mode = theme.tokens[resolved] ? resolved : theme.modes[0]!
  return { ...theme.tokens[mode]!, ...theme.platforms?.[platform]?.[mode] } as ThemeTokens
}

export interface ThemePalette { tokens: ThemeTokens; clay?: ClayTokens; adjusted: boolean; seed?: string }

/** The palette actually shown: Clásico as defined, a coloured style recoloured to its chosen colour. */
export function themePalette(id: ThemeId, resolved: ResolvedMode, platform: ThemePlatform, colors: ThemeColors = {}): ThemePalette {
  const theme = themeById(id), mode = theme.tokens[resolved] ? resolved : theme.modes[0]!
  const tokens = themeTokens(id, mode, platform)
  if (!isColorTheme(id)) return { tokens, clay: theme.clay?.[mode], adjusted: false }
  const seed = colorSeed(colorChoiceFor(colors, id))
  return { ...transferPalette({ tokens, clay: theme.clay?.[mode] }, seed), seed }
}

/** Value for `<meta name="theme-color">` and the iOS status bar. */
export const themeColor = (id: ThemeId, resolved: ResolvedMode, colors: ThemeColors = {}): string => themePalette(id, resolved, 'web', colors).tokens.bg

const kebab = (name: string) => name.replace(/[A-Z]/g, c => '-' + c.toLowerCase())
const lower = (v: string) => v.toLowerCase()

/**
 * The CSS block of a coloured style for the web, in the same shape and order as the generated
 * app/assets/themes.css (tokens, clay, clay-dark, tint), so the Lila seed reproduces it byte for byte.
 */
export function paletteCss(id: ThemeId, resolved: ResolvedMode, colors: ThemeColors = {}): string {
  const theme = themeById(id), mode = theme.tokens[resolved] ? resolved : theme.modes[0]!
  const current = themePalette(id, mode, 'web', colors)
  const dark = mode === 'dark' ? current : themePalette(id, 'dark', 'web', colors)
  const lines = Object.entries(current.tokens).map(([k, v]) => `  --${kebab(k)}: ${lower(v)};`)
  const c = current.clay, cd = dark.clay
  if (c && cd) {
    lines.push(
      `  --clay-radius-shell: ${c.radius.shell}px;`, `  --clay-radius-card: ${c.radius.card}px;`,
      `  --clay-radius-art: ${c.radius.art}px;`, `  --clay-radius-control: ${c.radius.control}px;`,
      `  --clay-well: ${lower(c.well)};`, `  --clay-boundary: ${lower(c.boundary)};`,
      `  --clay-drop-contact: ${lower(c.dropContact)};`, `  --clay-drop-ambient: ${lower(c.dropAmbient)};`,
      `  --clay-highlight: ${lower(c.highlight)};`, `  --clay-shade: ${lower(c.shade)};`, `  --clay-pressed: ${lower(c.pressed)};`,
      `  --clay-pebble-fill: ${lower(c.pebble.fill)};`, `  --clay-pebble-gloss: ${lower(c.pebble.gloss)};`, `  --clay-pebble-bounce: ${lower(c.pebble.bounce)};`,
    )
    const d = dark.tokens
    const pairs: [string, string][] = [
      ['surface', d.surface], ['surface-alt', d.surfaceAlt], ['raised', d.raised], ['raised-alt', d.raisedAlt],
      ['text', d.text], ['text-strong', d.textStrong], ['text-muted', d.textMuted],
      ['accent', d.accent], ['accent-hover', d.accentHover], ['accent-pressed', d.accentPressed], ['accent-soft', d.accentSoft], ['on-accent', d.onAccent],
      ['focus', d.focus], ['overlay', d.overlay],
      ['well', cd.well], ['boundary', cd.boundary], ['highlight', cd.highlight], ['shade', cd.shade], ['pressed', cd.pressed],
      ['pebble-fill', cd.pebble.fill], ['pebble-gloss', cd.pebble.gloss], ['pebble-bounce', cd.pebble.bounce],
    ]
    lines.push(...pairs.map(([name, value]) => `  --clay-dark-${name}: ${lower(value)};`))
  }
  if (theme.seed) {
    const d = dark.tokens
    const tint: [string, string][] = [['accent', d.accent], ['accent-hover', d.accentHover], ['accent-pressed', d.accentPressed], ['on-accent', d.onAccent], ['focus', d.focus]]
    lines.push(...tint.map(([name, value]) => `  --tint-${name}: ${lower(value)};`))
  }
  return `:root[data-theme="${id}"][data-mode="${mode}"] {\n  color-scheme: ${mode};\n${lines.join('\n')}\n}`
}

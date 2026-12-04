import type { ColorChoice, PaletteStyle, ThemeColors, ThemeTokens } from '../types/theme'
import { DEFAULT_PALETTE_PRESET, PALETTE_PRESETS, normalizeSeed, transferPalette } from './palette'

/**
 * Style ids, legacy theme ids and per-style colour choices. Pinned for web, Windows and Android by
 * tests/fixtures/theme-migration-contract.json.
 *
 * - Before 0.9.0 a theme was a closed id (`lilac-glass`, `lilac-clay`, `lilac-minimal`, Android `lilac-material`).
 *   Each maps to its style with the Lila colour, which is the default, so no colour is written.
 * - Material is a style only on Android; elsewhere `material` and `lilac-material` are unknown.
 * - Unknown ids return `undefined`, and callers keep their current or default style.
 */
export const LEGACY_THEME_IDS: Readonly<Record<string, string>> = {
  'lilac-glass': 'glass',
  'lilac-clay': 'clay',
  'lilac-minimal': 'minimal',
  'lilac-material': 'material',
}
export const PALETTE_STYLES: readonly PaletteStyle[] = ['glass', 'clay', 'minimal', 'material']
export type MigrationPlatform = 'web' | 'windows' | 'android'

export function migrateThemeId(value: unknown, platform: MigrationPlatform): string | undefined {
  if (typeof value !== 'string') return undefined
  const id = LEGACY_THEME_IDS[value] ?? value
  const known = platform === 'android' ? ['classic', 'glass', 'clay', 'minimal', 'material'] : ['classic', 'glass', 'clay', 'minimal']
  return known.includes(id) ? id : undefined
}

export const isPaletteStyle = (value: unknown): value is PaletteStyle => PALETTE_STYLES.includes(value as PaletteStyle)

/** A preset choice keeps only known preset ids; a custom choice keeps only a 6-digit hex, uppercased. */
export function normalizeColorChoice(value: unknown): ColorChoice | undefined {
  if (!value || typeof value !== 'object') return undefined
  const v = value as Record<string, unknown>
  if (typeof v.preset === 'string' && PALETTE_PRESETS.some(p => p.id === v.preset)) return { preset: v.preset }
  const custom = normalizeSeed(v.custom)
  return custom ? { custom } : undefined
}

/** Drops unknown styles and invalid choices; accepts an object or its JSON text. */
export function normalizeThemeColors(value: unknown): ThemeColors {
  let source = value
  if (typeof value === 'string') { try { source = JSON.parse(value) } catch { return {} } }
  if (!source || typeof source !== 'object' || Array.isArray(source)) return {}
  const out: ThemeColors = {}
  for (const style of PALETTE_STYLES) {
    const choice = normalizeColorChoice((source as Record<string, unknown>)[style])
    if (choice) out[style] = choice
  }
  return out
}

export const DEFAULT_COLOR_CHOICE: ColorChoice = { preset: DEFAULT_PALETTE_PRESET }
export const colorChoiceFor = (colors: ThemeColors, style: PaletteStyle): ColorChoice => colors[style] ?? DEFAULT_COLOR_CHOICE

/** The seed hex of a choice; unknown presets fall back to the default preset. */
export function colorSeed(choice: ColorChoice | undefined): string {
  if (choice && 'custom' in choice) return normalizeSeed(choice.custom) ?? PALETTE_PRESETS.find(p => p.id === DEFAULT_PALETTE_PRESET)!.seed
  const id = choice && 'preset' in choice ? choice.preset : DEFAULT_PALETTE_PRESET
  return (PALETTE_PRESETS.find(p => p.id === id) ?? PALETTE_PRESETS.find(p => p.id === DEFAULT_PALETTE_PRESET)!).seed
}

export const sameColorChoice = (a: ColorChoice | undefined, b: ColorChoice | undefined): boolean =>
  !!a && !!b && ('preset' in a ? 'preset' in b && a.preset === b.preset : 'custom' in b && a.custom.toUpperCase() === b.custom.toUpperCase())

/**
 * The colour logo (official logo `lilac`, shown as «Color»): the Lila logo colours of shared/branding/logos.json
 * recoloured to the active seed by the palette engine. Dark variant: bg + accent; light variant: lightBg + lightAccent.
 */
export const LILAC_LOGO = { bg: '#09090B', accent: '#C3B2EE', lightBg: '#E9E1F7', lightAccent: '#6E54B5' } as const
export function colorLogo(seed: string): { bg: string; accent: string; lightBg: string; lightAccent: string } {
  const out = transferPalette({ tokens: { ...LILAC_LOGO } as unknown as ThemeTokens }, seed).tokens as unknown as Record<string, string>
  return { bg: out.bg!, accent: out.accent!, lightBg: out.lightBg!, lightAccent: out.lightAccent! }
}

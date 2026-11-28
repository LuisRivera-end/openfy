import classic from '../themes/classic.json'
import lilacGlass from '../themes/lilac-glass.json'
import lilacClay from '../themes/lilac-clay.json'
import lilacMinimal from '../themes/lilac-minimal.json'
import type { ResolvedMode, ThemeDefinition, ThemeId, ThemeMode, ThemePlatform, ThemeTokens } from '../types/theme'

export const THEMES = [classic, lilacGlass, lilacClay, lilacMinimal] as unknown as readonly ThemeDefinition[]
export const DEFAULT_THEME: ThemeId = 'classic'
export const DEFAULT_THEME_MODE: ThemeMode = 'system'

export const isThemeId = (value: unknown): value is ThemeId => THEMES.some(theme => theme.id === value)
export const isThemeMode = (value: unknown): value is ThemeMode => value === 'system' || value === 'light' || value === 'dark'
export const themeById = (id: ThemeId): ThemeDefinition => THEMES.find(theme => theme.id === id) ?? THEMES[0]!
export const isLiquidTheme = (id: ThemeId): boolean => themeById(id).surface === 'liquid'
export const isMinimalTheme = (id: ThemeId): boolean => themeById(id).surface === 'minimal'

/** A theme that only has one mode always uses it; otherwise "system" follows the operating system. */
export function resolveMode(id: ThemeId, mode: ThemeMode, systemDark: boolean): ResolvedMode {
  const modes = themeById(id).modes
  if (modes.length === 1) return modes[0]!
  const wanted: ResolvedMode = mode === 'system' ? (systemDark ? 'dark' : 'light') : mode
  return modes.includes(wanted) ? wanted : modes[0]!
}

/** Tokens of one theme and mode for one platform, with that platform's overrides applied. */
export function themeTokens(id: ThemeId, resolved: ResolvedMode, platform: ThemePlatform): ThemeTokens {
  const theme = themeById(id), mode = theme.tokens[resolved] ? resolved : theme.modes[0]!
  return { ...theme.tokens[mode]!, ...theme.platforms?.[platform]?.[mode] } as ThemeTokens
}

/** Value for `<meta name="theme-color">` and the iOS status bar. */
export const themeColor = (id: ThemeId, resolved: ResolvedMode): string => themeTokens(id, resolved, 'web').bg

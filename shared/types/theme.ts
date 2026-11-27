export type ThemeId = 'classic' | 'lilac-glass' | 'lilac-clay' | 'lilac-minimal'
export type ThemeMode = 'system' | 'light' | 'dark'
export type ResolvedMode = 'light' | 'dark'

/** Semantic color tokens shared by web, Windows and Android (camelCase; the web uses kebab-case custom properties). */
export const THEME_TOKENS = [
  'bg', 'surface', 'surfaceAlt', 'raised', 'raisedAlt',
  'text', 'textStrong', 'textMuted', 'textSubtle', 'textSoft', 'textBody', 'textSecondary', 'textMeta', 'textFaint',
  'accent', 'accentHover', 'accentPressed', 'accentSoft', 'onAccent', 'onAccentAlt', 'onText', 'focus', 'focusSoft',
  'line', 'overlay', 'scrim', 'glass', 'glassSolid', 'glassBorder', 'glassShadow',
  'frameBackground', 'frameSurface', 'frameMuted', 'frameEdge', 'sidebarGlass', 'playerGlass', 'panelMuted',
  'chipSelected', 'onChipSelected', 'tile', 'artworkFallback', 'skeleton', 'dragSurface', 'statusOffline',
  'avatarFill', 'avatarInk', 'danger',
] as const
export type ThemeToken = typeof THEME_TOKENS[number]
export type ThemeTokens = Record<ThemeToken, string>
export type ThemePlatform = 'web' | 'windows' | 'android'
export type ThemeSurface = 'liquid' | 'material' | 'brutalist' | 'clay' | 'minimal'

export interface ClayTokens {
  drop: string
  highlight: string
  radius: number
  pressed: string
  fill: string
}

export interface ThemeDefinition {
  id: ThemeId
  name: string
  philosophy: string
  modes: ResolvedMode[]
  surface?: ThemeSurface
  style?: string
  seed?: string
  clay?: Partial<Record<ResolvedMode, ClayTokens>>
  tokens: Partial<Record<ResolvedMode, ThemeTokens>>
  platforms?: Partial<Record<ThemePlatform, Partial<Record<ResolvedMode, Partial<ThemeTokens>>>>>
}

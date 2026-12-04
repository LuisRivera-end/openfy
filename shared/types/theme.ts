/** Visual style. Clásico has no colour; the others take a palette colour (Material exists only on Android). */
export type ThemeId = 'classic' | 'glass' | 'clay' | 'minimal'
export type PaletteStyle = 'glass' | 'clay' | 'minimal' | 'material'
/** A palette colour: one of shared/palette/presets.json or a custom `#RRGGBB` seed. */
export type ColorChoice = { preset: string } | { custom: string }
/** The colour each style remembers, per device. A missing style uses the default preset (Lila). */
export type ThemeColors = Partial<Record<PaletteStyle, ColorChoice>>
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

/** Clay tokens of one mode (shared/themes/*.json `clay`); the web maps them to --clay-* custom properties. */
export interface ClayTokens {
  radius: { shell: number; card: number; art: number; control: number }
  well: string
  boundary: string
  dropContact: string
  dropAmbient: string
  highlight: string
  shade: string
  pressed: string
  pebble: { fill: string; gloss: string; bounce: string }
}

export interface ThemeDefinition {
  id: ThemeId
  name: string
  philosophy: string
  modes: ResolvedMode[]
  surface?: ThemeSurface
  style?: string
  seed?: string
  /** Bundled display font family (shared/fonts), when the theme uses one. */
  displayFont?: string
  clay?: Partial<Record<ResolvedMode, ClayTokens>>
  tokens: Partial<Record<ResolvedMode, ThemeTokens>>
  platforms?: Partial<Record<ThemePlatform, Partial<Record<ResolvedMode, Partial<ThemeTokens>>>>>
}

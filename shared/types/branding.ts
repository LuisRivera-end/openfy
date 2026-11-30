export interface OfficialLogoDefinition {
  id: string
  labelKey: string
  themeIds: readonly string[]
  bg: string
  accent: string
  lightBg?: string
  lightAccent?: string
  windowsPrefix: string
  androidDrawable: string
  androidAlias: string
}

export type LogoChoice = 'auto' | 'custom' | (string & {})
export type FontChoice = string
export type FontCategory = 'sans' | 'serif' | 'mono' | 'display'

export interface FontCatalogEntry {
  id: string
  labelKey?: string
  name: string
  category: FontCategory
  web: string | null
  windows: string | null
  android: string | null
}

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

export type LocaleId = 'es-MX' | 'en-US'
export type LocalePreference = 'system' | LocaleId
export type TranslationParams = Record<string, string | number>

export interface LocaleOption {
  id: LocalePreference
  labelKey: string
  nativeLabel?: string
}

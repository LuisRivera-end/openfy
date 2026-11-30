import esMX from '../locales/es-MX.json'
import enUS from '../locales/en-US.json'
import type { LocaleId, LocaleOption, LocalePreference, TranslationParams } from '../types/locale'

export const LOCALES: readonly LocaleId[] = ['es-MX', 'en-US']
export const DEFAULT_LOCALE_PREFERENCE: LocalePreference = 'system'
export const FALLBACK_LOCALE: LocaleId = 'es-MX'

export const LOCALE_OPTIONS: readonly LocaleOption[] = [
  { id: 'system', labelKey: 'locale.system' },
  { id: 'es-MX', labelKey: 'locale.esMX', nativeLabel: 'Español (México)' },
  { id: 'en-US', labelKey: 'locale.enUS', nativeLabel: 'English (US)' },
]

type LocaleTree = { [key: string]: string | LocaleTree }

const dictionaries: Record<LocaleId, LocaleTree> = {
  'es-MX': esMX as LocaleTree,
  'en-US': enUS as LocaleTree,
}

export const isLocaleId = (value: unknown): value is LocaleId =>
  value === 'es-MX' || value === 'en-US'

export const isLocalePreference = (value: unknown): value is LocalePreference =>
  value === 'system' || isLocaleId(value)

/**
 * Resolves a locale preference against system languages.
 * Any English tag (`en`, `en-US`, `en-GB`, etc.) resolves to `en-US`; everything else falls back to `es-MX`.
 */
export function resolveLocale(
  preference: LocalePreference,
  systemLanguages: readonly string[] = [],
): LocaleId {
  if (isLocaleId(preference)) return preference
  for (const raw of systemLanguages) {
    const tag = raw.trim().toLowerCase()
    if (!tag) continue
    if (tag === 'en' || tag.startsWith('en-') || tag.startsWith('en_')) return 'en-US'
    if (tag === 'es' || tag.startsWith('es-') || tag.startsWith('es_')) return 'es-MX'
  }
  return FALLBACK_LOCALE
}

function lookup(tree: LocaleTree, key: string): string | undefined {
  let current: string | LocaleTree | undefined = tree
  for (const part of key.split('.')) {
    if (!current || typeof current === 'string') return undefined
    current = current[part]
  }
  return typeof current === 'string' ? current : undefined
}

export function formatMessage(template: string, params?: TranslationParams): string {
  if (!params) return template
  return template.replace(/\{([a-zA-Z0-9_]+)\}/g, (match, name) =>
    Object.prototype.hasOwnProperty.call(params, name) ? String(params[name]) : match,
  )
}

export function translate(locale: LocaleId, key: string, params?: TranslationParams): string {
  const template = lookup(dictionaries[locale], key) ?? lookup(dictionaries[FALLBACK_LOCALE], key) ?? key
  return formatMessage(template, params)
}

export function pluralKey(baseKey: string, count: number): string {
  return `${baseKey}_${count === 1 ? 'one' : 'other'}`
}

export function translatePlural(
  locale: LocaleId,
  baseKey: string,
  count: number,
  params?: TranslationParams,
): string {
  return translate(locale, pluralKey(baseKey, count), { count, ...params })
}

export function getDictionary(locale: LocaleId): LocaleTree {
  return dictionaries[locale]
}

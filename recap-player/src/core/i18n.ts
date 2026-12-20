import esMX from '../../../shared/locales/es-MX.json'
import enUS from '../../../shared/locales/en-US.json'

export type RecapLocale = 'es-MX' | 'en-US'
export type RecapTranslationParams = Record<string, string | number>

export interface RecapI18n {
  readonly locale: RecapLocale
  t(key: string, params?: RecapTranslationParams): string
  tp(baseKey: string, count: number, params?: RecapTranslationParams): string
}

type LocaleTree = { [key: string]: string | LocaleTree }

const FALLBACK_LOCALE: RecapLocale = 'es-MX'

function pickRecapSlice(source: typeof esMX): LocaleTree {
  return {
    recap: source.recap as unknown as LocaleTree,
    common: { close: source.common.close },
    shortcuts: { title: source.shortcuts.title },
    counts: {
      song_one: source.counts.song_one,
      song_other: source.counts.song_other,
    },
  }
}

const dictionaries: Record<RecapLocale, LocaleTree> = {
  'es-MX': pickRecapSlice(esMX),
  'en-US': pickRecapSlice(enUS),
}

export function isRecapLocale(value: unknown): value is RecapLocale {
  return value === 'es-MX' || value === 'en-US'
}

function lookup(tree: LocaleTree, key: string): string | undefined {
  let current: string | LocaleTree | undefined = tree
  for (const part of key.split('.')) {
    if (!current || typeof current === 'string') return undefined
    current = current[part]
  }
  return typeof current === 'string' ? current : undefined
}

function formatMessage(template: string, params?: RecapTranslationParams): string {
  if (!params) return template
  return template.replace(/\{([a-zA-Z0-9_]+)\}/g, (match, name: string) =>
    Object.prototype.hasOwnProperty.call(params, name) ? String(params[name]) : match,
  )
}

/** Creates a lightweight standalone translator covering `recap.*`, `common.close`, and `shortcuts.title`. */
export function createRecapI18n(locale: RecapLocale): RecapI18n {
  const activeLocale: RecapLocale = isRecapLocale(locale) ? locale : FALLBACK_LOCALE

  function t(key: string, params?: RecapTranslationParams): string {
    const template = lookup(dictionaries[activeLocale], key) ?? lookup(dictionaries[FALLBACK_LOCALE], key) ?? key
    return formatMessage(template, params)
  }

  function tp(baseKey: string, count: number, params?: RecapTranslationParams): string {
    const suffix = count === 1 ? 'one' : 'other'
    return t(`${baseKey}_${suffix}`, { count, ...params })
  }

  return {
    locale: activeLocale,
    t,
    tp,
  }
}

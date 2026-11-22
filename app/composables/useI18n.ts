import { storeToRefs } from 'pinia'
import type { LocalePreference, TranslationParams } from '../../shared/types/locale'
import { LOCALE_OPTIONS, translate, translatePlural } from '../../shared/utils/locale'

export function useI18n() {
  const store = useLocaleStore()
  const { preference, resolvedLocale } = storeToRefs(store)

  function t(key: string, params?: TranslationParams): string {
    return translate(resolvedLocale.value, key, params)
  }

  function tp(baseKey: string, count: number, params?: TranslationParams): string {
    return translatePlural(resolvedLocale.value, baseKey, count, params)
  }

  function setLocale(value: LocalePreference) {
    store.setLocale(value)
  }

  return {
    t,
    tp,
    locale: resolvedLocale,
    resolvedLocale,
    preference,
    options: LOCALE_OPTIONS,
    setLocale,
  }
}

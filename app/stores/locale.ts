import { defineStore } from 'pinia'
import type { LocaleId, LocalePreference } from '../../shared/types/locale'
import { DEFAULT_LOCALE_PREFERENCE, isLocalePreference, resolveLocale } from '../../shared/utils/locale'

const STORAGE_KEY = 'openfy-locale'

function readSystemLanguages(): string[] {
  if (!import.meta.client) return []
  const list = navigator.languages?.length ? [...navigator.languages] : []
  if (navigator.language && !list.includes(navigator.language)) list.push(navigator.language)
  return list
}

export const useLocaleStore = defineStore('locale', () => {
  const preference = ref<LocalePreference>(DEFAULT_LOCALE_PREFERENCE)
  const systemLanguages = ref<string[]>(readSystemLanguages())

  if (import.meta.client) {
    try {
      const saved = localStorage.getItem(STORAGE_KEY)
      if (isLocalePreference(saved)) preference.value = saved
    } catch {}
    window.addEventListener('languagechange', () => {
      systemLanguages.value = readSystemLanguages()
    })
  }

  const resolvedLocale = computed<LocaleId>(() => resolveLocale(preference.value, systemLanguages.value))

  function applyDocumentLocale() {
    if (!import.meta.client) return
    document.documentElement.lang = resolvedLocale.value
  }

  watch(resolvedLocale, applyDocumentLocale, { immediate: true, flush: 'sync' })
  watch(preference, value => {
    try {
      if (value === DEFAULT_LOCALE_PREFERENCE) localStorage.removeItem(STORAGE_KEY)
      else localStorage.setItem(STORAGE_KEY, value)
    } catch {}
  })

  function setLocale(value: LocalePreference) {
    if (isLocalePreference(value)) preference.value = value
  }

  return { preference, resolvedLocale, systemLanguages, setLocale }
})

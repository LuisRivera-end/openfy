import { describe, expect, it } from 'vitest'
import esMX from '../../shared/locales/es-MX.json'
import enUS from '../../shared/locales/en-US.json'
import {
  DEFAULT_LOCALE_PREFERENCE,
  FALLBACK_LOCALE,
  isLocaleId,
  isLocalePreference,
  pluralKey,
  resolveLocale,
  translate,
  translatePlural,
} from '../../shared/utils/locale'

type Tree = { [key: string]: string | Tree }

function flatten(tree: Tree, prefix = ''): Record<string, string> {
  const out: Record<string, string> = {}
  for (const [key, value] of Object.entries(tree)) {
    const path = prefix ? `${prefix}.${key}` : key
    if (typeof value === 'string') out[path] = value
    else Object.assign(out, flatten(value, path))
  }
  return out
}

function placeholders(text: string): string[] {
  return [...text.matchAll(/\{([a-zA-Z0-9_]+)\}/g)].map(match => match[1]!).sort()
}

describe('locale contract and utilities', () => {
  it('keeps es-MX and en-US dictionaries in exact key and placeholder parity', () => {
    const esFlat = flatten(esMX as Tree)
    const enFlat = flatten(enUS as Tree)

    expect(Object.keys(enFlat).sort()).toEqual(Object.keys(esFlat).sort())

    for (const [key, esText] of Object.entries(esFlat)) {
      const enText = enFlat[key]!
      expect(esText.trim().length, `empty es-MX value for ${key}`).toBeGreaterThan(0)
      expect(enText.trim().length, `empty en-US value for ${key}`).toBeGreaterThan(0)
      expect(placeholders(enText), `placeholder mismatch for ${key}`).toEqual(placeholders(esText))
    }
  })

  it('includes matching player.shuffle* and settings.equalizer.transitions.* keys and placeholders in both locales', () => {
    const esFlat = flatten(esMX as Tree)
    const enFlat = flatten(enUS as Tree)

    const shuffleKeys = Object.keys(esFlat).filter(key => key.startsWith('player.shuffle'))
    const transitionKeys = Object.keys(esFlat).filter(key => key.startsWith('settings.equalizer.transitions.'))

    expect(shuffleKeys).toEqual(expect.arrayContaining([
      'player.shuffle',
      'player.shuffleOff',
      'player.shuffleOn',
      'player.shuffleSmart',
      'player.shuffleState',
      'player.shuffleControl',
    ]))
    expect(transitionKeys).toEqual(expect.arrayContaining([
      'settings.equalizer.transitions.title',
      'settings.equalizer.transitions.description',
      'settings.equalizer.transitions.mode',
      'settings.equalizer.transitions.off',
      'settings.equalizer.transitions.crossfade',
      'settings.equalizer.transitions.automix',
      'settings.equalizer.transitions.crossfadeDuration',
      'settings.equalizer.transitions.crossfadeSeconds',
      'settings.equalizer.transitions.automixDesc',
    ]))

    for (const key of [...shuffleKeys, ...transitionKeys]) {
      expect(enFlat[key], `missing en-US key ${key}`).toBeDefined()
      expect(esFlat[key]!.trim().length, `empty es-MX value for ${key}`).toBeGreaterThan(0)
      expect(enFlat[key]!.trim().length, `empty en-US value for ${key}`).toBeGreaterThan(0)
      expect(placeholders(enFlat[key]!), `placeholder mismatch for ${key}`).toEqual(placeholders(esFlat[key]!))
    }
    expect(placeholders(esFlat['player.shuffleState']!)).toEqual(['mode'])
    expect(placeholders(esFlat['settings.equalizer.transitions.crossfadeSeconds']!)).toEqual(['value'])
  })

  it('validates locale identifiers and preferences', () => {
    expect(DEFAULT_LOCALE_PREFERENCE).toBe('system')
    expect(FALLBACK_LOCALE).toBe('es-MX')
    expect(isLocaleId('es-MX')).toBe(true)
    expect(isLocaleId('en-US')).toBe(true)
    expect(isLocaleId('fr-FR')).toBe(false)
    expect(isLocalePreference('system')).toBe(true)
    expect(isLocalePreference('en-US')).toBe(true)
    expect(isLocalePreference('de')).toBe(false)
  })

  it('resolves system language preferences to en-US or es-MX', () => {
    expect(resolveLocale('es-MX', ['en-US'])).toBe('es-MX')
    expect(resolveLocale('en-US', ['es-MX'])).toBe('en-US')
    expect(resolveLocale('system', ['en-US'])).toBe('en-US')
    expect(resolveLocale('system', ['en-GB', 'es-MX'])).toBe('en-US')
    expect(resolveLocale('system', ['en'])).toBe('en-US')
    expect(resolveLocale('system', ['es-MX', 'en-US'])).toBe('es-MX')
    expect(resolveLocale('system', ['es-419'])).toBe('es-MX')
    expect(resolveLocale('system', ['fr-FR'])).toBe('es-MX')
    expect(resolveLocale('system', [])).toBe('es-MX')
  })

  it('translates keys with interpolation and pluralization', () => {
    expect(translate('es-MX', 'settings.title')).toBe('Ajustes')
    expect(translate('en-US', 'settings.title')).toBe('Settings')
    expect(translate('en-US', 'home.releasesOfYear', { year: 2026 })).toBe('2026 releases')
    expect(translate('es-MX', 'home.releasesOfYear', { year: 2026 })).toBe('Lanzamientos de 2026')
    expect(pluralKey('counts.song', 1)).toBe('counts.song_one')
    expect(pluralKey('counts.song', 3)).toBe('counts.song_other')
    expect(translatePlural('es-MX', 'counts.song', 1)).toBe('1 canción')
    expect(translatePlural('es-MX', 'counts.song', 5)).toBe('5 canciones')
    expect(translatePlural('en-US', 'counts.song', 1)).toBe('1 song')
    expect(translatePlural('en-US', 'counts.song', 5)).toBe('5 songs')
  })
})

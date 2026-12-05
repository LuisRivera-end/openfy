import { describe, expect, it } from 'vitest'
import contract from '../fixtures/theme-migration-contract.json'
import { colorSeed, migrateThemeId, normalizeThemeColors, sameColorChoice } from '../../shared/utils/theme-colors'
import type { ColorChoice } from '../../shared/types/theme'

describe('theme migration contract', () => {
  it.each(contract.themes)('migrates $input', ({ input, web, android }) => {
    expect(migrateThemeId(input, 'web') ?? null).toBe(web)
    expect(migrateThemeId(input, 'windows') ?? null).toBe(web)
    expect(migrateThemeId(input, 'android') ?? null).toBe(android)
  })

  it.each(contract.colors)('normalises colours %#', ({ input, expected }) => {
    expect(normalizeThemeColors(input)).toEqual(expected)
  })

  it.each(contract.seeds)('seed of $choice', ({ choice, seed }) => {
    expect(colorSeed((choice ?? undefined) as ColorChoice | undefined)).toBe(seed)
  })

  it('compares choices', () => {
    expect(sameColorChoice({ preset: 'blue' }, { preset: 'blue' })).toBe(true)
    expect(sameColorChoice({ custom: '#aabbcc' }, { custom: '#AABBCC' })).toBe(true)
    expect(sameColorChoice({ preset: 'blue' }, { custom: '#8DB4E6' })).toBe(false)
  })
})

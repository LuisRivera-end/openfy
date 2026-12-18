import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import { SEARCH_SUGGESTIONS, normalizeSuggestion, visibleSuggestions } from '../../shared/utils/search-suggestions'
import fixture from '../fixtures/search-suggestions-contract.json'

const getYouTubeMusicSuggestions = vi.hoisted(() => vi.fn())
vi.mock('../../server/utils/youtube-music', () => ({ getYouTubeMusicSuggestions }))

type Handler = typeof import('../../server/api/music/suggestions.get')['default']
let handler: Handler

beforeAll(async () => {
  vi.stubGlobal('defineEventHandler', (callback: Handler) => callback)
  vi.stubGlobal('getQuery', (event: { query: Record<string, unknown> }) => event.query)
  vi.stubGlobal('createError', (error: { statusCode: number; message: string }) => Object.assign(new Error(error.message), error))
  handler = (await import('../../server/api/music/suggestions.get')).default
})
afterAll(() => { vi.unstubAllGlobals() })
beforeEach(() => { vi.resetAllMocks() })

const request = (query: Record<string, unknown>) => handler({ query } as unknown as Parameters<Handler>[0])

describe('search suggestions contract', () => {
  it('matches the shared contract constants', () => {
    expect(SEARCH_SUGGESTIONS.minChars).toBe(fixture.minChars)
    expect(SEARCH_SUGGESTIONS.debounceMs).toBe(fixture.debounceMs)
    expect(SEARCH_SUGGESTIONS.maxVisible).toBe(fixture.maxVisible)
  })

  it.each(fixture.normalize)('normalizes $input to $output', ({ input, output }) => {
    expect(normalizeSuggestion(input)).toBe(output)
  })

  it.each(fixture.visible)('visibleSuggestions: $name', ({ query, suggestions, visible }) => {
    expect(visibleSuggestions(query, suggestions)).toEqual(visible)
  })
})

describe('GET /api/music/suggestions', () => {
  it('returns 400 when q is missing, non-string, shorter than 2 chars, or longer than 200 chars', async () => {
    await expect(request({})).rejects.toMatchObject({ statusCode: 400 })
    await expect(request({ q: ['daft', 'punk'] })).rejects.toMatchObject({ statusCode: 400 })
    await expect(request({ q: 'a' })).rejects.toMatchObject({ statusCode: 400 })
    await expect(request({ q: '   a   ' })).rejects.toMatchObject({ statusCode: 400 })
    await expect(request({ q: '   ' })).rejects.toMatchObject({ statusCode: 400 })
    await expect(request({ q: 'a'.repeat(201) })).rejects.toMatchObject({ statusCode: 400 })
    expect(getYouTubeMusicSuggestions).not.toHaveBeenCalled()
  })

  it('trims q, accepts 2 to 200 chars, and returns { suggestions }', async () => {
    getYouTubeMusicSuggestions.mockResolvedValue(['Daft Punk', 'Daft Punk live'])
    expect(await request({ q: '  da  ' })).toEqual({ suggestions: ['Daft Punk', 'Daft Punk live'] })
    expect(getYouTubeMusicSuggestions).toHaveBeenCalledWith('da')

    const maxQuery = 'x'.repeat(200)
    getYouTubeMusicSuggestions.mockResolvedValue(['max result'])
    expect(await request({ q: `  ${maxQuery}  ` })).toEqual({ suggestions: ['max result'] })
    expect(getYouTubeMusicSuggestions).toHaveBeenLastCalledWith(maxQuery)
  })

  it('returns an empty list with 200 when the adapter throws', async () => {
    getYouTubeMusicSuggestions.mockRejectedValue(new Error('network failure'))
    expect(await request({ q: 'daft' })).toEqual({ suggestions: [] })
  })
})

import { describe, expect, it } from 'vitest'
import { MAX_RECENT_SEARCHES, recentSearchKey, recordRecentSearch, removeRecentSearch, restoreRecentSearches } from '../../shared/utils/recent-searches'
import fixture from '../fixtures/recent-searches-contract.json'

describe('recent searches contract', () => {
  it('keeps the shared limit', () => { expect(MAX_RECENT_SEARCHES).toBe(fixture.maxCount) })
  it.each(fixture.key)('key of "$input"', ({ input, output }) => { expect(recentSearchKey(input)).toBe(output) })
  it.each(fixture.record)('record: $name', ({ items, query, result }) => { expect(recordRecentSearch(items, query)).toEqual(result) })
  it.each(fixture.remove)('remove: $name', ({ items, query, result }) => { expect(removeRecentSearch(items, query)).toEqual(result) })
  it.each(fixture.restore)('restore: $name', ({ items, result }) => { expect(restoreRecentSearches(items)).toEqual(result) })
  it('treats damaged storage as empty', () => {
    expect(restoreRecentSearches({ a: 1 })).toEqual([])
    expect(restoreRecentSearches([1, null, 'a'])).toEqual(['a'])
  })
})

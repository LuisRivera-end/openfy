/** Recent searches, newest first and stored per device. Pinned by tests/fixtures/recent-searches-contract.json. */
export const MAX_RECENT_SEARCHES = 20

export const recentSearchKey = (query: string) => query.trim().toLowerCase().normalize('NFD').replace(/\p{Mn}/gu, '')

export function removeRecentSearch(items: readonly string[], query: string): string[] {
  const key = recentSearchKey(query)
  return items.filter(item => recentSearchKey(item) !== key)
}

export function recordRecentSearch(items: readonly string[], query: string): string[] {
  const trimmed = query.trim()
  return trimmed ? [trimmed, ...removeRecentSearch(items, trimmed)].slice(0, MAX_RECENT_SEARCHES) : [...items]
}

/** Cleans a stored list; anything unexpected becomes an empty history. */
export function restoreRecentSearches(stored: unknown): string[] {
  if (!Array.isArray(stored)) return []
  const seen = new Set([''])
  return stored.filter((item): item is string => typeof item === 'string').map(item => item.trim()).filter(item => {
    const key = recentSearchKey(item)
    return !seen.has(key) && !!seen.add(key)
  }).slice(0, MAX_RECENT_SEARCHES)
}

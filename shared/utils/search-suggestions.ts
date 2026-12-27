export const SEARCH_SUGGESTIONS = {
  minChars: 2,
  debounceMs: 300,
  maxVisible: 4,
} as const

// Shared with the native clients via tests/fixtures/search-suggestions-contract.json.
const whitespace = String.raw`[\t\n\u000B\f\r \u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]`
const edges = new RegExp(`^${whitespace}+|${whitespace}+$`, 'g')
const runs = new RegExp(`${whitespace}+`, 'g')

export function normalizeSuggestion(value: string): string {
  return value
    .replace(edges, '')
    .replace(runs, ' ')
    .toLowerCase()
    .normalize('NFD')
    .replace(/\p{Mn}/gu, '')
}

export function visibleSuggestions(query: string, suggestions: readonly string[]): string[] {
  const trimmedQuery = query.replace(edges, '')
  if (trimmedQuery.length < SEARCH_SUGGESTIONS.minChars) return []

  const normalizedQuery = normalizeSuggestion(trimmedQuery)
  const seen = new Set<string>()
  const result: string[] = []

  for (const suggestion of suggestions) {
    const normalized = normalizeSuggestion(suggestion)
    if (!normalized) continue
    if (normalized === normalizedQuery) continue
    if (seen.has(normalized)) continue
    seen.add(normalized)
    result.push(suggestion)
    if (result.length >= SEARCH_SUGGESTIONS.maxVisible) break
  }

  return result
}

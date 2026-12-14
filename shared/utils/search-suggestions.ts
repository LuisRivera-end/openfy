export const SEARCH_SUGGESTIONS = {
  minChars: 2,
  debounceMs: 300,
  maxVisible: 4,
} as const

export function normalizeSuggestion(value: string): string {
  return value
    .trim()
    .replace(/\s+/g, ' ')
    .toLowerCase()
    .normalize('NFD')
    .replace(/\p{Mn}/gu, '')
}

export function visibleSuggestions(query: string, suggestions: readonly string[]): string[] {
  const trimmedQuery = query.trim()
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

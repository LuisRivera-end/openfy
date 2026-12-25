import type { AlertFailure } from '../../shared/utils/alerts'

interface FetchFailure {
  name?: string
  message?: string
  statusCode?: number
  status?: number
  request?: unknown
  cause?: { name?: string }
  data?: { statusCode?: number; data?: { code?: string; availability?: string; accessReason?: string } }
}

/** Technical detail of a browser or ofetch failure, for `classifyAlert`. Nothing here is shown. */
export function alertFailure(error: unknown, { online, connected }: { online: boolean; connected: boolean }): AlertFailure {
  const failure = (error && typeof error === 'object' ? error : {}) as FetchFailure
  const status = failure.statusCode ?? failure.status ?? failure.data?.statusCode
  if (status) return { status, ...failure.data?.data }
  const names = [failure.name, failure.cause?.name]
  if (names.includes('QuotaExceededError')) return { cause: 'noSpace' }
  if (names.includes('NotAllowedError') || names.includes('SecurityError')) return { cause: 'permission' }
  if (names.includes('TimeoutError') || names.includes('AbortError')) return { cause: online ? 'timeout' : 'offline' }
  // ofetch wraps a request without an answer in a FetchError; plain fetch rejects with a TypeError.
  if (names.includes('FetchError') || failure.request || (names.includes('TypeError') && /fetch|load failed|network/i.test(failure.message ?? ''))) return { cause: online ? 'pcUnavailable' : 'offline' }
  return { cause: online ? connected ? null : 'pcUnavailable' : 'offline' }
}

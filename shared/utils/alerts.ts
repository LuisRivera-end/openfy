/**
 * Explains a failure without technical detail. Twin of Alerts.cs, Alerts.kt and Alerts.swift, pinned by
 * tests/fixtures/alerts-contract.json. Texts live in `alerts.*` of the shared locales.
 */
export type AlertSeverity = 'error' | 'warning' | 'success' | 'info'
export type AlertAction = 'retry' | 'refresh' | 'none'

const REASONS = {
  offline: ['warning', 'none'],
  timeout: ['warning', 'retry'],
  pcUnavailable: ['warning', 'retry'],
  unavailable: ['error', 'none'],
  restricted: ['error', 'none'],
  signIn: ['warning', 'none'],
  humanCheck: ['warning', 'none'],
  rateLimited: ['warning', 'none'],
  server: ['error', 'retry'],
  noSpace: ['error', 'none'],
  permission: ['error', 'none'],
  invalidFile: ['error', 'none'],
  damagedCopy: ['error', 'none'],
  conflict: ['warning', 'none'],
  expired: ['warning', 'refresh'],
  inUse: ['warning', 'retry'],
  unknown: ['error', 'retry'],
} as const satisfies Record<string, readonly [AlertSeverity, AlertAction]>
export type AlertReason = keyof typeof REASONS
export const ALERT_REASONS = Object.keys(REASONS) as AlertReason[]

export const ALERT_OPERATIONS = ['action', 'play', 'load', 'search', 'suggestions', 'lyrics', 'download', 'storage', 'import', 'favorite',
  'saveAlbum', 'addToPlaylist', 'createPlaylist', 'updatePlaylist', 'deletePlaylist', 'deleteSong', 'sync', 'update'] as const
export type AlertOperation = typeof ALERT_OPERATIONS[number]

/** What the platform knows without an HTTP answer. */
export type AlertCause = 'offline' | 'timeout' | 'pcUnavailable' | 'noSpace' | 'permission' | 'invalidFile' | 'damagedCopy' | 'unavailable'
const CAUSES: readonly string[] = ['offline', 'timeout', 'pcUnavailable', 'noSpace', 'permission', 'invalidFile', 'damagedCopy', 'unavailable'] satisfies AlertCause[]

export interface AlertFailure { cause?: string | null; code?: string | null; status?: number | null; availability?: string | null; accessReason?: string | null }

export function classifyAlert({ cause, code, status, availability, accessReason }: AlertFailure): AlertReason {
  if (cause && CAUSES.includes(cause)) return cause as AlertCause
  switch (code) {
    case 'NO_SPACE': return 'noSpace'
    case 'INVALID_ID': case 'UNSUPPORTED_FORMAT': case 'NOT_FOUND': return 'unavailable'
    case 'SEARCH_EXPIRED': case 'INVALID_CURSOR': return 'expired'
    case 'ASSET_IN_USE': return 'inUse'
    case 'AUDIO_UNAVAILABLE': case 'STREAM_REJECTED': case 'PROVIDER_UNAVAILABLE': return 'server'
    case 'UNAVAILABLE': case 'LOGIN_REQUIRED': case 'HUMAN_CHECK':
      if (accessReason === 'HUMAN_CHECK' || code === 'HUMAN_CHECK') return 'humanCheck'
      if (accessReason === 'SIGN_IN') return 'signIn'
      if (['AGE_CHECK', 'PRIVATE', 'MEMBERS_ONLY'].includes(accessReason ?? '') || availability === 'AGE_CHECK_REQUIRED') return 'restricted'
      return availability === 'LOGIN_REQUIRED' || code === 'LOGIN_REQUIRED' ? 'signIn' : 'unavailable'
  }
  switch (status) {
    case 401: case 403: return 'permission'
    case 404: return 'unavailable'
    case 408: case 504: return 'timeout'
    case 409: return 'conflict'
    case 410: return 'expired'
    case 413: case 415: return 'invalidFile'
    case 429: return 'rateLimited'
    case 507: return 'noSpace'
  }
  return status != null && status >= 500 && status <= 599 ? 'server' : 'unknown'
}

export const alertSeverity = (reason: AlertReason): AlertSeverity => REASONS[reason][0]
export const alertAction = (reason: AlertReason): AlertAction => REASONS[reason][1]

/** Milliseconds on screen; null stays until it is used, dismissed or replaced. */
export function alertDuration(severity: AlertSeverity, hasAction: boolean): number | null {
  if (hasAction) return null
  return severity === 'success' || severity === 'info' ? 4000 : 8000
}

/** Whether a song that stopped with an error offers Retry. `recovery` is the step of queue-recovery.ts, if any. */
export function playbackRetry(recovery: string | null | undefined, online: boolean): boolean {
  return recovery !== 'skip' && recovery !== 'retry' && (recovery !== 'offline' || online)
}

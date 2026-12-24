/**
 * What to do when a YouTube song cannot be played. Twin of QueueRecovery.kt (reference) and
 * QueueRecovery.cs, pinned by tests/fixtures/queue-recovery-contract.json.
 */
export const RECOVERY_SKIP_DELAY_MS = 750
export const RECOVERY_RETRY_DELAYS_MS = [1000, 2000] as const
export const RECOVERY_CONFIRM_MS = 3000
export const RECOVERY_MAX_RESTRICTIONS = 3

export type RecoveryAction = 'skip' | 'limit' | 'end' | 'offline' | 'retry' | 'networkStopped'
export interface RecoveryNotice { mediaId: string; action: RecoveryAction; number: number }

/** Provider labels sent with a failed stream; `status` is null when no HTTP answer arrived. */
export interface PlaybackFailure { code?: string | null; status?: number | null; availability?: string | null; accessReason?: string | null }
export type PlaybackFailureKind = 'restriction' | 'access' | 'transport' | 'other'

export function classifyPlaybackFailure({ code, status, availability, accessReason }: PlaybackFailure): PlaybackFailureKind {
  if (code === 'INVALID_ID' || code === 'UNSUPPORTED_FORMAT') return 'restriction'
  if (code === 'UNAVAILABLE' && ['LOGIN_REQUIRED', 'UNPLAYABLE', 'AGE_CHECK_REQUIRED'].includes(availability ?? '')) {
    if (accessReason === 'HUMAN_CHECK' || accessReason === 'SIGN_IN') return 'access'
    return availability !== 'LOGIN_REQUIRED' || ['AGE_CHECK', 'PRIVATE', 'MEMBERS_ONLY'].includes(accessReason ?? '') ? 'restriction' : 'access'
  }
  return code === 'AUDIO_UNAVAILABLE' || status == null || status === 408 || (status >= 500 && status <= 599) ? 'transport' : 'other'
}

/** State for one playback queue, already in playback order. */
export class QueueRecovery {
  private readonly failed = new Set<string>()
  private consecutive = 0
  private retries = 0
  get needsConfirmation() { return this.consecutive > 0 || this.retries > 0 }

  newQueue() { this.failed.clear(); this.confirmed() }
  changedItem() { this.retries = 0 }
  confirmed() { this.consecutive = 0; this.retries = 0 }

  transport(mediaId: string, online: boolean): RecoveryNotice {
    if (!online) return { mediaId, action: 'offline', number: 0 }
    if (this.retries >= RECOVERY_RETRY_DELAYS_MS.length) return { mediaId, action: 'networkStopped', number: 0 }
    return { mediaId, action: 'retry', number: ++this.retries }
  }

  restricted(mediaId: string, hasNext: boolean): RecoveryNotice {
    this.failed.add(mediaId)
    this.consecutive++
    return { mediaId, action: this.consecutive >= RECOVERY_MAX_RESTRICTIONS ? 'limit' : hasNext ? 'skip' : 'end', number: this.consecutive }
  }

  /** Never wraps, even with repeat-all, and never overrides repeat-one. */
  nextIndex(index: number, ids: readonly string[], repeatOne: boolean): number | null {
    if (repeatOne || index < 0 || index >= ids.length) return null
    const next = ids.findIndex((id, i) => i > index && id !== ids[index] && !this.failed.has(id))
    return next === -1 ? null : next
  }
}

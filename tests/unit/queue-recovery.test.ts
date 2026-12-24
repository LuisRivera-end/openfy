import { describe, expect, it } from 'vitest'
import { QueueRecovery, RECOVERY_CONFIRM_MS, RECOVERY_MAX_RESTRICTIONS, RECOVERY_RETRY_DELAYS_MS, RECOVERY_SKIP_DELAY_MS, classifyPlaybackFailure } from '../../shared/utils/queue-recovery'
import fixture from '../fixtures/queue-recovery-contract.json'

type Step = { op: string; id?: string; hasNext?: boolean; online?: boolean; action?: string; number?: number; needsConfirmation?: boolean }

describe('queue recovery contract', () => {
  it('matches the shared timing', () => {
    expect({ skipDelayMs: RECOVERY_SKIP_DELAY_MS, retryDelaysMs: RECOVERY_RETRY_DELAYS_MS, confirmMs: RECOVERY_CONFIRM_MS, maxConsecutiveRestrictions: RECOVERY_MAX_RESTRICTIONS }).toEqual(fixture.timing)
  })

  it.each(fixture.classification)('classifies $code $status $availability $accessReason as $kind', ({ kind, ...failure }) => {
    expect(classifyPlaybackFailure(failure)).toBe(kind)
  })

  it.each(fixture.sequences)('$name', ({ steps }) => {
    const policy = new QueueRecovery()
    for (const step of steps as Step[]) {
      const notice = step.op === 'restricted' ? policy.restricted(step.id!, step.hasNext!)
        : step.op === 'transport' ? policy.transport(step.id!, step.online!)
          : policy[step.op as 'changedItem' | 'confirmed' | 'newQueue']()
      if (step.action) expect(notice).toEqual({ mediaId: step.id, action: step.action, number: step.number })
      if (step.needsConfirmation !== undefined) expect(policy.needsConfirmation).toBe(step.needsConfirmation)
    }
  })

  it.each(fixture.nextIndex)('next song: $name', ({ ids, failed, index, repeatOne, next }) => {
    const policy = new QueueRecovery()
    for (const id of failed) policy.restricted(id, true)
    expect(policy.nextIndex(index, ids, repeatOne)).toBe(next)
  })
})

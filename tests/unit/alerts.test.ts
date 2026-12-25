import { describe, expect, it } from 'vitest'
import { ALERT_OPERATIONS, ALERT_REASONS, alertAction, alertDuration, alertSeverity, classifyAlert, playbackRetry } from '../../shared/utils/alerts'
import { classifyPlaybackFailure } from '../../shared/utils/queue-recovery'
import { alertFailure } from '../../app/lib/alert-failure'
import fixture from '../fixtures/alerts-contract.json'
import recovery from '../fixtures/queue-recovery-contract.json'
import es from '../../shared/locales/es-MX.json'
import en from '../../shared/locales/en-US.json'

describe('alerts contract', () => {
  it.each(fixture.classification)('$cause $code $status $availability $accessReason is $reason', ({ reason, ...failure }) => {
    expect(classifyAlert(failure)).toBe(reason)
  })

  it('gives every reason its severity and action', () => {
    expect(Object.fromEntries(ALERT_REASONS.map(reason => [reason, { severity: alertSeverity(reason), action: alertAction(reason) }]))).toEqual(fixture.reasons)
    expect([...ALERT_OPERATIONS]).toEqual(fixture.operations)
  })

  it('keeps an alert with an action until it is used', () => {
    const { success, info, failure, withAction } = fixture.duration
    expect([alertDuration('success', false), alertDuration('info', false), alertDuration('warning', false), alertDuration('error', false), alertDuration('error', true)])
      .toEqual([success, info, failure, failure, withAction])
  })

  it.each(fixture.playbackRetry)('playback retry with $recovery, online $online: $retry', ({ recovery, online, retry }) => {
    expect(playbackRetry(recovery, online)).toBe(retry)
  })

  it('agrees with the queue recovery about access and restrictions', () => {
    for (const { kind, ...failure } of recovery.classification) {
      const reason = classifyAlert(failure)
      expect(classifyPlaybackFailure(failure)).toBe(kind)
      if (kind === 'access') expect(['signIn', 'humanCheck']).toContain(reason)
      if (kind === 'restriction') expect(['restricted', 'unavailable']).toContain(reason)
    }
  })

  it('has a plain text for every reason and operation in both languages', () => {
    for (const locale of [es, en]) {
      expect(Object.keys(locale.alerts.operations).sort()).toEqual([...fixture.operations].sort())
      // Windows says "library" where the phones and the web say "PC".
      expect(Object.keys(locale.alerts.reasons).sort()).toEqual([...Object.keys(fixture.reasons), 'libraryUnavailable'].sort())
      for (const text of [...Object.values(locale.alerts.reasons), ...Object.values(locale.alerts.operations)]) expect(text).not.toMatch(/\d{3}|HTTP|error\b/i)
    }
  })
})

describe('web failures', () => {
  const online = { online: true, connected: true }
  it('reads the status and the provider labels of a failed request', () => {
    const refused = Object.assign(new Error('[GET] "/api/x": 422'), { statusCode: 422, data: { statusCode: 422, message: 'x', data: { code: 'UNAVAILABLE', availability: 'LOGIN_REQUIRED', accessReason: 'PRIVATE' } } })
    expect(classifyAlert(alertFailure(refused, online))).toBe('restricted')
    expect(classifyAlert(alertFailure({ statusCode: 404 }, online))).toBe('unavailable')
  })
  it('explains a request without an answer by what is reachable', () => {
    const failed = new TypeError('Failed to fetch')
    expect(classifyAlert(alertFailure(failed, { online: false, connected: true }))).toBe('offline')
    expect(classifyAlert(alertFailure(failed, online))).toBe('pcUnavailable')
    const timeout = Object.assign(new Error('fetch failed'), { cause: new DOMException('x', 'TimeoutError') })
    expect(classifyAlert(alertFailure(timeout, online))).toBe('timeout')
  })
  it('knows the storage failures of the browser', () => {
    expect(classifyAlert(alertFailure(new DOMException('x', 'QuotaExceededError'), online))).toBe('noSpace')
    expect(classifyAlert(alertFailure(new DOMException('x', 'NotAllowedError'), online))).toBe('permission')
    expect(classifyAlert(alertFailure(new Error('boom'), online))).toBe('unknown')
  })
})

import { expect, test } from 'vitest'
import { SLEEP_TIMER_MINUTES, formatSleepRemaining, sleepFadeGain } from '../../shared/utils/sleep-timer'

test('sleep timer presets, remaining time and fade', () => {
  expect(SLEEP_TIMER_MINUTES).toEqual([5, 15, 30, 45, 60])
  expect(formatSleepRemaining(1)).toBe('0:01')
  expect(formatSleepRemaining(65_000)).toBe('1:05')
  expect(formatSleepRemaining(3_600_000)).toBe('1:00:00')
  expect(formatSleepRemaining(-5)).toBe('0:00')
  expect([0, 1500, 3000, 9000].map(sleepFadeGain)).toEqual([1, 0.5, 0, 0])
})

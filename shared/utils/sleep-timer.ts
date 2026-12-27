/** Sleep timer rules shared with `Openfy.Core/SleepTimer.cs`, `playback/SleepTimer.kt` and `Playback/SleepTimer.swift`. */
export const SLEEP_TIMER_MINUTES = [5, 15, 30, 45, 60] as const
export const SLEEP_FADE_MS = 3000

export type SleepTimerState = { kind: 'at'; endsAt: number; minutes: number } | { kind: 'endOfTrack' }

/** Rounds up so a live timer never reads 0:00 before its deadline. */
export function formatSleepRemaining(milliseconds: number): string {
  const seconds = Math.ceil(Math.max(0, milliseconds) / 1000)
  const two = (value: number) => String(value).padStart(2, '0')
  return seconds >= 3600
    ? `${Math.floor(seconds / 3600)}:${two(Math.floor(seconds / 60) % 60)}:${two(seconds % 60)}`
    : `${Math.floor(seconds / 60)}:${two(seconds % 60)}`
}

export const sleepFadeGain = (elapsedMs: number) => 1 - Math.min(1, Math.max(0, elapsedMs / SLEEP_FADE_MS))

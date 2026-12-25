import { redactReport } from '../../shared/utils/contact-report'

const KEY = 'openfy-diagnostics'
const MAX_LINES = 200
const MAX_CHARS = 400

const stored = (): string[] => {
  try {
    const value: unknown = JSON.parse(localStorage.getItem(KEY) || '[]')
    return Array.isArray(value) ? value.filter((line): line is string => typeof line === 'string') : []
  } catch { return [] }
}

/** Recent problems seen by this browser. They stay on the device until the user sends a report. */
export const browserLog = () => stored().join('\n')

export function recordBrowserEvent(level: 'E' | 'W', tag: string, message: string) {
  try {
    const line = `${new Date().toISOString()} ${level}/${tag}: ${redactReport(message).replace(/\s+/g, ' ').slice(0, MAX_CHARS)}`
    localStorage.setItem(KEY, JSON.stringify([...stored(), line].slice(-MAX_LINES)))
  } catch { /* A full or blocked storage never affects playback. */ }
}

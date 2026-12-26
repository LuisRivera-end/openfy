import type { SyncStamp } from '../types/sync'

export type SyncOrder = 'newer' | 'older' | 'equal' | 'concurrent'

export function compare(a: SyncStamp, b: SyncStamp): SyncOrder {
  let greater = false, less = false
  for (const key of new Set([...Object.keys(a.clock), ...Object.keys(b.clock)])) {
    const left = a.clock[key] ?? 0, right = b.clock[key] ?? 0
    greater ||= left > right
    less ||= left < right
  }
  return greater ? less ? 'concurrent' : 'newer' : less ? 'older' : 'equal'
}

export function wins(a: SyncStamp, b: SyncStamp) {
  return a.editedAt > b.editedAt || (a.editedAt === b.editedAt && a.by > b.by)
}

export function merged(a: SyncStamp, b: SyncStamp, revoked: ReadonlySet<string> = new Set()): SyncStamp {
  const winner = wins(a, b) ? a : b
  const keys = [...new Set([...Object.keys(a.clock), ...Object.keys(b.clock)])].sort()
  // Keep the author, then live devices, with ordinal ties on every platform.
  if (keys.length > 32) keys.sort((x, y) => Number(y === winner.by) - Number(x === winner.by)
    || Number(revoked.has(x)) - Number(revoked.has(y)))
  const clock = Object.fromEntries(keys.slice(0, 32).map(key => [key, Math.max(a.clock[key] ?? 0, b.clock[key] ?? 0)]))
  return { clock, editedAt: winner.editedAt, by: winner.by }
}

export function advanced(prior: SyncStamp | undefined, by: string, editedAt: number, revoked?: ReadonlySet<string>): SyncStamp {
  const clock = { ...prior?.clock, [by]: (prior?.clock[by] ?? 0) + 1 }
  if (!Number.isSafeInteger(clock[by])) throw new RangeError('Invalid sync counter')
  const stamp = { clock, by, editedAt }
  return merged(stamp, stamp, revoked)
}

// UUIDv5 name, with the playlist UUID as namespace. Device ids are ASCII.
export function conflictName(a: SyncStamp, b: SyncStamp) {
  return [a, b].map(s => Object.keys(s.clock).sort().map(k => k + '=' + s.clock[k]).join(',')).sort().join('|')
}

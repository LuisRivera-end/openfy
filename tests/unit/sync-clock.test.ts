import { describe, expect, it } from 'vitest'
import { createHash, createHmac } from 'node:crypto'
import { advanced, compare, merged, wins } from '../../shared/utils/sync-clock'
import type { SyncStamp } from '../../shared/types/sync'
import fixture from '../fixtures/openfy-link-contract.json'

describe('Openfy Link', () => {
  it('pins the commitment, HMAC byte order and six digits', () => {
    const { nonceA, nonceB, pin, deviceId, commit, code } = fixture.pair
    const a = Buffer.from(nonceA, 'base64'), b = Buffer.from(nonceB, 'base64')
    expect(createHash('sha256').update(a).digest('base64')).toBe(commit)
    const bytes = createHmac('sha256', Buffer.concat([a, b])).update('openfy-link-v1' + pin + deviceId).digest()
    expect(String(bytes.readUInt32BE() % 1000000).padStart(6, '0')).toBe(code)
  })

  it('shares vectors with Swift and .NET', () => {
    for (const row of fixture.clocks) {
      const left = row.left as SyncStamp, right = row.right as SyncStamp
      expect(compare(left, right)).toBe(row.order)
      expect(merged(left, right)).toEqual(row.merged)
      expect(merged(right, left)).toEqual(row.merged)
    }
    const clock = Object.fromEntries(Array.from({ length: 32 }, (_, i) => [String(i), i + 1]))
    const next = advanced({ clock, editedAt: 1, by: '1' }, 'z', 2, new Set(['0']))
    expect(Object.keys(next.clock)).toHaveLength(32)
    expect(next.clock['0']).toBeUndefined()
    expect(next.clock.z).toBe(1)
  })

  it('three replicas converge after loss, retries, duplicate and reordered forwards, seeds 1…1000', () => {
    type Entry = { value: boolean; stamp: SyncStamp }
    for (let seed = 1; seed <= 1000; seed++) {
      let state = seed
      const random = (limit: number) => ((state = (Math.imul(1664525, state) + 1013904223) >>> 0) >>> 8) % limit
      const devices = ['phone', 'mac', 'pc'].map(by => ({ value: false, stamp: advanced(undefined, by, 0) }))
      const delayed: Entry[] = []
      function deliver(target: number, entry: Entry) {
        const current = devices[target]!
        const order = compare(entry.stamp, current.stamp)
        if (order === 'newer') devices[target] = entry
        if (order === 'concurrent') devices[target] = {
          value: wins(entry.stamp, current.stamp) ? entry.value : current.value,
          stamp: merged(entry.stamp, current.stamp),
        }
      }
      for (let step = 1; step <= 24; step++) {
        const i = random(3), current = devices[i]!
        const entry = { value: !current.value, stamp: advanced(current.stamp, ['phone', 'mac', 'pc'][i]!, step) }
        devices[i] = entry
        delayed.push(entry)
        for (let j = random(5); j > 0; j--) deliver(random(3), delayed[random(delayed.length)]!)
      }
      // Fair retries of the latest versions after the partition heals.
      for (const entry of devices.slice()) for (let i = 0; i < 3; i++) deliver(i, entry)
      for (const late of delayed) deliver(random(3), late)
      expect(devices[0], String(seed)).toEqual(devices[1])
      expect(devices[0], String(seed)).toEqual(devices[2])
    }
  })
})

import { expect, it, vi } from 'vitest'
import { identifyQueue, restoreQueue, reorderPending, orderPending, mixNextRound } from '../../shared/utils/queue'
import type { PlaybackEntry, Track, TrackMixAnalysis } from '../../shared/types/music'

it('preserves the selected occurrence, history and original pending order across a shuffled v3 round trip', () => {
  const entries = identifyQueue(['a', 'b', 'a', 'c'].map(trackId => ({ source: 'local', trackId })))
  const original = entries.map(entry => entry.queueId!)
  expect(new Set(original).size).toBe(4)
  const moved = reorderPending(entries, 1, original[3]!, original[2])
  expect(moved.map(entry => entry.queueId)).toEqual([original[0], original[1], original[3], original[2]])
  expect(reorderPending(moved, 1, original[1]!)).toBe(moved)
  const tracks = new Map(['a','b','c'].map(id => [id, { id } as Track]))
  const snapshot = restoreQueue({ version: 3, queue: moved, index: 1, originalOrder: original, position: 15, volume: .42, repeat: 'all', shuffle: true }, tracks)
  expect(snapshot.index).toBe(1)
  expect(snapshot.position).toBe(15)
  expect(snapshot.volume).toBe(.42)
  expect(orderPending(snapshot.queue, snapshot.index, snapshot.originalOrder, false)).toEqual(entries)
  expect(orderPending(entries, 1, original, true).slice(0, 2)).toEqual(entries.slice(0, 2))
})

it('migrates v1 and v2 without dropping duplicate songs or changing the selected occurrence', () => {
  const tracks = new Map([['a', { id: 'a' } as Track]])
  const legacy = { queue: ['missing', 'a', 'a'], index: 2, position: 24, volume: .6, repeat: 'off' as const, shuffle: false }
  for (const saved of [legacy, { ...legacy, version: 2 as const, queue: legacy.queue.map(trackId => ({ source: 'local' as const, trackId })) }]) {
    const result = restoreQueue(saved, tracks)
    expect(result.index).toBe(1); expect(new Set(result.originalOrder).size).toBe(2)
    expect(restoreQueue(result, tracks)).toEqual(result)
  }
})

it('repairs the reused original prefix while preserving history and the selected position', () => {
  const tracks = new Map([['a', { id: 'a' } as Track]])
  const entries = identifyQueue(Array.from({ length: 12 }, () => ({ source: 'local', trackId: 'a' })))
  const originalOrder = entries.map(entry => entry.queueId!)
  const oldQueue = [...entries.slice(0, 9), ...entries.slice(9).reverse()]
  const saved = { version: 3 as const, queue: oldQueue, index: 2, originalOrder, position: 21, volume: .6, repeat: 'all' as const, shuffle: true }
  const random = vi.spyOn(Math, 'random').mockReturnValue(0)
  try {
    const repaired = restoreQueue(saved, tracks)
    expect(repaired).toMatchObject({ index: 2, position: 21, originalOrder, repeatShuffleMigrated: true })
    expect(repaired.queue.slice(0, 3)).toEqual(oldQueue.slice(0, 3))
    expect(repaired.queue.slice(3)).not.toEqual(oldQueue.slice(3))
    expect(restoreQueue(repaired, tracks)).toEqual(repaired)
    expect(restoreQueue({ ...saved, repeatShuffleMigrated: true }, tracks).queue).toEqual(oldQueue)
  } finally { random.mockRestore() }
})

it('mixes each occurrence in the next round and avoids starting with the last occurrence', () => {
  const entries = identifyQueue(['a', 'b', 'a', 'c'].map(trackId => ({ source: 'local', trackId })))
  const ids = entries.map(entry => entry.queueId!)
  const random = vi.spyOn(Math, 'random').mockReturnValueOnce(0).mockReturnValue(.99)
  try {
    const round = mixNextRound(entries)
    expect(round.map(entry => entry.queueId).sort()).toEqual([...ids].sort())
    expect(round[0]!.queueId).not.toBe(ids.at(-1))
    expect(entries.map(entry => entry.queueId)).toEqual(ids)
    expect(mixNextRound(entries.slice(0, 1))).toEqual(entries.slice(0, 1))
  } finally { random.mockRestore() }
})

function mulberry32(seed: number) {
  let state = seed >>> 0
  return () => {
    state = (state + 0x6D2B79F5) >>> 0
    let t = Math.imul(state ^ (state >>> 15), 1 | state)
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}

it('normalizes 3-state shuffleMode on restoreQueue while preserving legacy shuffle', () => {
  const tracks = new Map([['a', { id: 'a' } as Track]])
  const entries = identifyQueue([{ source: 'local', trackId: 'a' }, { source: 'local', trackId: 'a' }])
  const base = { version: 3 as const, queue: entries, originalOrder: entries.map(e => e.queueId!), index: 0, position: 0, volume: 0.5, repeat: 'off' as const }

  expect(restoreQueue({ ...base, shuffle: false }, tracks)).toMatchObject({ shuffle: false, shuffleMode: 'off' })
  expect(restoreQueue({ ...base, shuffle: true }, tracks)).toMatchObject({ shuffle: true, shuffleMode: 'shuffle' })
  expect(restoreQueue({ ...base, shuffle: false, shuffleMode: 'smart' }, tracks)).toMatchObject({ shuffle: true, shuffleMode: 'smart' })
  expect(restoreQueue({ ...base, shuffle: true, shuffleMode: 'off' }, tracks)).toMatchObject({ shuffle: false, shuffleMode: 'off' })
})

it('orders smart shuffle deterministically with harmonic/BPM preference and step-5 widening', () => {
  const analysisMap = new Map<string, TrackMixAnalysis>()
  const entries: PlaybackEntry[] = []
  for (let i = 0; i < 10; i++) {
    const id = `cA-${i}`
    entries.push({ source: 'local', trackId: id })
    analysisMap.set(id, { bpm: 124 + (i % 2), beatOffsetMs: 0, camelot: '8A', analyzedAt: 1 })
  }
  for (let i = 0; i < 10; i++) {
    const id = `cB-${i}`
    entries.push({ source: 'local', trackId: id })
    analysisMap.set(id, { bpm: 75, beatOffsetMs: 0, camelot: '2B', analyzedAt: 1 })
  }
  const identified = identifyQueue(entries)
  const original = identified.map(e => e.queueId!)
  const analysisFor = (entry: PlaybackEntry) => entry.source === 'local' ? analysisMap.get(entry.trackId) : null

  const first = orderPending(identified, 0, original, 'smart', analysisFor, mulberry32(42))
  const second = orderPending(identified, 0, original, 'smart', analysisFor, mulberry32(42))
  expect(first).toEqual(second)
  expect(first.map(e => e.queueId).sort()).toEqual([...original].sort())
  expect(first[0]?.queueId).toBe(original[0])
  // Steps 0..4 stay in top-6 (all cluster A since there are 9 remaining cluster-A items)
  expect(first.slice(1, 6).every(e => e.source === 'local' && e.trackId.startsWith('cA-'))).toBe(true)

  // Step 5 (index 6 in queue) widens pool so across seeds cluster B can jump in before all 9 cluster-A items finish
  const jumpedEarly = Array.from({ length: 20 }, (_, seed) =>
    orderPending(identified, 0, original, 'smart', analysisFor, mulberry32(seed + 1))[6]
  ).some(entry => entry?.source === 'local' && entry.trackId.startsWith('cB-'))
  expect(jumpedEarly).toBe(true)

  // Unanalyzed tracks work cleanly without throwing
  const noAnalysis = orderPending(identified, -1, original, 'smart', undefined, mulberry32(7))
  expect(noAnalysis.map(e => e.queueId).sort()).toEqual([...original].sort())

  // Smart mixNextRound chains from the last track and avoids repeating it first
  const nextRound = mixNextRound(identified, 'smart', analysisFor, mulberry32(99))
  expect(nextRound.map(e => e.queueId).sort()).toEqual([...original].sort())
  expect(nextRound[0]?.queueId).not.toBe(identified.at(-1)?.queueId)

  // Duplicate object references in mixNextRound are preserved via index removal rather than reference filtering
  const dup: PlaybackEntry = { source: 'local', trackId: 'cA-0', queueId: 'dup-0' }
  const tail: PlaybackEntry = { source: 'local', trackId: 'cB-0', queueId: 'tail-0' }
  const dupRound = mixNextRound([dup, dup, tail], 'smart', analysisFor, mulberry32(5))
  expect(dupRound).toHaveLength(3)
  expect(dupRound.filter(entry => entry === dup)).toHaveLength(2)

  // Anchored smart shuffle when current track has no analysis still widens on step 5 (index 6)
  const unanalyzedHead: PlaybackEntry = { source: 'local', trackId: 'missing', queueId: 'q-missing' }
  const withUnanalyzedAnchor = [unanalyzedHead, ...identified.slice(1)]
  const anchoredJumped = Array.from({ length: 20 }, (_, seed) =>
    orderPending(withUnanalyzedAnchor, 0, withUnanalyzedAnchor.map(e => e.queueId!), 'smart', analysisFor, mulberry32(seed + 1)),
  ).some(order => {
    const firstCluster = order[1]?.source === 'local' ? order[1].trackId.slice(0, 2) : ''
    const step5Cluster = order[6]?.source === 'local' ? order[6].trackId.slice(0, 2) : ''
    return firstCluster !== '' && step5Cluster !== '' && step5Cluster !== firstCluster
  })
  expect(anchoredJumped).toBe(true)
})

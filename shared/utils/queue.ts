import type { PlaybackEntry, PlaybackSnapshot, PlaybackSnapshotV2, PlaybackSnapshotV3, ShuffleMode, Track, TrackMixAnalysis } from '../types/music'
import { normalizeShuffleMode, trackCompatibilityScore } from './mix-analysis'

export const repeatShuffleRecoveryMatches = 5

const randUnit = (random: () => number): number => {
  const value = random()
  if (!Number.isFinite(value) || value < 0) return 0
  return value >= 1 ? 1 - 1e-12 : value
}

function fisherYates<T>(items: T[], random: () => number): T[] {
  for (let i = items.length - 1; i > 0; i--) {
    const j = Math.floor(randUnit(random) * (i + 1))
    ;[items[i], items[j]] = [items[j]!, items[i]!]
  }
  return items
}

function pickSmartCandidate(
  pool: readonly PlaybackEntry[],
  anchor: PlaybackEntry,
  step: number,
  analysisFor: ((entry: PlaybackEntry) => TrackMixAnalysis | null | undefined) | undefined,
  random: () => number,
): PlaybackEntry {
  const anchorAnalysis = analysisFor?.(anchor) ?? null
  const scored = pool.map(entry => ({
    entry,
    score: trackCompatibilityScore(anchorAnalysis, analysisFor?.(entry) ?? null),
  }))
  scored.sort((a, b) => b.score - a.score)

  // Every 5th step widens the candidate pool so Smart Shuffle can jump energy/keys instead of looping in a tight cluster.
  const k = step > 0 && step % 5 === 0 ? scored.length : Math.min(scored.length, 6)
  const candidates = scored.slice(0, k)
  let totalWeight = 0
  const weights = new Array<number>(candidates.length)
  for (let i = 0; i < candidates.length; i++) {
    const s = candidates[i]!.score
    const w = s * s + 0.05
    weights[i] = w
    totalWeight += w
  }

  let threshold = randUnit(random) * totalWeight
  for (let i = 0; i < candidates.length; i++) {
    threshold -= weights[i]!
    if (threshold <= 0) return candidates[i]!.entry
  }
  return candidates[candidates.length - 1]!.entry
}

function chainSmart(
  pool: PlaybackEntry[],
  initialAnchor: PlaybackEntry,
  startStep: number,
  analysisFor: ((entry: PlaybackEntry) => TrackMixAnalysis | null | undefined) | undefined,
  random: () => number,
): PlaybackEntry[] {
  const ordered: PlaybackEntry[] = []
  let anchor = initialAnchor
  let step = startStep
  while (pool.length > 0) {
    const chosen = pickSmartCandidate(pool, anchor, step, analysisFor, random)
    const idx = pool.indexOf(chosen)
    if (idx !== -1) pool.splice(idx, 1)
    ordered.push(chosen)
    anchor = chosen
    step++
  }
  return ordered
}

export function identifyQueue(entries: PlaybackEntry[]): PlaybackEntry[] {
  const seen = new Set<string>()
  return entries.map(entry => {
    const queueId = entry.queueId && !seen.has(entry.queueId) ? entry.queueId : crypto.randomUUID()
    seen.add(queueId)
    return { ...entry, queueId }
  })
}
export function restoreQueue(saved: PlaybackSnapshot | PlaybackSnapshotV2 | PlaybackSnapshotV3, tracks: Map<string, Track>): PlaybackSnapshotV3 {
  const raw: PlaybackEntry[] = 'version' in saved ? saved.queue : saved.queue.map(trackId => ({ source: 'local', trackId }))
  const identified = identifyQueue(raw)
  const selected = identified[saved.index]?.queueId
  const queue = identified.filter(entry => entry.source === 'local' ? tracks.has(entry.trackId) : entry.source === 'youtube' && /^[\w-]{11}$/.test(entry.song?.videoId))
  const valid = new Set(queue.map(entry => entry.queueId!))
  const previous = 'version' in saved && saved.version === 3 ? saved : undefined
  const knownOrder = [...new Set(previous?.originalOrder || [])].filter(id => valid.has(id))
  const originalOrder = [...new Set([...knownOrder, ...queue.map(entry => entry.queueId!)])]
  const index = Math.max(0, queue.findIndex(entry => entry.queueId === selected))
  const shuffleMode = normalizeShuffleMode(previous?.shuffleMode, saved.shuffle)
  const shuffle = shuffleMode !== 'off'
  const prefixLength = index + 1 + repeatShuffleRecoveryMatches
  // Older players could wrap into the original prefix with shuffle still active.
  if (shuffle && saved.repeat === 'all' && !previous?.repeatShuffleMigrated && knownOrder.length >= prefixLength &&
    queue.slice(0, prefixLength).every((entry, i) => entry.queueId === knownOrder[i])) {
    return { ...saved, version: 3, queue: orderPending(queue, index, originalOrder, shuffleMode), originalOrder, index, shuffle, shuffleMode, repeatShuffleMigrated: true }
  }
  return { ...saved, version: 3, queue, originalOrder, index, shuffle, shuffleMode }
}
export function reorderPending(entries: PlaybackEntry[], index: number, id: string, beforeId?: string): PlaybackEntry[] {
  const from = entries.findIndex(entry => entry.queueId === id)
  if (from <= index || (beforeId && entries.findIndex(entry => entry.queueId === beforeId) <= index)) return entries
  const result = [...entries], [entry] = result.splice(from, 1)
  const to = beforeId ? result.findIndex(item => item.queueId === beforeId) : result.length
  if (!entry || to < 0) return entries
  result.splice(to, 0, entry)
  return result
}
export function orderPending(
  entries: PlaybackEntry[],
  index: number,
  original: string[],
  mode: boolean | ShuffleMode,
  analysisFor?: (entry: PlaybackEntry) => TrackMixAnalysis | null | undefined,
  random: () => number = Math.random,
): PlaybackEntry[] {
  const split = Math.max(0, index + 1)
  const remaining = entries.slice(split)
  const shuffleMode: ShuffleMode = typeof mode === 'boolean' ? (mode ? 'shuffle' : 'off') : normalizeShuffleMode(mode)

  if (shuffleMode === 'off') {
    const ranks = new Map(original.map((id, i) => [id, i]))
    remaining.sort((a, b) => (ranks.get(a.queueId!) ?? Infinity) - (ranks.get(b.queueId!) ?? Infinity))
    return [...entries.slice(0, split), ...remaining]
  }

  if (remaining.length <= 1) return [...entries.slice(0, split), ...remaining]

  if (shuffleMode === 'shuffle') {
    fisherYates(remaining, random)
    return [...entries.slice(0, split), ...remaining]
  }

  const pool = fisherYates([...remaining], random)
  if (index >= 0 && index < entries.length) {
    return [...entries.slice(0, split), ...chainSmart(pool, entries[index]!, 0, analysisFor, random)]
  }
  const firstIdx = Math.min(pool.length - 1, Math.floor(randUnit(random) * pool.length))
  const first = pool.splice(firstIdx, 1)[0]!
  return [...entries.slice(0, split), first, ...chainSmart(pool, first, 0, analysisFor, random)]
}

export function mixNextRound(
  entries: PlaybackEntry[],
  mode: ShuffleMode = 'shuffle',
  analysisFor?: (entry: PlaybackEntry) => TrackMixAnalysis | null | undefined,
  random: () => number = Math.random,
): PlaybackEntry[] {
  if (entries.length <= 1) return [...entries]
  const shuffleMode = normalizeShuffleMode(mode)
  if (shuffleMode === 'smart') {
    const last = entries[entries.length - 1]!
    const pool = fisherYates([...entries], random)
    let firstCandidates = pool.filter(entry => entry !== last && (last.queueId === undefined || entry.queueId !== last.queueId))
    if (firstCandidates.length === 0) firstCandidates = pool.filter(entry => entry !== last)
    if (firstCandidates.length === 0) firstCandidates = pool
    const first = pickSmartCandidate(firstCandidates, last, 0, analysisFor, random)
    const idx = pool.indexOf(first)
    if (idx >= 0) pool.splice(idx, 1)
    return [first, ...chainSmart(pool, first, 1, analysisFor, random)]
  }
  const mixed = orderPending(entries, -1, [], true, undefined, random)
  if (mixed.length > 1 && mixed[0]!.queueId === entries.at(-1)!.queueId) {
    const other = 1 + Math.floor(randUnit(random) * (mixed.length - 1))
    ;[mixed[0], mixed[other]] = [mixed[other]!, mixed[0]!]
  }
  return mixed
}

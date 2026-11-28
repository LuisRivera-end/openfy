/**
 * Small LRU of the `loudnessDb` YouTube reports per video, so normalization works offline for songs heard before.
 * The Map keeps insertion order: the oldest entry is the first key. Persisted by the player store as `[videoId, db][]`.
 */
export const YOUTUBE_LOUDNESS_CAP = 1000

const finite = (value: unknown): value is number => typeof value === 'number' && Number.isFinite(value)

/** Records a value (most recent last) and evicts the oldest entries beyond `cap`. Returns the same map. */
export function rememberLoudness(map: Map<string, number>, videoId: string, loudnessDb: number, cap = YOUTUBE_LOUDNESS_CAP) {
  if (!videoId || !finite(loudnessDb)) return map
  map.delete(videoId)
  map.set(videoId, loudnessDb)
  while (map.size > cap) map.delete(map.keys().next().value as string)
  return map
}

export const serializeLoudness = (map: ReadonlyMap<string, number>): Array<[string, number]> => [...map]

/** Never throws: anything that is not a list of `[videoId, finite number]` pairs is ignored; only the newest `cap` survive. */
export function parseLoudness(raw: unknown, cap = YOUTUBE_LOUDNESS_CAP): Map<string, number> {
  const map = new Map<string, number>()
  if (!Array.isArray(raw)) return map
  for (const item of raw) {
    if (Array.isArray(item) && typeof item[0] === 'string' && finite(item[1])) rememberLoudness(map, item[0], item[1], cap)
  }
  return map
}

import { resolveYouTubeAudio, validVideoId } from './youtube-music'
import type { ResolvedAudio } from './youtube-music'
import { MusicProviderError } from './music-errors'

const MAX_ENTRIES = 500
const TTL = 6 * 60 * 60_000
const cache = new Map<string, { loudnessDb: number | null; expires: number }>()
const pending = new Map<string, Promise<number | null>>()

export function resetYouTubeLoudnessCache() { cache.clear(); pending.clear() }

/**
 * YouTube's own loudness figure for a song (`loudnessDb`, relative to its reference level), or null when
 * the provider does not report one. Cached per video so a queue does not resolve the player again.
 */
export async function youtubeLoudness(videoId: string, resolve: (id: string) => Promise<ResolvedAudio> = id => resolveYouTubeAudio(id), now = Date.now()): Promise<number | null> {
  if (!validVideoId(videoId)) throw new MusicProviderError('INVALID_ID', 'El identificador de canción no es válido.', 400)
  const cached = cache.get(videoId)
  if (cached) {
    if (cached.expires > now) return cached.loudnessDb
    cache.delete(videoId)
  }
  const running = pending.get(videoId)
  if (running) return running
  const lookup = (async () => {
    const loudnessDb = (await resolve(videoId)).loudnessDb ?? null
    // Bounded by insertion order: drop the oldest entry first.
    if (cache.size >= MAX_ENTRIES) cache.delete(cache.keys().next().value!)
    cache.set(videoId, { loudnessDb, expires: now + TTL })
    return loudnessDb
  })()
  pending.set(videoId, lookup)
  try { return await lookup } finally { pending.delete(videoId) }
}

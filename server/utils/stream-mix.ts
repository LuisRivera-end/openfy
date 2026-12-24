import { join } from 'node:path'
import { eq } from 'drizzle-orm'
import type { TrackMixAnalysis } from '../../shared/types/music'
import { dataPaths, getDatabase } from '../database'
import { assets, youtubeAudio } from '../database/schema'
import { analyzeAudioFileForMix, analyzeHeadAndTailForMix, analyzePcmForMix, decodeMixPcm, finalizeMixAnalysis } from './mix-scan'
import { MusicProviderError } from './music-errors'
import { validVideoId } from './youtube-music'
import { openYouTubeStream } from './youtube-stream'

const WINDOW_SECONDS = 45
const INDEX_BYTES = [16 * 1024, 256 * 1024] as const
const MAX_COMPRESSED_BYTES = 8 * 1024 * 1024
const MAX_CACHED = 200

export interface StreamSegment { start: number; end: number; startSec: number; durationSec: number }

/** Initialization bytes and media segments of a fragmented MP4, or null when `sidx` is not complete in `data`. */
export function parseSegmentIndex(data: Uint8Array): { initEnd: number; segments: StreamSegment[] } | null {
  const view = new DataView(data.buffer, data.byteOffset, data.byteLength)
  let initEnd = 0
  for (let at = 0; at + 8 <= data.length;) {
    const size = view.getUint32(at)
    const type = String.fromCharCode(...data.subarray(at + 4, at + 8))
    const end = at + size
    // 64-bit and open-ended boxes never precede the index of an audio stream.
    if (size < 8 || end > data.length) return null
    if (type === 'moov') initEnd = end
    if (type === 'sidx') {
      if (!initEnd || size < 32) return null
      const wide = data[at + 8] === 1
      const timescale = view.getUint32(at + 16)
      let cursor = at + 20
      const firstOffset = wide ? Number(view.getBigUint64(cursor + 8)) : view.getUint32(cursor + 4)
      cursor += (wide ? 16 : 8) + 2
      const count = view.getUint16(cursor)
      cursor += 2
      if (!timescale || cursor + count * 12 > end) return null
      const segments: StreamSegment[] = []
      let start = end + firstOffset, startSec = 0
      for (let i = 0; i < count; i++, cursor += 12) {
        const bytes = view.getUint32(cursor) & 0x7fffffff
        const durationSec = view.getUint32(cursor + 4) / timescale
        if (bytes) segments.push({ start, end: start + bytes - 1, startSec, durationSec })
        start += bytes; startSec += durationSec
      }
      return segments.length ? { initEnd, segments } : null
    }
    at = end
  }
  return null
}

/** The first and the last ~45 s, never overlapping. */
export function headAndTail(segments: StreamSegment[]) {
  let headCount = 0
  for (let sec = 0; headCount < segments.length && sec < WINDOW_SECONDS; headCount++) sec += segments[headCount]!.durationSec
  let tailStart = segments.length
  for (let sec = 0; tailStart > headCount && sec < WINDOW_SECONDS; tailStart--) sec += segments[tailStart - 1]!.durationSec
  return { head: segments.slice(0, headCount), tail: segments.slice(tailStart) }
}

/** Seams for tests. */
export const streamMixDependencies = {
  read: async (id: string, start: number, end: number, signal: AbortSignal) =>
    new Uint8Array(await (await openYouTubeStream(id, { method: 'GET', range: `bytes=${start}-${end}`, signal })).arrayBuffer()),
  decode: decodeMixPcm,
  localFile: (id: string) => {
    const db = getDatabase()
    const saved = db.select({ assetId: youtubeAudio.assetId }).from(youtubeAudio).where(eq(youtubeAudio.videoId, id)).get()
    const asset = saved && db.select().from(assets).where(eq(assets.id, saved.assetId)).get()
    return asset ? join(asset.variant === 'original' ? dataPaths().originals : dataPaths().mobile, asset.filename) : null
  },
}

async function analyzeStream(id: string, signal: AbortSignal): Promise<TrackMixAnalysis | null> {
  const local = streamMixDependencies.localFile(id)
  if (local) return analyzeAudioFileForMix(local, signal)
  let index: ReturnType<typeof parseSegmentIndex> = null
  let first = new Uint8Array(0)
  for (const bytes of INDEX_BYTES) {
    first = await streamMixDependencies.read(id, 0, bytes - 1, signal)
    index = parseSegmentIndex(first)
    if (index) break
  }
  if (!index) return null
  const init = first.subarray(0, index.initEnd)
  const { head, tail } = headAndTail(index.segments)
  let budget = MAX_COMPRESSED_BYTES - first.length
  async function pcm(segments: StreamSegment[]) {
    const start = segments[0]!.start, end = segments.at(-1)!.end
    budget -= end - start + 1
    if (budget < 0) return null
    const media = await streamMixDependencies.read(id, start, end, signal)
    return streamMixDependencies.decode(Buffer.concat([init, media]), signal)
  }
  const last = index.segments.at(-1)!
  const headPcm = await pcm(head)
  if (!headPcm) return null
  if (!tail.length) return analyzePcmForMix(headPcm, 22050)
  const tailPcm = await pcm(tail)
  signal.throwIfAborted()
  if (!tailPcm?.length) return finalizeMixAnalysis(analyzePcmForMix(headPcm, 22050), true)
  return analyzeHeadAndTailForMix(headPcm, tailPcm, tail[0]!.startSec, last.startSec + last.durationSec)
}

interface Job { result: Promise<TrackMixAnalysis | null>; controller: AbortController; waiting: number }
const cached = new Map<string, TrackMixAnalysis | null>()
const jobs = new Map<string, Job>()
/** One analysis at a time for every client. */
let queue: Promise<unknown> = Promise.resolve()

/** Mixup cues of a YouTube song, kept in memory only. The work stops when no client waits for it any more. */
export async function streamMixAnalysis(id: string, signal: AbortSignal): Promise<TrackMixAnalysis | null> {
  if (!validVideoId(id)) throw new MusicProviderError('INVALID_ID', 'El identificador de canción no es válido.', 400)
  signal.throwIfAborted()
  const known = cached.get(id)
  if (known !== undefined) return known
  let job = jobs.get(id)
  if (!job || job.controller.signal.aborted) {
    const controller = new AbortController()
    const run = queue.then(async () => {
      controller.signal.throwIfAborted()
      const analysis = await analyzeStream(id, controller.signal)
      cached.set(id, analysis)
      if (cached.size > MAX_CACHED) cached.delete(cached.keys().next().value!)
      return analysis
    })
    const created: Job = { controller, waiting: 0, result: run.finally(() => { if (jobs.get(id) === created) jobs.delete(id) }) }
    queue = created.result.catch(() => {})
    jobs.set(id, job = created)
  }
  const current = job
  current.waiting++
  let abort: (() => void) | undefined
  try {
    return await Promise.race([current.result, new Promise<never>((_, reject) => {
      abort = () => reject(signal.reason)
      signal.addEventListener('abort', abort, { once: true })
    })])
  } finally {
    if (abort) signal.removeEventListener('abort', abort)
    if (--current.waiting === 0) current.controller.abort()
  }
}
export function resetStreamMix() { cached.clear(); jobs.clear(); queue = Promise.resolve() }

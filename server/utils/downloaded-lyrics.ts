import { getDatabase } from '../database'
import type { YouTubeSong } from '../../shared/types/music'
import { LYRICS_FORMAT, type LyricsResult } from '../../shared/types/lyrics'
import { lyricsSignature, sameLyricsSignature } from '../../shared/utils/lyrics'
import { resolveLyrics } from './lyrics'
import { LyricsProviderError } from './lrclib'
import { diagnosticError, sessionDiagnostic } from './session-diagnostics'
import { notifyDesktop } from './desktop-events'

/** Completes and upgrades downloads independently of playback, imports and audio jobs. */
const FAILURE_DELAY = 300_000
const MAX_FAILURE_DELAY = 86_400_000

/** Per-song wait after consecutive failures: 5 min, doubling, capped at one day. */
export const backfillFailureDelay = (failures: number) => Math.min(MAX_FAILURE_DELAY, FAILURE_DELAY * 2 ** Math.max(0, failures - 1))

let activeBackfill: DownloadedLyricsBackfill | null = null
export function registerLyricsBackfill(instance: DownloadedLyricsBackfill | null) { activeBackfill = instance }
export function wakeLyricsBackfill() { activeBackfill?.wake() }

export class DownloadedLyricsBackfill {
  private retries = new Map<string, number>()
  private failures = new Map<string, number>()
  private stopped = true
  private wakePending = false
  private lastWake = Number.NEGATIVE_INFINITY
  private timer?: ReturnType<typeof setTimeout>
  private running?: Promise<void>
  constructor(private resolve = resolveLyrics, private now = Date.now) {}

  async step(): Promise<number> {
    const now = this.now(), db = getDatabase()
    for (const [id, until] of this.retries) {
      if (until <= now) this.retries.delete(id)
    }
    const stmt = db.$client.prepare<[], { videoId: string; duration: number; song: string; lyrics: string | null }>(`
      SELECT a.video_id AS videoId, a.duration, s.song, l.result AS lyrics
      FROM youtube_audio a
      INNER JOIN youtube_songs s ON s.video_id = a.video_id
      LEFT JOIN lyrics l ON l.key = 'youtube:' || a.video_id
    `)
    let next: { song: YouTubeSong; duration: number } | undefined
    const activeIds = new Set<string>()
    for (const row of stmt.iterate()) {
      activeIds.add(row.videoId)
      if (next || (this.retries.get(row.videoId) || 0) > now) continue
      const song = JSON.parse(row.song) as YouTubeSong
      let needsBackfill = false
      if (!row.lyrics) needsBackfill = true
      else {
        const cached = JSON.parse(row.lyrics) as LyricsResult
        if (!sameLyricsSignature(cached.signature, lyricsSignature({ source: 'youtube', song }, undefined, row.duration))
          || (cached.status === 'not_found' && cached.expiresAt <= now)
          || (cached.status !== 'not_found' && cached.format !== LYRICS_FORMAT)) {
          needsBackfill = true
        }
      }
      if (needsBackfill) next = { song, duration: row.duration }
    }
    for (const id of this.failures.keys()) {
      if (!activeIds.has(id)) this.failures.delete(id)
    }
    if (!next) return 60_000
    const target = next.song.videoId
    // Also pace a useful provider fallback that could not be persisted yet.
    this.retries.set(target, now + 60_000)
    sessionDiagnostic('lyrics.backfill', 'started', { target })
    try {
      const result = await this.resolve({ entry: { source: 'youtube', song: next.song }, duration: next.duration })
      if (result.format !== LYRICS_FORMAT) {
        const failures = (this.failures.get(target) || 0) + 1
        this.failures.set(target, failures)
        const wait = backfillFailureDelay(failures)
        this.retries.set(target, this.now() + wait)
        sessionDiagnostic('lyrics.backfill', 'deferred', { target, failures, retryInMs: wait })
        return 60_000
      }
      this.failures.delete(target)
      sessionDiagnostic('lyrics.backfill', 'completed', { target, lyricsStatus: result.status })
      if (result.status !== 'not_found') notifyDesktop('lyricsChanged', { key: result.key })
    } catch (error) {
      const delay = error instanceof LyricsProviderError ? error.retryAfter * 1000 : 0
      const failures = (this.failures.get(target) || 0) + 1
      this.failures.set(target, failures)
      const wait = Math.max(backfillFailureDelay(failures), delay)
      this.retries.set(target, this.now() + wait)
      sessionDiagnostic('lyrics.backfill', 'failed', { target, failures, retryInMs: wait, ...diagnosticError(error) })
      // A service outage should not turn into a request for every missing song.
      return Math.max(60_000, delay)
    }
    return 1000
  }

  start() {
    if (!this.stopped) return
    this.stopped = false
    this.schedule(5000)
  }
  wake() {
    if (this.stopped) return
    const now = this.now()
    if (now - this.lastWake < 2000) return
    this.lastWake = now
    if (this.running) {
      this.wakePending = true
      return
    }
    this.retries.clear()
    this.schedule(250)
  }
  private schedule(delay: number) {
    if (this.stopped) return
    clearTimeout(this.timer)
    this.timer = setTimeout(() => {
      this.running = this.step().catch(() => 60_000).then(next => {
        this.running = undefined
        if (this.wakePending) {
          this.wakePending = false
          this.retries.clear()
          this.schedule(250)
          return
        }
        this.schedule(next)
      })
    }, delay).unref()
  }
  async stop() {
    this.stopped = true
    this.wakePending = false
    clearTimeout(this.timer)
    this.timer = undefined
    await this.running
    this.retries.clear()
    this.failures.clear()
  }
}

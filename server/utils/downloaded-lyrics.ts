import { getDatabase } from '../database'
import type { YouTubeSong } from '../../shared/types/music'
import { LYRICS_FORMAT, type LyricsSignature } from '../../shared/types/lyrics'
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

// The library has a single writer. TEMP triggers track its changes transactionally, including
// imports and rollbacks, without adding tables to the user's database or changing its version.
function prepareBackfill(db: ReturnType<typeof getDatabase>['$client']) {
  db.transaction(() => {
    db.exec(`
      CREATE TEMP TABLE IF NOT EXISTS lyrics_pending (
        video_id TEXT PRIMARY KEY, due INTEGER NOT NULL DEFAULT 0
      ) WITHOUT ROWID;
      INSERT OR IGNORE INTO lyrics_pending(video_id) SELECT video_id FROM youtube_audio;
    `)
    for (const [table, column] of [['youtube_audio', 'duration'], ['youtube_songs', 'song'], ['lyrics', 'result']] as const) {
      for (const event of ['INSERT', 'UPDATE', 'DELETE']) {
        const row = event === 'DELETE' ? 'OLD' : 'NEW'
        const id = table === 'lyrics' ? `substr(${row}.key, 9)` : `${row}.video_id`
        const guard = table === 'lyrics' ? `WHEN substr(${row}.key, 1, 8) = 'youtube:'` : ''
        db.exec(`CREATE TEMP TRIGGER IF NOT EXISTS queue_lyrics_${table}_${event}
          AFTER ${event === 'UPDATE' ? 'UPDATE OF ' + column : event} ON main.${table} ${guard}
          BEGIN
            INSERT INTO lyrics_pending(video_id) VALUES (${id})
            ON CONFLICT(video_id) DO UPDATE SET due = 0;
          END`)
      }
    }
  })()
  return {
    db,
    pending: db.prepare<[number], { videoId: string; removed: number }>(`
      SELECT p.video_id AS videoId, a.video_id IS NULL AS removed
      FROM temp.lyrics_pending p LEFT JOIN youtube_audio a ON a.video_id = p.video_id
      WHERE p.due <= ?
    `),
    // Never materialize the potentially large lines, words or plain text in the JS heap.
    lookup: db.prepare<[string], { duration: number; song: string; metadata: string | null }>(`
      SELECT a.duration, s.song, json_extract(l.result, '$.signature', '$.status', '$.expiresAt', '$.format') AS metadata
      FROM youtube_audio a JOIN youtube_songs s ON s.video_id = a.video_id
      LEFT JOIN lyrics l ON l.key = 'youtube:' || a.video_id
      WHERE a.video_id = ?
    `),
    done: db.prepare('DELETE FROM temp.lyrics_pending WHERE video_id = ?'),
    defer: db.prepare('UPDATE temp.lyrics_pending SET due = ? WHERE video_id = ?'),
  }
}

export class DownloadedLyricsBackfill {
  private queue?: ReturnType<typeof prepareBackfill>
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
    if (this.queue?.db !== db.$client) this.queue = prepareBackfill(db.$client)
    const queue = this.queue
    // Finish iterating before updating the queue. Bound startup work per event-loop turn.
    const batch: string[] = []
    for (const { videoId, removed } of queue.pending.iterate(now)) {
      if (removed) { this.retries.delete(videoId); this.failures.delete(videoId) }
      if (this.retries.has(videoId)) continue
      batch.push(videoId)
      if (batch.length === 32) break
    }
    let next: { song: YouTubeSong; duration: number } | undefined
    for (const videoId of batch) {
      const row = queue.lookup.get(videoId)
      if (!row) { queue.done.run(videoId); continue }
      const song = JSON.parse(row.song) as YouTubeSong
      if (row.metadata) {
        const [signature, status, expiresAt, format] = JSON.parse(row.metadata) as [LyricsSignature, string, number, number | null]
        if (sameLyricsSignature(signature, lyricsSignature({ source: 'youtube', song }, undefined, row.duration))
          && (status === 'not_found' ? expiresAt > now : format === LYRICS_FORMAT)) {
          if (status === 'not_found') queue.defer.run(expiresAt, videoId)
          else queue.done.run(videoId)
          continue
        }
      }
      next = { song, duration: row.duration }
      break
    }
    if (!next) return batch.length === 32 ? 50 : 60_000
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
    this.queue = undefined
  }
}

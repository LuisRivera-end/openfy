import { spawn } from 'node:child_process'
import type { ChildProcess, SpawnOptions } from 'node:child_process'
import { stat } from 'node:fs/promises'
import { join } from 'node:path'
import { and, asc, eq, gt } from 'drizzle-orm'
import ffmpegPath from 'ffmpeg-static'
import { dataPaths, getDatabase } from '../database'
import { assets, tracks } from '../database/schema'
import { notifyDesktop } from './desktop-events'

export interface Ebur128Summary {
  /** Integrated loudness in LUFS; null when the file is silent (ffmpeg reports -70.0 or -inf). */
  integrated: number | null
  /** True peak in dBTP; null when absent or -inf. */
  truePeak: number | null
}

/** ffmpeg prints «-inf», «inf» or a decimal number. Anything else is not a measurement. */
function level(text: string | undefined): number | null {
  if (!text) return null
  const value = Number(text)
  return Number.isFinite(value) ? value : null
}

/**
 * Reads the final «Summary:» block that the ebur128 filter prints on stderr at the end of the run.
 * Returns null when there is no summary (the run was interrupted or the filter never reached the end).
 * Silence (I: -70.0 LUFS, which is ffmpeg's floor, or -inf) yields `integrated: null`.
 */
export function parseEbur128Summary(stderr: string): Ebur128Summary | null {
  const start = stderr.lastIndexOf('Summary:')
  if (start < 0) return null
  const summary = stderr.slice(start)
  const integrated = /^\s*I:\s*(-?inf|-?\d+(?:\.\d+)?)\s*LUFS/m.exec(summary)
  if (!integrated) return null
  const peak = /True peak:\s*\r?\n\s*Peak:\s*(-?inf|-?\d+(?:\.\d+)?)\s*dBFS/.exec(summary)
  const lufs = level(integrated[1])
  const truePeak = level(peak?.[1])
  return { integrated: lufs === null || lufs <= -70 ? null : lufs, truePeak }
}

const KEEP_STDERR = 16 * 1024
const MIN_TIMEOUT = 10 * 60_000
/** After an unexpected failure the whole pass pauses this long. In memory only: a restart retries at once. */
export const LOUDNESS_RETRY_MS = 10 * 60_000
const FLUSH_EVERY = 25

/** Kill the measurement after max(10 minutes, half the track's duration). Seconds in, milliseconds out. */
export const loudnessTimeout = (durationSeconds: number) =>
  Math.max(MIN_TIMEOUT, Number.isFinite(durationSeconds) && durationSeconds > 0 ? durationSeconds * 500 : 0)

/** Seam for tests: the real process spawner. */
export const scanDependencies = { spawn: spawn as (command: string, args: string[], options: SpawnOptions) => ChildProcess }

let scanProcess: ChildProcess | undefined
let interrupted = false
let retryAfter = 0
let lastAttempted = ''
const measured: string[] = []

export const loudnessScanBusy = () => !!scanProcess
/** Stops the running measurement; the track stays pending and is measured again later. */
export function interruptLoudnessScan() { if (scanProcess) { interrupted = true; scanProcess.kill() } }

/** Milliseconds until the pass may run again after a failure; 0 when it may run now. */
export const loudnessRetryDelay = (now = Date.now()) => Math.max(0, retryAfter - now)
export function resetLoudnessScanState() { retryAfter = 0; lastAttempted = ''; interrupted = false }

/**
 * Next pending track, or undefined while the retry backoff lasts. Ordered by id after the last
 * attempted one (then wrapping around), so a track that keeps being interrupted does not always go first.
 */
export function nextUnscannedLoudness(now = Date.now()) {
  if (loudnessRetryDelay(now) > 0) return undefined
  const db = getDatabase()
  return db.select({ id: tracks.id }).from(tracks).where(and(eq(tracks.loudnessScanned, 0), gt(tracks.id, lastAttempted))).orderBy(asc(tracks.id)).get()
    ?? db.select({ id: tracks.id }).from(tracks).where(eq(tracks.loudnessScanned, 0)).orderBy(asc(tracks.id)).get()
}
/** True when a pending track exists, even during the backoff (used to arm the retry timer). */
export const hasUnscannedLoudness = () => !!getDatabase().select({ id: tracks.id }).from(tracks).where(eq(tracks.loudnessScanned, 0)).get()

type Outcome = { state: 'measured'; summary: Ebur128Summary } | { state: 'interrupted' } | { state: 'failed'; code: string }

function runEbur128(file: string, durationSeconds: number): Promise<Outcome> {
  return new Promise(resolve => {
    interrupted = false
    let timedOut = false, settled = false, spawnError = ''
    const child = scanDependencies.spawn(process.env.OPENFY_FFMPEG || ffmpegPath || 'ffmpeg', [
      '-hide_banner', '-nostats', '-i', file, '-map', '0:a:0', '-vn',
      '-af', 'ebur128=peak=true:framelog=quiet', '-f', 'null', '-',
    ], { windowsHide: true, stdio: ['ignore', 'ignore', 'pipe'] })
    scanProcess = child
    let tail = ''
    // Only the final summary matters. Keep the tail and never expose local paths to clients.
    child.stderr?.on('data', chunk => { tail = (tail + chunk.toString()).slice(-KEEP_STDERR) })
    const timeout = setTimeout(() => { timedOut = true; child.kill() }, loudnessTimeout(durationSeconds)).unref()
    const finish = (outcome: Outcome) => {
      if (settled) return
      settled = true
      clearTimeout(timeout); scanProcess = undefined; resolve(outcome)
    }
    child.on('error', error => { spawnError = String((error as NodeJS.ErrnoException).code || 'SPAWN') })
    // 'close', not 'exit': stderr must be fully drained before the summary is parsed.
    child.on('close', code => {
      if (interrupted) return finish({ state: 'interrupted' })
      if (spawnError) return finish({ state: 'failed', code: spawnError })
      if (timedOut) return finish({ state: 'failed', code: 'TIMEOUT' })
      if (code !== 0) return finish({ state: 'failed', code: `EXIT_${code ?? 'SIGNAL'}` })
      const summary = parseEbur128Summary(tail)
      finish(summary ? { state: 'measured', summary } : { state: 'failed', code: 'NO_SUMMARY' })
    })
  })
}

/**
 * Measures one track's original file. loudness_scanned: 1 measured; 2 only when the answer is final,
 * i.e. the file is silent (clean exit) or the original is missing. An interruption, a spawn error, a
 * timeout or an unexpected exit leaves the row at 0 and, except for interruptions, backs the pass off.
 * `canRun` is re-checked after the file lookup so a playback that started meanwhile is respected.
 */
export async function scanTrackLoudness(id: string, canRun: () => boolean = () => true) {
  const db = getDatabase()
  const track = db.select().from(tracks).where(eq(tracks.id, id)).get()
  if (!track || track.loudnessScanned !== 0) return
  const asset = db.select().from(assets).where(eq(assets.id, track.originalId)).get()
  const file = asset ? join(dataPaths().originals, asset.filename) : undefined
  const present = file ? await stat(file).then(info => info.isFile(), () => false) : false
  if (!canRun()) return
  lastAttempted = id
  if (!file || !present) { settle(id, null); return }
  const outcome = await runEbur128(file, track.metadata.duration)
  if (outcome.state === 'interrupted') { flushMeasured(); return }
  if (outcome.state === 'failed') {
    retryAfter = Date.now() + LOUDNESS_RETRY_MS
    console.warn('[loudness]', JSON.stringify({ stage: 'measure', code: outcome.code }))
    return
  }
  settle(id, outcome.summary)
}

function settle(id: string, summary: Ebur128Summary | null) {
  const db = getDatabase()
  if (summary && summary.integrated !== null) {
    db.update(tracks).set({ loudnessLufs: summary.integrated, truePeakDb: summary.truePeak, loudnessScanned: 1 }).where(eq(tracks.id, id)).run()
  } else {
    db.update(tracks).set({ loudnessLufs: null, truePeakDb: null, loudnessScanned: 2 }).where(eq(tracks.id, id)).run()
  }
  measured.push(id)
  // One notification per batch, not per track: a first scan of a large library would otherwise flood clients.
  if (measured.length >= FLUSH_EVERY || !nextUnscannedLoudness()) flushMeasured()
}

export function flushMeasured() {
  if (measured.length) notifyDesktop('libraryChanged', { trackIds: measured.splice(0) })
}

import { spawn } from 'node:child_process'
import { stat } from 'node:fs/promises'
import { join } from 'node:path'
import { eq } from 'drizzle-orm'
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
const SCAN_TIMEOUT = 10 * 60_000
let scanProcess: ReturnType<typeof spawn> | undefined
let interrupted = false
const measured: string[] = []

export const loudnessScanBusy = () => !!scanProcess
/** Stops the running measurement; the track stays pending and is measured again later. */
export function interruptLoudnessScan() { if (scanProcess) { interrupted = true; scanProcess.kill() } }

export function nextUnscannedLoudness() {
  return getDatabase().select({ id: tracks.id }).from(tracks).where(eq(tracks.loudnessScanned, 0)).get()
}

type Outcome = { state: 'measured'; summary: Ebur128Summary } | { state: 'unmeasurable' } | { state: 'interrupted' }

function runEbur128(file: string): Promise<Outcome> {
  return new Promise(resolve => {
    interrupted = false
    const child = spawn(process.env.OPENFY_FFMPEG || ffmpegPath || 'ffmpeg', [
      '-hide_banner', '-nostats', '-i', file, '-map', '0:a:0', '-vn',
      '-af', 'ebur128=peak=true:framelog=quiet', '-f', 'null', '-',
    ], { windowsHide: true, stdio: ['ignore', 'ignore', 'pipe'] })
    scanProcess = child
    let tail = ''
    // Only the final summary matters. Keep the tail and never expose local paths to clients.
    child.stderr.on('data', chunk => { tail = (tail + chunk.toString()).slice(-KEEP_STDERR) })
    const timeout = setTimeout(() => child.kill(), SCAN_TIMEOUT).unref()
    let settled = false
    const finish = (outcome: Outcome) => {
      if (settled) return
      settled = true
      clearTimeout(timeout); scanProcess = undefined; resolve(outcome)
    }
    child.on('error', () => finish({ state: 'unmeasurable' }))
    child.on('exit', code => {
      if (interrupted) return finish({ state: 'interrupted' })
      const summary = code === 0 ? parseEbur128Summary(tail) : null
      finish(summary ? { state: 'measured', summary } : { state: 'unmeasurable' })
    })
  })
}

/**
 * Measures one track's original file. loudness_scanned: 1 measured, 2 unmeasurable (silence, missing
 * or unreadable file) so it is not retried forever; an interruption leaves it at 0.
 */
export async function scanTrackLoudness(id: string) {
  const db = getDatabase()
  const track = db.select().from(tracks).where(eq(tracks.id, id)).get()
  if (!track || track.loudnessScanned !== 0) return
  const asset = db.select().from(assets).where(eq(assets.id, track.originalId)).get()
  let outcome: Outcome = { state: 'unmeasurable' }
  if (asset) {
    const file = join(dataPaths().originals, asset.filename)
    if (await stat(file).then(info => info.isFile(), () => false)) outcome = await runEbur128(file)
  }
  if (outcome.state === 'interrupted') { flushMeasured(); return }
  if (outcome.state === 'measured' && outcome.summary.integrated !== null) {
    db.update(tracks).set({ loudnessLufs: outcome.summary.integrated, truePeakDb: outcome.summary.truePeak, loudnessScanned: 1 }).where(eq(tracks.id, id)).run()
  } else {
    db.update(tracks).set({ loudnessLufs: null, truePeakDb: null, loudnessScanned: 2 }).where(eq(tracks.id, id)).run()
  }
  measured.push(id)
  // One notification per batch, not per track: a first scan of a large library would otherwise flood clients.
  if (measured.length >= 25 || !nextUnscannedLoudness()) flushMeasured()
}

export function flushMeasured() {
  if (measured.length) notifyDesktop('libraryChanged', { trackIds: measured.splice(0) })
}

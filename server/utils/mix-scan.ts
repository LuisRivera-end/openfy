import { spawn } from 'node:child_process'
import type { ChildProcess, SpawnOptions } from 'node:child_process'
import { stat } from 'node:fs/promises'
import { endianness } from 'node:os'
import { join } from 'node:path'
import { and, asc, eq, gt } from 'drizzle-orm'
import ffmpegPath from 'ffmpeg-static'
import type { TrackMixAnalysis } from '../../shared/types/music'
import { dataPaths, getDatabase } from '../database'
import { assets, tracks } from '../database/schema'
import { notifyDesktop } from './desktop-events'
import { fitSectionGrid } from './mix-grid'

export const MIX_SAMPLE_RATE = 22050
const KEEP_STDERR = 16 * 1024
const MIN_TIMEOUT = 10 * 60_000
/** Maximum decoded PCM buffer (~48 min mono f32 @ 22050 Hz) to bound memory on huge/corrupt streams. */
const MAX_PCM_BYTES = 256 * 1024 * 1024
/** After an unexpected failure the whole pass pauses this long. In memory only: a restart retries at once. */
export const MIX_RETRY_MS = 10 * 60_000
const FLUSH_EVERY = 25

/** Length of the first and last sections whose beat grid is measured. */
const GRID_SECONDS = 45
/** 15 dB under the song's normal level: below this 1 s average, the ending is no longer clearly heard. */
const AUDIBLE_RATIO = 10 ** (-15 / 20)
/** 30 dB under the song's normal level: silence. */
const SILENT_RATIO = 10 ** (-30 / 20)

const MIN_BPM = 65
const MAX_BPM = 185
const TEMPO_PRIOR_CENTER_BPM = 120
const TEMPO_PRIOR_SIGMA_OCTAVES = 0.75
/** Onset autocorrelation energy at lag 0 that saturates the BPM confidence energy gate. */
const BPM_CONFIDENCE_ENERGY_REF = 0.25
/** Chromagram coefficient-of-variation floor/span for tonal contrast gating (rejects flat noise). */
const KEY_CONFIDENCE_CV_FLOOR = 0.05
const KEY_CONFIDENCE_CV_SPAN = 0.35
/** Pearson correlation gap between best and second-best key profile for full margin credit. */
const KEY_CONFIDENCE_MARGIN_SCALE = 0.15

/** Logical analyzer revision bumped when new fields require background re-analysis via SQLite migration. */
export const MIX_ANALYZER_VERSION = 4

const KRUMHANSL_MAJOR = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88] as const
const KRUMHANSL_MINOR = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17] as const

// Pitch classes 0..11 = C, C#, D, Eb, E, F, F#, G, Ab, A, Bb, B
const MAJOR_CAMELOT = ['8B', '3B', '10B', '5B', '12B', '7B', '2B', '9B', '4B', '11B', '6B', '1B'] as const
const MINOR_CAMELOT = ['5A', '12A', '7A', '2A', '9A', '4A', '11A', '6A', '1A', '8A', '3A', '10A'] as const

/** Kill the measurement after max(10 minutes, half the track's duration). Seconds in, milliseconds out. */
export const mixTimeout = (durationSeconds: number) =>
  Math.max(MIN_TIMEOUT, Number.isFinite(durationSeconds) && durationSeconds > 0 ? durationSeconds * 500 : 0)

/** Seam for tests: the real process spawner. */
export const mixScanDependencies = {
  spawn: spawn as (command: string, args: string[], options: SpawnOptions) => ChildProcess,
}

let scanProcess: ChildProcess | undefined
let interrupted = false
let retryAfter = 0
let lastAttempted = ''
const measured: string[] = []

export const mixScanBusy = () => !!scanProcess
/** Stops the running measurement; the track stays pending and is analyzed again later. */
export function interruptMixScan() { if (scanProcess) { interrupted = true; scanProcess.kill() } }

/** Milliseconds until the pass may run again after a failure; 0 when it may run now. */
export const mixRetryDelay = (now = Date.now()) => Math.max(0, retryAfter - now)
export function resetMixScanState() { retryAfter = 0; lastAttempted = ''; interrupted = false }

/**
 * Next pending track, or undefined while the retry backoff lasts. Ordered by id after the last
 * attempted one (then wrapping around), so a track that keeps being interrupted does not always go first.
 */
export function nextUnscannedMix(now = Date.now()) {
  if (mixRetryDelay(now) > 0) return undefined
  const db = getDatabase()
  return db.select({ id: tracks.id }).from(tracks).where(and(eq(tracks.mixScanned, 0), gt(tracks.id, lastAttempted))).orderBy(asc(tracks.id)).get()
    ?? db.select({ id: tracks.id }).from(tracks).where(eq(tracks.mixScanned, 0)).orderBy(asc(tracks.id)).get()
}
/** True when a pending track exists, even during the backoff (used to arm the retry timer). */
export const hasUnscannedMix = () => !!getDatabase().select({ id: tracks.id }).from(tracks).where(eq(tracks.mixScanned, 0)).get()

function clamp(value: number, low: number, high: number) {
  return Math.min(high, Math.max(low, value))
}

function pcmChunksToFloat32(chunks: Buffer[], totalBytes: number): Float32Array {
  const usableBytes = totalBytes - (totalBytes % 4)
  if (usableBytes <= 0) return new Float32Array(0)
  const combined = chunks.length === 1 && chunks[0]!.byteLength >= usableBytes
    ? chunks[0]!.subarray(0, usableBytes)
    : Buffer.concat(chunks, usableBytes)
  if (combined.byteOffset % 4 === 0 && endianness() === 'LE') {
    return new Float32Array(combined.buffer, combined.byteOffset, usableBytes / 4)
  }
  const out = new Float32Array(usableBytes / 4)
  const view = new DataView(combined.buffer, combined.byteOffset, usableBytes)
  for (let i = 0; i < out.length; i++) out[i] = view.getFloat32(i * 4, true)
  return out
}

interface DecodeOptions {
  trackWorkerState?: boolean
  durationSeconds?: number
  signal?: AbortSignal
  /** Bytes for ffmpeg's standard input when `file` is `pipe:0`. */
  input?: Uint8Array
}

type DecodeOutcome =
  | { state: 'measured'; samples: Float32Array }
  | { state: 'interrupted' }
  | { state: 'aborted'; reason: unknown }
  | { state: 'failed'; code: string; detail?: string }

function runMixDecode(file: string, options: DecodeOptions = {}): Promise<DecodeOutcome> {
  return new Promise(resolve => {
    const trackWorker = !!options.trackWorkerState
    const signal = options.signal
    if (signal?.aborted) {
      resolve({ state: 'aborted', reason: signal.reason ?? new DOMException('Aborted', 'AbortError') })
      return
    }
    if (trackWorker) interrupted = false

    let timedOut = false
    let aborted = false
    let capped = false
    let settled = false
    let spawnError = ''
    const child = mixScanDependencies.spawn(process.env.OPENFY_FFMPEG || ffmpegPath || 'ffmpeg', [
      '-hide_banner', '-nostats', '-loglevel', 'error',
      '-i', file, '-map', '0:a:0', '-vn',
      '-ac', '1', '-ar', String(MIX_SAMPLE_RATE), '-f', 'f32le', 'pipe:1',
    ], { windowsHide: true, stdio: [options.input ? 'pipe' : 'ignore', 'pipe', 'pipe'] })
    // ffmpeg may close its input early (EPIPE); its exit code decides the outcome.
    child.stdin?.on('error', () => {}).end(options.input)
    if (trackWorker) scanProcess = child

    const chunks: Buffer[] = []
    let totalBytes = 0
    let tail = ''

    child.stdout?.on('data', (chunk: Buffer) => {
      if (capped) return
      const remaining = MAX_PCM_BYTES - totalBytes
      if (remaining <= 0) {
        capped = true
        child.kill()
        return
      }
      if (chunk.byteLength > remaining) {
        chunks.push(chunk.subarray(0, remaining))
        totalBytes += remaining
        capped = true
        child.kill()
      } else {
        chunks.push(chunk)
        totalBytes += chunk.byteLength
      }
    })
    child.stderr?.on('data', chunk => {
      tail = (tail + chunk.toString()).slice(-KEEP_STDERR)
    })

    const timeout = setTimeout(() => {
      timedOut = true
      child.kill()
    }, mixTimeout(options.durationSeconds ?? 0)).unref()

    const onAbort = () => {
      aborted = true
      child.kill()
    }
    signal?.addEventListener('abort', onAbort, { once: true })

    const finish = (outcome: DecodeOutcome) => {
      if (settled) return
      settled = true
      clearTimeout(timeout)
      signal?.removeEventListener('abort', onAbort)
      if (trackWorker && scanProcess === child) scanProcess = undefined
      resolve(outcome)
    }

    child.on('error', error => {
      spawnError = String((error as NodeJS.ErrnoException).code || 'SPAWN')
    })

    child.on('close', code => {
      if (aborted) return finish({ state: 'aborted', reason: signal?.reason ?? new DOMException('Aborted', 'AbortError') })
      if (trackWorker && interrupted) return finish({ state: 'interrupted' })
      if (spawnError) return finish({ state: 'failed', code: spawnError })
      if (timedOut) return finish({ state: 'failed', code: 'TIMEOUT' })
      if (code !== 0 && !capped) return finish({ state: 'failed', code: `EXIT_${code ?? 'SIGNAL'}`, detail: tail.trim() || undefined })
      finish({ state: 'measured', samples: pcmChunksToFloat32(chunks, totalBytes) })
    })
  })
}

/** In-place iterative radix-2 Cooley-Tukey FFT. */
function fftInPlace(re: Float64Array, im: Float64Array, cosTable: Float64Array, sinTable: Float64Array) {
  const n = re.length
  for (let i = 1, j = 0; i < n; i++) {
    let bit = n >> 1
    for (; j & bit; bit >>= 1) j ^= bit
    j ^= bit
    if (i < j) {
      let tmp = re[i]!; re[i] = re[j]!; re[j] = tmp
      tmp = im[i]!; im[i] = im[j]!; im[j] = tmp
    }
  }
  for (let len = 2; len <= n; len <<= 1) {
    const half = len >> 1
    const step = n / len
    for (let i = 0; i < n; i += len) {
      for (let j = 0; j < half; j++) {
        const tw = j * step
        const wr = cosTable[tw]!
        const wi = sinTable[tw]!
        const uRe = re[i + j]!
        const uIm = im[i + j]!
        const vRe = re[i + j + half]! * wr - im[i + j + half]! * wi
        const vIm = re[i + j + half]! * wi + im[i + j + half]! * wr
        re[i + j] = uRe + vRe
        im[i + j] = uIm + vIm
        re[i + j + half] = uRe - vRe
        im[i + j + half] = uIm - vIm
      }
    }
  }
}

function analyzeIntroOutro(samples: Float32Array, sampleRate: number) {
  const durationMs = (samples.length / sampleRate) * 1000
  const winSamples = Math.max(1, Math.round(sampleRate * 0.05))
  const numWindows = Math.ceil(samples.length / winSamples)
  const windowRms = new Float64Array(numWindows)

  for (let w = 0; w < numWindows; w++) {
    const start = w * winSamples
    const end = Math.min(samples.length, start + winSamples)
    let sumSq = 0
    for (let i = start; i < end; i++) {
      const s = samples[i]!
      const safe = Number.isFinite(s) ? s : 0
      sumSq += safe * safe
    }
    windowRms[w] = Math.sqrt(sumSq / Math.max(1, end - start))
  }

  const active: number[] = []
  for (let w = 0; w < numWindows; w++) {
    if (windowRms[w]! > 1e-4) active.push(windowRms[w]!)
  }
  if (!active.length) {
    for (let w = 0; w < numWindows; w++) {
      if (windowRms[w]! > 0) active.push(windowRms[w]!)
    }
  }
  active.sort((a, b) => a - b)
  const medianRms = active.length
    ? (active.length % 2 === 1
      ? active[active.length >> 1]!
      : 0.5 * (active[(active.length >> 1) - 1]! + active[active.length >> 1]!))
    : 0

  const threshold = Math.max(1e-3, medianRms * 0.15)
  let firstActive = -1
  for (let w = 0; w < numWindows; w++) {
    if (windowRms[w]! >= threshold) {
      firstActive = w
      break
    }
  }
  let lastActive = -1
  for (let w = numWindows - 1; w >= 0; w--) {
    if (windowRms[w]! >= threshold) {
      lastActive = w
      break
    }
  }

  let introEndMs: number | undefined
  if (firstActive > 0) {
    const startMs = Math.round(((firstActive * winSamples) / sampleRate) * 1000)
    const capped = Math.round(Math.min(startMs, durationMs * 0.25))
    if (capped > 0) introEndMs = capped
  }

  let outroStartMs: number | undefined
  if (lastActive >= 0) {
    const endSample = Math.min(samples.length, (lastActive + 1) * winSamples)
    const endMs = Math.round((endSample / sampleRate) * 1000)
    if (endMs < durationMs - 1000 && endMs >= durationMs * 0.65) {
      outroStartMs = endMs
    }
  }

  // Smoothed 1-second moving-average RMS (20 x 50 ms windows) for energy-contour analysis.
  const smoothRms = new Float64Array(numWindows)
  if (numWindows > 0) {
    const prefix = new Float64Array(numWindows + 1)
    for (let w = 0; w < numWindows; w++) prefix[w + 1] = prefix[w]! + windowRms[w]!
    for (let w = 0; w < numWindows; w++) {
      const lo = Math.max(0, w - 9)
      const hi = Math.min(numWindows - 1, w + 10)
      smoothRms[w] = (prefix[hi + 1]! - prefix[lo]!) / (hi - lo + 1)
    }
  }

  const bodyStartWin = Math.floor(numWindows * 0.15)
  const bodyEndWin = Math.ceil(numWindows * 0.85)
  const bodyActive: number[] = []
  for (let w = bodyStartWin; w < bodyEndWin; w++) {
    const v = smoothRms[w]!
    if (v > 1e-4) bodyActive.push(v)
  }
  let bodyRms = medianRms
  if (bodyActive.length > 0) {
    bodyActive.sort((a, b) => a - b)
    const idx = Math.min(bodyActive.length - 1, Math.floor(bodyActive.length * 0.7))
    bodyRms = bodyActive[idx]!
  }

  const energyThreshold = bodyRms * 0.72
  const totalMs = Math.max(0, Math.round(durationMs))
  const introFloorMs = introEndMs ?? 0
  const introMaxMs = Math.min(durationMs * 0.3, introFloorMs + 25_000)
  const introStartWin = Math.max(0, firstActive)
  const introEndWin = Math.min(numWindows - 1, Math.floor(((introMaxMs / 1000) * sampleRate) / winSamples))

  let introPeakWin = -1
  let bestIntroWin = introStartWin
  let bestIntroRms = -1
  let streak = 0
  for (let w = introStartWin; w <= introEndWin; w++) {
    const val = smoothRms[w]!
    if (val > bestIntroRms) {
      bestIntroRms = val
      bestIntroWin = w
    }
    if (val >= energyThreshold) {
      streak++
      if (streak >= 3) {
        introPeakWin = w - 2
        break
      }
    } else {
      streak = 0
    }
  }
  if (introPeakWin < 0) introPeakWin = bestIntroWin
  const rawIntroPeakMs = Math.round(((introPeakWin * winSamples) / sampleRate) * 1000)
  const introPeakMs = Math.max(introFloorMs, Math.min(Math.max(introFloorMs, totalMs), rawIntroPeakMs))

  const outroEndMs = outroStartMs ?? totalMs
  const outroMinMs = Math.max(durationMs * 0.6, outroEndMs - 25_000)
  const outroScanEndWin = lastActive >= 0
    ? Math.min(lastActive, numWindows - 1, Math.floor(((outroEndMs / 1000) * sampleRate) / winSamples))
    : -1
  const outroScanStartWin = Math.max(0, Math.ceil(((outroMinMs / 1000) * sampleRate) / winSamples))

  let outroFadeWin = -1
  streak = 0
  for (let w = outroScanEndWin; w >= outroScanStartWin; w--) {
    if (smoothRms[w]! >= energyThreshold) {
      streak++
      if (streak >= 3) {
        outroFadeWin = w + 2
        break
      }
    } else {
      streak = 0
    }
  }
  let audibleWin = Math.min(lastActive, numWindows - 1)
  while (audibleWin >= 0 && smoothRms[audibleWin]! < bodyRms * AUDIBLE_RATIO) audibleWin--
  ;({ fadeWin: outroFadeWin, audibleWin } = followEnding(smoothRms, outroFadeWin >= 0 ? outroFadeWin + 1 : outroScanStartWin, outroFadeWin, audibleWin, bodyRms))
  const rawOutroFadeMs = outroFadeWin >= 0
    ? Math.round((Math.min(samples.length, (outroFadeWin + 1) * winSamples) / sampleRate) * 1000)
    : (outroScanEndWin >= outroScanStartWin && smoothRms[outroScanStartWin]! < energyThreshold
        ? Math.round(outroMinMs)
        : outroEndMs)
  const outroFadeStartMs = Math.max(0, Math.min(outroEndMs, rawOutroFadeMs))
  const audibleEndMs = audibleEnd(Math.round((Math.min(samples.length, (audibleWin + 1) * winSamples) / sampleRate) * 1000), outroFadeStartMs, outroEndMs, durationMs)

  return { windowRms, winSamples, introEndMs, introPeakMs, outroFadeStartMs, outroStartMs, audibleEndMs, activeEndMs: outroEndMs }
}

/**
 * Follows the ending from the last moment at full level. A dip that comes back is not a fade: the fade starts after
 * the music rises 6 dB for the last time to at least half its level. A quiet remainder after 3 s of silence is not
 * part of the ending. `from` is where to start looking and `fadeWin` the fade found so far (-1 when there is none).
 */
function followEnding(smooth: Float64Array, from: number, fadeWin: number, audibleWin: number, bodyRms: number) {
  let low = Number.POSITIVE_INFINITY, peak = Number.POSITIVE_INFINITY, silent = 0, gapWin = -1
  for (let w = Math.max(0, from); w <= audibleWin; w++) {
    const value = smooth[w]!
    if (value >= low * 2 && value >= bodyRms * 0.5) { fadeWin = w; peak = low = value; gapWin = -1 }
    else if (value >= peak * 0.72) { fadeWin = w; peak = Math.max(peak, value) }
    low = Math.min(low, value)
    silent = value < bodyRms * SILENT_RATIO ? silent + 1 : 0
    if (silent === 60 && gapWin < 0) gapWin = w - 60
  }
  if (gapWin >= 0) {
    audibleWin = gapWin
    while (audibleWin >= 0 && smooth[audibleWin]! < bodyRms * AUDIBLE_RATIO) audibleWin--
  }
  return { fadeWin, audibleWin }
}

/** Keeps the audible end between the start of the fade and the end of the sound; none when it is implausibly early. */
function audibleEnd(rawMs: number, fadeStartMs: number, outroEndMs: number, durationMs: number): number | undefined {
  const endMs = clamp(rawMs, Math.min(fadeStartMs, outroEndMs), outroEndMs)
  return endMs >= durationMs * 0.6 ? endMs : undefined
}

/** Beat grids of the first and last sections. `lead` and `end` are the sounding limits, in samples of each buffer. */
function sectionGrids(
  head: Float32Array, lead: number, tail: Float32Array, end: number, tailStartSec: number, sampleRate: number,
): Pick<TrackMixAnalysis, 'introBpm' | 'introDownbeatMs' | 'introGridConfidence' | 'outroBpm' | 'outroDownbeatMs' | 'outroGridConfidence'> {
  const length = Math.round(GRID_SECONDS * sampleRate)
  const measure = (samples: Float32Array, from: number, offsetSec: number, edge: 'start' | 'end') => {
    // Its own tempo: a song may start and end at different ones.
    const { bpm } = detectTempoAndOffset(samples, 0, samples.length, computeBufferRms(samples), sampleRate)
    const grid = fitSectionGrid(samples, sampleRate, bpm, edge)
    return grid && { ...grid, downbeatMs: Math.round((offsetSec + from / sampleRate + grid.downbeatSec) * 1000) }
  }
  const introFrom = clamp(lead, 0, head.length), outroTo = clamp(end, 0, tail.length), outroFrom = Math.max(0, outroTo - length)
  const intro = measure(head.subarray(introFrom, introFrom + length), introFrom, 0, 'start')
  const outro = measure(tail.subarray(outroFrom, outroTo), outroFrom, tailStartSec, 'end')
  return {
    ...(intro ? { introBpm: intro.bpm, introDownbeatMs: intro.downbeatMs, introGridConfidence: intro.confidence } : {}),
    ...(outro ? { outroBpm: outro.bpm, outroDownbeatMs: outro.downbeatMs, outroGridConfidence: outro.confidence } : {}),
  }
}

function selectCentralSegment(samples: Float32Array, sampleRate: number, windowRms: Float64Array, winSamples: number) {
  const maxSegSamples = Math.round(sampleRate * 120)
  let segStart = samples.length > maxSegSamples ? Math.floor((samples.length - maxSegSamples) / 2) : 0
  const segLen = Math.min(samples.length, maxSegSamples)

  const computeSegRms = (start: number) => {
    let sumSq = 0
    for (let i = start; i < start + segLen; i++) {
      const s = samples[i]!
      const safe = Number.isFinite(s) ? s : 0
      sumSq += safe * safe
    }
    return Math.sqrt(sumSq / Math.max(1, segLen))
  }

  let segRms = computeSegRms(segStart)
  // If the exact center of a long track happens to be silent, center the 120s window on active audio.
  if (segRms < 1e-4 && samples.length > segLen) {
    let firstWin = -1
    let lastWin = -1
    for (let w = 0; w < windowRms.length; w++) {
      if (windowRms[w]! >= 1e-4) {
        if (firstWin < 0) firstWin = w
        lastWin = w
      }
    }
    if (firstWin >= 0) {
      const midSample = Math.round(((firstWin + lastWin + 1) * 0.5) * winSamples)
      segStart = clamp(midSample - (segLen >> 1), 0, samples.length - segLen)
      segRms = computeSegRms(segStart)
    }
  }

  return { segStart, segLen, segRms: Math.max(segRms, 1e-12) }
}

function detectTempoAndOffset(
  samples: Float32Array,
  segStart: number,
  segLen: number,
  segRms: number,
  sampleRate: number,
  baseTimeOffsetMs = 0,
): { bpm: number; beatOffsetMs: number; bpmConfidence: number } {
  const pow = Math.max(0, Math.round(Math.log2(Math.max(1, sampleRate / MIX_SAMPLE_RATE))))
  const fftSize = 1024 << Math.max(0, pow) // 1024 @ 22050 Hz, 2048 @ 44100/48000 Hz
  const hopSize = fftSize >> 2 // 256 @ 22050 Hz
  if (segLen < fftSize + hopSize * 4) return { bpm: 120, beatOffsetMs: 0, bpmConfidence: 0 }

  const fps = sampleRate / hopSize
  const numFrames = Math.floor((segLen - fftSize) / hopSize) + 1
  if (numFrames < 16) return { bpm: 120, beatOffsetMs: 0, bpmConfidence: 0 }

  const hann = new Float64Array(fftSize)
  for (let i = 0; i < fftSize; i++) hann[i] = 0.5 * (1 - Math.cos((2 * Math.PI * i) / (fftSize - 1)))

  const cosTable = new Float64Array(fftSize >> 1)
  const sinTable = new Float64Array(fftSize >> 1)
  for (let k = 0; k < (fftSize >> 1); k++) {
    const angle = (2 * Math.PI * k) / fftSize
    cosTable[k] = Math.cos(angle)
    sinTable[k] = -Math.sin(angle)
  }

  const bandEdgesHz = [30, 120, 280, 650, 1600, 4000, 10000]
  const nyquistBin = fftSize >> 1
  const bandRanges: [number, number][] = []
  for (let b = 0; b < bandEdgesHz.length - 1; b++) {
    const lo = clamp(Math.floor((bandEdgesHz[b]! * fftSize) / sampleRate), 1, nyquistBin)
    const hi = clamp(Math.ceil((bandEdgesHz[b + 1]! * fftSize) / sampleRate), lo, nyquistBin)
    if (lo <= hi && (bandEdgesHz[b]! < sampleRate * 0.49)) bandRanges.push([lo, hi])
  }
  if (!bandRanges.length) bandRanges.push([1, nyquistBin])

  const numBands = bandRanges.length
  const prevLog = new Float64Array(numBands)
  const rawFlux = new Float64Array(numFrames)
  const re = new Float64Array(fftSize)
  const im = new Float64Array(fftSize)
  const invRms = 1 / segRms

  for (let frame = 0; frame < numFrames; frame++) {
    const offset = segStart + frame * hopSize
    for (let i = 0; i < fftSize; i++) {
      const s = samples[offset + i]!
      re[i] = (Number.isFinite(s) ? s : 0) * invRms * hann[i]!
      im[i] = 0
    }
    fftInPlace(re, im, cosTable, sinTable)

    let flux = 0
    for (let b = 0; b < numBands; b++) {
      const [lo, hi] = bandRanges[b]!
      let energy = 0
      for (let k = lo; k <= hi; k++) {
        const rk = re[k]!
        const ik = im[k]!
        energy += rk * rk + ik * ik
      }
      const binCount = hi - lo + 1
      const avgPower = energy / (binCount * fftSize)
      const logVal = Math.log1p(1000 * Math.sqrt(avgPower))
      if (frame > 0) {
        const diff = logVal - prevLog[b]!
        if (diff > 0) flux += diff
      }
      prevLog[b] = logVal
    }
    rawFlux[frame] = flux
  }

  // Subtract local moving average (~0.5 s window) to isolate rhythmic onsets above steady floor.
  const halfWin = Math.max(2, Math.round(0.25 * fps))
  const prefix = new Float64Array(numFrames + 1)
  for (let t = 0; t < numFrames; t++) prefix[t + 1] = prefix[t]! + rawFlux[t]!
  const onset = new Float64Array(numFrames)
  let acf0Sum = 0
  for (let t = 0; t < numFrames; t++) {
    const lo = Math.max(0, t - halfWin)
    const hi = Math.min(numFrames - 1, t + halfWin)
    const mean = (prefix[hi + 1]! - prefix[lo]!) / (hi - lo + 1)
    const val = rawFlux[t]! - mean
    const pos = val > 0 ? val : 0
    onset[t] = pos
    acf0Sum += pos * pos
  }
  const acf0 = acf0Sum / numFrames

  const lagMin = Math.max(2, Math.floor((60 * fps) / MAX_BPM))
  const lagMax = Math.min(Math.floor(numFrames / 2) - 1, Math.ceil((60 * fps) / MIN_BPM))
  if (lagMax <= lagMin + 2) return { bpm: 120, beatOffsetMs: 0, bpmConfidence: 0 }

  const acf = new Float64Array(lagMax + 2)
  let maxAcf = 0
  let sumAcf = 0
  let countAcf = 0
  for (let l = Math.max(1, lagMin - 1); l <= lagMax + 1; l++) {
    const count = numFrames - l
    if (count <= 0) continue
    let sum = 0
    for (let t = l; t < numFrames; t++) sum += onset[t]! * onset[t - l]!
    const val = sum / count
    acf[l] = val
    if (l >= lagMin && l <= lagMax) {
      if (val > maxAcf) maxAcf = val
      sumAcf += val
      countAcf++
    }
  }
  if (!Number.isFinite(maxAcf) || maxAcf <= 1e-12) return { bpm: 120, beatOffsetMs: 0, bpmConfidence: 0 }
  const meanAcf = countAcf > 0 ? sumAcf / countAcf : 0

  let bestLag = lagMin
  let bestScore = -1
  for (let l = lagMin; l <= lagMax; l++) {
    const candidateBpm = (60 * fps) / l
    const logDist = Math.log2(candidateBpm / TEMPO_PRIOR_CENTER_BPM) / TEMPO_PRIOR_SIGMA_OCTAVES
    const prior = Math.exp(-0.5 * logDist * logDist)
    const score = acf[l]! * prior
    if (score > bestScore) {
      bestScore = score
      bestLag = l
    }
  }

  // Nudge to nearest raw ACF local maximum within +-1 before parabolic interpolation.
  let peakLag = bestLag
  if (peakLag > lagMin && acf[peakLag - 1]! > acf[peakLag]! && acf[peakLag - 1]! >= acf[peakLag + 1]!) {
    peakLag -= 1
  } else if (peakLag < lagMax && acf[peakLag + 1]! > acf[peakLag]! && acf[peakLag + 1]! >= acf[peakLag - 1]!) {
    peakLag += 1
  }

  const peakAcf = acf[peakLag]!
  const periodicity = clamp((peakAcf - meanAcf) / (acf0 + 1e-12), 0, 1)
  const energyFactor = clamp(acf0 / BPM_CONFIDENCE_ENERGY_REF, 0, 1)
  const rawBpmConfidence = clamp(periodicity * energyFactor, 0, 1)
  const bpmConfidence = Math.round(rawBpmConfidence * 1000) / 1000

  let refinedLag = peakLag
  if (peakLag > 1 && peakLag <= lagMax) {
    const y0 = acf[peakLag - 1]!
    const y1 = acf[peakLag]!
    const y2 = acf[peakLag + 1]!
    const denom = y0 - 2 * y1 + y2
    if (denom < -1e-12) {
      refinedLag += clamp((0.5 * (y0 - y2)) / denom, -0.5, 0.5)
    }
  }

  // Refine sub-frame tempo resolution via 4-beat autocorrelation when the peak is strong and unambiguous.
  const target4 = Math.round(refinedLag * 4)
  if (target4 >= 8 && target4 + 5 < numFrames && numFrames > target4 * 2) {
    const lo4 = Math.max(2, target4 - 4)
    const hi4 = Math.min(numFrames - 2, target4 + 4)
    const acf4 = new Float64Array(hi4 - lo4 + 3)
    let bestIdx4 = -1
    let bestVal4 = -1
    for (let l4 = lo4 - 1; l4 <= hi4 + 1; l4++) {
      const count = numFrames - l4
      let sum = 0
      for (let t = l4; t < numFrames; t++) sum += onset[t]! * onset[t - l4]!
      const val = count > 0 ? sum / count : 0
      acf4[l4 - (lo4 - 1)] = val
      if (l4 >= lo4 && l4 <= hi4 && val > bestVal4) {
        bestVal4 = val
        bestIdx4 = l4
      }
    }
    if (bestIdx4 > 0 && bestVal4 >= acf[peakLag]! * 0.35) {
      const i = bestIdx4 - (lo4 - 1)
      const y0 = acf4[i - 1]!
      const y1 = acf4[i]!
      const y2 = acf4[i + 1]!
      const denom = y0 - 2 * y1 + y2
      let refined4 = bestIdx4
      if (denom < -1e-12) refined4 += clamp((0.5 * (y0 - y2)) / denom, -0.5, 0.5)
      const candLag = refined4 / 4
      if (Math.abs(candLag - refinedLag) <= 1.0) refinedLag = candLag
    }
  }

  const rawBpm = clamp((60 * fps) / refinedLag, MIN_BPM, MAX_BPM)
  const bpm = Math.round(rawBpm * 10) / 10
  const beatPeriodMs = 60_000 / bpm

  // Beat-comb phase alignment across up to 24 s of the onset envelope (minimizes residual tempo drift).
  const exactPeriodFrames = (60 * fps) / rawBpm
  const numBins = Math.max(16, Math.round(exactPeriodFrames * 4))
  const phaseHist = new Float64Array(numBins)
  const limitFrames = Math.min(numFrames, Math.round(24 * fps))
  for (let t = 0; t < limitFrames; t++) {
    const val = onset[t]!
    if (val <= 0) continue
    const phase = ((t % exactPeriodFrames) / exactPeriodFrames) * numBins
    const b0 = Math.floor(phase) % numBins
    const b1 = (b0 + 1) % numBins
    const frac = phase - Math.floor(phase)
    phaseHist[b0]! += val * (1 - frac)
    phaseHist[b1]! += val * frac
  }

  const smoothRadius = Math.max(1, Math.round(numBins * 0.03))
  const smoothed = new Float64Array(numBins)
  let bestBin = 0
  let bestBinVal = -1
  for (let b = 0; b < numBins; b++) {
    let acc = 0
    for (let d = -smoothRadius; d <= smoothRadius; d++) {
      const idx = (b + d + numBins) % numBins
      const weight = 1 - Math.abs(d) / (smoothRadius + 1)
      acc += phaseHist[idx]! * weight
    }
    smoothed[b] = acc
    if (acc > bestBinVal) {
      bestBinVal = acc
      bestBin = b
    }
  }

  let refinedBin = bestBin
  if (bestBinVal > 0) {
    const y0 = smoothed[(bestBin - 1 + numBins) % numBins]!
    const y1 = smoothed[bestBin]!
    const y2 = smoothed[(bestBin + 1) % numBins]!
    const denom = y0 - 2 * y1 + y2
    if (denom < -1e-12) {
      refinedBin += clamp((0.5 * (y0 - y2)) / denom, -0.5, 0.5)
    }
  }

  const localPhaseFrames = (((refinedBin % numBins) + numBins) % numBins) * (exactPeriodFrames / numBins)
  const localOffsetMs = ((localPhaseFrames * hopSize + fftSize * 0.4) / sampleRate) * 1000
  const segStartMs = baseTimeOffsetMs + (segStart / sampleRate) * 1000
  let beatOffsetMs = Math.round((((segStartMs + localOffsetMs) % beatPeriodMs) + beatPeriodMs) % beatPeriodMs)
  if (beatOffsetMs >= beatPeriodMs) beatOffsetMs = 0

  const validBpm = Number.isFinite(bpm)
  return {
    bpm: validBpm ? bpm : 120,
    beatOffsetMs: Number.isFinite(beatOffsetMs) ? beatOffsetMs : 0,
    bpmConfidence: validBpm && Number.isFinite(bpmConfidence) ? bpmConfidence : 0,
  }
}

function pearsonCorrelation(chroma: Float64Array, tonic: number, profile: readonly number[]): number {
  let meanX = 0
  let meanY = 0
  for (let i = 0; i < 12; i++) {
    meanX += chroma[(tonic + i) % 12]!
    meanY += profile[i]!
  }
  meanX /= 12
  meanY /= 12

  let num = 0
  let denX = 0
  let denY = 0
  for (let i = 0; i < 12; i++) {
    const dx = chroma[(tonic + i) % 12]! - meanX
    const dy = profile[i]! - meanY
    num += dx * dy
    denX += dx * dx
    denY += dy * dy
  }
  const den = Math.sqrt(denX * denY)
  return den > 1e-12 ? num / den : 0
}

function detectCamelotKey(
  samples: Float32Array,
  segStart: number,
  segLen: number,
  sampleRate: number,
): { camelot: string; keyConfidence: number } {
  const chromaWin = Math.min(segLen, Math.max(1024, Math.round(sampleRate * 0.25)))
  const maxFrames = 140
  const maxStartOffset = Math.max(0, segLen - chromaWin)
  const frameCount = maxStartOffset === 0 ? 1 : Math.min(maxFrames, Math.floor(maxStartOffset / Math.max(1, chromaWin >> 1)) + 1)

  const hann = new Float64Array(chromaWin)
  for (let i = 0; i < chromaWin; i++) hann[i] = 0.5 * (1 - Math.cos((2 * Math.PI * i) / (chromaWin - 1)))

  const notes: { coeff: number; pitchClass: number }[] = []
  for (let midi = 36; midi <= 83; midi++) {
    const freq = 440 * Math.pow(2, (midi - 69) / 12)
    if (freq >= sampleRate * 0.45) continue
    const omega = (2 * Math.PI * freq) / sampleRate
    notes.push({ coeff: 2 * Math.cos(omega), pitchClass: midi % 12 })
  }

  const frameBuf = new Float64Array(chromaWin)
  const frameChroma = new Float64Array(12)
  const totalChroma = new Float64Array(12)

  for (let f = 0; f < frameCount; f++) {
    const relOffset = frameCount <= 1 ? 0 : Math.round((f * maxStartOffset) / (frameCount - 1))
    const absOffset = segStart + relOffset

    let sumSq = 0
    for (let i = 0; i < chromaWin; i++) {
      const s = samples[absOffset + i]!
      const safe = Number.isFinite(s) ? s : 0
      sumSq += safe * safe
      frameBuf[i] = safe * hann[i]!
    }
    if (Math.sqrt(sumSq / chromaWin) < 1e-4) continue

    frameChroma.fill(0)
    for (let n = 0; n < notes.length; n++) {
      const { coeff, pitchClass } = notes[n]!
      let s0 = 0
      let s1 = 0
      let s2 = 0
      for (let i = 0; i < chromaWin; i++) {
        s0 = frameBuf[i]! + coeff * s1 - s2
        s2 = s1
        s1 = s0
      }
      const power = s1 * s1 + s2 * s2 - coeff * s1 * s2
      frameChroma[pitchClass]! += Math.sqrt(power > 0 ? power : 0)
    }

    let normSq = 0
    for (let c = 0; c < 12; c++) normSq += frameChroma[c]! * frameChroma[c]!
    const norm = Math.sqrt(normSq)
    if (norm > 1e-12) {
      for (let c = 0; c < 12; c++) totalChroma[c]! += frameChroma[c]! / norm
    }
  }

  let totalNormSq = 0
  for (let c = 0; c < 12; c++) totalNormSq += totalChroma[c]! * totalChroma[c]!
  if (totalNormSq <= 1e-12) return { camelot: '8B', keyConfidence: 0 }

  let meanChroma = 0
  for (let c = 0; c < 12; c++) meanChroma += totalChroma[c]!
  meanChroma /= 12
  let varChroma = 0
  for (let c = 0; c < 12; c++) {
    const d = totalChroma[c]! - meanChroma
    varChroma += d * d
  }
  const chromaCv = Math.sqrt(varChroma / 12) / (meanChroma + 1e-12)

  let bestTonic = 0
  let bestMode: 'major' | 'minor' = 'major'
  let bestCorr = -Infinity
  let secondCorr = -Infinity
  for (let tonic = 0; tonic < 12; tonic++) {
    const majorCorr = pearsonCorrelation(totalChroma, tonic, KRUMHANSL_MAJOR)
    if (majorCorr > bestCorr) {
      secondCorr = bestCorr
      bestCorr = majorCorr
      bestTonic = tonic
      bestMode = 'major'
    } else if (majorCorr > secondCorr) {
      secondCorr = majorCorr
    }
    const minorCorr = pearsonCorrelation(totalChroma, tonic, KRUMHANSL_MINOR)
    if (minorCorr > bestCorr) {
      secondCorr = bestCorr
      bestCorr = minorCorr
      bestTonic = tonic
      bestMode = 'minor'
    } else if (minorCorr > secondCorr) {
      secondCorr = minorCorr
    }
  }

  const tonalContrast = clamp((chromaCv - KEY_CONFIDENCE_CV_FLOOR) / KEY_CONFIDENCE_CV_SPAN, 0, 1)
  const margin = Number.isFinite(bestCorr) && Number.isFinite(secondCorr)
    ? clamp((bestCorr - secondCorr) / KEY_CONFIDENCE_MARGIN_SCALE, 0, 1)
    : 0
  const rawKeyConfidence = Number.isFinite(bestCorr)
    ? clamp(Math.max(0, bestCorr) * tonalContrast * (0.4 + 0.6 * margin), 0, 1)
    : 0
  const keyConfidence = Math.round(rawKeyConfidence * 1000) / 1000

  return {
    camelot: bestMode === 'major' ? MAJOR_CAMELOT[bestTonic]! : MINOR_CAMELOT[bestTonic]!,
    keyConfidence: Number.isFinite(keyConfidence) ? keyConfidence : 0,
  }
}

/**
 * Pure DSP analyzer computing tempo (BPM), beat grid offset, Camelot harmonic key, and intro/outro
 * energy boundaries from mono PCM float samples. Returns `null` for empty, < 2 s, or near-silent audio.
 */
export function analyzePcmForMix(samples: Float32Array, sampleRate: number, now = Date.now()): TrackMixAnalysis | null {
  if (!Number.isFinite(sampleRate) || sampleRate <= 0) return null
  if (!samples || samples.length < sampleRate * 2) return null

  let sumSq = 0
  for (let i = 0; i < samples.length; i++) {
    const s = samples[i]!
    const safe = Number.isFinite(s) ? s : 0
    sumSq += safe * safe
  }
  const rms = Math.sqrt(sumSq / samples.length)
  if (!Number.isFinite(rms) || rms < 1e-4) return null

  const { windowRms, winSamples, introEndMs, introPeakMs, outroFadeStartMs, outroStartMs, audibleEndMs, activeEndMs } = analyzeIntroOutro(samples, sampleRate)
  const { segStart, segLen, segRms } = selectCentralSegment(samples, sampleRate, windowRms, winSamples)
  const { bpm, beatOffsetMs, bpmConfidence } = detectTempoAndOffset(samples, segStart, segLen, segRms, sampleRate)
  const { camelot, keyConfidence } = detectCamelotKey(samples, segStart, segLen, sampleRate)
  const perMs = sampleRate / 1000
  const grids = sectionGrids(samples, Math.round((introEndMs ?? 0) * perMs), samples, Math.round(activeEndMs * perMs), 0, sampleRate)

  return {
    bpm,
    beatOffsetMs,
    camelot,
    bpmConfidence,
    keyConfidence,
    ...(introEndMs !== undefined ? { introEndMs } : {}),
    introPeakMs,
    outroFadeStartMs,
    ...(outroStartMs !== undefined ? { outroStartMs } : {}),
    ...(audibleEndMs !== undefined ? { audibleEndMs } : {}),
    ...grids,
    analyzedAt: now,
  }
}

/** Strips outro boundaries when decoding hit a cap and the true tail was not analyzed. */
export function finalizeMixAnalysis(analysis: TrackMixAnalysis | null, capped: boolean): TrackMixAnalysis | null {
  if (!analysis || !capped) return analysis
  const {
    outroStartMs: _start, outroFadeStartMs: _fade, audibleEndMs: _audible,
    outroBpm: _bpm, outroDownbeatMs: _downbeat, outroGridConfidence: _confidence, ...rest
  } = analysis
  return rest
}

function computeBufferRms(samples: Float32Array) {
  if (!samples.length) return 0
  let sumSq = 0
  for (let i = 0; i < samples.length; i++) {
    const s = samples[i]!
    if (Number.isFinite(s)) sumSq += s * s
  }
  return Math.sqrt(sumSq / samples.length)
}

function computeWindowRms(samples: Float32Array, winSamples: number) {
  const windows = new Float64Array(Math.ceil(samples.length / winSamples))
  for (let w = 0; w < windows.length; w++) {
    const start = w * winSamples
    windows[w] = computeBufferRms(samples.subarray(start, Math.min(samples.length, start + winSamples)))
  }
  return windows
}

/** 1-second moving average (20 x 50 ms windows). */
function computeSmoothedRms(windows: Float64Array) {
  const prefix = new Float64Array(windows.length + 1)
  for (let w = 0; w < windows.length; w++) prefix[w + 1] = prefix[w]! + windows[w]!
  return windows.map((_, w) => {
    const lo = Math.max(0, w - 9), hi = Math.min(windows.length - 1, w + 10)
    return (prefix[hi + 1]! - prefix[lo]!) / (hi - lo + 1)
  })
}

/**
 * Analyzes the first ~45 s and the last ~45 s (from `tailStartSec`) of a stream without its middle.
 * Port of `MixScan.analyzeHeadAndTailForMix` (iOS); Android has the same function.
 */
export function analyzeHeadAndTailForMix(
  head: Float32Array, tail: Float32Array, tailStartSec: number, totalDurationSec: number, sampleRate = MIX_SAMPLE_RATE, now = Date.now(),
): TrackMixAnalysis | null {
  if (!Number.isFinite(sampleRate) || sampleRate <= 0) return null
  const headDurSec = head.length / sampleRate
  if (!tail.length || tailStartSec <= 0) return finalizeMixAnalysis(analyzePcmForMix(head, sampleRate, now), totalDurationSec > headDurSec + 1)
  if (tailStartSec <= headDurSec) {
    // Overlapping slices: stitch them without the duplicate and run the full analysis.
    const skip = Math.min(tail.length, Math.max(0, Math.round((headDurSec - tailStartSec) * sampleRate)))
    const stitched = new Float32Array(head.length + tail.length - skip)
    stitched.set(head); stitched.set(tail.subarray(skip), head.length)
    return analyzePcmForMix(stitched, sampleRate, now)
  }
  if (head.length + tail.length < sampleRate * 2) return null
  const headRms = computeBufferRms(head), tailRms = computeBufferRms(tail)
  const combinedRms = Math.sqrt((headRms * headRms * head.length + tailRms * tailRms * tail.length) / (head.length + tail.length))
  if (!Number.isFinite(combinedRms) || combinedRms < 1e-4) return null

  const durationMs = Math.max(totalDurationSec, tailStartSec + tail.length / sampleRate) * 1000
  const totalMs = Math.max(0, Math.round(durationMs))
  const winSamples = Math.max(1, Math.round(sampleRate * 0.05))
  const headWindows = computeWindowRms(head, winSamples), tailWindows = computeWindowRms(tail, winSamples)
  const headSmooth = computeSmoothedRms(headWindows), tailSmooth = computeSmoothedRms(tailWindows)

  const all = [...headWindows, ...tailWindows]
  let active = all.filter(value => value > 1e-4)
  if (!active.length) active = all.filter(value => value > 0)
  active.sort((a, b) => a - b)
  const mid = active.length >> 1
  const medianRms = !active.length ? 0 : active.length % 2 ? active[mid]! : 0.5 * (active[mid - 1]! + active[mid]!)
  const body = [
    ...headSmooth.subarray(Math.floor(headSmooth.length * 0.2)), ...tailSmooth.subarray(0, Math.ceil(tailSmooth.length * 0.8)),
  ].filter(value => value > 1e-4).sort((a, b) => a - b)
  const bodyRms = body.length ? body[Math.min(body.length - 1, Math.floor(body.length * 0.7))]! : medianRms
  const threshold = Math.max(1e-3, medianRms * 0.15)
  const energyThreshold = bodyRms * 0.72
  const windowMs = (window: number) => ((window * winSamples) / sampleRate) * 1000

  // Intro boundaries from the head.
  const firstActive = headWindows.findIndex(value => value >= threshold)
  let introEndMs: number | undefined
  if (firstActive > 0) {
    const capped = Math.round(Math.min(Math.round(windowMs(firstActive)), durationMs * 0.25))
    if (capped > 0) introEndMs = capped
  }
  const introFloorMs = introEndMs ?? 0
  const introMaxMs = Math.min(durationMs * 0.3, introFloorMs + 25_000)
  const introStartWin = Math.max(0, firstActive)
  const introEndWin = Math.min(headSmooth.length - 1, Math.floor(((introMaxMs / 1000) * sampleRate) / winSamples))
  let introPeakWin = -1, bestIntroWin = introStartWin, bestIntroRms = -1, streak = 0
  for (let w = introStartWin; w <= introEndWin; w++) {
    const value = headSmooth[w]!
    if (value > bestIntroRms) { bestIntroRms = value; bestIntroWin = w }
    if (value < energyThreshold) { streak = 0; continue }
    if (++streak >= 3) { introPeakWin = w - 2; break }
  }
  if (introPeakWin < 0) introPeakWin = bestIntroWin
  const introPeakMs = clamp(Math.round(windowMs(introPeakWin)), introFloorMs, Math.max(introFloorMs, totalMs))

  // Outro boundaries from the tail, shifted to track time.
  const tailStartMs = tailStartSec * 1000
  const tailEndMs = (window: number) => Math.round(tailStartMs + (Math.min(tail.length, (window + 1) * winSamples) / sampleRate) * 1000)
  let lastActive = tailWindows.length - 1
  while (lastActive >= 0 && tailWindows[lastActive]! < threshold) lastActive--
  let outroStartMs: number | undefined
  if (lastActive >= 0) {
    const endMs = tailEndMs(lastActive)
    if (endMs < durationMs - 1000 && endMs >= durationMs * 0.65) outroStartMs = endMs
  }
  const outroEndMs = outroStartMs ?? totalMs
  const outroMinMs = Math.max(durationMs * 0.6, outroEndMs - 25_000)
  const tailWindow = (ms: number) => (Math.max(0, (ms - tailStartMs) / 1000) * sampleRate) / winSamples
  const outroScanEndWin = lastActive >= 0 ? Math.min(lastActive, tailSmooth.length - 1, Math.floor(tailWindow(outroEndMs))) : -1
  const outroScanStartWin = Math.max(0, Math.ceil(tailWindow(outroMinMs)))
  let outroFadeWin = -1
  streak = 0
  for (let w = outroScanEndWin; w >= outroScanStartWin; w--) {
    if (tailSmooth[w]! < energyThreshold) { streak = 0; continue }
    if (++streak >= 3) { outroFadeWin = w + 2; break }
  }
  let audibleWin = lastActive
  while (audibleWin >= 0 && tailSmooth[audibleWin]! < bodyRms * AUDIBLE_RATIO) audibleWin--
  ;({ fadeWin: outroFadeWin, audibleWin } = followEnding(tailSmooth, outroFadeWin >= 0 ? outroFadeWin + 1 : outroScanStartWin, outroFadeWin, audibleWin, bodyRms))
  const rawOutroFadeMs = outroFadeWin >= 0 ? tailEndMs(outroFadeWin)
    : outroScanEndWin >= outroScanStartWin && tailSmooth[outroScanStartWin]! < energyThreshold ? Math.round(Math.max(tailStartMs, outroMinMs))
      : outroEndMs

  const outroFadeStartMs = clamp(rawOutroFadeMs, 0, outroEndMs)
  const audibleEndMs = audibleEnd(tailEndMs(audibleWin), outroFadeStartMs, outroEndMs, durationMs)

  // Tempo, beat offset and key from the head unless it is silent.
  const useHead = head.length >= sampleRate * 2 && headRms >= 1e-4
  const samples = useHead ? head : tail
  const { segStart, segLen, segRms } = selectCentralSegment(samples, sampleRate, useHead ? headWindows : tailWindows, winSamples)
  const { bpm, beatOffsetMs, bpmConfidence } = detectTempoAndOffset(samples, segStart, segLen, segRms, sampleRate, useHead ? 0 : tailStartMs)
  const { camelot, keyConfidence } = detectCamelotKey(samples, segStart, segLen, sampleRate)
  const perMs = sampleRate / 1000
  const grids = sectionGrids(head, Math.round((introEndMs ?? 0) * perMs), tail, Math.round((outroEndMs - tailStartMs) * perMs), tailStartSec, sampleRate)
  return {
    bpm, beatOffsetMs, camelot, bpmConfidence, keyConfidence,
    ...(introEndMs !== undefined ? { introEndMs } : {}),
    introPeakMs,
    outroFadeStartMs,
    ...(outroStartMs !== undefined ? { outroStartMs } : {}),
    ...(audibleEndMs !== undefined ? { audibleEndMs } : {}),
    ...grids,
    analyzedAt: now,
  }
}

/** Decodes an fMP4 slice held in memory; nothing touches the disk. */
export async function decodeMixPcm(input: Uint8Array, signal: AbortSignal): Promise<Float32Array> {
  const outcome = await runMixDecode('pipe:0', { signal, input })
  if (outcome.state === 'aborted') throw outcome.reason
  if (outcome.state !== 'measured') throw new Error(`Mix decode failed (${outcome.state === 'failed' ? outcome.code : outcome.state})`)
  return outcome.samples
}

/** Decodes any audio file via ffmpeg-static to 22050 Hz mono float PCM and analyzes it for AutoMix. */
export async function analyzeAudioFileForMix(filePath: string, signal?: AbortSignal): Promise<TrackMixAnalysis | null> {
  const outcome = await runMixDecode(filePath, { signal })
  if (outcome.state === 'aborted') throw outcome.reason
  if (outcome.state === 'failed') {
    throw new Error(`Mix decode failed (${outcome.code})${outcome.detail ? `: ${outcome.detail}` : ''}`)
  }
  if (outcome.state !== 'measured') return null
  return analyzePcmForMix(outcome.samples, MIX_SAMPLE_RATE)
}

/**
 * Analyzes one track's original file for AutoMix. mix_scanned: 1 measured; 2 only when the answer is
 * final (silent, shorter than 2 s, or original missing). An interruption, spawn error, timeout or
 * unexpected exit leaves the row at 0 and, except for interruptions, backs the pass off.
 */
export async function scanTrackMix(id: string, canRun: () => boolean = () => true) {
  const db = getDatabase()
  const track = db.select().from(tracks).where(eq(tracks.id, id)).get()
  if (!track || track.mixScanned !== 0) return
  const asset = db.select().from(assets).where(eq(assets.id, track.originalId)).get()
  const file = asset ? join(dataPaths().originals, asset.filename) : undefined
  const present = file ? await stat(file).then(info => info.isFile(), () => false) : false
  if (!canRun()) return
  lastAttempted = id
  if (!file || !present) { settle(id, null); return }
  const outcome = await runMixDecode(file, { trackWorkerState: true, durationSeconds: track.metadata.duration })
  if (outcome.state === 'interrupted') { flushMixMeasured(); return }
  if (outcome.state === 'failed') {
    retryAfter = Date.now() + MIX_RETRY_MS
    console.warn('[mix]', JSON.stringify({ stage: 'measure', code: outcome.code }))
    return
  }
  if (outcome.state !== 'measured') return
  settle(id, analyzePcmForMix(outcome.samples, MIX_SAMPLE_RATE))
}

function settle(id: string, analysis: TrackMixAnalysis | null) {
  const db = getDatabase()
  if (analysis) {
    db.update(tracks).set({
      bpm: analysis.bpm,
      beatOffsetMs: analysis.beatOffsetMs,
      camelot: analysis.camelot,
      bpmConfidence: analysis.bpmConfidence ?? null,
      keyConfidence: analysis.keyConfidence ?? null,
      introEndMs: analysis.introEndMs ?? null,
      introPeakMs: analysis.introPeakMs ?? null,
      outroFadeStartMs: analysis.outroFadeStartMs ?? null,
      outroStartMs: analysis.outroStartMs ?? null,
      audibleEndMs: analysis.audibleEndMs ?? null,
      introBpm: analysis.introBpm ?? null,
      introDownbeatMs: analysis.introDownbeatMs ?? null,
      introGridConfidence: analysis.introGridConfidence ?? null,
      outroBpm: analysis.outroBpm ?? null,
      outroDownbeatMs: analysis.outroDownbeatMs ?? null,
      outroGridConfidence: analysis.outroGridConfidence ?? null,
      mixAnalyzedAt: analysis.analyzedAt,
      mixScanned: 1,
    }).where(eq(tracks.id, id)).run()
  } else {
    db.update(tracks).set({
      bpm: null,
      beatOffsetMs: null,
      camelot: null,
      bpmConfidence: null,
      keyConfidence: null,
      introEndMs: null,
      introPeakMs: null,
      outroFadeStartMs: null,
      outroStartMs: null,
      audibleEndMs: null,
      introBpm: null,
      introDownbeatMs: null,
      introGridConfidence: null,
      outroBpm: null,
      outroDownbeatMs: null,
      outroGridConfidence: null,
      mixAnalyzedAt: null,
      mixScanned: 2,
    }).where(eq(tracks.id, id)).run()
  }
  measured.push(id)
  if (measured.length >= FLUSH_EVERY || !nextUnscannedMix()) flushMixMeasured()
}

export function flushMixMeasured() {
  if (measured.length) notifyDesktop('libraryChanged', { trackIds: measured.splice(0) })
}

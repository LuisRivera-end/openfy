import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import Database from 'better-sqlite3'
import { copyFile, mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { randomUUID } from 'node:crypto'
import { EventEmitter } from 'node:events'
import { eq, inArray } from 'drizzle-orm'
import { closeDatabase, dataPaths, getDatabase, librarySchema } from '../../server/database'
import { imports, tracks } from '../../server/database/schema'
import { importFile } from '../../server/utils/importer'
import { desktopEvents } from '../../server/utils/desktop-events'
import { readLibrary, readTracks } from '../../server/utils/library'
import {
  MIX_RETRY_MS, MIX_SAMPLE_RATE, analyzeAudioFileForMix, analyzePcmForMix, flushMixMeasured,
  hasUnscannedMix, mixRetryDelay, mixScanBusy, mixScanDependencies, mixTimeout, nextUnscannedMix,
  resetMixScanState, scanTrackMix,
} from '../../server/utils/mix-scan'
import { setPlaybackActivity, startWorkers, stopWorkers, wakeWorkers, workerBusy } from '../../server/utils/workers'
import { generateAudio } from '../helpers/audio'

function synthesizePcm({
  durationSec,
  sampleRate = MIX_SAMPLE_RATE,
  bpm = 120,
  beatOffsetMs = 0,
  freqs = [220, 261.63, 329.63],
  silenceBeforeSec = 0,
  silenceAfterSec = 0,
  amplitude = 0.25,
  envelope,
}: {
  durationSec: number
  sampleRate?: number
  bpm?: number
  beatOffsetMs?: number
  freqs?: number[]
  silenceBeforeSec?: number
  silenceAfterSec?: number
  amplitude?: number
  envelope?: (t: number, durationSec: number) => number
}) {
  const length = Math.round(durationSec * sampleRate)
  const samples = new Float32Array(length)
  const periodSec = 60 / bpm
  const offsetSec = beatOffsetMs / 1000
  const activeStart = Math.round(silenceBeforeSec * sampleRate)
  const activeEnd = length - Math.round(silenceAfterSec * sampleRate)

  for (let i = activeStart; i < activeEnd; i++) {
    const t = i / sampleRate
    let chord = 0
    for (let f = 0; f < freqs.length; f++) {
      chord += Math.sin(2 * Math.PI * freqs[f]! * t)
    }
    chord = (chord / Math.max(1, freqs.length)) * 0.45

    const phase = (((t - offsetSec) % periodSec) + periodSec) % periodSec
    const kick = Math.exp(-24 * phase) * Math.sin(2 * Math.PI * 80 * t)
    const click = Math.exp(-95 * phase) * Math.sin(2 * Math.PI * 1200 * t) * 0.35
    const gain = envelope ? envelope(t, durationSec) : 1
    samples[i] = amplitude * gain * (chord + kick + click)
  }
  return samples
}

describe('analyzePcmForMix', () => {
  it('returns null for empty, short (< 2 s), invalid sample rate, or near-silent audio', () => {
    expect(analyzePcmForMix(new Float32Array(0), MIX_SAMPLE_RATE)).toBeNull()
    expect(analyzePcmForMix(new Float32Array(MIX_SAMPLE_RATE), MIX_SAMPLE_RATE)).toBeNull()
    expect(analyzePcmForMix(new Float32Array(MIX_SAMPLE_RATE * 3), 0)).toBeNull()
    const quiet = new Float32Array(MIX_SAMPLE_RATE * 4).fill(1e-5)
    expect(analyzePcmForMix(quiet, MIX_SAMPLE_RATE)).toBeNull()
  })

  it('handles NaN/Infinity samples without producing non-finite outputs', () => {
    const pcm = synthesizePcm({ durationSec: 8, bpm: 120 })
    pcm[100] = Number.NaN
    pcm[500] = Number.POSITIVE_INFINITY
    pcm[900] = Number.NEGATIVE_INFINITY
    const result = analyzePcmForMix(pcm, MIX_SAMPLE_RATE, 12345)
    expect(result).not.toBeNull()
    expect(Number.isFinite(result!.bpm)).toBe(true)
    expect(Number.isFinite(result!.beatOffsetMs)).toBe(true)
    expect(result!.analyzedAt).toBe(12345)
  })

  it('detects BPM and beat offset accurately across tempos and non-zero offsets', () => {
    for (const targetBpm of [96, 120, 124, 160]) {
      const pcm = synthesizePcm({ durationSec: 20, bpm: targetBpm, beatOffsetMs: 120 })
      const analysis = analyzePcmForMix(pcm, MIX_SAMPLE_RATE)
      expect(analysis).not.toBeNull()
      expect(Math.abs(analysis!.bpm - targetBpm)).toBeLessThanOrEqual(1.0)
      const periodMs = 60_000 / analysis!.bpm
      expect(analysis!.beatOffsetMs).toBeGreaterThanOrEqual(0)
      expect(analysis!.beatOffsetMs).toBeLessThan(periodMs)
      const circularDiff = Math.min(
        Math.abs(analysis!.beatOffsetMs - 120),
        periodMs - Math.abs(analysis!.beatOffsetMs - 120),
      )
      expect(circularDiff).toBeLessThan(35)
    }

    for (const sampleRate of [44100, 48000]) {
      const pcm = synthesizePcm({ durationSec: 12, sampleRate, bpm: 124, beatOffsetMs: 90 })
      const analysis = analyzePcmForMix(pcm, sampleRate)
      expect(analysis, `sampleRate=${sampleRate}`).not.toBeNull()
      expect(Math.abs(analysis!.bpm - 124), `sampleRate=${sampleRate}`).toBeLessThanOrEqual(1.0)
    }
  })

  it('maps major and minor chords to exact Camelot wheel codes', () => {
    const cases: { name: string; freqs: number[]; expected: string }[] = [
      { name: 'C major', freqs: [130.81, 164.81, 196.0, 261.63, 329.63, 392.0], expected: '8B' },
      { name: 'A minor', freqs: [110.0, 130.81, 164.81, 220.0, 261.63, 329.63], expected: '8A' },
      { name: 'G major', freqs: [98.0, 123.47, 146.83, 196.0, 246.94, 293.66], expected: '9B' },
      { name: 'E minor', freqs: [82.41, 98.0, 123.47, 164.81, 196.0, 246.94], expected: '9A' },
      { name: 'F# minor', freqs: [92.5, 110.0, 138.59, 185.0, 220.0, 277.18], expected: '11A' },
      { name: 'Eb major', freqs: [77.78, 98.0, 116.54, 155.56, 196.0, 233.08], expected: '5B' },
    ]
    for (const testCase of cases) {
      const pcm = synthesizePcm({ durationSec: 8, bpm: 120, freqs: testCase.freqs })
      const analysis = analyzePcmForMix(pcm, MIX_SAMPLE_RATE)
      expect(analysis, testCase.name).not.toBeNull()
      expect(analysis!.camelot, testCase.name).toBe(testCase.expected)
    }
  })

  it('computes introEndMs and outroStartMs with exact bounds and caps', () => {
    // Immediate start and active until the very end -> both omitted.
    const full = synthesizePcm({ durationSec: 10, bpm: 120 })
    const fullRes = analyzePcmForMix(full, MIX_SAMPLE_RATE)!
    expect(fullRes.introEndMs).toBeUndefined()
    expect(fullRes.outroStartMs).toBeUndefined()

    // 1.5 s intro and 2.0 s silent tail on a 10 s track.
    const introOutro = synthesizePcm({ durationSec: 10, bpm: 120, silenceBeforeSec: 1.5, silenceAfterSec: 2.0 })
    const ioRes = analyzePcmForMix(introOutro, MIX_SAMPLE_RATE)!
    expect(ioRes.introEndMs).toBeGreaterThanOrEqual(1400)
    expect(ioRes.introEndMs).toBeLessThanOrEqual(1600)
    expect(ioRes.outroStartMs).toBeGreaterThanOrEqual(7900)
    expect(ioRes.outroStartMs).toBeLessThanOrEqual(8100)

    // Intro longer than 25% of duration is capped at 25%.
    const longIntro = synthesizePcm({ durationSec: 10, bpm: 120, silenceBeforeSec: 4.0 })
    const cappedRes = analyzePcmForMix(longIntro, MIX_SAMPLE_RATE)!
    expect(cappedRes.introEndMs).toBe(2500)

    // Tail silence < 1000 ms omits outroStartMs; active ending < 65% omits outroStartMs.
    const shortTail = synthesizePcm({ durationSec: 10, bpm: 120, silenceAfterSec: 0.5 })
    expect(analyzePcmForMix(shortTail, MIX_SAMPLE_RATE)!.outroStartMs).toBeUndefined()
    const earlyEnd = synthesizePcm({ durationSec: 10, bpm: 120, silenceAfterSec: 4.5 })
    expect(analyzePcmForMix(earlyEnd, MIX_SAMPLE_RATE)!.outroStartMs).toBeUndefined()
  })

  it('computes energy-contour introPeakMs and outroFadeStartMs distinguishing gradual vs abrupt transitions', () => {
    // Immediate start and abrupt cutoff -> introPeakMs near introEndMs, outroFadeStartMs near outroStartMs.
    const abrupt = synthesizePcm({ durationSec: 45, bpm: 120, silenceBeforeSec: 1.5, silenceAfterSec: 2.0 })
    const abruptRes = analyzePcmForMix(abrupt, MIX_SAMPLE_RATE)!
    expect(Number.isInteger(abruptRes.introPeakMs)).toBe(true)
    expect(Number.isInteger(abruptRes.outroFadeStartMs)).toBe(true)
    expect(abruptRes.introPeakMs!).toBeGreaterThanOrEqual(abruptRes.introEndMs ?? 0)
    expect(abruptRes.introPeakMs! - (abruptRes.introEndMs ?? 0)).toBeLessThan(600)
    expect(abruptRes.outroFadeStartMs!).toBeLessThanOrEqual(abruptRes.outroStartMs!)
    expect(abruptRes.outroStartMs! - abruptRes.outroFadeStartMs!).toBeLessThan(600)

    // Gradual 12 s soft intro buildup + gradual 14 s ambient/linear fade-out -> wide energy-contour windows.
    const gradual = synthesizePcm({
      durationSec: 60,
      bpm: 120,
      silenceBeforeSec: 1.0,
      silenceAfterSec: 2.0,
      envelope: t => {
        if (t < 13) return 0.25 + 0.75 * Math.max(0, (t - 1) / 12) * 0.4
        if (t > 44) return Math.max(0.18, 1 - (t - 44) / 14)
        return 1
      },
    })
    const gradualRes = analyzePcmForMix(gradual, MIX_SAMPLE_RATE)!
    expect(Number.isInteger(gradualRes.introPeakMs)).toBe(true)
    expect(Number.isInteger(gradualRes.outroFadeStartMs)).toBe(true)
    expect(gradualRes.introPeakMs!).toBeGreaterThanOrEqual(gradualRes.introEndMs ?? 0)
    expect(gradualRes.introPeakMs! - (gradualRes.introEndMs ?? 0)).toBeGreaterThan(10_000)
    expect(gradualRes.outroFadeStartMs!).toBeLessThanOrEqual(gradualRes.outroStartMs!)
    expect(gradualRes.outroStartMs! - gradualRes.outroFadeStartMs!).toBeGreaterThan(8_000)

    // Full track with zero silence -> emits finite non-negative integer introPeakMs=0 and outroFadeStartMs=durationMs.
    const solid = synthesizePcm({ durationSec: 20, bpm: 120 })
    const solidRes = analyzePcmForMix(solid, MIX_SAMPLE_RATE)!
    expect(solidRes.introEndMs).toBeUndefined()
    expect(solidRes.outroStartMs).toBeUndefined()
    expect(solidRes.introPeakMs).toBe(0)
    expect(solidRes.outroFadeStartMs).toBe(20_000)
  })

  it('detects a long (> 25 s) gradual outro fade-out instead of collapsing to outroEndMs (M1)', () => {
    const longFade = synthesizePcm({
      durationSec: 60,
      bpm: 120,
      silenceAfterSec: 2.0,
      envelope: t => (t <= 25 ? 1 : Math.max(0.08, 1 - (t - 25) / 33)),
    })
    const res = analyzePcmForMix(longFade, MIX_SAMPLE_RATE)!
    expect(res.outroStartMs).toBeGreaterThanOrEqual(57_500)
    expect(res.outroFadeStartMs).toBeDefined()
    expect(res.outroStartMs! - res.outroFadeStartMs!).toBeGreaterThanOrEqual(20_000)
    expect(res.outroStartMs! - res.outroFadeStartMs!).toBeLessThanOrEqual(25_500)
  })

  it('preserves global beatOffsetMs alignment when cropping central 120 s of long tracks', () => {
    const pcm = synthesizePcm({ durationSec: 150, bpm: 120, beatOffsetMs: 175 })
    const analysis = analyzePcmForMix(pcm, MIX_SAMPLE_RATE)!
    expect(Math.abs(analysis.bpm - 120)).toBeLessThanOrEqual(0.5)
    const periodMs = 60_000 / analysis.bpm
    const diff = Math.min(Math.abs(analysis.beatOffsetMs - 175), periodMs - Math.abs(analysis.beatOffsetMs - 175))
    expect(diff).toBeLessThan(35)
  })

  it('computes high bpmConfidence on stable clicks and high keyConfidence on sustained chords', () => {
    const makeClick = (bpm: number, durationSec = 20) => {
      const s = new Float32Array(Math.round(durationSec * MIX_SAMPLE_RATE))
      const period = 60 / bpm
      for (let i = 0; i < s.length; i++) {
        const t = i / MIX_SAMPLE_RATE
        const phase = t % period
        s[i] = 0.5 * Math.exp(-95 * phase) * Math.sin(2 * Math.PI * 1200 * t)
      }
      return s
    }

    const click120 = analyzePcmForMix(makeClick(120), MIX_SAMPLE_RATE)!
    expect(Math.abs(click120.bpm - 120)).toBeLessThanOrEqual(1.0)
    expect(click120.bpmConfidence).toBeGreaterThanOrEqual(0.85)
    expect(click120.bpmConfidence).toBeLessThanOrEqual(1)

    const click128 = analyzePcmForMix(makeClick(128), MIX_SAMPLE_RATE)!
    expect(Math.abs(click128.bpm - 128)).toBeLessThanOrEqual(1.5)
    expect(click128.bpmConfidence).toBeGreaterThanOrEqual(0.7)
    expect(click128.bpmConfidence).toBeLessThanOrEqual(1)

    const makeChord = (freqs: number[], durationSec = 8) => {
      const s = new Float32Array(Math.round(durationSec * MIX_SAMPLE_RATE))
      for (let i = 0; i < s.length; i++) {
        const t = i / MIX_SAMPLE_RATE
        let sum = 0
        for (let f = 0; f < freqs.length; f++) sum += Math.sin(2 * Math.PI * freqs[f]! * t)
        s[i] = (0.25 * sum) / freqs.length
      }
      return s
    }

    const amChord = analyzePcmForMix(makeChord([110.0, 130.81, 164.81, 220.0, 261.63, 329.63]), MIX_SAMPLE_RATE)!
    expect(amChord.camelot).toBe('8A')
    expect(amChord.keyConfidence).toBeGreaterThanOrEqual(0.8)
    expect(amChord.keyConfidence).toBeLessThanOrEqual(1)

    const cmajChord = analyzePcmForMix(makeChord([130.81, 164.81, 196.0, 261.63, 329.63, 392.0]), MIX_SAMPLE_RATE)!
    expect(cmajChord.camelot).toBe('8B')
    expect(cmajChord.keyConfidence).toBeGreaterThanOrEqual(0.5)
    expect(cmajChord.keyConfidence).toBeLessThanOrEqual(1)
  })

  it('computes low confidence for white noise and random sparse attacks', () => {
    const noise = new Float32Array(MIX_SAMPLE_RATE * 20)
    let seed = 12345
    for (let i = 0; i < noise.length; i++) {
      seed = (seed * 1664525 + 1013904223) >>> 0
      noise[i] = ((seed / 0xffffffff) * 2 - 1) * 0.25
    }
    const noiseRes = analyzePcmForMix(noise, MIX_SAMPLE_RATE)!
    expect(noiseRes.bpmConfidence).toBeLessThan(0.15)
    expect(noiseRes.keyConfidence).toBeLessThan(0.15)

    const randomAttacks = new Float32Array(MIX_SAMPLE_RATE * 20)
    seed = 99991
    for (let k = 0; k < 25; k++) {
      seed = (seed * 1664525 + 1013904223) >>> 0
      const start = Math.floor((seed / 0xffffffff) * 19.5 * MIX_SAMPLE_RATE)
      for (let j = 0; j < MIX_SAMPLE_RATE * 0.1 && start + j < randomAttacks.length; j++) {
        const ph = j / MIX_SAMPLE_RATE
        randomAttacks[start + j]! += 0.5 * Math.exp(-80 * ph) * Math.sin(2 * Math.PI * 1000 * ph)
      }
    }
    const attacksRes = analyzePcmForMix(randomAttacks, MIX_SAMPLE_RATE)!
    expect(attacksRes.bpmConfidence).toBeLessThan(0.2)
  })

  it('emits 0 confidence on tempo and key fallback paths', () => {
    // Pure DC signal: non-silent RMS, zero spectral flux in audio bands -> maxAcf <= 1e-12 fallback.
    const dc = new Float32Array(MIX_SAMPLE_RATE * 4).fill(0.25)
    const dcRes = analyzePcmForMix(dc, MIX_SAMPLE_RATE)!
    expect(dcRes.bpm).toBe(120)
    expect(dcRes.bpmConfidence).toBe(0)

    // Low sample rate (100 Hz, 3 s): segLen < fftSize + hopSize*4 -> tempo fallback (120, 0),
    // and all MIDI 36..83 notes exceed Nyquist -> zero chromagram -> key fallback ('8B', 0).
    const lowRate = new Float32Array(300)
    for (let i = 0; i < lowRate.length; i++) lowRate[i] = 0.25 * Math.sin((2 * Math.PI * 10 * i) / 100)
    const lowRateRes = analyzePcmForMix(lowRate, 100)!
    expect(lowRateRes.bpm).toBe(120)
    expect(lowRateRes.bpmConfidence).toBe(0)
    expect(lowRateRes.camelot).toBe('8B')
    expect(lowRateRes.keyConfidence).toBe(0)
  })
})

let root: string
beforeAll(async () => {
  root = await mkdtemp(join(tmpdir(), 'openfy-mix-'))
  process.env.OPENFY_DATA_DIR = join(root, 'data')
})
afterAll(async () => {
  closeDatabase()
  delete process.env.OPENFY_DATA_DIR
  await rm(root, { recursive: true, force: true })
})

async function importTone(name: string, options: { duration?: number; frequency?: number; volume?: number } = {}) {
  const source = join(root, name)
  generateAudio(source, { tags: true, frequency: options.frequency ?? 220, duration: options.duration ?? 4 })
  const id = randomUUID()
  const stagingPath = join(dataPaths().staging, id + name)
  await copyFile(source, stagingPath)
  getDatabase().insert(imports).values({ id, filename: name, stagingPath, state: 'processing', createdAt: Date.now() }).run()
  await importFile(id)
  return getDatabase().select().from(imports).where(eq(imports.id, id)).get()!.trackId!
}

describe('analyzeAudioFileForMix and persistence', () => {
  it('analyzes a real MP3 file directly and supports AbortSignal cancellation', async () => {
    const path = join(root, 'direct.mp3')
    generateAudio(path, { frequency: 220, duration: 4 })
    const res = await analyzeAudioFileForMix(path)
    expect(res).not.toBeNull()
    expect(res!.bpm).toBeGreaterThanOrEqual(65)
    expect(res!.bpm).toBeLessThanOrEqual(185)
    expect(res!.camelot).toMatch(/^(?:[1-9]|1[0-2])[AB]$/)

    const ac = new AbortController()
    ac.abort(new Error('cancelled'))
    await expect(analyzeAudioFileForMix(path, ac.signal)).rejects.toThrow('cancelled')
  })

  it('persists mix analysis on scanTrackMix and exposes it via readLibrary and readTracks', async () => {
    const id = await importTone('mix-persisted.mp3', { duration: 4, frequency: 261.63 })
    const row = () => getDatabase().select().from(tracks).where(eq(tracks.id, id)).get()!
    expect(row().mixScanned).toBe(0)
    expect(readLibrary().tracks.find(track => track.id === id)!.mixAnalysis).toBeUndefined()

    await scanTrackMix(id)
    expect(row().mixScanned).toBe(1)
    expect(row().bpm).toBeGreaterThanOrEqual(65)
    expect(row().camelot).toMatch(/^(?:[1-9]|1[0-2])[AB]$/)
    expect(row().bpmConfidence).toBeGreaterThanOrEqual(0)
    expect(row().bpmConfidence).toBeLessThanOrEqual(1)
    expect(row().keyConfidence).toBeGreaterThanOrEqual(0)
    expect(row().keyConfidence).toBeLessThanOrEqual(1)
    expect(row().introPeakMs).toBeGreaterThanOrEqual(0)
    expect(row().outroFadeStartMs).toBeGreaterThanOrEqual(0)
    expect(row().mixAnalyzedAt).toBeGreaterThan(0)

    const fromLibrary = readLibrary().tracks.find(track => track.id === id)!
    expect(fromLibrary.mixAnalysis).toEqual({
      bpm: row().bpm,
      beatOffsetMs: row().beatOffsetMs,
      camelot: row().camelot,
      bpmConfidence: row().bpmConfidence,
      keyConfidence: row().keyConfidence,
      ...(row().introEndMs != null ? { introEndMs: row().introEndMs } : {}),
      ...(row().introPeakMs != null ? { introPeakMs: row().introPeakMs } : {}),
      ...(row().outroFadeStartMs != null ? { outroFadeStartMs: row().outroFadeStartMs } : {}),
      ...(row().outroStartMs != null ? { outroStartMs: row().outroStartMs } : {}),
      ...(row().audibleEndMs != null ? { audibleEndMs: row().audibleEndMs } : {}),
      analyzedAt: row().mixAnalyzedAt,
    })
    expect(readTracks([id])[0]!.mixAnalysis).toEqual(fromLibrary.mixAnalysis)
    expect(JSON.stringify(fromLibrary)).not.toContain('mixScanned')
  })

  it('marks short/unmeasurable or missing originals as mixScanned=2 without exposing mixAnalysis', async () => {
    const shortId = await importTone('corto.mp3', { duration: 1, frequency: 440 })
    await scanTrackMix(shortId)
    expect(getDatabase().select().from(tracks).where(eq(tracks.id, shortId)).get()).toMatchObject({
      mixScanned: 2,
      bpm: null,
      beatOffsetMs: null,
      camelot: null,
      bpmConfidence: null,
      keyConfidence: null,
      mixAnalyzedAt: null,
    })
    expect(readLibrary().tracks.find(t => t.id === shortId)!.mixAnalysis).toBeUndefined()

    const missingId = await importTone('ausente.mp3', { duration: 4, frequency: 330 })
    getDatabase().update(tracks).set({ originalId: 'no-such-asset' }).where(eq(tracks.id, missingId)).run()
    await scanTrackMix(missingId)
    expect(getDatabase().select().from(tracks).where(eq(tracks.id, missingId)).get()!.mixScanned).toBe(2)
    await scanTrackMix(missingId) // Already settled: a no-op.
    expect(getDatabase().select().from(tracks).where(eq(tracks.id, missingId)).get()!.mixScanned).toBe(2)
  })
})

const withoutGrid = {
  audibleEndMs: null, introBpm: null, introDownbeatMs: null, introGridConfidence: null, outroBpm: null, outroDownbeatMs: null, outroGridConfidence: null,
}

describe('migration 8, 9 and 11', () => {
  it('adds mix columns to a version 7 library idempotently and preserves rows', () => {
    const before = readLibrary().tracks.map(track => track.id).sort()
    const filename = join(dataPaths().root, 'openfy.sqlite')
    closeDatabase()
    const previous = new Database(filename)
    previous.exec(`
      ALTER TABLE tracks DROP COLUMN bpm;
      ALTER TABLE tracks DROP COLUMN beat_offset_ms;
      ALTER TABLE tracks DROP COLUMN camelot;
      ALTER TABLE tracks DROP COLUMN mix_bpm_confidence;
      ALTER TABLE tracks DROP COLUMN mix_key_confidence;
      ALTER TABLE tracks DROP COLUMN intro_end_ms;
      ALTER TABLE tracks DROP COLUMN intro_peak_ms;
      ALTER TABLE tracks DROP COLUMN outro_fade_start_ms;
      ALTER TABLE tracks DROP COLUMN outro_start_ms;
      ALTER TABLE tracks DROP COLUMN mix_analyzed_at;
      ALTER TABLE tracks DROP COLUMN mix_scanned;
      PRAGMA user_version = 7;
    `)
    previous.close()

    expect(librarySchema()).toBe(13)
    closeDatabase()
    const inspect = new Database(filename, { readonly: true })
    const columns = inspect.pragma('table_info(tracks)') as { name: string; dflt_value: string | null }[]
    inspect.close()
    expect(columns.find(column => column.name === 'mix_scanned')?.dflt_value).toBe('0')
    expect(columns.map(column => column.name)).toEqual(
      expect.arrayContaining([
        'bpm', 'beat_offset_ms', 'camelot', 'mix_bpm_confidence', 'mix_key_confidence',
        'intro_end_ms', 'intro_peak_ms', 'outro_fade_start_ms', 'outro_start_ms', 'mix_analyzed_at', 'mix_scanned',
      ]),
    )
    expect(readLibrary().tracks.map(track => track.id).sort()).toEqual(before)
    expect(getDatabase().select().from(tracks).all().every(row => row.mixScanned === 0)).toBe(true)

    // Half-applied migration (columns present, version 7) must remain idempotent.
    closeDatabase()
    const half = new Database(filename)
    half.pragma('user_version = 7')
    half.close()
    expect(librarySchema()).toBe(13)
  })

  it('migrates v8 -> v13 idempotently, adds contour and confidence columns, and resets scanned v8 tracks', () => {
    const allIds = readLibrary().tracks.filter(track => track.original != null).map(track => track.id).sort()
    expect(allIds.length).toBeGreaterThanOrEqual(2)
    const scannedId = allIds[0]!
    const unmeasurableId = allIds[1]!
    const db = getDatabase()
    db.update(tracks).set({
      ...withoutGrid, bpm: 120, beatOffsetMs: 0, camelot: '8A', bpmConfidence: null, keyConfidence: null, mixAnalyzedAt: 1000, mixScanned: 1,
    }).where(eq(tracks.id, scannedId)).run()
    db.update(tracks).set({
      bpm: null, beatOffsetMs: null, camelot: null, bpmConfidence: null, keyConfidence: null, mixAnalyzedAt: null, mixScanned: 2,
    }).where(eq(tracks.id, unmeasurableId)).run()

    const filename = join(dataPaths().root, 'openfy.sqlite')
    closeDatabase()
    const v8 = new Database(filename)
    v8.exec(`
      ALTER TABLE tracks DROP COLUMN intro_peak_ms;
      ALTER TABLE tracks DROP COLUMN outro_fade_start_ms;
      ALTER TABLE tracks DROP COLUMN mix_bpm_confidence;
      ALTER TABLE tracks DROP COLUMN mix_key_confidence;
      PRAGMA user_version = 8;
    `)
    v8.close()

    expect(librarySchema()).toBe(13)
    const rows = getDatabase().select().from(tracks).all()
    const scannedAfter = rows.find(r => r.id === scannedId)!
    const unmeasurableAfter = rows.find(r => r.id === unmeasurableId)!
    expect(scannedAfter.mixScanned).toBe(0)
    expect(unmeasurableAfter.mixScanned).toBe(2)

    // Existing v8 metrics stay exposed via readLibrary/readTracks without confidences while mixScanned=0 awaits re-scan.
    const libAfterMigration = readLibrary().tracks
    expect(libAfterMigration.find(t => t.id === scannedId)?.mixAnalysis).toEqual({
      bpm: 120,
      beatOffsetMs: 0,
      camelot: '8A',
      analyzedAt: 1000,
    })
    expect(readTracks([scannedId])[0]?.mixAnalysis).toEqual({
      bpm: 120,
      beatOffsetMs: 0,
      camelot: '8A',
      analyzedAt: 1000,
    })
    expect(libAfterMigration.find(t => t.id === unmeasurableId)?.mixAnalysis).toBeUndefined()

    // Re-running migration on a row that already has contours and confidences keeps mixScanned=1.
    getDatabase().update(tracks).set({
      mixScanned: 1, outroGridConfidence: 0.7, introPeakMs: 500, outroFadeStartMs: 3500, bpmConfidence: 0.9, keyConfidence: 0.85,
    }).where(eq(tracks.id, scannedId)).run()
    closeDatabase()
    const halfV8 = new Database(filename)
    halfV8.pragma('user_version = 8')
    halfV8.close()
    expect(librarySchema()).toBe(13)
    expect(getDatabase().select().from(tracks).where(eq(tracks.id, scannedId)).get()!.mixScanned).toBe(1)
  })

  it('migrates v10 -> v11 idempotently, adds confidence columns, and preserves legacy API output until re-scanned', () => {
    const allIds = readLibrary().tracks.filter(track => track.original != null).map(track => track.id).sort()
    expect(allIds.length).toBeGreaterThanOrEqual(2)
    const scannedId = allIds[0]!
    const unmeasurableId = allIds[1]!
    const db = getDatabase()
    db.update(tracks).set({
      bpm: 124, beatOffsetMs: 50, camelot: '9A', introPeakMs: 400, outroFadeStartMs: 3200, ...withoutGrid, mixAnalyzedAt: 2000, mixScanned: 1,
    }).where(eq(tracks.id, scannedId)).run()
    db.update(tracks).set({
      bpm: null, beatOffsetMs: null, camelot: null, introPeakMs: null, outroFadeStartMs: null, mixAnalyzedAt: null, mixScanned: 2,
    }).where(eq(tracks.id, unmeasurableId)).run()

    const filename = join(dataPaths().root, 'openfy.sqlite')
    closeDatabase()
    const v10 = new Database(filename)
    v10.exec(`
      ALTER TABLE tracks DROP COLUMN mix_bpm_confidence;
      ALTER TABLE tracks DROP COLUMN mix_key_confidence;
      PRAGMA user_version = 10;
    `)
    v10.close()

    expect(librarySchema()).toBe(13)
    const scannedRow = getDatabase().select().from(tracks).where(eq(tracks.id, scannedId)).get()!
    const unmeasurableRow = getDatabase().select().from(tracks).where(eq(tracks.id, unmeasurableId)).get()!
    expect(scannedRow.mixScanned).toBe(0)
    expect(scannedRow.bpmConfidence).toBeNull()
    expect(scannedRow.keyConfidence).toBeNull()
    expect(unmeasurableRow.mixScanned).toBe(2)

    // API keeps serving legacy analysis without bpmConfidence/keyConfidence (treated as reliable until re-scanned).
    const legacyAnalysis = readLibrary().tracks.find(t => t.id === scannedId)?.mixAnalysis
    expect(legacyAnalysis).toEqual({
      bpm: 124,
      beatOffsetMs: 50,
      camelot: '9A',
      introPeakMs: 400,
      outroFadeStartMs: 3200,
      analyzedAt: 2000,
    })
    expect('bpmConfidence' in legacyAnalysis!).toBe(false)
    expect('keyConfidence' in legacyAnalysis!).toBe(false)
    expect(readTracks([scannedId])[0]?.mixAnalysis).toEqual(legacyAnalysis)

    // Once re-scanned with confidences, re-running v11 migration keeps mixScanned=1.
    getDatabase().update(tracks).set({
      mixScanned: 1, outroGridConfidence: 0.7, bpmConfidence: 0.92, keyConfidence: 0.81,
    }).where(eq(tracks.id, scannedId)).run()
    closeDatabase()
    const halfV10 = new Database(filename)
    halfV10.pragma('user_version = 10')
    halfV10.close()
    expect(librarySchema()).toBe(13)
    expect(getDatabase().select().from(tracks).where(eq(tracks.id, scannedId)).get()!.mixScanned).toBe(1)
    expect(readLibrary().tracks.find(t => t.id === scannedId)?.mixAnalysis).toMatchObject({
      bpmConfidence: 0.92,
      keyConfidence: 0.81,
    })
  })
})

describe('migration 13', () => {
  const gridColumns = ['audible_end_ms', 'intro_bpm', 'intro_downbeat_ms', 'intro_grid_confidence', 'outro_bpm', 'outro_downbeat_ms', 'outro_grid_confidence']
  const grid = { audibleEndMs: 171000, introBpm: 124.37, introDownbeatMs: 21877, introGridConfidence: 0.9, outroBpm: 124.4, outroDownbeatMs: 157413, outroGridConfidence: 0.8 }

  it('adds the grids to a version 11 library, keeps the old analysis and queues it once', () => {
    const [scannedId, silentId] = readLibrary().tracks.filter(track => track.original != null).map(track => track.id).sort() as [string, string]
    const row = (id: string) => getDatabase().select().from(tracks).where(eq(tracks.id, id)).get()!
    getDatabase().update(tracks).set({
      bpm: 124.4, beatOffsetMs: 50, camelot: '9A', bpmConfidence: 0.9, keyConfidence: 0.8, outroFadeStartMs: 3200, mixAnalyzedAt: 2000, mixScanned: 1,
    }).where(eq(tracks.id, scannedId)).run()
    getDatabase().update(tracks).set({ bpm: null, mixAnalyzedAt: null, mixScanned: 2 }).where(eq(tracks.id, silentId)).run()
    const filename = join(dataPaths().root, 'openfy.sqlite')
    closeDatabase()
    const v11 = new Database(filename)
    v11.exec(gridColumns.map(column => `ALTER TABLE tracks DROP COLUMN ${column};`).join('') + 'PRAGMA user_version = 11;')
    v11.close()

    expect(librarySchema()).toBe(13)
    expect(row(scannedId)).toMatchObject({ mixScanned: 0, bpm: 124.4, outroGridConfidence: null })
    expect(row(silentId).mixScanned).toBe(2)
    const legacy = readLibrary().tracks.find(track => track.id === scannedId)!.mixAnalysis!
    expect(legacy).toMatchObject({ bpm: 124.4, outroFadeStartMs: 3200 })
    expect('outroBpm' in legacy).toBe(false)

    getDatabase().update(tracks).set({ ...grid, mixScanned: 1 }).where(eq(tracks.id, scannedId)).run()
    closeDatabase()
    const half = new Database(filename)
    half.pragma('user_version = 11')
    half.close()
    expect(librarySchema()).toBe(13)
    expect(row(scannedId).mixScanned).toBe(1)
    expect(readLibrary().tracks.find(track => track.id === scannedId)!.mixAnalysis).toMatchObject(grid)
    expect(readTracks([scannedId])[0]!.mixAnalysis).toMatchObject(grid)
  })
})

function fakeChild(onStart?: (child: EventEmitter & { stdout: EventEmitter; stderr: EventEmitter }) => void) {
  const child = new EventEmitter() as EventEmitter & {
    stdout: EventEmitter
    stderr: EventEmitter
    kill: ReturnType<typeof vi.fn>
    start?: () => void
  }
  child.stdout = new EventEmitter()
  child.stderr = new EventEmitter()
  child.kill = vi.fn(() => { queueMicrotask(() => child.emit('close', null)); return true })
  if (onStart) child.start = () => onStart(child)
  return child
}

function finishWithPcm(child: ReturnType<typeof fakeChild>, samples: Float32Array, code = 0) {
  child.stdout.emit('data', Buffer.from(samples.buffer, samples.byteOffset, samples.byteLength))
  child.emit('close', code)
}

async function until(condition: () => boolean, timeoutMs = 10_000) {
  const deadline = performance.now() + timeoutMs
  while (!condition() && performance.now() < deadline) await new Promise(resolve => setImmediate(resolve))
  expect(condition()).toBe(true)
}

describe('worker-level mix scan', () => {
  const realSpawn = mixScanDependencies.spawn
  let first = ''
  let second = ''
  const row = (id: string) => getDatabase().select().from(tracks).where(eq(tracks.id, id)).get()!
  const spawnWith = (...children: ReturnType<typeof fakeChild>[]) => {
    const queue = [...children]
    const spawnMock = vi.fn(() => {
      const child = queue.shift()!
      queueMicrotask(() => child.start?.())
      return child as never
    })
    mixScanDependencies.spawn = spawnMock as unknown as typeof mixScanDependencies.spawn
    return spawnMock
  }

  beforeAll(async () => {
    getDatabase().update(tracks).set({ loudnessScanned: 1, mixScanned: 1 }).run()
    const ids = [await importTone('mix-uno.mp3', { duration: 4, frequency: 440 }), await importTone('mix-dos.mp3', { duration: 4, frequency: 520 })].sort()
    first = ids[0]!
    second = ids[1]!
  })

  beforeEach(() => {
    getDatabase().update(tracks).set({ loudnessScanned: 1, mixScanned: 1 }).run()
    getDatabase().update(tracks).set({
      mixScanned: 0, bpm: null, beatOffsetMs: null, camelot: null, introEndMs: null, introPeakMs: null, outroFadeStartMs: null, outroStartMs: null, mixAnalyzedAt: null,
    }).where(inArray(tracks.id, [first, second])).run()
    resetMixScanState()
    flushMixMeasured()
  })

  afterEach(() => {
    mixScanDependencies.spawn = realSpawn
    setPlaybackActivity('phone', false)
    vi.useRealTimers()
    vi.restoreAllMocks()
  })

  it('leaves an interrupted track pending, tries another one next, and finishes both on retry', async () => {
    const interruptedChild = fakeChild()
    const spawnMock = spawnWith(interruptedChild)
    const run = scanTrackMix(first)
    await until(() => spawnMock.mock.calls.length === 1)
    setPlaybackActivity('phone', true)
    await run
    expect(interruptedChild.kill).toHaveBeenCalled()
    expect(row(first).mixScanned).toBe(0)
    expect(mixRetryDelay()).toBe(0)
    expect(nextUnscannedMix()?.id).toBe(second)

    setPlaybackActivity('phone', false)
    const pcmA = synthesizePcm({ durationSec: 6, bpm: 120, freqs: [220, 261.63, 329.63] })
    const pcmB = synthesizePcm({ durationSec: 6, bpm: 128, freqs: [130.81, 164.81, 196.0] })
    const done = [fakeChild(), fakeChild()]
    const retry = spawnWith(...done)

    const secondRun = scanTrackMix(second)
    await until(() => retry.mock.calls.length === 1)
    finishWithPcm(done[0]!, pcmB)
    await secondRun

    expect(nextUnscannedMix()?.id).toBe(first)
    const firstRun = scanTrackMix(first)
    await until(() => retry.mock.calls.length === 2)
    finishWithPcm(done[1]!, pcmA)
    await firstRun

    expect(row(first).mixScanned).toBe(1)
    expect(row(first).camelot).toBe('8A')
    expect(row(second).mixScanned).toBe(1)
    expect(row(second).camelot).toBe('8B')
  })

  it('does not start when canRun returns false after lookup', async () => {
    const spawnMock = spawnWith()
    await scanTrackMix(first, () => false)
    expect(spawnMock).not.toHaveBeenCalled()
    expect(row(first).mixScanned).toBe(0)
  })

  it('keeps the row pending and backs off on spawn error without leaking paths', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    spawnWith(fakeChild(child => {
      child.emit('error', Object.assign(new Error(`spawn ${root} ENOENT`), { code: 'ENOENT' }))
      child.emit('close', -2)
    }))
    await scanTrackMix(first)
    expect(row(first).mixScanned).toBe(0)
    expect(mixRetryDelay()).toBeGreaterThan(MIX_RETRY_MS - 5_000)
    expect(nextUnscannedMix()).toBeUndefined()
    expect(hasUnscannedMix()).toBe(true)
    const line = warn.mock.calls[0]!.join(' ')
    expect(line).toContain('ENOENT')
    expect(line).not.toContain(root)
    expect(nextUnscannedMix(Date.now() + MIX_RETRY_MS + 1)).toBeTruthy()
  })

  it('scales timeout with duration and kills stuck decodes', async () => {
    expect(mixTimeout(0)).toBe(600_000)
    expect(mixTimeout(Number.NaN)).toBe(600_000)
    expect(mixTimeout(7_200)).toBe(3_600_000)
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    const stuck = fakeChild()
    const spawnMock = spawnWith(stuck)
    const run = scanTrackMix(first)
    await until(() => spawnMock.mock.calls.length === 1)
    vi.advanceTimersByTime(599_999)
    expect(stuck.kill).not.toHaveBeenCalled()
    vi.advanceTimersByTime(1)
    expect(stuck.kill).toHaveBeenCalledTimes(1)
    await run
    expect(row(first).mixScanned).toBe(0)
    expect(warn.mock.calls[0]!.join(' ')).toContain('TIMEOUT')
  })

  it('interrupts a running mix scan when an import arrives and flushes when worker stops', async () => {
    getDatabase().update(tracks).set({ mixScanned: 1 }).where(eq(tracks.id, second)).run()
    const events: unknown[] = []
    const listener = (event: { type: string; payload: unknown }) => { if (event.type === 'libraryChanged') events.push(event.payload) }
    desktopEvents.on('change', listener)

    const running = fakeChild()
    const pcm = synthesizePcm({ durationSec: 6, bpm: 120 })
    const later = Array.from({ length: 4 }, () => fakeChild(child => finishWithPcm(child as ReturnType<typeof fakeChild>, pcm)))
    const spawnMock = spawnWith(running, ...later)

    try {
      startWorkers()
      await until(() => spawnMock.mock.calls.length === 1)
      expect(mixScanBusy()).toBe(true)
      expect(workerBusy()).toBe(false)

      const source = join(root, 'mix-tres.mp3')
      generateAudio(source, { tags: true, frequency: 700, duration: 4 })
      const id = randomUUID()
      const stagingPath = join(dataPaths().staging, id + 'mix-tres.mp3')
      await copyFile(source, stagingPath)
      getDatabase().insert(imports).values({ id, filename: 'mix-tres.mp3', stagingPath, state: 'processing', createdAt: Date.now() }).run()
      // Set loudnessScanned = 1 after import finishes? Let loudness-scan finish or let wakeWorkers interrupt!
      wakeWorkers()
      expect(running.kill).toHaveBeenCalled()
      await until(() => getDatabase().select().from(imports).where(eq(imports.id, id)).get()?.state !== 'processing')
      await until(() => row(first).mixScanned === 1)
      await stopWorkers()
      expect(workerBusy()).toBe(false)
      expect(events.some((payload: unknown) => {
        const p = payload as { trackIds?: string[] }
        return Array.isArray(p?.trackIds) && p.trackIds.includes(first)
      })).toBe(true)
    } finally {
      await stopWorkers()
      desktopEvents.off('change', listener)
    }
  })
})

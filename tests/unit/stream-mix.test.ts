import { spawnSync } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import ffmpeg from 'ffmpeg-static'
import { MIX_SAMPLE_RATE, analyzeHeadAndTailForMix, analyzePcmForMix, finalizeMixAnalysis } from '../../server/utils/mix-scan'
import { headAndTail, parseSegmentIndex, resetStreamMix, streamMixAnalysis, streamMixDependencies } from '../../server/utils/stream-mix'

/** C major chord with a kick on every beat. */
function beat(durationSec: number, { bpm = 120, lead = 0, trail = 0 } = {}) {
  const samples = new Float32Array(Math.round(durationSec * MIX_SAMPLE_RATE))
  const end = samples.length - trail * MIX_SAMPLE_RATE, period = 60 / bpm
  for (let i = lead * MIX_SAMPLE_RATE; i < end; i++) {
    const t = i / MIX_SAMPLE_RATE, phase = t % period
    const chord = [261.63, 329.63, 392].reduce((sum, f) => sum + Math.sin(2 * Math.PI * f * t), 0) / 12
    const env = Math.exp(-phase * 45)
    samples[i] = chord + (phase < 0.08 ? 0.65 * env * Math.sin(2 * Math.PI * (60 + 140 * env) * phase) : 0)
  }
  return samples
}

describe('analyzeHeadAndTailForMix', () => {
  it('finds tempo, key, intro and outro on disjoint slices', () => {
    const result = analyzeHeadAndTailForMix(beat(45, { lead: 2 }), beat(45, { trail: 3 }), 135, 180, MIX_SAMPLE_RATE, 7777)!
    expect(Math.abs(result.bpm - 120)).toBeLessThanOrEqual(1)
    expect(result.camelot).toBe('8B')
    expect(result.analyzedAt).toBe(7777)
    expect(Math.abs(result.introEndMs! - 2000)).toBeLessThanOrEqual(250)
    expect(Math.abs(result.outroStartMs! - 177_000)).toBeLessThanOrEqual(300)
    expect(result.outroFadeStartMs!).toBeLessThanOrEqual(result.outroStartMs!)
  })

  it('stitches overlapping slices like the full analysis', () => {
    const full = beat(60, { lead: 1, trail: 2 })
    const at = 20 * MIX_SAMPLE_RATE
    expect(analyzeHeadAndTailForMix(full.slice(0, 45 * MIX_SAMPLE_RATE), full.slice(at), 20, 60, MIX_SAMPLE_RATE, 1))
      .toEqual(analyzePcmForMix(full, MIX_SAMPLE_RATE, 1))
  })

  it('drops outro cues without the tail and rejects silence', () => {
    const head = beat(45)
    expect(analyzeHeadAndTailForMix(head, new Float32Array(0), 0, 180, MIX_SAMPLE_RATE, 1))
      .toEqual(finalizeMixAnalysis(analyzePcmForMix(head, MIX_SAMPLE_RATE, 1), true))
    const silence = new Float32Array(45 * MIX_SAMPLE_RATE)
    expect(analyzeHeadAndTailForMix(silence, silence, 135, 180)).toBeNull()
  })
})

describe('streamMixAnalysis', () => {
  const original = { ...streamMixDependencies }
  let file: Buffer
  beforeEach(() => {
    resetStreamMix()
    streamMixDependencies.localFile = () => null
  })
  afterEach(() => { Object.assign(streamMixDependencies, original); resetStreamMix() })

  function fragmented() {
    if (file) return file
    const pcm = beat(150)
    const root = mkdtempSync(join(tmpdir(), 'openfy-stream-mix-')), path = join(root, 'audio.mp4')
    const result = spawnSync(ffmpeg!, ['-hide_banner', '-loglevel', 'error', '-f', 'f32le', '-ar', String(MIX_SAMPLE_RATE), '-ac', '1', '-i', 'pipe:0',
      '-c:a', 'aac', '-b:a', '96k', '-movflags', '+dash+global_sidx', '-frag_duration', '5000000', '-f', 'mp4', path],
    { input: Buffer.from(pcm.buffer), windowsHide: true })
    if (result.status !== 0) throw new Error(result.stderr.toString())
    file = readFileSync(path)
    rmSync(root, { recursive: true, force: true })
    return file
  }

  it('reads only the index, the head and the tail, and caches the answer in memory', async () => {
    const data = fragmented()
    const index = parseSegmentIndex(data)!
    expect(index.segments.at(-1)!.end).toBeLessThan(data.length)
    const { head, tail } = headAndTail(index.segments)
    expect(head[0]!.startSec).toBe(0)
    expect(tail[0]!.startSec).toBeGreaterThanOrEqual(100)
    const read = vi.fn(async (_id: string, start: number, end: number) => new Uint8Array(data.subarray(start, end + 1)))
    streamMixDependencies.read = read
    const [a, b] = await Promise.all([
      streamMixAnalysis('abcdefghijk', new AbortController().signal), streamMixAnalysis('abcdefghijk', new AbortController().signal),
    ])
    expect(a).toEqual(b)
    expect(Math.abs(a!.bpm - 120)).toBeLessThanOrEqual(1)
    expect(a!.camelot).toBe('8B')
    expect(read).toHaveBeenCalledTimes(3)
    await streamMixAnalysis('abcdefghijk', new AbortController().signal)
    expect(read).toHaveBeenCalledTimes(3)
  }, 30_000)

  it('cancels when nobody waits and runs one song at a time', async () => {
    const signals: AbortSignal[] = []
    streamMixDependencies.read = (_id, _start, _end, signal) => new Promise((_, reject) => {
      signals.push(signal)
      signal.addEventListener('abort', () => reject(signal.reason), { once: true })
    })
    const first = new AbortController(), second = new AbortController()
    const a = streamMixAnalysis('aaaaaaaaaaa', first.signal), b = streamMixAnalysis('bbbbbbbbbbb', second.signal)
    const settled = Promise.allSettled([a, b])
    await vi.waitFor(() => expect(signals).toHaveLength(1))
    first.abort()
    await vi.waitFor(() => expect(signals).toHaveLength(2))
    expect(signals[0]!.aborted).toBe(true)
    second.abort()
    expect((await settled).map(item => item.status)).toEqual(['rejected', 'rejected'])
  })

  it('rejects malformed ids and does not cache failures', async () => {
    await expect(streamMixAnalysis('../x', new AbortController().signal)).rejects.toMatchObject({ code: 'INVALID_ID' })
    const read = vi.fn(async () => { throw new Error('offline') })
    streamMixDependencies.read = read
    await expect(streamMixAnalysis('abcdefghijk', new AbortController().signal)).rejects.toThrow('offline')
    await expect(streamMixAnalysis('abcdefghijk', new AbortController().signal)).rejects.toThrow('offline')
    expect(read).toHaveBeenCalledTimes(2)
  })
})

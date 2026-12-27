/**
 * Beat grid of one section of a song (its first or last ~45 s): exact tempo, and which beat starts the bar.
 * AutoMix only overlaps those two sections, so measuring them directly avoids extrapolating over minutes.
 * The whole section decides which beat is the first; the 20 s where songs really overlap set the exact tempo.
 * Twins: MixGrid.kt and MixGrid.swift; tests/fixtures/mix-grid-contract.json describes the shared test songs.
 */
export interface SectionGrid {
  /** Tempo with 0.01 precision. */
  bpm: number
  /** The first beat of a bar, the closest one to the middle of the mixing zone, in seconds from the section start. */
  downbeatSec: number
  /** 0..1: how clear the pulse is and how likely the first beat is the right one. 0.5 means 70 %. */
  confidence: number
}

const HOP = 128
const BANDS = [[30, 120], [120, 650], [650, 4000]] as const
const MIN_SECONDS = 12
/** The end of the section where songs overlap, whose tempo must be exact even when a band speeds up. */
const ZONE_SECONDS = 20
/** On-grid onset strength, in standard deviations of the envelope, that starts and completes the pulse credit. */
const PULSE_FLOOR = 0.5
const PULSE_SPAN = 1.0
/** Probability of the chosen first beat that starts and completes the bar credit. AutoMix asks for half of it: 70 %, tuned on a real library by ear. */
const BAR_FLOOR = 0.5
const BAR_SPAN = 0.4
/** Half beats in a 4/4 bar: the candidates for its start, so a loud off-beat bass cannot shift the grid by half a beat. */
const SLOTS = 8
/**
 * How much each cue, at each half beat of the bar, says that the bar starts at the first one. Fitted (softmax regression)
 * on generated arrangements with varied kick, snare, bass, chord and hat patterns, and checked on others. No cue may count
 * against the first beat, because real songs put cymbals and accents there.
 */
const BAR_WEIGHTS = [
  [1.70, 0.22, -0.88, -0.17, -0.47, 0.27, -0.40, -0.27], // kick
  [1.53, -1.63, 0.33, 0.06, 0.03, 0.34, -0.33, -0.31], // low mids
  [0.00, 0.31, -0.33, 0.17, 0.21, 0.27, 0.00, -0.63], // mids
  [0.00, -0.28, -0.28, 0.24, 1.22, 0.08, -0.77, -0.22], // highs
  [0.41, -0.51, 0.37, -0.34, 0.18, -0.42, 0.42, -0.11], // snare body
  [0.32, -0.27, -0.39, -0.25, -0.06, -0.14, 0.19, 0.60], // chord change
  [0.39, 0.15, -0.25, -0.14, -0.16, -0.19, 0.26, -0.06], // bass note change
] as const
/** `[cue, weight]` of a backbeat: how much both the second and the fourth beat stand out from the first and the third. */
const BACKBEAT_WEIGHTS = [[3, 1.46], [2, 0.84]] as const

const clamp = (value: number, low: number, high: number) => Math.min(high, Math.max(low, value))

/** Attacks per frame: rising energy in three bands. */
function onsetFlux(samples: Float32Array, sampleRate: number) {
  const frames = Math.floor(samples.length / HOP)
  const flux = new Float64Array(frames)
  let sumSq = 0
  for (let i = 0; i < samples.length; i++) { const s = samples[i]!; if (Number.isFinite(s)) sumSq += s * s }
  const scale = 1 / Math.max(1e-9, Math.sqrt(sumSq / Math.max(1, samples.length)))
  for (const [from, to] of BANDS) {
    const kLow = 1 - Math.exp(-2 * Math.PI * from / sampleRate), kHigh = 1 - Math.exp(-2 * Math.PI * to / sampleRate)
    const energy = new Float64Array(frames)
    let a = 0, b = 0, c = 0
    for (let i = 0; i < frames * HOP; i++) {
      const s = samples[i]!
      a += kHigh * ((Number.isFinite(s) ? s * scale : 0) - a)
      b += kHigh * (a - b)
      c += kLow * (b - c)
      energy[(i / HOP) | 0]! += (b - c) * (b - c)
    }
    const level = (t: number) => Math.log1p(30 * Math.sqrt((energy[t]! + energy[t - 1]!) / (2 * HOP)))
    for (let t = 4; t < frames; t++) flux[t]! += Math.max(0, level(t) - level(t - 2))
  }
  return { flux, fps: sampleRate / HOP }
}

/** The envelope without its mean and blurred over five frames, so a small timing error still scores. */
function smoothOnsets(flux: Float64Array) {
  const n = flux.length
  let mean = 0
  for (let t = 0; t < n; t++) mean += flux[t]! / n
  const smooth = new Float64Array(n)
  let variance = 0
  for (let t = 2; t < n - 2; t++) {
    smooth[t] = (flux[t - 2]! + 2 * flux[t - 1]! + 3 * flux[t]! + 2 * flux[t + 1]! + flux[t + 2]!) / 9 - mean
    variance += smooth[t]! * smooth[t]! / n
  }
  return { smooth, deviation: Math.sqrt(variance + 1e-12) }
}

/** Joint search of period and phase around a known tempo: the grid that collects the most attacks. */
function fitGrid({ smooth, deviation }: { smooth: Float64Array; deviation: number }, fps: number, approxBpm: number) {
  const n = smooth.length
  let best = { score: Number.NEGATIVE_INFINITY, bpm: approxBpm, phase: 0 }
  const scan = (from: number, to: number, step: number, phaseStep: number, around?: number) => {
    for (let bpm = from; bpm <= to; bpm += step) {
      const period = 60 * fps / bpm
      const lo = around === undefined ? 0 : around - 6, hi = around === undefined ? period : around + 6
      for (let phase = lo; phase < hi; phase += phaseStep) {
        let sum = 0, count = 0
        for (let x = phase < 0 ? phase + period : phase; x < n - 1; x += period) {
          const i = x | 0, f = x - i
          sum += smooth[i]! * (1 - f) + smooth[i + 1]! * f
          count++
        }
        if (count && sum / count > best.score) best = { score: sum / count, bpm, phase }
      }
    }
  }
  scan(approxBpm * 0.99, approxBpm * 1.01, approxBpm * 0.0005, 1)
  const coarse = best.bpm
  scan(coarse - approxBpm * 0.0005, coarse + approxBpm * 0.0005, approxBpm * 0.00005, 0.25, best.phase)
  return { bpm: best.bpm, phase: best.phase, period: 60 * fps / best.bpm, pulse: best.score / deviation }
}

/** Refits tempo and one known beat inside `from..to` (frames). The beat moves less than a fifth, so it keeps its identity. */
function refine(smooth: Float64Array, fps: number, bpm: number, beat: number, from: number, to: number) {
  const score = (period: number, anchor: number) => {
    let sum = 0, count = 0
    for (let x = anchor - Math.floor((anchor - from) / period) * period; x < to; x += period) {
      const i = x | 0, f = x - i
      sum += smooth[i]! * (1 - f) + smooth[i + 1]! * f
      count++
    }
    return count ? sum / count : 0
  }
  const reach = 60 * fps / bpm / 5
  let best = { score: Number.NEGATIVE_INFINITY, bpm, beat }
  const scan = (center: { bpm: number; beat: number }, span: number, step: number, move: number, moveStep: number) => {
    for (let ratio = -span; ratio <= span + 1e-9; ratio += step) {
      for (let shift = -move; shift <= move; shift += moveStep) {
        const tempo = center.bpm * (1 + ratio), anchor = center.beat + shift, value = score(60 * fps / tempo, anchor)
        if (value > best.score) best = { score: value, bpm: tempo, beat: anchor }
      }
    }
  }
  scan({ bpm, beat }, 0.015, 0.001, reach, 1)
  scan({ ...best }, 0.001, 0.0001, 1, 0.25)
  return best
}

/** Loudness per frame of one band. `to` 0 keeps everything above `from`. */
function bandLevel(samples: Float32Array, sampleRate: number, from: number, to: number, frames: number) {
  const kLow = 1 - Math.exp(-2 * Math.PI * from / sampleRate), kHigh = to ? 1 - Math.exp(-2 * Math.PI * to / sampleRate) : 1
  const level = new Float64Array(frames)
  let a = 0, b = 0, c = 0, d = 0
  for (let i = 0; i < frames * HOP; i++) {
    const s = samples[i]!
    a += kHigh * ((Number.isFinite(s) ? s : 0) - a)
    b += kHigh * (a - b)
    c += kLow * (b - c)
    d += kLow * (b - c - d)
    level[(i / HOP) | 0]! += (b - c - d) ** 2
  }
  for (let t = 0; t < frames; t++) level[t] = Math.sqrt(level[t]! / HOP)
  return level
}

/** The seven cues of `BAR_WEIGHTS` at every half beat. A change that cannot be measured is -1. */
function slotCues(samples: Float32Array, sampleRate: number, grid: { phase: number; period: number }, frames: number) {
  const half = grid.period / 2, slots: number[] = []
  for (let x = grid.phase % half; x < frames - 1; x += half) slots.push(x)
  const bands = ([[30, 110], [150, 600], [700, 4000], [5000, 0]] as const).map(([from, to]) => bandLevel(samples, sampleRate, from, to, frames))
  const [, , mids, highs] = bands as [Float64Array, Float64Array, Float64Array, Float64Array]
  // Notes are read at a quarter of the rate: nothing above 900 Hz is needed.
  const rate = sampleRate / 4, slow = new Float32Array(Math.floor(samples.length / 4))
  for (let i = 0; i < slow.length; i++) {
    const sum = samples[4 * i]! + samples[4 * i + 1]! + samples[4 * i + 2]! + samples[4 * i + 3]!
    slow[i] = Number.isFinite(sum) ? sum / 4 : 0
  }
  const slotSamples = half * HOP / 4, window = Math.round(Math.min(slotSamples * 1.7, rate * 0.5))
  const back = Math.round(window / slotSamples)
  const hann = Float64Array.from({ length: window }, (_, i) => 0.5 - 0.5 * Math.cos(2 * Math.PI * (i + 0.5) / window))
  const notes = (start: number, from: number, to: number) => {
    if (start < 0 || start + window > slow.length) return null
    const chroma = new Float64Array(12)
    for (let midi = from; midi <= to; midi++) {
      const coeff = 2 * Math.cos(2 * Math.PI * 440 * 2 ** ((midi - 69) / 12) / rate)
      let s1 = 0, s2 = 0
      for (let i = 0; i < window; i++) {
        const s0 = slow[start + i]! * hann[i]! + coeff * s1 - s2
        s2 = s1; s1 = s0
      }
      chroma[midi % 12]! += Math.sqrt(Math.max(0, s1 * s1 + s2 * s2 - coeff * s1 * s2))
    }
    const norm = Math.hypot(...chroma) || 1
    return chroma.map(value => value / norm)
  }
  const starts = slots.map(x => Math.round((x * HOP + 0.02 * sampleRate) / 4))
  const chords = starts.map(start => notes(start, 50, 81)), basses = starts.map(start => notes(start, 33, 50))
  const change = (list: (Float64Array | null)[], i: number) => {
    const before = list[i - back], after = list[i]
    if (!before || !after) return -1
    let dot = 0
    for (let c = 0; c < 12; c++) dot += before[c]! * after[c]!
    return Math.max(0, 1 - dot)
  }
  const cues = slots.map((x, i) => {
    const at = Math.round(x)
    const attacks = bands.map(level => {
      let rise = 0
      for (let t = Math.max(3, at - 3); t <= at + 4 && t < frames; t++) rise = Math.max(rise, level[t]! - Math.min(level[t - 2]!, level[t - 3]!))
      return rise
    })
    // A snare rings on after its attack; a hat or a chord attack does not.
    let ring = 0, before = 0
    for (let t = at + 6; t < at + 16; t++) ring += (mids[t] ?? 0) + (highs[t] ?? 0)
    for (let t = at - 10; t < at - 2; t++) before += (mids[t] ?? 0) + (highs[t] ?? 0)
    return [...attacks, Math.max(0, ring / 10 - before / 8), change(chords, i), change(basses, i)]
  })
  return { slots, cues }
}

/** Mean of one cue at each slot of the bar, as a relative difference from the overall mean. */
function barProfile(cues: number[][], cue: number) {
  const sum = new Float64Array(SLOTS), count = new Float64Array(SLOTS)
  cues.forEach((row, i) => { if (row[cue]! >= 0) { sum[i % SLOTS]! += row[cue]!; count[i % SLOTS]!++ } })
  let mean = 0
  for (let k = 0; k < SLOTS; k++) { sum[k]! /= Math.max(1, count[k]!); mean += sum[k]! / SLOTS }
  return sum.map(value => mean > 1e-5 ? clamp(value / mean - 1, -1, 4) : 0)
}

/** The slot where the bar starts, and its probability among the eight. */
function firstSlot(cues: number[][]) {
  const profiles = BAR_WEIGHTS.map((_, cue) => barProfile(cues, cue))
  const scores = Array.from({ length: SLOTS }, (_, slot) => {
    let score = 0
    BAR_WEIGHTS.forEach((weights, cue) => weights.forEach((weight, k) => { score += weight * profiles[cue]![(k + slot) % SLOTS]! }))
    for (const [cue, weight] of BACKBEAT_WEIGHTS) {
      const at = (k: number) => profiles[cue]![(k + slot) % SLOTS]!
      score += weight * (Math.min(at(2), at(6)) - Math.max(at(0), at(4)))
    }
    return score
  })
  const best = scores.indexOf(Math.max(...scores))
  return { index: best, probability: 1 / scores.reduce((sum, score) => sum + Math.exp(score - scores[best]!), 0) }
}

/** `edge`: the end of the section where the songs overlap. */
export function fitSectionGrid(samples: Float32Array, sampleRate: number, approxBpm: number, edge: 'start' | 'end'): SectionGrid | null {
  if (!(sampleRate > 0) || !(approxBpm > 0) || samples.length < sampleRate * MIN_SECONDS) return null
  const { flux, fps } = onsetFlux(samples, sampleRate)
  const onsets = smoothOnsets(flux)
  const grid = fitGrid(onsets, fps, approxBpm)
  const { slots, cues } = slotCues(samples, sampleRate, grid, flux.length)
  if (slots.length < 32) return null
  const first = firstSlot(cues)
  const pulse = clamp((grid.pulse - PULSE_FLOOR) / PULSE_SPAN, 0, 1)
  const bar = clamp((first.probability - BAR_FLOOR) / BAR_SPAN, 0, 1)
  const zone = Math.min(flux.length, ZONE_SECONDS * fps)
  const from = edge === 'start' ? 0 : flux.length - zone, to = Math.min(from + zone, flux.length - 1)
  const middle = (from + to) / 2
  let downbeat = slots[first.index]!
  for (let i = first.index; i < slots.length; i += SLOTS) if (Math.abs(slots[i]! - middle) < Math.abs(downbeat - middle)) downbeat = slots[i]!
  const local = refine(onsets.smooth, fps, grid.bpm, downbeat, from, to)
  return {
    bpm: Math.round(local.bpm * 100) / 100,
    downbeatSec: local.beat * HOP / sampleRate,
    confidence: Math.round(Math.min(pulse, bar) * 1000) / 1000,
  }
}

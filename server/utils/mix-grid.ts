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
  /** 0..1: how clear the pulse is and how much the first beat stands out from the other three. */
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
/** Lead of the first beat over the runner-up that starts and completes the bar credit. */
const BAR_FLOOR = 0.1
const BAR_SPAN = 0.5

const SNARE_WEIGHT = 2
/** How far the drums may prefer another beat over the chosen one before the confidence drops, and reaches zero. */
const CONFLICT_FLOOR = 0.2
const CONFLICT_SPAN = 0.4

const clamp = (value: number, low: number, high: number) => Math.min(high, Math.max(low, value))

/** Attacks per frame: rising energy in three bands (`flux`), in the kick band (`low`) and in the snare band (`high`). */
function onsetEnvelopes(samples: Float32Array, sampleRate: number) {
  const frames = Math.floor(samples.length / HOP)
  const flux = new Float64Array(frames), low = new Float64Array(frames), high = new Float64Array(frames)
  let sumSq = 0
  for (let i = 0; i < samples.length; i++) { const s = samples[i]!; if (Number.isFinite(s)) sumSq += s * s }
  const scale = 1 / Math.max(1e-9, Math.sqrt(sumSq / Math.max(1, samples.length)))
  BANDS.forEach(([from, to], band) => {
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
    for (let t = 4; t < frames; t++) {
      const rise = Math.max(0, level(t) - level(t - 2))
      flux[t]! += rise
      if (band === 0) low[t] = rise
      if (band === 2) high[t] = rise
    }
  })
  return { flux, low, high, fps: sampleRate / HOP }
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

/** Per beat: how much the harmony changed from the previous one, and how strong the kick and the snare are. */
function beatFeatures(samples: Float32Array, sampleRate: number, low: Float64Array, high: Float64Array, grid: { phase: number; period: number }) {
  const beats: number[] = []
  const window = Math.min(Math.round(grid.period * HOP * 0.85), Math.round(sampleRate * 0.37))
  for (let x = grid.phase; x * HOP + sampleRate * 0.06 + window < samples.length; x += grid.period) if (x >= 0) beats.push(x)
  const hann = new Float64Array(window)
  for (let i = 0; i < window; i++) hann[i] = 0.5 - 0.5 * Math.cos(2 * Math.PI * i / window)
  const change = new Float64Array(beats.length), kick = new Float64Array(beats.length), snare = new Float64Array(beats.length)
  let previous: Float64Array | undefined
  beats.forEach((beat, index) => {
    const start = Math.round(beat * HOP + 0.06 * sampleRate)
    const chroma = new Float64Array(12)
    for (let midi = 45; midi <= 81; midi++) {
      const coeff = 2 * Math.cos(2 * Math.PI * 440 * 2 ** ((midi - 69) / 12) / sampleRate)
      let s1 = 0, s2 = 0
      for (let i = 0; i < window; i++) {
        const s = samples[start + i]!
        const s0 = (Number.isFinite(s) ? s * hann[i]! : 0) + coeff * s1 - s2
        s2 = s1; s1 = s0
      }
      chroma[midi % 12]! += Math.sqrt(Math.max(0, s1 * s1 + s2 * s2 - coeff * s1 * s2))
    }
    const norm = Math.hypot(...chroma) || 1
    let dot = 0
    for (let c = 0; c < 12; c++) { chroma[c]! /= norm; if (previous) dot += chroma[c]! * previous[c]! }
    change[index] = previous ? Math.max(0, 1 - dot) : 0
    previous = chroma
    const at = Math.round(beat)
    for (let d = -3; d <= 5; d++) {
      kick[index] = Math.max(kick[index]!, low[at + d] ?? 0)
      snare[index] = Math.max(snare[index]!, high[at + d] ?? 0)
    }
  })
  return { beats, change, kick, snare }
}

/** Mean of a feature on each beat of a bar of `size` beats, as a relative difference from the overall mean. */
function barProfile(values: Float64Array, size: number) {
  const sum = new Float64Array(size), count = new Float64Array(size)
  for (let i = 1; i < values.length; i++) { sum[i % size]! += values[i]!; count[i % size]!++ }
  let mean = 0
  for (let k = 0; k < size; k++) { sum[k]! /= Math.max(1, count[k]!); mean += sum[k]! / size }
  return sum.map(value => (value - mean) / (mean + 1e-6))
}

/** Chords tend to change on the first beat and the kick to mark it; the snare marks the second and the fourth. */
function firstBeat(features: { change: Float64Array; kick: Float64Array; snare: Float64Array }, size: number) {
  const harmony = barProfile(features.change, size), kick = barProfile(features.kick, size), snare = barProfile(features.snare, size)
  const drums = kick.map((value, k) => 0.5 * value - SNARE_WEIGHT * snare[k]!)
  const score = harmony.map((value, k) => value + drums[k]!)
  let best = 0
  for (let k = 1; k < size; k++) if (score[k]! > score[best]!) best = k
  let second = Number.NEGATIVE_INFINITY
  for (let k = 0; k < size; k++) if (k !== best) second = Math.max(second, score[k]!)
  return { index: best, margin: score[best]! - second, conflict: Math.max(...drums) - drums[best]! }
}

/** `edge`: the end of the section where the songs overlap. */
export function fitSectionGrid(samples: Float32Array, sampleRate: number, approxBpm: number, edge: 'start' | 'end'): SectionGrid | null {
  if (!(sampleRate > 0) || !(approxBpm > 0) || samples.length < sampleRate * MIN_SECONDS) return null
  const { flux, low, high, fps } = onsetEnvelopes(samples, sampleRate)
  const onsets = smoothOnsets(flux)
  const grid = fitGrid(onsets, fps, approxBpm)
  const features = beatFeatures(samples, sampleRate, low, high, grid)
  const { beats } = features
  if (beats.length < 16) return null
  const four = firstBeat(features, 4), three = firstBeat(features, 3)
  const pulse = clamp((grid.pulse - PULSE_FLOOR) / PULSE_SPAN, 0, 1)
  // Only 4/4: a song that groups better in threes gets no confidence at all.
  const bar = three.margin > four.margin ? 0 : clamp((four.margin - BAR_FLOOR) / BAR_SPAN, 0, 1)
  // Chords and drums that point at different beats make the bar a guess.
  const agreement = 1 - clamp((four.conflict - CONFLICT_FLOOR) / CONFLICT_SPAN, 0, 1)
  const zone = Math.min(flux.length, ZONE_SECONDS * fps)
  const from = edge === 'start' ? 0 : flux.length - zone, to = Math.min(from + zone, flux.length - 1)
  const middle = (from + to) / 2
  let downbeat = beats[four.index]!
  for (let i = four.index; i < beats.length; i += 4) if (Math.abs(beats[i]! - middle) < Math.abs(downbeat - middle)) downbeat = beats[i]!
  const local = refine(onsets.smooth, fps, grid.bpm, downbeat, from, to)
  return {
    bpm: Math.round(local.bpm * 100) / 100,
    downbeatSec: local.beat * HOP / sampleRate,
    confidence: Math.round(Math.min(pulse, bar, agreement) * 1000) / 1000,
  }
}

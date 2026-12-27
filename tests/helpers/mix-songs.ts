/** Deterministic songs with a known beat grid. The fixture stores only these parameters, never audio. */
export interface SongSpec {
  name: string
  bpm: number
  /** Second of the first beat, which is the first beat of a bar. */
  first: number
  style: 'club' | 'rock' | 'minor' | 'sparse' | 'pad' | 'noise'
  beatsPerBar?: number
  /** Beats between chord changes; 0 keeps one chord. Defaults to one bar. */
  chordEvery?: number
  /** Beats by which chords arrive early. */
  push?: number
  /** Level of the noise that masks the music. */
  mask?: number
  /** Relative tempo wander. */
  drift?: number
  seed: number
  durationSec: number
  /** Linear fade to silence that starts at this second. */
  fadeFrom?: number
}

const CHORDS = { major: [130.81, 196, 220, 174.61], minor: [220, 174.61, 130.81, 196] }

export function synthesizeSong(spec: SongSpec, sampleRate = 22050): { pcm: Float32Array; beats: number[] } {
  const pcm = new Float32Array(Math.round(sampleRate * spec.durationSec))
  let state = spec.seed
  const noise = () => { state = (state * 16807) % 2147483647; return (state / 2147483647) * 2 - 1 }
  const beats: number[] = []
  const perBar = spec.beatsPerBar ?? 4
  const roots = spec.style === 'minor' ? CHORDS.minor : CHORDS.major
  if (spec.style === 'noise') {
    for (let i = 0; i < pcm.length; i++) pcm[i] = 0.2 * noise()
    return { pcm, beats }
  }
  let at = spec.first
  for (let b = 0; at < spec.durationSec; b++) {
    beats.push(at)
    const period = 60 / (spec.bpm * (1 + (spec.drift ?? 0) * Math.sin(b / 40)))
    const beat = b % perBar, start = Math.round(at * sampleRate)
    if (spec.style !== 'pad') {
      const kick = perBar === 3 || spec.style === 'sparse' ? beat === 0 : spec.style === 'rock' ? beat === 0 || beat === 2 : true
      const human = spec.style === 'rock' ? Math.round(noise() * 0.006 * sampleRate) : 0
      for (let i = 0; i < sampleRate * 0.25; i++) {
        const j = start + human + i
        if (j < 0 || j >= pcm.length) continue
        const t = i / sampleRate
        if (kick) pcm[j]! += 0.55 * Math.exp(-18 * t) * Math.sin(2 * Math.PI * (55 * t + 2 * (1 - Math.exp(-30 * t))))
        if (perBar === 3 ? beat !== 0 : beat === 1 || beat === 3) pcm[j]! += 0.3 * Math.exp(-25 * t) * noise()
      }
      const hat = Math.round((at + period / 2) * sampleRate)
      for (let i = 0; i < sampleRate * 0.05 && hat + i < pcm.length; i++) pcm[hat + i]! += 0.12 * Math.exp(-80 * i / sampleRate) * noise()
    }
    const every = spec.style === 'pad' ? 0 : spec.chordEvery ?? perBar
    for (let i = 0; i < period * sampleRate && start + i < pcm.length; i++) {
      const root = every ? roots[Math.floor((b + i / (period * sampleRate) + (spec.push ?? 0)) / every) % 4]! : 220
      const t = (start + i) / sampleRate
      pcm[start + i]! += 0.06 * (Math.sin(2 * Math.PI * root * t) + Math.sin(2 * Math.PI * root * 1.2 * t) + Math.sin(2 * Math.PI * root * 1.5 * t))
    }
    at += period
  }
  if (spec.mask) for (let i = 0; i < pcm.length; i++) pcm[i]! += spec.mask * noise()
  if (spec.fadeFrom !== undefined) {
    for (let i = Math.round(spec.fadeFrom * sampleRate); i < pcm.length; i++) {
      pcm[i]! *= Math.max(0, 1 - (i / sampleRate - spec.fadeFrom) / (spec.durationSec - spec.fadeFrom))
    }
  }
  return { pcm, beats }
}

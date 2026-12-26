import { describe, expect, it } from 'vitest'
import fixture from '../fixtures/mix-grid-contract.json'
import { synthesizeSong, type SongSpec } from '../helpers/mix-songs'
import { arrangeSong } from '../helpers/mix-arrangements'
import { fitSectionGrid } from '../../server/utils/mix-grid'
import { analyzeHeadAndTailForMix, analyzePcmForMix } from '../../server/utils/mix-scan'
import { MIN_GRID_CONFIDENCE } from '../../shared/utils/mix-analysis'
import type { TrackMixAnalysis } from '../../shared/types/music'

const RATE = 22050
type Song = SongSpec & { mixes: boolean; ambiguous?: boolean }
const songs = fixture.songs as Song[]

/** Worst distance from the measured beats to the real ones where the songs overlap, and which beat of the bar was chosen. */
function check(beats: number[], perBar: number, bpm: number, downbeatSec: number, from: number, to: number) {
  const nearest = (at: number) => beats.reduce((best, beat, i) => Math.abs(beat - at) < Math.abs(beats[best]! - at) ? i : best, 0)
  let worst = 0
  for (let k = -80; k <= 80; k++) {
    const at = downbeatSec + k * 60 / bpm
    if (at >= from + 0.5 && at <= to - 0.5) worst = Math.max(worst, Math.abs(beats[nearest(at)]! - at) * 1000)
  }
  return { worst, beat: nearest(downbeatSec) % perBar }
}

function expectGrids(song: Song, analysis: TrackMixAnalysis, beats: number[], lead = 0, trail = 0) {
  for (const [bpm, downbeatMs, confidence, from, to] of [
    [analysis.introBpm, analysis.introDownbeatMs, analysis.introGridConfidence, Math.max(lead, song.first), 20],
    [analysis.outroBpm, analysis.outroDownbeatMs, analysis.outroGridConfidence, song.durationSec - 20, song.durationSec - trail],
  ] as const) {
    const sure = confidence! >= MIN_GRID_CONFIDENCE
    if (!song.ambiguous) expect(sure, `${song.name} ${from}`).toBe(song.mixes)
    if (!sure) continue
    const { worst, beat } = check(beats, song.beatsPerBar ?? 4, bpm!, downbeatMs! / 1000, from, to)
    expect(worst, `${song.name} ${from}`).toBeLessThan(fixture.maxBeatErrorMs)
    if (song.push !== 1) expect(beat, `${song.name} ${from}`).toBe(0)
  }
}

describe('beat grid of both ends', () => {
  it.each(songs)('$name', song => {
    const { pcm, beats } = synthesizeSong(song)
    expectGrids(song, analyzePcmForMix(pcm, RATE, 1)!, beats)
    const at = song.durationSec - 45
    expectGrids(song, analyzeHeadAndTailForMix(pcm.slice(0, 45 * RATE), pcm.slice(at * RATE), at, song.durationSec, RATE, 1)!, beats)
  })

  it('ignores silence around the music', () => {
    const { pcm, beats } = synthesizeSong({ ...songs[0]!, durationSec: 100 })
    const padded = new Float32Array(107 * RATE)
    padded.set(pcm, 3 * RATE)
    const analysis = analyzePcmForMix(padded, RATE, 1)!
    expectGrids({ ...songs[0]!, durationSec: 107 }, analysis, beats.map(beat => beat + 3), 3, 4)
    expect(Math.abs(analysis.audibleEndMs! - 103_000)).toBeLessThan(150)
  })

  it('needs enough audio and a tempo', () => {
    expect(fitSectionGrid(new Float32Array(11 * RATE), RATE, 120, 'start')).toBeNull()
    expect(fitSectionGrid(new Float32Array(20 * RATE), RATE, 0, 'end')).toBeNull()
    const broken = new Float32Array(20 * RATE).fill(Number.NaN)
    expect(fitSectionGrid(broken, RATE, 120, 'end')!.confidence).toBe(0)
  })
})

describe('varied arrangements', () => {
  const { firstSeed, count, minAccepted, waltzes } = fixture.arrangements
  const measure = (seed: number, perBar?: number) => {
    const { spec, pcm } = arrangeSong(seed, perBar), grid = fitSectionGrid(pcm, RATE, spec.bpm * 1.001, seed % 2 ? 'end' : 'start')!
    const beat = (grid.downbeatSec - spec.first) * spec.bpm / 60
    return { seed, sure: grid.confidence >= MIN_GRID_CONFIDENCE, away: Math.abs(beat - Math.round(beat / 4) * 4) }
  }

  it('is right whenever it is sure', () => {
    const sure = Array.from({ length: count }, (_, i) => measure(firstSeed + i)).filter(song => song.sure)
    expect(sure.filter(song => song.away > 0.06)).toEqual([])
    expect(sure.length).toBeGreaterThanOrEqual(minAccepted)
  }, 60_000)

  it('is not sure about a waltz', () => {
    expect(Array.from({ length: waltzes }, (_, i) => measure(firstSeed + i, 3)).filter(song => song.sure)).toEqual([])
  }, 60_000)
})

describe('audible end', () => {
  // A linear fade is 15 dB down when 17.8 % of the level is left.
  it.each([5, 20])('finds where a %i s fade stops being heard', seconds => {
    const from = 120 - seconds
    const { pcm } = synthesizeSong({ name: '', bpm: 126, first: 0.4, style: 'club', seed: 5, durationSec: 120, fadeFrom: from })
    const real = (from + seconds * (1 - 10 ** (-15 / 20))) * 1000
    for (const analysis of [analyzePcmForMix(pcm, RATE, 1)!, analyzeHeadAndTailForMix(pcm.slice(0, 45 * RATE), pcm.slice(75 * RATE), 75, 120, RATE, 1)!]) {
      expect(Math.abs(analysis.audibleEndMs! - real)).toBeLessThan(300)
      expect(analysis.outroFadeStartMs!).toBeLessThanOrEqual(analysis.audibleEndMs!)
    }
  })

  it.each(fixture.endings)('$name', ({ gain, fadeStartSec, audibleEndSec }) => {
    const { pcm } = synthesizeSong({ name: '', bpm: 126, first: 0.4, style: 'club', seed: 5, durationSec: 120 })
    for (let i = 0; i < pcm.length; i++) {
      const t = i / RATE, k = gain.findLastIndex(([at]) => at! <= t)
      if (k < 0) continue
      const [t0, g0] = gain[k]!, [t1, g1] = gain[k + 1] ?? [t0! + 1, g0]
      pcm[i]! *= g0! + (g1! - g0!) * Math.min(1, (t - t0!) / (t1! - t0!))
    }
    for (const analysis of [analyzePcmForMix(pcm, RATE, 1)!, analyzeHeadAndTailForMix(pcm.slice(0, 45 * RATE), pcm.slice(75 * RATE), 75, 120, RATE, 1)!]) {
      expect(Math.abs(analysis.outroFadeStartMs! - fadeStartSec * 1000)).toBeLessThan(700)
      expect(Math.abs(analysis.audibleEndMs! - audibleEndSec * 1000)).toBeLessThan(700)
    }
  })

  it('is the end of the song when it stops at full level', () => {
    const { pcm } = synthesizeSong({ name: '', bpm: 126, first: 0.4, style: 'club', seed: 5, durationSec: 90 })
    expect(analyzePcmForMix(pcm, RATE, 1)!.audibleEndMs).toBeGreaterThan(89_700)
  })
})

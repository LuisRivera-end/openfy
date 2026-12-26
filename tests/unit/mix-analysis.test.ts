import { describe, expect, it } from 'vitest'
import {
  ALIGN_GIVE_UP_SECONDS,
  BEATMATCH_BARS,
  BEATMATCH_MAX_DIFF,
  DEFAULT_CROSSFADE_SECONDS,
  DEFAULT_SMART_DURATION,
  DEFAULT_TRANSITION_MODE,
  ENDING_SAMPLE_MS,
  EndingWatch,
  FADE_OUT_MIN_SECONDS,
  MAX_UNSYNCED_SECONDS,
  GAPLESS_PRELOAD_SECONDS,
  MAX_CROSSFADE_SECONDS,
  MAX_SMART_OUTRO_WINDOW_SECONDS,
  MIN_BPM_CONFIDENCE,
  MIN_CROSSFADE_SECONDS,
  MIN_GRID_CONFIDENCE,
  MIN_KEY_CONFIDENCE,
  MIN_SMART_DURATION_SECONDS,
  PRELOAD_LEAD_SECONDS,
  RATE_RECOVER_SECONDS,
  UNANALYZED_PRELOAD_SECONDS,
  alignmentRate,
  bpmCompatibilityScore,
  bpmMatch,
  camelotCompatibilityScore,
  camelotDistance,
  computeTransitionPlan,
  equalPowerGains,
  isAlbumContinuation,
  mixLogText,
  nextShuffleMode,
  normalizeShuffleMode,
  parseCamelot,
  sanitizeCrossfadeSeconds,
  sanitizeSmartDuration,
  sanitizeTransitionMode,
  shouldAnalyzeStream,
  trackCompatibilityScore,
  watchedEndingPlan,
} from '../../shared/utils/mix-analysis'
import type { ShuffleMode, TransitionMode } from '../../shared/types/music'
import fixture from '../fixtures/mix-contract.json'

describe('beatmatched endings', () => {
  it('never drops the outgoing song before its audible end, wherever the bar falls', () => {
    const base = { bpm: 137, beatOffsetMs: 0, camelot: '4A', bpmConfidence: 0.9, keyConfidence: 0.9, analyzedAt: 1 }
    for (let shift = 0; shift < 1752; shift += 73) {
      const plan = computeTransitionPlan(
        { durationSec: 200, analysis: { ...base, outroFadeStartMs: 198300, audibleEndMs: 198900, outroBpm: 137, outroDownbeatMs: 170000 + shift, outroGridConfidence: 0.8 } },
        { durationSec: 180, analysis: { ...base, introBpm: 137, introDownbeatMs: 300, introGridConfidence: 0.8 } },
        { mode: 'automix', crossfadeSeconds: 6, smartDuration: true },
      )
      expect(plan.kind).toBe('beatmatch')
      expect(plan.outgoingStartSec + plan.durationSec).toBeCloseTo(198.9, 6)
      // The hold is exactly the time added to a whole number of bars.
      const planned = plan.durationSec * (1 - plan.outHold) / (240 / 137)
      expect(planned).toBeCloseTo(Math.round(planned), 6)
    }
  })
})

describe('shared mix-analysis contract', () => {
  it.each(fixture.streamAnalysis)('streaming analysis: $mode on $network', ({ analyze, ...options }) => {
    expect(shouldAnalyzeStream(options as Parameters<typeof shouldAnalyzeStream>[0])).toBe(analyze)
  })

  it('pins constants', () => {
    expect(DEFAULT_TRANSITION_MODE).toBe(fixture.constants.defaultTransitionMode)
    expect(DEFAULT_CROSSFADE_SECONDS).toBe(fixture.constants.defaultCrossfadeSeconds)
    expect(MIN_CROSSFADE_SECONDS).toBe(fixture.constants.minCrossfadeSeconds)
    expect(MAX_CROSSFADE_SECONDS).toBe(fixture.constants.maxCrossfadeSeconds)
    expect(BEATMATCH_MAX_DIFF).toBe(fixture.constants.beatmatchMaxDiff)
    expect(PRELOAD_LEAD_SECONDS).toBe(fixture.constants.preloadLeadSeconds)
    expect(DEFAULT_SMART_DURATION).toBe(fixture.constants.defaultSmartDuration)
    expect(MIN_SMART_DURATION_SECONDS).toBe(fixture.constants.minSmartDurationSeconds)
    expect(MAX_SMART_OUTRO_WINDOW_SECONDS).toBe(fixture.constants.maxSmartOutroWindowSeconds)
    expect(MIN_BPM_CONFIDENCE).toBe(fixture.constants.minBpmConfidence)
    expect(MIN_KEY_CONFIDENCE).toBe(fixture.constants.minKeyConfidence)
    expect(RATE_RECOVER_SECONDS).toBe(fixture.constants.rateRecoverSeconds)
    expect(GAPLESS_PRELOAD_SECONDS).toBe(fixture.constants.gaplessPreloadSeconds)
    expect(MIN_GRID_CONFIDENCE).toBe(fixture.constants.minGridConfidence)
    expect([...BEATMATCH_BARS]).toEqual(fixture.constants.beatmatchBars)
    expect(FADE_OUT_MIN_SECONDS).toBe(fixture.constants.fadeOutMinSeconds)
    expect(MAX_UNSYNCED_SECONDS).toBe(fixture.constants.maxUnsyncedSeconds)
    expect(UNANALYZED_PRELOAD_SECONDS).toBe(fixture.constants.unanalyzedPreloadSeconds)
    expect(ENDING_SAMPLE_MS).toBe(fixture.constants.endingSampleMs)
  })

  it('computes Camelot distances and compatibility scores matching the fixture', () => {
    for (const c of fixture.camelotDistance) {
      expect(camelotDistance(c.a, c.b), c.name).toBe(c.expectedDistance)
      expect(camelotCompatibilityScore(c.a, c.b), c.name).toBeCloseTo(c.expectedScore, 9)
    }
    expect(parseCamelot('08a')).toEqual({ number: 8, letter: 'A' })
    expect(parseCamelot('12B')).toEqual({ number: 12, letter: 'B' })
    expect(parseCamelot('012A')).toBeNull()
    expect(parseCamelot('8C')).toBeNull()
  })

  it('computes BPM match and compatibility scores matching the fixture', () => {
    for (const c of fixture.bpmCompatibility) {
      if (typeof c.fromBpm === 'number' && typeof c.toBpm === 'number' && c.expectedMatch) {
        const match = bpmMatch(c.fromBpm, c.toBpm)!
        expect(match, c.name).not.toBeNull()
        expect(match.matchedToBpm, c.name).toBeCloseTo(c.expectedMatch.matchedToBpm, 9)
        expect(match.ratio, c.name).toBeCloseTo(c.expectedMatch.ratio, 9)
        expect(match.diffFraction, c.name).toBeCloseTo(c.expectedMatch.diffFraction, 9)
      } else if (typeof c.fromBpm === 'number' && typeof c.toBpm === 'number') {
        expect(bpmMatch(c.fromBpm, c.toBpm), c.name).toBeNull()
      }
      expect(bpmCompatibilityScore(c.fromBpm, c.toBpm), c.name).toBeCloseTo(c.expectedScore, 9)
    }
  })

  it('computes transition plans matching the fixture', () => {
    for (const c of fixture.transitionPlans) {
      const plan = computeTransitionPlan(c.outgoing, c.incoming, {
        mode: c.options.mode as TransitionMode,
        crossfadeSeconds: c.options.crossfadeSeconds,
        inOrder: 'inOrder' in c.options ? c.options.inOrder : undefined,
      })
      expect(plan.kind, c.name).toBe(c.expected.kind)
      expect(plan.durationSec, c.name).toBeCloseTo(c.expected.durationSec, 9)
      expect(plan.outgoingStartSec, c.name).toBeCloseTo(c.expected.outgoingStartSec, 9)
      expect(plan.incomingStartSec, c.name).toBeCloseTo(c.expected.incomingStartSec, 9)
      expect(plan.bassSwap, c.name).toBe(c.expected.bassSwap)
      expect(plan.initialPlaybackRate, c.name).toBeCloseTo(c.expected.initialPlaybackRate, 9)
      expect(plan.targetPlaybackRate, c.name).toBeCloseTo(c.expected.targetPlaybackRate, 9)
      expect(plan.preloadLeadSec, c.name).toBeCloseTo(c.expected.preloadLeadSec, 9)
      expect(plan.compatibilityScore, c.name).toBeCloseTo(c.expected.compatibilityScore, 9)
      expect(plan.outCurvePower, c.name).toBeCloseTo(c.expected.outCurvePower, 9)
      expect(plan.inCurvePower, c.name).toBeCloseTo(c.expected.inCurvePower, 9)
      expect(plan.rateHoldSec, c.name).toBeCloseTo(c.expected.rateHoldSec, 9)
      expect(plan.rateRecoverSec, c.name).toBeCloseTo(c.expected.rateRecoverSec, 9)
      expect(plan.outHold, c.name).toBe(c.expected.outHold)
      expect(plan.watchEnding, c.name).toBe(c.expected.watchEnding)
      expect(plan.reason, c.name).toBe(c.expected.reason)
    }
  })

  it('computes smart transition plans with energy contours and asymmetric curves matching the fixture', () => {
    for (const c of fixture.smartTransitionPlans) {
      const plan = computeTransitionPlan(c.outgoing, c.incoming, {
        mode: c.options.mode as TransitionMode,
        crossfadeSeconds: c.options.crossfadeSeconds,
        smartDuration: c.options.smartDuration,
        inOrder: 'inOrder' in c.options ? c.options.inOrder : undefined,
      })
      expect(plan.kind, c.name).toBe(c.expected.kind)
      expect(plan.durationSec, c.name).toBeCloseTo(c.expected.durationSec, 9)
      expect(plan.outgoingStartSec, c.name).toBeCloseTo(c.expected.outgoingStartSec, 9)
      expect(plan.incomingStartSec, c.name).toBeCloseTo(c.expected.incomingStartSec, 9)
      expect(plan.bassSwap, c.name).toBe(c.expected.bassSwap)
      expect(plan.initialPlaybackRate, c.name).toBeCloseTo(c.expected.initialPlaybackRate, 9)
      expect(plan.targetPlaybackRate, c.name).toBeCloseTo(c.expected.targetPlaybackRate, 9)
      expect(plan.preloadLeadSec, c.name).toBeCloseTo(c.expected.preloadLeadSec, 9)
      expect(plan.compatibilityScore, c.name).toBeCloseTo(c.expected.compatibilityScore, 9)
      expect(plan.outCurvePower, c.name).toBeCloseTo(c.expected.outCurvePower, 9)
      expect(plan.inCurvePower, c.name).toBeCloseTo(c.expected.inCurvePower, 9)
      expect(plan.rateHoldSec, c.name).toBeCloseTo(c.expected.rateHoldSec, 9)
      expect(plan.rateRecoverSec, c.name).toBeCloseTo(c.expected.rateRecoverSec, 9)
      expect(plan.outHold, c.name).toBe(c.expected.outHold)
      expect(plan.watchEnding, c.name).toBe(c.expected.watchEnding)
      expect(plan.reason, c.name).toBe(c.expected.reason)
    }
  })

  it('computes equal-power crossfade gains (linear and curved) matching the fixture and clamps bad inputs', () => {
    for (const point of fixture.equalPower) {
      const gains = equalPowerGains(point.progress)
      expect(gains.outGain).toBeCloseTo(point.outGain, 9)
      expect(gains.inGain).toBeCloseTo(point.inGain, 9)
      expect(gains.outGain * gains.outGain + gains.inGain * gains.inGain).toBeCloseTo(1, 12)
      expect(equalPowerGains(point.progress, 1, 1)).toEqual(gains)
    }
    for (const point of fixture.equalPowerCurved) {
      const gains = equalPowerGains(point.progress, point.outCurvePower, point.inCurvePower)
      expect(gains.outGain).toBeCloseTo(point.outGain, 9)
      expect(gains.inGain).toBeCloseTo(point.inGain, 9)
    }
    expect(equalPowerGains(-2)).toEqual({ outGain: 1, inGain: 0 })
    expect(equalPowerGains(Number.NaN)).toEqual({ outGain: 1, inGain: 0 })
    expect(equalPowerGains(0.5, Number.NaN, Number.POSITIVE_INFINITY)).toEqual(equalPowerGains(0.5))
    expect(equalPowerGains(2).inGain).toBeCloseTo(1, 12)
  })

  it('normalizes and cycles shuffle modes and transition settings matching the fixture', () => {
    for (const c of fixture.shuffleModes.normalize) {
      expect(normalizeShuffleMode(c.mode, c.legacyShuffle)).toBe(c.expected)
    }
    for (const c of fixture.shuffleModes.cycle) {
      expect(nextShuffleMode(c.current as ShuffleMode)).toBe(c.next)
    }
    for (const c of fixture.transitionSettings.modeSanitize) {
      expect(sanitizeTransitionMode(c.input)).toBe(c.expected)
    }
    for (const c of fixture.transitionSettings.crossfadeSanitize) {
      expect(sanitizeCrossfadeSeconds(c.input)).toBe(c.expected)
    }
    for (const c of fixture.transitionSettings.smartDurationSanitize) {
      expect(sanitizeSmartDuration(c.input)).toBe(c.expected)
    }
    expect(sanitizeSmartDuration(undefined)).toBe(DEFAULT_SMART_DURATION)
    expect(sanitizeCrossfadeSeconds(Number.NaN)).toBe(DEFAULT_CROSSFADE_SECONDS)
    expect(sanitizeCrossfadeSeconds(Infinity)).toBe(DEFAULT_CROSSFADE_SECONDS)
  })

  it('handles partial analysis and cue-point edge cases cleanly', () => {
    expect(trackCompatibilityScore(null, null)).toBe(0.5)
    expect(trackCompatibilityScore(
      { bpm: 120, beatOffsetMs: 0, camelot: 'bad', analyzedAt: 1 },
      { bpm: 120, beatOffsetMs: 0, camelot: '8A', analyzedAt: 1 },
    )).toBeCloseTo(0.55 * 1 + 0.45 * 0.5, 9)

    // A long silence after the music: the mix ends where the music does, not inside the silence
    const earlyCue = computeTransitionPlan(
      { durationSec: 200, analysis: { bpm: 120, beatOffsetMs: 0, camelot: '8A', outroStartMs: 175000, analyzedAt: 1 } },
      { durationSec: 180, analysis: { bpm: 120, beatOffsetMs: 0, camelot: '8A', introEndMs: 25000, analyzedAt: 1 } },
      { mode: 'automix', crossfadeSeconds: 8 },
    )
    expect(earlyCue.outgoingStartSec).toBe(171)
    expect(earlyCue.durationSec).toBe(4)
    // introEndMs > 20s is ignored -> 0
    expect(earlyCue.incomingStartSec).toBe(0)

    // Both confidences below threshold -> neutral 0.5
    expect(trackCompatibilityScore(
      { bpm: 120, beatOffsetMs: 0, camelot: '8A', bpmConfidence: 0.2, keyConfidence: 0.2, analyzedAt: 1 },
      { bpm: 120, beatOffsetMs: 0, camelot: '8A', bpmConfidence: 0.9, keyConfidence: 0.9, analyzedAt: 1 },
    )).toBe(0.5)

    // Exact confidence threshold (0.35) is treated as reliable
    expect(trackCompatibilityScore(
      { bpm: 120, beatOffsetMs: 0, camelot: '8A', bpmConfidence: MIN_BPM_CONFIDENCE, keyConfidence: MIN_KEY_CONFIDENCE, analyzedAt: 1 },
      { bpm: 120, beatOffsetMs: 0, camelot: '8A', bpmConfidence: MIN_BPM_CONFIDENCE, keyConfidence: MIN_KEY_CONFIDENCE, analyzedAt: 1 },
    )).toBe(1)
  })

  it('detects continuous album transitions with isAlbumContinuation', () => {
    expect(isAlbumContinuation(
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 1 },
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 2 },
    )).toBe(true)

    // Omitted or non-positive disc defaults to 1
    expect(isAlbumContinuation(
      { durationSec: 200, albumId: 'alb-1', disc: null, trackNumber: 4 },
      { durationSec: 200, albumId: 'alb-1', disc: 0, trackNumber: 5 },
    )).toBe(true)

    // Next disc starting at track 1
    expect(isAlbumContinuation(
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 10 },
      { durationSec: 200, albumId: 'alb-1', disc: 2, trackNumber: 1 },
    )).toBe(true)

    // Next disc not starting at track 1 -> false
    expect(isAlbumContinuation(
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 10 },
      { durationSec: 200, albumId: 'alb-1', disc: 2, trackNumber: 2 },
    )).toBe(false)

    // Skipped disc -> false
    expect(isAlbumContinuation(
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 10 },
      { durationSec: 200, albumId: 'alb-1', disc: 3, trackNumber: 1 },
    )).toBe(false)

    // Non-consecutive, same, or reversed track numbers -> false
    expect(isAlbumContinuation(
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 2 },
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 4 },
    )).toBe(false)
    expect(isAlbumContinuation(
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 2 },
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 2 },
    )).toBe(false)
    expect(isAlbumContinuation(
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 3 },
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 2 },
    )).toBe(false)

    // Missing, empty, or different albumId -> false
    expect(isAlbumContinuation(
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 1 },
      { durationSec: 200, albumId: 'alb-2', disc: 1, trackNumber: 2 },
    )).toBe(false)
    expect(isAlbumContinuation(
      { durationSec: 200, albumId: '', disc: 1, trackNumber: 1 },
      { durationSec: 200, albumId: '', disc: 1, trackNumber: 2 },
    )).toBe(false)
    expect(isAlbumContinuation(
      { durationSec: 200, trackNumber: 1 },
      { durationSec: 200, trackNumber: 2 },
    )).toBe(false)

    // Invalid trackNumber (non-integer or <= 0) -> false
    expect(isAlbumContinuation(
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 0 },
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 1 },
    )).toBe(false)
    expect(isAlbumContinuation(
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 1.5 },
      { durationSec: 200, albumId: 'alb-1', disc: 1, trackNumber: 2.5 },
    )).toBe(false)
  })

  it('keeps every plan inside the audible part and on the bar (properties, not fixture values)', () => {
    let beats = 0
    for (const c of [...fixture.transitionPlans, ...fixture.smartTransitionPlans]) {
      const plan = c.expected
      if (plan.kind === 'none') continue
      const analysis = c.outgoing.analysis as { audibleEndMs?: number; outroStartMs?: number; outroFadeStartMs?: number; outroBpm?: number; outroDownbeatMs?: number } | null
      const into = c.incoming.analysis as { introBpm?: number; introDownbeatMs?: number } | null
      const end = (analysis?.audibleEndMs ?? analysis?.outroStartMs ?? c.outgoing.durationSec * 1000) / 1000
      expect(plan.outgoingStartSec + plan.durationSec, c.name).toBeLessThanOrEqual(end + 1e-9)
      const bar = plan.kind === 'beatmatch' ? 240 / analysis!.outroBpm! : 0
      const chosen = c.options.mode === 'crossfade' && !(c.options as { smartDuration?: boolean }).smartDuration
      if (!bar && !chosen) {
        expect(plan.durationSec, c.name).toBeLessThanOrEqual(MAX_UNSYNCED_SECONDS)
        expect(plan.outgoingStartSec + plan.durationSec, c.name).toBeCloseTo(end, 9)
      } else if (analysis?.outroFadeStartMs !== undefined && end - analysis.outroFadeStartMs / 1000 > 2) {
        expect(plan.outgoingStartSec, c.name).toBeLessThanOrEqual(analysis.outroFadeStartMs / 1000 + 1e-9)
        expect(plan.outHold, c.name).toBe(0.5)
        expect(analysis.outroFadeStartMs / 1000 - plan.outgoingStartSec, c.name).toBeLessThanOrEqual(plan.durationSec + bar)
      }
      if (!bar) { expect(plan.initialPlaybackRate, c.name).toBe(1); continue }
      beats++
      const inBar = 240 / into!.introBpm!
      const outBars = (plan.outgoingStartSec - analysis!.outroDownbeatMs! / 1000) / bar
      const inBars = (plan.incomingStartSec - into!.introDownbeatMs! / 1000) / inBar
      expect(Math.abs(outBars - Math.round(outBars)), c.name).toBeLessThan(1e-6)
      expect(Math.abs(inBars - Math.round(inBars)), c.name).toBeLessThan(1e-6)
      // 2, 4 or 8 bars, plus whatever the start was brought forward: always less than one bar.
      const bars = plan.durationSec / bar
      expect([2, 4, 8].some(count => bars > count - 1e-6 && bars < count + 1), `${c.name}: ${bars}`).toBe(true)
    }
    expect(beats).toBeGreaterThan(12)
  })

  it('holds the outgoing level through the first half when its recording already fades', () => {
    for (const point of fixture.equalPowerHold) {
      const gains = equalPowerGains(point.progress, 1, 1, point.outHold)
      expect(gains.outGain).toBeCloseTo(point.outGain, 9)
      expect(gains.inGain).toBeCloseTo(point.inGain, 9)
      if (point.progress <= 0.5) expect(gains.outGain).toBe(1)
    }
    expect(equalPowerGains(0.5, 1, 1, Number.NaN)).toEqual(equalPowerGains(0.5))
  })

  it.each(fixture.endingWatch)('ending watch: $name', c => {
    const watch = new EndingWatch(c.durationSec)
    const fired: number[] = []
    for (let i = 0; c.start + i / 10 <= c.durationSec + 1e-9; i++) {
      const t = c.start + i / 10
      const k = Math.max(0, c.levels.slice(0, -1).findLastIndex(([at]) => at! <= t))
      const [t0, d0] = c.levels[k]!, [t1, d1] = c.levels[k + 1]!
      const db = d0! + (d1! - d0!) * Math.min(1, Math.max(0, (t - t0!) / (t1! - t0!)))
      if (watch.sample(t, db <= -80 ? 0 : 10 ** (db / 20))) fired.push(i)
    }
    expect(fired).toEqual(c.firesAtSample === null ? [] : [c.firesAtSample])
  })

  it('writes a log line with numbers and no song data', () => {
    const analysis = { bpm: 120, beatOffsetMs: 0, camelot: '8A', analyzedAt: 1, outroBpm: 121.456, outroGridConfidence: 0.7 }
    const plan = computeTransitionPlan({ durationSec: 180, analysis }, { durationSec: 200 }, { mode: 'automix', crossfadeSeconds: 6, smartDuration: true })
    const line = mixLogText(plan, analysis, null, 0.0123, 0.1)
    expect(line).toMatch(/^kind=\S+ reason=\S+ durationSec=[\d.]+ lateMs=12.3 outgoingLevelDb=-20 rate=1 outgoingBpm=121.46 incomingBpm=- outgoingConfidence=0.7 incomingConfidence=-$/)
  })

  it('corrects a small start error and leaves the rest alone', () => {
    expect(ALIGN_GIVE_UP_SECONDS).toBe(fixture.alignment.giveUpSeconds)
    for (const { offsetSec, rate } of fixture.alignment.rates) expect(alignmentRate(offsetSec)).toBeCloseTo(rate, 9)
    expect(alignmentRate(Number.NaN)).toBe(1)
  })

  it('brings the prepared song in with a short fade that never outlasts the outgoing one', () => {
    const plan = computeTransitionPlan({ durationSec: 200 }, { durationSec: 180, analysis: null }, { mode: 'automix', crossfadeSeconds: 6, smartDuration: true })
    expect(plan.watchEnding).toBe(true)
    expect(plan.outgoingStartSec - plan.preloadLeadSec).toBeCloseTo(165, 9)
    expect(watchedEndingPlan(plan, 190, 200)).toMatchObject({ kind: 'fade', durationSec: 3, outgoingStartSec: 190, incomingStartSec: plan.incomingStartSec, initialPlaybackRate: 1, reason: 'watcher', watchEnding: false })
    expect(watchedEndingPlan(plan, 198.5, 200).durationSec).toBeCloseTo(1.5, 9)
  })

})

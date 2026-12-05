import { describe, expect, it } from 'vitest'
import {
  BEATMATCH_MAX_DIFF,
  DEFAULT_CROSSFADE_SECONDS,
  DEFAULT_SMART_DURATION,
  DEFAULT_TRANSITION_MODE,
  MAX_CROSSFADE_SECONDS,
  MAX_SMART_OUTRO_WINDOW_SECONDS,
  MIN_CROSSFADE_SECONDS,
  MIN_SMART_DURATION_SECONDS,
  PRELOAD_LEAD_SECONDS,
  bpmCompatibilityScore,
  bpmMatch,
  camelotCompatibilityScore,
  camelotDistance,
  computeTransitionPlan,
  equalPowerGains,
  nextShuffleMode,
  normalizeShuffleMode,
  parseCamelot,
  sanitizeCrossfadeSeconds,
  sanitizeSmartDuration,
  sanitizeTransitionMode,
  trackCompatibilityScore,
} from '../../shared/utils/mix-analysis'
import type { ShuffleMode, TransitionMode } from '../../shared/types/music'
import fixture from '../fixtures/mix-contract.json'

describe('shared mix-analysis contract', () => {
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
    }
  })

  it('computes smart transition plans with energy contours and asymmetric curves matching the fixture', () => {
    for (const c of fixture.smartTransitionPlans) {
      const plan = computeTransitionPlan(c.outgoing, c.incoming, {
        mode: c.options.mode as TransitionMode,
        crossfadeSeconds: c.options.crossfadeSeconds,
        smartDuration: c.options.smartDuration,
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

    // Early outro within valid window [65%, baseOut] when tail > 1.5 * durationSec
    const earlyCue = computeTransitionPlan(
      { durationSec: 200, analysis: { bpm: 120, beatOffsetMs: 0, camelot: '8A', outroStartMs: 175000, analyzedAt: 1 } },
      { durationSec: 180, analysis: { bpm: 120, beatOffsetMs: 0, camelot: '8A', introEndMs: 25000, analyzedAt: 1 } },
      { mode: 'automix', crossfadeSeconds: 8 },
    )
    expect(earlyCue.outgoingStartSec).toBe(175)
    expect(earlyCue.durationSec).toBe(8)
    // introEndMs > 20s is ignored -> 0
    expect(earlyCue.incomingStartSec).toBe(0)
  })
})

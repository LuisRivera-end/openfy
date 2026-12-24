import type { ShuffleMode, TrackMixAnalysis, TransitionMode } from '../types/music'

/**
 * Pure DJ-grade mixing, harmonic/BPM compatibility, and Smart Shuffle rules shared
 * across clients (PWA Web Audio, Windows Openfy.Core, Android).
 * Values are pinned by tests/fixtures/mix-contract.json; keep every twin in sync.
 */
export const DEFAULT_TRANSITION_MODE: TransitionMode = 'off'
export const DEFAULT_CROSSFADE_SECONDS = 6
export const MIN_CROSSFADE_SECONDS = 2
export const MAX_CROSSFADE_SECONDS = 12
export const BEATMATCH_MAX_DIFF = 0.08
export const PRELOAD_LEAD_SECONDS = 15
export const DEFAULT_SMART_DURATION = true
export const MIN_SMART_DURATION_SECONDS = 1
export const MAX_SMART_OUTRO_WINDOW_SECONDS = 25
/** Below this, `bpm`/`beatOffsetMs` are ignored (neutral score, no beatmatch). */
export const MIN_BPM_CONFIDENCE = 0.35
/** Below this, `camelot` is ignored (neutral score). */
export const MIN_KEY_CONFIDENCE = 0.35
/** Wall-clock seconds to ramp the incoming deck back to its own tempo after a beatmatch overlap. */
export const RATE_RECOVER_SECONDS = 8
/** Lead time to preload the next track for a gapless ('none') join. */
export const GAPLESS_PRELOAD_SECONDS = 10

const PHRASE_BEAT_COUNTS = [2, 4, 8, 12, 16, 24, 32, 48, 64] as const

const clamp = (value: number, low: number, high: number) => Math.min(high, Math.max(low, value))

function lerpClamp(value: number, inMin: number, inMax: number, outMin: number, outMax: number): number {
  if (!Number.isFinite(value)) return outMin
  if (inMax === inMin) return outMin
  const t = clamp((value - inMin) / (inMax - inMin), 0, 1)
  return outMin + t * (outMax - outMin)
}

export function normalizeShuffleMode(mode?: string | null, legacyShuffle?: boolean): ShuffleMode {
  if (typeof mode === 'string') {
    const normalized = mode.trim().toLowerCase()
    if (normalized === 'off' || normalized === 'shuffle' || normalized === 'smart') return normalized
  }
  return legacyShuffle === true ? 'shuffle' : 'off'
}

export function nextShuffleMode(mode: ShuffleMode): ShuffleMode {
  if (mode === 'off') return 'shuffle'
  if (mode === 'shuffle') return 'smart'
  return 'off'
}

export function sanitizeTransitionMode(value: unknown): TransitionMode {
  return value === 'crossfade' || value === 'automix' ? value : DEFAULT_TRANSITION_MODE
}

export function sanitizeSmartDuration(value: unknown): boolean {
  return typeof value === 'boolean' ? value : DEFAULT_SMART_DURATION
}

/** Clamped to [2, 12] seconds and snapped to 0.5 s steps; non-finite values default to 6 s. */
export function sanitizeCrossfadeSeconds(value: unknown): number {
  const n = typeof value === 'number' ? value : Number.NaN
  if (!Number.isFinite(n)) return DEFAULT_CROSSFADE_SECONDS
  return Math.round(clamp(n, MIN_CROSSFADE_SECONDS, MAX_CROSSFADE_SECONDS) * 2) / 2 + 0
}

export function parseCamelot(code?: string | null): { number: number; letter: 'A' | 'B' } | null {
  if (typeof code !== 'string') return null
  const match = /^(0?[1-9]|1[0-2])([AB])$/.exec(code.trim().toUpperCase())
  if (!match) return null
  return { number: Number.parseInt(match[1]!, 10), letter: match[2] as 'A' | 'B' }
}

/** Circular 12-hour Camelot distance; null if either key is invalid. */
export function camelotDistance(a?: string | null, b?: string | null): number | null {
  const ca = parseCamelot(a)
  const cb = parseCamelot(b)
  if (!ca || !cb) return null
  const raw = Math.abs(ca.number - cb.number)
  const wheelDiff = Math.min(raw, 12 - raw)
  if (ca.letter === cb.letter) return wheelDiff
  return wheelDiff === 0 ? 1 : wheelDiff + 1
}

export function camelotCompatibilityScore(a?: string | null, b?: string | null): number {
  const dist = camelotDistance(a, b)
  if (dist === null) return 0.5
  if (dist === 0) return 1.0
  if (dist === 1) return 0.9
  if (dist === 2) return 0.65
  if (dist === 3) return 0.4
  return Math.max(0.1, 1 - dist * 0.2)
}

export function bpmMatch(fromBpm: number, toBpm: number): { matchedToBpm: number; ratio: number; diffFraction: number } | null {
  if (!Number.isFinite(fromBpm) || !Number.isFinite(toBpm) || fromBpm <= 0 || toBpm <= 0) return null
  const candidates = [toBpm, toBpm * 2, toBpm * 0.5]
  let bestCandidate = candidates[0]!
  let bestDiff = Math.abs(bestCandidate - fromBpm) / fromBpm
  for (let i = 1; i < candidates.length; i++) {
    const candidate = candidates[i]!
    const diff = Math.abs(candidate - fromBpm) / fromBpm
    if (diff < bestDiff) {
      bestDiff = diff
      bestCandidate = candidate
    }
  }
  return { matchedToBpm: bestCandidate, ratio: fromBpm / bestCandidate, diffFraction: bestDiff }
}

export function bpmCompatibilityScore(bpmA?: number | null, bpmB?: number | null): number {
  if (typeof bpmA !== 'number' || typeof bpmB !== 'number') return 0.5
  const match = bpmMatch(bpmA, bpmB)
  if (!match) return 0.5
  const diff = match.diffFraction
  if (diff <= 0.02) return 1.0
  if (diff <= 0.08) return 1.0 - ((diff - 0.02) / 0.06) * 0.28
  if (diff <= 0.16) return 0.72 - ((diff - 0.08) / 0.08) * 0.37
  return Math.max(0.05, 0.35 - (diff - 0.16) * 1.2)
}

function isBpmReliable(a?: TrackMixAnalysis | null): a is TrackMixAnalysis {
  return !!a
    && Number.isFinite(a.bpm)
    && a.bpm > 0
    && (a.bpmConfidence == null || (Number.isFinite(a.bpmConfidence) && a.bpmConfidence >= MIN_BPM_CONFIDENCE))
}

function isKeyReliable(a?: TrackMixAnalysis | null): a is TrackMixAnalysis {
  return !!a
    && parseCamelot(a.camelot) !== null
    && (a.keyConfidence == null || (Number.isFinite(a.keyConfidence) && a.keyConfidence >= MIN_KEY_CONFIDENCE))
}

export function trackCompatibilityScore(a?: TrackMixAnalysis | null, b?: TrackMixAnalysis | null): number {
  const hasBpm = isBpmReliable(a) && isBpmReliable(b)
  const hasCamelot = isKeyReliable(a) && isKeyReliable(b)
  if (!hasBpm && !hasCamelot) return 0.5
  const bpmScore = hasBpm ? bpmCompatibilityScore(a.bpm, b.bpm) : 0.5
  const camelotScore = hasCamelot ? camelotCompatibilityScore(a.camelot, b.camelot) : 0.5
  return 0.55 * bpmScore + 0.45 * camelotScore
}

export function equalPowerGains(
  progress: number,
  outCurvePower = 1,
  inCurvePower = 1,
): { outGain: number; inGain: number } {
  const t = Number.isFinite(progress) ? clamp(progress, 0, 1) : 0
  const outPower = Number.isFinite(outCurvePower) ? clamp(outCurvePower, 0.5, 2.0) : 1
  const inPower = Number.isFinite(inCurvePower) ? clamp(inCurvePower, 0.5, 2.0) : 1
  const tOut = outPower === 1 ? t : Math.pow(t, outPower)
  const tIn = inPower === 1 ? t : Math.pow(t, inPower)
  return {
    outGain: Math.cos((tOut * Math.PI) / 2),
    inGain: Math.sin((tIn * Math.PI) / 2),
  }
}

export interface TransitionTrackInput {
  durationSec: number
  analysis?: TrackMixAnalysis | null
  /** Album identity and position, used by the continuous-album rule (gapless instead of mixing). */
  albumId?: string | null
  disc?: number | null
  trackNumber?: number | null
}

export interface TransitionPlanOptions {
  mode: TransitionMode
  crossfadeSeconds: number
  smartDuration?: boolean
  /** True when the queue advances in collection order (shuffle off). Enables the continuous-album rule. */
  inOrder?: boolean
}

export interface TransitionPlan {
  kind: 'none' | 'fade' | 'crossfade' | 'beatmatch'
  durationSec: number
  outgoingStartSec: number
  incomingStartSec: number
  bassSwap: boolean
  initialPlaybackRate: number
  targetPlaybackRate: number
  preloadLeadSec: number
  compatibilityScore: number
  outCurvePower: number
  inCurvePower: number
  /** Wall-clock seconds the incoming deck holds `initialPlaybackRate` (the whole overlap for beatmatch, else 0). */
  rateHoldSec: number
  /** Wall-clock seconds of the linear ramp to `targetPlaybackRate` after `rateHoldSec` (beatmatch only, else 0). */
  rateRecoverSec: number
}

function discOf(track: TransitionTrackInput): number {
  return typeof track.disc === 'number' && Number.isInteger(track.disc) && track.disc > 0 ? track.disc : 1
}

export function isAlbumContinuation(outgoing: TransitionTrackInput, incoming: TransitionTrackInput): boolean {
  if (typeof outgoing.albumId !== 'string' || outgoing.albumId.length === 0 || outgoing.albumId !== incoming.albumId) {
    return false
  }
  const outTrack = outgoing.trackNumber
  const inTrack = incoming.trackNumber
  if (typeof outTrack !== 'number' || !Number.isInteger(outTrack) || outTrack <= 0) return false
  if (typeof inTrack !== 'number' || !Number.isInteger(inTrack) || inTrack <= 0) return false
  const outDisc = discOf(outgoing)
  const inDisc = discOf(incoming)
  return (inDisc === outDisc && inTrack === outTrack + 1) || (inDisc === outDisc + 1 && inTrack === 1)
}

function nonePlan(outgoingDurationSec: number, compatibilityScore: number): TransitionPlan {
  const safeOutDur = Math.max(0, outgoingDurationSec)
  return {
    kind: 'none',
    durationSec: 0,
    outgoingStartSec: safeOutDur,
    incomingStartSec: 0,
    bassSwap: false,
    initialPlaybackRate: 1,
    targetPlaybackRate: 1,
    preloadLeadSec: Math.min(GAPLESS_PRELOAD_SECONDS, safeOutDur),
    compatibilityScore,
    outCurvePower: 1,
    inCurvePower: 1,
    rateHoldSec: 0,
    rateRecoverSec: 0,
  }
}

export function snapOutgoingStartToBeat(
  outgoingStartSec: number,
  analysis?: TrackMixAnalysis | null,
): number {
  if (
    !Number.isFinite(outgoingStartSec)
    || !isBpmReliable(analysis)
    || !Number.isFinite(analysis.beatOffsetMs)
  ) {
    return outgoingStartSec
  }
  const beatPeriod = 60 / analysis.bpm
  const offsetSec = analysis.beatOffsetMs / 1000
  const k = Math.floor((outgoingStartSec - offsetSec) / beatPeriod + 1e-9)
  let snapped = offsetSec + k * beatPeriod
  if (snapped < 0) snapped = offsetSec + (k + 1) * beatPeriod
  return Number.isFinite(snapped) ? snapped : outgoingStartSec
}

function snapIncomingStartToBeat(
  incomingStartSec: number,
  inDur: number,
  analysis?: TrackMixAnalysis | null,
): number {
  if (
    !analysis
    || !Number.isFinite(analysis.bpm)
    || analysis.bpm <= 0
    || !Number.isFinite(analysis.beatOffsetMs)
  ) {
    return incomingStartSec
  }
  const beatPeriod = 60 / analysis.bpm
  const offsetSec = analysis.beatOffsetMs / 1000
  const maxWindow = inDur * 0.25
  const kMin = Math.ceil((0 - offsetSec) / beatPeriod)
  const kMax = Math.floor((maxWindow - offsetSec) / beatPeriod)
  if (kMin > kMax) return incomingStartSec
  const k = clamp(Math.round((incomingStartSec - offsetSec) / beatPeriod), kMin, kMax)
  return clamp(offsetSec + k * beatPeriod, 0, maxWindow)
}

function computeSmartTransitionPlan(
  mode: 'crossfade' | 'automix',
  outDur: number,
  inDur: number,
  outgoing: TransitionTrackInput,
  incoming: TransitionTrackInput,
  compatibilityScore: number,
): TransitionPlan {
  const maxSafeDur = Math.min(outDur * 0.4, inDur * 0.4)
  if (maxSafeDur < 0.5) return nonePlan(outDur, compatibilityScore)

  const outAnalysis = outgoing.analysis
  const outroStartMs = outAnalysis?.outroStartMs
  const hasValidOutro = typeof outroStartMs === 'number'
    && Number.isFinite(outroStartMs)
    && outroStartMs > outDur * 0.6 * 1000
    && outroStartMs <= outDur * 1000
  const outActiveEnd = hasValidOutro ? outroStartMs / 1000 : outDur

  const maxOutDecay = Math.max(0.5, Math.min(MAX_SMART_OUTRO_WINDOW_SECONDS, outDur * 0.38))
  const outroFadeStartMs = outAnalysis?.outroFadeStartMs
  let outDecaySec: number
  if (
    typeof outroFadeStartMs === 'number'
    && Number.isFinite(outroFadeStartMs)
    && outroFadeStartMs >= outDur * 0.55 * 1000
    && outroFadeStartMs <= outActiveEnd * 1000
  ) {
    outDecaySec = clamp(outActiveEnd - outroFadeStartMs / 1000, 0.5, maxOutDecay)
  } else if (hasValidOutro && outroStartMs < outDur * 1000) {
    outDecaySec = clamp((outDur - outActiveEnd) * 1.4, 2.0, 14.0)
  } else {
    outDecaySec = clamp(outDur * 0.045, 3.0, 12.0)
  }

  const inAnalysis = incoming.analysis
  const maxIntroSec = Math.min(inDur * 0.25, 20)
  const introEndMs = inAnalysis?.introEndMs
  const hasValidIntro = typeof introEndMs === 'number'
    && Number.isFinite(introEndMs)
    && introEndMs > 0
    && introEndMs <= maxIntroSec * 1000
  const inEntry = hasValidIntro ? introEndMs / 1000 : 0

  const maxInRise = Math.max(0.5, Math.min(MAX_SMART_OUTRO_WINDOW_SECONDS, inDur * 0.38))
  const introPeakMs = inAnalysis?.introPeakMs
  let inRiseSec: number
  if (
    typeof introPeakMs === 'number'
    && Number.isFinite(introPeakMs)
    && introPeakMs >= inEntry * 1000
    && introPeakMs <= Math.min(inDur * 0.35, MAX_SMART_OUTRO_WINDOW_SECONDS + inEntry) * 1000
  ) {
    inRiseSec = clamp(introPeakMs / 1000 - inEntry, 0.5, maxInRise)
  } else if (hasValidIntro) {
    inRiseSec = clamp(inEntry * 1.2 + 2.0, 2.0, 14.0)
  } else {
    inRiseSec = clamp(inDur * 0.04, 3.0, 12.0)
  }

  const avg = 0.55 * outDecaySec + 0.45 * inRiseSec
  const minSide = Math.min(outDecaySec, inRiseSec)
  const maxSide = Math.max(outDecaySec, inRiseSec)
  const rawSmartDur = (minSide < 2.5 && maxSide > 8)
    ? 0.45 * avg + 0.55 * Math.max(minSide * 2.2, 2.5)
    : avg

  const minDur = Math.min(MIN_SMART_DURATION_SECONDS, maxSafeDur)
  let kind: TransitionPlan['kind']
  let durationSec: number
  let bassSwap: boolean
  let initialPlaybackRate = 1
  const targetPlaybackRate = 1

  if (mode === 'crossfade') {
    kind = 'crossfade'
    bassSwap = false
    durationSec = clamp(rawSmartDur, minDur, maxSafeDur)
  } else {
    const hasBpm = isBpmReliable(outAnalysis) && isBpmReliable(inAnalysis)
    const match = hasBpm ? bpmMatch(outAnalysis.bpm, inAnalysis.bpm) : null
    if (match && match.diffFraction <= BEATMATCH_MAX_DIFF && compatibilityScore >= 0.65) {
      kind = 'beatmatch'
      bassSwap = true
      initialPlaybackRate = clamp(match.ratio, 1 - BEATMATCH_MAX_DIFF, 1 + BEATMATCH_MAX_DIFF)
      const scale = clamp(1.0 + (compatibilityScore - 0.75) * 0.35, 0.95, 1.15)
      const targetDur = clamp(rawSmartDur * scale, minDur, maxSafeDur)
      const beatSec = 60 / outAnalysis!.bpm
      let bestCand = targetDur
      let bestDiff = Number.POSITIVE_INFINITY
      for (const beats of PHRASE_BEAT_COUNTS) {
        const cand = beats * beatSec
        if (cand >= minDur && cand <= maxSafeDur) {
          const diff = Math.abs(cand - targetDur)
          if (diff < bestDiff) {
            bestDiff = diff
            bestCand = cand
          }
        }
      }
      durationSec = bestCand
    } else if (compatibilityScore >= 0.4) {
      kind = 'crossfade'
      bassSwap = true
      durationSec = clamp(rawSmartDur * 0.85, minDur, maxSafeDur)
    } else {
      kind = 'fade'
      bassSwap = false
      durationSec = clamp(rawSmartDur * 0.5, Math.min(1.2, maxSafeDur), Math.min(4.5, maxSafeDur))
    }
  }

  const rawOutStart = Math.max(outDur * 0.55, Math.min(outDur - durationSec, outActiveEnd - durationSec))
  let outgoingStartSec = clamp(rawOutStart, 0, Math.max(0, outDur - 0.5))
  durationSec = Math.min(durationSec, Math.max(0, outDur - outgoingStartSec))

  let incomingStartSec = inEntry
  if (kind === 'beatmatch') {
    outgoingStartSec = snapOutgoingStartToBeat(outgoingStartSec, outAnalysis)
    durationSec = Math.min(durationSec, Math.max(0, outDur - outgoingStartSec))
    incomingStartSec = snapIncomingStartToBeat(incomingStartSec, inDur, inAnalysis)
  }

  const outCurvePower = lerpClamp(outDecaySec, 2.5, 12.0, 1.25, 0.85)
  const inCurvePower = lerpClamp(inRiseSec, 2.5, 12.0, 1.25, 0.82)
  const preloadLeadSec = Math.min(outgoingStartSec, Math.max(PRELOAD_LEAD_SECONDS, durationSec + 6))

  return {
    kind,
    durationSec,
    outgoingStartSec,
    incomingStartSec,
    bassSwap,
    initialPlaybackRate,
    targetPlaybackRate,
    preloadLeadSec,
    compatibilityScore,
    outCurvePower,
    inCurvePower,
    rateHoldSec: kind === 'beatmatch' ? durationSec : 0,
    rateRecoverSec: kind === 'beatmatch' ? RATE_RECOVER_SECONDS : 0,
  }
}

export function computeTransitionPlan(
  outgoing: TransitionTrackInput,
  incoming: TransitionTrackInput,
  options: TransitionPlanOptions,
): TransitionPlan {
  const mode = sanitizeTransitionMode(options.mode)
  const outDur = Number.isFinite(outgoing.durationSec) ? Math.max(0, outgoing.durationSec) : 0
  const inDur = Number.isFinite(incoming.durationSec) ? Math.max(0, incoming.durationSec) : 0
  const compatibilityScore = trackCompatibilityScore(outgoing.analysis, incoming.analysis)

  if (mode === 'off' || outDur <= 1 || inDur <= 1) return nonePlan(outDur, compatibilityScore)
  if (options.inOrder === true && isAlbumContinuation(outgoing, incoming)) return nonePlan(outDur, compatibilityScore)

  if (options.smartDuration === true) {
    return computeSmartTransitionPlan(mode, outDur, inDur, outgoing, incoming, compatibilityScore)
  }

  const maxDur = Math.min(sanitizeCrossfadeSeconds(options.crossfadeSeconds), outDur * 0.35, inDur * 0.35)
  if (maxDur < 0.5) return nonePlan(outDur, compatibilityScore)

  if (mode === 'crossfade') {
    const durationSec = maxDur
    const outgoingStartSec = Math.max(0, outDur - durationSec)
    return {
      kind: 'crossfade',
      durationSec,
      outgoingStartSec,
      incomingStartSec: 0,
      bassSwap: false,
      initialPlaybackRate: 1,
      targetPlaybackRate: 1,
      preloadLeadSec: Math.min(PRELOAD_LEAD_SECONDS, outgoingStartSec),
      compatibilityScore,
      outCurvePower: 1,
      inCurvePower: 1,
      rateHoldSec: 0,
      rateRecoverSec: 0,
    }
  }

  const outAnalysis = outgoing.analysis
  const inAnalysis = incoming.analysis
  const hasBpm = isBpmReliable(outAnalysis) && isBpmReliable(inAnalysis)
  const match = hasBpm ? bpmMatch(outAnalysis.bpm, inAnalysis.bpm) : null

  let kind: TransitionPlan['kind']
  let durationSec = maxDur
  let bassSwap: boolean
  let initialPlaybackRate = 1
  const targetPlaybackRate = 1

  if (match && match.diffFraction <= BEATMATCH_MAX_DIFF && compatibilityScore >= 0.65) {
    kind = 'beatmatch'
    bassSwap = true
    initialPlaybackRate = clamp(match.ratio, 1 - BEATMATCH_MAX_DIFF, 1 + BEATMATCH_MAX_DIFF)
  } else if (compatibilityScore >= 0.4) {
    kind = 'crossfade'
    bassSwap = true
  } else {
    kind = 'fade'
    durationSec = Math.min(maxDur, 4)
    bassSwap = false
  }

  const baseOut = Math.max(0, outDur - durationSec)
  let outgoingStartSec = baseOut
  const outroStartMs = outgoing.analysis?.outroStartMs
  if (typeof outroStartMs === 'number' && Number.isFinite(outroStartMs)) {
    const outroSec = outroStartMs / 1000
    if (outroSec >= outDur * 0.6 && outroSec <= outDur - Math.min(durationSec, 2)) {
      if (outDur - outroSec <= durationSec * 1.5) {
        outgoingStartSec = Math.min(baseOut, outroSec)
      } else {
        outgoingStartSec = Math.max(outDur * 0.65, Math.min(baseOut, outroSec))
      }
      outgoingStartSec = Math.max(outDur * 0.6, Math.min(baseOut, outgoingStartSec))
      durationSec = Math.min(durationSec, Math.max(0, outDur - outgoingStartSec))
    }
  }

  let incomingStartSec = 0
  const maxIntroSec = Math.min(inDur * 0.25, 20)
  const introEndMs = incoming.analysis?.introEndMs
  if (typeof introEndMs === 'number' && Number.isFinite(introEndMs) && introEndMs > 0 && introEndMs <= maxIntroSec * 1000) {
    incomingStartSec = introEndMs / 1000
  }

  if (kind === 'beatmatch') {
    outgoingStartSec = snapOutgoingStartToBeat(outgoingStartSec, outgoing.analysis)
    durationSec = Math.min(durationSec, Math.max(0, outDur - outgoingStartSec))
    incomingStartSec = snapIncomingStartToBeat(incomingStartSec, inDur, incoming.analysis)
  }

  return {
    kind,
    durationSec,
    outgoingStartSec,
    incomingStartSec,
    bassSwap,
    initialPlaybackRate,
    targetPlaybackRate,
    preloadLeadSec: Math.min(PRELOAD_LEAD_SECONDS, outgoingStartSec),
    compatibilityScore,
    outCurvePower: 1,
    inCurvePower: 1,
    rateHoldSec: kind === 'beatmatch' ? durationSec : 0,
    rateRecoverSec: kind === 'beatmatch' ? RATE_RECOVER_SECONDS : 0,
  }
}

/** Whether the next streaming song may be analyzed: only while transitions need cues and the network allows it. */
export function shouldAnalyzeStream(options: {
  mode: TransitionMode; smartDuration: boolean; online: boolean; network: 'unmetered' | 'metered' | 'saver'; allowMetered: boolean
}): boolean {
  if (options.mode === 'off' || (options.mode === 'crossfade' && !options.smartDuration) || !options.online) return false
  return options.network === 'unmetered' || (options.network === 'metered' && options.allowMetered)
}

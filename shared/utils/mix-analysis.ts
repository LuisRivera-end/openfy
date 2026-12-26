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

/** Below this, a section's beat grid is ignored: a doubtful bar gets a clean fade, never a beatmatch. */
export const MIN_GRID_CONFIDENCE = 0.5
/** Bars a beatmatched overlap may last. */
export const BEATMATCH_BARS = [2, 4, 8] as const
/** A recording that fades for longer than this is mixed from the start of its fade. */
export const FADE_OUT_MIN_SECONDS = 2
/** Longest overlap of two songs that do not share a beat, unless the listener chose the length of a plain crossfade. */
export const MAX_UNSYNCED_SECONDS = 4
/** Without cues the next song is ready this long before the end, so the ending watch can bring it in. */
export const UNANALYZED_PRELOAD_SECONDS = 35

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

/** `outHold` (0..1): share of the mix in which the outgoing song keeps its level, because its recording already fades. */
export function equalPowerGains(
  progress: number,
  outCurvePower = 1,
  inCurvePower = 1,
  outHold = 0,
): { outGain: number; inGain: number } {
  const t = Number.isFinite(progress) ? clamp(progress, 0, 1) : 0
  const outPower = Number.isFinite(outCurvePower) ? clamp(outCurvePower, 0.5, 2.0) : 1
  const inPower = Number.isFinite(inCurvePower) ? clamp(inCurvePower, 0.5, 2.0) : 1
  const hold = Number.isFinite(outHold) ? clamp(outHold, 0, 0.9) : 0
  const leaving = hold === 0 ? t : Math.max(0, (t - hold) / (1 - hold))
  const tOut = outPower === 1 ? leaving : Math.pow(leaving, outPower)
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
  /** Share of the mix in which the outgoing song keeps its level (0 or 0.5). See `equalPowerGains`. */
  outHold: number
  /** The outgoing song has no cues: `EndingWatch` listens to its level and may bring the mix forward. */
  watchEnding: boolean
  /** Why this kind was chosen; diagnostics only. */
  reason: TransitionReason
}

export type TransitionReason = 'beat' | 'tempo' | 'confidence' | 'no-grid' | 'no-analysis' | 'compatibility' | 'too-short' | 'fixed' | 'watcher' | 'none'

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
    outHold: 0,
    watchEnding: false,
    reason: 'none',
  }
}

const finite = (value: number | null | undefined): value is number => typeof value === 'number' && Number.isFinite(value)

/** Where the outgoing song stops being worth hearing, and where its own fade starts (equal when it does not fade). */
function outgoingEnding(outDur: number, analysis?: TrackMixAnalysis | null) {
  const mark = (ms: number | undefined) => finite(ms) && ms > outDur * 600 && ms <= outDur * 1000 ? ms / 1000 : undefined
  const marked = mark(analysis?.audibleEndMs) ?? mark(analysis?.outroStartMs)
  const end = marked ?? outDur
  const fadeMs = analysis?.outroFadeStartMs
  const fadeStart = finite(fadeMs) && fadeMs >= outDur * 550 && fadeMs <= end * 1000 ? fadeMs / 1000 : undefined
  return { end, fadeStart, marked: marked !== undefined }
}

interface Grid { bpm: number; downbeatSec: number }

function sectionGrid(bpm?: number, downbeatMs?: number): Grid | null {
  return finite(bpm) && bpm > 0 && finite(downbeatMs) ? { bpm, downbeatSec: downbeatMs / 1000 } : null
}

/** Decides whether both songs can share a tempo, using only the two sections that overlap. */
function matchGrids(outgoing: TrackMixAnalysis | null | undefined, incoming: TrackMixAnalysis | null | undefined, compatibility: number):
  { reason: TransitionReason; out?: Grid; in?: Grid; rate?: number } {
  if (!outgoing || !incoming) return { reason: 'no-analysis' }
  const out = sectionGrid(outgoing.outroBpm, outgoing.outroDownbeatMs)
  const into = sectionGrid(incoming.introBpm, incoming.introDownbeatMs)
  if (!out || !into || !finite(outgoing.outroGridConfidence) || !finite(incoming.introGridConfidence)) return { reason: 'no-grid' }
  if (Math.min(outgoing.outroGridConfidence, incoming.introGridConfidence) < MIN_GRID_CONFIDENCE) return { reason: 'confidence' }
  const match = bpmMatch(out.bpm, into.bpm)
  if (!match || match.diffFraction > BEATMATCH_MAX_DIFF) return { reason: 'tempo' }
  if (compatibility < 0.65) return { reason: 'compatibility' }
  return { reason: 'beat', out, in: into, rate: clamp(match.ratio, 1 - BEATMATCH_MAX_DIFF, 1 + BEATMATCH_MAX_DIFF) }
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

  const smart = options.smartDuration === true
  const maxDur = Math.min(outDur, inDur) * (smart ? 0.4 : 0.35)
  if (maxDur < 0.5) return nonePlan(outDur, compatibilityScore)

  const { end, fadeStart, marked } = outgoingEnding(outDur, outgoing.analysis)
  const maxIntroSec = Math.min(inDur * 0.25, 20)
  const introEndMs = incoming.analysis?.introEndMs
  const hasIntro = finite(introEndMs) && introEndMs > 0 && introEndMs <= maxIntroSec * 1000
  const entry = hasIntro ? introEndMs / 1000 : 0

  let target: number
  let outCurvePower = 1
  let inCurvePower = 1
  if (smart) {
    const outDecaySec = fadeStart !== undefined
      ? clamp(end - fadeStart, 0.5, Math.max(0.5, Math.min(MAX_SMART_OUTRO_WINDOW_SECONDS, outDur * 0.38)))
      : marked && end < outDur ? clamp((outDur - end) * 1.4, 2, 14) : clamp(outDur * 0.045, 3, 12)
    const introPeakMs = incoming.analysis?.introPeakMs
    const inRiseSec = finite(introPeakMs) && introPeakMs >= entry * 1000
      && introPeakMs <= Math.min(inDur * 0.35, MAX_SMART_OUTRO_WINDOW_SECONDS + entry) * 1000
      ? clamp(introPeakMs / 1000 - entry, 0.5, Math.max(0.5, Math.min(MAX_SMART_OUTRO_WINDOW_SECONDS, inDur * 0.38)))
      : hasIntro ? clamp(entry * 1.2 + 2, 2, 14) : clamp(inDur * 0.04, 3, 12)
    const avg = 0.55 * outDecaySec + 0.45 * inRiseSec
    const minSide = Math.min(outDecaySec, inRiseSec)
    target = minSide < 2.5 && Math.max(outDecaySec, inRiseSec) > 8 ? 0.45 * avg + 0.55 * Math.max(minSide * 2.2, 2.5) : avg
    outCurvePower = lerpClamp(outDecaySec, 2.5, 12, 1.25, 0.85)
    inCurvePower = lerpClamp(inRiseSec, 2.5, 12, 1.25, 0.82)
  } else {
    target = Math.min(sanitizeCrossfadeSeconds(options.crossfadeSeconds), maxDur)
  }

  // A recording that already fades is mixed from the start of its fade and only pulled down in the second half.
  const fades = fadeStart !== undefined && end - fadeStart > FADE_OUT_MIN_SECONDS
  if (fades) outCurvePower = 1
  let outHold = fades ? 0.5 : 0
  const earliest = outDur * 0.55
  const startFor = (duration: number) => Math.max(earliest, fades ? Math.min(end - duration, fadeStart) : end - duration)

  let kind: TransitionPlan['kind']
  let reason: TransitionReason = 'fixed'
  let bassSwap = false
  let durationSec: number
  let outgoingStartSec: number
  let incomingStartSec = entry
  let initialPlaybackRate = 1

  const grids = mode === 'automix' ? matchGrids(outgoing.analysis, incoming.analysis, compatibilityScore) : null
  let bars = 0
  if (grids) {
    reason = grids.reason
    if (grids.reason === 'beat') {
      const barSec = 240 / grids.out!.bpm
      const wanted = smart ? target * clamp(1 + (compatibilityScore - 0.75) * 0.35, 0.95, 1.15) : target
      const longest = Math.min(maxDur, end - earliest)
      let bestDiff = Number.POSITIVE_INFINITY
      for (const count of BEATMATCH_BARS) {
        const diff = Math.abs(count * barSec - wanted)
        if (count * barSec <= longest && diff < bestDiff) { bestDiff = diff; bars = count }
      }
      if (!bars) reason = 'too-short'
    }
  }

  if (grids && bars) {
    kind = 'beatmatch'
    bassSwap = true
    initialPlaybackRate = grids.rate!
    const barSec = 240 / grids.out!.bpm
    durationSec = bars * barSec
    // The first beat of a bar at or before the ideal start: at most one bar early, never late.
    const outBar = Math.floor((startFor(durationSec) - grids.out!.downbeatSec) / barSec + 1e-9)
    outgoingStartSec = grids.out!.downbeatSec + outBar * barSec
    // Starting early must not end early: the last word is heard, so the mix lasts until the audible end.
    const reach = end - outgoingStartSec
    if (reach > durationSec && reach < durationSec + barSec) {
      const planned = durationSec
      durationSec = Math.max(planned, Math.min(reach, maxDur))
      // It holds its level only for the added time, then leaves over the planned length.
      if (!fades) outHold = (durationSec - planned) / durationSec
    }
    const inBarSec = 240 / grids.in!.bpm
    const first = Math.ceil(-grids.in!.downbeatSec / inBarSec - 1e-9)
    const last = Math.floor((inDur * 0.25 - grids.in!.downbeatSec) / inBarSec)
    const nearest = Math.round((entry - grids.in!.downbeatSec) / inBarSec)
    incomingStartSec = Math.max(0, grids.in!.downbeatSec + Math.max(first, Math.min(last, nearest)) * inBarSec)
  } else {
    if (mode === 'crossfade') {
      kind = 'crossfade'
      durationSec = target
    } else if (compatibilityScore >= 0.4) {
      kind = 'crossfade'
      bassSwap = true
      durationSec = smart ? target * 0.85 : target
    } else {
      kind = 'fade'
      durationSec = smart ? clamp(target * 0.5, 1.2, 4.5) : target
    }
    durationSec = clamp(durationSec, Math.min(MIN_SMART_DURATION_SECONDS, maxDur), maxDur)
    if (mode === 'crossfade' && !smart) outgoingStartSec = startFor(durationSec)
    else {
      // Without a shared beat the drums clash: overlap briefly, once the outgoing song is really ending.
      durationSec = Math.min(durationSec, MAX_UNSYNCED_SECONDS)
      outgoingStartSec = Math.max(earliest, end - durationSec)
    }
    durationSec = Math.min(durationSec, end - outgoingStartSec)
  }

  const watchEnding = !outgoing.analysis
  let preloadLeadSec = smart ? Math.max(PRELOAD_LEAD_SECONDS, durationSec + 6) : PRELOAD_LEAD_SECONDS
  if (watchEnding) preloadLeadSec = Math.max(preloadLeadSec, outgoingStartSec - (outDur - UNANALYZED_PRELOAD_SECONDS))

  return {
    kind,
    durationSec,
    outgoingStartSec,
    incomingStartSec,
    bassSwap,
    initialPlaybackRate,
    targetPlaybackRate: 1,
    preloadLeadSec: Math.min(outgoingStartSec, preloadLeadSec),
    compatibilityScore,
    outCurvePower,
    inCurvePower,
    rateHoldSec: kind === 'beatmatch' ? durationSec : 0,
    rateRecoverSec: kind === 'beatmatch' ? RATE_RECOVER_SECONDS : 0,
    outHold,
    watchEnding,
    reason,
  }
}

/** One line per mix for the diagnostics of a client: only numbers and reasons, never titles or addresses. */
export function mixLogText(
  plan: TransitionPlan, outgoing: TrackMixAnalysis | null | undefined, incoming: TrackMixAnalysis | null | undefined,
  lateSec: number, outgoingLevel: number | null,
): string {
  const number = (value: number | null | undefined, digits: number) =>
    typeof value === 'number' && Number.isFinite(value) ? String(Math.round(value * 10 ** digits) / 10 ** digits) : '-'
  return Object.entries({
    kind: plan.kind,
    reason: plan.reason,
    durationSec: number(plan.durationSec, 2),
    lateMs: number(lateSec * 1000, 1),
    outgoingLevelDb: number(outgoingLevel ? 20 * Math.log10(outgoingLevel) : null, 1),
    rate: number(plan.initialPlaybackRate, 4),
    outgoingBpm: number(outgoing?.outroBpm ?? outgoing?.bpm, 2),
    incomingBpm: number(incoming?.introBpm ?? incoming?.bpm, 2),
    outgoingConfidence: number(outgoing?.outroGridConfidence, 2),
    incomingConfidence: number(incoming?.introGridConfidence, 2),
  }).map(([name, value]) => `${name}=${value}`).join(' ')
}

/** A beatmatch on two independent players that is still this far off after its first quarter ends as a quick fade. */
export const ALIGN_GIVE_UP_SECONDS = 0.04
const ALIGN_TOLERANCE_SECONDS = 0.015
const ALIGN_MAX_RATE = 0.02

/** Rate factor that brings the incoming song back on the beat; `offsetSec` is positive when it runs ahead. */
export function alignmentRate(offsetSec: number): number {
  if (!Number.isFinite(offsetSec) || Math.abs(offsetSec) <= ALIGN_TOLERANCE_SECONDS) return 1
  return 1 - Math.min(ALIGN_MAX_RATE, Math.max(-ALIGN_MAX_RATE, offsetSec * 2))
}

/** Milliseconds between two levels given to `EndingWatch`. */
export const ENDING_SAMPLE_MS = 100
const ENDING_WINDOW_SECONDS = 30
const ENDING_MIN_TRACK_SECONDS = 60
const ENDING_DROP_DB = 12
const ENDING_SMOOTH_SAMPLES = 5
const ENDING_HOLD_SAMPLES = 10
const ENDING_MIN_HISTORY = 100
const ENDING_FADE_SECONDS = 3

/**
 * Safety net for a song without cues: tells when it has become much quieter than it normally is, near its end.
 * The normal level is the 70th percentile of what was heard so far, in a 0.5 dB histogram from -80 to 0 dB.
 */
export class EndingWatch {
  private readonly histogram = new Float64Array(160)
  private readonly recent = new Float64Array(ENDING_SMOOTH_SAMPLES)
  private heard = 0
  private recentCount = 0
  private quiet = 0
  private last = Number.NaN
  private fired = false

  constructor(private readonly durationSec: number) {}

  /** One RMS level (linear, 0..1) every `ENDING_SAMPLE_MS`. True once, when the next song should come in now. */
  sample(positionSec: number, level: number): boolean {
    if (!Number.isFinite(positionSec)) return false
    if (Math.abs(positionSec - this.last) > 0.5) { this.recentCount = 0; this.quiet = 0; this.fired = false }
    this.last = positionSec
    const rms = Number.isFinite(level) && level > 0 ? level : 0
    const db = Math.min(0, 20 * Math.log10(Math.max(rms, 1e-4)))
    if (db > -60) { this.histogram[Math.min(159, Math.floor((db + 80) * 2))]!++; this.heard++ }
    this.recent[this.recentCount++ % ENDING_SMOOTH_SAMPLES] = rms
    const left = this.durationSec - positionSec
    if (this.fired || this.recentCount < ENDING_SMOOTH_SAMPLES || this.heard < ENDING_MIN_HISTORY
      || !(this.durationSec > ENDING_MIN_TRACK_SECONDS) || left > ENDING_WINDOW_SECONDS || left <= 0.5) {
      this.quiet = 0
      return false
    }
    let sum = 0
    for (let i = 0; i < ENDING_SMOOTH_SAMPLES; i++) sum += this.recent[i]!
    const smoothDb = 20 * Math.log10(Math.max(sum / ENDING_SMOOTH_SAMPLES, 1e-4))
    this.quiet = smoothDb < this.normalDb() - ENDING_DROP_DB ? this.quiet + 1 : 0
    this.fired = this.quiet >= ENDING_HOLD_SAMPLES
    return this.fired
  }

  private normalDb(): number {
    let seen = 0
    for (let bin = 0; bin < 160; bin++) {
      seen += this.histogram[bin]!
      if (seen >= this.heard * 0.7) return -80 + (bin + 0.5) * 0.5
    }
    return 0
  }
}

/** The quick fade `EndingWatch` asks for, keeping the entry point of the song that is already prepared. */
export function watchedEndingPlan(plan: TransitionPlan, positionSec: number, durationSec: number): TransitionPlan {
  return {
    ...plan,
    kind: 'fade',
    durationSec: Math.max(0, Math.min(ENDING_FADE_SECONDS, durationSec - positionSec)),
    outgoingStartSec: positionSec,
    bassSwap: false,
    initialPlaybackRate: 1,
    targetPlaybackRate: 1,
    preloadLeadSec: 0,
    outCurvePower: 1,
    inCurvePower: 1,
    rateHoldSec: 0,
    rateRecoverSec: 0,
    outHold: 0,
    watchEnding: false,
    reason: 'watcher',
  }
}

/** Whether the next streaming song may be analyzed: only while transitions need cues and the network allows it. */
export function shouldAnalyzeStream(options: {
  mode: TransitionMode; smartDuration: boolean; online: boolean; network: 'unmetered' | 'metered' | 'saver'; allowMetered: boolean
}): boolean {
  if (options.mode === 'off' || (options.mode === 'crossfade' && !options.smartDuration) || !options.online) return false
  return options.network === 'unmetered' || (options.network === 'metered' && options.allowMetered)
}

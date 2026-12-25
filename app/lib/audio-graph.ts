import { EQ_BANDS, EQ_BAND_COUNT, EQ_Q, bandType, equalizerIsFlat, DEFAULT_AUDIO_EFFECTS, type AudioEffectsSettings } from '../../shared/utils/equalizer'
import { GAIN_RAMP_MS, LIMITER, dbToGain, gainToDb } from '../../shared/utils/loudness'
import { equalPowerGains, type TransitionPlan } from '../../shared/utils/mix-analysis'
import { limiterMakeupGain } from './limiter-curve'

export type AudioDeckId = 'a' | 'b'

let context: AudioContext | undefined, analyser: AnalyserNode | undefined, mixBus: GainNode | undefined
let spectrum: Uint8Array<ArrayBuffer> | undefined, animation = 0, previous = 0, bass = 0, mid = 0, high = 0

/**
 * Dual-deck chain:
 *   deckA/deckB -> meter (level only) -> normGain (50 ms) -> bassFilter (220 Hz lowshelf) -> mixGain -> mixBus
 *   mixBus -> [preamp -> 10 biquads -> limiter (-1 dB) -> limiter trim -> safety clip] -> analyser -> destination
 * When the equalizer is flat, normalization is off/0 dB on the active deck, and no mix transition is active or
 * prepared, the effect nodes are disconnected and the graph is mixBus -> analyser -> destination.
 *
 * A DynamicsCompressorNode multiplies its output by an automatic makeup gain, (1 / fullRangeGain) ^ 0.6 (Web Audio
 * specification). `LIMITER_MAKEUP` evaluates that formula for threshold -1 dB, knee 0 and ratio 20; the trim node
 * applies its inverse so signals below the threshold keep unity gain.
 */
const LIMITER_RATIO = 20
const LIMITER_MAKEUP = limiterMakeupGain({ thresholdDb: LIMITER.thresholdDb, kneeDb: 0, ratio: LIMITER_RATIO })
const PARAM_SMOOTHING = 0.015
const BASS_SWAP_FREQUENCY_HZ = 220
const BASS_SWAP_CUT_DB = -18
const CURVE_SAMPLES = 128
export const DIRECT_CUT_MIN_SECONDS = 0.25

/**
 * M1: Computes the incoming deck playback rate at `elapsedSec` since transition start.
 * Holds `initialRate` for `holdSec`, then linearly ramps to `targetRate` over `recoverSec`.
 */
export function computeBeatmatchRate(
  elapsedSec: number,
  initialRate: number,
  targetRate: number,
  holdSec: number,
  recoverSec: number,
): { rate: number; done: boolean } {
  const safeHold = Number.isFinite(holdSec) ? Math.max(0, holdSec) : 0
  const safeRecover = Number.isFinite(recoverSec) ? Math.max(0, recoverSec) : 0
  if (safeHold <= 0 && safeRecover <= 0) return { rate: targetRate, done: true }
  if (!Number.isFinite(elapsedSec) || elapsedSec < safeHold) {
    return { rate: initialRate, done: false }
  }
  if (safeRecover <= 0) return { rate: targetRate, done: true }
  const p = Math.min(1, Math.max(0, (elapsedSec - safeHold) / safeRecover))
  if (p >= 1) return { rate: targetRate, done: true }
  return { rate: initialRate + (targetRate - initialRate) * p, done: false }
}

/**
 * M2 + M4: Downgrades a beatmatch plan to crossfade when the tab is hidden, then compensates
 * for trigger latency `L = max(0, outgoingPositionSec - plan.outgoingStartSec)`.
 */
export function compensateTransitionLatency(
  plan: TransitionPlan,
  outgoingPositionSec: number,
  outgoingDurationSec: number,
  hidden: boolean,
): {
  effectivePlan: TransitionPlan
  latencySec: number
  incomingStartSec: number
  remainingDurationSec: number
  directCut: boolean
} {
  const basePlan: TransitionPlan = hidden && plan.kind === 'beatmatch'
    ? {
        ...plan,
        kind: 'crossfade',
        initialPlaybackRate: 1,
        targetPlaybackRate: 1,
        rateHoldSec: 0,
        rateRecoverSec: 0,
      }
    : plan

  const safeOutPos = Number.isFinite(outgoingPositionSec) ? Math.max(0, outgoingPositionSec) : 0
  const safeOutDur = Number.isFinite(outgoingDurationSec) ? Math.max(0, outgoingDurationSec) : 0
  const latencySec = Math.max(0, safeOutPos - basePlan.outgoingStartSec)
  const initialRate = Number.isFinite(basePlan.initialPlaybackRate) && basePlan.initialPlaybackRate > 0
    ? basePlan.initialPlaybackRate
    : 1
  const incomingStartSec = Math.max(0, basePlan.incomingStartSec + latencySec * initialRate)
  const remainingOutgoing = Math.max(0, safeOutDur - safeOutPos)
  const remainingDurationSec = Math.max(0, Math.min(basePlan.durationSec - latencySec, remainingOutgoing))
  const directCut = remainingDurationSec < DIRECT_CUT_MIN_SECONDS

  const effectivePlan: TransitionPlan = directCut
    ? {
        ...basePlan,
        durationSec: 0,
        incomingStartSec,
        initialPlaybackRate: 1,
        targetPlaybackRate: 1,
        rateHoldSec: 0,
        rateRecoverSec: 0,
      }
    : {
        ...basePlan,
        durationSec: remainingDurationSec,
        incomingStartSec,
        rateHoldSec: basePlan.kind === 'beatmatch' ? Math.min(basePlan.rateHoldSec, remainingDurationSec) : 0,
      }

  return { effectivePlan, latencySec, incomingStartSec, remainingDurationSec, directCut }
}

/** Monotonic clock in seconds backed by `AudioContext.currentTime` when running, else `null`. */
export function audioClockTime(): number | null {
  return context && context.state === 'running' ? context.currentTime : null
}
/**
 * The compressor (ratio 20) is not a brick wall, so a final WaveShaper holds the ceiling: its curve is the identity up to
 * +-CEILING (the limiter threshold) and flat beyond it; inputs outside [-1, 1] take the end values, which are +-CEILING.
 * Without oversampling it adds no latency and leaves signals below the ceiling untouched.
 */
const CEILING = 10 ** (LIMITER.thresholdDb / 20)
function clipCurve() {
  const size = 65537, curve = new Float32Array(size)
  for (let i = 0; i < size; i++) curve[i] = Math.max(-CEILING, Math.min(CEILING, -1 + 2 * i / (size - 1)))
  return curve
}
interface DeckNodes {
  element: HTMLAudioElement
  source: MediaElementAudioSourceNode
  meter: AnalyserNode
  normGain: GainNode
  bassFilter: BiquadFilterNode
  mixGain: GainNode
}
interface EffectNodes { preamp: GainNode, filters: BiquadFilterNode[], limiter: DynamicsCompressorNode, trim: GainNode, clip: WaveShaperNode }

const decks: Partial<Record<AudioDeckId, DeckNodes>> = {}
const connectedElements = new WeakSet<HTMLAudioElement>()
let nodes: EffectNodes | undefined
let effects: AudioEffectsSettings = DEFAULT_AUDIO_EFFECTS
let activeDeck: AudioDeckId = 'a'
let mixActive = false
let mixPrepared = false
let mixStartTime: number | null = null
let mixDurationSec = 0
const deckNormDb: Record<AudioDeckId, number> = { a: 0, b: 0 }
const deckNormOn: Record<AudioDeckId, boolean> = { a: false, b: false }
let wired = false, bypassTimer: ReturnType<typeof setTimeout> | undefined, rewireTimer: ReturnType<typeof setTimeout> | undefined
let media: HTMLAudioElement | undefined, fade: GainNode | undefined

const otherDeck = (deck: AudioDeckId): AudioDeckId => deck === 'a' ? 'b' : 'a'
const deckNeedsEffects = (deck: AudioDeckId) => deckNormOn[deck] || deckNormDb[deck] !== 0
const wantsEffects = () =>
  !equalizerIsFlat(effects)
  || mixActive
  || mixPrepared
  || deckNeedsEffects(activeDeck)
  || (mixActive && deckNeedsEffects(otherDeck(activeDeck)))
const deckPlaying = (deck: AudioDeckId) => {
  const el = decks[deck]?.element
  return !!el && !el.paused && !el.ended
}
const playing = () => deckPlaying('a') || deckPlaying('b') || (!!media && !media.paused && !media.ended)

function wire(withEffects: boolean) {
  if (!context || !analyser || !mixBus) return
  mixBus.disconnect(); analyser.disconnect()
  if (nodes) { nodes.preamp.disconnect(); nodes.filters.forEach(filter => filter.disconnect()); nodes.limiter.disconnect(); nodes.trim.disconnect(); nodes.clip.disconnect() }
  if (withEffects && nodes) {
    let previousNode: AudioNode = mixBus
    for (const node of [nodes.preamp, ...nodes.filters, nodes.limiter, nodes.trim, nodes.clip]) { previousNode.connect(node); previousNode = node }
    previousNode.connect(analyser)
    wired = true
  } else { mixBus.connect(analyser); wired = false }
  analyser.connect(fade ?? context.destination)
}

/**
 * The compressor delays the signal by about 6 ms (lookahead), so swapping the path while audio plays would insert a gap or
 * skip a few milliseconds. While idle (track load, paused) the path changes immediately; while playing the output is
 * faded out over 10 ms, rewired and faded back in. The fade node is a zero-latency unity gain created only on demand, so
 * default users keep mixBus > analyser > destination.
 */
const FADE_SECONDS = 0.01
function syncWiring() {
  if (!context || !nodes || !analyser || !mixBus || rewireTimer) return
  const want = wantsEffects()
  if (want === wired) return
  if (!playing() || context.state !== 'running') { wire(want); return }
  if (!fade) {
    fade = context.createGain(); fade.connect(context.destination)
    analyser.disconnect(); analyser.connect(fade)
  }
  const gain = fade.gain, now = context.currentTime
  gain.cancelScheduledValues(0); gain.setValueAtTime(gain.value, now); gain.linearRampToValueAtTime(0, now + FADE_SECONDS)
  rewireTimer = setTimeout(() => {
    rewireTimer = undefined
    try {
      const next = wantsEffects()
      if (next !== wired) wire(next)
      const at = context!.currentTime
      gain.cancelScheduledValues(0); gain.setValueAtTime(0, at); gain.linearRampToValueAtTime(1, at + FADE_SECONDS)
    } catch { try { gain.cancelScheduledValues(0); gain.value = 1 } catch { /* Keep the current path. */ } }
  }, FADE_SECONDS * 1000 + 5)
}

/** Moves a param to `value`: immediately while idle or not running, otherwise with a short ramp against clicks. */
function ramp(param: AudioParam, value: number, linearMs = 0, immediate = false) {
  if (!context) return
  if (immediate || context.state !== 'running') { param.cancelScheduledValues(0); param.value = value; return }
  const now = context.currentTime
  const current = param.value
  let held = false
  if (typeof param.cancelAndHoldAtTime === 'function') {
    try {
      param.cancelAndHoldAtTime(now)
      held = true
    } catch {
      param.cancelScheduledValues(0)
    }
  } else {
    param.cancelScheduledValues(0)
  }
  if (!held) param.setValueAtTime(current, now)
  if (linearMs > 0) param.linearRampToValueAtTime(value, now + linearMs / 1000)
  else param.setTargetAtTime(value, now, PARAM_SMOOTHING)
}

function applyEffects(immediate = false) {
  try {
    if (!context || !nodes) return
    clearTimeout(bypassTimer); bypassTimer = undefined
    const idle = immediate || !playing()
    if (wantsEffects() && !wired) syncWiring()
    const flat = equalizerIsFlat(effects)
    nodes.filters.forEach((filter, i) => ramp(filter.gain, flat ? 0 : effects.equalizer.bands[i] ?? 0, 0, idle))
    ramp(nodes.preamp.gain, flat ? 1 : dbToGain(effects.equalizer.preamp), 0, idle)
    for (const id of ['a', 'b'] as const) {
      const channel = decks[id]
      if (!channel) continue
      const deckIdle = immediate || !deckPlaying(id)
      ramp(channel.normGain.gain, dbToGain(deckNormDb[id]), GAIN_RAMP_MS, deckIdle)
    }
    if (!wantsEffects() && wired) {
      // Leave the effect nodes out of the path: right away while idle, else once the gains have settled back to neutral.
      if (idle) syncWiring()
      else bypassTimer = setTimeout(() => { try { syncWiring() } catch { /* Keep the current path. */ } }, GAIN_RAMP_MS + 150)
    }
  } catch { try { wire(false) } catch { /* Playback remains the primary capability. */ } }
}

/** Equalizer and normalization settings of this device; safe to call before the graph exists. */
export function setAudioEffects(settings: AudioEffectsSettings) {
  effects = settings
  applyEffects()
}

/** Gain of the whole mix, for the sleep timer fade; false without a running graph (iOS ignores the element volume). */
export function setMixVolume(gain: number): boolean {
  if (!context || !mixBus || context.state !== 'running') return false
  try { ramp(mixBus.gain, gain, gain < 1 ? 60 : 0, gain >= 1); return true } catch { return false }
}

/** Per-deck normalization gain in dB (`enabled`: the setting is on), applied with a `GAIN_RAMP_MS` ramp. Safe to call before the graph exists. */
export function setDeckNormalizationGain(deck: AudioDeckId, db: number, enabled = db !== 0) {
  const on = !!enabled
  deckNormOn[deck] = on
  deckNormDb[deck] = on && Number.isFinite(db) ? db : 0
  applyEffects()
}

/** Active-deck normalization gain in dB; keeps existing single-deck callers working. */
export function setNormalizationGain(db: number, enabled = db !== 0) {
  setDeckNormalizationGain(activeDeck, db, enabled)
}

/** Switches the active deck cleanly at unity gain and silences standby without scheduling curves. */
export function setActiveAudioDeck(deck: AudioDeckId) {
  const standby = otherDeck(deck)
  activeDeck = deck
  mixActive = false
  mixPrepared = false
  mixStartTime = null
  mixDurationSec = 0
  deckNormOn[standby] = false
  deckNormDb[standby] = 0
  media = decks[deck]?.element ?? media
  try {
    if (context) {
      const activeNodes = decks[deck]
      const standbyNodes = decks[standby]
      if (activeNodes) {
        activeNodes.mixGain.gain.cancelScheduledValues(0)
        activeNodes.mixGain.gain.value = 1
        activeNodes.bassFilter.gain.cancelScheduledValues(0)
        activeNodes.bassFilter.gain.value = 0
      }
      if (standbyNodes) {
        standbyNodes.mixGain.gain.cancelScheduledValues(0)
        standbyNodes.mixGain.gain.value = 0
        standbyNodes.bassFilter.gain.cancelScheduledValues(0)
        standbyNodes.bassFilter.gain.value = 0
        standbyNodes.normGain.gain.cancelScheduledValues(0)
        standbyNodes.normGain.gain.value = 1
      }
    }
    applyEffects(!playing())
  } catch { /* Playback remains the primary capability. */ }
}

/** Ensures the effects/limiter chain is wired before a crossfade starts to prevent mid-crossfade rewire clicks. */
export function prepareMixGraph() {
  clearTimeout(bypassTimer); bypassTimer = undefined
  mixPrepared = true
  try {
    if (!context) return
    if (context.state === 'suspended') void context.resume().catch(() => {})
    if (wantsEffects() && !wired) syncWiring()
  } catch { /* Playback remains the primary capability. */ }
}

/** Releases a pre-wired mix preparation flag when a preloaded transition is invalidated before starting. */
export function cancelPreparedMixGraph() {
  mixPrepared = false
  applyEffects()
}

/** Schedules sample-accurate equal-power curves and 220 Hz bass-swap filters across `outgoing` and `incoming`. */
export function scheduleMixTransition(outgoing: AudioDeckId, incoming: AudioDeckId, plan: TransitionPlan) {
  clearTimeout(bypassTimer); bypassTimer = undefined
  activeDeck = incoming
  mixPrepared = false
  media = decks[incoming]?.element ?? media
  const durationSec = Number.isFinite(plan.durationSec) ? plan.durationSec : 0
  if (durationSec <= 0.01) {
    finishMixTransition(incoming)
    return
  }
  mixActive = true
  mixStartTime = null
  mixDurationSec = 0
  try {
    if (!context) return
    if (context.state === 'suspended') void context.resume().catch(() => {})
    const outDeck = decks[outgoing]
    const inDeck = decks[incoming]
    if (!outDeck || !inDeck) {
      applyEffects()
      return
    }
    if (wantsEffects() && !wired) syncWiring()

    const now = context.currentTime
    const outCurve = new Float32Array(CURVE_SAMPLES)
    const inCurve = new Float32Array(CURVE_SAMPLES)
    for (let i = 0; i < CURVE_SAMPLES; i++) {
      const p = i / (CURVE_SAMPLES - 1)
      const gains = equalPowerGains(p, plan.outCurvePower, plan.inCurvePower, plan.outHold)
      outCurve[i] = i === 0 ? 1 : i === CURVE_SAMPLES - 1 ? 0 : Math.max(0, Math.min(1, gains.outGain))
      inCurve[i] = i === 0 ? 0 : i === CURVE_SAMPLES - 1 ? 1 : Math.max(0, Math.min(1, gains.inGain))
    }

    outDeck.mixGain.gain.cancelScheduledValues(0)
    outDeck.mixGain.gain.setValueCurveAtTime(outCurve, now, durationSec)

    inDeck.mixGain.gain.cancelScheduledValues(0)
    inDeck.mixGain.gain.setValueCurveAtTime(inCurve, now, durationSec)

    outDeck.bassFilter.gain.cancelScheduledValues(0)
    inDeck.bassFilter.gain.cancelScheduledValues(0)
    if (plan.bassSwap) {
      outDeck.bassFilter.gain.setValueAtTime(0, now)
      outDeck.bassFilter.gain.setValueAtTime(0, now + durationSec * 0.15)
      outDeck.bassFilter.gain.linearRampToValueAtTime(BASS_SWAP_CUT_DB, now + durationSec * 0.75)

      inDeck.bassFilter.gain.setValueAtTime(BASS_SWAP_CUT_DB, now)
      inDeck.bassFilter.gain.setValueAtTime(BASS_SWAP_CUT_DB, now + durationSec * 0.25)
      inDeck.bassFilter.gain.linearRampToValueAtTime(0, now + durationSec * 0.85)
    } else {
      outDeck.bassFilter.gain.setValueAtTime(0, now)
      inDeck.bassFilter.gain.setValueAtTime(0, now)
    }

    mixStartTime = now
    mixDurationSec = durationSec
  } catch { /* Playback remains the primary capability. */ }
}

/** Completes a mix transition, resetting the standby channel and releasing the limiter if no longer needed. */
export function finishMixTransition(active: AudioDeckId, recoveryMs = FADE_SECONDS * 1000) {
  const standby = otherDeck(active)
  activeDeck = active
  mixActive = false
  mixPrepared = false
  mixStartTime = null
  mixDurationSec = 0
  deckNormOn[standby] = false
  deckNormDb[standby] = 0
  media = decks[active]?.element ?? media
  try {
    if (context) {
      const activeNodes = decks[active]
      const standbyNodes = decks[standby]
      const live = playing() && context.state === 'running'
      if (activeNodes) {
        if (Math.abs(activeNodes.mixGain.gain.value - 1) > 0.005 && live) {
          ramp(activeNodes.mixGain.gain, 1, recoveryMs, false)
        } else {
          activeNodes.mixGain.gain.cancelScheduledValues(0)
          activeNodes.mixGain.gain.value = 1
        }
        if (Math.abs(activeNodes.bassFilter.gain.value) > 0.05 && live) {
          ramp(activeNodes.bassFilter.gain, 0, recoveryMs, false)
        } else {
          activeNodes.bassFilter.gain.cancelScheduledValues(0)
          activeNodes.bassFilter.gain.value = 0
        }
      }
      if (standbyNodes) {
        standbyNodes.mixGain.gain.cancelScheduledValues(0)
        standbyNodes.mixGain.gain.value = 0
        standbyNodes.bassFilter.gain.cancelScheduledValues(0)
        standbyNodes.bassFilter.gain.value = 0
        standbyNodes.normGain.gain.cancelScheduledValues(0)
        standbyNodes.normGain.gain.value = 1
      }
    }
    applyEffects()
  } catch { /* Playback remains the primary capability. */ }
}

/** Cancels scheduled mix curves on both decks with a 10 ms anti-click ramp toward `keepDeck`. */
export function cancelMixTransition(keepDeck: AudioDeckId) {
  const other = otherDeck(keepDeck)
  activeDeck = keepDeck
  mixActive = false
  mixPrepared = false
  mixStartTime = null
  mixDurationSec = 0
  deckNormOn[other] = false
  deckNormDb[other] = 0
  media = decks[keepDeck]?.element ?? media
  try {
    if (context) {
      const idle = !playing() || context.state !== 'running'
      const keepNodes = decks[keepDeck]
      const otherNodes = decks[other]
      if (keepNodes) {
        ramp(keepNodes.mixGain.gain, 1, FADE_SECONDS * 1000, idle)
        ramp(keepNodes.bassFilter.gain, 0, FADE_SECONDS * 1000, idle)
      }
      if (otherNodes) {
        ramp(otherNodes.mixGain.gain, 0, FADE_SECONDS * 1000, idle)
        ramp(otherNodes.bassFilter.gain, 0, FADE_SECONDS * 1000, idle)
        otherNodes.normGain.gain.cancelScheduledValues(0)
        otherNodes.normGain.gain.value = 1
      }
    }
    applyEffects()
  } catch { /* Playback remains the primary capability. */ }
}

let meterSamples: Float32Array<ArrayBuffer> | undefined
/**
 * RMS of what a deck played in the last ~90 ms, before gains; null without a running graph. The browser applies the
 * element volume before the graph, so it is undone here: turning the volume down is not the end of a song.
 */
export function deckLevel(deck: AudioDeckId): number | null {
  const meter = decks[deck]?.meter
  const volume = decks[deck]?.element.volume ?? 1
  if (!meter || context?.state !== 'running' || volume < 0.01) return null
  if (meterSamples?.length !== meter.fftSize) meterSamples = new Float32Array(meter.fftSize)
  meter.getFloatTimeDomainData(meterSamples)
  let sum = 0
  for (const sample of meterSamples) sum += sample * sample
  return Math.sqrt(sum / meterSamples.length) / volume
}

/** Ends the current overlap early: both decks reach their final level in `seconds`. */
export function shortenMixTransition(outgoing: AudioDeckId, incoming: AudioDeckId, seconds: number) {
  try {
    const out = decks[outgoing], into = decks[incoming]
    if (out) ramp(out.mixGain.gain, 0, seconds * 1000)
    if (into) { ramp(into.mixGain.gain, 1, seconds * 1000); ramp(into.bassFilter.gain, 0, seconds * 1000) }
  } catch { /* Playback remains the primary capability. */ }
}

/** Clamps an elapsed mix time (in seconds) to `[0, durationSec]`. */
export function clampMixElapsed(elapsedSec: number, durationSec: number): number {
  if (!Number.isFinite(elapsedSec) || !Number.isFinite(durationSec) || durationSec <= 0) return 0
  return Math.max(0, Math.min(durationSec, elapsedSec))
}

/** Elapsed seconds since the scheduled Web Audio mix curve started, or null when no curve is active. */
export function mixElapsedSec(): number | null {
  if (!context || !mixActive || mixStartTime === null || mixDurationSec <= 0) return null
  return clampMixElapsed(context.currentTime - mixStartTime, mixDurationSec)
}

/** Read-only diagnostic of the real graph (AudioParam values), for tests and support. */
export function audioGraphState() {
  const round = (value: number) => Math.round(value * 100) / 100 + 0
  const activeChannel = decks[activeDeck]
  const normLinear = activeChannel?.normGain.gain.value
  return {
    connected: !!context && (!!decks.a || !!decks.b),
    active: wired,
    bands: nodes ? nodes.filters.map(filter => round(filter.gain.value)) : new Array<number>(EQ_BAND_COUNT).fill(0),
    preamp: nodes ? round(gainToDb(nodes.preamp.gain.value)) : 0,
    normalizationDb: normLinear && normLinear > 0 ? round(gainToDb(normLinear)) : 0,
    limiter: wired,
    mixActive,
    activeDeck,
  }
}
if (typeof globalThis !== 'undefined') (globalThis as Record<string, unknown>).__openfyAudioGraph = audioGraphState

function ensureContext() {
  if (typeof AudioContext === 'undefined') return undefined
  if (!context) {
    const ctx = context = new AudioContext()
    mixBus = ctx.createGain()
    analyser = ctx.createAnalyser(); analyser.fftSize = 2048; analyser.smoothingTimeConstant = 0
    mixBus.connect(analyser); analyser.connect(ctx.destination)
    spectrum = new Uint8Array(analyser.frequencyBinCount)
    try {
      const limiter = ctx.createDynamicsCompressor()
      limiter.threshold.value = LIMITER.thresholdDb; limiter.knee.value = 0; limiter.ratio.value = LIMITER_RATIO
      limiter.attack.value = LIMITER.attackMs / 1000; limiter.release.value = LIMITER.releaseMs / 1000
      const trim = ctx.createGain(); trim.gain.value = 1 / LIMITER_MAKEUP
      const clip = ctx.createWaveShaper(); clip.curve = clipCurve(); clip.oversample = 'none'
      nodes = {
        preamp: ctx.createGain(), limiter, trim, clip,
        filters: EQ_BANDS.map((frequency, i) => {
          const filter = ctx.createBiquadFilter()
          filter.type = bandType(i); filter.frequency.value = frequency; filter.Q.value = EQ_Q; filter.gain.value = 0
          return filter
        }),
      }
    } catch { nodes = undefined; wire(false) /* Effects unavailable: stay on the plain path. */ }
  }
  return context
}

function attachDeck(id: AudioDeckId, audio: HTMLAudioElement): boolean {
  if (!context || !mixBus || decks[id]?.element === audio || connectedElements.has(audio)) return false
  connectedElements.add(audio)
  audio.addEventListener('pause', () => applyEffects(), { passive: true } as AddEventListenerOptions)
  const source = context.createMediaElementSource(audio)
  // An analyser passes its input through untouched.
  const meter = context.createAnalyser()
  meter.fftSize = 4096
  const normGain = context.createGain()
  normGain.gain.value = dbToGain(deckNormDb[id])
  const bassFilter = context.createBiquadFilter()
  bassFilter.type = 'lowshelf'
  bassFilter.frequency.value = BASS_SWAP_FREQUENCY_HZ
  bassFilter.Q.value = Math.SQRT1_2
  bassFilter.gain.value = 0
  const mixGain = context.createGain()
  mixGain.gain.value = id === activeDeck ? 1 : 0
  source.connect(meter)
  meter.connect(normGain)
  normGain.connect(bassFilter)
  bassFilter.connect(mixGain)
  mixGain.connect(mixBus)
  decks[id] = { element: audio, source, meter, normGain, bassFilter, mixGain }
  return true
}

/** Attaches both deck elements once into the dual-deck mixer graph. Never suspend it while media can play. */
export function connectAudioDecks(deckA: HTMLAudioElement, deckB: HTMLAudioElement) {
  try {
    const ctx = ensureContext()
    if (!ctx) return
    const attachedA = attachDeck('a', deckA)
    const attachedB = attachDeck('b', deckB)
    media = decks[activeDeck]?.element ?? deckA
    if (attachedA || attachedB) applyEffects(!playing())
    if (ctx.state === 'suspended') void ctx.resume().catch(() => {})
  } catch { /* Playback remains the primary capability. */ }
}

/** Single-deck fallback; attaches `audio` once and preserves the dual-deck topology. */
export function connectAudioAnalysis(audio: HTMLAudioElement) {
  try {
    const ctx = ensureContext()
    if (!ctx) return
    if (!decks[activeDeck]) attachDeck(activeDeck, audio)
    media = decks[activeDeck]?.element ?? audio
    applyEffects(true)
    if (ctx.state === 'suspended') void ctx.resume().catch(() => {})
  } catch { /* Playback remains the primary capability. */ }
}
/**
 * Only the CSS fallback reads the bands as custom properties. They are written on that element, never on <html>:
 * changing a root custom property every frame restyles the whole page. Touch devices sample at 30 FPS, like the
 * WebGL ambient that reads `audioBands()`.
 */
let fallbackElements: HTMLCollectionOf<HTMLElement> | undefined
export function ambientAnalysis(enabled: boolean) {
  cancelAnimationFrame(animation)
  if (!fallbackElements) {
    fallbackElements = document.getElementsByClassName('ambient fallback') as HTMLCollectionOf<HTMLElement>
  }
  if (!enabled || !analyser || !context || !spectrum) {
    bass = mid = high = 0
    if (fallbackElements.length) {
      for (const element of fallbackElements) for (const band of ['bass', 'mid', 'high']) element.style.setProperty('--audio-' + band, '0')
    }
    return
  }
  previous = performance.now()
  const interval = (matchMedia('(pointer: coarse)').matches ? 1000 / 30 : 1000 / 60) - 2
  function tick(now: number) {
    if (!analyser || !context || !spectrum) return
    if (interval && now - previous < interval) { animation = requestAnimationFrame(tick); return }
    analyser.getByteFrequencyData(spectrum)
    const bands = [0, 0, 0], counts = [0, 0, 0]
    for (let i = 1; i < spectrum.length; i++) {
      const hz = i * context.sampleRate / analyser.fftSize, band = hz < 250 ? 0 : hz < 2500 ? 1 : 2
      bands[band]! += spectrum[i]! / 255; counts[band]!++
    }
    const dt = Math.min(.1, (now - previous) / 1000); previous = now
    const envelope = (value: number, target: number) => value + (target - value) * (1 - Math.exp(-dt / (target > value ? .06 : .26)))
    bass = envelope(bass, bands[0]! / Math.max(1, counts[0]!)); mid = envelope(mid, bands[1]! / Math.max(1, counts[1]!)); high = envelope(high, bands[2]! / Math.max(1, counts[2]!))
    if (fallbackElements?.length) {
      for (const element of fallbackElements) for (const [band, value] of [['bass', bass], ['mid', mid], ['high', high]] as const) element.style.setProperty('--audio-' + band, value.toFixed(3))
    }
    animation = requestAnimationFrame(tick)
  }
  animation = requestAnimationFrame(tick)
}
/** Current enveloped band levels (0..1), read by the WebGL ambient renderer every frame. */
export const audioBands = () => ({ bass, mid, high })

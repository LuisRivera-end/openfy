import { EQ_BANDS, EQ_BAND_COUNT, EQ_Q, bandType, equalizerIsFlat, DEFAULT_AUDIO_EFFECTS, type AudioEffectsSettings } from '../../shared/utils/equalizer'
import { GAIN_RAMP_MS, LIMITER, dbToGain, gainToDb } from '../../shared/utils/loudness'
import { limiterMakeupGain } from './limiter-curve'

let context: AudioContext | undefined, analyser: AnalyserNode | undefined, source: MediaElementAudioSourceNode | undefined
let spectrum: Uint8Array<ArrayBuffer> | undefined, animation = 0, previous = 0, bass = 0, mid = 0, high = 0

/**
 * Chain (docs/superpowers/specs/2026-11-27-audio-effects-design.md):
 *   source > preamp > 10 biquads > normalization > limiter > limiter trim > safety clip > analyser > destination
 * When the equalizer is flat and the normalization gain is 0 dB the effect nodes are disconnected and the graph is
 * exactly source > analyser > destination, as before effects existed.
 *
 * A DynamicsCompressorNode multiplies its output by an automatic makeup gain, (1 / fullRangeGain) ^ 0.6 (Web Audio
 * specification). `LIMITER_MAKEUP` evaluates that formula for threshold -1 dB, knee 0 and ratio 20; the trim node
 * applies its inverse so signals below the threshold keep unity gain.
 */
const LIMITER_RATIO = 20
const LIMITER_MAKEUP = limiterMakeupGain({ thresholdDb: LIMITER.thresholdDb, kneeDb: 0, ratio: LIMITER_RATIO })
const PARAM_SMOOTHING = 0.015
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
interface EffectNodes { preamp: GainNode, filters: BiquadFilterNode[], normalization: GainNode, limiter: DynamicsCompressorNode, trim: GainNode, clip: WaveShaperNode }
let nodes: EffectNodes | undefined
let effects: AudioEffectsSettings = DEFAULT_AUDIO_EFFECTS
let normalizationDb = 0
let wired = false, bypassTimer: ReturnType<typeof setTimeout> | undefined, rewireTimer: ReturnType<typeof setTimeout> | undefined
let media: HTMLAudioElement | undefined, fade: GainNode | undefined
/** "Ajustar volumen" is on: the effect path stays wired (neutral gains) so a late per-track gain never rewires mid-track. */
let normalizationOn = false

const wantsEffects = () => !equalizerIsFlat(effects) || normalizationOn || normalizationDb !== 0
const playing = () => !!media && !media.paused && !media.ended

function wire(withEffects: boolean) {
  if (!context || !analyser || !source) return
  source.disconnect(); analyser.disconnect()
  if (nodes) { nodes.preamp.disconnect(); nodes.filters.forEach(filter => filter.disconnect()); nodes.normalization.disconnect(); nodes.limiter.disconnect(); nodes.trim.disconnect(); nodes.clip.disconnect() }
  if (withEffects && nodes) {
    let previousNode: AudioNode = source
    for (const node of [nodes.preamp, ...nodes.filters, nodes.normalization, nodes.limiter, nodes.trim, nodes.clip]) { previousNode.connect(node); previousNode = node }
    previousNode.connect(analyser)
    wired = true
  } else { source.connect(analyser); wired = false }
  analyser.connect(fade ?? context.destination)
}

/**
 * The compressor delays the signal by about 6 ms (lookahead), so swapping the path while audio plays would insert a gap or
 * skip a few milliseconds. While idle (track load, paused) the path changes immediately; while playing the output is
 * faded out over 10 ms, rewired and faded back in. The fade node is a zero-latency unity gain created only on demand, so
 * default users keep source > analyser > destination.
 */
const FADE_SECONDS = 0.01
function syncWiring() {
  if (!context || !nodes || !analyser || rewireTimer) return
  const want = wantsEffects()
  if (want === wired) return
  if (!playing() || context.state !== 'running') { wire(want); return }
  if (!fade) {
    fade = context.createGain(); fade.connect(context.destination)
    analyser.disconnect(); analyser.connect(fade)
  }
  const gain = fade.gain, now = context.currentTime
  gain.cancelScheduledValues(now); gain.setValueAtTime(gain.value, now); gain.linearRampToValueAtTime(0, now + FADE_SECONDS)
  rewireTimer = setTimeout(() => {
    rewireTimer = undefined
    try {
      wire(wantsEffects())
      const at = context!.currentTime
      gain.cancelScheduledValues(at); gain.setValueAtTime(0, at); gain.linearRampToValueAtTime(1, at + FADE_SECONDS)
    } catch { try { gain.cancelScheduledValues(0); gain.value = 1 } catch { /* Keep the current path. */ } }
  }, FADE_SECONDS * 1000 + 5)
}

/** Moves a param to `value`: immediately while idle or not running, otherwise with a short ramp against clicks. */
function ramp(param: AudioParam, value: number, linearMs = 0, immediate = false) {
  if (!context) return
  if (immediate || context.state !== 'running') { param.cancelScheduledValues(0); param.value = value; return }
  const now = context.currentTime
  param.cancelScheduledValues(now)
  if (linearMs > 0) { param.setValueAtTime(param.value, now); param.linearRampToValueAtTime(value, now + linearMs / 1000) }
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
    ramp(nodes.normalization.gain, dbToGain(normalizationDb), GAIN_RAMP_MS, idle)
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

/** Per-track normalization gain in dB (`enabled`: the setting is on), applied with a `GAIN_RAMP_MS` ramp. Safe to call before the graph exists. */
export function setNormalizationGain(db: number, enabled = db !== 0) {
  normalizationDb = Number.isFinite(db) ? db : 0
  normalizationOn = enabled
  applyEffects()
}

/** Read-only diagnostic of the real graph (AudioParam values), for tests and support. */
export function audioGraphState() {
  const round = (value: number) => Math.round(value * 100) / 100 + 0
  return {
    connected: !!context && !!source,
    active: wired,
    bands: nodes ? nodes.filters.map(filter => round(filter.gain.value)) : new Array<number>(EQ_BAND_COUNT).fill(0),
    preamp: nodes ? round(gainToDb(nodes.preamp.gain.value)) : 0,
    normalizationDb: nodes ? round(gainToDb(nodes.normalization.gain.value)) : 0,
    limiter: wired,
  }
}
if (typeof globalThis !== 'undefined') (globalThis as Record<string, unknown>).__openfyAudioGraph = audioGraphState

/** This graph is attached once. Never suspend it while the media element can play. */
export function connectAudioAnalysis(audio: HTMLAudioElement) {
  try {
    if (!context) {
      const ctx = context = new AudioContext()
      media = audio
      audio.addEventListener('pause', () => applyEffects(), { passive: true } as AddEventListenerOptions)
      analyser = ctx.createAnalyser(); analyser.fftSize = 2048; analyser.smoothingTimeConstant = 0
      source = ctx.createMediaElementSource(audio); source.connect(analyser); analyser.connect(ctx.destination)
      spectrum = new Uint8Array(analyser.frequencyBinCount)
      try {
        const limiter = ctx.createDynamicsCompressor()
        limiter.threshold.value = LIMITER.thresholdDb; limiter.knee.value = 0; limiter.ratio.value = LIMITER_RATIO
        limiter.attack.value = LIMITER.attackMs / 1000; limiter.release.value = LIMITER.releaseMs / 1000
        const trim = ctx.createGain(); trim.gain.value = 1 / LIMITER_MAKEUP
        const clip = ctx.createWaveShaper(); clip.curve = clipCurve(); clip.oversample = 'none'
        nodes = { preamp: ctx.createGain(), normalization: ctx.createGain(), limiter, trim, clip,
          filters: EQ_BANDS.map((frequency, i) => {
            const filter = ctx.createBiquadFilter()
            filter.type = bandType(i); filter.frequency.value = frequency; filter.Q.value = EQ_Q; filter.gain.value = 0
            return filter
          }) }
        applyEffects(true)
      } catch { nodes = undefined; wire(false) /* Effects unavailable: stay on the plain path. */ }
    }
    if (context.state === 'suspended') void context.resume().catch(() => {})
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

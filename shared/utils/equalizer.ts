import type { TransitionMode } from '../types/music'
import { DEFAULT_CROSSFADE_SECONDS, DEFAULT_SMART_DURATION, DEFAULT_TRANSITION_MODE, sanitizeCrossfadeSeconds, sanitizeSmartDuration, sanitizeTransitionMode } from './mix-analysis'

/**
 * Equalizer rules shared by the PWA (Web Audio BiquadFilterNode), the native Windows app
 * (Openfy.Core, NAudio) and Android (Kotlin). Every client runs the same ten biquads, so the
 * coefficients below follow the RBJ Audio EQ Cookbook exactly as the Web Audio specification
 * defines BiquadFilterNode. Values are pinned by tests/fixtures/audio-effects-contract.json;
 * change every twin and the fixture together.
 */
export const EQ_BANDS = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000] as const
export const EQ_BAND_COUNT = EQ_BANDS.length
/** Quality factor of the eight peaking bands (band 0 is a low shelf, band 9 a high shelf). */
export const EQ_Q = 1.41
export const EQ_MAX_GAIN_DB = 12
export const EQ_MAX_PREAMP_DB = 12
export const MAX_CUSTOM_PRESETS = 12
export const MAX_PRESET_NAME = 40
/** Reserved preset id: bands edited by hand and not saved as a preset. */
export const MANUAL_PRESET_ID = 'manual'
export const FLAT_PRESET_ID = 'flat'

export type BiquadType = 'lowshelf' | 'peaking' | 'highshelf'
export interface BiquadCoefficients { b0: number, b1: number, b2: number, a1: number, a2: number }

/** Filter type of a band index: shelf at both ends, peaking in between. */
export const bandType = (index: number): BiquadType => index === 0 ? 'lowshelf' : index === EQ_BAND_COUNT - 1 ? 'highshelf' : 'peaking'

const clamp = (value: number, low: number, high: number) => Math.min(high, Math.max(low, value))

/** Name as stored: trimmed, at most MAX_PRESET_NAME UTF-16 units without cutting a surrogate pair, trimmed again. */
export function sanitizePresetName(raw: string): string {
  let name = raw.trim().slice(0, MAX_PRESET_NAME)
  const last = name.charCodeAt(name.length - 1)
  if (last >= 0xD800 && last <= 0xDBFF) name = name.slice(0, -1)
  return name.trim()
}

/**
 * Comparison key of a preset name: NFD, combining marks removed, lowercased without locale rules. The Windows
 * (`Equalizer.PresetNameKey`) and Android (`EqualizerEdits.presetNameKey`) twins produce the same key.
 */
export const presetNameKey = (name: string): string => name.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase()

/** True when `name` (already sanitized) equals, by comparison key, a reserved name (see `reservedPresetNames` in `preset-names.ts`) or another custom preset. */
export function presetNameTaken(name: string, customPresets: readonly { id: string, name: string }[], reservedNames: readonly string[], exceptId?: string): boolean {
  const key = presetNameKey(name)
  return reservedNames.some(reserved => presetNameKey(reserved) === key)
    || customPresets.some(preset => preset.id !== exceptId && presetNameKey(preset.name) === key)
}

/**
 * Normalized biquad coefficients (a0 divided out). Shelves use slope S = 1, which the Web Audio
 * specification reduces to alpha = sin(w0) / 2 * sqrt(2).
 */
export function biquadCoefficients(type: BiquadType, frequency: number, gainDb: number, q: number, sampleRate: number): BiquadCoefficients {
  const nyquist = sampleRate / 2
  const f = clamp(Number.isFinite(frequency) ? frequency : 1000, 1e-3, nyquist * 0.999)
  const gain = Number.isFinite(gainDb) ? gainDb : 0
  const A = 10 ** (gain / 40)
  const w0 = 2 * Math.PI * f / sampleRate
  const cos = Math.cos(w0), sin = Math.sin(w0)
  let b0: number, b1: number, b2: number, a0: number, a1: number, a2: number
  if (type === 'peaking') {
    const alpha = sin / (2 * (q > 0 ? q : EQ_Q))
    b0 = 1 + alpha * A; b1 = -2 * cos; b2 = 1 - alpha * A
    a0 = 1 + alpha / A; a1 = -2 * cos; a2 = 1 - alpha / A
  } else {
    const alpha = sin / 2 * Math.SQRT2, k = 2 * Math.sqrt(A) * alpha
    if (type === 'lowshelf') {
      b0 = A * ((A + 1) - (A - 1) * cos + k); b1 = 2 * A * ((A - 1) - (A + 1) * cos); b2 = A * ((A + 1) - (A - 1) * cos - k)
      a0 = (A + 1) + (A - 1) * cos + k; a1 = -2 * ((A - 1) + (A + 1) * cos); a2 = (A + 1) + (A - 1) * cos - k
    } else {
      b0 = A * ((A + 1) + (A - 1) * cos + k); b1 = -2 * A * ((A - 1) + (A + 1) * cos); b2 = A * ((A + 1) + (A - 1) * cos - k)
      a0 = (A + 1) - (A - 1) * cos + k; a1 = 2 * ((A - 1) - (A + 1) * cos); a2 = (A + 1) - (A - 1) * cos - k
    }
  }
  return { b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0 }
}

/** Coefficients of band `index` for a given gain. */
export const bandCoefficients = (index: number, gainDb: number, sampleRate: number) =>
  biquadCoefficients(bandType(index), EQ_BANDS[index]!, gainDb, EQ_Q, sampleRate)

/** Magnitude response in dB of one biquad at `frequency`. */
export function magnitudeDb(c: BiquadCoefficients, frequency: number, sampleRate: number): number {
  const w = 2 * Math.PI * frequency / sampleRate
  const re = (x0: number, x1: number, x2: number) => x0 + x1 * Math.cos(w) + x2 * Math.cos(2 * w)
  const im = (x1: number, x2: number) => -(x1 * Math.sin(w) + x2 * Math.sin(2 * w))
  const nr = re(c.b0, c.b1, c.b2), ni = im(c.b1, c.b2)
  const dr = re(1, c.a1, c.a2), di = im(c.a1, c.a2)
  return 10 * Math.log10((nr * nr + ni * ni) / (dr * dr + di * di))
}

export interface EqPreset { id: string, name: string, bands: readonly number[] }

/** Built-in presets. Bands follow EQ_BANDS (32 Hz ... 16 kHz); the preamp of every preset is 0. */
export const EQ_PRESETS: readonly EqPreset[] = [
  { id: 'flat', name: 'Plano', bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0] },
  { id: 'acoustic', name: 'Acústico', bands: [4, 4, 3, 1, 2, 2, 3, 3, 3, 2] },
  { id: 'bass-booster', name: 'Aumentar graves', bands: [6, 5, 4, 2, 1, 0, 0, 0, 0, 0] },
  { id: 'bass-reducer', name: 'Reducir graves', bands: [-6, -5, -4, -2, -1, 0, 0, 0, 0, 0] },
  { id: 'classical', name: 'Clásica', bands: [2, 1, 0, 0, 0, 0, -1, -2, -2, -3] },
  { id: 'dance', name: 'Dance', bands: [6, 5, 3, 0, 0, -2, -1, 2, 3, 3] },
  { id: 'deep', name: 'Profundo', bands: [4, 3, 2, 1, 0, -1, -2, -3, -4, -5] },
  { id: 'electronic', name: 'Electrónica', bands: [5, 4, 1, 0, -2, 2, 1, 1, 4, 5] },
  { id: 'hip-hop', name: 'Hip-Hop', bands: [5, 4, 1, 3, -1, -1, 1, -1, 2, 3] },
  { id: 'jazz', name: 'Jazz', bands: [3, 2, 1, 2, -2, -2, 0, 1, 2, 3] },
  { id: 'late-night', name: 'Noche', bands: [4, 4, 3, 3, 2, 1, 0, -1, -1, 0] },
  { id: 'latin', name: 'Latina', bands: [3, 2, 0, 0, -1, -1, -1, 0, 3, 4] },
  { id: 'loudness', name: 'Sonoridad', bands: [6, 4, 1, 0, -1, 0, -1, 0, 3, 5] },
  { id: 'lounge', name: 'Lounge', bands: [-3, -1, 1, 2, 4, 3, 1, -1, 2, 1] },
  { id: 'piano', name: 'Piano', bands: [2, 1, 0, 2, 3, 1, 2, 3, 3, 2] },
  { id: 'pop', name: 'Pop', bands: [-1, 1, 3, 4, 3, 0, -1, -1, -1, -1] },
  { id: 'rnb', name: 'R&B', bands: [3, 6, 5, 1, -2, -1, 2, 2, 3, 3] },
  { id: 'rock', name: 'Rock', bands: [5, 4, 3, 1, -1, -1, 1, 3, 4, 5] },
  { id: 'small-speakers', name: 'Altavoces pequeños', bands: [6, 6, 5, 3, 1, 0, -1, -1, -1, -2] },
  { id: 'spoken-word', name: 'Voz hablada', bands: [-3, -2, 0, 2, 4, 5, 5, 4, 2, 0] },
  { id: 'treble-booster', name: 'Aumentar agudos', bands: [0, 0, 0, 0, 0, 1, 3, 4, 5, 6] },
  { id: 'treble-reducer', name: 'Reducir agudos', bands: [0, 0, 0, 0, 0, -1, -3, -4, -5, -6] },
  { id: 'vocal-booster', name: 'Aumentar voces', bands: [-2, -3, -3, 1, 4, 5, 5, 3, 1, 0] }
]

export interface CustomPreset { id: string, name: string, bands: number[], preamp: number }
export interface EqualizerSettings { enabled: boolean, presetId: string, bands: number[], preamp: number }
export interface AudioEffectsSettings {
  equalizer: EqualizerSettings
  customPresets: CustomPreset[]
  normalize: boolean
  transitionMode: TransitionMode
  crossfadeSeconds: number
  smartDuration: boolean
}

export const DEFAULT_AUDIO_EFFECTS: Readonly<AudioEffectsSettings> = Object.freeze({
  equalizer: Object.freeze({ enabled: false, presetId: FLAT_PRESET_ID, bands: Object.freeze(new Array(EQ_BAND_COUNT).fill(0)) as unknown as number[], preamp: 0 }),
  customPresets: Object.freeze([]) as unknown as CustomPreset[],
  normalize: false,
  transitionMode: DEFAULT_TRANSITION_MODE,
  crossfadeSeconds: DEFAULT_CROSSFADE_SECONDS,
  smartDuration: DEFAULT_SMART_DURATION
})

/** Gain clamped to +-12 dB and rounded to 0.1 dB; non-finite values become 0. */
export function sanitizeGain(value: unknown, limit: number = EQ_MAX_GAIN_DB): number {
  const n = typeof value === 'number' ? value : Number.NaN
  if (!Number.isFinite(n)) return 0
  return Math.round(clamp(n, -limit, limit) * 10) / 10 + 0
}

/** Ten sanitized band gains; a wrong length falls back to flat. */
export function sanitizeBands(value: unknown): number[] {
  if (!Array.isArray(value) || value.length !== EQ_BAND_COUNT) return new Array(EQ_BAND_COUNT).fill(0)
  return value.map(item => sanitizeGain(item))
}

const isRecord = (value: unknown): value is Record<string, unknown> => typeof value === 'object' && value !== null && !Array.isArray(value)
const isBuiltIn = (id: string) => EQ_PRESETS.some(preset => preset.id === id)

function sanitizeCustomPresets(value: unknown): CustomPreset[] {
  if (!Array.isArray(value)) return []
  const seen = new Set<string>(), result: CustomPreset[] = []
  for (const item of value) {
    if (result.length >= MAX_CUSTOM_PRESETS) break
    if (!isRecord(item) || typeof item.id !== 'string' || typeof item.name !== 'string') continue
    const id = item.id.trim(), name = sanitizePresetName(item.name)
    if (!id || id.length > 64 || !name || id === MANUAL_PRESET_ID || isBuiltIn(id) || seen.has(id)) continue
    seen.add(id)
    result.push({ id, name, bands: sanitizeBands(item.bands), preamp: sanitizeGain(item.preamp, EQ_MAX_PREAMP_DB) })
  }
  return result
}

/** Bands and preamp of a built-in or custom preset; undefined for `manual` and unknown ids. */
export function presetSettings(id: string, customPresets: readonly CustomPreset[] = []): { bands: number[], preamp: number } | undefined {
  const builtIn = EQ_PRESETS.find(preset => preset.id === id)
  if (builtIn) return { bands: [...builtIn.bands], preamp: 0 }
  const custom = customPresets.find(preset => preset.id === id)
  return custom ? { bands: [...custom.bands], preamp: custom.preamp } : undefined
}

/** Never throws: any input becomes a valid settings object shared by every client. */
export function sanitizeAudioEffects(raw: unknown): AudioEffectsSettings {
  try {
    return sanitizeUnsafe(raw)
  } catch {
    return sanitizeUnsafe(null)
  }
}

function sanitizeUnsafe(raw: unknown): AudioEffectsSettings {
  const source = isRecord(raw) ? raw : {}
  const eq = isRecord(source.equalizer) ? source.equalizer : {}
  const customPresets = sanitizeCustomPresets(source.customPresets)
  const requested = typeof eq.presetId === 'string' ? eq.presetId : FLAT_PRESET_ID
  const presetId = requested === MANUAL_PRESET_ID || isBuiltIn(requested) || customPresets.some(preset => preset.id === requested) ? requested : FLAT_PRESET_ID
  return {
    equalizer: { enabled: eq.enabled === true, presetId, bands: sanitizeBands(eq.bands), preamp: sanitizeGain(eq.preamp, EQ_MAX_PREAMP_DB) },
    customPresets,
    normalize: source.normalize === true,
    transitionMode: sanitizeTransitionMode(source.transitionMode),
    crossfadeSeconds: sanitizeCrossfadeSeconds(source.crossfadeSeconds),
    smartDuration: sanitizeSmartDuration(source.smartDuration)
  }
}

/** True when clients can skip the filters: disabled, or every band and the preamp are 0. */
export const equalizerIsFlat = (settings: Pick<AudioEffectsSettings, 'equalizer'>) =>
  !settings.equalizer.enabled || (settings.equalizer.preamp === 0 && settings.equalizer.bands.every(gain => gain === 0))

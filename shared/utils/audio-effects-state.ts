import type { TransitionMode } from '../types/music'
import { sanitizeCrossfadeSeconds, sanitizeSmartDuration, sanitizeTransitionMode } from './mix-analysis'
import {
  EQ_PRESETS, FLAT_PRESET_ID, MANUAL_PRESET_ID, MAX_CUSTOM_PRESETS, MAX_PRESET_NAME, EQ_BAND_COUNT, EQ_MAX_PREAMP_DB,
  presetSettings, sanitizeGain, sanitizeAudioEffects,
  type AudioEffectsSettings, type CustomPreset
} from './equalizer'
import { isPresetNameTaken } from './preset-names'

/**
 * Pure state transitions of the audio-effects store (app/stores/audio-effects.ts), kept free of Vue and Dexie so they
 * can be unit tested. Every function returns a new settings object and never mutates its input.
 */
export type PresetError = 'full' | 'invalid-name' | 'not-found' | 'duplicate'
export interface PresetView { id: string, name: string, bands: number[], preamp: number, builtIn: boolean }

/** Pseudo-preset shown while the bands were edited by hand. */
export const MANUAL_PRESET_NAME = 'Manual'

/** Trimmed, limited to MAX_PRESET_NAME characters; empty names are invalid. */
export function cleanPresetName(name: unknown): string | undefined {
  if (typeof name !== 'string') return undefined
  const clean = name.trim().slice(0, MAX_PRESET_NAME).trim()
  return clean || undefined
}

export function presetList(settings: AudioEffectsSettings): PresetView[] {
  return [
    ...EQ_PRESETS.map(preset => ({ id: preset.id, name: preset.name, bands: [...preset.bands], preamp: 0, builtIn: true })),
    ...settings.customPresets.map(preset => ({ id: preset.id, name: preset.name, bands: [...preset.bands], preamp: preset.preamp, builtIn: false }))
  ]
}

/** The selected preset, or a `manual` view of the current bands. */
export function activePreset(settings: AudioEffectsSettings): PresetView {
  const { presetId, bands, preamp } = settings.equalizer
  return presetList(settings).find(preset => preset.id === presetId)
    ?? { id: MANUAL_PRESET_ID, name: MANUAL_PRESET_NAME, bands: [...bands], preamp, builtIn: false }
}

const withEqualizer = (settings: AudioEffectsSettings, patch: Partial<AudioEffectsSettings['equalizer']>): AudioEffectsSettings =>
  ({ ...settings, equalizer: { ...settings.equalizer, ...patch } })

export const setEnabledState = (settings: AudioEffectsSettings, enabled: boolean) => withEqualizer(settings, { enabled: !!enabled })

export function selectPresetState(settings: AudioEffectsSettings, id: string): AudioEffectsSettings | undefined {
  const preset = presetSettings(id, settings.customPresets)
  return preset ? withEqualizer(settings, { enabled: true, presetId: id, bands: preset.bands, preamp: preset.preamp }) : undefined
}

export function setBandState(settings: AudioEffectsSettings, index: number, db: number): AudioEffectsSettings {
  if (!Number.isInteger(index) || index < 0 || index >= EQ_BAND_COUNT) return settings
  const bands = [...settings.equalizer.bands]
  bands[index] = sanitizeGain(db)
  return withEqualizer(settings, { enabled: true, presetId: MANUAL_PRESET_ID, bands })
}

export const setPreampState = (settings: AudioEffectsSettings, db: number) =>
  withEqualizer(settings, { enabled: true, presetId: MANUAL_PRESET_ID, preamp: sanitizeGain(db, EQ_MAX_PREAMP_DB) })

/** Back to the flat built-in preset (bands and preamp 0); the enabled switch is untouched. */
export const resetBandsState = (settings: AudioEffectsSettings) =>
  withEqualizer(settings, { presetId: FLAT_PRESET_ID, bands: new Array(EQ_BAND_COUNT).fill(0), preamp: 0 })

export const setNormalizeState = (settings: AudioEffectsSettings, normalize: boolean): AudioEffectsSettings => ({ ...settings, normalize: !!normalize })

export const setTransitionModeState = (settings: AudioEffectsSettings, mode: TransitionMode): AudioEffectsSettings =>
  ({ ...settings, transitionMode: sanitizeTransitionMode(mode) })

export const setCrossfadeSecondsState = (settings: AudioEffectsSettings, seconds: number): AudioEffectsSettings =>
  ({ ...settings, crossfadeSeconds: sanitizeCrossfadeSeconds(seconds) })

export const setSmartDurationState = (settings: AudioEffectsSettings, smartDuration: boolean): AudioEffectsSettings =>
  ({ ...settings, smartDuration: sanitizeSmartDuration(smartDuration) })

/** Saves the current bands and preamp as a custom preset and selects it. */
export function saveCustomPresetState(settings: AudioEffectsSettings, name: string, makeId: () => string): { settings: AudioEffectsSettings, id: string } | { error: PresetError } {
  const clean = cleanPresetName(name)
  if (!clean) return { error: 'invalid-name' }
  if (settings.customPresets.length >= MAX_CUSTOM_PRESETS) return { error: 'full' }
  if (isPresetNameTaken(clean, settings.customPresets)) return { error: 'duplicate' }
  const taken = new Set([...EQ_PRESETS.map(preset => preset.id), MANUAL_PRESET_ID, ...settings.customPresets.map(preset => preset.id)])
  let id = makeId()
  while (taken.has(id)) id = makeId()
  const preset: CustomPreset = { id, name: clean, bands: [...settings.equalizer.bands], preamp: settings.equalizer.preamp }
  return { id, settings: { ...withEqualizer(settings, { enabled: true, presetId: id }), customPresets: [...settings.customPresets, preset] } }
}

export function renameCustomPresetState(settings: AudioEffectsSettings, id: string, name: string): { settings: AudioEffectsSettings } | { error: PresetError } {
  const clean = cleanPresetName(name)
  if (!clean) return { error: 'invalid-name' }
  if (!settings.customPresets.some(preset => preset.id === id)) return { error: 'not-found' }
  if (isPresetNameTaken(clean, settings.customPresets, id)) return { error: 'duplicate' }
  return { settings: { ...settings, customPresets: settings.customPresets.map(preset => preset.id === id ? { ...preset, name: clean } : preset) } }
}

/** Deleting the active preset keeps its bands and falls back to `manual`. */
export function deleteCustomPresetState(settings: AudioEffectsSettings, id: string): AudioEffectsSettings | undefined {
  if (!settings.customPresets.some(preset => preset.id === id)) return undefined
  const next = { ...settings, customPresets: settings.customPresets.filter(preset => preset.id !== id) }
  return settings.equalizer.presetId === id ? withEqualizer(next, { presetId: MANUAL_PRESET_ID }) : next
}

/** Settings read from storage: any shape becomes valid. */
export const loadEffectsState = (raw: unknown) => sanitizeAudioEffects(raw)

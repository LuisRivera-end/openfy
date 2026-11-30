import { defineStore } from 'pinia'
import { readLocal, writeLocal } from '../lib/local'
import { setAudioEffects } from '../lib/audio-graph'
import { DEFAULT_AUDIO_EFFECTS, equalizerIsFlat, sanitizeAudioEffects, type AudioEffectsSettings } from '../../shared/utils/equalizer'
import {
  activePreset as activePresetOf, deleteCustomPresetState, presetList, renameCustomPresetState, resetBandsState, saveCustomPresetState,
  selectPresetState, setBandState, setEnabledState, setNormalizeState, setPreampState, type PresetError, type PresetView
} from '../../shared/utils/audio-effects-state'

const STORAGE_KEY = 'audio-effects'
const SAVE_DELAY_MS = 300

/**
 * Equalizer and "Ajustar volumen" settings of this device (Dexie `snapshots`, key `audio-effects`). Every change goes
 * straight to the audio graph and is saved after a short debounce. Initialized by the player store before playback.
 */
export const useAudioEffectsStore = defineStore('audio-effects', () => {
  const settings = ref<AudioEffectsSettings>(sanitizeAudioEffects(DEFAULT_AUDIO_EFFECTS))
  const ready = ref(false)
  let saveTimer: ReturnType<typeof setTimeout> | undefined
  let dirty = false

  const presets = computed<PresetView[]>(() => presetList(settings.value))
  const activePreset = computed<PresetView>(() => activePresetOf(settings.value))
  /** True when the equalizer is off or every band and the preamp are 0 (the graph then skips the filters). */
  const isFlat = computed(() => equalizerIsFlat(settings.value))
  const enabled = computed(() => settings.value.equalizer.enabled)
  const normalize = computed(() => settings.value.normalize)

  async function flush() {
    clearTimeout(saveTimer); saveTimer = undefined
    if (!dirty) return
    dirty = false
    try { await writeLocal(STORAGE_KEY, settings.value) } catch { /* Settings stay active for this session. */ }
  }
  function commit(next: AudioEffectsSettings) {
    settings.value = next
    setAudioEffects(next)
    dirty = true
    if (!ready.value) return
    clearTimeout(saveTimer)
    saveTimer = setTimeout(() => { void flush() }, SAVE_DELAY_MS)
  }

  /** Idempotent. Loads the saved settings (any shape is sanitized) and applies them to the audio graph. */
  async function initialize() {
    if (ready.value) return
    let stored: unknown
    try { stored = await readLocal<unknown>(STORAGE_KEY) } catch { /* Defaults apply. */ }
    // A change made while loading wins over the stored value.
    if (!dirty) { settings.value = sanitizeAudioEffects(stored); setAudioEffects(settings.value) }
    ready.value = true
    if (import.meta.client) {
      window.addEventListener('pagehide', () => { void flush() })
      document.addEventListener('visibilitychange', () => { if (document.hidden) void flush() })
    }
    if (dirty) await flush()
  }

  function setEnabled(on: boolean) { commit(setEnabledState(settings.value, on)) }
  /** Applies a built-in or custom preset and turns the equalizer on. Returns false for an unknown id. */
  function selectPreset(id: string) {
    const next = selectPresetState(settings.value, id)
    if (next) commit(next)
    return !!next
  }
  /** Sets one band (0 = 32 Hz ... 9 = 16 kHz) in dB, clamped to +-12; the preset becomes `manual` and the equalizer turns on. */
  function setBand(index: number, db: number) { commit(setBandState(settings.value, index, db)) }
  /** Preamp in dB, clamped to +-12; the preset becomes `manual` and the equalizer turns on. */
  function setPreamp(db: number) { commit(setPreampState(settings.value, db)) }
  /** All bands and the preamp to 0; selects the `flat` preset and keeps the on/off switch. */
  function resetBands() { commit(resetBandsState(settings.value)) }
  /** Saves the current bands and preamp as a custom preset, selects it and turns the equalizer on. Returns its id or an error code. */
  function saveCustomPreset(name: string): { id: string } | { error: PresetError } {
    const result = saveCustomPresetState(settings.value, name, () => `custom-${crypto.randomUUID().slice(0, 8)}`)
    if ('error' in result) return result
    commit(result.settings)
    return { id: result.id }
  }
  /** Returns `{ ok: true }` or an error code (`invalid-name`, `not-found`, `duplicate`). */
  function renameCustomPreset(id: string, name: string): { ok: true } | { error: PresetError } {
    const result = renameCustomPresetState(settings.value, id, name)
    if ('error' in result) return result
    commit(result.settings)
    return { ok: true }
  }
  /** Deleting the active preset keeps its bands and switches to `manual`. Returns false for an unknown id. */
  function deleteCustomPreset(id: string) {
    const next = deleteCustomPresetState(settings.value, id)
    if (next) commit(next)
    return !!next
  }
  function setNormalize(on: boolean) { commit(setNormalizeState(settings.value, on)) }

  return { settings, ready, presets, activePreset, isFlat, enabled, normalize, initialize, flush,
    setEnabled, selectPreset, setBand, setPreamp, resetBands, saveCustomPreset, renameCustomPreset, deleteCustomPreset, setNormalize }
})

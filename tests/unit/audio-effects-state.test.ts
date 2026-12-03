import { describe, expect, it } from 'vitest'
import { DEFAULT_AUDIO_EFFECTS, EQ_PRESETS, MAX_CUSTOM_PRESETS, presetSettings, sanitizeAudioEffects, type AudioEffectsSettings } from '../../shared/utils/equalizer'
import {
  activePreset, cleanPresetName, deleteCustomPresetState, presetList, renameCustomPresetState, resetBandsState, saveCustomPresetState,
  selectPresetState, setBandState, setCrossfadeSecondsState, setEnabledState, setNormalizeState, setPreampState, setSmartDurationState, setTransitionModeState
} from '../../shared/utils/audio-effects-state'
import { limiterMakeupGain } from '../../app/lib/limiter-curve'
import { YOUTUBE_LOUDNESS_CAP, parseLoudness, rememberLoudness, serializeLoudness } from '../../shared/utils/loudness-cache'

const start = () => sanitizeAudioEffects(DEFAULT_AUDIO_EFFECTS)
let counter = 0
const makeId = () => `custom-${++counter}`

describe('audio effects state', () => {
  it('starts disabled, flat and without normalization', () => {
    const settings = start()
    expect(settings.equalizer).toMatchObject({ enabled: false, presetId: 'flat', preamp: 0 })
    expect(settings.normalize).toBe(false)
    expect(activePreset(settings).id).toBe('flat')
  })

  it('selects built-in presets and rejects unknown ids', () => {
    const rock = EQ_PRESETS.find(preset => preset.id === 'rock')!
    const next = selectPresetState(start(), 'rock')!
    expect(next.equalizer.presetId).toBe('rock')
    expect(next.equalizer.bands).toEqual([...rock.bands])
    expect(selectPresetState(start(), 'nope')).toBeUndefined()
    expect(selectPresetState(start(), 'manual')).toBeUndefined()
  })

  it('switches to manual on band or preamp edits, clamping and rounding', () => {
    const edited = setBandState(selectPresetState(start(), 'rock')!, 3, 99)
    expect(edited.equalizer.presetId).toBe('manual')
    expect(edited.equalizer.bands[3]).toBe(12)
    expect(setBandState(start(), 2, 1.26).equalizer.bands[2]).toBe(1.3)
    expect(setBandState(start(), 2, Number.NaN).equalizer.bands[2]).toBe(0)
    expect(setBandState(start(), 10, 3)).toEqual(start())
    const preamp = setPreampState(start(), -40)
    expect(preamp.equalizer).toMatchObject({ presetId: 'manual', preamp: -12 })
    expect(activePreset(preamp).name).toBe('Manual')
  })

  it('turns the equalizer on when a preset, band, preamp or saved preset is chosen, but not on reset', () => {
    expect(selectPresetState(start(), 'jazz')!.equalizer.enabled).toBe(true)
    expect(setBandState(start(), 0, 2).equalizer.enabled).toBe(true)
    expect(setPreampState(start(), 2).equalizer.enabled).toBe(true)
    const saved = saveCustomPresetState(start(), 'On', makeId)
    expect('settings' in saved && saved.settings.equalizer.enabled).toBe(true)
    expect(resetBandsState(start()).equalizer.enabled).toBe(false)
    expect(resetBandsState(setEnabledState(start(), true)).equalizer.enabled).toBe(true)
  })

  it('does not mutate its input', () => {
    const before = start(), snapshot = JSON.stringify(before)
    setBandState(before, 0, 5); setEnabledState(before, true); setNormalizeState(before, true); selectPresetState(before, 'jazz')
    expect(JSON.stringify(before)).toBe(snapshot)
  })

  it('resets bands and preamp to flat', () => {
    const reset = resetBandsState(setPreampState(setBandState(start(), 0, 5), 3))
    expect(reset.equalizer).toMatchObject({ presetId: 'flat', preamp: 0 })
    expect(reset.equalizer.bands.every(gain => gain === 0)).toBe(true)
  })

  it('saves, renames and deletes custom presets', () => {
    const edited = setPreampState(setBandState(setEnabledState(start(), true), 4, 5), 2)
    const saved = saveCustomPresetState(edited, '  Mi preset  ', makeId)
    if ('error' in saved) throw Error(saved.error)
    expect(saved.settings.equalizer.presetId).toBe(saved.id)
    expect(presetSettings(saved.id, saved.settings.customPresets)).toEqual({ bands: edited.equalizer.bands, preamp: 2 })
    expect(presetList(saved.settings).at(-1)).toMatchObject({ id: saved.id, name: 'Mi preset', builtIn: false })
    expect(presetList(saved.settings)).toHaveLength(EQ_PRESETS.length + 1)

    const renamed = renameCustomPresetState(saved.settings, saved.id, 'Otro')
    expect('settings' in renamed && renamed.settings.customPresets[0]!.name).toBe('Otro')
    expect(renameCustomPresetState(saved.settings, saved.id, '   ')).toEqual({ error: 'invalid-name' })
    expect(renameCustomPresetState(saved.settings, 'missing', 'x')).toEqual({ error: 'not-found' })
    expect('settings' in renameCustomPresetState(saved.settings, saved.id, 'MI PRESET')).toBe(true) // own name, other case: allowed
    expect(renameCustomPresetState(saved.settings, saved.id, 'plano')).toEqual({ error: 'duplicate' })
    expect(saveCustomPresetState(saved.settings, 'mi preset', makeId)).toEqual({ error: 'duplicate' })

    // Deleting the active preset keeps the bands and falls back to manual; deleting another leaves the selection.
    const removed = deleteCustomPresetState(saved.settings, saved.id)!
    expect(removed.customPresets).toHaveLength(0)
    expect(removed.equalizer).toMatchObject({ presetId: 'manual', bands: edited.equalizer.bands, preamp: 2 })
    expect(deleteCustomPresetState(saved.settings, 'missing')).toBeUndefined()
    const other = deleteCustomPresetState(selectPresetState(saved.settings, 'pop')!, saved.id)!
    expect(other.equalizer.presetId).toBe('pop')
  })

  it('limits the number and the name of custom presets', () => {
    let settings: AudioEffectsSettings = start()
    for (let i = 0; i < MAX_CUSTOM_PRESETS; i++) {
      const result = saveCustomPresetState(settings, `Preset ${i}`, makeId)
      if ('error' in result) throw Error(result.error)
      settings = result.settings
    }
    expect(saveCustomPresetState(settings, 'Uno más', makeId)).toEqual({ error: 'full' })
    expect(saveCustomPresetState(start(), '', makeId)).toEqual({ error: 'invalid-name' })
    expect(cleanPresetName('x'.repeat(80))).toHaveLength(40)
    expect(cleanPresetName(7)).toBeUndefined()
  })

  it('never reuses a reserved or existing id', () => {
    const ids = ['rock', 'manual', 'custom-a', 'custom-a', 'custom-b']
    let i = 0
    const first = saveCustomPresetState(start(), 'A', () => ids[i++]!)
    if ('error' in first) throw Error()
    expect(first.id).toBe('custom-a')
    const second = saveCustomPresetState(first.settings, 'B', () => ids[i++ % ids.length]!)
    if ('error' in second) throw Error()
    expect(second.id).not.toBe('custom-a')
  })

  it('survives a round trip through the sanitizer', () => {
    const saved = saveCustomPresetState(
      setSmartDurationState(setCrossfadeSecondsState(setTransitionModeState(setBandState(setNormalizeState(start(), true), 1, 4), 'automix'), 9.3), false),
      'Ida y vuelta',
      makeId,
    )
    if ('error' in saved) throw Error()
    expect(saved.settings.transitionMode).toBe('automix')
    expect(saved.settings.crossfadeSeconds).toBe(9.5)
    expect(saved.settings.smartDuration).toBe(false)
    expect(sanitizeAudioEffects(JSON.parse(JSON.stringify(saved.settings)))).toEqual(saved.settings)
  })

  it('updates transition mode, crossfade duration and smart duration immutably and sanitizes inputs', () => {
    const base = start()
    expect(base.transitionMode).toBe('off')
    expect(base.crossfadeSeconds).toBe(6)
    expect(base.smartDuration).toBe(true)

    const crossfade = setTransitionModeState(base, 'crossfade')
    expect(crossfade.transitionMode).toBe('crossfade')
    expect(base.transitionMode).toBe('off')

    const clamped = setCrossfadeSecondsState(crossfade, 25)
    expect(clamped.crossfadeSeconds).toBe(12)
    expect(setCrossfadeSecondsState(crossfade, 1).crossfadeSeconds).toBe(2)
    expect(setCrossfadeSecondsState(crossfade, Number.NaN).crossfadeSeconds).toBe(6)
    expect(setTransitionModeState(base, 'bogus' as never).transitionMode).toBe('off')

    const manual = setSmartDurationState(crossfade, false)
    expect(manual.smartDuration).toBe(false)
    expect(crossfade.smartDuration).toBe(true)
    expect(setSmartDurationState(manual, 'bad' as never).smartDuration).toBe(true)
  })
})

describe('limiter makeup gain', () => {
  it('matches the Web Audio formula for threshold -1 dB, knee 0, ratio 20', () => {
    const gain = limiterMakeupGain({ thresholdDb: -1, kneeDb: 0, ratio: 20 })
    // Full-scale input leaves the static curve near -0.95 dB, so the node adds 0.6 x 0.95 = about +0.57 dB.
    expect(20 * Math.log10(gain)).toBeGreaterThan(0.5)
    expect(20 * Math.log10(gain)).toBeLessThan(0.65)
  })
})

describe('YouTube loudness cache', () => {
  it('keeps the newest entries and evicts the oldest', () => {
    const map = new Map<string, number>()
    for (let i = 0; i < 5; i++) rememberLoudness(map, `v${i}`, i, 3)
    expect([...map.keys()]).toEqual(['v2', 'v3', 'v4'])
    rememberLoudness(map, 'v2', 9, 3)
    expect([...map.keys()]).toEqual(['v3', 'v4', 'v2'])
    expect(map.get('v2')).toBe(9)
  })

  it('ignores invalid values', () => {
    const map = new Map<string, number>()
    rememberLoudness(map, '', 1); rememberLoudness(map, 'a', Number.NaN); rememberLoudness(map, 'b', Infinity)
    expect(map.size).toBe(0)
  })

  it('serializes and parses without trusting the stored shape', () => {
    const map = rememberLoudness(rememberLoudness(new Map(), 'a', -1.5), 'b', 2)
    expect(parseLoudness(serializeLoudness(map))).toEqual(map)
    expect(parseLoudness(null).size).toBe(0)
    expect(parseLoudness([['a', 'x'], 'b', ['c', 1], [1, 1]])).toEqual(new Map([['c', 1]]))
    const big = Array.from({ length: YOUTUBE_LOUDNESS_CAP + 50 }, (_, i) => [`v${i}`, i])
    const parsed = parseLoudness(big)
    expect(parsed.size).toBe(YOUTUBE_LOUDNESS_CAP)
    expect(parsed.has('v0')).toBe(false)
    expect(parsed.has(`v${YOUTUBE_LOUDNESS_CAP + 49}`)).toBe(true)
  })
})

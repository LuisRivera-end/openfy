import { describe, expect, it } from 'vitest'
import {
  DEFAULT_AUDIO_EFFECTS, EQ_BANDS, EQ_PRESETS, EQ_Q, bandCoefficients, biquadCoefficients, equalizerIsFlat, magnitudeDb, presetNameKey, presetNameTaken, presetSettings, sanitizeAudioEffects
} from '../../shared/utils/equalizer'
import { reservedPresetNames } from '../../shared/utils/preset-names'
import type { BiquadType } from '../../shared/utils/equalizer'
import {
  GAIN_RAMP_MS, LIMITER, MAX_BOOST_DB, PEAK_CEILING_DBTP, TARGET_LUFS, YOUTUBE_REFERENCE_LUFS, dbToGain, gainToDb, normalizationGain,
  replayGainPeakToDb, replayGainToLufs, youtubeLoudnessToLufs
} from '../../shared/utils/loudness'
import fixture from '../fixtures/audio-effects-contract.json'

const typeOf = (index: number): BiquadType => index === 0 ? 'lowshelf' : index === 9 ? 'highshelf' : 'peaking'
const bandsMagnitude = (bands: readonly number[], preamp: number, frequency: number, sampleRate: number) =>
  preamp + bands.reduce((total, gain, index) => total + magnitudeDb(bandCoefficients(index, gain, sampleRate), frequency, sampleRate), 0)

describe('shared equalizer contract', () => {
  it('pins bands, Q and the preset list', () => {
    expect([...EQ_BANDS]).toEqual(fixture.bands)
    expect(EQ_Q).toBe(fixture.q)
    expect(EQ_PRESETS.map(p => ({ id: p.id, name: p.name, bands: [...p.bands] }))).toEqual(fixture.presets)
    expect(EQ_PRESETS).toHaveLength(23)
    expect(new Set(EQ_PRESETS.map(p => p.id)).size).toBe(23)
    for (const preset of EQ_PRESETS) {
      expect(preset.id).toMatch(/^[a-z0-9-]+$/)
      expect(preset.bands).toHaveLength(10)
      for (const gain of preset.bands) expect(Math.abs(gain)).toBeLessThanOrEqual(6)
    }
    expect(EQ_PRESETS[0]!.bands.every(g => g === 0)).toBe(true)
  })

  it('matches the cookbook coefficients', () => {
    for (const c of fixture.coefficients) {
      const actual = biquadCoefficients(c.type as BiquadType, c.frequency, c.gain, c.q, c.sampleRate)
      for (const key of ['b0', 'b1', 'b2', 'a1', 'a2'] as const) expect(Math.abs(actual[key] - c.expected[key])).toBeLessThan(fixture.coefficientTolerance)
    }
  })

  it('matches the pinned magnitude responses', () => {
    for (const m of fixture.magnitudes) {
      for (const p of m.points) expect(Math.abs(bandsMagnitude(m.bands, m.preamp, p.frequency, m.sampleRate) - p.expected)).toBeLessThan(fixture.magnitudeToleranceDb)
    }
  })

  it('satisfies filter properties from first principles', () => {
    for (const sampleRate of [44100, 48000]) {
      for (const gain of [-12, -3.5, 6, 12]) {
        for (const f of [125, 1000, 4000]) {
          expect(Math.abs(magnitudeDb(biquadCoefficients('peaking', f, gain, EQ_Q, sampleRate), f, sampleRate) - gain)).toBeLessThan(1e-9)
        }
        expect(Math.abs(magnitudeDb(biquadCoefficients('lowshelf', 32, gain, EQ_Q, sampleRate), 1, sampleRate) - gain)).toBeLessThan(0.05)
        expect(Math.abs(magnitudeDb(biquadCoefficients('lowshelf', 32, gain, EQ_Q, sampleRate), 20000, sampleRate))).toBeLessThan(0.05)
        expect(Math.abs(magnitudeDb(biquadCoefficients('highshelf', 16000, gain, EQ_Q, sampleRate), 20, sampleRate))).toBeLessThan(0.05)
      }
      for (const type of ['lowshelf', 'peaking', 'highshelf'] as const) {
        const identity = biquadCoefficients(type, 1000, 0, EQ_Q, sampleRate)
        expect(identity.b0).toBeCloseTo(1, 12)
        expect(identity.b1).toBeCloseTo(identity.a1, 12)
        expect(identity.b2).toBeCloseTo(identity.a2, 12)
        for (const f of [20, 1000, 20000]) expect(Math.abs(magnitudeDb(identity, f, sampleRate))).toBeLessThan(1e-9)
      }
    }
    expect(typeOf(0)).toBe('lowshelf')
    expect(bandCoefficients(0, 3, 48000)).toEqual(biquadCoefficients('lowshelf', 32, 3, EQ_Q, 48000))
  })

  it('keeps the filter stable when the frequency reaches Nyquist', () => {
    const c = biquadCoefficients('highshelf', 16000, 12, EQ_Q, 22050)
    for (const value of Object.values(c)) expect(Number.isFinite(value)).toBe(true)
  })

  it('sanitizes settings', () => {
    for (const c of fixture.sanitize) expect(sanitizeAudioEffects(c.input), c.name).toEqual(c.expected)
    expect(sanitizeAudioEffects(undefined)).toEqual(DEFAULT_AUDIO_EFFECTS)
    expect(() => sanitizeAudioEffects({ get equalizer() { throw new Error('boom') } })).not.toThrow()
  })

  it('never returns shared default instances', () => {
    const a = sanitizeAudioEffects(null), b = sanitizeAudioEffects(null)
    a.equalizer.bands[0] = 5
    expect(b.equalizer.bands[0]).toBe(0)
    expect(DEFAULT_AUDIO_EFFECTS.equalizer.bands[0]).toBe(0)
  })

  it('resolves presets and flatness', () => {
    expect(presetSettings('rock', [])).toEqual({ bands: [...EQ_PRESETS.find(p => p.id === 'rock')!.bands], preamp: 0 })
    expect(presetSettings('manual', [])).toBeUndefined()
    expect(presetSettings('nope', [])).toBeUndefined()
    const custom = [{ id: 'mine', name: 'Mio', bands: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10], preamp: -2 }]
    expect(presetSettings('mine', custom)).toEqual({ bands: custom[0]!.bands, preamp: -2 })
    const flat = sanitizeAudioEffects({ equalizer: { enabled: true } })
    expect(equalizerIsFlat(flat)).toBe(true)
    expect(equalizerIsFlat(sanitizeAudioEffects({ equalizer: { enabled: true, preamp: -1 } }))).toBe(false)
    expect(equalizerIsFlat(sanitizeAudioEffects({ equalizer: { enabled: true, bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 1] } }))).toBe(false)
    expect(equalizerIsFlat(sanitizeAudioEffects({ equalizer: { enabled: false, bands: [3, 0, 0, 0, 0, 0, 0, 0, 0, 0] } }))).toBe(true)
  })
})

describe('shared loudness contract', () => {
  it('pins the constants', () => {
    expect({ targetLufs: TARGET_LUFS, maxBoostDb: MAX_BOOST_DB, peakCeilingDbtp: PEAK_CEILING_DBTP, gainRampMs: GAIN_RAMP_MS, limiter: { ...LIMITER }, youtubeReferenceLufs: YOUTUBE_REFERENCE_LUFS, replayGainReferenceLufs: -18 })
      .toEqual(fixture.loudness)
  })

  it('computes the normalization gain', () => {
    for (const c of fixture.normalization) expect(normalizationGain(c.input as never), c.name).toBe(c.expected)
    expect(normalizationGain(undefined)).toBe(0)
  })

  it('converts ReplayGain and YouTube loudness', () => {
    for (const c of fixture.replayGain) {
      expect(replayGainToLufs(c.trackGainDb)).toBeCloseTo(c.expectedLufs, 9)
      expect(replayGainPeakToDb(c.linearPeak)).toBeCloseTo(c.expectedPeakDb, 9)
      expect(normalizationGain({ integrated: replayGainToLufs(c.trackGainDb), truePeak: replayGainPeakToDb(c.linearPeak) })).toBe(c.expectedGain)
    }
    for (const c of fixture.youtube) {
      expect(youtubeLoudnessToLufs(c.loudnessDb)).toBeCloseTo(c.expectedLufs, 9)
      expect(normalizationGain({ integrated: youtubeLoudnessToLufs(c.loudnessDb) })).toBe(c.expectedGain)
    }
  })

  it('converts between dB and linear gain', () => {
    expect(dbToGain(0)).toBe(1)
    expect(dbToGain(20)).toBeCloseTo(10, 12)
    expect(gainToDb(dbToGain(-7.3))).toBeCloseTo(-7.3, 12)
  })
})

describe('preset name rule', () => {
  it('matches the shared fixture', () => {
    const reserved = reservedPresetNames()
    for (const example of fixture.presetNames.cases as { name: string, customs: { id: string, name: string }[], exceptId?: string, taken: boolean }[]) {
      expect(presetNameTaken(example.name, example.customs, reserved, example.exceptId), JSON.stringify(example)).toBe(example.taken)
    }
  })

  it('reserves built-in and manual names in both languages', () => {
    const reserved = reservedPresetNames()
    for (const name of ['Plano', 'Flat', 'Clásica', 'Classical', 'Manual']) expect(reserved).toContain(name)
    expect(presetNameKey('Cla\u0301sica')).toBe('clasica')
  })
})

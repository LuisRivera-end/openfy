import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { TransitionPlan } from '../../shared/utils/mix-analysis'
import { clampMixElapsed } from '../../app/lib/audio-graph'
import { resolveMixSceneElapsedSec } from '../../app/stores/player'

function makePlan(durationSec: number): TransitionPlan {
  return {
    kind: 'crossfade',
    durationSec,
    outgoingStartSec: 120,
    incomingStartSec: 0,
    preloadLeadSec: 10,
    initialPlaybackRate: 1,
    targetPlaybackRate: 1,
    bassSwap: false,
    outCurvePower: 0.5,
    inCurvePower: 0.5,
    tempoDeltaRatio: 0,
    keyScore: 0,
    reason: 'test',
  }
}

function createFakeAudioElement(): HTMLAudioElement {
  return {
    paused: false,
    ended: false,
    addEventListener: vi.fn(),
  } as unknown as HTMLAudioElement
}

function createMinimalAudioContext() {
  const param = () => ({
    value: 1,
    cancelScheduledValues: vi.fn(),
    cancelAndHoldAtTime: vi.fn(),
    setValueAtTime: vi.fn(),
    linearRampToValueAtTime: vi.fn(),
    setTargetAtTime: vi.fn(),
    setValueCurveAtTime: vi.fn(),
  })
  const node = () => ({ connect: vi.fn(), disconnect: vi.fn() })
  let instance: { currentTime: number } | undefined

  class FakeAudioContext {
    state: AudioContextState = 'running'
    currentTime = 10
    sampleRate = 48000
    destination = node()
    resume = vi.fn().mockResolvedValue(undefined)

    constructor() {
      instance = this
    }

    createGain = () => ({ ...node(), gain: param() })
    createAnalyser = () => ({ ...node(), fftSize: 2048, smoothingTimeConstant: 0, frequencyBinCount: 1024, getByteFrequencyData: vi.fn() })
    createDynamicsCompressor = () => ({ ...node(), threshold: param(), knee: param(), ratio: param(), attack: param(), release: param() })
    createWaveShaper = () => ({ ...node(), curve: null as Float32Array | null, oversample: 'none' as OverSampleType })
    createBiquadFilter = () => ({ ...node(), type: 'peaking' as BiquadFilterType, frequency: param(), Q: param(), gain: param() })
    createMediaElementSource = vi.fn(() => node())
  }

  return {
    FakeAudioContext,
    get current() { return instance },
  }
}

describe('mix scene elapsed helpers', () => {
  it('clamps elapsed seconds to [0, durationSec]', () => {
    expect(clampMixElapsed(2.5, 6)).toBe(2.5)
    expect(clampMixElapsed(-1, 6)).toBe(0)
    expect(clampMixElapsed(9, 6)).toBe(6)
    expect(clampMixElapsed(Number.NaN, 6)).toBe(0)
    expect(clampMixElapsed(2, 0)).toBe(0)
    expect(clampMixElapsed(2, -3)).toBe(0)
  })

  it('resolves elapsed seconds preferring Web Audio clock and falling back to performance.now()', () => {
    expect(resolveMixSceneElapsedSec(null, 1.5, 5000)).toBe(0)

    const scene = { durationSec: 8, startedAtMs: 1000 }
    // Prefers Web Audio clock when non-null
    expect(resolveMixSceneElapsedSec(scene, 3.25, 9999)).toBe(3.25)
    expect(resolveMixSceneElapsedSec(scene, 12, 9999)).toBe(8)
    expect(resolveMixSceneElapsedSec(scene, -0.5, 9999)).toBe(0)

    // Falls back to performance.now() when Web Audio clock is null
    expect(resolveMixSceneElapsedSec(scene, null, 3500)).toBe(2.5)
    expect(resolveMixSceneElapsedSec(scene, null, 500)).toBe(0)
    expect(resolveMixSceneElapsedSec(scene, null, 20000)).toBe(8)
  })
})

describe('audio-graph mixElapsedSec', () => {
  const originalAudioContext = globalThis.AudioContext

  beforeEach(() => {
    vi.resetModules()
  })

  afterEach(() => {
    globalThis.AudioContext = originalAudioContext
  })

  it('returns null when AudioContext is unavailable or no mix is active', async () => {
    globalThis.AudioContext = undefined as unknown as typeof AudioContext
    const graph = await import('../../app/lib/audio-graph')
    expect(graph.mixElapsedSec()).toBeNull()
    graph.scheduleMixTransition('a', 'b', makePlan(6))
    expect(graph.mixElapsedSec()).toBeNull()
  })

  it('tracks context.currentTime during a scheduled mix and resets on finish or cancel', async () => {
    const mock = createMinimalAudioContext()
    globalThis.AudioContext = mock.FakeAudioContext as unknown as typeof AudioContext
    const graph = await import('../../app/lib/audio-graph')

    graph.connectAudioDecks(createFakeAudioElement(), createFakeAudioElement())
    expect(graph.mixElapsedSec()).toBeNull()

    // Shortcut <= 0.01s does not schedule a curve or set mixStartTime
    graph.scheduleMixTransition('a', 'b', makePlan(0.01))
    expect(graph.mixElapsedSec()).toBeNull()

    // Real curve at currentTime = 10, duration = 6s
    graph.scheduleMixTransition('a', 'b', makePlan(6))
    expect(graph.mixElapsedSec()).toBe(0)

    mock.current!.currentTime = 12.5
    expect(graph.mixElapsedSec()).toBe(2.5)

    // Clamped at durationSec
    mock.current!.currentTime = 25
    expect(graph.mixElapsedSec()).toBe(6)

    // Clamped at 0 if clock is behind start
    mock.current!.currentTime = 8
    expect(graph.mixElapsedSec()).toBe(0)

    graph.finishMixTransition('b')
    expect(graph.mixElapsedSec()).toBeNull()

    // Cancel also resets
    mock.current!.currentTime = 30
    graph.scheduleMixTransition('b', 'a', makePlan(4))
    mock.current!.currentTime = 31.5
    expect(graph.mixElapsedSec()).toBe(1.5)

    graph.cancelMixTransition('b')
    expect(graph.mixElapsedSec()).toBeNull()
  })
})

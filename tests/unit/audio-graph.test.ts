import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { TransitionPlan } from '../../shared/utils/mix-analysis'

interface ParamCall {
  op: 'cancelScheduledValues' | 'cancelAndHoldAtTime' | 'setValueAtTime' | 'linearRampToValueAtTime' | 'setTargetAtTime' | 'setValueCurveAtTime'
  args: unknown[]
}

class MockAudioParam {
  value: number
  calls: ParamCall[] = []
  cancelAndHoldAtTime?: (cancelTime: number) => this

  constructor(initialValue: number, options: { supportsHold?: boolean; throwOnHold?: boolean } = {}) {
    this.value = initialValue
    if (options.supportsHold !== false) {
      this.cancelAndHoldAtTime = (cancelTime: number) => {
        if (options.throwOnHold) throw new Error('cancelAndHoldAtTime unsupported in test')
        this.calls.push({ op: 'cancelAndHoldAtTime', args: [cancelTime] })
        return this
      }
    }
  }

  cancelScheduledValues(cancelTime: number) {
    this.calls.push({ op: 'cancelScheduledValues', args: [cancelTime] })
    return this
  }

  setValueAtTime(value: number, startTime: number) {
    this.value = value
    this.calls.push({ op: 'setValueAtTime', args: [value, startTime] })
    return this
  }

  linearRampToValueAtTime(value: number, endTime: number) {
    this.value = value
    this.calls.push({ op: 'linearRampToValueAtTime', args: [value, endTime] })
    return this
  }

  setTargetAtTime(target: number, startTime: number, timeConstant: number) {
    this.calls.push({ op: 'setTargetAtTime', args: [target, startTime, timeConstant] })
    return this
  }

  setValueCurveAtTime(values: Float32Array, startTime: number, duration: number) {
    this.calls.push({ op: 'setValueCurveAtTime', args: [values, startTime, duration] })
    return this
  }

  clearCalls() {
    this.calls.length = 0
  }
}

interface MockNode {
  connect: ReturnType<typeof vi.fn>
  disconnect: ReturnType<typeof vi.fn>
}

interface MockGainNode extends MockNode {
  gain: MockAudioParam
}

interface MockBiquadFilterNode extends MockNode {
  type: BiquadFilterType
  frequency: MockAudioParam
  Q: MockAudioParam
  gain: MockAudioParam
}

interface MockAudioContextInstance {
  state: AudioContextState
  currentTime: number
  sampleRate: number
  destination: MockNode
  resume: ReturnType<typeof vi.fn>
  createGain: () => MockGainNode
  createAnalyser: () => MockNode & { fftSize: number; smoothingTimeConstant: number; frequencyBinCount: number; getByteFrequencyData: ReturnType<typeof vi.fn>; getFloatTimeDomainData: ReturnType<typeof vi.fn> }
  createDynamicsCompressor: () => MockNode & { threshold: MockAudioParam; knee: MockAudioParam; ratio: MockAudioParam; attack: MockAudioParam; release: MockAudioParam }
  createWaveShaper: () => MockNode & { curve: Float32Array | null; oversample: OverSampleType }
  createBiquadFilter: () => MockBiquadFilterNode
  createMediaElementSource: ReturnType<typeof vi.fn>
  gains: MockGainNode[]
  biquads: MockBiquadFilterNode[]
  sources: Array<MockNode & { element: HTMLAudioElement }>
  allParams: MockAudioParam[]
  clearParamCalls: () => void
}

function createMockAudioContextClass(paramOptions: { supportsHold?: boolean; throwOnHold?: boolean } = {}) {
  const instances: MockAudioContextInstance[] = []

  class MockAudioContext {
    state: AudioContextState = 'running'
    currentTime = 12.5
    sampleRate = 48000
    destination: MockNode = { connect: vi.fn(), disconnect: vi.fn() }
    resume = vi.fn().mockResolvedValue(undefined)
    gains: MockGainNode[] = []
    biquads: MockBiquadFilterNode[] = []
    sources: Array<MockNode & { element: HTMLAudioElement }> = []
    allParams: MockAudioParam[] = []

    constructor() {
      instances.push(this)
    }

    private trackParam(initial: number) {
      const param = new MockAudioParam(initial, paramOptions)
      this.allParams.push(param)
      return param
    }

    createGain = () => {
      const node: MockGainNode = {
        gain: this.trackParam(1),
        connect: vi.fn(),
        disconnect: vi.fn(),
      }
      this.gains.push(node)
      return node
    }

    createAnalyser = () => ({
      fftSize: 2048,
      smoothingTimeConstant: 0,
      frequencyBinCount: 1024,
      getByteFrequencyData: vi.fn(),
      getFloatTimeDomainData: vi.fn((data: Float32Array) => { data.fill(0.25) }),
      connect: vi.fn(),
      disconnect: vi.fn(),
    })

    createDynamicsCompressor = () => ({
      threshold: this.trackParam(-24),
      knee: this.trackParam(30),
      ratio: this.trackParam(12),
      attack: this.trackParam(0.003),
      release: this.trackParam(0.25),
      connect: vi.fn(),
      disconnect: vi.fn(),
    })

    createWaveShaper = () => ({
      curve: null as Float32Array | null,
      oversample: 'none' as OverSampleType,
      connect: vi.fn(),
      disconnect: vi.fn(),
    })

    createBiquadFilter = () => {
      const node: MockBiquadFilterNode = {
        type: 'peaking',
        frequency: this.trackParam(350),
        Q: this.trackParam(1),
        gain: this.trackParam(0),
        connect: vi.fn(),
        disconnect: vi.fn(),
      }
      this.biquads.push(node)
      return node
    }

    createMediaElementSource = vi.fn((element: HTMLAudioElement) => {
      const node = { element, connect: vi.fn(), disconnect: vi.fn() }
      this.sources.push(node)
      return node
    })

    clearParamCalls() {
      for (const param of this.allParams) param.clearCalls()
    }
  }

  return { MockAudioContext, instances }
}

function createDeckAudio(paused = false, volume = 1): HTMLAudioElement {
  return {
    paused,
    volume,
    ended: false,
    addEventListener: vi.fn(),
    removeEventListener: vi.fn(),
  } as unknown as HTMLAudioElement
}

const samplePlan: TransitionPlan = {
  kind: 'crossfade',
  durationSec: 4,
  outgoingStartSec: 16,
  incomingStartSec: 0,
  bassSwap: true,
  outCurvePower: 0.5,
  inCurvePower: 0.5,
  initialPlaybackRate: 1,
  targetPlaybackRate: 1,
  preloadLeadSec: 15,
  compatibilityScore: 0.5,
  rateHoldSec: 0,
  rateRecoverSec: 0,
}

const originalAudioContext = globalThis.AudioContext

describe('web audio dual-deck graph', () => {
  beforeEach(() => {
    vi.useFakeTimers()
    vi.resetModules()
  })

  afterEach(() => {
    vi.useRealTimers()
    if (originalAudioContext) globalThis.AudioContext = originalAudioContext
    else delete (globalThis as Record<string, unknown>).AudioContext
    delete (globalThis as Record<string, unknown>).__openfyAudioGraph
  })

  it('uses cancelScheduledValues(0) across schedule, deck switch, finish, and ramp fallback', async () => {
    const { MockAudioContext, instances } = createMockAudioContextClass({ supportsHold: false })
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext
    const graph = await import('../../app/lib/audio-graph')

    const deckA = createDeckAudio(false)
    const deckB = createDeckAudio(false)
    graph.connectAudioDecks(deckA, deckB)
    const ctx = instances[0]!
    ctx.currentTime = 12.5
    ctx.clearParamCalls()

    graph.scheduleMixTransition('a', 'b', samplePlan)
    graph.setActiveAudioDeck('b')

    const cancelCallsAfterScheduleAndSwitch = ctx.allParams.flatMap(p => p.calls.filter(c => c.op === 'cancelScheduledValues'))
    expect(cancelCallsAfterScheduleAndSwitch.length).toBeGreaterThan(0)
    expect(cancelCallsAfterScheduleAndSwitch.every(c => c.args[0] === 0)).toBe(true)

    ctx.clearParamCalls()
    // Simulate mid-curve cancel fallback via ramp() without cancelAndHoldAtTime
    graph.cancelMixTransition('a')
    const cancelCallsOnCancel = ctx.allParams.flatMap(p => p.calls.filter(c => c.op === 'cancelScheduledValues'))
    expect(cancelCallsOnCancel.length).toBeGreaterThan(0)
    expect(cancelCallsOnCancel.every(c => c.args[0] === 0)).toBe(true)

    // Immediate branches of finishMixTransition() also use cancelScheduledValues(0)
    ctx.clearParamCalls()
    graph.finishMixTransition('a')
    const cancelCallsOnFinish = ctx.allParams.flatMap(p => p.calls.filter(c => c.op === 'cancelScheduledValues'))
    expect(cancelCallsOnFinish.length).toBeGreaterThan(0)
    expect(cancelCallsOnFinish.every(c => c.args[0] === 0)).toBe(true)
  })

  it('uses cancelScheduledValues(0) when cancelAndHoldAtTime throws', async () => {
    const { MockAudioContext, instances } = createMockAudioContextClass({ supportsHold: true, throwOnHold: true })
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext
    const graph = await import('../../app/lib/audio-graph')

    graph.connectAudioDecks(createDeckAudio(false), createDeckAudio(true))
    const ctx = instances[0]!
    ctx.currentTime = 9.25
    ctx.clearParamCalls()

    graph.cancelMixTransition('a')

    const allCalls = ctx.allParams.flatMap(p => p.calls)
    const cancels = allCalls.filter(c => c.op === 'cancelScheduledValues')
    expect(cancels.length).toBeGreaterThan(0)
    expect(cancels.every(c => c.args[0] === 0)).toBe(true)
    expect(allCalls.some(c => c.op === 'setValueAtTime')).toBe(true)
    expect(allCalls.some(c => c.op === 'linearRampToValueAtTime')).toBe(true)
  })

  it('does not overwrite held parameter value with setValueAtTime after cancelAndHoldAtTime succeeds', async () => {
    const { MockAudioContext, instances } = createMockAudioContextClass({ supportsHold: true })
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext
    const graph = await import('../../app/lib/audio-graph')

    graph.connectAudioDecks(createDeckAudio(false), createDeckAudio(false))
    const ctx = instances[0]!
    ctx.currentTime = 5
    ctx.clearParamCalls()

    graph.cancelMixTransition('a')

    // Deck mixGain and bassFilter params (ensureContext: 0 mixBus, 1 trim, 2 preamp; decks: 3 a.norm, 4 a.mix, 5 b.norm, 6 b.mix)
    const deckMixGains = [ctx.gains[4]!.gain, ctx.gains[6]!.gain]
    const deckBassFilters = [ctx.biquads[10]!.gain, ctx.biquads[11]!.gain]
    const heldMixOrBass = [...deckMixGains, ...deckBassFilters]
    const holdOps = heldMixOrBass.flatMap(p => p.calls.filter(c => c.op === 'cancelAndHoldAtTime'))
    const setOps = heldMixOrBass.flatMap(p => p.calls.filter(c => c.op === 'setValueAtTime'))
    const rampOps = heldMixOrBass.flatMap(p => p.calls.filter(c => c.op === 'linearRampToValueAtTime'))

    expect(holdOps).toHaveLength(4)
    expect(setOps).toHaveLength(0)
    expect(rampOps).toHaveLength(4)
  })

  it('makes connectAudioDecks idempotent when called repeatedly with the same deck elements', async () => {
    const { MockAudioContext, instances } = createMockAudioContextClass()
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext
    const graph = await import('../../app/lib/audio-graph')

    const deckA = createDeckAudio(false)
    const deckB = createDeckAudio(true)

    graph.connectAudioDecks(deckA, deckB)
    const ctx = instances[0]!
    expect(ctx.createMediaElementSource).toHaveBeenCalledTimes(2)

    ctx.clearParamCalls()
    graph.connectAudioDecks(deckA, deckB)
    expect(ctx.createMediaElementSource).toHaveBeenCalledTimes(2)
    expect(ctx.allParams.every(p => p.calls.length === 0)).toBe(true)
  })

  it('clears bypassTimer on prepareMixGraph so the limiter chain stays wired', async () => {
    const { MockAudioContext } = createMockAudioContextClass()
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext
    const graph = await import('../../app/lib/audio-graph')

    graph.connectAudioDecks(createDeckAudio(false), createDeckAudio(true))
    graph.setDeckNormalizationGain('a', -4, true)
    vi.advanceTimersByTime(20)
    expect(graph.audioGraphState().active).toBe(true)

    // Schedule bypassTimer while playing, then preempt it with prepareMixGraph()
    graph.setDeckNormalizationGain('a', 0, false)
    vi.advanceTimersByTime(100)
    graph.prepareMixGraph()
    vi.advanceTimersByTime(300)

    expect(graph.audioGraphState()).toMatchObject({ active: true, limiter: true, mixActive: false })
  })

  it('clears bypassTimer on scheduleMixTransition so the limiter chain stays wired', async () => {
    const { MockAudioContext } = createMockAudioContextClass()
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext
    const graph = await import('../../app/lib/audio-graph')

    graph.connectAudioDecks(createDeckAudio(false), createDeckAudio(false))
    graph.setDeckNormalizationGain('a', -4, true)
    vi.advanceTimersByTime(20)
    expect(graph.audioGraphState().active).toBe(true)

    graph.setDeckNormalizationGain('a', 0, false)
    vi.advanceTimersByTime(100)
    graph.scheduleMixTransition('a', 'b', samplePlan)
    vi.advanceTimersByTime(300)

    expect(graph.audioGraphState()).toMatchObject({ active: true, limiter: true, mixActive: true, activeDeck: 'b' })
  })

  it('manages wantsEffects bypass lifecycle and supports custom finishMixTransition recoveryMs', async () => {
    const { MockAudioContext, instances } = createMockAudioContextClass()
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext
    const graph = await import('../../app/lib/audio-graph')

    const deckA = createDeckAudio(false)
    const deckB = createDeckAudio(false)
    graph.connectAudioDecks(deckA, deckB)
    expect(graph.audioGraphState()).toMatchObject({ active: false, limiter: false, mixActive: false, activeDeck: 'a' })

    // Preparing transition wires effects + limiter after anti-click rewire timer
    graph.prepareMixGraph()
    vi.advanceTimersByTime(20)
    expect(graph.audioGraphState()).toMatchObject({ active: true, limiter: true, mixActive: false })

    // Cancelling preparation releases effects/limiter cleanly after timers settle
    graph.cancelPreparedMixGraph()
    vi.advanceTimersByTime(250)
    expect(graph.audioGraphState()).toMatchObject({ active: false, limiter: false })

    // Starting a mix wires effects/limiter and marks mixActive
    const ctx = instances[0]!
    ctx.currentTime = 20
    graph.scheduleMixTransition('a', 'b', samplePlan)
    vi.advanceTimersByTime(20)
    expect(graph.audioGraphState()).toMatchObject({ active: true, limiter: true, mixActive: true, activeDeck: 'b' })

    // Simulate incoming deck mid-curve before early finish recovery (gains: 0 mixBus, 1 trim, 2 preamp, 3 a.norm, 4 a.mix, 5 b.norm, 6 b.mix)
    const deckBMixGain = ctx.gains[6]!.gain
    deckBMixGain.value = 0.45
    deckBMixGain.clearCalls()

    graph.finishMixTransition('b', 180)
    expect(deckBMixGain.calls.some(c => c.op === 'linearRampToValueAtTime' && c.args[0] === 1 && Math.abs(Number(c.args[1]) - 20.18) < 1e-6)).toBe(true)
    expect(graph.audioGraphState().mixActive).toBe(false)

    // Effects remain active until bypassTimer + rewireTimer settle
    expect(graph.audioGraphState().active).toBe(true)
    vi.advanceTimersByTime(250)
    expect(graph.audioGraphState()).toMatchObject({ active: false, limiter: false, mixActive: false, activeDeck: 'b' })
  })

  it('measures the level of each deck only while the graph runs', async () => {
    const { MockAudioContext, instances } = createMockAudioContextClass()
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext
    const graph = await import('../../app/lib/audio-graph')

    expect(graph.deckLevel('a')).toBeNull()
    graph.connectAudioDecks(createDeckAudio(false), createDeckAudio(true))
    expect(graph.deckLevel('a')).toBeCloseTo(0.25, 6)
    // The browser already applied the element volume to these samples.
    graph.connectAudioDecks(createDeckAudio(false, 0.5), createDeckAudio(true, 0))
    expect(graph.deckLevel('a')).toBeCloseTo(0.5, 6)
    expect(graph.deckLevel('b')).toBeNull()
    instances[0]!.state = 'suspended'
    expect(graph.deckLevel('a')).toBeNull()
  })

  it('shortens an overlap to a quick fade that ends at full level', async () => {
    const { MockAudioContext, instances } = createMockAudioContextClass()
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext
    const graph = await import('../../app/lib/audio-graph')
    graph.connectAudioDecks(createDeckAudio(false), createDeckAudio(false))
    const ctx = instances[0]!
    ctx.currentTime = 20
    graph.scheduleMixTransition('a', 'b', samplePlan)
    ctx.currentTime = 22
    const [out, into] = [ctx.gains[4]!.gain, ctx.gains[6]!.gain]
    out.clearCalls(); into.clearCalls()
    graph.shortenMixTransition('a', 'b', 1)
    expect(out.calls).toContainEqual({ op: 'linearRampToValueAtTime', args: [0, 23] })
    expect(into.calls).toContainEqual({ op: 'linearRampToValueAtTime', args: [1, 23] })
  })

  it('exposes audioClockTime only while AudioContext is running', async () => {
    const { MockAudioContext, instances } = createMockAudioContextClass()
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext
    const graph = await import('../../app/lib/audio-graph')

    expect(graph.audioClockTime()).toBeNull()
    graph.connectAudioDecks(createDeckAudio(false), createDeckAudio(true))
    const ctx = instances[0]!
    ctx.currentTime = 42.25
    expect(graph.audioClockTime()).toBe(42.25)

    ctx.state = 'suspended'
    expect(graph.audioClockTime()).toBeNull()
  })

  it('holds beatmatch rate for rateHoldSec then ramps linearly over rateRecoverSec (M1)', async () => {
    const graph = await import('../../app/lib/audio-graph')

    expect(graph.computeBeatmatchRate(0, 0.95, 1, 4, 8)).toEqual({ rate: 0.95, done: false })
    expect(graph.computeBeatmatchRate(3.99, 0.95, 1, 4, 8)).toEqual({ rate: 0.95, done: false })
    expect(graph.computeBeatmatchRate(4, 0.95, 1, 4, 8)).toEqual({ rate: 0.95, done: false })
    const mid = graph.computeBeatmatchRate(8, 0.95, 1, 4, 8)
    expect(mid.done).toBe(false)
    expect(mid.rate).toBeCloseTo(0.975, 9)
    expect(graph.computeBeatmatchRate(12, 0.95, 1, 4, 8)).toEqual({ rate: 1, done: true })
    expect(graph.computeBeatmatchRate(15, 0.95, 1, 4, 8)).toEqual({ rate: 1, done: true })
    expect(graph.computeBeatmatchRate(0, 0.95, 1, 0, 0)).toEqual({ rate: 1, done: true })
  })

  it('compensates trigger latency L, cuts directly below 0.25 s, and downgrades hidden beatmatch (M2 + M4)', async () => {
    const graph = await import('../../app/lib/audio-graph')
    const beatmatchPlan: TransitionPlan = {
      kind: 'beatmatch',
      durationSec: 4,
      outgoingStartSec: 16,
      incomingStartSec: 1,
      bassSwap: true,
      initialPlaybackRate: 1.05,
      targetPlaybackRate: 1,
      preloadLeadSec: 15,
      compatibilityScore: 0.9,
      outCurvePower: 1.1,
      inCurvePower: 0.9,
      rateHoldSec: 4,
      rateRecoverSec: 8,
    }

    // No latency
    const exact = graph.compensateTransitionLatency(beatmatchPlan, 15.99, 20, false)
    expect(exact.latencySec).toBe(0)
    expect(exact.incomingStartSec).toBe(1)
    expect(exact.remainingDurationSec).toBe(4)
    expect(exact.directCut).toBe(false)
    expect(exact.effectivePlan.kind).toBe('beatmatch')
    expect(exact.effectivePlan.rateHoldSec).toBe(4)

    // Positive latency L = 0.5 s
    const late = graph.compensateTransitionLatency(beatmatchPlan, 16.5, 20, false)
    expect(late.latencySec).toBeCloseTo(0.5, 9)
    expect(late.incomingStartSec).toBeCloseTo(1 + 0.5 * 1.05, 9)
    expect(late.remainingDurationSec).toBeCloseTo(3.5, 9)
    expect(late.directCut).toBe(false)
    expect(late.effectivePlan.durationSec).toBeCloseTo(3.5, 9)
    expect(late.effectivePlan.rateHoldSec).toBeCloseTo(3.5, 9)

    // Remaining duration < 0.25 s -> direct cut
    const cut = graph.compensateTransitionLatency(beatmatchPlan, 19.8, 20, false)
    expect(cut.directCut).toBe(true)
    expect(cut.effectivePlan.durationSec).toBe(0)
    expect(cut.effectivePlan.initialPlaybackRate).toBe(1)
    expect(cut.effectivePlan.rateHoldSec).toBe(0)
    expect(cut.effectivePlan.rateRecoverSec).toBe(0)
    expect(cut.incomingStartSec).toBeCloseTo(1 + 3.8 * 1.05, 9)

    // Hidden tab downgrades beatmatch to crossfade keeping bassSwap and curves (M4)
    const hidden = graph.compensateTransitionLatency(beatmatchPlan, 16.5, 20, true)
    expect(hidden.directCut).toBe(false)
    expect(hidden.effectivePlan.kind).toBe('crossfade')
    expect(hidden.effectivePlan.initialPlaybackRate).toBe(1)
    expect(hidden.effectivePlan.targetPlaybackRate).toBe(1)
    expect(hidden.effectivePlan.rateHoldSec).toBe(0)
    expect(hidden.effectivePlan.rateRecoverSec).toBe(0)
    expect(hidden.effectivePlan.bassSwap).toBe(true)
    expect(hidden.effectivePlan.outCurvePower).toBe(1.1)
    expect(hidden.effectivePlan.inCurvePower).toBe(0.9)
    expect(hidden.incomingStartSec).toBeCloseTo(1.5, 9)
  })
})

import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { effectScope, nextTick, reactive, ref } from 'vue'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { DownloadRecord, SavedYouTubeSong, Track } from '../../shared/types/music'

const mockPlayerStore = reactive({
  playing: false,
  toggle: vi.fn(() => {
    mockPlayerStore.playing = !mockPlayerStore.playing
  }),
})

const mockLibraryStore = {
  connected: true,
  trackMap: new Map<string, Track>(),
  youtubeSongMap: new Map<string, SavedYouTubeSong>(),
}

const mockDownloadsStore = {
  records: {} as Record<string, DownloadRecord>,
}

const mockMetered = ref(false)

vi.mock('../../app/stores/player', () => ({
  usePlayerStore: () => mockPlayerStore,
}))

vi.mock('../../app/stores/library', () => ({
  useLibraryStore: () => mockLibraryStore,
}))

vi.mock('../../app/stores/downloads', () => ({
  useDownloadsStore: () => mockDownloadsStore,
}))

vi.mock('../../app/composables/useMeteredNetwork', () => ({
  useMeteredNetwork: () => mockMetered,
}))

interface MockAudioElementInstance {
  src: string
  crossOrigin: string | null
  preload: string
  muted: boolean
  volume: number
  currentTime: number
  duration: number
  readyState: number
  paused: boolean
  ended: boolean
  play: ReturnType<typeof vi.fn>
  pause: ReturnType<typeof vi.fn>
  load: ReturnType<typeof vi.fn>
  removeAttribute: ReturnType<typeof vi.fn>
  setAttribute: ReturnType<typeof vi.fn>
  canPlayType: ReturnType<typeof vi.fn>
  addEventListener: ReturnType<typeof vi.fn>
  removeEventListener: ReturnType<typeof vi.fn>
  dispatchEvent: (type: string) => void
}

function createMockAudioEnv() {
  const instances: MockAudioElementInstance[] = []

  class MockAudio {
    src = ''
    crossOrigin: string | null = null
    preload = ''
    muted = false
    volume = 1
    currentTime = 0
    duration = Number.NaN
    readyState = 0
    paused = true
    ended = false
    private listeners = new Map<string, Set<() => void>>()

    play = vi.fn(() => {
      this.paused = false
      return Promise.resolve()
    })

    pause = vi.fn(() => {
      this.paused = true
    })

    load = vi.fn()
    removeAttribute = vi.fn((attr: string) => {
      if (attr === 'src') this.src = ''
    })
    setAttribute = vi.fn()
    canPlayType = vi.fn(() => 'probably')

    addEventListener = vi.fn((type: string, handler: () => void) => {
      if (!this.listeners.has(type)) this.listeners.set(type, new Set())
      this.listeners.get(type)!.add(handler)
    })

    removeEventListener = vi.fn((type: string, handler: () => void) => {
      this.listeners.get(type)?.delete(handler)
    })

    dispatchEvent(type: string) {
      for (const handler of [...(this.listeners.get(type) ?? [])]) handler()
    }

    constructor() {
      instances.push(this)
    }
  }

  return { MockAudio, instances }
}

interface MockGainParam {
  value: number
  cancelScheduledValues: ReturnType<typeof vi.fn>
  cancelAndHoldAtTime: ReturnType<typeof vi.fn>
  setValueAtTime: ReturnType<typeof vi.fn>
  linearRampToValueAtTime: ReturnType<typeof vi.fn>
}

interface MockAudioContextInstance {
  state: AudioContextState
  currentTime: number
  destination: object
  resume: ReturnType<typeof vi.fn>
  close: ReturnType<typeof vi.fn>
  createGain: ReturnType<typeof vi.fn>
  createMediaElementSource: ReturnType<typeof vi.fn>
  createBuffer: ReturnType<typeof vi.fn>
  createBufferSource: ReturnType<typeof vi.fn>
  gains: Array<{ gain: MockGainParam; connect: ReturnType<typeof vi.fn>; disconnect: ReturnType<typeof vi.fn> }>
}

function createMockAudioContextEnv() {
  const instances: MockAudioContextInstance[] = []

  class MockAudioContext {
    state: AudioContextState = 'suspended'
    currentTime = 5
    destination = {}
    gains: MockAudioContextInstance['gains'] = []

    resume = vi.fn(() => {
      this.state = 'running'
      return Promise.resolve()
    })

    close = vi.fn(() => {
      this.state = 'closed'
      return Promise.resolve()
    })

    createGain = vi.fn(() => {
      const param: MockGainParam = {
        value: 1,
        cancelScheduledValues: vi.fn(),
        cancelAndHoldAtTime: vi.fn(),
        setValueAtTime: vi.fn((val: number) => {
          param.value = val
        }),
        linearRampToValueAtTime: vi.fn((val: number) => {
          param.value = val
        }),
      }
      const node = {
        gain: param,
        connect: vi.fn(),
        disconnect: vi.fn(),
      }
      this.gains.push(node)
      return node
    })

    createMediaElementSource = vi.fn(() => ({
      connect: vi.fn(),
      disconnect: vi.fn(),
    }))

    createBuffer = vi.fn(() => ({}))
    createBufferSource = vi.fn(() => ({
      buffer: null,
      connect: vi.fn(),
      start: vi.fn(),
    }))

    constructor() {
      instances.push(this)
    }
  }

  return { MockAudioContext, instances }
}

function createMemoryStorage() {
  const store = new Map<string, string>()
  return {
    getItem: vi.fn((key: string) => store.get(key) ?? null),
    setItem: vi.fn((key: string, value: string) => {
      store.set(key, String(value))
    }),
    removeItem: vi.fn((key: string) => {
      store.delete(key)
    }),
    clear: vi.fn(() => store.clear()),
  }
}

function makeLocalTrack(overrides: Partial<Track> = {}): Track {
  return {
    id: 'local-1',
    title: 'Local Track',
    artist: 'Artist',
    albumArtist: 'Artist',
    album: 'Album',
    albumId: 'album-1',
    duration: 200,
    trackNumber: 1,
    disc: 1,
    year: 2026,
    format: 'MP3',
    artwork: null,
    palette: [],
    original: { id: 'asset-orig-1', mime: 'audio/mpeg', bytes: 1000, hash: 'h1', variant: 'original' },
    mobile: { id: 'asset-mob-1', mime: 'audio/mp4', bytes: 500, hash: 'h2', variant: 'mobile' },
    conversion: 'ready',
    conversionError: null,
    conversionProgress: 100,
    favorite: false,
    addedAt: 0,
    ...overrides,
  }
}

const originalAudio = globalThis.Audio
const originalAudioContext = globalThis.AudioContext
const originalLocalStorage = globalThis.localStorage
const originalNavigatorDescriptor = Object.getOwnPropertyDescriptor(globalThis, 'navigator')

describe('useRecapAudio', () => {
  beforeEach(() => {
    vi.useFakeTimers()
    vi.resetModules()
    mockPlayerStore.playing = false
    mockPlayerStore.toggle.mockClear()
    mockLibraryStore.connected = true
    mockLibraryStore.trackMap = new Map()
    mockLibraryStore.youtubeSongMap = new Map()
    mockDownloadsStore.records = {}
    mockMetered.value = false

    Object.defineProperty(globalThis, 'localStorage', {
      configurable: true,
      value: createMemoryStorage(),
    })
    Object.defineProperty(globalThis, 'navigator', {
      configurable: true,
      value: {
        userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
        onLine: true,
        audioSession: { type: 'auto' },
      },
    })
  })

  afterEach(() => {
    vi.useRealTimers()
    if (originalAudio) globalThis.Audio = originalAudio
    else delete (globalThis as Record<string, unknown>).Audio

    if (originalAudioContext) globalThis.AudioContext = originalAudioContext
    else delete (globalThis as Record<string, unknown>).AudioContext

    if (originalLocalStorage) {
      Object.defineProperty(globalThis, 'localStorage', { configurable: true, value: originalLocalStorage })
    } else {
      delete (globalThis as Record<string, unknown>).localStorage
    }

    if (originalNavigatorDescriptor) {
      Object.defineProperty(globalThis, 'navigator', originalNavigatorDescriptor)
    }
  })

  it('pauses main player only on first playing event and ignores stop resume if user touched player', async () => {
    const { MockAudio, instances } = createMockAudioEnv()
    const { MockAudioContext } = createMockAudioContextEnv()
    globalThis.Audio = MockAudio as unknown as typeof Audio
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext

    const { useRecapAudio } = await import('../../app/composables/useRecapAudio')
    mockPlayerStore.playing = true

    const scope = effectScope()
    const recap = scope.run(() => useRecapAudio())!
    recap.start()

    // start() unlocks audio without pausing main player prematurely.
    expect(mockPlayerStore.toggle).not.toHaveBeenCalled()
    expect((navigator as Navigator & { audioSession?: { type: string } }).audioSession?.type).toBe('playback')

    await recap.play('youtube:abcdefghijk')
    expect(mockPlayerStore.toggle).not.toHaveBeenCalled()

    const el = instances[0]!
    el.dispatchEvent('playing')
    expect(mockPlayerStore.toggle).toHaveBeenCalledTimes(1)
    expect(mockPlayerStore.playing).toBe(false)

    const stopPromise = recap.stop()
    await vi.advanceTimersByTimeAsync(400)
    await stopPromise
    expect(mockPlayerStore.toggle).toHaveBeenCalledTimes(2)
    expect(mockPlayerStore.playing).toBe(true)

    // N1: If user resumes and then pauses the main player during stories, stop() must not resume it again.
    mockPlayerStore.toggle.mockClear()
    recap.start()
    await recap.play('youtube:abcdefghijk')
    instances[1]!.dispatchEvent('playing')
    expect(mockPlayerStore.toggle).toHaveBeenCalledTimes(1)

    mockPlayerStore.playing = true
    await nextTick()
    mockPlayerStore.playing = false
    await nextTick()

    const stopPromise2 = recap.stop()
    await vi.advanceTimersByTimeAsync(400)
    await stopPromise2
    expect(mockPlayerStore.toggle).toHaveBeenCalledTimes(1)
    scope.stop()
  })

  it('does not touch main player or load audio before start() (ungestured open)', async () => {
    const { MockAudio, instances } = createMockAudioEnv()
    const { MockAudioContext } = createMockAudioContextEnv()
    globalThis.Audio = MockAudio as unknown as typeof Audio
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext

    const { useRecapAudio } = await import('../../app/composables/useRecapAudio')
    mockPlayerStore.playing = true

    const recap = useRecapAudio()
    expect(recap.started.value).toBe(false)
    await recap.play('youtube:abcdefghijk')

    expect(instances).toHaveLength(0)
    expect(mockPlayerStore.toggle).not.toHaveBeenCalled()

    await recap.stop()
    expect(mockPlayerStore.toggle).not.toHaveBeenCalled()
  })

  it('primes audio synchronously inside a gesture and adopts it on start()', async () => {
    const { MockAudio, instances } = createMockAudioEnv()
    const { MockAudioContext } = createMockAudioContextEnv()
    globalThis.Audio = MockAudio as unknown as typeof Audio
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext

    const { primeRecapAudio, hasPrimedRecapAudio, useRecapAudio } = await import('../../app/composables/useRecapAudio')
    primeRecapAudio()
    expect(hasPrimedRecapAudio()).toBe(true)
    expect(instances).toHaveLength(1)

    const recap = useRecapAudio()
    recap.start()
    expect(hasPrimedRecapAudio()).toBe(false)
    await recap.play('youtube:primed12345')
    expect(instances).toHaveLength(1)
    expect(instances[0]!.play).toHaveBeenCalledTimes(1)

    await recap.stop()
  })

  it('skips loading when muted or on a metered network and loads upon unmuting', async () => {
    const { MockAudio, instances } = createMockAudioEnv()
    const { MockAudioContext } = createMockAudioContextEnv()
    globalThis.Audio = MockAudio as unknown as typeof Audio
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext

    localStorage.setItem('openfy-recap-muted', 'true')
    const { useRecapAudio } = await import('../../app/composables/useRecapAudio')

    const recap = useRecapAudio()
    expect(recap.muted.value).toBe(true)

    recap.start()
    await recap.play('youtube:abcdefghijk')
    const el = instances[0]!
    expect(el.src).toBe('')
    expect(el.play).not.toHaveBeenCalled()

    recap.toggleMute()
    expect(recap.muted.value).toBe(false)
    expect(localStorage.getItem('openfy-recap-muted')).toBe('false')
    expect(el.muted).toBe(false)
    expect(el.src).toBe('/api/music/youtube/abcdefghijk/stream')
    expect(el.play).toHaveBeenCalledTimes(1)

    // Metered network blocks loading even when unmuted.
    mockMetered.value = true
    await nextTick()
    expect(el.src).toBe('')

    await recap.play('youtube:metered0001')
    expect(el.play).toHaveBeenCalledTimes(1)

    await recap.stop()
  })

  it('resolves youtube and local track URLs, ignores unknown keys, and fades to silence on play(null)', async () => {
    const { MockAudio, instances } = createMockAudioEnv()
    const { MockAudioContext, instances: ctxInstances } = createMockAudioContextEnv()
    globalThis.Audio = MockAudio as unknown as typeof Audio
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext

    const flacTrack = makeLocalTrack({
      id: 'track-flac',
      format: 'FLAC',
      original: { id: 'asset-flac-orig', mime: 'audio/flac', bytes: 2000, hash: 'hf', variant: 'original' },
      mobile: { id: 'asset-flac-mob', mime: 'audio/mp4', bytes: 400, hash: 'hm', variant: 'mobile' },
    })
    const downloadedTrack = makeLocalTrack({
      id: 'track-dl',
      mobile: { id: 'asset-dl-mob', mime: 'audio/mp4', bytes: 400, hash: 'hd', variant: 'mobile' },
    })
    mockLibraryStore.trackMap.set(flacTrack.id, flacTrack)
    mockLibraryStore.trackMap.set(downloadedTrack.id, downloadedTrack)
    mockDownloadsStore.records[downloadedTrack.id] = {
      trackId: downloadedTrack.id,
      assetId: 'asset-dl-mob',
      state: 'ready',
      bytes: 400,
      total: 400,
      error: null,
      updatedAt: 0,
    }

    const { useRecapAudio } = await import('../../app/composables/useRecapAudio')
    const recap = useRecapAudio()
    recap.start()

    await recap.play('youtube:video123456')
    const el = instances[0]!
    const gain = ctxInstances[0]!.gains[0]!.gain
    expect(el.src).toBe('/api/music/youtube/video123456/stream')
    expect(el.play).toHaveBeenCalledTimes(1)
    // Fade-in starts on 'playing', not before.
    expect(gain.linearRampToValueAtTime).not.toHaveBeenCalled()
    el.dispatchEvent('playing')
    expect(gain.linearRampToValueAtTime).toHaveBeenCalledWith(1, expect.any(Number))

    // Calling play with the same trackKey keeps it playing without restarting.
    await recap.play('youtube:video123456')
    expect(el.play).toHaveBeenCalledTimes(1)

    // Switching to a local streaming FLAC track fades out current (~400ms) then plays new URL.
    const switchPromise = recap.play('track-flac')
    expect(gain.linearRampToValueAtTime).toHaveBeenLastCalledWith(0, expect.any(Number))
    await vi.advanceTimersByTimeAsync(400)
    await switchPromise
    expect(el.src).toBe('/api/assets/asset-flac-orig?stream=1')
    expect(el.play).toHaveBeenCalledTimes(2)
    el.dispatchEvent('playing')

    // Downloaded local track uses assetUrl without ?stream=1.
    const dlPromise = recap.play('track-dl')
    await vi.advanceTimersByTimeAsync(400)
    await dlPromise
    expect(el.src).toBe('/api/assets/asset-dl-mob')
    el.dispatchEvent('playing')

    // play(null) fades out to silence and clears source.
    const nullPromise = recap.play(null)
    await vi.advanceTimersByTimeAsync(400)
    await nullPromise
    expect(el.pause).toHaveBeenCalled()
    expect(el.src).toBe('')

    // Unresolvable key does not throw and does not play.
    const playsBeforeMissing = el.play.mock.calls.length
    await recap.play('missing-track-id')
    expect(el.play).toHaveBeenCalledTimes(playsBeforeMissing)

    await recap.stop()
  })

  it('starts 20s timer on playing event, extends across shared slides, and seeks to 35%', async () => {
    const { MockAudio, instances } = createMockAudioEnv()
    const { MockAudioContext, instances: ctxInstances } = createMockAudioContextEnv()
    globalThis.Audio = MockAudio as unknown as typeof Audio
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext

    const { useRecapAudio } = await import('../../app/composables/useRecapAudio')
    const recap = useRecapAudio()
    recap.start()

    await recap.play('youtube:songwithdur')
    const el = instances[0]!
    expect(el.currentTime).toBe(0)

    el.duration = 200
    el.readyState = 1
    el.dispatchEvent('loadedmetadata')
    expect(el.currentTime).toBe(70)

    // Timer has not started while still buffering before 'playing'.
    await vi.advanceTimersByTimeAsync(25_000)
    expect(el.pause).not.toHaveBeenCalled()

    // 'playing' starts the 20s timer.
    el.dispatchEvent('playing')
    await vi.advanceTimersByTimeAsync(15_000)
    expect(el.pause).not.toHaveBeenCalled()

    // Advancing to a subsequent slide with the same song extends remaining duration.
    await recap.play('youtube:songwithdur', 12_000)
    await vi.advanceTimersByTimeAsync(6_000)
    expect(el.pause).not.toHaveBeenCalled()

    // Remaining 6s + 400ms fade out pauses playback.
    await vi.advanceTimersByTimeAsync(6_000)
    const gain = ctxInstances[0]!.gains[0]!.gain
    expect(gain.linearRampToValueAtTime).toHaveBeenLastCalledWith(0, expect.any(Number))
    await vi.advanceTimersByTimeAsync(400)
    expect(el.pause).toHaveBeenCalled()

    await recap.stop()
  })

  it('supports temporary pause and resume, ignoring AbortError while loading and retrying on failure', async () => {
    const { MockAudio, instances } = createMockAudioEnv()
    const { MockAudioContext } = createMockAudioContextEnv()
    globalThis.Audio = MockAudio as unknown as typeof Audio
    globalThis.AudioContext = MockAudioContext as unknown as typeof AudioContext

    const { useRecapAudio } = await import('../../app/composables/useRecapAudio')
    const recap = useRecapAudio()
    recap.start()

    // R3: Pause while loading triggers AbortError; resume() must retry and succeed.
    let rejectPending!: (err: unknown) => void
    const pendingPlay = new Promise<void>((_, reject) => {
      rejectPending = reject
    })
    await recap.play('youtube:pending001')
    const el = instances[0]!
    el.play.mockReturnValueOnce(pendingPlay)
    await recap.play('youtube:pending002')
    recap.pause()
    const abortErr = new Error('The play() request was interrupted by a call to pause()')
    abortErr.name = 'AbortError'
    rejectPending(abortErr)
    await Promise.resolve()

    recap.resume()
    expect(el.play).toHaveBeenCalledTimes(3)
    el.dispatchEvent('playing')

    // Now test hold-pause preserving remaining snippet duration after playing.
    el.pause.mockClear()
    await vi.advanceTimersByTimeAsync(8_000)
    recap.pause()
    expect(el.pause).toHaveBeenCalledTimes(1)

    await vi.advanceTimersByTimeAsync(15_000)
    expect(el.pause).toHaveBeenCalledTimes(1)

    recap.resume()
    el.dispatchEvent('playing')

    // Remaining 12s + 400ms fade out should stop playback.
    await vi.advanceTimersByTimeAsync(11_900)
    expect(el.pause).toHaveBeenCalledTimes(1)
    await vi.advanceTimersByTimeAsync(500)
    expect(el.pause).toHaveBeenCalledTimes(2)

    await recap.stop()
  })

  it('falls back to rAF volume fades when AudioContext is unavailable and retries failed play on resume', async () => {
    const { MockAudio, instances } = createMockAudioEnv()
    globalThis.Audio = MockAudio as unknown as typeof Audio
    delete (globalThis as Record<string, unknown>).AudioContext

    const { useRecapAudio } = await import('../../app/composables/useRecapAudio')
    const recap = useRecapAudio()
    recap.start()

    await recap.play('youtube:fallback001')
    const el = instances[0]!
    expect(el.volume).toBe(0)
    el.dispatchEvent('playing')

    await vi.advanceTimersByTimeAsync(650)
    expect(el.volume).toBe(1)

    // Simulate rejected play() -> silently handled, and resume() after pause retries it.
    el.play.mockRejectedValueOnce(new Error('NotAllowedError'))
    const switchPromise = recap.play('youtube:fallback002')
    await vi.advanceTimersByTimeAsync(400)
    await expect(switchPromise).resolves.toBeUndefined()

    recap.pause()
    recap.resume()
    expect(el.play).toHaveBeenCalledTimes(3)

    const stopPromise = recap.stop()
    await vi.advanceTimersByTimeAsync(400)
    await stopPromise
  })

  it('never imports telemetry or logs URLs', () => {
    const source = readFileSync(join(import.meta.dirname, '../../app/composables/useRecapAudio.ts'), 'utf8')
    const withoutComments = source.replace(/\/\*[\s\S]*?\*\/|\/\/.*$/gm, '')
    expect(source).not.toMatch(/useTelemetryStore|stores\/telemetry|utils\/telemetry|types\/telemetry/)
    expect(withoutComments).not.toMatch(/telemetry/i)
    expect(withoutComments).not.toMatch(/\bactiveAudio\b/)
    expect(withoutComments).not.toMatch(/console\.(log|warn|error|info|debug)/)
  })
})

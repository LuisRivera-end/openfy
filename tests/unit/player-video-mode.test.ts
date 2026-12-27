import { computed, reactive, ref, watch } from 'vue'
import { createPinia, setActivePinia } from 'pinia'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { DownloadRecord, MusicVideoResult, SavedYouTubeSong, Track, YouTubeSong } from '../../shared/types/music'

vi.mock('../../app/lib/audio-graph', () => ({
  ambientAnalysis: vi.fn(),
  cancelMixTransition: vi.fn(),
  cancelPreparedMixGraph: vi.fn(),
  connectAudioDecks: vi.fn(),
  finishMixTransition: vi.fn(),
  prepareMixGraph: vi.fn(),
  scheduleMixTransition: vi.fn(),
  setActiveAudioDeck: vi.fn(),
  setDeckNormalizationGain: vi.fn(),
  setMixVolume: vi.fn(() => false),
}))

vi.mock('../../app/lib/local', () => ({
  localDatabase: () => ({
    events: {
      add: vi.fn(() => Promise.resolve()),
      count: vi.fn(() => Promise.resolve(0)),
      orderBy: vi.fn(() => ({
        limit: vi.fn(() => ({ primaryKeys: vi.fn(() => Promise.resolve([])) })),
        toArray: vi.fn(() => Promise.resolve([])),
      })),
      bulkDelete: vi.fn(() => Promise.resolve()),
    },
  }),
  readLocal: vi.fn(() => Promise.resolve(undefined)),
  writeLocal: vi.fn(() => Promise.resolve()),
}))

interface MockAudioElement {
  src: string
  dataset: Record<string, string>
  crossOrigin: string | null
  preload: string
  hidden: boolean
  volume: number
  playbackRate: number
  preservesPitch: boolean
  currentTime: number
  duration: number
  readyState: number
  paused: boolean
  ended: boolean
  seeking: boolean
  error: MediaError | null
  play: ReturnType<typeof vi.fn>
  pause: ReturnType<typeof vi.fn>
  load: ReturnType<typeof vi.fn>
  getAttribute: (name: string) => string | null
  setAttribute: (name: string, value: string) => void
  removeAttribute: (name: string) => void
  addEventListener: (type: string, listener: () => void) => void
  dispatchEvent: (type: string) => void
}

function createMockAudioEnv() {
  const instances: MockAudioElement[] = []

  class MockAudio implements MockAudioElement {
    private _src = ''
    private attrs = new Map<string, string>()
    private listeners = new Map<string, Set<() => void>>()
    dataset: Record<string, string> = {}
    crossOrigin: string | null = null
    preload = ''
    hidden = false
    volume = 1
    playbackRate = 1
    preservesPitch = true
    currentTime = 0
    duration = 180
    readyState = 4
    paused = true
    ended = false
    seeking = false
    error: MediaError | null = null

    constructor() {
      instances.push(this)
    }

    get src() { return this._src }
    set src(value: string) {
      this._src = value
      this.attrs.set('src', value)
    }

    getAttribute(name: string) {
      if (name === 'src') return this._src || null
      return this.attrs.get(name) ?? null
    }
    setAttribute(name: string, value: string) {
      if (name === 'src') this._src = value
      this.attrs.set(name, value)
    }
    removeAttribute(name: string) {
      if (name === 'src') this._src = ''
      this.attrs.delete(name)
    }

    play = vi.fn(() => {
      this.paused = false
      this.ended = false
      this.dispatchEvent('play')
      this.dispatchEvent('playing')
      return Promise.resolve()
    })
    pause = vi.fn(() => {
      this.paused = true
      this.dispatchEvent('pause')
    })
    load = vi.fn()

    addEventListener(type: string, listener: () => void) {
      let set = this.listeners.get(type)
      if (!set) {
        set = new Set()
        this.listeners.set(type, set)
      }
      set.add(listener)
    }
    dispatchEvent(type: string) {
      for (const listener of this.listeners.get(type) ?? []) listener()
    }
  }

  return { MockAudio, instances }
}

const songA: YouTubeSong = { videoId: 'songA000001', title: 'Song A', artists: ['Artist'], album: 'Album', artwork: null, duration: 180 }
const songB: YouTubeSong = { videoId: 'songB000002', title: 'Song B', artists: ['Artist'], album: 'Album', artwork: null, duration: 200 }
const songC: YouTubeSong = { videoId: 'songC000003', title: 'Song C', artists: ['Artist'], album: 'Album', artwork: null, duration: 210 }
const matchA: MusicVideoResult = { videoId: 'clipA000001', duration: 220, kind: 'counterpart' }
const matchB: MusicVideoResult = { videoId: 'clipB000002', duration: 240, kind: 'counterpart' }
const matchC: MusicVideoResult = { videoId: 'clipC000003', duration: 250, kind: 'counterpart' }

describe('player store video mode on downloaded YouTube songs', () => {
  let libraryStore: {
    connected: boolean
    importing: boolean
    trackMap: Map<string, Track>
    youtubeSongMap: Map<string, SavedYouTubeSong>
  }
  let downloadsStore: {
    records: Record<string, DownloadRecord>
    persistent: boolean
    invalidate: ReturnType<typeof vi.fn>
  }
  let fetchMock: ReturnType<typeof vi.fn>
  let online = true

  beforeEach(() => {
    vi.useFakeTimers()
    setActivePinia(createPinia())
    online = true

    libraryStore = reactive({
      connected: true,
      importing: false,
      trackMap: new Map<string, Track>(),
      youtubeSongMap: new Map<string, SavedYouTubeSong>(),
    })
    downloadsStore = reactive({
      records: {} as Record<string, DownloadRecord>,
      persistent: true,
      invalidate: vi.fn(),
    })
    const appearanceStore = reactive({ effects: false, theme: 'default', themeMode: 'dark', themeColors: null })
    const telemetryStore = {
      initialize: vi.fn(() => Promise.resolve()),
      select: vi.fn(),
      reset: vi.fn(),
      sample: vi.fn(),
      checkpoint: vi.fn(() => Promise.resolve()),
    }
    const effectsStore = reactive({
      normalize: false,
      transitionMode: 'off' as const,
      crossfadeSeconds: 6,
      smartDuration: true,
      initialize: vi.fn(() => Promise.resolve()),
    })

    const { MockAudio } = createMockAudioEnv()
    fetchMock = vi.fn((url: string, opts?: { body?: { song?: YouTubeSong } }) => {
      if (url === '/api/music/video/resolve') {
        const id = opts?.body?.song?.videoId
        if (id === songA.videoId) return Promise.resolve(matchA)
        if (id === songB.videoId) return Promise.resolve(matchB)
        if (id === songC.videoId) return Promise.resolve(matchC)
        return Promise.resolve({ videoId: null, duration: null, kind: null })
      }
      return Promise.resolve({ maintenance: false })
    })

    vi.stubGlobal('ref', ref)
    vi.stubGlobal('computed', computed)
    vi.stubGlobal('watch', watch)
    vi.stubGlobal('useLibraryStore', () => libraryStore)
    vi.stubGlobal('useDownloadsStore', () => downloadsStore)
    vi.stubGlobal('useAppearanceStore', () => appearanceStore)
    vi.stubGlobal('useTelemetryStore', () => telemetryStore)
    vi.stubGlobal('useAudioEffectsStore', () => effectsStore)
    vi.stubGlobal('useLocaleStore', () => ({ resolvedLocale: 'es-MX' }))
    vi.stubGlobal('$fetch', fetchMock)
    vi.stubGlobal('Audio', MockAudio)
    vi.stubGlobal('MediaMetadata', class { constructor(public data: unknown) {} })
    vi.stubGlobal('matchMedia', () => ({ matches: false, addEventListener: vi.fn() }))
    vi.stubGlobal('sessionStorage', { getItem: vi.fn(() => null), setItem: vi.fn(), removeItem: vi.fn() })
    vi.stubGlobal('location', { origin: 'http://localhost:3000' })
    vi.stubGlobal('document', {
      visibilityState: 'visible',
      hidden: false,
      body: { appendChild: vi.fn() },
      addEventListener: vi.fn(),
      querySelector: vi.fn(() => null),
    })
    vi.stubGlobal('window', { addEventListener: vi.fn() })
    vi.stubGlobal('requestAnimationFrame', vi.fn(() => 1))
    vi.stubGlobal('cancelAnimationFrame', vi.fn())
    Object.defineProperty(globalThis, 'navigator', {
      configurable: true,
      value: {
        get onLine() { return online },
        userAgent: 'Mozilla/5.0',
        mediaSession: {
          metadata: null,
          playbackState: 'none',
          setActionHandler: vi.fn(),
          setPositionState: vi.fn(),
        },
        sendBeacon: vi.fn(),
      },
    })
  })

  afterEach(() => {
    vi.clearAllTimers()
    vi.useRealTimers()
    vi.unstubAllGlobals()
  })

  async function initPlayer() {
    const { usePlayerStore } = await import('../../app/stores/player')
    const player = usePlayerStore()
    await player.initialize()
    return player
  }

  function markDownloaded(song: YouTubeSong, assetId: string) {
    downloadsStore.records[`youtube:${song.videoId}`] = {
      trackId: `youtube:${song.videoId}`,
      assetId,
      state: 'ready',
      bytes: 1024,
      updatedAt: Date.now(),
    } as DownloadRecord
  }

  function markSavedLocalAudio(song: YouTubeSong, assetId: string) {
    libraryStore.youtubeSongMap.set(song.videoId, {
      ...song,
      favorite: false,
      localAudio: {
        asset: { id: assetId, mime: 'audio/mp4', bytes: 1024 },
        duration: song.duration ?? 200,
        artwork: null,
        palette: null,
      },
    } as unknown as SavedYouTubeSong)
  }

  describe('sleep timer', () => {
    it('fades for three seconds and pauses without changing the volume preference', async () => {
      const player = await initPlayer()
      player.playYouTube([songA, songB])
      const audio = player.activeAudio() as unknown as MockAudioElement & { volume: number }
      player.setSleepTimer(5)
      vi.advanceTimersByTime(5 * 60_000 - 1000)
      expect(player.sleepTimer?.kind).toBe('at')
      expect(audio.paused).toBe(false)
      vi.advanceTimersByTime(2500)
      expect(audio.volume).toBeLessThan(0.6)
      expect(audio.paused).toBe(false)
      vi.advanceTimersByTime(2000)
      expect(audio.paused).toBe(true)
      expect(player.sleepTimer).toBeNull()
      expect(audio.volume).toBe(0.75)
      expect(player.volume).toBe(0.75)
      expect(player.index).toBe(0)
    })

    it('selects the next song and leaves it paused at the end of the track, also under repeat-one', async () => {
      const player = await initPlayer()
      player.playYouTube([songA, songB])
      player.repeat = 'one'
      player.setSleepTimerEndOfTrack()
      expect(player.mixesTransitions).toBe(false)
      const audio = player.activeAudio() as unknown as MockAudioElement & { ended: boolean }
      audio.ended = true
      audio.paused = true
      audio.dispatchEvent('ended')
      expect(player.index).toBe(1)
      expect(player.repeat).toBe('one')
      expect(player.sleepTimer).toBeNull()
      expect((player.activeAudio() as unknown as MockAudioElement).paused).toBe(true)
    })

    it('stays on the last song when the queue ends', async () => {
      const player = await initPlayer()
      player.playYouTube([songA])
      player.setSleepTimerEndOfTrack()
      const audio = player.activeAudio() as unknown as MockAudioElement & { ended: boolean }
      audio.ended = true
      audio.dispatchEvent('ended')
      expect(player.index).toBe(0)
      expect(audio.paused).toBe(true)
    })

    it('keeps an end-of-track request armed across a manual skip', async () => {
      const player = await initPlayer()
      player.playYouTube([songA, songB, songC])
      player.setSleepTimerEndOfTrack()
      player.advance(1)
      expect(player.index).toBe(1)
      expect(player.sleepTimer?.kind).toBe('endOfTrack')
    })
  })

  it('asks before streaming a clip on a cellular link and never under data saver', async () => {
    const link = Object.assign(new EventTarget(), { type: 'cellular', saveData: false })
    Object.assign(navigator, { connection: link })
    const player = await initPlayer()
    player.videoMatches[songA.videoId] = matchA
    player.playYouTube([songA], 0, undefined, { videoMode: true })
    const source = () => (player.activeAudio() as unknown as MockAudioElement).src
    expect(player.videoAccess).toBe('consent')
    expect(source()).toContain(songA.videoId)
    player.authorizeMeteredVideo()
    expect(source()).toContain(matchA.videoId)
    link.saveData = true
    link.dispatchEvent(new Event('change'))
    expect(player.videoAccess).toBe('blocked')
    expect(source()).toContain(songA.videoId)
  })

  it('holds only visible video starts, with a bounded wait after audio becomes playable', async () => {
    const player = await initPlayer()
    player.expanded = true
    player.videoMatches[songA.videoId] = matchA
    player.playYouTube([songA], 0, undefined, { videoMode: true })
    const audio = player.activeAudio() as unknown as MockAudioElement
    expect(player.videoStart).toBe('loading')
    audio.dispatchEvent('canplay')
    expect(player.videoStart).toBe('ready')
    expect(audio.paused).toBe(true)
    expect(player.buffering).toBe(true)
    vi.advanceTimersByTime(799)
    expect(audio.paused).toBe(true)
    vi.advanceTimersByTime(1)
    expect(audio.paused).toBe(false)
    expect(player.buffering).toBe(false)
    expect(player.videoStart).toBeNull()
    player.expanded = false
    player.playYouTube([songA], 0, undefined, { videoMode: true })
    expect(audio.paused).toBe(false)
    expect(player.videoStart).toBeNull()
  })

  it('clears the startup hold on pause, collapse and track replacement', async () => {
    const player = await initPlayer()
    player.expanded = true
    player.videoMatches[songA.videoId] = matchA
    player.videoMatches[songB.videoId] = matchB
    player.playYouTube([songA, songB], 0, undefined, { videoMode: true })
    const audio = player.activeAudio()!
    player.toggle()
    vi.advanceTimersByTime(3100)
    expect(audio.paused).toBe(true)
    expect(player.videoStart).toBeNull()
    player.advance(1)
    expect(audio.paused).toBe(true)
    player.expanded = false
    expect(audio.paused).toBe(false)
    player.expanded = true
    player.jump(0)
    expect(audio.paused).toBe(true)
    player.playYouTube([songB])
    expect(audio.paused).toBe(false)
    expect(player.videoStart).toBeNull()
    expect(player.playing).toBe(true)
  })

  it('plays the counterpart clip when manually advancing to a downloaded YouTube song in video mode', async () => {
    const player = await initPlayer()
    markDownloaded(songB, 'asset-song-b')
    player.videoMatches[songA.videoId] = matchA
    player.videoMatches[songB.videoId] = matchB

    player.playYouTube([songA, songB], 0)
    expect(player.activeAudio()?.getAttribute('src')).toBe(`/api/music/youtube/${songA.videoId}/stream`)

    player.setVideoMode(true)
    expect(player.activeAudio()?.getAttribute('src')).toBe(`/api/music/youtube/${matchA.videoId}/stream`)
    expect(player.loadedVideo).toEqual(matchA)

    player.advance(1)
    expect(player.videoMode).toBe(true)
    expect(player.activeAudio()?.getAttribute('src')).toBe(`/api/music/youtube/${matchB.videoId}/stream`)
    expect(player.loadedVideo).toEqual(matchB)
  })

  it('plays the counterpart clip when automatically advancing on track end to a downloaded YouTube song in video mode', async () => {
    const player = await initPlayer()
    markSavedLocalAudio(songB, 'asset-local-b')
    player.videoMatches[songA.videoId] = matchA
    player.videoMatches[songB.videoId] = matchB

    player.playYouTube([songA, songB], 0)
    player.setVideoMode(true)
    expect(player.activeAudio()?.getAttribute('src')).toBe(`/api/music/youtube/${matchA.videoId}/stream`)

    const audio = player.activeAudio() as unknown as MockAudioElement
    audio.dispatchEvent('ended')

    expect(player.index).toBe(1)
    expect(player.videoMode).toBe(true)
    expect(player.activeAudio()?.getAttribute('src')).toBe(`/api/music/youtube/${matchB.videoId}/stream`)
    expect(player.loadedVideo).toEqual(matchB)
  })

  it('uses the local downloaded copy when returning to Song mode, starting a normal queue, or offline', async () => {
    const player = await initPlayer()
    markDownloaded(songB, 'asset-song-b')
    player.videoMatches[songA.videoId] = matchA
    player.videoMatches[songB.videoId] = matchB

    player.playYouTube([songA, songB], 0)
    player.setVideoMode(true)
    player.advance(1)
    expect(player.activeAudio()?.getAttribute('src')).toBe(`/api/music/youtube/${matchB.videoId}/stream`)

    // Returning to Song mode switches back to the downloaded local copy.
    player.setVideoMode(false)
    expect(player.activeAudio()?.getAttribute('src')).toBe('/api/assets/asset-song-b')
    expect(player.loadedVideo).toBeNull()

    // Starting a normal non-video queue resets videoMode and plays the downloaded local copy.
    player.setVideoMode(true)
    expect(player.activeAudio()?.getAttribute('src')).toBe(`/api/music/youtube/${matchB.videoId}/stream`)
    player.playYouTube([songB, songA], 0)
    expect(player.videoMode).toBe(false)
    expect(player.activeAudio()?.getAttribute('src')).toBe('/api/assets/asset-song-b')
    expect(player.loadedVideo).toBeNull()

    // Going offline while in videoMode falls back to the downloaded local copy with no video shown.
    player.playYouTube([songA, songB], 0)
    player.setVideoMode(true)
    online = false
    player.advance(1)
    expect(player.activeAudio()?.getAttribute('src')).toBe('/api/assets/asset-song-b')
    expect(player.loadedVideo).toBeNull()
  })

  it('keeps audio and video in sync on early vs late video resolution for a downloaded song', async () => {
    const player = await initPlayer()
    markDownloaded(songB, 'asset-song-b')
    markDownloaded(songC, 'asset-song-c')
    player.videoMatches[songA.videoId] = matchA

    let resolveB!: (result: MusicVideoResult) => void
    let resolveC!: (result: MusicVideoResult) => void
    fetchMock.mockImplementation((url: string, opts?: { body?: { song?: YouTubeSong } }) => {
      if (url === '/api/music/video/resolve') {
        const id = opts?.body?.song?.videoId
        if (id === songB.videoId) return new Promise<MusicVideoResult>(r => { resolveB = r })
        if (id === songC.videoId) return new Promise<MusicVideoResult>(r => { resolveC = r })
      }
      return Promise.resolve({ maintenance: false })
    })

    player.playYouTube([songA, songB, songC], 0)
    player.setVideoMode(true)

    // Advance to songB before resolveB finishes: starts on local copy, then switches cleanly when resolved < 5s.
    player.advance(1)
    expect(player.activeAudio()?.getAttribute('src')).toBe('/api/assets/asset-song-b')
    expect(player.loadedVideo).toBeNull()

    player.position = 2
    resolveB(matchB)
    await Promise.resolve()
    await Promise.resolve()

    expect(player.activeAudio()?.getAttribute('src')).toBe(`/api/music/youtube/${matchB.videoId}/stream`)
    expect(player.loadedVideo).toEqual(matchB)

    // Advance to songC before resolveC finishes: if resolve arrives >= 5s, neither audio nor video switches.
    player.advance(1)
    expect(player.activeAudio()?.getAttribute('src')).toBe('/api/assets/asset-song-c')
    expect(player.loadedVideo).toBeNull()

    player.position = 6
    resolveC(matchC)
    await Promise.resolve()
    await Promise.resolve()

    expect(player.activeAudio()?.getAttribute('src')).toBe('/api/assets/asset-song-c')
    expect(player.loadedVideo).toBeNull()
  })

  it('falls back to the downloaded local copy when the counterpart clip fails permanently', async () => {
    const player = await initPlayer()
    markDownloaded(songB, 'asset-song-b')
    player.videoMatches[songA.videoId] = matchA
    player.videoMatches[songB.videoId] = matchB

    player.playYouTube([songA, songB], 0)
    player.setVideoMode(true)
    player.advance(1)
    expect(player.activeAudio()?.getAttribute('src')).toBe(`/api/music/youtube/${matchB.videoId}/stream`)
    expect(player.loadedVideo).toEqual(matchB)

    player.markVideoFailed(matchB.videoId!)
    expect(player.activeAudio()?.getAttribute('src')).toBe('/api/assets/asset-song-b')
    expect(player.loadedVideo).toBeNull()
  })
})

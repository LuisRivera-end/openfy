import { getCurrentScope, onScopeDispose, ref, watch, type Ref } from 'vue'
import { assetUrl, streamingAssetUrl } from '../../shared/utils/media'
import { youtubeStreamUrl } from '../../shared/utils/playback'
import { useDownloadsStore } from '../stores/downloads'
import { useLibraryStore } from '../stores/library'
import { usePlayerStore } from '../stores/player'
import { useMeteredNetwork } from './useMeteredNetwork'

const MUTED_STORAGE_KEY = 'openfy-recap-muted'
const FADE_OUT_MS = 400
const FADE_IN_MS = 600
const RESUME_FADE_MS = 200
const SNIPPET_MS = 20_000
const SNIPPET_OFFSET_RATIO = 0.35
const PRIMED_GESTURE_TTL_MS = 15_000

type SessionNavigator = Navigator & { audioSession?: { type: string } }
type WebkitWindow = typeof globalThis & { webkitAudioContext?: typeof AudioContext }
type PlaybackStatus = 'idle' | 'pending' | 'playing' | 'failed'

export interface RecapAudioController {
  muted: Ref<boolean>
  started: Ref<boolean>
  start: () => void
  audioUrl: (key: string) => string | null
  play: (trackKey: string | null, durationMs?: number, cue?: number, positionMs?: number) => Promise<void>
  pause: () => void
  resume: () => void
  stop: () => Promise<void>
  toggleMute: () => void
}

interface PrimedAudioContext {
  audio: HTMLAudioElement
  audioCtx: AudioContext | null
  gainNode: GainNode | null
  sourceNode: MediaElementAudioSourceNode | null
  gestureAt: number
}

let primedContext: PrimedAudioContext | null = null

function readMutedStorage(): boolean {
  if (typeof localStorage === 'undefined') return false
  try {
    const raw = localStorage.getItem(MUTED_STORAGE_KEY)
    return raw === 'true' || raw === '1'
  } catch {
    return false
  }
}

function writeMutedStorage(value: boolean): void {
  if (typeof localStorage === 'undefined') return
  try {
    localStorage.setItem(MUTED_STORAGE_KEY, value ? 'true' : 'false')
  } catch { /* Storage can be unavailable in private mode. */ }
}

function configureAudioSession(): void {
  if (typeof navigator === 'undefined') return
  const sessionNavigator = navigator as SessionNavigator
  if (!sessionNavigator.audioSession) return
  try {
    sessionNavigator.audioSession.type = 'playback'
  } catch { /* Experimental API. */ }
}

function getAudioContextConstructor(): typeof AudioContext | undefined {
  if (typeof AudioContext !== 'undefined') return AudioContext
  if (typeof globalThis !== 'undefined') return (globalThis as WebkitWindow).webkitAudioContext
  return undefined
}

function clamp01(value: number): number {
  return Math.max(0, Math.min(1, value))
}

function isAbortError(err: unknown): boolean {
  return typeof err === 'object' && err !== null && (err as { name?: string }).name === 'AbortError'
}

function createAudioElement(isMuted: boolean): HTMLAudioElement | null {
  if (typeof Audio === 'undefined') return null
  try {
    const el = new Audio()
    el.crossOrigin = 'anonymous'
    el.preload = 'metadata'
    el.muted = isMuted
    el.setAttribute?.('playsinline', '')
    return el
  } catch {
    return null
  }
}

function unlockContextBuffer(ctx: AudioContext | null): void {
  if (!ctx || typeof ctx.createBuffer !== 'function' || typeof ctx.createBufferSource !== 'function') return
  try {
    const buffer = ctx.createBuffer(1, 1, 22050)
    const source = ctx.createBufferSource()
    source.buffer = buffer
    source.connect(ctx.destination)
    source.start(0)
  } catch { /* Silent unlock is best-effort. */ }
}

function disposePrimedContext(): void {
  const stale = primedContext
  primedContext = null
  if (!stale) return
  try { stale.audio.pause?.() } catch {}
  try {
    stale.audio.removeAttribute?.('src')
    stale.audio.src = ''
  } catch {}
  try { stale.sourceNode?.disconnect?.() } catch {}
  try { stale.gainNode?.disconnect?.() } catch {}
  try {
    if (stale.audioCtx && typeof stale.audioCtx.close === 'function') {
      Promise.resolve(stale.audioCtx.close()).catch(() => {})
    }
  } catch {}
}

/**
 * Synchronously unlocks an HTMLAudioElement + AudioContext inside a user gesture
 * (such as clicking the home card or recap list row before route navigation completes)
 * so iOS Safari keeps autoplay permission when the story modal mounts.
 */
export function primeRecapAudio(): void {
  configureAudioSession()
  if (primedContext && Date.now() - primedContext.gestureAt < PRIMED_GESTURE_TTL_MS) {
    primedContext.gestureAt = Date.now()
    if (primedContext.audioCtx?.state === 'suspended') {
      try { Promise.resolve(primedContext.audioCtx.resume()).catch(() => {}) } catch {}
    }
    unlockContextBuffer(primedContext.audioCtx)
    try { primedContext.audio.load?.() } catch {}
    return
  }
  disposePrimedContext()
  const el = createAudioElement(readMutedStorage())
  if (!el) return

  let audioCtx: AudioContext | null = null
  let gainNode: GainNode | null = null
  let sourceNode: MediaElementAudioSourceNode | null = null
  const AudioCtx = getAudioContextConstructor()
  if (AudioCtx) {
    try {
      const ctx = new AudioCtx()
      const gain = ctx.createGain()
      const source = ctx.createMediaElementSource(el)
      gain.gain.value = 0
      source.connect(gain)
      gain.connect(ctx.destination)
      el.volume = 1
      audioCtx = ctx
      gainNode = gain
      sourceNode = source
      if (ctx.state === 'suspended') {
        Promise.resolve(ctx.resume()).catch(() => {})
      }
      unlockContextBuffer(ctx)
    } catch {
      audioCtx = null
      gainNode = null
      sourceNode = null
    }
  }
  try { el.load?.() } catch {}
  primedContext = {
    audio: el,
    audioCtx,
    gainNode,
    sourceNode,
    gestureAt: Date.now(),
  }
}

export function hasPrimedRecapAudio(): boolean {
  if (!primedContext) return false
  if (Date.now() - primedContext.gestureAt >= PRIMED_GESTURE_TTL_MS) {
    disposePrimedContext()
    return false
  }
  return true
}

export function clearPrimedRecapAudio(): void {
  disposePrimedContext()
}

/**
 * Dedicated audio engine for «Tu resumen» story previews.
 * Uses a standalone HTMLAudioElement with Web Audio GainNode fades (or rAF volume fallback),
 * never touches the main player decks, and never reports playback to telemetry.
 */
export function useRecapAudio(): RecapAudioController {
  const player = usePlayerStore()
  const library = useLibraryStore()
  const downloads = useDownloadsStore()
  const metered = useMeteredNetwork()

  const muted = ref(readMutedStorage())
  const started = ref(false)

  let audio: HTMLAudioElement | null = null
  let audioCtx: AudioContext | null = null
  let gainNode: GainNode | null = null
  let sourceNode: MediaElementAudioSourceNode | null = null

  let pausedMainPlayer = false
  let currentTrackKey: string | null = null
  let status: PlaybackStatus = 'idle'
  let snippetStarted = false
  let isHoldPaused = false
  let currentGain = 0
  let lastRequestedDurationMs = 0
  let ratio = SNIPPET_OFFSET_RATIO
  let position = 0

  let playToken = 0
  let sessionToken = 0
  let activeFadeCancel: (() => void) | null = null
  let snippetTimer: ReturnType<typeof setTimeout> | null = null
  let snippetStartedAt = 0
  let snippetRemainingMs = 0
  let detachTrackListeners: (() => void) | null = null

  function clearSnippetTimer(): void {
    if (snippetTimer !== null) {
      clearTimeout(snippetTimer)
      snippetTimer = null
    }
  }

  function clearTrackListeners(): void {
    detachTrackListeners?.()
    detachTrackListeners = null
  }

  function cancelFade(): void {
    activeFadeCancel?.()
    activeFadeCancel = null
  }

  function ensureAudio(): HTMLAudioElement | null {
    if (audio) return audio
    if (hasPrimedRecapAudio() && primedContext) {
      const adopted = primedContext
      primedContext = null
      audio = adopted.audio
      audioCtx = adopted.audioCtx
      gainNode = adopted.gainNode
      sourceNode = adopted.sourceNode
      audio.muted = muted.value
      return audio
    }
    const el = createAudioElement(muted.value)
    if (!el) return null
    audio = el
    return el
  }

  function ensureAudioGraph(el: HTMLAudioElement): void {
    if (audioCtx && gainNode) {
      if (audioCtx.state === 'suspended') {
        try { Promise.resolve(audioCtx.resume()).catch(() => {}) } catch {}
      }
      return
    }
    const AudioCtx = getAudioContextConstructor()
    if (!AudioCtx) return
    try {
      const ctx = new AudioCtx()
      const gain = ctx.createGain()
      const source = ctx.createMediaElementSource(el)
      gain.gain.value = currentGain
      source.connect(gain)
      gain.connect(ctx.destination)
      el.volume = 1
      audioCtx = ctx
      gainNode = gain
      sourceNode = source
      if (ctx.state === 'suspended') {
        Promise.resolve(ctx.resume()).catch(() => {})
      }
    } catch {
      audioCtx = null
      gainNode = null
      sourceNode = null
    }
  }

  function setImmediateGain(target: number): void {
    const clamped = clamp01(target)
    cancelFade()
    currentGain = clamped
    if (gainNode && audioCtx) {
      try {
        gainNode.gain.cancelScheduledValues(0)
        gainNode.gain.value = clamped
      } catch {}
      return
    }
    if (audio) {
      try { audio.volume = clamped } catch {}
    }
  }

  function fadeTo(target: number, durationMs: number): Promise<void> {
    const clamped = clamp01(target)
    cancelFade()

    if (gainNode && audioCtx) {
      const from = Number.isFinite(gainNode.gain.value) ? clamp01(gainNode.gain.value) : currentGain
      if (durationMs <= 0 || Math.abs(clamped - from) < 0.001) {
        setImmediateGain(clamped)
        return Promise.resolve()
      }
      currentGain = clamped
      try {
        const param = gainNode.gain
        const now = audioCtx.currentTime
        if (typeof param.cancelAndHoldAtTime === 'function') {
          try { param.cancelAndHoldAtTime(now) } catch { param.cancelScheduledValues(0) }
        } else {
          param.cancelScheduledValues(0)
        }
        param.setValueAtTime(from, now)
        param.linearRampToValueAtTime(clamped, now + durationMs / 1000)
      } catch {
        setImmediateGain(clamped)
        return Promise.resolve()
      }
      return new Promise<void>(resolve => {
        const timer = setTimeout(() => {
          activeFadeCancel = null
          resolve()
        }, durationMs)
        activeFadeCancel = () => {
          clearTimeout(timer)
          activeFadeCancel = null
          resolve()
        }
      })
    }

    const el = audio
    if (!el) {
      currentGain = clamped
      return Promise.resolve()
    }
    const from = Number.isFinite(el.volume) ? clamp01(el.volume) : currentGain
    if (durationMs <= 0 || Math.abs(clamped - from) < 0.001) {
      setImmediateGain(clamped)
      return Promise.resolve()
    }

    return new Promise<void>(resolve => {
      const nowMs = () => (typeof performance !== 'undefined' && typeof performance.now === 'function' ? performance.now() : Date.now())
      const startedAt = nowMs()
      let rafId: number | null = null
      let timeoutId: ReturnType<typeof setTimeout> | null = null
      let settled = false

      const finish = (applyTarget: boolean) => {
        if (settled) return
        settled = true
        if (rafId !== null && typeof cancelAnimationFrame === 'function') cancelAnimationFrame(rafId)
        if (timeoutId !== null) clearTimeout(timeoutId)
        activeFadeCancel = null
        if (applyTarget) {
          currentGain = clamped
          try { el.volume = clamped } catch {}
        }
        resolve()
      }

      activeFadeCancel = () => finish(false)

      const tick = () => {
        if (settled) return
        const progress = clamp01((nowMs() - startedAt) / durationMs)
        const value = from + (clamped - from) * progress
        currentGain = value
        try { el.volume = clamp01(value) } catch {}
        if (progress >= 1) {
          finish(true)
        } else if (typeof requestAnimationFrame === 'function') {
          rafId = requestAnimationFrame(tick)
        } else {
          timeoutId = setTimeout(tick, 16)
        }
      }

      if (typeof requestAnimationFrame === 'function') {
        rafId = requestAnimationFrame(tick)
      } else {
        timeoutId = setTimeout(tick, 16)
      }
    })
  }

  function resolveAssetUrl(assetId: string): string {
    const records = downloads?.records ?? {}
    const downloaded = Object.values(records).some(
      record => record?.state === 'ready' && record.assetId === assetId,
    )
    return downloaded ? assetUrl(assetId) : streamingAssetUrl(assetId)
  }

  function resolveTrackUrl(trackKey: string): string | null {
    try {
      if (!trackKey) return null
      const records = downloads?.records ?? {}

      if (trackKey.startsWith('youtube:')) {
        const videoId = trackKey.slice('youtube:'.length)
        if (!videoId) return null

        const record = records[trackKey]
        if (record?.state === 'ready' && record.assetId) return assetUrl(record.assetId)
        if (record?.state === 'error' && record.assetId) return null

        const saved = library?.youtubeSongMap?.get?.(videoId)
        if (saved?.localAudio?.asset?.id && library?.connected !== false) {
          return resolveAssetUrl(saved.localAudio.asset.id)
        }

        if (library?.connected === false) return null
        if (typeof navigator !== 'undefined' && navigator.onLine === false) return null
        return youtubeStreamUrl(videoId)
      }

      const track = library?.trackMap?.get?.(trackKey)
      if (!track) return null

      const record = records[track.id]
      if (record?.state === 'ready' && record.assetId) return assetUrl(record.assetId)
      if (library?.connected === false) return null

      const isPhone = typeof navigator !== 'undefined' && /iPhone|iPad|iPod/i.test(navigator.userAgent || '')
      const canPlayOriginal = Boolean(
        track.format === 'FLAC'
        && !isPhone
        && track.original?.mime
        && audio?.canPlayType?.(track.original.mime),
      )
      const assetId = canPlayOriginal ? track.original.id : track.mobile?.id ?? null
      if (!assetId) return null

      return resolveAssetUrl(assetId)
    } catch {
      return null
    }
  }

  function applyStartOffset(el: HTMLAudioElement): boolean {
    try {
      const dur = el.duration
      if (typeof dur === 'number' && Number.isFinite(dur) && dur > 0) {
        el.currentTime = Math.min(Math.max(0, dur - lastRequestedDurationMs / 1000), dur * ratio) + position
        return true
      }
    } catch { /* Seek is ignored until metadata is ready. */ }
    return false
  }

  function clearAudioSource(el: HTMLAudioElement): void {
    clearTrackListeners()
    try { el.pause?.() } catch {}
    try {
      el.removeAttribute?.('src')
      el.src = ''
      el.load?.()
    } catch {}
  }

  function releaseAudio(): void {
    clearSnippetTimer()
    cancelFade()
    const el = audio
    audio = null
    if (el) clearAudioSource(el)
    try { sourceNode?.disconnect?.() } catch {}
    try { gainNode?.disconnect?.() } catch {}
    try {
      if (audioCtx && typeof audioCtx.close === 'function') {
        Promise.resolve(audioCtx.close()).catch(() => {})
      }
    } catch {}
    sourceNode = null
    gainNode = null
    audioCtx = null
    currentGain = 0
    status = 'idle'
    snippetStarted = false
    isHoldPaused = false
    snippetRemainingMs = 0
    lastRequestedDurationMs = 0
  }

  function resumeMainPlayerIfNeeded(): void {
    if (!pausedMainPlayer) return
    pausedMainPlayer = false
    try {
      if (!player.playing) player.toggle()
    } catch {}
  }

  function scheduleSnippetStop(token: number, delayMs: number): void {
    clearSnippetTimer()
    if (delayMs <= 0) return
    snippetStartedAt = Date.now()
    snippetRemainingMs = delayMs
    snippetTimer = setTimeout(() => {
      snippetTimer = null
      if (token !== playToken || isHoldPaused || status !== 'playing') return
      snippetRemainingMs = 0
      void fadeTo(0, FADE_OUT_MS).then(() => {
        if (token !== playToken) return
        try { audio?.pause?.() } catch {}
        status = 'idle'
      })
    }, delayMs)
  }

  function attachTrackListeners(el: HTMLAudioElement, token: number): void {
    clearTrackListeners()
    const canSeekNow = typeof el.readyState !== 'number' || el.readyState >= 1
    let seekApplied = canSeekNow ? applyStartOffset(el) : false

    const onMetadata = () => {
      if (token !== playToken || seekApplied) return
      if (applyStartOffset(el)) {
        seekApplied = true
        el.removeEventListener?.('loadedmetadata', onMetadata)
        el.removeEventListener?.('durationchange', onMetadata)
      }
    }

    const onPlaying = () => {
      if (token !== playToken || isHoldPaused) return
      status = 'playing'
      if (!pausedMainPlayer && player.playing) {
        pausedMainPlayer = true
        try { player.toggle() } catch {}
      }
      const fadeMs = snippetStarted ? RESUME_FADE_MS : FADE_IN_MS
      snippetStarted = true
      if (!muted.value) {
        void fadeTo(1, fadeMs)
      }
      if (snippetRemainingMs > 0 && snippetTimer === null) {
        scheduleSnippetStop(token, snippetRemainingMs)
      }
    }

    const onEnded = () => {
      if (token !== playToken) return
      clearSnippetTimer()
      status = 'idle'
      snippetRemainingMs = 0
    }

    const onError = () => {
      if (token !== playToken) return
      clearSnippetTimer()
      status = 'failed'
    }

    if (!seekApplied) {
      el.addEventListener?.('loadedmetadata', onMetadata)
      el.addEventListener?.('durationchange', onMetadata)
    }
    el.addEventListener?.('playing', onPlaying)
    el.addEventListener?.('ended', onEnded)
    el.addEventListener?.('error', onError)

    detachTrackListeners = () => {
      el.removeEventListener?.('loadedmetadata', onMetadata)
      el.removeEventListener?.('durationchange', onMetadata)
      el.removeEventListener?.('playing', onPlaying)
      el.removeEventListener?.('ended', onEnded)
      el.removeEventListener?.('error', onError)
    }
  }

  function attemptPlay(el: HTMLAudioElement, token: number): void {
    try {
      const result = el.play?.()
      if (result && typeof result.catch === 'function') {
        result.catch((err: unknown) => {
          if (token !== playToken || isAbortError(err)) return
          clearSnippetTimer()
          status = 'failed'
        })
      }
    } catch (err: unknown) {
      if (token !== playToken || isAbortError(err)) return
      clearSnippetTimer()
      status = 'failed'
    }
  }

  function startTrackPlayback(trackKey: string, token: number): void {
    const el = ensureAudio()
    if (!el) return
    ensureAudioGraph(el)

    const url = resolveTrackUrl(trackKey)
    if (!url) {
      clearAudioSource(el)
      status = 'idle'
      return
    }

    setImmediateGain(0)
    el.muted = muted.value
    snippetStarted = false
    status = 'pending'
    try {
      el.src = url
      el.load?.()
    } catch {
      status = 'failed'
      return
    }
    attachTrackListeners(el, token)
    attemptPlay(el, token)
  }

  function start(): void {
    sessionToken++
    playToken++
    started.value = true
    configureAudioSession()
    const el = ensureAudio()
    if (!el) return
    ensureAudioGraph(el)
    unlockContextBuffer(audioCtx)
    try { el.load?.() } catch {}
  }

  async function play(trackKey: string | null, durationMs?: number, cue?: number, positionMs = 0): Promise<void> {
    const restart = cue !== undefined
    ratio = (cue ?? 350) / 1000
    position = positionMs / 1000
    if (!restart && trackKey !== null && trackKey === currentTrackKey && (status === 'pending' || status === 'playing')) {
      if (durationMs !== undefined) {
        lastRequestedDurationMs = Math.max(lastRequestedDurationMs, durationMs)
        if (status === 'pending') {
          snippetRemainingMs = Math.max(snippetRemainingMs, SNIPPET_MS, durationMs)
        } else if (snippetTimer !== null) {
          const elapsed = Math.max(0, Date.now() - snippetStartedAt)
          const currentRem = Math.max(0, snippetRemainingMs - elapsed)
          const needed = Math.max(currentRem, durationMs)
          if (needed > currentRem) {
            if (isHoldPaused) snippetRemainingMs = needed
            else scheduleSnippetStop(playToken, needed)
          }
        } else if (isHoldPaused) {
          snippetRemainingMs = Math.max(snippetRemainingMs, durationMs)
        }
      }
      return
    }

    if (trackKey === null && currentTrackKey === null && status === 'idle') return

    const token = ++playToken
    const wasPlaying = Boolean(audio && status === 'playing' && !isHoldPaused)
    currentTrackKey = trackKey
    isHoldPaused = false
    clearSnippetTimer()
    lastRequestedDurationMs = durationMs ?? 0
    snippetRemainingMs = trackKey ? Math.max(SNIPPET_MS, durationMs ?? 0) : 0

    if (wasPlaying) {
      await fadeTo(0, FADE_OUT_MS)
      if (token !== playToken) return
      if (audio) clearAudioSource(audio)
      status = 'idle'
    } else if (audio && status !== 'idle') {
      clearAudioSource(audio)
      status = 'idle'
    }

    if (trackKey === null || !started.value || muted.value || metered.value) {
      return
    }

    startTrackPlayback(trackKey, token)
  }

  function pause(): void {
    if (isHoldPaused || currentTrackKey === null || status === 'idle') return
    isHoldPaused = true
    if (snippetTimer !== null) {
      const elapsed = Math.max(0, Date.now() - snippetStartedAt)
      snippetRemainingMs = Math.max(0, snippetRemainingMs - elapsed)
      clearSnippetTimer()
    }
    cancelFade()
    setImmediateGain(0)
    try { audio?.pause?.() } catch {}
  }

  function resume(): void {
    if (!isHoldPaused) return
    isHoldPaused = false
    if (!started.value || muted.value || metered.value || currentTrackKey === null) return

    if (status === 'failed' || !audio || !audio.src) {
      if (snippetRemainingMs <= 0) {
        snippetRemainingMs = Math.max(SNIPPET_MS, lastRequestedDurationMs)
      }
      startTrackPlayback(currentTrackKey, ++playToken)
      return
    }

    if ((status !== 'pending' && status !== 'playing') || snippetRemainingMs <= 0) return
    audio.muted = muted.value
    attemptPlay(audio, playToken)
  }

  async function stop(): Promise<void> {
    const activeSession = sessionToken
    const token = ++playToken
    const wasPlaying = Boolean(audio && status === 'playing' && !isHoldPaused)
    currentTrackKey = null
    started.value = false
    clearSnippetTimer()

    if (wasPlaying) {
      await fadeTo(0, FADE_OUT_MS)
      if (activeSession !== sessionToken || token !== playToken) return
    }

    releaseAudio()
    resumeMainPlayerIfNeeded()
  }

  function toggleMute(): void {
    muted.value = !muted.value
    writeMutedStorage(muted.value)
    if (audio) audio.muted = muted.value

    if (muted.value) {
      clearSnippetTimer()
      cancelFade()
      setImmediateGain(0)
      if (audio) clearAudioSource(audio)
      status = 'idle'
      return
    }

    if (!started.value || metered.value || currentTrackKey === null || isHoldPaused) return
    if (status === 'idle' || status === 'failed') {
      if (snippetRemainingMs <= 0) {
        snippetRemainingMs = Math.max(SNIPPET_MS, lastRequestedDurationMs)
      }
      startTrackPlayback(currentTrackKey, ++playToken)
    } else if (status === 'playing') {
      void fadeTo(1, RESUME_FADE_MS)
    }
  }

  // N1: Clear pausedMainPlayer if the user manually resumes the main player while stories are open.
  watch(() => player.playing, (isPlaying) => {
    if (isPlaying && pausedMainPlayer) {
      pausedMainPlayer = false
    }
  }, { flush: 'sync' })

  // N2: Drop active audio loading/playback if the connection switches to metered.
  watch(metered, (isMetered) => {
    if (!isMetered) return
    playToken++
    clearSnippetTimer()
    cancelFade()
    setImmediateGain(0)
    if (audio) clearAudioSource(audio)
    status = 'idle'
  })

  if (getCurrentScope()) {
    onScopeDispose(() => {
      void stop()
    })
  }

  return {
    muted,
    started,
    start,
    audioUrl: key => metered.value && !downloads.records?.[key]?.assetId ? null : resolveTrackUrl(key),
    play,
    pause,
    resume,
    stop,
    toggleMute,
  }
}

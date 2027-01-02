import { playbackRetry } from '../../shared/utils/alerts'
import { defineStore } from 'pinia'
import { recordBrowserEvent } from '../lib/diagnostics-log'
import {
  ambientAnalysis,
  audioClockTime,
  cancelMixTransition,
  cancelPreparedMixGraph,
  clampMixElapsed,
  compensateTransitionLatency,
  computeBeatmatchRate,
  connectAudioDecks,
  deckLevel,
  finishMixTransition,
  mixElapsedSec,
  prepareMixGraph,
  scheduleMixTransition,
  setActiveAudioDeck,
  setDeckNormalizationGain,
  setMixVolume,
  shortenMixTransition,
  type AudioDeckId,
} from '../lib/audio-graph'
import { normalizationGain, youtubeLoudnessToLufs } from '../../shared/utils/loudness'
import { parseLoudness, rememberLoudness, serializeLoudness } from '../../shared/utils/loudness-cache'
import {
  ALIGN_GIVE_UP_SECONDS,
  ENDING_SAMPLE_MS,
  EndingWatch,
  alignmentRate,
  computeTransitionPlan,
  equalPowerGains,
  mixLogText,
  nextShuffleMode,
  normalizeShuffleMode,
  shouldAnalyzeStream,
  watchedEndingPlan,
  type TransitionPlan,
  type TransitionPlanOptions,
  type TransitionTrackInput,
} from '../../shared/utils/mix-analysis'
import { identifyQueue, restoreQueue, reorderPending, orderPending, mixNextRound, repeatShuffleRecoveryMatches } from '../../shared/utils/queue'
import { localDatabase, readLocal, writeLocal } from '../lib/local'
import { assetUrl, streamingAssetUrl } from '../../shared/utils/media'
import { artworkUrl, localArtwork } from '../../shared/utils/artwork'
import { QueueRecovery, RECOVERY_CONFIRM_MS, RECOVERY_RETRY_DELAYS_MS, RECOVERY_SKIP_DELAY_MS, classifyPlaybackFailure, type PlaybackFailure, type RecoveryNotice } from '../../shared/utils/queue-recovery'
import { realLength } from '../../shared/utils/song-length'
import { SLEEP_FADE_MS, SLEEP_TIMER_MINUTES, formatSleepRemaining, sleepFadeGain, type SleepTimerState } from '../../shared/utils/sleep-timer'
import { translate } from '../../shared/utils/locale'
import { describePlayback, playbackKey, youtubeStreamUrl } from '../../shared/utils/playback'
import type { MusicVideoResult, NowPlaying, PlaybackEntry, PlaybackEvent, PlaybackSnapshot, PlaybackSnapshotV2, PlaybackSnapshotV3, ShuffleMode, TrackMixAnalysis, YouTubeSong } from '../../shared/types/music'
import { isSelfVideoType, mapPosition, shouldLateSwitch, usableVideoMatch, videoAccess, VIDEO_RETRIES, type VideoNetwork } from '../../shared/utils/music-video'
import type { ListeningContext } from '../../shared/types/telemetry'
import { isThemeId, isThemeMode } from '../../shared/utils/themes'
import { migrateThemeId, normalizeThemeColors } from '../../shared/utils/theme-colors'

export interface MixSceneSignal {
  generation: number            // increments on every mix start
  durationSec: number           // finalPlan.durationSec as scheduled
  mode: 'automix' | 'crossfade' // effects.transitionMode at start
  planKind: TransitionPlan['kind']
  outgoing: NowPlaying
  incoming: NowPlaying
  startedAtMs: number           // performance.now() at start (fallback clock)
}

/** Computes clamped elapsed seconds for an active mix scene, preferring the Web Audio clock over `performance.now()`. */
export function resolveMixSceneElapsedSec(
  scene: Pick<MixSceneSignal, 'durationSec' | 'startedAtMs'> | null,
  audioElapsedSec: number | null,
  nowMs: number,
): number {
  if (!scene || !Number.isFinite(scene.durationSec) || scene.durationSec <= 0) return 0
  const raw = audioElapsedSec !== null ? audioElapsedSec : (nowMs - scene.startedAtMs) / 1000
  return clampMixElapsed(raw, scene.durationSec)
}

/** Catalog lengths are whole seconds; the margin keeps the real tail audible (as on iPhone). */
const DOUBLED_LENGTH_END_MARGIN_SEC = 1.5

export const usePlayerStore = defineStore('player', () => {
  const appearance = useAppearanceStore()
  const library = useLibraryStore()
  const downloads = useDownloadsStore()
  const telemetry = useTelemetryStore()
  const effects = useAudioEffectsStore()
  const localeStore = useLocaleStore()
  const t = (key: string, params?: Record<string, string | number>) => translate(localeStore.resolvedLocale, key, params)
  const queue = ref<PlaybackEntry[]>([])
  // Distinguish a user command from automatic advances, without observing playback time.
  const manualControl = ref(0)
  const index = ref(0)
  const position = ref(0)
  const duration = ref(0)
  const playing = ref(false)
  const buffering = ref(false)
  const repeat = ref<PlaybackSnapshot['repeat']>('off')
  /** Where "Add to queue" inserts: after the current track (
ext) or at the end of the queue. Per device. */
  const queuePosition = ref<'end' | 'next'>('end')
  const manualQueueIds = new Set<string>()
  if (import.meta.client) { try { if (localStorage.getItem('openfy-queue-position') === 'next') queuePosition.value = 'next' } catch {} }
  function setQueuePosition(value: 'end' | 'next') { queuePosition.value = value; try { localStorage.setItem('openfy-queue-position', value) } catch {} }
  const shuffleMode = ref<ShuffleMode>('off')
  const shuffle = computed(() => shuffleMode.value !== 'off')
  const volume = ref(0.75)
  const error = ref('')
  const localAudioUnavailable = () => t('alerts.reasons.damagedCopy')
  const expanded = ref(false)
  const queueOpen = ref(false)
  const events = ref<PlaybackEvent[]>([])
  const youtubeDurations = ref<Record<string, number>>({})
  /**
   * Music videos (session only). In video mode a YouTube song plays its matched clip's own audio
   * on the active deck (another edit can be longer), and MusicVideo.vue shows the muted picture
   * in step with it. The queue, context and listening stay with the original song.
   */
  const videoMode = ref(false)
  const videoMatches = ref<Record<string, MusicVideoResult>>({})
  const loadedVideo = ref<MusicVideoResult | null>(null)
  /** Browsers without the Network Information API never report a metered link, so video plays without asking there. */
  const videoNetwork = ref<VideoNetwork>('unmetered'), videoConsent = ref(false)
  const videoAccessState = computed(() => videoAccess(videoNetwork.value, videoConsent.value))
  const videoStart = ref<'loading' | 'ready' | null>(null)
  let videoStartTimer: ReturnType<typeof setTimeout> | undefined
  /** Video player captions (the synced lyrics line over the clip), off by default and kept for the session. */
  const videoCaptions = ref(false)
  /** Songs whose music video is being resolved, so the video player can wait for the answer instead of flashing the song layout. */
  const videoResolving = ref<Set<string>>(new Set())
  const videoRequests = new Map<string, Promise<MusicVideoResult | null>>()
  const VIDEO_MISS_TTL_MS = 300_000
  const VIDEO_MISS_RETENTION_MS = 3_600_000
  const VIDEO_QUEUE_CONCURRENCY = 2
  const videoMisses = ref<Record<string, number>>({})
  const queuedVideoResolutions: YouTubeSong[] = []
  const queuedVideoIds = new Set<string>()
  let activeQueueResolutions = 0
  /** Clips that failed for good this session (not persisted): their matches count as no match. */
  const failedVideoIds = ref<Set<string>>(new Set())
  const currentEntry = computed(() => queue.value[index.value])
  const current = computed(() => describeEntry(currentEntry.value))
  const queueTracks = computed(() => queue.value.map(describeEntry))
  const upcoming = computed(() => queue.value.slice(index.value + 1).map((entry, i) => ({ entry, track: describeEntry(entry), index: index.value + 1 + i })))

  /** Cues of streaming songs, analyzed in memory by the server; used by transitions only, so an answer never reorders a shuffled queue. */
  const streamMix = new Map<string, TrackMixAnalysis | null>()
  let streamMixRequest: { id: string; controller: AbortController } | null = null
  /** One analysis at a time: the current song first, because its ending is needed sooner, then the next one. */
  function analyzeStreams(...entries: PlaybackEntry[]) {
    const allowed = shouldAnalyzeStream({
      mode: effects.transitionMode, smartDuration: effects.smartDuration, online: library.connected && navigator.onLine,
      // The PC fetches the audio: this device spends no mobile data.
      network: 'unmetered', allowMetered: false,
    })
    const ids = allowed ? entries.flatMap(entry => entry.source === 'youtube' ? [entry.song.videoId] : []) : []
    if (streamMixRequest) {
      if (ids.includes(streamMixRequest.id)) return
      streamMixRequest.controller.abort()
      streamMixRequest = null
    }
    const wanted = ids.find(id => !streamMix.has(id))
    if (!wanted) return
    const request = streamMixRequest = { id: wanted, controller: new AbortController() }
    void $fetch<{ analysis: TrackMixAnalysis | null }>(`/api/music/youtube/${encodeURIComponent(wanted)}/mix-analysis`, { signal: request.controller.signal, retry: 0 })
      // A failure is not retried during this session, like the other clients.
      .then(reply => reply.analysis, () => null)
      .then(analysis => {
        if (request.controller.signal.aborted) return
        streamMix.set(wanted, analysis)
        streamMixRequest = null
        void maybePreloadOrTransition()
      })
  }

  function mixAnalysisFor(entry?: PlaybackEntry): TrackMixAnalysis | null | undefined {
    return entry?.source === 'local' ? library.trackMap.get(entry.trackId)?.mixAnalysis : undefined
  }

  const nextShuffleRound = computed(() =>
    shuffle.value && repeat.value === 'all' && queue.value.length > 1
      ? mixNextRound(queue.value, shuffleMode.value === 'smart' ? 'smart' : 'shuffle', mixAnalysisFor)
      : undefined,
  )
  /** What repeat-all plays after the current round: the same reshuffled round transport will adopt, or the queue again in order. */
  const nextRound = computed(() =>
    repeat.value !== 'all' || !queue.value.length
      ? []
      : (nextShuffleRound.value ?? queue.value).map((entry, i) => ({ entry, track: describeEntry(entry), index: i })),
  )
  /** Plays a song of the next round, adopting that round as the queue first. */
  function jumpToNextRound(i: number) {
    const round = nextShuffleRound.value
    if (repeat.value !== 'all' || i < 0 || i >= (round ?? queue.value).length) return
    if (round) queue.value = round
    jump(i)
  }
  const automaticStart = computed(() => repeat.value === 'one' ? index.value : index.value + 1)
  function* playbackCandidates(start: number) {
    const entries = queue.value
    for (let i = start; i < entries.length; i++) yield { entry: entries[i]!, index: i, nextRound: undefined }
    if (repeat.value !== 'all') return
    // After a reshuffle, scan the full new round so offline tracks cannot hide a playable one.
    const nextRound = nextShuffleRound.value
    const end = nextRound?.length ?? Math.min(start, entries.length)
    for (let i = 0; i < end; i++) yield { entry: (nextRound ?? entries)[i]!, index: i, nextRound }
  }
  const nextAutomatic = computed(() => {
    for (const { entry } of playbackCandidates(automaticStart.value)) {
      if (chooseAsset(entry)) return { entry, track: describeEntry(entry) }
    }
    return null
  })

  /** Skips restricted YouTube songs and retries the network; every user action cancels the pending step. */
  const recovery = new QueueRecovery()
  const recoveryNotice = ref<RecoveryNotice | null>(null)
  const internet = ref(true)
  let recoveryPending = false
  let recoveryGeneration = 0
  let recoveryTimer: ReturnType<typeof setTimeout> | undefined
  let confirmTimer: ReturnType<typeof setTimeout> | undefined
  function cancelRecovery() {
    recoveryGeneration++
    recoveryPending = false
    clearTimeout(recoveryTimer)
    clearTimeout(confirmTimer)
    recoveryNotice.value = null
  }
  watch(() => currentEntry.value?.queueId, () => { cancelRecovery(); recovery.changedItem() }, { flush: 'sync' })
  const reachable = computed(() => library.connected && internet.value)
  const recoveryText = computed(() => {
    const notice = recoveryNotice.value
    if (!notice) return ''
    const [title, body] = {
      skip: ['unavailableTitle', 'skipBody'], limit: ['pausedTitle', 'limitBody'], end: ['unavailableTitle', 'endBody'],
      offline: reachable.value ? ['onlineTitle', 'onlineBody'] : ['offlineTitle', 'offlineBody'],
      retry: ['retryTitle', 'retryBody'], networkStopped: ['pausedTitle', 'networkBody'],
    }[notice.action] as [string, string]
    return `${t(`recovery.${title}`)}. ${t(`recovery.${body}`, { number: notice.number })}`
  })
  /** What the playback notice shows: the recovery step in progress or the last error. */
  const message = computed(() => recoveryText.value || error.value)
  const canRetry = computed(() => !!message.value && playbackRetry(recoveryNotice.value?.action, reachable.value))
  function dismissMessage() { error.value = ''; if (!recoveryPending) recoveryNotice.value = null }

  let deckA: HTMLAudioElement | undefined
  let deckB: HTMLAudioElement | undefined
  let activeDeckKey: AudioDeckId = 'a'
  const deckElement = (key: AudioDeckId) => key === 'a' ? deckA : deckB
  const otherDeckKey = (key: AudioDeckId): AudioDeckId => key === 'a' ? 'b' : 'a'
  const activeAudio = () => deckElement(activeDeckKey)
  const standbyAudio = () => deckElement(otherDeckKey(activeDeckKey))
  function setActiveDeckElement(nextActive: AudioDeckId) {
    activeDeckKey = nextActive
    const activeEl = deckElement(nextActive)
    const standbyEl = deckElement(otherDeckKey(nextActive))
    if (activeEl) activeEl.dataset.testid = 'audio-engine'
    if (standbyEl) standbyEl.dataset.testid = 'audio-engine-standby'
  }

  let originalQueue: PlaybackEntry[] = []
  let currentAsset = ''
  let failedTracks = new Set<string>()
  let lastSaved = 0
  const activityId = crypto.randomUUID()
  let resumingUpdate = false
  const tabResumeKey = 'openfy-update-session'
  /** Saved sessions restore as songs, so a clip position is stored in the song's timeline. */
  function songTimelinePosition() {
    const entry = currentEntry.value, clip = loadedVideo.value
    if (entry?.source !== 'youtube' || clip?.kind !== 'counterpart') return position.value
    return mapPosition(position.value, clip.duration, songDuration(entry.song))
  }
  function sessionSnapshot(): PlaybackSnapshotV3 {
    return { version: 3, queue: queue.value, originalOrder: originalQueue.map(entry => entry.queueId!), index: index.value,
      position: songTimelinePosition(), repeat: repeat.value, shuffle: shuffle.value, shuffleMode: shuffleMode.value, volume: volume.value,
      ...(shuffle.value && repeat.value === 'all' && queue.value.length - index.value > repeatShuffleRecoveryMatches ? { repeatShuffleMigrated: true } : {}) }
  }
  function checkpointTab() {
    // sessionStorage belongs to this tab. Two paused tabs can have different queues.
    sessionStorage.setItem(tabResumeKey, JSON.stringify(sessionSnapshot()))
    resumingUpdate = true
  }
  function cancelTabCheckpoint() {
    resumingUpdate = false
    sessionStorage.removeItem(tabResumeKey)
  }
  let updateChallenge: string | undefined, serverMaintenance = false, preparingSession = false
  let clientId = ''
  let wantsPlayback = false
  let pendingRestorePosition = 0
  let pendingSeekPosition: number | null = null
  let seekAttempts = 0
  let startedCurrent = false
  let selectionGeneration = 0

  // Double-deck preload & transition state
  let preparedEntry: PlaybackEntry | null = null
  let preparedKey: string | null = null
  let preparedQueueId: string | null = null
  let preparedIndex = -1
  let preparedStartsNewRound = false
  let preparedRoundSnapshot: PlaybackEntry[] | undefined
  let preparedPlan: TransitionPlan | null = null
  let preparedAsset = ''
  let preparedReady = false
  let preparedSeekPending: number | null = null
  let preparedSeekAttempts = 0
  let preparedDuration = 0
  let preparedGeneration = 0
  let failedPreload: { key: string; queueId?: string; generation: number } | null = null

  const BEATMATCH_TICK_MS = 50
  const GAPLESS_TRIGGER_WINDOW_SEC = 0.05
  let fadingOutDeckKey: AudioDeckId | null = null
  const mixScene = ref<MixSceneSignal | null>(null)
  let mixSceneGeneration = 0
  function mixSceneElapsedSec(): number {
    return resolveMixSceneElapsedSec(mixScene.value, mixElapsedSec(), performance.now())
  }
  let transitionStarting = false
  let transitionFinishTimer: ReturnType<typeof setTimeout> | undefined
  let transitionTriggerTimer: ReturnType<typeof setTimeout> | undefined
  let cancelFadePauseTimer: ReturnType<typeof setTimeout> | undefined
  let fallbackMixTimer: ReturnType<typeof setInterval> | undefined
  let beatmatchTimer: ReturnType<typeof setInterval> | undefined
  let beatmatchState: {
    deck: AudioDeckId
    initialRate: number
    targetRate: number
    startedAt: number
    useAudioClock: boolean
    holdSec: number
    recoverSec: number
    /** While the incoming song is quiet: the outgoing one, where both should be and the last measured errors. */
    align: { outgoing: AudioDeckId; plan: TransitionPlan; untilSec: number; offsets: number[]; learned?: boolean } | null
  } | null = null
  let ending: { entry: PlaybackEntry; durationSec: number; watch: EndingWatch; heard: boolean; last: number } | null = null
  let endingTimer: ReturnType<typeof setInterval> | undefined

  /** How late a deck starts after play(): about 60 ms and steady on each device, so a beatmatch starts that much further in. */
  let startLeadSec = 0.06
  const incomingLead = (plan: TransitionPlan) => plan.kind === 'beatmatch' ? startLeadSec * plan.initialPlaybackRate : 0
  const incomingStart = (plan: TransitionPlan) => plan.incomingStartSec + incomingLead(plan)

  const preparedDeckKey = (): AudioDeckId | null => preparedKey ? otherDeckKey(activeDeckKey) : null

  function setPlaybackRate(el: HTMLAudioElement, rate: number) {
    const mediaEl = el as HTMLAudioElement & { webkitPreservesPitch?: boolean }
    if ('preservesPitch' in mediaEl) mediaEl.preservesPitch = true
    if ('webkitPreservesPitch' in mediaEl) mediaEl.webkitPreservesPitch = true
    el.playbackRate = rate
  }

  // Prime the element in the original user gesture. Pause synchronously before
  // it can advance, and let both tracks buffer at their actual start position.
  function holdVideoStart(audio: HTMLAudioElement) {
    videoStart.value = 'loading'
    audio.preload = 'auto'
    playing.value = true
    void audio.play().catch(() => { /* The immediate pause normally aborts this promise. */ })
    audio.pause()
    // Some engines restrict preloading while paused.
    videoStartTimer = setTimeout(releaseVideoStart, 3000)
  }
  function videoAudioReady(audio: HTMLAudioElement) {
    if (videoStart.value !== 'loading' || audio.readyState < 3 || audio.seeking) return
    videoStart.value = 'ready'
    clearTimeout(videoStartTimer)
    // Only charge the picture's wait against the playable audio.
    videoStartTimer = setTimeout(releaseVideoStart, 800)
  }
  function cancelVideoStart() {
    if (!videoStart.value) return
    clearTimeout(videoStartTimer)
    videoStart.value = null
    playing.value = false
    buffering.value = false
  }
  function releaseVideoStart() {
    if (!videoStart.value) return
    clearTimeout(videoStartTimer)
    videoStart.value = null
    if (wantsPlayback) requestPlay()
  }
  watch(expanded, open => { if (!open) releaseVideoStart() }, { flush: 'sync' })

  function songDuration(song: YouTubeSong) { return youtubeDurations.value[song.videoId] ?? song.duration }

  function videoMatch(entry: PlaybackEntry | undefined): (MusicVideoResult & { videoId: string }) | null {
    if (entry?.source !== 'youtube') return null
    const usable = usableVideoMatch(videoMatches.value[entry.song.videoId], failedVideoIds.value)
    return usable?.videoId ? usable as MusicVideoResult & { videoId: string } : null
  }
  /** The clip whose audio the deck plays for this entry in video mode, when it is another recording than the song. */
  function videoCounterpart(entry: PlaybackEntry | undefined) {
    const match = videoMode.value && videoAccessState.value === 'stream' ? videoMatch(entry) : null
    return match?.kind === 'counterpart' && library.connected && navigator.onLine ? match : null
  }
  /** Id of the recording whose audio the deck plays: the song, or its music video in video mode. */
  function audibleVideoId(entry: PlaybackEntry & { source: 'youtube' }) { return videoCounterpart(entry)?.videoId ?? entry.song.videoId }
  /** A video can only be shown while streaming with a connection; offline, the song plays as a song. */
  function videoShownFor(entry: PlaybackEntry | undefined) {
    const match = videoMode.value && videoAccessState.value === 'stream' ? videoMatch(entry) : null
    return match && library.connected && navigator.onLine ? match : null
  }
  function recordVideoMiss(videoId: string) {
    const now = Date.now()
    for (const [id, missedAt] of Object.entries(videoMisses.value)) {
      if (id !== videoId && now - missedAt >= VIDEO_MISS_RETENTION_MS) delete videoMisses.value[id]
    }
    videoMisses.value[videoId] = now
  }
  function resolveVideo(song: YouTubeSong): Promise<MusicVideoResult | null> {
    const known = videoMatches.value[song.videoId]
    if (known) return Promise.resolve(known)
    if (isSelfVideoType(song.videoType)) {
      const self: MusicVideoResult = { videoId: song.videoId, duration: song.duration, kind: 'self' }
      videoMatches.value[song.videoId] = self
      onVideoResolved(song.videoId)
      return Promise.resolve(self)
    }
    if (!library.connected || !navigator.onLine || Date.now() - (videoMisses.value[song.videoId] ?? 0) < VIDEO_MISS_TTL_MS) return Promise.resolve(null)
    const pending = videoRequests.get(song.videoId)
    if (pending) return pending
    const request = $fetch<MusicVideoResult>('/api/music/video/resolve', {
      method: 'POST', body: { song },
      // Transient provider failures (a 503 from YouTube) usually clear on their own: up to five more tries.
      retry: VIDEO_RETRIES, retryDelay: 1500, retryStatusCodes: [408, 425, 502, 503, 504],
    }).then(result => {
      videoMatches.value[song.videoId] = result
      if (videoMisses.value[song.videoId] !== undefined) delete videoMisses.value[song.videoId]
      onVideoResolved(song.videoId)
      return result
    }).catch(() => { recordVideoMiss(song.videoId); return null })
      .finally(() => {
        videoRequests.delete(song.videoId)
        const resolving = new Set(videoResolving.value); resolving.delete(song.videoId); videoResolving.value = resolving
      })
    videoRequests.set(song.videoId, request)
    videoResolving.value = new Set([...videoResolving.value, song.videoId])
    return request
  }
  /** Reactive check for presentation: true once a song has a cached match (including null) or any recorded miss (even if TTL expired). */
  function isVideoResolved(videoId: string): boolean {
    return videoMatches.value[videoId] !== undefined || videoMisses.value[videoId] !== undefined
  }
  /** Imperative check: true when a YouTube song has no cached match, no in-flight request, and no unexpired miss. */
  function shouldRequestVideo(videoId: string): boolean {
    if (videoMatches.value[videoId] !== undefined || videoRequests.has(videoId)) return false
    const missedAt = videoMisses.value[videoId]
    return missedAt === undefined || Date.now() - missedAt >= VIDEO_MISS_TTL_MS
  }
  function pumpQueueVideoResolutions() {
    if (!library.connected || !navigator.onLine) return
    while (activeQueueResolutions < VIDEO_QUEUE_CONCURRENCY && queuedVideoResolutions.length > 0) {
      const song = queuedVideoResolutions.shift()!
      queuedVideoIds.delete(song.videoId)
      if (!shouldRequestVideo(song.videoId)) continue
      activeQueueResolutions++
      void resolveVideo(song).finally(() => {
        activeQueueResolutions--
        pumpQueueVideoResolutions()
      })
    }
  }
  /** Enqueues upcoming queue songs for lazy video resolution (FIFO, max 2 concurrent, deduped). */
  function resolveQueueVideos(songs: YouTubeSong[]) {
    if (!library.connected || !navigator.onLine) return
    for (const song of songs) {
      if (!shouldRequestVideo(song.videoId) || queuedVideoIds.has(song.videoId)) continue
      queuedVideoIds.add(song.videoId)
      queuedVideoResolutions.push(song)
    }
    pumpQueueVideoResolutions()
  }
  /** Drops queued (not yet started) queue resolutions; when `keepVideoIds` is given, only drops items outside it. */
  function pruneQueuedVideoResolutions(keepVideoIds?: ReadonlySet<string>) {
    if (!keepVideoIds || keepVideoIds.size === 0) {
      queuedVideoResolutions.length = 0
      queuedVideoIds.clear()
      return
    }
    for (let i = queuedVideoResolutions.length - 1; i >= 0; i--) {
      const id = queuedVideoResolutions[i]!.videoId
      if (!keepVideoIds.has(id)) {
        queuedVideoResolutions.splice(i, 1)
        queuedVideoIds.delete(id)
      }
    }
  }
  /** A late answer for the current song still switches it to its video while near the start. */
  function onVideoResolved(videoId: string) {
    const entry = currentEntry.value
    if (!videoMode.value || entry?.source !== 'youtube' || entry.song.videoId !== videoId) return
    const counterpart = videoCounterpart(entry)
    if (counterpart && loadedVideo.value?.videoId !== counterpart.videoId && shouldLateSwitch(position.value) && currentAsset) switchDeckRecording(position.value)
    else if (!counterpart) loadedVideo.value = videoShownFor(entry)
  }
  /** A clip failed for good: this session stops offering it, and a counterpart that was audible hands the deck back to the song. */
  function markVideoFailed(videoId: string) {
    if (failedVideoIds.value.has(videoId)) return
    const entry = currentEntry.value
    // Read before the id joins the set: the match stops being usable the moment it does.
    const belongs = entry?.source === 'youtube' && videoMatches.value[entry.song.videoId]?.videoId === videoId
    const audible = belongs && videoCounterpart(entry)?.videoId === videoId
    failedVideoIds.value = new Set([...failedVideoIds.value, videoId])
    // The entry is not the one this clip belongs to any more (the user changed track): only the id is kept.
    if (!belongs) return
    if (audible) switchDeckRecording(activeAudio()?.getAttribute('src') ? livePosition() : pendingRestorePosition || position.value)
    loadedVideo.value = videoShownFor(entry)
  }
  /** Reload the active deck with the other recording of the same entry, at the proportional position. */
  function switchDeckRecording(fromPosition: number) {
    const audio = activeAudio()
    const entry = currentEntry.value
    if (!audio || entry?.source !== 'youtube') return
    const fromDuration = Number.isFinite(mediaLength(audio)) && mediaLength(audio) > 0 ? mediaLength(audio) : duration.value
    const target = videoCounterpart(entry)
    const toDuration = target ? target.duration : songDuration(entry.song)
    telemetry.sample(audio.currentTime, mediaLength(audio), playing.value && !buffering.value)
    void telemetry.checkpoint()
    const resume = playing.value || wantsPlayback
    loadCurrent(resume, mapPosition(fromPosition, fromDuration || null, toDuration))
  }
  function setVideoMode(on: boolean) {
    if (videoMode.value === on) return
    const entry = currentEntry.value
    const before = entry?.source === 'youtube' ? audibleVideoId(entry) : null
    videoMode.value = on
    // Clean cuts while video mode is on: two clips' intros and outros do not mix well.
    failedPreload = null
    invalidatePreparedNext()
    if (on) abortActiveTransition(false)
    if (entry?.source !== 'youtube') {
      if (!on) void maybePreloadOrTransition()
      return
    }
    if (on && !videoMatches.value[entry.song.videoId]) void resolveVideo(entry.song)
    if (before !== audibleVideoId(entry)) switchDeckRecording(activeAudio()?.getAttribute('src') ? livePosition() : pendingRestorePosition || position.value)
    else {
      loadedVideo.value = videoShownFor(entry)
      if (!on) releaseVideoStart()
    }
    if (!on) void maybePreloadOrTransition()
  }
  /** The network or the consent changed: the clip starts or gives way to the song. */
  function changeVideoAccess(change: () => void) {
    const entry = currentEntry.value, before = videoAccessState.value
    const audible = entry?.source === 'youtube' ? audibleVideoId(entry) : null
    change()
    if (before === videoAccessState.value || !videoMode.value || entry?.source !== 'youtube') return
    invalidatePreparedNext()
    if (audible !== audibleVideoId(entry)) switchDeckRecording(activeAudio()?.getAttribute('src') ? livePosition() : pendingRestorePosition || position.value)
    else loadedVideo.value = videoShownFor(entry)
  }
  function authorizeMeteredVideo() {
    changeVideoAccess(() => { videoConsent.value = true })
    void writeLocal('video-metered-consent', true).catch(() => {})
  }
  function watchVideoNetwork() {
    const connection = (navigator as Navigator & { connection?: EventTarget & { saveData?: boolean; type?: string } }).connection
    if (!connection) return
    const read = () => changeVideoAccess(() => { videoNetwork.value = connection.saveData ? 'saver' : connection.type === 'cellular' ? 'metered' : 'unmetered' })
    read()
    connection.addEventListener?.('change', read)
  }
  const videoTransitionsBlocked = (nextEntry?: PlaybackEntry | null) =>
    videoMode.value && (currentEntry.value?.source === 'youtube' || nextEntry?.source === 'youtube')

  function transitionTrackInput(entry: PlaybackEntry | undefined, durationSec: number): TransitionTrackInput {
    if (entry?.source === 'local') {
      const track = library.trackMap.get(entry.trackId)
      return {
        durationSec,
        analysis: track?.mixAnalysis,
        albumId: track?.albumId ?? null,
        disc: track?.disc ?? null,
        trackNumber: track?.trackNumber ?? null,
      }
    }
    if (entry?.source === 'youtube') {
      return {
        durationSec,
        analysis: streamMix.get(entry.song.videoId),
        albumId: entry.song.albumId ?? null,
        disc: null,
        trackNumber: null,
      }
    }
    return { durationSec, analysis: undefined }
  }

  function transitionPlanOptions(nextEntry?: PlaybackEntry | null): TransitionPlanOptions {
    return {
      mode: sleepBlocksMixing.value || videoTransitionsBlocked(nextEntry) ? 'off' : effects.transitionMode,
      crossfadeSeconds: effects.crossfadeSeconds,
      smartDuration: effects.smartDuration,
      inOrder: shuffleMode.value === 'off',
    }
  }

  /** Session-only sleep timer: fades and pauses at a time, or stops at the end of the song. */
  const sleepTimer = ref<SleepTimerState | null>(null)
  const sleepNow = ref(Date.now())
  const sleepRemaining = computed(() => sleepTimer.value?.kind === 'at'
    ? t('player.sleepTimerRemaining', { time: formatSleepRemaining(sleepTimer.value.endsAt - sleepNow.value) })
    : sleepTimer.value ? t('player.sleepTimerRemainingEndOfTrack') : '')
  let sleepClock: ReturnType<typeof setInterval> | undefined
  let sleepFade: { startedAt: number; selection: number } | null = null
  /** No transition may start across the stop. */
  const sleepBlocksMixing = ref(false)
  const sleepDue = () => sleepBlocksMixing.value || (sleepTimer.value?.kind === 'at' && sleepTimer.value.endsAt <= Date.now())

  function changeSleepTimer(state: SleepTimerState | null) {
    clearInterval(sleepClock); sleepClock = undefined
    if (sleepFade) {
      sleepFade = null
      setMixVolume(1)
      const active = activeAudio()
      if (active) active.volume = volume.value
    }
    sleepTimer.value = state
    sleepNow.value = Date.now()
    sleepBlocksMixing.value = state?.kind === 'endOfTrack'
    if (state?.kind === 'at') sleepClock = setInterval(sleepTick, 1000)
    else if (state) { abortActiveTransition(false); invalidatePreparedNext() }
    else if (wantsPlayback && !activeAudio()?.ended) void maybePreloadOrTransition()
  }
  function setSleepTimer(minutes: number) {
    if (SLEEP_TIMER_MINUTES.some(option => option === minutes)) changeSleepTimer({ kind: 'at', minutes, endsAt: Date.now() + minutes * 60_000 })
  }
  const setSleepTimerEndOfTrack = () => changeSleepTimer({ kind: 'endOfTrack' })
  const cancelSleepTimer = () => changeSleepTimer(null)
  function pauseForSleep() {
    wantsPlayback = false
    if (!pauseRecovery()) activeAudio()?.pause()
    buffering.value = false
    changeSleepTimer(null)
    void persist()
  }
  function sleepTick() {
    sleepNow.value = Date.now()
    if (sleepTimer.value?.kind !== 'at' || sleepTimer.value.endsAt > sleepNow.value) return
    if (!sleepFade) {
      if (!wantsPlayback) { changeSleepTimer(null); return }
      if (!playing.value || buffering.value) { pauseForSleep(); return }
      sleepBlocksMixing.value = true
      abortActiveTransition(false)
      invalidatePreparedNext()
      sleepFade = { startedAt: Date.now(), selection: selectionGeneration }
      clearInterval(sleepClock)
      sleepClock = setInterval(sleepTick, 50)
    }
    // The end of the song consumes the fade; any other change of song or a pause cancels it.
    if (activeAudio()?.ended) return
    if (sleepFade.selection !== selectionGeneration || !playing.value) { changeSleepTimer(null); return }
    const elapsed = Date.now() - sleepFade.startedAt
    if (elapsed >= SLEEP_FADE_MS) { pauseForSleep(); return }
    const gain = sleepFadeGain(elapsed), active = activeAudio()
    if (!setMixVolume(gain) && active) active.volume = volume.value * gain
  }

  const mixesTransitions = computed(() => !sleepBlocksMixing.value && effects.transitionMode !== 'off' && !videoTransitionsBlocked() && repeat.value !== 'one')

  function describeEntry(entry: PlaybackEntry | undefined) {
    const track = describePlayback(entry, library.trackMap)
    const saved = entry?.source === 'youtube' ? library.youtubeSongMap.get(entry.song.videoId) : undefined
    const record = track && downloads.records[track.id]
    return track && entry?.source === 'youtube' ? { ...track, duration: saved?.localAudio?.duration || songDuration(entry.song) || 0,
      artwork: record?.assetId ? localArtwork(record.artwork) : saved?.localAudio ? saved.localAudio.artwork : track.artwork,
      palette: saved?.localAudio?.palette || track.palette, favorite: saved?.favorite ?? false } : track
  }

  function syncYoutubeDuration(entry: PlaybackEntry | undefined, dur: number) {
    if (entry?.source !== 'youtube' || !Number.isFinite(dur) || dur <= 0) return
    if (loadedVideo.value?.kind === 'counterpart' && entry === currentEntry.value) return
    youtubeDurations.value[entry.song.videoId] = dur
    // Save the measured length for paused restoration and duplicate queue entries.
    for (const item of [...queue.value, ...originalQueue]) {
      if (item.source === 'youtube' && item.song.videoId === entry.song.videoId) item.song.duration = dur
    }
  }

  /** Length of what a deck plays, without the doubling Safari reports for YouTube audio (`song-length.ts`). */
  const realLengths = new WeakMap<HTMLMediaElement, { measured: number, real: number }>()
  function mediaLength(el: HTMLMediaElement) {
    const length = realLengths.get(el)
    return length && length.measured === el.duration ? length.real : el.duration
  }
  function measureLength(el: HTMLMediaElement, entry: PlaybackEntry | undefined | null, counterpart?: number | null) {
    const known = entry?.source !== 'youtube' ? null
      : counterpart ?? library.youtubeSongMap.get(entry.song.videoId)?.localAudio?.duration ?? songDuration(entry.song)
    realLengths.set(el, { measured: el.duration, real: realLength(el.duration, known) })
  }

  function syncDuration() {
    const audio = activeAudio()
    if (!audio || !Number.isFinite(audio.duration) || audio.duration <= 0) return
    measureLength(audio, currentEntry.value, loadedVideo.value?.kind === 'counterpart' ? loadedVideo.value.duration : null)
    duration.value = mediaLength(audio)
    syncYoutubeDuration(currentEntry.value, mediaLength(audio))
    updateMediaPosition()
    void persist()
  }

  function applyPendingSeek() {
    const audio = activeAudio()
    if (!audio || pendingSeekPosition === null || audio.readyState < 2 || audio.seeking || seekAttempts >= 3) return
    if (Math.abs(audio.currentTime - pendingSeekPosition) <= 0.1) {
      pendingSeekPosition = null
      pendingRestorePosition = 0
      return
    }
    seekAttempts++
    pendingRestorePosition = 0
    audio.currentTime = pendingSeekPosition
  }

  function log(type: string, detail?: string) {
    const event: PlaybackEvent = { at: Date.now(), type, trackId: current.value?.id || null,
      position: position.value, visibility: document.visibilityState, detail }
    events.value = [...events.value.slice(-499), event]
    if (/error|fail|reject/.test(type)) recordBrowserEvent('E', 'Playback', `${type} id=${event.trackId} ${detail ?? ''}`)
    void localDatabase().events.add(event).then(async () => {
      const count = await localDatabase().events.count()
      if (count > 500) {
        const oldest = await localDatabase().events.orderBy('at').limit(count - 500).primaryKeys()
        await localDatabase().events.bulkDelete(oldest)
      }
    }).catch(() => {})
  }

  function savePlayback() {
    return writeLocal('playback', sessionSnapshot())
  }

  function persist() { return resumingUpdate ? Promise.resolve() : savePlayback().catch(() => {}) }

  function readyForUpdate() {
    return !playing.value && !buffering.value && !library.importing && !document.querySelector('dialog[open]:not(.immersive)') &&
      !Object.values(downloads.records).some(record => ['preparing', 'downloading', 'queued'].includes(record.state))
  }
  async function activity() {
    if (!library.connected || !clientId) return
    try {
      const reply = await $fetch<{ challenge?: string; maintenance: boolean }>('/api/activity', {
        method: 'POST', body: { clientId: activityId, playing: playing.value, ready: readyForUpdate(), ack: updateChallenge }, retry: 0,
      })
      serverMaintenance = reply.maintenance
      if (reply.challenge && updateChallenge !== reply.challenge && readyForUpdate() && !preparingSession) {
        preparingSession = true
        try { await savePlayback(); await telemetry.checkpoint(); updateChallenge = reply.challenge; await activity() } finally { preparingSession = false }
      }
    } catch { /* A suspended or offline client cannot confirm an update. */ }
  }

  function updateMediaPosition() {
    if (!navigator.mediaSession || !Number.isFinite(duration.value) || duration.value <= 0) return
    const rate = activeAudio()?.playbackRate
    try {
      navigator.mediaSession.setPositionState({
        duration: duration.value,
        position: Math.min(position.value, duration.value),
        playbackRate: rate && Number.isFinite(rate) && rate > 0 ? rate : 1,
      })
    } catch { /* Optional in Safari. */ }
  }

  /** Lock screen and Control Center artwork: sized square renditions so the system can choose one. */
  function mediaArtwork(source?: string | null): MediaImage[] {
    if (!source) return []
    const sized = ([512, 1024] as const).map(size => ({ src: new URL(artworkUrl(source, size)!, location.origin).href, sizes: `${size}x${size}`, type: 'image/webp' }))
    return source.startsWith('/') ? sized : [...sized, { src: source }]
  }

  function updateMediaMetadata() {
    const track = current.value
    if (!navigator.mediaSession || !track) return
    navigator.mediaSession.metadata = new MediaMetadata({ title: track.title, artist: track.artist, album: track.album,
      artwork: mediaArtwork(track.artwork) })
    registerMediaActions()
  }

  let mediaActions: Partial<Record<MediaSessionAction, MediaSessionActionHandler>> | undefined
  /** Idempotent; see the re-registration listeners in initialize(). */
  function registerMediaActions() {
    if (!navigator.mediaSession || !mediaActions) return
    for (const [action, handler] of Object.entries(mediaActions)) {
      try { navigator.mediaSession.setActionHandler(action as MediaSessionAction, handler!) } catch { /* Unsupported action. */ }
    }
    // With seek handlers (or no track handlers), iOS shows ±10 s skips instead of previous/next.
    for (const action of ['seekforward', 'seekbackward'] as MediaSessionAction[]) {
      try { navigator.mediaSession.setActionHandler(action, null) } catch { /* Unsupported action. */ }
    }
  }

  function chooseAsset(entry = currentEntry.value) {
    if (entry?.source === 'youtube') {
      const counterpart = videoCounterpart(entry)
      if (counterpart) return youtubeStreamUrl(counterpart.videoId)
      const record = downloads.records[playbackKey(entry)]
      if (record?.state === 'ready') return assetUrl(record.assetId)
      if (record?.state === 'error' && record.assetId) return null
      const saved = library.youtubeSongMap.get(entry.song.videoId)
      if (saved?.localAudio && library.connected) return assetUrl(saved.localAudio.asset.id)
      return library.connected && navigator.onLine ? youtubeStreamUrl(entry.song.videoId) : null
    }
    const track = entry?.source === 'local' ? library.trackMap.get(entry.trackId) : undefined
    if (!track) return null
    const record = downloads.records[track.id]
    if (record?.state === 'ready') return record.assetId
    if (!library.connected) return null
    const isPhone = /iPhone|iPad|iPod/i.test(navigator.userAgent)
    const active = activeAudio()
    if (track.format === 'FLAC' && !isPhone && active?.canPlayType(track.original.mime)) return track.original.id
    return track.mobile?.id || null
  }

  /**
   * Only verified downloads are served by the service worker. Streams bypass it (see sw.ts):
   * a paused media element keeps its request open, and the worker has nothing to add to a stream.
   */
  function mediaUrl(asset: string) {
    const id = asset.startsWith('/api/assets/') ? decodeURIComponent(asset.slice('/api/assets/'.length)) : asset.startsWith('/') ? undefined : asset
    if (id === undefined) return asset
    return Object.values(downloads.records).some(record => record.state === 'ready' && record.assetId === id) ? assetUrl(id) : streamingAssetUrl(id)
  }

  /**
   * "Ajustar volumen": per-track gain for the audio graph. YouTube's value comes from the server and is cached in memory and
   * in IndexedDB (so downloaded songs normalize offline); it never delays playback: the track starts with the cached value
   * or 0 dB and ramps when the answer arrives, only if that track is still the current one.
   */
  const youtubeLoudness = new Map<string, number>(), youtubeLoudnessMisses = new Map<string, number>()
  let youtubeLoudnessSave: ReturnType<typeof setTimeout> | undefined
  const youtubeGain = (loudnessDb: number | undefined) => loudnessDb === undefined ? 0 : normalizationGain({ integrated: youtubeLoudnessToLufs(loudnessDb), truePeak: null })

  function applyDeckNormalization(entry: PlaybackEntry | undefined, deck: AudioDeckId, expectedPrepGen?: number) {
    try {
      if (!entry || !effects.normalize) { setDeckNormalizationGain(deck, 0, false); return }
      if (entry.source === 'local') { setDeckNormalizationGain(deck, normalizationGain(library.trackMap.get(entry.trackId)?.loudness), true); return }
      const videoId = audibleVideoId(entry), known = youtubeLoudness.get(videoId)
      setDeckNormalizationGain(deck, youtubeGain(known), true)
      // Retry unknown values at most every 5 minutes.
      if (known !== undefined || !library.connected || !navigator.onLine || Date.now() - (youtubeLoudnessMisses.get(videoId) ?? 0) < 300_000) return
      youtubeLoudnessMisses.set(videoId, Date.now())
      void $fetch<{ loudnessDb: number | null }>(`/api/music/youtube/${encodeURIComponent(videoId)}/loudness`, { retry: 0 }).then(reply => {
        if (typeof reply?.loudnessDb !== 'number' || !Number.isFinite(reply.loudnessDb)) return
        rememberLoudness(youtubeLoudness, videoId, reply.loudnessDb)
        clearTimeout(youtubeLoudnessSave)
        youtubeLoudnessSave = setTimeout(() => { void writeLocal('youtube-loudness', serializeLoudness(youtubeLoudness)).catch(() => {}) }, 1000)
        if (!effects.normalize) return
        if (expectedPrepGen !== undefined) {
          if (preparedGeneration === expectedPrepGen && preparedEntry?.source === 'youtube' && audibleVideoId(preparedEntry) === videoId) {
            setDeckNormalizationGain(otherDeckKey(activeDeckKey), youtubeGain(reply.loudnessDb), true)
            return
          }
          const now = currentEntry.value
          if (now?.source === 'youtube' && audibleVideoId(now) === videoId && deck === activeDeckKey) {
            setDeckNormalizationGain(activeDeckKey, youtubeGain(reply.loudnessDb), true)
          }
          return
        }
        const now = currentEntry.value
        if (now?.source === 'youtube' && audibleVideoId(now) === videoId) setDeckNormalizationGain(activeDeckKey, youtubeGain(reply.loudnessDb), true)
      }).catch(() => {})
    } catch { /* Normalization is optional; playback goes on at 0 dB. */ }
  }

  function applyNormalization() {
    applyDeckNormalization(currentEntry.value, activeDeckKey)
    if (preparedEntry && preparedKey) {
      applyDeckNormalization(preparedEntry, otherDeckKey(activeDeckKey), preparedGeneration)
    }
  }

  function resetDeckElement(el: HTMLAudioElement | undefined) {
    if (!el) return
    el.pause()
    el.removeAttribute('src')
    el.load()
    setPlaybackRate(el, 1)
    el.preload = 'metadata'
    el.volume = volume.value
  }

  function stopBeatmatchRamp(resetRate = false) {
    clearInterval(beatmatchTimer); beatmatchTimer = undefined
    const deck = beatmatchState?.deck
    beatmatchState = null
    if (resetRate && deck) {
      const el = deckElement(deck)
      if (el) setPlaybackRate(el, 1)
    }
  }

  function clearTransitionTimers() {
    clearTimeout(transitionFinishTimer); transitionFinishTimer = undefined
    clearTimeout(transitionTriggerTimer); transitionTriggerTimer = undefined
    clearTimeout(cancelFadePauseTimer); cancelFadePauseTimer = undefined
    clearInterval(fallbackMixTimer); fallbackMixTimer = undefined
    stopBeatmatchRamp()
    transitionStarting = false
  }

  function clearPreparedFields() {
    preparedGeneration++
    preparedEntry = null
    preparedKey = null
    preparedQueueId = null
    preparedIndex = -1
    preparedStartsNewRound = false
    preparedRoundSnapshot = undefined
    preparedPlan = null
    preparedAsset = ''
    preparedReady = false
    preparedSeekPending = null
    preparedSeekAttempts = 0
    preparedDuration = 0
  }

  function invalidatePreparedNext() {
    clearTimeout(transitionTriggerTimer); transitionTriggerTimer = undefined
    const hadPrepared = preparedKey !== null
    clearPreparedFields()
    if (!fadingOutDeckKey && !transitionStarting) {
      const standbyKey = otherDeckKey(activeDeckKey)
      if (hadPrepared || deckElement(standbyKey)?.getAttribute('src')) {
        resetDeckElement(deckElement(standbyKey))
      }
      setDeckNormalizationGain(standbyKey, 0, false)
      // Release any pre-wired limiter if effects are otherwise flat/off.
      if (hadPrepared) cancelPreparedMixGraph()
    }
  }

  function completeActiveTransition(outKey: AudioDeckId, inKey: AudioDeckId, recoveryMs = 10) {
    if (fadingOutDeckKey !== outKey || activeDeckKey !== inKey) return
    clearTimeout(transitionFinishTimer); transitionFinishTimer = undefined
    clearInterval(fallbackMixTimer); fallbackMixTimer = undefined
    const inEl = deckElement(inKey)
    if (inEl) {
      // M1: keep an active beatmatch recovery ramp running after the outgoing deck retires.
      if (beatmatchState?.deck !== inKey) setPlaybackRate(inEl, 1)
      inEl.volume = volume.value
    }
    const outEl = deckElement(outKey)
    fadingOutDeckKey = null
    mixScene.value = null
    resetDeckElement(outEl)
    finishMixTransition(inKey, recoveryMs)
    updateMediaPosition()
    void maybePreloadOrTransition()
  }

  function abortActiveTransition(immediatePauseOutgoing = true) {
    if (immediatePauseOutgoing) cancelVideoStart()
    const wasStarting = transitionStarting
    mixScene.value = null
    clearTransitionTimers()
    const activeEl = activeAudio()
    if (activeEl) {
      setPlaybackRate(activeEl, 1)
      activeEl.volume = volume.value
    }
    if (fadingOutDeckKey) {
      const outKey = fadingOutDeckKey
      const outEl = deckElement(outKey)
      fadingOutDeckKey = null
      cancelMixTransition(activeDeckKey)
      if (immediatePauseOutgoing || typeof AudioContext === 'undefined') {
        resetDeckElement(outEl)
      } else {
        cancelFadePauseTimer = setTimeout(() => {
          cancelFadePauseTimer = undefined
          if (activeDeckKey !== outKey && fadingOutDeckKey !== outKey && preparedDeckKey() !== outKey) resetDeckElement(outEl)
        }, 25)
      }
      updateMediaPosition()
    } else if (wasStarting) {
      cancelMixTransition(activeDeckKey)
    }
  }

  function findNextAutomatic() {
    for (const candidate of playbackCandidates(automaticStart.value)) {
      if (chooseAsset(candidate.entry)) {
        return {
          entry: candidate.entry,
          index: candidate.index,
          nextRound: candidate.nextRound,
          track: describeEntry(candidate.entry),
        }
      }
    }
    return null
  }

  function syncStandbyDuration(standbyEl: HTMLAudioElement) {
    if (!Number.isFinite(standbyEl.duration) || standbyEl.duration <= 0 || !preparedEntry) return
    measureLength(standbyEl, preparedEntry)
    preparedDuration = mediaLength(standbyEl)
    syncYoutubeDuration(preparedEntry, mediaLength(standbyEl))
    const activeEl = activeAudio()
    const activeDur = activeEl && Number.isFinite(mediaLength(activeEl)) && mediaLength(activeEl) > 0 ? mediaLength(activeEl) : duration.value
    if (activeDur > 1 && preparedPlan) {
      const updatedPlan = computeTransitionPlan(
        transitionTrackInput(currentEntry.value, activeDur),
        transitionTrackInput(preparedEntry, preparedDuration),
        transitionPlanOptions(preparedEntry),
      )
      preparedPlan = updatedPlan
      if (updatedPlan.kind === 'none') {
        if (standbyEl.currentTime > 0.05) {
          preparedSeekPending = 0
          preparedSeekAttempts = 0
          applyPreparedSeek()
        } else {
          preparedSeekPending = null
        }
      } else if (incomingStart(updatedPlan) > 0.05 && Math.abs(standbyEl.currentTime - incomingStart(updatedPlan)) > 0.25) {
        preparedSeekPending = incomingStart(updatedPlan)
        preparedSeekAttempts = 0
      }
    }
  }

  function applyPreparedSeek() {
    const standbyEl = standbyAudio()
    if (!standbyEl || preparedSeekPending === null || standbyEl.readyState < 2 || standbyEl.seeking || preparedSeekAttempts >= 3) return
    if (Math.abs(standbyEl.currentTime - preparedSeekPending) <= 0.15) {
      preparedSeekPending = null
      return
    }
    preparedSeekAttempts++
    const maxSeek = Number.isFinite(mediaLength(standbyEl)) && mediaLength(standbyEl) > 0.5 ? mediaLength(standbyEl) - 0.5 : preparedSeekPending
    standbyEl.currentTime = Math.max(0, Math.min(preparedSeekPending, maxSeek))
  }

  function checkStandbyReady(standbyEl: HTMLAudioElement) {
    if (!preparedKey || !preparedPlan) return
    if (
      standbyEl.readyState >= 2
      && !standbyEl.seeking
      && (preparedSeekPending === null || Math.abs(standbyEl.currentTime - preparedSeekPending) <= 0.25)
    ) {
      preparedSeekPending = null
      preparedReady = true
      const activeEl = activeAudio()
      if (activeEl) {
        const activeDur = Number.isFinite(mediaLength(activeEl)) && mediaLength(activeEl) > 0 ? mediaLength(activeEl) : duration.value
        maybeTriggerPreparedTransition(activeEl, activeDur)
      }
    }
  }

  function handlePreparedError(standbyEl: HTMLAudioElement) {
    if (!preparedEntry || !preparedKey) return
    const entry = preparedEntry
    if (entry.source === 'local') {
      const track = library.trackMap.get(entry.trackId)
      if (track?.mobile && preparedAsset === track.original.id && track.mobile.id !== preparedAsset) {
        preparedAsset = track.mobile.id
        standbyEl.src = mediaUrl(preparedAsset)
        standbyEl.load()
        return
      }
    }
    failedPreload = { key: preparedKey, queueId: preparedQueueId ?? undefined, generation: selectionGeneration }
    invalidatePreparedNext()
  }

  /** Two media elements never start exactly together: corrects the difference while the incoming song is still quiet. */
  function alignBeatmatch(el: HTMLAudioElement, state: NonNullable<typeof beatmatchState>, elapsedSec: number): number {
    const align = state.align
    if (!align) return 1
    const out = deckElement(align.outgoing)
    if (!out || out.paused || fadingOutDeckKey !== align.outgoing) { state.align = null; return 1 }
    // The first positions after play() are not settled yet.
    if (elapsedSec < 0.3) return 1
    const { plan, offsets } = align
    offsets.push(el.currentTime - plan.incomingStartSec - (out.currentTime - plan.outgoingStartSec) * state.initialRate)
    if (offsets.length < 3) return 1
    if (offsets.length > 5) offsets.shift()
    const offset = [...offsets].sort((a, b) => a - b)[offsets.length >> 1]!
    if (!align.learned) {
      align.learned = true
      startLeadSec = Math.max(0, Math.min(0.25, startLeadSec - offset))
      log('mix-start', `${Math.round(offset * 1000)} ms`)
    }
    if (elapsedSec < align.untilSec) return alignmentRate(offset)
    state.align = null
    log('mix-align', `${Math.round(offset * 1000)} ms`)
    if (Math.abs(offset) > ALIGN_GIVE_UP_SECONDS && typeof AudioContext !== 'undefined') {
      const incoming = state.deck
      shortenMixTransition(align.outgoing, incoming, 1)
      state.holdSec = elapsedSec
      clearTimeout(transitionFinishTimer)
      transitionFinishTimer = setTimeout(() => { completeActiveTransition(align.outgoing, incoming) }, 1080)
    }
    return 1
  }

  function stepBeatmatch() {
    const state = beatmatchState
    if (!state) { stopBeatmatchRamp(); return }
    const el = deckElement(state.deck)
    if (!el || activeDeckKey !== state.deck || !playing.value) {
      stopBeatmatchRamp(!!el && activeDeckKey === state.deck)
      return
    }
    const now = state.useAudioClock ? audioClockTime() : performance.now() / 1000
    if (now === null) return
    const elapsedSec = Math.max(0, now - state.startedAt)
    const correction = alignBeatmatch(el, state, elapsedSec)
    const { rate: plannedRate, done } = computeBeatmatchRate(
      elapsedSec,
      state.initialRate,
      state.targetRate,
      state.holdSec,
      state.recoverSec,
    )
    const rate = plannedRate * correction
    if (Math.abs(el.playbackRate - rate) > 1e-4) setPlaybackRate(el, rate)
    if (done) {
      setPlaybackRate(el, state.targetRate)
      stopBeatmatchRamp()
      updateMediaPosition()
    }
  }

  function commitInstantDeckSwitch(params: {
    outgoingKey: AudioDeckId
    incomingKey: AudioDeckId
    outgoingEl: HTMLAudioElement
    incomingEl: HTMLAudioElement
    targetEntry: PlaybackEntry
    targetIndex: number
    targetStartsNewRound: boolean
    targetRoundSnapshot: PlaybackEntry[] | undefined
    targetAsset: string
    targetTrackDuration: number
    activeDur: number
    sampleOutgoing: boolean
    outgoingSamplePos: number
    logType: 'gapless-transition' | 'mix-transition'
    logDetail?: string
  }) {
    const {
      outgoingEl,
      incomingEl,
      incomingKey,
      targetEntry,
      targetIndex,
      targetStartsNewRound,
      targetRoundSnapshot,
      targetAsset,
      targetTrackDuration,
      activeDur,
      sampleOutgoing,
      outgoingSamplePos,
      logType,
      logDetail,
    } = params

    transitionStarting = false
    stopBeatmatchRamp()
    if (sampleOutgoing) {
      telemetry.sample(outgoingSamplePos, activeDur, playing.value && !buffering.value)
      void telemetry.checkpoint()
    }

    clearPreparedFields()
    if (targetStartsNewRound && targetRoundSnapshot) queue.value = targetRoundSnapshot
    index.value = targetIndex

    setActiveDeckElement(incomingKey)
    setActiveAudioDeck(incomingKey)
    resetDeckElement(outgoingEl)
    applyDeckNormalization(targetEntry, incomingKey)
    setPlaybackRate(incomingEl, 1)
    incomingEl.volume = volume.value
    currentAsset = targetAsset
    startedCurrent = true
    buffering.value = false
    playing.value = true
    error.value = ''
    pendingRestorePosition = 0
    pendingSeekPosition = null
    seekAttempts = 0
    selectionGeneration++
    failedTracks.clear()
    loadedVideo.value = videoShownFor(targetEntry)

    const incomingPos = Math.max(0, incomingEl.currentTime)
    const incomingDur = Number.isFinite(mediaLength(incomingEl)) && mediaLength(incomingEl) > 0 ? mediaLength(incomingEl) : (targetTrackDuration || 0)
    duration.value = incomingDur
    position.value = incomingPos
    syncYoutubeDuration(targetEntry, incomingDur)

    telemetry.select(targetEntry)
    telemetry.reset(incomingPos, true)
    updateMediaMetadata()
    updateMediaPosition()
    registerMediaActions()
    if (navigator.mediaSession) navigator.mediaSession.playbackState = 'playing'
    void persist()
    log(logType, logDetail)
    void maybePreloadOrTransition()
  }

  async function startGaplessTransition(fromEnded = false) {
    if (
      transitionStarting
      || fadingOutDeckKey !== null
      || !preparedEntry
      || !preparedPlan
      || preparedPlan.kind !== 'none'
      || !preparedReady
      || sleepBlocksMixing.value
      || videoTransitionsBlocked(preparedEntry)
      || repeat.value === 'one'
    ) return
    if (fromEnded ? (!wantsPlayback || !startedCurrent) : (!playing.value || buffering.value || pendingSeekPosition !== null || pendingRestorePosition > 0)) return

    const outgoingKey = activeDeckKey
    const incomingKey = otherDeckKey(outgoingKey)
    const outgoingEl = deckElement(outgoingKey)
    const incomingEl = deckElement(incomingKey)
    if (!outgoingEl || !incomingEl || !deckA || !deckB) {
      if (fromEnded) advance(1, true)
      return
    }

    const activeDur = Number.isFinite(mediaLength(outgoingEl)) && mediaLength(outgoingEl) > 0 ? mediaLength(outgoingEl) : duration.value
    const targetEntry = preparedEntry
    const targetIndex = preparedIndex
    const targetStartsNewRound = preparedStartsNewRound
    const targetRoundSnapshot = preparedRoundSnapshot
    const targetAsset = preparedAsset
    const targetTrackDuration = preparedDuration
    const ownPrepGen = preparedGeneration
    const ownSelection = selectionGeneration
    const originKey = preparedKey
    const originQueueId = preparedQueueId

    if (incomingEl.currentTime > 0.05) incomingEl.currentTime = 0
    setPlaybackRate(incomingEl, 1)
    incomingEl.volume = volume.value

    transitionStarting = true
    try {
      connectAudioDecks(deckA, deckB)
      await incomingEl.play()
    } catch {
      if (activeDeckKey !== outgoingKey) return
      const wasStarting = transitionStarting
      transitionStarting = false
      if (wasStarting || (!preparedKey && !fadingOutDeckKey)) resetDeckElement(incomingEl)
      if (wasStarting && preparedGeneration === ownPrepGen) {
        if (originKey) failedPreload = { key: originKey, queueId: originQueueId ?? undefined, generation: ownSelection }
        invalidatePreparedNext()
      }
      if (wasStarting && wantsPlayback && (fromEnded || outgoingEl.ended)) advance(1, true)
      return
    }

    if (preparedGeneration !== ownPrepGen || activeDeckKey !== outgoingKey) {
      if (activeDeckKey === outgoingKey) {
        const wasStarting = transitionStarting
        transitionStarting = false
        if (wasStarting || (!preparedKey && !fadingOutDeckKey)) resetDeckElement(incomingEl)
        if (wasStarting && wantsPlayback && (fromEnded || outgoingEl.ended)) advance(1, true)
      }
      return
    }
    if (!transitionStarting || !wantsPlayback || (!fromEnded && !playing.value && !outgoingEl.ended)) {
      transitionStarting = false
      resetDeckElement(incomingEl)
      invalidatePreparedNext()
      return
    }

    const samplePos = activeDur > 0 ? activeDur : Math.max(position.value, outgoingEl.currentTime)
    commitInstantDeckSwitch({
      outgoingKey,
      incomingKey,
      outgoingEl,
      incomingEl,
      targetEntry,
      targetIndex,
      targetStartsNewRound,
      targetRoundSnapshot,
      targetAsset,
      targetTrackDuration,
      activeDur,
      sampleOutgoing: !fromEnded,
      outgoingSamplePos: samplePos,
      logType: 'gapless-transition',
    })
  }

  async function startPreparedTransition() {
    if (preparedPlan?.kind === 'none') {
      await startGaplessTransition(false)
      return
    }
    if (
      transitionStarting
      || fadingOutDeckKey !== null
      || !playing.value
      || buffering.value
      || pendingSeekPosition !== null
      || pendingRestorePosition > 0
      || !preparedEntry
      || !preparedPlan
      || !preparedReady
      || sleepBlocksMixing.value
      || videoTransitionsBlocked(preparedEntry)
      || repeat.value === 'one'
    ) return

    const outgoingKey = activeDeckKey
    const incomingKey = otherDeckKey(outgoingKey)
    const outgoingEl = deckElement(outgoingKey)
    const incomingEl = deckElement(incomingKey)
    if (!outgoingEl || !incomingEl || !deckA || !deckB) return

    const activeDur = Number.isFinite(mediaLength(outgoingEl)) && mediaLength(outgoingEl) > 0 ? mediaLength(outgoingEl) : duration.value
    const basePlan = preparedPlan
    const hiddenAtTrigger = typeof document !== 'undefined' && document.hidden
    const preComp = compensateTransitionLatency(basePlan, outgoingEl.currentTime, activeDur, hiddenAtTrigger)

    const targetEntry = preparedEntry
    const targetIndex = preparedIndex
    const targetStartsNewRound = preparedStartsNewRound
    const targetRoundSnapshot = preparedRoundSnapshot
    const targetAsset = preparedAsset
    const targetTrackDuration = preparedDuration
    const ownPrepGen = preparedGeneration
    const ownSelection = selectionGeneration
    const originKey = preparedKey
    const originQueueId = preparedQueueId

    const lead = preComp.directCut ? 0 : incomingLead(preComp.effectivePlan)
    const startSec = preComp.incomingStartSec + lead
    if (Math.abs(incomingEl.currentTime - startSec) > 0.02) {
      const maxIn = Number.isFinite(mediaLength(incomingEl)) && mediaLength(incomingEl) > 0.5 ? mediaLength(incomingEl) - 0.5 : startSec
      incomingEl.currentTime = Math.max(0, Math.min(startSec, maxIn))
    }

    const plan = preComp.effectivePlan
    const initialRate = !preComp.directCut && plan.kind === 'beatmatch' && Math.abs(plan.initialPlaybackRate - 1) > 0.002
      ? plan.initialPlaybackRate
      : 1
    setPlaybackRate(incomingEl, initialRate)
    const hasWebAudio = typeof AudioContext !== 'undefined'
    incomingEl.volume = (hasWebAudio || preComp.directCut) ? volume.value : 0

    transitionStarting = true
    try {
      connectAudioDecks(deckA, deckB)
      if (!preComp.directCut) prepareMixGraph()
      await incomingEl.play()
    } catch {
      if (activeDeckKey !== outgoingKey) return
      const wasStarting = transitionStarting
      transitionStarting = false
      if (wasStarting || (!preparedKey && !fadingOutDeckKey)) resetDeckElement(incomingEl)
      if (wasStarting) cancelMixTransition(outgoingKey)
      if (wasStarting && preparedGeneration === ownPrepGen) {
        if (originKey) failedPreload = { key: originKey, queueId: originQueueId ?? undefined, generation: ownSelection }
        invalidatePreparedNext()
      }
      if (wasStarting && wantsPlayback && outgoingEl.ended) advance(1, true)
      return
    }

    if (preparedGeneration !== ownPrepGen || activeDeckKey !== outgoingKey) {
      if (activeDeckKey === outgoingKey) {
        const wasStarting = transitionStarting
        transitionStarting = false
        if (wasStarting || (!preparedKey && !fadingOutDeckKey)) resetDeckElement(incomingEl)
        if (wasStarting) cancelMixTransition(outgoingKey)
        if (wasStarting && wantsPlayback && outgoingEl.ended) advance(1, true)
      }
      return
    }
    if (!transitionStarting || !wantsPlayback || (!playing.value && !outgoingEl.ended) || (outgoingEl.paused && !outgoingEl.ended)) {
      transitionStarting = false
      resetDeckElement(incomingEl)
      cancelMixTransition(outgoingKey)
      invalidatePreparedNext()
      return
    }

    const postComp = compensateTransitionLatency(basePlan, outgoingEl.currentTime, activeDur, hiddenAtTrigger)
    // A beatmatch corrects small errors with its rate: a seek while playing would start late again.
    const resumeSec = postComp.incomingStartSec + lead
    if (Math.abs(incomingEl.currentTime - resumeSec) > (lead ? 0.12 : 0.02)) {
      const maxIn = Number.isFinite(mediaLength(incomingEl)) && mediaLength(incomingEl) > 0.5 ? mediaLength(incomingEl) - 0.5 : resumeSec
      incomingEl.currentTime = Math.max(0, Math.min(resumeSec, maxIn))
    }
    if (preComp.directCut || postComp.directCut || outgoingEl.ended) {
      const outgoingPos = activeDur > 0
        ? Math.min(activeDur, Math.max(position.value, outgoingEl.currentTime, basePlan.outgoingStartSec))
        : Math.max(position.value, outgoingEl.currentTime, basePlan.outgoingStartSec)
      commitInstantDeckSwitch({
        outgoingKey,
        incomingKey,
        outgoingEl,
        incomingEl,
        targetEntry,
        targetIndex,
        targetStartsNewRound,
        targetRoundSnapshot,
        targetAsset,
        targetTrackDuration,
        activeDur,
        sampleOutgoing: !outgoingEl.ended,
        outgoingSamplePos: outgoingPos,
        logType: 'mix-transition',
        logDetail: 'cut',
      })
      return
    }

    const finalPlan = postComp.effectivePlan

    transitionStarting = false
    stopBeatmatchRamp()
    const outgoingPos = activeDur > 0
      ? Math.min(activeDur, Math.max(position.value, finalPlan.outgoingStartSec))
      : Math.max(position.value, finalPlan.outgoingStartSec)
    telemetry.sample(outgoingPos, activeDur, playing.value && !buffering.value)
    void telemetry.checkpoint()

    const outgoingAnalysis = transitionTrackInput(currentEntry.value, 0).analysis, outgoingLevel = deckLevel(outgoingKey)
    scheduleMixTransition(outgoingKey, incomingKey, finalPlan)

    const startedAtMs = performance.now()
    if (finalPlan.durationSec > 0.01) {
      const outgoingTrack = describeEntry(currentEntry.value)
      const incomingTrack = describeEntry(targetEntry)
      const mode = effects.transitionMode
      if (outgoingTrack && incomingTrack && (mode === 'automix' || mode === 'crossfade')) {
        mixScene.value = {
          generation: ++mixSceneGeneration,
          durationSec: finalPlan.durationSec,
          mode,
          planKind: finalPlan.kind,
          outgoing: { ...outgoingTrack, mixAnalysis: outgoingTrack.mixAnalysis ?? transitionTrackInput(currentEntry.value, 0).analysis ?? undefined },
          incoming: { ...incomingTrack, mixAnalysis: incomingTrack.mixAnalysis ?? transitionTrackInput(targetEntry, 0).analysis ?? undefined },
          startedAtMs,
        }
      }
    }

    if (!hasWebAudio) {
      const durationMs = Math.max(1, finalPlan.durationSec * 1000)
      clearInterval(fallbackMixTimer)
      fallbackMixTimer = setInterval(() => {
        const p = Math.min(1, Math.max(0, (performance.now() - startedAtMs) / durationMs))
        const gains = equalPowerGains(p, finalPlan.outCurvePower, finalPlan.inCurvePower, finalPlan.outHold)
        outgoingEl.volume = Math.max(0, Math.min(1, volume.value * gains.outGain))
        incomingEl.volume = Math.max(0, Math.min(1, volume.value * gains.inGain))
        if (p >= 1) {
          clearInterval(fallbackMixTimer)
          fallbackMixTimer = undefined
        }
      }, 30)
    }

    clearPreparedFields()
    if (targetStartsNewRound && targetRoundSnapshot) queue.value = targetRoundSnapshot
    index.value = targetIndex

    fadingOutDeckKey = outgoingKey
    setActiveDeckElement(incomingKey)
    applyDeckNormalization(targetEntry, incomingKey)
    currentAsset = targetAsset
    startedCurrent = true
    buffering.value = false
    playing.value = true
    error.value = ''
    pendingRestorePosition = 0
    pendingSeekPosition = null
    seekAttempts = 0
    selectionGeneration++
    failedTracks.clear()
    loadedVideo.value = videoShownFor(targetEntry)

    const incomingPos = Math.max(0, incomingEl.currentTime > 0 || finalPlan.incomingStartSec <= 0 ? incomingEl.currentTime : finalPlan.incomingStartSec)
    const incomingDur = Number.isFinite(mediaLength(incomingEl)) && mediaLength(incomingEl) > 0 ? mediaLength(incomingEl) : (targetTrackDuration || 0)
    duration.value = incomingDur
    position.value = incomingPos
    syncYoutubeDuration(targetEntry, incomingDur)

    telemetry.select(targetEntry)
    if (incomingPos > 0) telemetry.reset(incomingPos, true)
    updateMediaMetadata()
    updateMediaPosition()
    registerMediaActions()
    void persist()
    log('mix-transition', mixLogText(finalPlan, outgoingAnalysis, transitionTrackInput(targetEntry, 0).analysis, postComp.latencySec, outgoingLevel))

    const targetRate = finalPlan.targetPlaybackRate || 1
    if (finalPlan.kind === 'beatmatch' && Math.abs(initialRate - targetRate) > 0.002) {
      const audioNow = audioClockTime()
      const useAudioClock = audioNow !== null
      beatmatchState = {
        deck: incomingKey,
        initialRate,
        targetRate,
        startedAt: useAudioClock ? audioNow : performance.now() / 1000,
        useAudioClock,
        holdSec: finalPlan.rateHoldSec,
        recoverSec: finalPlan.rateRecoverSec,
        align: { outgoing: outgoingKey, plan: basePlan, untilSec: Math.max(0.6, finalPlan.durationSec / 4), offsets: [] },
      }
      beatmatchTimer = setInterval(stepBeatmatch, BEATMATCH_TICK_MS)
    }

    clearTimeout(transitionFinishTimer)
    transitionFinishTimer = setTimeout(() => {
      completeActiveTransition(outgoingKey, incomingKey)
    }, finalPlan.durationSec * 1000 + 80)
  }

  function maybeTriggerPreparedTransition(activeEl: HTMLAudioElement, activeDur: number) {
    if (
      !preparedEntry
      || !preparedPlan
      || !preparedReady
      || !playing.value
      || buffering.value
      || transitionStarting
      || fadingOutDeckKey !== null
      || sleepBlocksMixing.value
      || videoTransitionsBlocked(preparedEntry)
      || repeat.value === 'one'
    ) return

    const rate = Number.isFinite(activeEl.playbackRate) && activeEl.playbackRate > 0 ? activeEl.playbackRate : 1
    if (preparedPlan.kind === 'none') {
      const remaining = (activeDur - activeEl.currentTime) / rate
      if (remaining <= GAPLESS_TRIGGER_WINDOW_SEC) {
        clearTimeout(transitionTriggerTimer); transitionTriggerTimer = undefined
        void startGaplessTransition(false)
      } else if (remaining <= 1.5) {
        const delayMs = remaining > 0.15
          ? (remaining - 0.1) * 1000
          : Math.max(4, (remaining - 0.04) * 1000)
        clearTimeout(transitionTriggerTimer)
        transitionTriggerTimer = setTimeout(() => {
          transitionTriggerTimer = undefined
          const el = activeAudio()
          if (!el) return
          const dur = Number.isFinite(mediaLength(el)) && mediaLength(el) > 0 ? mediaLength(el) : duration.value
          maybeTriggerPreparedTransition(el, dur)
        }, delayMs)
      }
      return
    }

    const timeUntilStart = (preparedPlan.outgoingStartSec - activeEl.currentTime) / rate
    if (timeUntilStart <= 0.015) {
      clearTimeout(transitionTriggerTimer); transitionTriggerTimer = undefined
      void startPreparedTransition()
    } else if (timeUntilStart <= 1.5 && activeDur - activeEl.currentTime >= 0.25) {
      prepareMixGraph()
      const delayMs = timeUntilStart > 0.12
        ? (timeUntilStart - 0.08) * 1000
        : Math.max(4, (timeUntilStart - 0.008) * 1000)
      clearTimeout(transitionTriggerTimer)
      transitionTriggerTimer = setTimeout(() => {
        transitionTriggerTimer = undefined
        const el = activeAudio()
        if (!el) return
        const dur = Number.isFinite(mediaLength(el)) && mediaLength(el) > 0 ? mediaLength(el) : duration.value
        maybeTriggerPreparedTransition(el, dur)
      }, delayMs)
    }
  }

  /** Safety net for a song without cues: listens to its level and brings the prepared song in when it goes quiet. */
  function watchEnding(entry: PlaybackEntry | null, durationSec: number) {
    if (!entry) { stopWatchingEnding(); return }
    if (ending?.entry === entry && ending.durationSec === durationSec) return
    ending = { entry, durationSec, watch: new EndingWatch(durationSec), heard: false, last: 0 }
    endingTimer ??= setInterval(stepEnding, ENDING_SAMPLE_MS)
  }
  function stopWatchingEnding() {
    clearInterval(endingTimer); endingTimer = undefined
    ending = null
  }
  function stepEnding() {
    const el = activeAudio()
    if (!ending || !el || currentEntry.value !== ending.entry) { stopWatchingEnding(); return }
    if (!playing.value || buffering.value || el.seeking || transitionStarting || fadingOutDeckKey !== null) return
    const level = deckLevel(activeDeckKey), at = el.currentTime
    if (level === null) return
    if (Math.abs(at - ending.last) > 1.5) ending.heard = false
    ending.last = at
    if (ending.watch.sample(at, level)) ending.heard = true
    if (!ending.heard || !preparedReady || !preparedPlan?.watchEnding) return
    preparedPlan = watchedEndingPlan(preparedPlan, at, ending.durationSec)
    void startPreparedTransition()
  }

  function maybePreloadOrTransition() {
    if (
      !deckA
      || !deckB
      || !playing.value
      || buffering.value
      || pendingSeekPosition !== null
      || pendingRestorePosition > 0
      || fadingOutDeckKey !== null
      || transitionStarting
    ) return

    if (sleepBlocksMixing.value || videoTransitionsBlocked() || repeat.value === 'one') {
      if (preparedKey) invalidatePreparedNext()
      return
    }

    const activeEl = activeAudio()
    const curEntry = currentEntry.value
    if (!activeEl || !curEntry || activeEl.seeking) return
    const activeDur = Number.isFinite(mediaLength(activeEl)) && mediaLength(activeEl) > 0 ? mediaLength(activeEl) : duration.value
    if (!Number.isFinite(activeDur) || activeDur <= 1.0) return

    const candidate = findNextAutomatic()
    if (!candidate || videoTransitionsBlocked(candidate.entry)) {
      if (preparedKey) invalidatePreparedNext()
      return
    }

    analyzeStreams(curEntry, candidate.entry)
    const candidateKey = playbackKey(candidate.entry)
    const candidateDur = candidate.track?.duration
      || (candidate.entry.source === 'local' ? library.trackMap.get(candidate.entry.trackId)?.duration : songDuration(candidate.entry.song))
      || 0
    const nextDur = preparedKey === candidateKey && preparedQueueId === (candidate.entry.queueId ?? null) && preparedDuration > 0
      ? preparedDuration
      : candidateDur

    const plan = computeTransitionPlan(
      transitionTrackInput(curEntry, activeDur),
      transitionTrackInput(candidate.entry, nextDur),
      transitionPlanOptions(candidate.entry),
    )

    watchEnding(plan.watchEnding ? curEntry : null, activeDur)

    const pos = activeEl.currentTime
    const remaining = activeDur - pos
    const preloadAt = Math.max(0, plan.outgoingStartSec - plan.preloadLeadSec)
    const startsNewRound = !!candidate.nextRound

    if (
      preparedKey === candidateKey
      && preparedQueueId === (candidate.entry.queueId ?? null)
      && preparedIndex === candidate.index
      && preparedStartsNewRound === startsNewRound
    ) {
      preparedPlan = plan
      maybeTriggerPreparedTransition(activeEl, activeDur)
      return
    }

    if (remaining < 0.2 || (pos < preloadAt && remaining > plan.preloadLeadSec + 2)) return

    if (
      failedPreload
      && failedPreload.key === candidateKey
      && failedPreload.queueId === candidate.entry.queueId
      && failedPreload.generation === selectionGeneration
    ) return

    invalidatePreparedNext()
    const asset = chooseAsset(candidate.entry)
    if (!asset) return

    const standbyKey = otherDeckKey(activeDeckKey)
    const standbyEl = deckElement(standbyKey)
    if (!standbyEl) return

    clearTimeout(cancelFadePauseTimer); cancelFadePauseTimer = undefined
    const ownGen = ++preparedGeneration
    preparedEntry = candidate.entry
    preparedKey = candidateKey
    preparedQueueId = candidate.entry.queueId ?? null
    preparedIndex = candidate.index
    preparedStartsNewRound = startsNewRound
    preparedRoundSnapshot = candidate.nextRound
    preparedPlan = plan
    preparedAsset = asset
    preparedDuration = nextDur
    preparedReady = false
    preparedSeekPending = plan.kind !== 'none' && incomingStart(plan) > 0.05 ? incomingStart(plan) : null
    preparedSeekAttempts = 0

    standbyEl.pause()
    setPlaybackRate(standbyEl, 1)
    standbyEl.volume = volume.value
    standbyEl.preload = 'auto'
    applyDeckNormalization(candidate.entry, standbyKey, ownGen)
    standbyEl.src = mediaUrl(asset)
    standbyEl.load()
  }

  function loadCurrent(autoplay: boolean, restorePosition = 0) {
    const audio = activeAudio()
    if (!audio || !current.value) return false
    cancelRecovery()
    abortActiveTransition(true)
    invalidatePreparedNext()
    setActiveAudioDeck(activeDeckKey)
    setPlaybackRate(audio, 1)
    audio.volume = volume.value
    audio.preload = 'metadata'
    applyNormalization()
    if (autoplay && deckA && deckB) connectAudioDecks(deckA, deckB)
    selectionGeneration++
    telemetry.reset(restorePosition)
    wantsPlayback = autoplay
    startedCurrent = false
    pendingSeekPosition = null
    seekAttempts = 0
    error.value = ''
    loadedVideo.value = videoShownFor(currentEntry.value)
    if (videoMode.value && currentEntry.value?.source === 'youtube') {
      void resolveVideo(currentEntry.value.song)
      // Look ahead so the next song can start as its video.
      const next = queue.value[automaticStart.value]
      if (next?.source === 'youtube') void resolveVideo(next.song)
    }
    if (current.value.source === 'youtube' && !autoplay) {
      currentAsset = ''
      pendingRestorePosition = restorePosition
      position.value = restorePosition
      duration.value = loadedVideo.value?.kind === 'counterpart' && loadedVideo.value.duration ? loadedVideo.value.duration : current.value.duration
      buffering.value = false
      audio.removeAttribute('src')
      audio.load()
      updateMediaMetadata()
      void persist()
      return true
    }
    const asset = chooseAsset()
    if (!asset) {
      audio.removeAttribute('src'); audio.load()
      error.value = current.value.source === 'youtube' ? t('alerts.playback.youtubeNeedsConnection')
        : t(library.connected ? 'alerts.playback.preparing' : 'alerts.playback.notDownloaded')
      playing.value = false
      buffering.value = false
      log('unavailable')
      return false
    }
    currentAsset = asset
    pendingRestorePosition = restorePosition
    position.value = restorePosition
    duration.value = loadedVideo.value?.kind === 'counterpart' && loadedVideo.value.duration ? loadedVideo.value.duration : current.value.duration
    buffering.value = autoplay
    updateMediaMetadata()
    audio.src = mediaUrl(asset)
    // Keep play() in the original user gesture. Offline reads happen in the service worker.
    if (autoplay) requestPlay(!!loadedVideo.value?.videoId && expanded.value && !document.hidden)
    void persist()
    return true
  }

  /** The media element hides the HTTP answer, so ask the proxy why the stream failed. */
  async function streamFailure(url: string): Promise<PlaybackFailure> {
    const controller = new AbortController(), timeout = setTimeout(() => controller.abort(), 20000)
    try {
      const response = await fetch(url, { headers: { Range: 'bytes=0-0' }, cache: 'no-store', signal: controller.signal })
      // The stream answers now: the failure was a cut.
      if (response.ok) { void response.body?.cancel(); return { status: null } }
      const data = (await response.json().catch(() => null) as { data?: PlaybackFailure } | null)?.data
      return { ...data, status: response.status }
    } catch { return { status: null } } finally { clearTimeout(timeout) }
  }
  const recoveryTarget = () => sleepDue() ? null : recovery.nextIndex(index.value, queue.value.map(playbackKey), repeat.value === 'one')
  function stopAfterFailure() {
    recoveryPending = false
    wantsPlayback = false; playing.value = false; buffering.value = false
    activeAudio()?.pause()
    void activity()
  }
  async function recoverStream(entry: PlaybackEntry & { source: 'youtube' }, url: string) {
    cancelRecovery()
    const own = recoveryGeneration, id = playbackKey(entry)
    const at = pendingSeekPosition ?? (pendingRestorePosition || position.value)
    recoveryPending = true
    playing.value = true; buffering.value = true
    void activity()
    const failure = reachable.value && navigator.onLine ? await streamFailure(url) : { status: null }
    if (own !== recoveryGeneration) return
    const kind = classifyPlaybackFailure(failure)
    if (kind === 'access' || kind === 'other') {
      error.value = useAlertsStore().describe('play', failure)
      stopAfterFailure()
      return
    }
    const notice = kind === 'restriction' ? recovery.restricted(id, recoveryTarget() !== null)
      : recovery.transport(id, library.connected && navigator.onLine)
    recoveryNotice.value = notice
    log('recovery', `${notice.action}:${notice.number}`)
    if (notice.action !== 'skip' && notice.action !== 'retry') { stopAfterFailure(); return }
    recoveryTimer = setTimeout(() => {
      if (notice.action === 'skip') {
        const next = recoveryTarget()
        if (next === null) { recoveryNotice.value = { ...notice, action: 'end' }; stopAfterFailure(); return }
        index.value = next
        telemetry.select(queue.value[next]!)
        loadCurrent(true)
        return
      }
      if (!chooseAsset()) { recoveryNotice.value = recovery.transport(id, false); stopAfterFailure(); return }
      // The notice stays until the song plays.
      if (loadCurrent(true, at)) recoveryNotice.value = notice
    }, notice.action === 'skip' ? RECOVERY_SKIP_DELAY_MS : RECOVERY_RETRY_DELAYS_MS[notice.number - 1])
  }
  /** Pauses during a pending recovery: nothing is loaded, so the element emits no pause event. */
  function pauseRecovery() {
    if (!recoveryPending) return false
    cancelRecovery()
    stopAfterFailure()
    return true
  }

  function requestPlay(waitForPicture = false) {
    if (videoStart.value) return
    if (serverMaintenance) { error.value = t('alerts.playback.restarting'); void activity(); return }
    const audio = activeAudio()
    if (!audio || !current.value) return
    if (!audio.getAttribute('src') || audio.error) { loadCurrent(true, position.value); return }
    wantsPlayback = true
    error.value = ''
    if (audio.readyState < 3) buffering.value = true
    const requestedSource = audio.getAttribute('src')
    if (deckA && deckB) connectAudioDecks(deckA, deckB)
    if (waitForPicture) { holdVideoStart(audio); return }
    void audio.play().catch((reason: DOMException) => {
      if (reason.name === 'AbortError' || activeAudio()?.getAttribute('src') !== requestedSource) return
      // The element's error event classifies a failed stream and decides what to do.
      if (reason.name !== 'NotAllowedError' && current.value?.source === 'youtube' && !currentAsset.startsWith('/api/assets/')) { log('play-rejected', reason.name); return }
      buffering.value = false
      playing.value = false
      error.value = reason.name === 'NotAllowedError' ? t('alerts.playback.tapToPlay')
        : current.value?.source === 'youtube' ? localAudioUnavailable() : t('alerts.playback.failed')
      log('play-rejected', reason.name)
    })
  }

  function playTracks(ids: string[], start = 0, context?: ListeningContext) {
    startQueue(ids.map(trackId => ({ source: 'local', trackId })), start, false, context)
  }

  /** `videoMode` starts tapped music videos as videos (their own audio is the clip's). */
  function playYouTube(songs: YouTubeSong[], start = 0, context?: ListeningContext, options: { videoMode?: boolean } = {}) {
    if (options.videoMode) for (const song of songs) if (song.videoType === 'OMV') void resolveVideo(song)
    startQueue(songs.map(song => ({ source: 'youtube', song })), start, false, context, !!options.videoMode)
  }

  /** A new queue keeps video mode only when it was started from videos; songs and albums start as songs. */
  function startQueue(entries: PlaybackEntry[], start: number, shuffled = false, context?: ListeningContext, asVideos = false) {
    if (!entries.length) return
    manualControl.value++
    abortActiveTransition(true)
    invalidatePreparedNext()
    videoMode.value = asVideos
    recovery.newQueue()
    activeAudio()?.pause()
    queue.value = identifyQueue(entries.map(({ context: _context, queueId: _queueId, ...entry }) => ({ ...entry, ...(context ? { context: { ...context } } : {}) })))
    originalQueue = [...queue.value]
    const nextMode: ShuffleMode = shuffled ? (shuffleMode.value === 'smart' ? 'smart' : 'shuffle') : 'off'
    if (shuffled) queue.value = orderPending(queue.value, -1, [], nextMode, mixAnalysisFor)
    index.value = Math.max(0, Math.min(start, entries.length - 1))
    telemetry.select(queue.value[index.value]!)
    shuffleMode.value = nextMode
    failedTracks.clear()
    loadCurrent(true)
    log('queue-started')
  }

  function toggle() {
    const audio = activeAudio()
    if (!audio || !current.value) return
    manualControl.value++
    if (pauseRecovery()) return
    // A pause during buffering never gets a 'playing' event to clear the flag.
    if (playing.value) {
      wantsPlayback = false
      abortActiveTransition(true)
      invalidatePreparedNext()
      audio.pause()
      buffering.value = false
    } else {
      failedTracks.clear()
      if (!audio.getAttribute('src') || audio.error || chooseAsset() !== currentAsset) loadCurrent(true, position.value)
      else requestPlay()
    }
  }

  function advance(direction: number, automatic = false) {
    const audio = activeAudio()
    if (!audio || !queue.value.length) return
    if (!automatic) manualControl.value++
    // The timer selects the next song even under repeat-one and leaves it paused; a manual skip only cancels a running fade.
    const sleep = automatic && sleepDue()
    if (sleep || (!automatic && sleepFade)) changeSleepTimer(null)
    if (!automatic) pauseRecovery()
    if (direction === -1 && position.value > 3) { seek(0); return }
    abortActiveTransition(true)
    invalidatePreparedNext()
    const start = automatic && !sleep ? automaticStart.value : Math.max(0, index.value + direction)
    if (start >= queue.value.length && repeat.value !== 'all') {
      wantsPlayback = false; audio.pause(); buffering.value = false; log('queue-ended'); return
    }
    audio.pause()
    for (const candidate of playbackCandidates(start)) {
      if (candidate.nextRound && candidate.index === 0) queue.value = candidate.nextRound
      index.value = candidate.index
      telemetry.select(candidate.entry)
      if (loadCurrent(!sleep)) { log('next-track'); if (sleep) void persist(); return }
      if (!automatic) return
    }
    audio.pause()
    buffering.value = false
    error.value = t('alerts.playback.queueUnavailable')
  }

  function seek(seconds: number) {
    const audio = activeAudio()
    if (!audio) return
    pauseRecovery()
    releaseVideoStart()
    abortActiveTransition(true)
    invalidatePreparedNext()
    telemetry.sample(audio.currentTime, mediaLength(audio), playing.value && !buffering.value)
    void telemetry.checkpoint()
    const target = Math.max(0, Math.min(Number.isFinite(duration.value) ? duration.value : 0, seconds))
    telemetry.reset(target)
    pendingSeekPosition = target
    seekAttempts = 0
    if (audio.readyState >= 2) {
      if (Math.abs(audio.currentTime - target) < 0.01) pendingSeekPosition = null
      else audio.currentTime = target
    } else pendingRestorePosition = target
    position.value = target
    manualControl.value++
    updateMediaPosition()
    log('seek')
    void persist()
  }

  function toggleShuffle() {
    if (!currentEntry.value) return
    invalidatePreparedNext()
    const nextMode = nextShuffleMode(shuffleMode.value)
    if (shuffleMode.value === 'off') originalQueue = [...queue.value]
    queue.value = orderPending(queue.value, index.value, originalQueue.map(entry => entry.queueId!), nextMode, mixAnalysisFor)
    shuffleMode.value = nextMode
    void persist()
    void maybePreloadOrTransition()
  }
  function moveInQueue(id: string, beforeId?: string) {
    invalidatePreparedNext()
    queue.value = reorderPending(queue.value, index.value, id, beforeId)
    if (!shuffle.value) originalQueue = [...queue.value]
    void persist()
    void maybePreloadOrTransition()
  }

  function cycleRepeat() {
    repeat.value = repeat.value === 'off' ? 'all' : repeat.value === 'all' ? 'one' : 'off'
    invalidatePreparedNext()
    if (repeat.value === 'one') abortActiveTransition(false)
    void persist()
    void maybePreloadOrTransition()
  }

  function setVolume(value: number) {
    if (sleepFade) changeSleepTimer(null)
    volume.value = Math.min(1, Math.max(0, value))
    const active = activeAudio()
    if (active && !fallbackMixTimer) active.volume = volume.value
    const standby = standbyAudio()
    if (standby && !fadingOutDeckKey && !fallbackMixTimer) standby.volume = volume.value
    void persist()
  }

  function enqueue(id: string, context?: ListeningContext) { enqueueEntry({ source: 'local', trackId: id, ...(context ? { context: { ...context } } : {}) }) }
  function enqueueYouTube(song: YouTubeSong, context?: ListeningContext) { enqueueEntry({ source: 'youtube', song, ...(context ? { context: { ...context } } : {}) }) }
  function enqueueEntry(entry: PlaybackEntry) {
    useAlertsStore().notify('success', t(queuePosition.value === 'next' ? 'player.addedNext' : 'player.addedToQueue'))
    const added: PlaybackEntry = { ...entry, queueId: crypto.randomUUID() }
    if (queuePosition.value === 'next' && queue.value[index.value]) {
      // Insert after the current track and after items previously added the same way, so they play in the order added.
      let at = index.value + 1
      while (at < queue.value.length && manualQueueIds.has(queue.value[at]!.queueId!)) at++
      queue.value.splice(at, 0, added)
      manualQueueIds.add(added.queueId!)
      const previous = queue.value[at - 1]!
      const originalAt = originalQueue.findIndex(item => item.queueId === previous.queueId)
      originalQueue.splice(originalAt === -1 ? originalQueue.length : originalAt + 1, 0, added)
    } else {
      queue.value.push(added)
      originalQueue.push(added)
    }
    invalidatePreparedNext()
    void persist()
    void maybePreloadOrTransition()
  }
  function jump(i: number) {
    if (i >= 0 && i < queue.value.length) {
      manualControl.value++
      abortActiveTransition(true)
      invalidatePreparedNext()
      activeAudio()?.pause()
      index.value = i
      telemetry.select(queue.value[i]!)
      failedTracks.clear()
      loadCurrent(true)
    }
  }
  function removeFromQueue(i: number) {
    if (i < 0 || i >= queue.value.length || i === index.value) return
    invalidatePreparedNext()
    const entry = queue.value[i]
    queue.value.splice(i, 1)
    const originalIndex = originalQueue.findIndex(item => item.queueId === entry?.queueId)
    if (originalIndex !== -1) originalQueue.splice(originalIndex, 1)
    if (i < index.value) index.value--
    void persist()
    void maybePreloadOrTransition()
  }

  function removeTrackById(id: string) {
    const matches = (entry: PlaybackEntry) => entry.source === 'local' && entry.trackId === id
    if (!queue.value.some(matches) && !originalQueue.some(matches)) return
    const currentRemoved = index.value >= 0 && index.value < queue.value.length && matches(queue.value[index.value]!)
    const removedBefore = queue.value.slice(0, Math.max(0, index.value)).filter(matches).length
    if (currentRemoved) {
      abortActiveTransition(true)
      invalidatePreparedNext()
      activeAudio()?.pause()
    } else {
      invalidatePreparedNext()
    }
    queue.value = queue.value.filter(entry => !matches(entry))
    originalQueue = originalQueue.filter(entry => !matches(entry))
    if (!queue.value.length) {
      index.value = -1
      playing.value = false
      buffering.value = false
      position.value = 0
      duration.value = 0
      const el = activeAudio()
      if (el) { el.removeAttribute('src'); el.load() }
      void persist()
      return
    }
    if (currentRemoved) {
      index.value = Math.min(index.value - removedBefore, queue.value.length - 1)
      telemetry.select(queue.value[index.value]!)
      failedTracks.clear()
      loadCurrent(false)
    } else {
      index.value = Math.max(0, index.value - removedBefore)
      void persist()
      void maybePreloadOrTransition()
    }
  }

  function createDeckElement(id: AudioDeckId) {
    const el = new Audio()
    el.volume = volume.value
    el.hidden = true
    el.dataset.testid = id === 'a' ? 'audio-engine' : 'audio-engine-standby'
    el.crossOrigin = 'anonymous'
    document.body.appendChild(el)
    el.preload = 'metadata'
    el.setAttribute('playsinline', '')
    return el
  }

  async function initialize() {
    if (deckA) return
    const effectsReady = effects.initialize()
    for (const [id, db] of await readLocal<unknown>('youtube-loudness').then(parseLoudness).catch(() => new Map<string, number>())) rememberLoudness(youtubeLoudness, id, db)
    // The toggle and the local track's measurement (it arrives after a scan) both change the current gain.
    watch([() => effects.normalize, () => library.trackMap.get((currentEntry.value as { trackId?: string } | undefined)?.trackId ?? '')?.loudness], applyNormalization)
    watch(() => effects.transitionMode, (mode) => {
      if (mode === 'off') analyzeStreams()
      failedPreload = null
      invalidatePreparedNext()
      if (mode === 'off') abortActiveTransition(false)
      void maybePreloadOrTransition()
    })
    watch([() => effects.crossfadeSeconds, () => effects.smartDuration], () => {
      failedPreload = null
      invalidatePreparedNext()
      void maybePreloadOrTransition()
    })
    const updateInternet = () => { internet.value = navigator.onLine }
    updateInternet(); window.addEventListener('online', updateInternet); window.addEventListener('offline', updateInternet)
    watchVideoNetwork()
    void readLocal<boolean>('video-metered-consent').then(stored => { if (stored === true) changeVideoAccess(() => { videoConsent.value = true }) }).catch(() => {})
    clientId = await readLocal<string>('clientId') || crypto.randomUUID()
    await writeLocal('clientId', clientId)
    await telemetry.initialize(clientId)
    events.value = await localDatabase().events.orderBy('at').toArray().catch(() => [])
    deckA = createDeckElement('a')
    deckB = createDeckElement('b')
    activeDeckKey = 'a'
    const reduced = matchMedia('(prefers-reduced-motion: reduce)')
    const updateAmbient = () => ambientAnalysis(expanded.value && playing.value && appearance.effects && !document.hidden && !reduced.matches)
    watch([expanded, playing, () => appearance.effects], updateAmbient)
    document.addEventListener('visibilitychange', updateAmbient); reduced.addEventListener('change', updateAmbient)
    const sessionNavigator = navigator as Navigator & { audioSession?: { type: string } }
    if (sessionNavigator.audioSession) { try { sessionNavigator.audioSession.type = 'playback' } catch { /* Experimental API. */ } }

    const bindDeckEvents = (id: AudioDeckId, el: HTMLAudioElement) => {
      el.addEventListener('play', () => {
        if (id !== activeDeckKey || videoStart.value) return
        registerMediaActions()
        playing.value = true; activity(); log('play'); if (navigator.mediaSession) navigator.mediaSession.playbackState = 'playing'
      })
      el.addEventListener('pause', () => {
        if (id !== activeDeckKey || videoStart.value || !el.paused) return
        clearTimeout(confirmTimer)
        mixScene.value = null
        if (beatmatchState?.deck === id) stopBeatmatchRamp(true)
        telemetry.sample(el.currentTime, mediaLength(el), false); void telemetry.checkpoint(); playing.value = false; activity(); log('pause'); void persist(); if (navigator.mediaSession) navigator.mediaSession.playbackState = 'paused'
      })
      el.addEventListener('playing', () => {
        if (id !== activeDeckKey || videoStart.value) return
        recoveryNotice.value = null
        clearTimeout(confirmTimer)
        if (recovery.needsConfirmation) confirmTimer = setTimeout(() => { if (playing.value && !buffering.value) recovery.confirmed() }, RECOVERY_CONFIRM_MS)
        registerMediaActions()
        updateAmbient()
        telemetry.sample(el.currentTime, mediaLength(el), true); startedCurrent = true; buffering.value = false; failedTracks.clear(); log('playing')
        void maybePreloadOrTransition()
      })
      el.addEventListener('waiting', () => {
        if (id !== activeDeckKey) return
        clearTimeout(confirmTimer)
        telemetry.sample(el.currentTime, mediaLength(el), false); buffering.value = true; log('waiting')
      })
      el.addEventListener('seeking', () => {
        if (id !== activeDeckKey) return
        telemetry.reset(el.currentTime)
      })
      el.addEventListener('durationchange', () => {
        if (id === activeDeckKey) syncDuration()
        else if (id === preparedDeckKey()) syncStandbyDuration(el)
      })
      el.addEventListener('loadedmetadata', () => {
        if (id === activeDeckKey) {
          registerMediaActions()
          syncDuration()
          if ((pendingRestorePosition || pendingSeekPosition !== null) && Number.isFinite(duration.value)) {
            const target = Math.min(pendingSeekPosition ?? pendingRestorePosition, duration.value)
            pendingSeekPosition = Math.abs(el.currentTime - target) < 0.01 ? null : target
            position.value = target
            pendingRestorePosition = 0
            applyPendingSeek()
          }
          updateMediaPosition()
          void maybePreloadOrTransition()
        } else if (id === preparedDeckKey()) {
          syncStandbyDuration(el)
          applyPreparedSeek()
          checkStandbyReady(el)
        }
      })
      el.addEventListener('loadeddata', () => {
        if (id === activeDeckKey) applyPendingSeek()
        else if (id === preparedDeckKey()) { applyPreparedSeek(); checkStandbyReady(el) }
      })
      el.addEventListener('canplay', () => {
        if (id === activeDeckKey) { applyPendingSeek(); videoAudioReady(el); void maybePreloadOrTransition() }
        else if (id === preparedDeckKey()) { applyPreparedSeek(); checkStandbyReady(el) }
      })
      el.addEventListener('progress', () => {
        if (id === activeDeckKey) applyPendingSeek()
      })
      el.addEventListener('timeupdate', () => {
        if (id !== activeDeckKey) return
        // Safari can emit a zero timeupdate while an asynchronous seek is pending.
        // Keep the requested position in the snapshot until the seek completes.
        if (pendingRestorePosition || pendingSeekPosition !== null) return
        const length = mediaLength(el)
        // A doubled length goes on in silence after the song: end it where the song does.
        if (length < el.duration && el.currentTime >= length + DOUBLED_LENGTH_END_MARGIN_SEC) {
          position.value = length
          if (el.paused) return
          el.pause(); onEnded(); return
        }
        position.value = length < el.duration ? Math.min(el.currentTime, length) : el.currentTime
        telemetry.sample(el.currentTime, length, playing.value && !buffering.value && !el.seeking)
        if (sleepTimer.value?.kind === 'at') sleepTick()
        if (Date.now() - lastSaved > 2500) { lastSaved = Date.now(); void persist(); updateMediaPosition() }
        void maybePreloadOrTransition()
      })
      el.addEventListener('seeked', () => {
        if (id === activeDeckKey) {
          if (pendingSeekPosition !== null && Math.abs(el.currentTime - pendingSeekPosition) > 0.5) { applyPendingSeek(); return }
          pendingSeekPosition = null
          videoAudioReady(el)
          telemetry.reset(el.currentTime, !el.paused && !buffering.value)
          position.value = el.currentTime
          updateMediaPosition()
          void persist()
          void maybePreloadOrTransition()
        } else if (id === preparedDeckKey()) {
          if (preparedSeekPending !== null && Math.abs(el.currentTime - preparedSeekPending) > 0.5) { applyPreparedSeek(); return }
          preparedSeekPending = null
          checkStandbyReady(el)
        }
      })
      const onEnded = () => {
        if (id === fadingOutDeckKey) {
          completeActiveTransition(id, activeDeckKey, 180)
          return
        }
        if (id !== activeDeckKey) return
        telemetry.sample(el.currentTime, mediaLength(el), false); void telemetry.checkpoint()
        if (transitionStarting) return
        if (!wantsPlayback) { mixScene.value = null; return }
        // Some native decoders report completion without ever starting playback.
        // Keep that failure on the selected song instead of exhausting the queue.
        if (!startedCurrent) {
          abortActiveTransition(true)
          invalidatePreparedNext()
          wantsPlayback = false; el.pause(); playing.value = false; buffering.value = false
          error.value = t('alerts.playback.notStarted')
          activity(); log('premature-ended', JSON.stringify({ source: current.value?.source, readyState: el.readyState, duration: mediaLength(el), currentTime: el.currentTime })); return
        }
        if (!sleepDue() && preparedEntry && preparedReady && preparedPlan?.kind === 'none' && !videoTransitionsBlocked(preparedEntry) && repeat.value !== 'one') {
          log('ended')
          void startGaplessTransition(true)
          return
        }
        log('ended'); advance(1, true)
      }
      el.addEventListener('ended', onEnded)
      el.addEventListener('error', () => {
        if (id === fadingOutDeckKey) {
          completeActiveTransition(id, activeDeckKey, 180)
          return
        }
        if (id === preparedDeckKey() && el.getAttribute('src')) {
          handlePreparedError(el)
          return
        }
        if (id !== activeDeckKey) return
        telemetry.sample(el.currentTime, mediaLength(el), false); void telemetry.checkpoint()
        buffering.value = false
        const entry = currentEntry.value
        const track = entry?.source === 'local' ? library.trackMap.get(entry.trackId) : undefined
        if (!wantsPlayback) { mixScene.value = null; log('restore-unavailable'); return }
        abortActiveTransition(true)
        invalidatePreparedNext()
        if (entry?.source === 'youtube' && currentAsset.startsWith('/api/assets/')) {
          void downloads.invalidate(playbackKey(entry))
          error.value = localAudioUnavailable()
          wantsPlayback = false; playing.value = false; activity(); log('youtube-local-unavailable'); return
        }
        if (track?.mobile && currentAsset === track.original.id && track.mobile.id !== currentAsset) {
          currentAsset = track.mobile.id
          el.src = mediaUrl(currentAsset)
          requestPlay()
          log('mobile-fallback')
          return
        }
        log('media-error', JSON.stringify({ source: current.value?.source, code: el.error?.code,
          message: el.error?.message, readyState: el.readyState, networkState: el.networkState, startedCurrent }))
        if (entry?.source === 'youtube') { void recoverStream(entry, currentAsset); return }
        if (entry) failedTracks.add(playbackKey(entry))
        if (failedTracks.size < queue.value.length && index.value < queue.value.length - 1) advance(1, true)
        else { error.value = t('alerts.playback.failed'); playing.value = false; activity() }
      })
    }

    bindDeckEvents('a', deckA)
    bindDeckEvents('b', deckB)

    mediaActions = {
      play: () => requestPlay(),
      pause: () => { if (pauseRecovery()) return; wantsPlayback = false; abortActiveTransition(true); invalidatePreparedNext(); activeAudio()?.pause() },
      nexttrack: () => advance(1), previoustrack: () => advance(-1),
      seekto: details => seek(details.seekTime || 0),
    }
    registerMediaActions()

    let tabSnapshot: PlaybackSnapshotV3 | undefined
    try { const value = sessionStorage.getItem(tabResumeKey); if (value) tabSnapshot = JSON.parse(value) } catch { /* Normal restoration uses IndexedDB. */ }
    const stored = tabSnapshot ?? await readLocal<PlaybackSnapshot | PlaybackSnapshotV2 | PlaybackSnapshotV3>('playback')
    if (stored) await restoreSession(stored)
    await effectsReady
    if (tabSnapshot) cancelTabCheckpoint()
    watch(() => {
      const entry = currentEntry.value
      return entry?.source === 'youtube' ? library.youtubeSongMap.get(entry.song.videoId)?.localAudio?.asset.id : undefined
    }, id => {
      const entry = currentEntry.value
      const active = activeAudio()
      if (!id || entry?.source !== 'youtube' || currentAsset !== youtubeStreamUrl(entry.song.videoId) || !active?.getAttribute('src')) return
      const resume = wantsPlayback, at = active.currentTime
      abortActiveTransition(true)
      invalidatePreparedNext()
      active.pause()
      loadCurrent(resume, at)
      log('youtube-downloaded')
    })
    watch([buffering, () => library.importing, () => Object.values(downloads.records).some(record => ['preparing', 'queued', 'downloading'].includes(record.state))], activity)
    document.addEventListener('toggle', event => { if (event.target instanceof HTMLDialogElement) void activity() }, true)
    // The 10 s heartbeat also keeps the server's 90 s client expiry from dropping a live page.
    activity(); setInterval(activity, 10000)
    setInterval(() => {
      const active = activeAudio()
      if (active) telemetry.sample(active.currentTime, mediaLength(active), !active.paused && !active.seeking && !buffering.value)
      void telemetry.checkpoint()
    }, 10000)
    document.addEventListener('visibilitychange', () => {
      const active = activeAudio()
      if (active) telemetry.sample(active.currentTime, mediaLength(active), !active.paused && !active.seeking && !buffering.value)
      void telemetry.checkpoint(); log('visibility'); void persist()
      // On navigation WebKit dispatches hidden just before pagehide. The closing beacon
      // must be the only update then. Background playback keeps its regular heartbeat.
      if (document.visibilityState === 'visible') void activity()
    })
    window.addEventListener('pagehide', () => {
      const active = activeAudio()
      if (active) telemetry.sample(active.currentTime, mediaLength(active), !active.paused && !active.seeking && !buffering.value)
      void telemetry.checkpoint()
      void persist()
      if (clientId) navigator.sendBeacon('/api/activity', new Blob([JSON.stringify({ clientId: activityId, playing: false, closed: true })], { type: 'application/json' }))
    })
    // Space and the other keyboard shortcuts live in app/plugins/shortcuts.client.ts.
  }

  async function exportDiagnostics() {
    const report = { ...useRuntimeConfig().public.release, exportedAt: new Date().toISOString(), userAgent: navigator.userAgent,
      standalone: matchMedia('(display-mode: standalone)').matches,
      serviceWorker: !!navigator.serviceWorker?.controller, persistentStorage: downloads.persistent,
      // Time from launch to the revealed library, to decide whether a phone cold start needs a lighter splash.
      startupMs: Math.round(performance.getEntriesByName('openfy:startup')[0]?.duration ?? -1),
      viewport: { width: innerWidth, height: innerHeight, safeTop: getComputedStyle(document.documentElement).getPropertyValue('--safe-top').trim() },
      events: await localDatabase().events.orderBy('at').toArray(),
    }
    const url = URL.createObjectURL(new Blob([JSON.stringify(report, null, 2)], { type: 'application/json' }))
    const anchor = document.createElement('a')
    anchor.href = url; anchor.download = `openfy-prueba-${Date.now()}.json`; anchor.click()
    setTimeout(() => URL.revokeObjectURL(url), 30000)
  }

  async function restoreSession(snapshot: PlaybackSnapshot | PlaybackSnapshotV2 | PlaybackSnapshotV3) {
    const saved = restoreQueue(snapshot, library.trackMap)
    abortActiveTransition(true)
    invalidatePreparedNext()
    activeAudio()?.pause()
    recovery.newQueue()
    queue.value = saved.queue
    const byId = new Map(saved.queue.map(entry => [entry.queueId, entry]))
    originalQueue = saved.originalOrder.map(id => byId.get(id)!).filter(Boolean)
    index.value = saved.index
    repeat.value = saved.repeat
    shuffleMode.value = saved.shuffleMode ?? normalizeShuffleMode(undefined, saved.shuffle)
    setVolume(saved.volume)
    if (currentEntry.value) telemetry.select(currentEntry.value, true)
    loadCurrent(false, saved.position)
  }
  async function importSession(file: File) {
    try {
      const report = JSON.parse(await file.text()), snapshot = report?.playback ?? report
      const restoreLibrary = async () => {
        if (!report.library) return
        await $fetch('/api/library-backup', { method: 'POST', body: report.library, retry: 0 })
        await library.refresh()
      }
      if (report.library && report.playback == null) return await restoreLibrary()
      if (!Array.isArray(snapshot?.queue) || !Number.isInteger(snapshot.index) || !Number.isFinite(snapshot.position) ||
        !Number.isFinite(snapshot.volume) || !['off', 'all', 'one'].includes(snapshot.repeat) ||
        (snapshot.version !== undefined && ![2,3].includes(snapshot.version))) throw Error()
      if (snapshot.queue.some((entry: PlaybackEntry | string) => typeof entry === 'string' ? snapshot.version !== undefined :
        !entry || !snapshot.version || (entry.source === 'local' ? !entry.trackId : entry.source !== 'youtube' || !entry.song?.videoId))) throw Error()
      await restoreLibrary()
      await restoreSession(snapshot)
      if (typeof report.preferences?.effects === 'boolean') appearance.effects = report.preferences.effects
      // Older sessions have no theme fields or use the closed lilac-* ids; unknown values keep the current choice.
      const importedTheme = migrateThemeId(report.preferences?.theme, 'web')
      if (isThemeId(importedTheme)) appearance.theme = importedTheme
      if (report.preferences?.themeColors !== undefined) appearance.themeColors = normalizeThemeColors(report.preferences.themeColors)
      if (isThemeMode(report.preferences?.themeMode)) appearance.themeMode = report.preferences.themeMode
      await savePlayback()
    } catch { useAlertsStore().notify('error', t('alerts.session')) }
  }
  async function exportDesktopSession() {
    await savePlayback()
    const playlists = library.playlists.map(({ id, name, trackIds }) => ({ id, name, trackIds }))
    const favorites = [...library.tracks.filter(t => t.favorite).map(t => t.id),
      ...library.youtubeSongs.filter(s => s.favorite).map(s => 'youtube:' + s.song.videoId)]
    const ids = new Set([...favorites, ...playlists.flatMap(p => p.trackIds)])
    const songs = library.youtubeSongs.filter(s => ids.has('youtube:' + s.song.videoId)).map(s => s.song)
    const report = { version: 1, library: { favorites, playlists, songs, savedAlbums: library.savedAlbums }, exportedAt: new Date().toISOString(),
      playback: await readLocal<PlaybackSnapshotV3>('playback'),
      preferences: { effects: appearance.effects, theme: appearance.theme, themeMode: appearance.themeMode, themeColors: appearance.themeColors } }
    const url = URL.createObjectURL(new Blob([JSON.stringify(report, null, 2)], { type: 'application/json' }))
    const anchor = document.createElement('a')
    anchor.href = url; anchor.download = 'openfy-sesion-escritorio.json'; anchor.click()
    setTimeout(() => URL.revokeObjectURL(url), 30000)
  }

  /** Playback clock read every frame by per-word lyrics; timeupdate alone is too coarse for a word sweep. */
  function livePosition() {
    const audio = activeAudio()
    return pendingSeekPosition ?? (audio && !audio.seeking ? audio.currentTime : position.value)
  }
  return { message, recoveryNotice, canRetry, dismissMessage, livePosition, activeAudio, mixScene, mixSceneElapsedSec, mixesTransitions, sleepTimer, sleepRemaining, setSleepTimer, setSleepTimerEndOfTrack, cancelSleepTimer, videoMode, videoStart, releaseVideoStart, videoCaptions, videoResolving, videoMatches, videoMisses, failedVideoIds, loadedVideo, videoNetwork, videoAccess: videoAccessState, authorizeMeteredVideo, setVideoMode, resolveVideo, isVideoResolved, shouldRequestVideo, resolveQueueVideos, pruneQueuedVideoResolutions, markVideoFailed,
    currentVideoMatch: computed(() => videoMatch(currentEntry.value)), queue, queueTracks, upcoming, nextRound, jumpToNextRound, nextAutomatic, moveInQueue, persist, savePlayback, checkpointTab, cancelTabCheckpoint, readyForUpdate, index, position, duration, playing, buffering, repeat, shuffle, shuffleMode, volume, error, expanded, queueOpen, current, events, songDuration,
    initialize, manualControl, playTracks, playYouTube, playEntries: (entries: PlaybackEntry[], start = 0, context?: ListeningContext) => startQueue(entries, start, false, context),
    playCollection: (entries: PlaybackEntry[], options: { shuffle?: boolean; context?: ListeningContext } = {}) => startQueue(entries, 0, options.shuffle, options.context),
    toggle, advance, seek, toggleShuffle, queuePosition, setQueuePosition, cycleRepeat, setVolume, enqueue, enqueueYouTube, jump, removeFromQueue, removeTrackById, exportDiagnostics, exportDesktopSession, importSession }
})

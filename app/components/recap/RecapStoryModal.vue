<script setup lang="ts">
import '../../assets/recap.css'
import type { MotionArtResult, PlaybackEntry } from '../../../shared/types/music'
import type { RecapGroup, RecapSummary, RecapTrack } from '../../../shared/types/recap'
import { artworkUrl } from '../../../shared/utils/artwork'
import { loadArtwork } from '../../composables/useArtwork'
import { useMotionAllowed } from '../../composables/useMotionArt'
import { hasPrimedRecapAudio } from '../../composables/useRecapAudio'
import {
  RECAP_BRIDGE_PROTOCOL,
  formatPeriodLabel,
  mountRecapPlayer,
  shareOrDownloadPng,
  type RecapHostAdapter,
  type RecapPlayerController,
  type RecapPlayerToHostMessage,
} from '../../../recap-player/src/index'

const props = defineProps<{
  summary: RecapSummary
  open: boolean
  fallbackFocus?: HTMLElement | null
}>()

const emit = defineEmits<{
  close: []
}>()

const { t, resolvedLocale } = useI18n()
const appearance = useAppearanceStore()
const library = useLibraryStore()
const recap = useRecapStore()
const storyAudio = useRecapAudio()
const motionAllowed = useMotionAllowed()

const dialogRef = ref<HTMLElement>()
const hostRef = ref<HTMLElement>()

const systemReduced = useMediaQuery('(prefers-reduced-motion: reduce)')
const isReduced = computed(() => systemReduced.value || !appearance.effects || !appearance.effectiveMotionUi)
const periodLabel = computed(() =>
  formatPeriodLabel(props.summary.periodId, props.summary.partial, resolvedLocale.value, t),
)

// Motion art cache matching useMotionArt TTLs so requests do not repeat within a session.
const ABSENT_FOR_MS = 30 * 24 * 3_600_000
const UNMATCHED_FOR_MS = 24 * 3_600_000
const RETRY_AFTER_MS = 15 * 60_000
const motionCache = new Map<string, { url: string | null; retryAt: number }>()

let controller: RecapPlayerController | null = null
let motionAbort: AbortController | null = null
let motionGen = 0
let lastTrackKey: string | null = null
let lastDwellMs = 0
let lastCue: number | undefined
let lastPosition = 0
let closing = false
let reachedLastSlide = false

function startAudioFromGesture() {
  if (!storyAudio.started.value) {
    storyAudio.start()
  }
}

defineExpose({ startAudioFromGesture })

function playCurrentAudio() {
  return storyAudio.play(lastTrackKey, lastDwellMs || undefined, lastCue, lastPosition)
}

function syncAudioState() {
  controller?.receive({
    protocol: RECAP_BRIDGE_PROTOCOL,
    type: 'audioState',
    started: storyAudio.started.value,
    muted: storyAudio.muted.value,
  })
}

function handleToggleMute() {
  if (!storyAudio.started.value) {
    storyAudio.start()
    if (storyAudio.muted.value) {
      storyAudio.toggleMute()
    } else {
      void playCurrentAudio()
    }
  } else {
    storyAudio.toggleMute()
  }
  syncAudioState()
}

function playbackEntryForTrack(track: RecapTrack | null | undefined): PlaybackEntry | undefined {
  if (!track) return undefined
  if (track.item?.entry) return track.item.entry
  if (track.source === 'local') return { source: 'local', trackId: track.key }
  const videoId = track.key.replace(/^youtube:/, '')
  const saved = library.youtubeSongMap.get(videoId)
  if (saved) return { source: 'youtube', song: saved.song }
  return {
    source: 'youtube',
    song: {
      videoId,
      title: track.title,
      artists: [track.artist],
      album: track.album,
      artwork: track.artwork,
      duration: null,
    },
  }
}

function playbackEntryForGroup(group: RecapGroup | null | undefined): PlaybackEntry | undefined {
  if (!group) return undefined
  const match = [...props.summary.top.tracks, ...props.summary.discoveries.topNew]
    .find(tr => tr.key === group.trackKey)
  if (match) return playbackEntryForTrack(match)
  if (group.trackKey && !group.trackKey.startsWith('youtube:')) {
    return { source: 'local', trackId: group.trackKey }
  }
  if (group.trackKey?.startsWith('youtube:')) {
    const videoId = group.trackKey.slice(8)
    const saved = library.youtubeSongMap.get(videoId)
    if (saved) return { source: 'youtube', song: saved.song }
  }
  if (group.name && group.subtitle) {
    return {
      source: 'youtube',
      song: {
        videoId: group.trackKey?.replace(/^youtube:/, '') || '',
        title: group.name,
        artists: [group.subtitle],
        album: group.name,
        albumId: group.id,
        artwork: group.artwork,
        duration: null,
      },
    }
  }
  return undefined
}

function motionAlbumKey(entry: PlaybackEntry): string | undefined {
  if (entry.source === 'local') {
    const albumId = library.trackMap.get(entry.trackId)?.albumId
    return albumId ? `local:${albumId}` : undefined
  }
  return entry.song.album && entry.song.artists[0]
    ? `youtube:${entry.song.artists[0]}\n${entry.song.album}`.toLocaleLowerCase()
    : undefined
}

function replyMotion(slideId: string, trackKey: string | null, url: string | null) {
  controller?.receive({
    protocol: RECAP_BRIDGE_PROTOCOL,
    type: 'motionResolved',
    slideId,
    trackKey,
    url,
  })
}

async function resolveMotionArt(slideId: string, trackKey: string | null) {
  motionAbort?.abort()
  motionAbort = null
  const ownGen = ++motionGen
  const targetController = controller

  const entry = slideId === 'topTrack'
    ? playbackEntryForTrack(props.summary.top.tracks[0])
    : slideId === 'topAlbum'
      ? playbackEntryForGroup(props.summary.top.albums[0])
      : undefined
  const cacheKey = entry ? motionAlbumKey(entry) : undefined

  if (!props.open || !targetController || isReduced.value || !motionAllowed.value || !library.connected || !entry || !cacheKey) {
    replyMotion(slideId, trackKey, null)
    return
  }

  const cached = motionCache.get(cacheKey)
  if (cached && cached.retryAt > Date.now()) {
    replyMotion(slideId, trackKey, cached.url)
    return
  }
  motionCache.delete(cacheKey)

  const abort = new AbortController()
  motionAbort = abort
  try {
    const body = entry.source === 'local'
      ? { entry: { source: 'local', trackId: entry.trackId } }
      : { entry: { source: 'youtube', song: { artists: entry.song.artists, album: entry.song.album } } }
    const result = await $fetch<MotionArtResult>('/api/motion/resolve', {
      method: 'POST',
      body,
      retry: 0,
      signal: abort.signal,
    })
    const answer = result.status === 'ready'
      ? { url: result.url, retryAt: Infinity }
      : { url: null, retryAt: Date.now() + Math.max(1000, result.retryAfterMs || (result.status === 'none' ? ABSENT_FOR_MS : UNMATCHED_FOR_MS)) }
    motionCache.set(cacheKey, answer)
    if (ownGen === motionGen && props.open && controller === targetController) {
      replyMotion(slideId, trackKey, answer.url)
    }
  } catch (error) {
    if (abort.signal.aborted || ownGen !== motionGen || !props.open || controller !== targetController) return
    const failure = error as { data?: { data?: { retryAfterMs?: number } } }
    const retryAt = Date.now() + Math.max(1000, failure.data?.data?.retryAfterMs || RETRY_AFTER_MS)
    motionCache.set(cacheKey, { url: null, retryAt })
    replyMotion(slideId, trackKey, null)
  } finally {
    if (motionAbort === abort) motionAbort = null
  }
}

function base64ToBlob(base64: string, mime: string): Blob {
  const binary = atob(base64)
  const bytes = new Uint8Array(binary.length)
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i)
  }
  return new Blob([bytes], { type: mime || 'image/png' })
}

async function handleSharePng(msg: Extract<RecapPlayerToHostMessage, { type: 'sharePng' }>) {
  const targetController = controller
  try {
    const blob = base64ToBlob(msg.base64, msg.mime)
    await shareOrDownloadPng(blob, msg.filename, msg.title)
    if (controller === targetController) {
      targetController?.receive({
        protocol: RECAP_BRIDGE_PROTOCOL,
        type: 'shareResult',
        requestId: msg.requestId,
        ok: true,
      })
    }
  } catch {
    if (controller === targetController) {
      targetController?.receive({
        protocol: RECAP_BRIDGE_PROTOCOL,
        type: 'shareResult',
        requestId: msg.requestId,
        ok: false,
        error: t('recap.states.shareError'),
      })
    }
  }
}

function onPlayerMessage(msg: RecapPlayerToHostMessage) {
  switch (msg.type) {
    case 'slideChanged':
      motionAbort?.abort()
      motionAbort = null
      motionGen++
      lastTrackKey = msg.trackKey
      lastDwellMs = msg.contiguousDwellMs
      lastCue = msg.cue
      lastPosition = msg.positionMs ?? 0
      if (msg.index >= msg.total - 1 || msg.slideId === 'summary') {
        reachedLastSlide = true
      }
      void playCurrentAudio()
      if (controller?.getState().paused) {
        storyAudio.pause()
      }
      break
    case 'playbackPaused':
      if (msg.paused) storyAudio.pause()
      else storyAudio.resume()
      break
    case 'toggleMute':
      handleToggleMute()
      break
    case 'requestMotionArt':
      void resolveMotionArt(msg.slideId, msg.trackKey)
      break
    case 'sharePng':
      void handleSharePng(msg)
      break
    case 'seen':
      recap.markSeen(msg.periodId)
      break
    case 'close':
      closeDialog()
      break
  }
}

const webAdapter: RecapHostAdapter = {
  send: onPlayerMessage,
  audioUrl: key => storyAudio.audioUrl(key),
  resolveArtworkUrl: (raw, size) => artworkUrl(raw, size) ?? '',
  loadArtworkImage: (raw, size) => loadArtwork(raw, size),
}

function disposePlayer() {
  motionGen++
  motionAbort?.abort()
  motionAbort = null
  controller?.dispose()
  controller = null
}

function mountPlayer(initialSlideIndex = 0) {
  disposePlayer()
  if (!hostRef.value) return
  controller = mountRecapPlayer(hostRef.value, webAdapter, {
    summary: props.summary,
    locale: resolvedLocale.value,
    platform: 'web',
    reducedMotion: isReduced.value,
    initialSlideIndex,
    audioStarted: storyAudio.started.value,
    audioMuted: storyAudio.muted.value,
    capabilities: {
      share: true,
      motionArt: motionAllowed.value && !isReduced.value,
      audio: true,
      keyboardHints: true,
    },
  })
}

// Focus management and inert background
let previousFocus: HTMLElement | null = null
let lastTrigger: { element: HTMLElement; time: number } | null = null
let inertTarget: HTMLElement | null = null

function recordTrigger(event: Event) {
  const target = (event.target as Element | null)?.closest<HTMLElement>('button, a, [tabindex]')
  if (target && !dialogRef.value?.contains(target)) {
    lastTrigger = { element: target, time: performance.now() }
  }
}

function setBackgroundInert(active: boolean) {
  if (!import.meta.client) return
  if (active) {
    if (inertTarget) return
    const root = document.getElementById('__nuxt') ?? document.querySelector<HTMLElement>('.app-shell')
    if (root && !root.contains(dialogRef.value ?? null) && !root.inert) {
      root.inert = true
      inertTarget = root
    }
  } else if (inertTarget) {
    inertTarget.inert = false
    inertTarget = null
  }
}

function closeDialog() {
  if (closing || !props.open) return
  closing = true
  recap.markSeen(props.summary.periodId)
  motionGen++
  motionAbort?.abort()
  motionAbort = null
  void storyAudio.stop()
  setBackgroundInert(false)
  emit('close')
}

const overlayOpen = ref(false)
useOverlayHistory('recap-story', () => overlayOpen.value, closeDialog)

watch(() => props.open, async (isOpen) => {
  if (!import.meta.client) return
  if (isOpen) {
    const active = document.activeElement instanceof HTMLElement ? document.activeElement : null
    if (active && active !== document.body && active !== document.documentElement && active.id !== 'main' && !dialogRef.value?.contains(active)) {
      previousFocus = active
    } else if (lastTrigger && performance.now() - lastTrigger.time < 600 && lastTrigger.element.isConnected && !dialogRef.value?.contains(lastTrigger.element)) {
      previousFocus = lastTrigger.element
    } else {
      previousFocus = props.fallbackFocus ?? null
    }
    closing = false
    reachedLastSlide = false
    lastTrackKey = null
    lastDwellMs = 0
    overlayOpen.value = true
    await nextTick()
    if (!props.open) return
    setBackgroundInert(true)
    if (!storyAudio.started.value && hasPrimedRecapAudio()) {
      storyAudio.start()
    }
    mountPlayer(0)
    dialogRef.value?.focus({ preventScroll: true })
  } else {
    overlayOpen.value = false
    disposePlayer()
    void storyAudio.stop()
    setBackgroundInert(false)
    const target = previousFocus?.isConnected
      ? previousFocus
      : (props.fallbackFocus?.isConnected ? props.fallbackFocus : null)
    previousFocus = null
    await nextTick()
    if (!props.open && target?.isConnected) {
      requestAnimationFrame(() => {
        if (!props.open && target.isConnected) {
          target.focus({ preventScroll: true })
        }
      })
    }
  }
}, { immediate: true })

watch(() => props.summary, (nextSummary) => {
  if (!props.open || !controller) return
  controller.receive({
    protocol: RECAP_BRIDGE_PROTOCOL,
    type: 'updateSummary',
    summary: nextSummary,
  })
})

watch([resolvedLocale, isReduced, motionAllowed], () => {
  if (!props.open || !controller) return
  mountPlayer(controller.getState().index)
})

watch([() => storyAudio.started.value, () => storyAudio.muted.value], () => {
  if (!props.open || !controller) return
  syncAudioState()
})

onMounted(() => {
  window.addEventListener('pointerdown', recordTrigger, { capture: true, passive: true })
  window.addEventListener('click', recordTrigger, { capture: true, passive: true })
  if (props.open) overlayOpen.value = true
})

onBeforeUnmount(() => {
  window.removeEventListener('pointerdown', recordTrigger, true)
  window.removeEventListener('click', recordTrigger, true)
  if (props.open && (closing || reachedLastSlide)) {
    recap.markSeen(props.summary.periodId)
  }
  overlayOpen.value = false
  disposePlayer()
  void storyAudio.stop()
  setBackgroundInert(false)
})
</script>

<template>
  <Teleport to="body">
    <div
      v-if="open"
      ref="dialogRef"
      class="recap-story-overlay"
      role="dialog"
      aria-modal="true"
      :aria-label="t('recap.story.dialogAria', { period: periodLabel })"
      tabindex="-1"
    >
      <div ref="hostRef" class="recap-story-host" />
    </div>
  </Teleport>
</template>

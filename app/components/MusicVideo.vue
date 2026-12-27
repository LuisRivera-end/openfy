<script setup lang="ts">
import { VIDEO_FIRST_FRAME_TIMEOUT_MS, VIDEO_RETRIES, VIDEO_RETRY_DELAYS_MS, VIDEO_RETRY_FRAME_TIMEOUT_MS, VIDEO_SEEK_LEAD_S, videoDrift } from '../../shared/utils/music-video'

/**
 * The muted picture of a music video, slaved to the active audio deck (which plays the
 * clip's own audio, so both share one timeline). Audio keeps the effects graph, the Media
 * Session and lock-screen playback; this element only follows it. While hidden (collapsed
 * player, hidden tab) it pauses and drops its source so no video data is spent.
 * A failed load (a 503, a dropped connection, no frame in 8 s) is retried VIDEO_RETRIES times with
 * growing delays before `failed` is emitted.
 */
const props = defineProps<{ src: string; visible: boolean }>()
const emit = defineEmits<{ failed: []; ready: [boolean] }>()
const player = usePlayerStore()
const video = ref<HTMLVideoElement>()
const ready = ref(false)
let attached = false
let checkStartPosition = false
let frameRequested = false
let timer: ReturnType<typeof setInterval> | undefined
let frameTimeout: ReturnType<typeof setTimeout> | undefined
let retryTimer: ReturnType<typeof setTimeout> | undefined
let retries = 0

function detach() {
  const element = video.value
  clearTimeout(frameTimeout); frameTimeout = undefined
  if (!element || !attached) return
  element.pause()
  element.removeAttribute('src')
  element.load()
  attached = false
  checkStartPosition = false
  frameRequested = false
  ready.value = false
}
function cancelRetry() { clearTimeout(retryTimer); retryTimer = undefined }
/** Drop the source and try again later; after the last retry the failure is final. */
function fail() {
  // A single failed load can fire both "error" and a rejected play() promise.
  // The first one detaches the source and schedules the only retry for this load.
  if (!attached) return
  player.releaseVideoStart()
  detach()
  cancelRetry()
  if (retries >= VIDEO_RETRIES) { emit('failed'); return }
  const delay = VIDEO_RETRY_DELAYS_MS[Math.min(retries, VIDEO_RETRY_DELAYS_MS.length - 1)]
  retries++
  retryTimer = setTimeout(() => { retryTimer = undefined; sync() }, delay)
}
function armFrameTimer() {
  if (ready.value || frameTimeout) return
  // Retries wait less for a first frame, so a stalled stream reaches the notice in under a minute.
  frameTimeout = setTimeout(() => { frameTimeout = undefined; if (!ready.value) fail() }, retries ? VIDEO_RETRY_FRAME_TIMEOUT_MS : VIDEO_FIRST_FRAME_TIMEOUT_MS)
}
function markReady() { if (ready.value) return; ready.value = true; retries = 0; clearTimeout(frameTimeout); frameTimeout = undefined }

function sync() {
  const element = video.value
  const audio = player.activeAudio()
  if (!element) return
  if (!props.visible || document.hidden || !audio) { player.releaseVideoStart(); cancelRetry(); detach(); return }
  // Waiting for the next try: the drift loop must not re-attach the source early.
  if (retryTimer) return
  if (!attached) {
    element.src = props.src
    attached = true
    ready.value = false
  }
  element.playbackRate = audio.playbackRate || 1
  if (player.videoStart) {
    // Decode the first frame while paused. Neither track advances until both
    // can play at the requested position, including song-to-video switches.
    element.pause()
    ready.value = false
    const target = player.videoStart === 'loading' ? player.position : audio.currentTime
    if (element.readyState >= 1 && !element.seeking && Math.abs(element.currentTime - target) > 0.03) {
      element.currentTime = target
      return
    }
    if (player.videoStart !== 'ready' || audio.seeking || audio.readyState < 3
      || element.seeking || element.readyState < 3) return
    player.releaseVideoStart()
    checkStartPosition = true
    markReady()
  }
  const shouldPlay = !audio.paused && player.playing && (ready.value || audio.readyState >= 3)
  if (element.readyState >= 1 && !element.seeking) {
    const drift = videoDrift(audio.currentTime, element.currentTime)
    if (drift.action === 'seek' || !shouldPlay) {
      // Land slightly ahead while playing: a remote seek takes time and the audio keeps moving.
      if (Math.abs(element.currentTime - audio.currentTime) > 0.08) element.currentTime = audio.currentTime + (shouldPlay ? VIDEO_SEEK_LEAD_S : 0)
    } else if (drift.action === 'nudge') element.playbackRate = drift.rate * (audio.playbackRate || 1)
  }
  if (!shouldPlay) { element.pause(); clearTimeout(frameTimeout); frameTimeout = undefined; return }
  // The failure budget counts only while the audio itself is flowing; buffering is not a video failure.
  if (!player.buffering && audio.readyState >= 3) armFrameTimer()
  else { clearTimeout(frameTimeout); frameTimeout = undefined }
  if (!ready.value && !frameRequested && 'requestVideoFrameCallback' in element) {
    frameRequested = true
    element.requestVideoFrameCallback(() => { frameRequested = false; if (!element.paused) markReady() })
  }
  if (element.paused) element.play().catch(error => {
    if ((error as DOMException)?.name === 'AbortError') return
    fail()
  })
}
function onPlaying() {
  const element = video.value
  if (!element || !attached) return
  // Some native decoders advance the audio clock in a jump on first play.
  if (checkStartPosition) {
    checkStartPosition = false
    const audio = player.activeAudio()
    if (audio && !element.seeking && Math.abs(audio.currentTime - element.currentTime) > 0.08) element.currentTime = audio.currentTime
  }
  if (!('requestVideoFrameCallback' in element)) markReady()
}
function onError() { if (attached) fail() }

watch(ready, value => emit('ready', value))
watch(() => props.src, () => { cancelRetry(); retries = 0; detach(); sync() })
watch(() => [props.visible, player.playing, player.position, player.videoStart, player.buffering] as const, sync)
onMounted(() => {
  document.addEventListener('visibilitychange', sync)
  // Drift check between timeupdate events (about 4 Hz).
  timer = setInterval(sync, 250)
  sync()
})
onBeforeUnmount(() => {
  clearInterval(timer)
  cancelRetry()
  document.removeEventListener('visibilitychange', sync)
  detach()
})
</script>

<template>
  <video
    ref="video"
    class="music-video"
    :class="{ 'is-ready': ready }"
    muted
    playsinline
    preload="auto"
    disablepictureinpicture
    disableremoteplayback
    aria-hidden="true"
    tabindex="-1"
    @playing="onPlaying"
    @loadedmetadata="sync"
    @canplay="sync"
    @seeked="sync"
    @error="onError"
  />
</template>

<script setup lang="ts">
import { videoDrift } from '../../shared/utils/music-video'

/**
 * The muted picture of a music video, slaved to the active audio deck (which plays the
 * clip's own audio, so both share one timeline). Audio keeps the effects graph, the Media
 * Session and lock-screen playback; this element only follows it. While hidden (collapsed
 * player, hidden tab) it pauses and drops its source so no video data is spent.
 */
const props = defineProps<{ src: string; visible: boolean }>()
const emit = defineEmits<{ failed: []; ready: [boolean] }>()
const player = usePlayerStore()
const video = ref<HTMLVideoElement>()
const ready = ref(false)
let attached = false
let frameRequested = false
let timer: ReturnType<typeof setInterval> | undefined
let frameTimeout: ReturnType<typeof setTimeout> | undefined

function detach() {
  const element = video.value
  clearTimeout(frameTimeout); frameTimeout = undefined
  if (!element || !attached) return
  element.pause()
  element.removeAttribute('src')
  element.load()
  attached = false
  frameRequested = false
  ready.value = false
}
function armFrameTimer() {
  if (ready.value || frameTimeout) return
  frameTimeout = setTimeout(() => { frameTimeout = undefined; if (!ready.value) { detach(); emit('failed') } }, 8000)
}
function markReady() { if (ready.value) return; ready.value = true; clearTimeout(frameTimeout); frameTimeout = undefined }

function sync() {
  const element = video.value
  const audio = player.activeAudio()
  if (!element) return
  if (!props.visible || document.hidden || !audio) { detach(); return }
  if (!attached) {
    element.src = props.src
    attached = true
    ready.value = false
  }
  const shouldPlay = !audio.paused && player.playing
  element.playbackRate = audio.playbackRate || 1
  if (element.readyState >= 1 && !element.seeking) {
    const drift = videoDrift(audio.currentTime, element.currentTime)
    if (drift.action === 'seek' || !shouldPlay) {
      // Land slightly ahead while playing: a remote seek takes time and the audio keeps moving.
      if (Math.abs(element.currentTime - audio.currentTime) > 0.08) element.currentTime = audio.currentTime + (shouldPlay ? 0.15 : 0)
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
    detach(); emit('failed')
  })
}
function onPlaying() { if (video.value && !('requestVideoFrameCallback' in video.value)) markReady() }
function onError() { if (attached) { detach(); emit('failed') } }

watch(ready, value => emit('ready', value))
watch(() => props.src, () => { detach(); sync() })
watch(() => [props.visible, player.playing, player.position] as const, sync)
onMounted(() => {
  document.addEventListener('visibilitychange', sync)
  // Drift check between timeupdate events (about 4 Hz).
  timer = setInterval(sync, 250)
  sync()
})
onBeforeUnmount(() => {
  clearInterval(timer)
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
    @error="onError"
  />
</template>

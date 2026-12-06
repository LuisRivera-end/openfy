<script setup lang="ts">
import { artworkUrl, isVideoThumbnail } from '../../shared/utils/artwork'
import { activeLyricsTime } from '../../shared/utils/lyrics'
import { formatTime } from '../../shared/utils/media'
import { VIDEO_HIDE_CONTROLS_MS, mapPosition, videoControlsHidden } from '../../shared/utils/music-video'
import { turnedPlayerKey } from '../composables/useMobileBigPicture'

/**
 * The expanded player in video mode, laid out like a video player rather than the song layout: the clip fills the
 * stage on black and the controls float over it, hiding while it plays (wide screens, phones in landscape). Phones in
 * portrait keep the 16:9 clip at the top with the title and controls below it. The synced lyrics are off by default
 * and appear as captions over the clip (`player.videoCaptions`, kept for the session).
 */
const props = defineProps<{ src: string | null; pending?: boolean; failed: boolean; fullscreenAvailable: boolean; fullscreenError?: string; drag?: Record<string, unknown>; queueOpen?: boolean }>()
const emit = defineEmits<{ close: []; menu: []; queue: []; chevron: []; fullscreen: []; favorite: []; failed: []; mode: [boolean] }>()
const { t } = useI18n()
const player = usePlayerStore()
const library = useLibraryStore()
const lyrics = useLyricsStore()
// Phone Big Picture held upright («turned») rotates the stage to landscape: keep the overlay layout there.
const turned = inject(turnedPlayerKey, ref(false))
const portraitViewport = useMediaQuery('(orientation: portrait) and (max-width: 820px)')
const portrait = computed(() => portraitViewport.value && !turned.value)
const finePointer = useMediaQuery('(hover: hover) and (pointer: fine)')
const current = computed(() => player.current!)
const ready = ref(false)
watch(() => props.src, () => { ready.value = false })
const loading = computed(() => !props.failed && (props.src ? !ready.value : !!props.pending))
const poster = computed(() => {
  const artwork = current.value.artwork
  if (!artwork) return undefined
  return isVideoThumbnail(artwork) ? artwork : artworkUrl(artwork, 1024)
})
const progress = computed(() => Number.isFinite(player.duration) && player.duration > 0 ? Math.max(0, Math.min(100, player.position / player.duration * 100)) : 0)
const shuffleLabel = computed(() => t('player.shuffleState', {
  mode: player.shuffleMode === 'smart' ? t('player.shuffleSmart') : player.shuffleMode === 'shuffle' ? t('player.shuffleOn') : t('player.shuffleOff'),
}))
const timeText = computed(() => `${formatTime(player.position)} / ${formatTime(player.duration)}`)

// Captions: the synced line under the playhead. Only offered when the lyrics are synced.
const captionsAvailable = computed(() => lyrics.result?.status === 'synced' && lyrics.result.lines.length > 0)
const caption = computed(() => {
  if (!player.videoCaptions || !captionsAvailable.value) return ''
  const lines = lyrics.result!.lines
  // The lyrics follow the song: with another recording (the clip's own audio) map the playhead back to it.
  const entry = player.queue[player.index], clip = player.loadedVideo
  const position = clip?.kind === 'counterpart' && entry?.source === 'youtube' ? mapPosition(player.position, clip.duration, player.songDuration(entry.song)) : player.position
  const time = activeLyricsTime(lines, position)
  return time === null ? '' : (lines.find(line => line.time === time)?.text.trim() ?? '')
})

// Floating controls: shown on activity, hidden after a few seconds of playback without it.
const stage = ref<HTMLElement>()
const idle = ref(false)
const overControls = ref(false)
let hideTimer: ReturnType<typeof setTimeout> | undefined
const overlay = computed(() => !portrait.value)
const chromeHidden = computed(() => videoControlsHidden({ overlay: overlay.value, idle: idle.value, playing: player.playing, queueOpen: !!props.queueOpen }))
function keyboardFocusInside() {
  const focused = document.activeElement
  return focused instanceof HTMLElement && !!stage.value?.contains(focused) && focused.matches(':focus-visible') && !!focused.closest('.video-stage-top, .video-stage-bottom')
}
function wake() {
  idle.value = false
  clearTimeout(hideTimer)
  if (!overlay.value || !player.playing || props.queueOpen) return
  hideTimer = setTimeout(() => { if (!overControls.value && !keyboardFocusInside()) idle.value = true; else wake() }, VIDEO_HIDE_CONTROLS_MS)
}
/** Only a mouse hovers: a touch enters the controls without ever leaving them, which would keep them on screen. */
function hoverControls(event: PointerEvent, over: boolean) { if (event.pointerType === 'mouse') overControls.value = over }
watch(() => player.playing, wake)
watch(overlay, wake)
watch(() => props.queueOpen, wake)

let lastPointer = 'mouse'
let hiddenAtPress = false
// Runs before the stage's own pointerdown (which wakes the controls), so a tap knows what it was looking at.
function onScreenPointerDown(event: PointerEvent) { lastPointer = event.pointerType; hiddenAtPress = chromeHidden.value }
/** A mouse click plays or pauses, as on YouTube; a tap shows or hides the controls. */
function onScreenClick() {
  if (lastPointer === 'mouse') { player.toggle(); wake(); return }
  if (hiddenAtPress) wake()
  else if (overlay.value && player.playing) { clearTimeout(hideTimer); idle.value = true }
}
function onScreenDoubleClick() { if (lastPointer === 'mouse' && props.fullscreenAvailable) toggleFullscreen() }

const fullscreen = ref(false)
function syncFullscreen() { fullscreen.value = !!document.fullscreenElement }
function toggleFullscreen() {
  if (document.fullscreenElement) void document.exitFullscreen().catch(() => {})
  else emit('fullscreen')
}

function onModeKey(event: KeyboardEvent) {
  if (!['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(event.key)) return
  event.preventDefault()
  const group = event.currentTarget as HTMLElement
  emit('mode', false)
  void nextTick(() => group.querySelector<HTMLElement>('[aria-checked="true"]')?.focus())
}
function onSeek(event: Event) { player.seek(Number((event.target as HTMLInputElement).value)); wake() }

onMounted(() => {
  document.addEventListener('fullscreenchange', syncFullscreen)
  syncFullscreen()
  wake()
})
onBeforeUnmount(() => {
  clearTimeout(hideTimer)
  document.removeEventListener('fullscreenchange', syncFullscreen)
})
</script>

<template>
  <section
    ref="stage"
    class="video-stage"
    :class="{ 'is-portrait': portrait, 'is-chrome-hidden': chromeHidden, 'is-paused': !player.playing }"
    :aria-label="t('player.videoPlayer')"
    @pointermove="wake"
    @pointerdown="wake"
    @keydown="wake"
    @focusin="wake"
  >
    <header class="video-stage-top" v-bind="portrait ? drag : {}" @pointerenter="hoverControls($event, true)" @pointerleave="hoverControls($event, false)">
      <button class="icon-button" :aria-label="t('player.closeExpanded')" @click="emit('close')"><OIcon name="down" :size="26" /></button>
      <div v-if="!portrait" class="video-stage-title"><h1>{{ current.title }}</h1><p>{{ current.artist }}</p></div>
      <div class="playback-mode" role="radiogroup" :aria-label="t('player.playbackMode')" @keydown="onModeKey">
        <button type="button" role="radio" aria-checked="false" tabindex="-1" @click="emit('mode', false)">{{ t('player.modeSong') }}</button>
        <button type="button" role="radio" aria-checked="true" tabindex="0">{{ t('player.modeVideo') }}</button>
      </div>
      <button class="icon-button video-stage-more" :aria-label="t('player.expandedSongOptions')" @click="emit('menu')"><OIcon name="more" :size="24" /></button>
    </header>

    <div class="video-stage-screen" @pointerdown="onScreenPointerDown" @click="onScreenClick" @dblclick="onScreenDoubleClick">
      <img v-if="poster" class="video-stage-poster" :class="{ 'is-hidden': ready }" :src="poster" alt="" draggable="false">
      <MusicVideo v-if="src" :key="src" :src="src" :visible="player.expanded" @ready="ready = $event" @failed="emit('failed')" />
      <span v-if="loading" class="video-stage-spinner" aria-hidden="true"><OIcon name="loading" class="spin" :size="34" /></span>
      <p v-if="caption" class="video-stage-caption" aria-hidden="true"><span>{{ caption }}</span></p>
      <p v-if="failed" class="video-stage-notice" aria-hidden="true">{{ t('player.videoFailed') }}</p>
    </div>
    <!-- Always present so VoiceOver announces the text when it changes. -->
    <p class="sr-only" role="status">{{ failed ? t('player.videoFailed') : loading ? t('player.videoLoading') : '' }}</p>

    <div v-if="portrait" class="video-stage-info">
      <div><h1>{{ current.title }}</h1><p>{{ current.artist }}</p></div>
      <button class="icon-button" :class="{ active: current.favorite }" :disabled="!library.connected" :aria-label="current.favorite ? t('player.unfavorite') : t('player.favorite')" :aria-pressed="current.favorite" @click="emit('favorite')"><OIcon name="heart" :size="25" /></button>
    </div>

    <div class="video-stage-bottom" @pointerenter="hoverControls($event, true)" @pointerleave="hoverControls($event, false)">
      <div class="video-stage-seek" :style="{ '--progress': `${progress}%` }">
        <input type="range" :aria-label="t('player.expandedSeek')" :aria-valuetext="t('player.seekValue', { current: formatTime(player.position), total: formatTime(player.duration) })" min="0" :max="Number.isFinite(player.duration) ? player.duration : 0" :value="player.position" step="0.1" @input="onSeek">
        <div v-if="portrait" class="video-stage-times"><span>{{ formatTime(player.position) }}</span><span>{{ formatTime(player.duration) }}</span></div>
      </div>
      <div v-if="portrait" class="video-stage-transport transport">
        <button class="icon-button toggle" :class="{ active: player.shuffle }" :title="shuffleLabel" :aria-label="shuffleLabel" :aria-pressed="player.shuffle" @click="player.toggleShuffle"><OIcon :name="player.shuffleMode === 'smart' ? 'shuffleSmart' : 'shuffle'" :size="22" /></button>
        <button class="icon-button" :aria-label="t('player.expandedPrevious')" @click="player.advance(-1)"><OIcon name="previous" :size="30" /></button>
        <button class="play-button" :aria-label="player.playing ? t('player.expandedPause') : t('player.expandedPlay')" @click="player.toggle"><OIcon :name="player.playing ? 'pause' : 'play'" morph :size="30" /></button>
        <button class="icon-button" :aria-label="t('player.expandedNext')" @click="player.advance(1)"><OIcon name="next" :size="30" /></button>
        <button class="icon-button toggle" :class="{ active: player.repeat !== 'off' }" :aria-label="t('player.expandedRepeat')" @click="player.cycleRepeat"><OIcon :name="player.repeat === 'one' ? 'repeatOne' : 'repeat'" :size="22" /></button>
      </div>
      <div class="video-stage-row">
        <div v-if="!portrait" class="video-stage-group">
          <button class="icon-button" :aria-label="t('player.expandedPrevious')" @click="player.advance(-1)"><OIcon name="previous" :size="24" /></button>
          <button class="icon-button video-stage-play" :aria-label="player.playing ? t('player.expandedPause') : t('player.expandedPlay')" @click="player.toggle"><OIcon :name="player.playing ? 'pause' : 'play'" morph :size="28" /></button>
          <button class="icon-button" :aria-label="t('player.expandedNext')" @click="player.advance(1)"><OIcon name="next" :size="24" /></button>
          <span v-if="finePointer" class="video-stage-volume"><OIcon name="volume" :size="20" /><input :aria-label="t('player.expandedVolume')" class="volume-slider" type="range" min="0" max="1" step="0.01" :value="player.volume" :aria-valuetext="`${Math.round(player.volume * 100)} %`" @input="player.setVolume(Number(($event.target as HTMLInputElement).value))"></span>
          <span class="video-stage-time">{{ timeText }}</span>
        </div>
        <button
          v-if="!portrait"
          type="button"
          class="queue-peek-chevron video-stage-chevron"
          :aria-label="t('player.showUpcoming')"
          :aria-expanded="!!queueOpen"
          @click="emit('chevron')"
        >
          <OIcon name="chevronUp" :size="20" />
        </button>
        <div class="video-stage-group video-stage-tools">
          <button v-if="!portrait" class="icon-button toggle" :class="{ active: player.repeat !== 'off' }" :aria-label="t('player.expandedRepeat')" @click="player.cycleRepeat"><OIcon :name="player.repeat === 'one' ? 'repeatOne' : 'repeat'" :size="22" /></button>
          <button v-if="captionsAvailable" class="icon-button toggle video-stage-captions" :class="{ active: player.videoCaptions }" :aria-label="t('player.captions')" :aria-pressed="player.videoCaptions" @click="player.videoCaptions = !player.videoCaptions"><OIcon name="captions" :size="22" /></button>
          <button class="icon-button toggle" :class="{ active: queueOpen }" :aria-label="t('player.expandedQueue')" :aria-pressed="!!queueOpen" @click="emit('queue')"><OIcon name="queue" :size="22" /></button>
          <button v-if="!portrait" class="icon-button" :class="{ active: current.favorite }" :disabled="!library.connected" :aria-label="current.favorite ? t('player.unfavorite') : t('player.favorite')" :aria-pressed="current.favorite" @click="emit('favorite')"><OIcon name="heart" :size="22" /></button>
          <button v-if="fullscreenAvailable" class="icon-button" :aria-label="fullscreen ? t('player.exitFullscreen') : t('player.fullscreen')" @click="toggleFullscreen"><OIcon :name="fullscreen ? 'minimize' : 'expand'" :size="22" /></button>
        </div>
      </div>
      <div v-if="portrait" class="video-stage-chevron-row">
        <button
          type="button"
          class="queue-peek-chevron"
          :aria-label="t('player.showUpcoming')"
          :aria-expanded="!!queueOpen"
          @click="emit('chevron')"
        >
          <OIcon name="chevronUp" :size="20" />
        </button>
      </div>
    </div>
    <p v-if="player.error || fullscreenError" class="notice video-stage-error" role="status">{{ player.error || fullscreenError }}</p>
  </section>
</template>

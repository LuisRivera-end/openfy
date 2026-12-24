<script setup lang="ts">
import { artworkUrl, isVideoThumbnail } from '../../shared/utils/artwork'
import { activeLyricsTime } from '../../shared/utils/lyrics'
import { formatTime } from '../../shared/utils/media'
import { VIDEO_HIDE_CONTROLS_MS, mapPosition, videoControlsHidden } from '../../shared/utils/music-video'
import { isVideoQueueRevealed, videoQueueToggleTarget, videoScrollProgress } from '../../shared/utils/video-scroll'
import { turnedPlayerKey } from '../composables/useMobileBigPicture'

/**
 * The expanded player in video mode, laid out like a video player rather than the song layout: the clip fills the
 * hero viewport on black and the controls float over it, hiding while it plays (wide screens, phones in landscape).
 * Phones in portrait keep the 16:9 clip at the top with the title and controls below it. Scrolling down inside
 * `.video-stage-scroller` continuously reveals the 16:9 upcoming video queue below the hero (YouTube-style 1:1 scroll).
 * The synced lyrics are off by default and appear as captions over the clip (`player.videoCaptions`, kept for the session).
 */
const props = defineProps<{ src: string | null; pending?: boolean; restricted?: 'consent' | 'blocked' | null; failed: boolean; fullscreenAvailable: boolean; fullscreenError?: string; drag?: Record<string, unknown>; menuOpen?: boolean }>()
const emit = defineEmits<{ close: []; menu: []; fullscreen: []; favorite: []; failed: []; mode: [boolean]; 'queue-revealed-change': [boolean] }>()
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

// Continuous 1:1 vertical scroll: hero viewport at scrollTop=0, 16:9 queue grid directly beneath.
const scrollerRef = ref<HTMLElement>()
const scrollTop = ref(0)
const viewportHeight = ref(0)
let scrollerObserver: ResizeObserver | undefined
const scrollProgress = computed(() => videoScrollProgress(scrollTop.value, viewportHeight.value))
const queueRevealed = computed(() => isVideoQueueRevealed(scrollTop.value, viewportHeight.value))
const turnedScroll = useTurnedScroll(turned, event => {
  const target = event.target as Element | null
  if (target?.closest('input[type="range"]')) return undefined
  return scrollerRef.value
})

function syncScrollMetrics() {
  const el = scrollerRef.value
  if (!el) return
  scrollTop.value = el.scrollTop
  viewportHeight.value = el.clientHeight
}

function onScrollerScroll() {
  syncScrollMetrics()
  wake()
}

function scrollToOffset(top: number) {
  const el = scrollerRef.value
  if (!el) return
  el.scrollTo({ top, behavior: prefersReducedMotion() ? 'auto' : 'smooth' })
}

function scrollToTop() {
  scrollToOffset(0)
}

function toggleQueueScroll() {
  const el = scrollerRef.value
  if (!el) return
  syncScrollMetrics()
  scrollToOffset(videoQueueToggleTarget(el.scrollTop, el.clientHeight))
  wake()
}

function onVideoQueueSelect() {
  wake()
  // Wait for the queue list to patch and settle its new scrollHeight before smooth-scrolling to top (WebKit cancels
  // an in-flight smooth scroll if the scroller shrinks mid-animation).
  void nextTick(() => {
    requestAnimationFrame(() => scrollToTop())
  })
}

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
let pointerHeld = false
let keyboard = false
let lastPointerCoords = ''
let hideTimer: ReturnType<typeof setTimeout> | undefined
const overlay = computed(() => !portrait.value)
const chromeHidden = computed(() => videoControlsHidden({ overlay: overlay.value, idle: idle.value, playing: player.playing, queueOpen: queueRevealed.value }))
function keyboardFocusInside() {
  if (!keyboard) return false
  const focused = document.activeElement
  return focused instanceof HTMLElement && !!stage.value?.contains(focused) && focused.matches(':focus-visible') && !!focused.closest('.video-stage-top, .video-stage-bottom, .video-stage-below')
}
function wake(event?: Event) {
  if (event instanceof PointerEvent) {
    const coords = `${event.clientX},${event.clientY}`
    if (event.type === 'pointermove' && coords === lastPointerCoords) return
    lastPointerCoords = coords
    keyboard = false
  } else if (event instanceof KeyboardEvent) {
    keyboard = true
  }
  idle.value = false
  clearTimeout(hideTimer)
  if (!overlay.value || !player.playing || queueRevealed.value || props.menuOpen) return
  hideTimer = setTimeout(() => { if (!pointerHeld && !props.menuOpen && !keyboardFocusInside()) idle.value = true; else wake() }, VIDEO_HIDE_CONTROLS_MS)
}
function onStagePointerDown(event: PointerEvent) { pointerHeld = true; wake(event) }
function onPointerRelease() {
  if (!pointerHeld) return
  pointerHeld = false
  wake()
}
function onWindowBlur() { pointerHeld = false }
watch(() => player.playing, () => wake())
watch(overlay, () => wake())
watch(() => props.menuOpen, () => wake())
watch(queueRevealed, (revealed) => {
  emit('queue-revealed-change', revealed)
  wake()
})

let lastPointer = 'mouse'
let hiddenAtPress = false
// Runs before the stage's own pointerdown (which wakes the controls), so a tap knows what it was looking at.
function onScreenPointerDown(event: PointerEvent) { lastPointer = event.pointerType; hiddenAtPress = chromeHidden.value }
/** A mouse click plays or pauses, as on YouTube; a tap shows or hides the controls. */
function onScreenClick() {
  if (lastPointer === 'mouse') { player.toggle(); wake(); return }
  if (hiddenAtPress) wake()
  else if (overlay.value && player.playing && !queueRevealed.value) { clearTimeout(hideTimer); idle.value = true }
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
  window.addEventListener('pointerup', onPointerRelease)
  window.addEventListener('pointercancel', onPointerRelease)
  window.addEventListener('blur', onWindowBlur)
  syncFullscreen()
  syncScrollMetrics()
  if (scrollerRef.value && typeof ResizeObserver !== 'undefined') {
    scrollerObserver = new ResizeObserver(syncScrollMetrics)
    scrollerObserver.observe(scrollerRef.value)
  }
  wake()
})
onBeforeUnmount(() => {
  clearTimeout(hideTimer)
  scrollerObserver?.disconnect()
  document.removeEventListener('fullscreenchange', syncFullscreen)
  window.removeEventListener('pointerup', onPointerRelease)
  window.removeEventListener('pointercancel', onPointerRelease)
  window.removeEventListener('blur', onWindowBlur)
  if (queueRevealed.value) emit('queue-revealed-change', false)
})

defineExpose({ queueRevealed, toggleQueueScroll, scrollToTop })
</script>

<template>
  <section
    ref="stage"
    class="video-stage"
    :class="{ 'is-portrait': portrait, 'is-chrome-hidden': chromeHidden, 'is-paused': !player.playing, 'is-queue-revealed': queueRevealed }"
    :style="{ '--video-scroll-progress': `${scrollProgress}` }"
    :aria-label="t('player.videoPlayer')"
    @pointermove="wake"
    @pointerdown="onStagePointerDown"
    @keydown="wake"
    @focusin="wake()"
  >
    <div
      ref="scrollerRef"
      class="video-stage-scroller"
      v-bind="turnedScroll"
      @scroll.passive="onScrollerScroll"
    >
      <div class="video-stage-hero">
        <header class="video-stage-top" v-bind="portrait ? drag : {}">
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
          <p v-if="restricted" class="video-stage-notice" @click.stop @dblclick.stop>
            {{ t(restricted === 'consent' ? 'player.videoConsent' : 'player.videoDataSaver') }}
            <button v-if="restricted === 'consent'" class="button subtle" @click="player.authorizeMeteredVideo">{{ t('player.videoAllow') }}</button>
          </p>
          <p v-else-if="failed" class="video-stage-notice" aria-hidden="true">{{ t('player.videoFailed') }}</p>
        </div>
        <!-- Always present so VoiceOver announces the text when it changes. -->
        <p class="sr-only" role="status">{{ failed ? t('player.videoFailed') : loading ? t('player.videoLoading') : '' }}</p>

        <div v-if="portrait" class="video-stage-info">
          <div><h1>{{ current.title }}</h1><p>{{ current.artist }}</p></div>
          <button class="icon-button" :class="{ active: current.favorite }" :disabled="!library.connected" :aria-label="current.favorite ? t('player.unfavorite') : t('player.favorite')" :aria-pressed="current.favorite" @click="emit('favorite')"><OIcon name="heart" :size="25" /></button>
        </div>

        <div class="video-stage-bottom">
          <div class="video-stage-seek" :style="{ '--progress': `${progress}%` }">
            <input type="range" :aria-label="t('player.expandedSeek')" :aria-valuetext="t('player.seekValue', { current: formatTime(player.position), total: formatTime(player.duration) })" min="0" :max="Number.isFinite(player.duration) ? player.duration : 0" :value="player.position" step="0.1" @input="onSeek">
            <div v-if="portrait" class="video-stage-times"><span>{{ formatTime(player.position) }}</span><span>{{ formatTime(player.duration) }}</span></div>
          </div>
          <div v-if="portrait" class="video-stage-transport transport">
            <button class="icon-button toggle" :class="{ active: player.shuffle }" :title="shuffleLabel" :aria-label="shuffleLabel" :aria-pressed="player.shuffle" @click="player.toggleShuffle"><OIcon :name="player.shuffleMode === 'smart' ? 'shuffleSmart' : 'shuffle'" :size="22" /></button>
            <button class="icon-button" :aria-label="t('player.expandedPrevious')" @click="player.advance(-1)"><OIcon name="previous" :size="30" /></button>
            <button class="play-button" :class="{ 'is-buffering': player.buffering }" :data-buffering="player.buffering ? 'true' : undefined" :aria-label="player.playing ? t('player.expandedPause') : t('player.expandedPlay')" @click="player.toggle"><PlayLoadingRing v-if="player.buffering" /><OIcon :name="player.playing ? 'pause' : 'play'" morph :size="30" /></button>
            <button class="icon-button" :aria-label="t('player.expandedNext')" @click="player.advance(1)"><OIcon name="next" :size="30" /></button>
            <button class="icon-button toggle" :class="{ active: player.repeat !== 'off' }" :aria-label="t('player.expandedRepeat')" @click="player.cycleRepeat"><OIcon :name="player.repeat === 'one' ? 'repeatOne' : 'repeat'" :size="22" /></button>
          </div>
          <div class="video-stage-row">
            <div v-if="!portrait" class="video-stage-group">
              <button class="icon-button" :aria-label="t('player.expandedPrevious')" @click="player.advance(-1)"><OIcon name="previous" :size="24" /></button>
              <button class="icon-button video-stage-play" :class="{ 'is-buffering': player.buffering }" :data-buffering="player.buffering ? 'true' : undefined" :aria-label="player.playing ? t('player.expandedPause') : t('player.expandedPlay')" @click="player.toggle"><PlayLoadingRing v-if="player.buffering" /><OIcon :name="player.playing ? 'pause' : 'play'" morph :size="28" /></button>
              <button class="icon-button" :aria-label="t('player.expandedNext')" @click="player.advance(1)"><OIcon name="next" :size="24" /></button>
              <span v-if="finePointer" class="video-stage-volume"><OIcon name="volume" :size="20" /><input :aria-label="t('player.expandedVolume')" class="volume-slider" type="range" min="0" max="1" step="0.01" :value="player.volume" :aria-valuetext="`${Math.round(player.volume * 100)} %`" @input="player.setVolume(Number(($event.target as HTMLInputElement).value))"></span>
              <span class="video-stage-time">{{ timeText }}</span>
            </div>
            <button
              v-if="!portrait"
              type="button"
              class="queue-peek-chevron video-stage-chevron"
              :class="{ 'is-revealed': queueRevealed }"
              :aria-label="queueRevealed ? t('player.hideUpcoming') : t('player.showUpcoming')"
              :aria-expanded="queueRevealed"
              @click="toggleQueueScroll"
            >
              <OIcon name="chevronUp" :size="20" />
            </button>
            <div class="video-stage-group video-stage-tools">
              <button v-if="!portrait" class="icon-button toggle" :class="{ active: player.repeat !== 'off' }" :aria-label="t('player.expandedRepeat')" @click="player.cycleRepeat"><OIcon :name="player.repeat === 'one' ? 'repeatOne' : 'repeat'" :size="22" /></button>
              <button v-if="captionsAvailable" class="icon-button toggle video-stage-captions" :class="{ active: player.videoCaptions }" :aria-label="t('player.captions')" :aria-pressed="player.videoCaptions" @click="player.videoCaptions = !player.videoCaptions"><OIcon name="captions" :size="22" /></button>
              <button class="icon-button toggle" :class="{ active: queueRevealed }" :aria-label="t('player.expandedQueue')" :aria-pressed="queueRevealed" @click="toggleQueueScroll"><OIcon name="queue" :size="22" /></button>
              <button v-if="!portrait" class="icon-button" :class="{ active: current.favorite }" :disabled="!library.connected" :aria-label="current.favorite ? t('player.unfavorite') : t('player.favorite')" :aria-pressed="current.favorite" @click="emit('favorite')"><OIcon name="heart" :size="22" /></button>
              <button v-if="fullscreenAvailable" class="icon-button" :aria-label="fullscreen ? t('player.exitFullscreen') : t('player.fullscreen')" @click="toggleFullscreen"><OIcon :name="fullscreen ? 'minimize' : 'expand'" :size="22" /></button>
            </div>
          </div>
          <div v-if="portrait" class="video-stage-chevron-row">
            <button
              type="button"
              class="queue-peek-chevron"
              :class="{ 'is-revealed': queueRevealed }"
              :aria-label="queueRevealed ? t('player.hideUpcoming') : t('player.showUpcoming')"
              :aria-expanded="queueRevealed"
              @click="toggleQueueScroll"
            >
              <OIcon name="chevronUp" :size="20" />
            </button>
          </div>
        </div>
        <p v-if="player.message || fullscreenError" class="notice video-stage-error" role="status">{{ player.message || fullscreenError }}</p>
      </div>

      <section class="video-stage-below" :aria-label="t('player.queue')">
        <BigPictureVideoQueue @select="onVideoQueueSelect" />
      </section>
    </div>
  </section>
</template>

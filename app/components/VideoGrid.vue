<script setup lang="ts">
import type { ListeningContext } from '../../shared/types/telemetry'
import type { YouTubeVideo } from '../../shared/types/music'
import { artworkUrl, isVideoThumbnail } from '../../shared/utils/artwork'
import { formatTime } from '../../shared/utils/media'

const props = withDefaults(defineProps<{
  videos: YouTubeVideo[]
  context?: ListeningContext
  rail?: boolean
  limit?: number
  label?: string
}>(), {
  context: undefined,
  rail: false,
  limit: undefined,
  label: undefined,
})

const { t } = useI18n()
const player = usePlayerStore()
const preparation = useVideoPreparation()
// Only an explicit video collection, never the preview shelves.
watch(() => props.rail, rail => { if (!rail) preparation.startSession() }, { immediate: true })
const listRef = ref<HTMLElement>()
const canPrev = ref(false)
const canNext = ref(false)
const broken = reactive<Record<string, boolean>>({})
let observer: ResizeObserver | undefined

const shown = computed(() => {
  const slice = props.limit !== undefined ? props.videos.slice(0, props.limit) : props.videos
  return slice.map((video, index) => ({ video, index }))
})

function thumbnailSrc(artwork?: string | null): string | undefined {
  if (!artwork) return undefined
  // /api/artwork/remote squares ytimg.com thumbnails for album covers; keep 16:9 video frames direct.
  if (isVideoThumbnail(artwork)) return artwork
  return artworkUrl(artwork, 512)
}

function durationText(video: YouTubeVideo): string {
  const seconds = video.duration ?? player.songDuration(video)
  return seconds !== null && Number.isFinite(seconds) && seconds > 0 ? formatTime(seconds) : ''
}

function artistsText(video: YouTubeVideo): string {
  return video.artists.filter(Boolean).join(', ')
}

function isCurrent(video: YouTubeVideo): boolean {
  const entry = player.queue[player.index]
  return entry?.source === 'youtube' && entry.song.videoId === video.videoId
}

function play(index: number) {
  preparation.prepare(props.videos[index]?.videoId)
  // The deck needs to know that the picture will be visible before it starts.
  player.expanded = true
  player.playYouTube(props.videos, index, props.context, { videoMode: true })
}

function measure() {
  const el = listRef.value
  if (!el || !props.rail) {
    canPrev.value = false
    canNext.value = false
    return
  }
  canPrev.value = el.scrollLeft > 2
  canNext.value = el.scrollLeft + el.clientWidth < el.scrollWidth - 2
}

function move(direction: number) {
  const el = listRef.value
  if (!el || !props.rail) return
  el.scrollBy({
    left: direction * Math.max(260, el.clientWidth * 0.82),
    behavior: prefersReducedMotion() ? 'instant' : 'smooth',
  })
}

function navigate(event: KeyboardEvent) {
  if (!props.rail) return
  if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key) || event.ctrlKey || event.altKey || event.shiftKey || event.metaKey) return
  const cards = [...(listRef.value?.querySelectorAll<HTMLElement>('[data-video-card]') || [])]
  const current = cards.indexOf(document.activeElement as HTMLElement)
  if (current < 0) return
  event.preventDefault()
  const index = event.key === 'Home'
    ? 0
    : event.key === 'End'
      ? cards.length - 1
      : Math.max(0, Math.min(cards.length - 1, current + (event.key === 'ArrowRight' ? 1 : -1)))
  cards[index]?.focus({ preventScroll: true })
  cards[index]?.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: prefersReducedMotion() ? 'instant' : 'smooth' })
}

watch([() => props.rail, () => shown.value.length], () => {
  void nextTick(() => {
    observer?.disconnect()
    if (props.rail && listRef.value) {
      observer = new ResizeObserver(measure)
      observer.observe(listRef.value)
    }
    measure()
  })
}, { immediate: true, flush: 'post' })

onBeforeUnmount(() => observer?.disconnect())

defineExpose({ canPrev, canNext, move })
</script>

<template>
  <div v-if="shown.length" class="video-grid-host">
    <div
      ref="listRef"
      class="video-grid"
      :class="{ 'is-rail': rail }"
      role="list"
      :aria-label="label"
      @scroll.passive="measure"
      @keydown="navigate"
    >
      <div
        v-for="{ video, index } in shown"
        :key="video.videoId"
        class="video-grid-item"
        role="listitem"
      >
        <button
          type="button"
          class="video-card"
          :class="{ 'is-playing': isCurrent(video) }"
          :aria-label="t('catalog.playVideo', { title: video.title })"
          :aria-current="isCurrent(video) ? 'true' : undefined"
          data-video-card
          :disabled="player.videoAccess === 'blocked'"
          :title="player.videoAccess === 'blocked' ? t('player.videoDataSaver') : undefined"
          @pointerenter="preparation.schedule(video.videoId, $event)"
          @pointerleave="preparation.cancel"
          @focus="preparation.schedule(video.videoId, $event)"
          @blur="preparation.cancel"
          @click="play(index)"
        >
          <span class="video-thumb">
            <img
              v-if="thumbnailSrc(video.artwork) && !broken[thumbnailSrc(video.artwork)!]"
              :src="thumbnailSrc(video.artwork)"
              alt=""
              loading="lazy"
              decoding="async"
              referrerpolicy="no-referrer"
              @error="broken[thumbnailSrc(video.artwork)!] = true"
            >
            <span v-else class="video-thumb-fallback" aria-hidden="true">
              <OIcon name="music" :size="28" />
            </span>
            <span class="video-play-overlay" aria-hidden="true">
              <span class="video-play-badge">
                <OIcon name="play" :size="18" />
              </span>
            </span>
            <span v-if="durationText(video)" class="video-duration" aria-hidden="true">{{ durationText(video) }}</span>
          </span>
          <span class="video-meta">
            <strong class="video-title" :title="video.title">{{ video.title }}</strong>
            <span v-if="artistsText(video)" class="video-artist" :title="artistsText(video)">{{ artistsText(video) }}</span>
            <span v-if="video.views" class="video-views">{{ video.views }}</span>
          </span>
        </button>
      </div>
    </div>
  </div>
</template>

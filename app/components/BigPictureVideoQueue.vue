<script setup lang="ts">
import type { ComponentPublicInstance } from 'vue'
import type { YouTubeSong } from '../../shared/types/music'
import { formatTime } from '../../shared/utils/media'
import { videoQueuePresentation } from '../../shared/utils/queue-drawer'

const emit = defineEmits<{ select: [] }>()
const { t, tp } = useI18n()
const player = usePlayerStore()
const library = useLibraryStore()
const { online } = useMusicConnection()
const rootRef = ref<HTMLElement>()
const menu = ref<string>()
const broken = reactive<Record<string, boolean>>({})
const announcement = ref('')

// Only resolve visible queue cards while Big Picture's video stage is active and online.
const active = computed(() => player.expanded && player.videoMode && library.connected && online.value)
const OBSERVER_ROW_MARGIN = '280px'
const PRUNE_HYSTERESIS_MS = 1000
const cardElements = new Map<string, HTMLElement>()
const visibleKeys = new Set<string>()
const recentlyLeftAt = new Map<string, number>()
let pruneTimer: ReturnType<typeof setTimeout> | undefined
let observer: IntersectionObserver | undefined

const cards = computed(() => player.upcoming.map((row, position) => {
  const key = row.entry.queueId ?? `${row.index}`
  const videoId = row.entry.source === 'youtube' ? row.entry.song.videoId : null
  const match = videoId ? player.videoMatches[videoId] : null
  const resolved = videoId ? player.isVideoResolved(videoId) : false
  const clipVideoId = match?.videoId ?? videoId
  const presentation = videoQueuePresentation(row.entry, row.track, match, !!(clipVideoId && broken[clipVideoId]), resolved, player.failedVideoIds)
  return { row, position, key, presentation }
}))

function clearPruneTimer() {
  if (pruneTimer === undefined) return
  clearTimeout(pruneTimer)
  pruneTimer = undefined
}

function syncVisibleResolutions() {
  if (!active.value) return
  clearPruneTimer()
  const now = Date.now()
  let nextExpiry = Infinity
  for (const [key, leftAt] of recentlyLeftAt) {
    const remaining = PRUNE_HYSTERESIS_MS - (now - leftAt)
    if (remaining <= 0) recentlyLeftAt.delete(key)
    else if (remaining < nextExpiry) nextExpiry = remaining
  }
  const keepVideoIds = new Set<string>()
  const songsToResolve: YouTubeSong[] = []
  for (const item of cards.value) {
    const inView = visibleKeys.has(item.key)
    const inHysteresis = !inView && recentlyLeftAt.has(item.key)
    if (!inView && !inHysteresis) continue
    if (item.row.entry.source !== 'youtube') continue
    const song = item.row.entry.song
    keepVideoIds.add(song.videoId)
    if (inView && item.presentation.kind !== 'video' && player.shouldRequestVideo(song.videoId)) {
      songsToResolve.push(song)
    }
  }
  player.pruneQueuedVideoResolutions(keepVideoIds)
  if (songsToResolve.length) player.resolveQueueVideos(songsToResolve)
  if (Number.isFinite(nextExpiry)) {
    pruneTimer = setTimeout(() => {
      pruneTimer = undefined
      syncVisibleResolutions()
    }, nextExpiry)
  }
}

function stopObserver() {
  clearPruneTimer()
  observer?.disconnect()
  observer = undefined
  visibleKeys.clear()
  recentlyLeftAt.clear()
  player.pruneQueuedVideoResolutions()
}

function startObserver() {
  if (observer || typeof IntersectionObserver === 'undefined' || !rootRef.value) return
  const scroller = rootRef.value.closest('.video-stage-scroller')
  observer = new IntersectionObserver(entries => {
    const now = Date.now()
    for (const entry of entries) {
      const key = (entry.target as HTMLElement).dataset.queueId
      if (!key) continue
      if (entry.isIntersecting) {
        visibleKeys.add(key)
        recentlyLeftAt.delete(key)
      } else {
        if (visibleKeys.delete(key)) recentlyLeftAt.set(key, now)
      }
    }
    syncVisibleResolutions()
  }, { root: scroller, rootMargin: OBSERVER_ROW_MARGIN })
  for (const el of cardElements.values()) observer.observe(el)
}

function setCardRef(key: string, el: Element | ComponentPublicInstance | null) {
  const node = el instanceof HTMLElement ? el : null
  const prev = cardElements.get(key)
  if (prev === node) return
  if (prev) {
    observer?.unobserve(prev)
    cardElements.delete(key)
    visibleKeys.delete(key)
    recentlyLeftAt.delete(key)
  }
  if (node) {
    cardElements.set(key, node)
    observer?.observe(node)
  }
}

watch(active, isActive => {
  if (isActive) startObserver()
  else stopObserver()
})

watch(() => player.upcoming, () => {
  if (active.value) syncVisibleResolutions()
})

onMounted(() => {
  if (active.value) startObserver()
})

onBeforeUnmount(() => {
  stopObserver()
  cardElements.clear()
})

function markBroken(videoId?: string) {
  if (videoId) broken[videoId] = true
}

function backdropStyle(palette: string[]): Record<string, string> | undefined {
  if (!palette.length) return undefined
  const a = palette[0]
  const b = palette[1] ?? a
  return { background: `linear-gradient(135deg, ${a}, ${b})` }
}

function playItem(index: number) {
  menu.value = undefined
  player.jump(index)
  emit('select')
}

function move(id: string | undefined, direction: number) {
  if (!id) return
  const rows = player.upcoming
  const i = rows.findIndex(row => row.entry.queueId === id)
  if (i < 0 || i + direction < 0 || i + direction >= rows.length) return
  player.moveInQueue(id, rows[i + (direction > 0 ? 2 : -1)]?.entry.queueId)
  announcement.value = t('player.movedToPosition', { position: i + direction + 1 })
  menu.value = undefined
}

function removeItem(index: number) {
  player.removeFromQueue(index)
  menu.value = undefined
}
</script>

<template>
  <div ref="rootRef" class="video-queue" @click.self="menu = undefined">
    <div class="video-queue-meta">
      <p class="video-queue-count">{{ tp('player.pendingSongs', player.upcoming.length) }}</p>
    </div>
    <p v-if="!cards.length" class="video-queue-empty muted">{{ t('player.queueEmptyHint') }}</p>
    <div v-else class="video-queue-grid" role="list" :aria-label="t('player.queue')">
      <article
        v-for="item in cards"
        :key="item.key"
        :ref="el => setCardRef(item.key, el)"
        role="listitem"
        class="video-queue-card"
        :class="{ 'is-audio-fallback': item.presentation.kind !== 'video' }"
        :data-queue-id="item.key"
        :data-card-kind="item.presentation.kind"
      >
        <button
          type="button"
          class="video-queue-trigger"
          :aria-label="t('player.listenItem', { title: item.row.track?.title || t('common.song') })"
          @click="playItem(item.row.index)"
        >
          <div class="video-queue-frame" :style="item.presentation.kind !== 'video' ? backdropStyle(item.presentation.palette) : undefined">
            <template v-if="item.presentation.kind === 'video' && item.presentation.src">
              <img
                :src="item.presentation.src"
                alt=""
                loading="lazy"
                decoding="async"
                draggable="false"
                @error="markBroken(item.presentation.videoId)"
              >
            </template>
            <template v-else>
              <img
                v-if="item.presentation.artwork"
                :src="item.presentation.artwork"
                alt=""
                class="video-queue-backdrop"
                loading="lazy"
                decoding="async"
                aria-hidden="true"
                draggable="false"
              >
              <span class="video-queue-scrim" aria-hidden="true" />
              <AlbumCover
                class="video-queue-audio-cover"
                :src="item.row.track?.artwork"
                :title="item.row.track?.album"
                :palette="item.presentation.palette"
                :size="512"
              />
              <span v-if="item.presentation.kind === 'audio'" class="video-queue-badge">
                <OIcon name="music" :size="12" />
                <span>{{ t('player.audioOnly') }}</span>
              </span>
            </template>
            <span v-if="item.row.track && item.row.track.duration > 0" class="video-queue-duration">
              {{ formatTime(item.row.track.duration) }}
            </span>
          </div>
          <div class="video-queue-copy">
            <strong>{{ item.row.track?.title }}</strong>
            <span>{{ item.row.track?.artist }}</span>
          </div>
        </button>
        <div class="video-queue-actions">
          <button
            type="button"
            class="icon-button video-queue-more"
            :aria-label="t('player.itemOptions', { title: item.row.track?.title || '' })"
            :aria-expanded="menu === item.key"
            @click.stop="menu = menu === item.key ? undefined : item.key"
          >
            <OIcon name="more" :size="18" />
          </button>
          <Transition name="queue-options">
            <div v-if="menu === item.key" class="video-queue-menu" @click.stop>
              <button type="button" :disabled="item.position === 0" @click="move(item.row.entry.queueId, -1)">{{ t('player.moveUp') }}</button>
              <button type="button" :disabled="item.position === cards.length - 1" @click="move(item.row.entry.queueId, 1)">{{ t('player.moveDown') }}</button>
              <button type="button" @click="removeItem(item.row.index)">{{ t('player.removeFromQueue') }}</button>
            </div>
          </Transition>
        </div>
      </article>
    </div>
    <span class="sr-only" role="status">{{ announcement }}</span>
  </div>
</template>

<style scoped>
/* Isolate each 16:9 card frame and enforce explicit z-order/compositing layers so the blurred backdrop
   cannot occlude the centered cover or «Solo audio» badge inside WebKit's rotated (.picture-turned) scroller. */
.video-queue-frame {
  isolation: isolate;
}
.video-queue-backdrop {
  z-index: 0;
}
.video-queue-scrim {
  z-index: 1;
}
/* Beat :root .album-cover { position: relative } so the cover stays out-of-flow and above the blurred backdrop. */
.video-queue-frame > :deep(.video-queue-audio-cover) {
  position: absolute;
  z-index: 2;
  transform: translate(-50%, -50%) translateZ(0);
}
.video-queue-badge,
.video-queue-duration {
  z-index: 3;
  transform: translateZ(0);
}
</style>

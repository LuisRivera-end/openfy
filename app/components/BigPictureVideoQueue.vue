<script setup lang="ts">
import { formatTime } from '../../shared/utils/media'
import { videoQueuePresentation } from '../../shared/utils/queue-drawer'

const emit = defineEmits<{ select: [] }>()
const { t, tp } = useI18n()
const player = usePlayerStore()
const menu = ref<string>()
const broken = reactive<Record<string, boolean>>({})
const announcement = ref('')

const cards = computed(() => player.upcoming.map((row, position) => {
  const key = row.entry.queueId ?? `${row.index}`
  const match = row.entry.source === 'youtube' ? player.videoMatches[row.entry.song.videoId] : null
  const presentation = videoQueuePresentation(row.entry, row.track, match, !!broken[key])
  return { row, position, key, presentation }
}))

function markBroken(key: string) {
  broken[key] = true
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
  <div class="video-queue" @click.self="menu = undefined">
    <div class="video-queue-meta">
      <p class="video-queue-count">{{ tp('player.pendingSongs', player.upcoming.length) }}</p>
    </div>
    <p v-if="!cards.length" class="video-queue-empty muted">{{ t('player.queueEmptyHint') }}</p>
    <div v-else class="video-queue-grid" role="list" :aria-label="t('player.queue')">
      <article
        v-for="item in cards"
        :key="item.key"
        role="listitem"
        class="video-queue-card"
        :class="{ 'is-audio-fallback': item.presentation.kind === 'audio' }"
        :data-queue-id="item.key"
        :data-card-kind="item.presentation.kind"
      >
        <button
          type="button"
          class="video-queue-trigger"
          :aria-label="t('player.listenItem', { title: item.row.track?.title || t('common.song') })"
          @click="playItem(item.row.index)"
        >
          <div class="video-queue-frame" :style="item.presentation.kind === 'audio' ? backdropStyle(item.presentation.palette) : undefined">
            <template v-if="item.presentation.kind === 'video' && item.presentation.src">
              <img
                :src="item.presentation.src"
                alt=""
                loading="lazy"
                decoding="async"
                draggable="false"
                @error="markBroken(item.key)"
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
              <span class="video-queue-badge">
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

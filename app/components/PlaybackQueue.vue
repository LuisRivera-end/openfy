<script setup lang="ts">
import { formatTime } from '../../shared/utils/media'
import { turnedPlayerKey } from '../composables/useMobileBigPicture'
import { markQueueDragEscape } from '../composables/useQueueDrawerGestures'
/** `panel` docks beside the page (desktop); `sheet` is the body of the queue sheet over the expanded player. */
const { t, tp } = useI18n()
const props = withDefaults(defineProps<{ variant?: 'panel' | 'sheet' }>(), { variant: 'panel' })
const emit = defineEmits<{ select: [] }>()
const sheet = computed(() => props.variant === 'sheet')
const turned = inject(turnedPlayerKey, undefined)
const player = usePlayerStore()
const appearance = useAppearanceStore()
const list = ref<HTMLElement | { $el?: HTMLElement }>(), menu = ref<string>(), announcement = ref('')
const dragging = ref<string>(), before = ref<string>(), dropped = ref(false), landed = ref<string>()
const dragOffset = ref(0)
let movedTimer: ReturnType<typeof setTimeout> | undefined
let originY = 0, pointerY = 0, moved = false, frame = 0
const listEl = (): HTMLElement | undefined => list.value instanceof HTMLElement ? list.value : list.value?.$el
const pointerAlongList = (event: PointerEvent) => turned?.value ? -event.clientX : event.clientY
function move(id: string, direction: number) {
  const rows = player.upcoming, i = rows.findIndex(row => row.entry.queueId === id)
  if (i < 0 || i + direction < 0 || i + direction >= rows.length) return
  player.moveInQueue(id, rows[i + (direction > 0 ? 2 : -1)]?.entry.queueId)
  announcement.value = t('player.movedToPosition', { position: i + direction + 1 })
}
function tick() {
  const container = listEl()
  if (!dragging.value || !container) return
  const rect = container.getBoundingClientRect()
  if (moved) {
    const top = turned?.value ? -rect.right : rect.top
    const bottom = turned?.value ? -rect.left : rect.bottom
    const delta = pointerY < top + 44 ? -10 : pointerY > bottom - 44 ? 10 : 0
    container.scrollTop += delta
    const rows = [...container.querySelectorAll<HTMLElement>('[data-queue-id]')].filter(row => row.dataset.queueId !== dragging.value)
    before.value = rows.find(row => {
      const bounds = row.getBoundingClientRect()
      return pointerY < (turned?.value ? -bounds.right : bounds.top) + row.offsetHeight / 2
    })?.dataset.queueId
  }
  frame = requestAnimationFrame(tick)
}
function start(event: PointerEvent, id: string) {
  if (event.button !== 0) return
  event.preventDefault()
  menu.value = undefined
  window.addEventListener('keydown', cancelWithEscape, true)
  dragging.value = id; originY = pointerY = pointerAlongList(event); dragOffset.value = 0; moved = false; dropped.value = false
  const handle = event.currentTarget as HTMLElement
  handle.focus({ preventScroll: true })
  handle.setPointerCapture(event.pointerId)
  frame = requestAnimationFrame(tick)
}
function motion(event: PointerEvent) {
  if (!dragging.value) return
  pointerY = pointerAlongList(event)
  moved ||= Math.abs(pointerY - originY) > 6
  if (appearance.effectiveMotionUi && moved) dragOffset.value = pointerY - originY
}
function cancelWithEscape(event: KeyboardEvent) {
  if (event.key !== 'Escape') return
  event.preventDefault()
  event.stopPropagation()
  markQueueDragEscape()
  finish(true)
}
function finish(cancel = false) {
  if (!dragging.value) return
  window.removeEventListener('keydown', cancelWithEscape, true)
  // A cancelled drag still generates a click when the pointer is released.
  dropped.value = moved || cancel
  if (!cancel && dragging.value && moved) {
    player.moveInQueue(dragging.value, before.value); announcement.value = t('player.queueOrderUpdated')
    // Briefly tint the row where it landed so the new position is obvious.
    landed.value = dragging.value; clearTimeout(movedTimer); movedTimer = setTimeout(() => { landed.value = undefined }, 1600)
  }
  dragging.value = before.value = undefined; dragOffset.value = 0; cancelAnimationFrame(frame)
}
onBeforeUnmount(() => { clearTimeout(movedTimer); cancelAnimationFrame(frame); window.removeEventListener('keydown', cancelWithEscape, true) })
if (turned) watch(turned, () => finish(true))
</script>
<template>
  <component :is="sheet ? 'div' : 'aside'" :class="sheet ? 'queue-sheet-body' : 'queue-panel glass'" :aria-label="sheet ? undefined : t('player.queue')" @keydown.esc="dragging ? (finish(true), $event.stopPropagation()) : !sheet && (player.queueOpen = false)">
    <header v-if="!sheet"><h2>{{ t('player.queue') }}</h2><button class="icon-button" :aria-label="t('player.closeQueue')" @click="player.queueOpen = false"><OIcon name="close" /></button></header>
    <div v-if="sheet && player.current" class="queue-now"><AlbumCover :src="player.current.artwork" :title="player.current.album" :size="128" /><span class="track-copy"><small>{{ t('player.nowPlaying') }}</small><strong>{{ player.current.title }}</strong><span>{{ player.current.artist }}</span></span></div>
    <p class="queue-count muted">{{ tp('player.pendingSongs', player.upcoming.length) }}</p>
    <p v-if="!player.upcoming.length && !player.nextRound.length" class="queue-empty muted">{{ t('player.queueEmptyHint') }}</p>
    <TransitionGroup ref="list" tag="div" :name="appearance.effectiveMotionUi && appearance.effects ? 'queue-list' : undefined" :css="appearance.effectiveMotionUi && appearance.effects" class="queue-scroll" :class="{ 'queue-dragging': dragging }">
      <div v-for="(row, i) in player.upcoming" :key="row.entry.queueId" :data-queue-id="row.entry.queueId" class="queue-item" :class="{ 'queue-insertion': dragging && before === row.entry.queueId, 'queue-lifted': dragging === row.entry.queueId, 'queue-moved': landed === row.entry.queueId }" :style="dragging === row.entry.queueId && dragOffset ? { transform: `translate3d(0, ${dragOffset}px, 0) scale(1.02)` } : undefined">
        <button class="queue-grip icon-button" :aria-label="t('player.moveItem', { title: row.track?.title || '' })" :aria-description="t('player.moveDescription')" @pointerdown="start($event, row.entry.queueId!)" @pointermove="motion" @pointerup="finish()" @pointercancel="finish(true)" @keydown.alt.up.prevent="move(row.entry.queueId!, -1)" @keydown.alt.down.prevent="move(row.entry.queueId!, 1)" @click="!dropped && (menu = menu === row.entry.queueId ? undefined : row.entry.queueId)">⠿</button>
        <button class="queue-song" :aria-label="t('player.listenItem', { title: row.track?.title || t('common.song') })" @click="player.jump(row.index); emit('select')"><AlbumCover :src="row.track?.artwork" :title="row.track?.album" :size="128" /><span class="track-copy"><strong>{{ row.track?.title }}</strong><span>{{ row.track?.artist }}</span></span></button>
        <span class="queue-duration">{{ formatTime(row.track?.duration || 0) }}</span>
        <button class="icon-button" :aria-label="t('player.itemOptions', { title: row.track?.title || '' })" :aria-expanded="menu === row.entry.queueId" @click="menu = menu === row.entry.queueId ? undefined : row.entry.queueId"><OIcon name="more" :size="18" /></button>
        <Transition name="queue-options">
          <div v-if="menu === row.entry.queueId" class="queue-options">
            <button :disabled="i === 0" @click="move(row.entry.queueId!, -1)">{{ t('player.moveUp') }}</button><button :disabled="i === player.upcoming.length - 1" @click="move(row.entry.queueId!, 1)">{{ t('player.moveDown') }}</button><button @click="player.removeFromQueue(row.index); menu = undefined">{{ t('player.removeFromQueue') }}</button>
          </div>
        </Transition>
      </div>
      <div v-if="dragging && !before" key="__queue_end_marker__" class="queue-end-marker" />
      <section v-if="player.nextRound.length" key="__next_round__" class="queue-next-round" data-testid="queue-next-round">
        <h3 class="queue-count muted">{{ tp('player.nextRound', player.nextRound.length) }}</h3>
        <div v-for="row in player.nextRound" :key="`next:${row.entry.queueId ?? row.index}`" class="queue-item queue-item-next">
          <button class="queue-song" :aria-label="t('player.listenItem', { title: row.track?.title || t('common.song') })" @click="player.jumpToNextRound(row.index); emit('select')"><AlbumCover :src="row.track?.artwork" :title="row.track?.album" :size="128" /><span class="track-copy"><strong>{{ row.track?.title }}</strong><span>{{ row.track?.artist }}</span></span></button>
          <span class="queue-duration">{{ formatTime(row.track?.duration || 0) }}</span>
        </div>
      </section>
    </TransitionGroup>
    <span class="sr-only" role="status">{{ announcement }}</span>
  </component>
</template>

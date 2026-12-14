<script setup lang="ts">
import type { QueueDrawerState } from '../../shared/utils/queue-drawer'
import { turnedPlayerKey } from '../composables/useMobileBigPicture'

const props = withDefaults(defineProps<{
  state: QueueDrawerState
  videoMode: boolean
  mobile?: boolean
  dragOffset?: number
  dragging?: boolean
}>(), {
  mobile: false,
  dragOffset: 0,
  dragging: false,
})

const emit = defineEmits<{
  close: []
  chevron: []
}>()

const { t } = useI18n()
const phone = usePhone()
const turned = inject(turnedPlayerKey, undefined)
const mobileSheet = computed(() => phone.value || props.mobile)
const drawerRef = ref<HTMLElement>()
const bodyRef = ref<HTMLElement>()
const chevronRef = ref<HTMLButtonElement>()
const visible = computed(() => props.state !== 'closed')
const turnedScroll = useTurnedScroll(turned, event => {
  const target = event.target as Element
  if (target.closest('.queue-grip')) return
  const queue = target.closest<HTMLElement>('.queue-scroll')
  return queue && queue.scrollHeight > queue.clientHeight ? queue : bodyRef.value
})

let previousFocus: HTMLElement | null = null

watch(visible, (open, wasOpen) => {
  if (open && !wasOpen) {
    const active = document.activeElement
    previousFocus = active instanceof HTMLElement && !drawerRef.value?.contains(active) ? active : null
  } else if (!open && wasOpen) {
    const target = previousFocus
    previousFocus = null
    if (target?.isConnected && (!document.activeElement || drawerRef.value?.contains(document.activeElement))) {
      target.focus({ preventScroll: true })
    }
  }
})

const drawerStyle = computed<Record<string, string> | undefined>(() => {
  if (!props.dragging || !props.dragOffset) return undefined
  return { '--drawer-drag': `${props.dragOffset}px` }
})

const chevronLabel = computed(() => (props.state === 'open' ? t('player.hideUpcoming') : t('player.expandUpcoming')))

defineExpose({ drawerRef, chevronRef })
</script>

<template>
  <div
    class="bp-queue-layer"
    :class="[
      `is-${state}`,
      {
        'is-video': videoMode,
        'is-dragging': dragging,
      },
    ]"
    :aria-hidden="!visible"
    :inert="!visible"
  >
    <div v-if="visible" class="bp-queue-backdrop" aria-hidden="true" @click="emit('close')" />
    <section
      ref="drawerRef"
      class="bp-queue-drawer"
      :role="visible ? 'dialog' : undefined"
      :aria-label="visible ? t('player.queue') : undefined"
      :style="drawerStyle"
    >
      <div class="bp-queue-handle-bar" :class="{ 'is-mobile-sheet': mobileSheet }">
        <template v-if="mobileSheet">
          <span class="bp-queue-handle-pill" aria-hidden="true" />
          <div class="bp-queue-mobile-header">
            <h2>{{ t('player.queue') }}</h2>
            <button
              ref="chevronRef"
              type="button"
              class="icon-button bp-queue-close"
              :aria-label="t('player.hideUpcoming')"
              @click="emit('close')"
            >
              <OIcon name="close" :size="20" />
            </button>
          </div>
        </template>
        <button
          v-else
          ref="chevronRef"
          type="button"
          class="bp-queue-chevron"
          :aria-label="chevronLabel"
          :aria-expanded="state === 'open'"
          @click="emit('chevron')"
        >
          <OIcon :name="state === 'open' ? 'down' : 'chevronUp'" :size="20" />
        </button>
      </div>
      <div ref="bodyRef" class="bp-queue-body" v-bind="turnedScroll">
        <BigPictureVideoQueue v-if="videoMode" @select="emit('close')" />
        <PlaybackQueue v-else variant="sheet" @select="emit('close')" />
      </div>
    </section>
  </div>
</template>

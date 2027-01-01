<script setup lang="ts">
import { computed, ref, onBeforeUnmount, watch } from 'vue'
import { Pause, Play } from '@lucide/vue'
import type { MediaRef, Mood } from '../shared/policy'
import type { SocialController } from './controller'
import { dataUrl, fetchFrames, type Frames } from './media'
const props = defineProps<{ client: SocialController, owner: string, name: string, media?: MediaRef, banner?: boolean, mood?: Mood, preview?: Frames }>()
const emit = defineEmits<{ poster: [image: HTMLImageElement] }>()
let sampled = ''
function loaded(e: Event) {
  if (!props.banner || !file.value || sampled === file.value.id) return
  sampled = file.value.id
  emit('poster', e.target as HTMLImageElement)
}
const file = ref<Frames>()
const motion = window.matchMedia('(prefers-reduced-motion: reduce)')
const lowData = () => (navigator as Navigator & { connection?: {saveData?: boolean} }).connection?.saveData === true
const playing = ref(!motion.matches && !lowData())
const frame = ref(0)
const failed = ref(false)
const color = computed(() => props.mood?.color || '#29976e')
const image = computed(() => file.value?.parts[frame.value] || file.value?.parts[0])
const generated = computed(() => props.banner && !props.media && !props.preview)
const animate = computed(() => (props.media?.frames || file.value?.parts.length || 0) > 1 ||
  generated.value && props.mood?.effect && props.mood.effect !== 'still')
function reduced() { if (motion.matches || lowData()) playing.value = false }
motion.addEventListener?.('change', reduced)
let request = 0, timer: ReturnType<typeof setInterval> | undefined
async function load(force = false) {
  const id = ++request
  failed.value = false
  file.value = props.preview
  frame.value = 0
  if (props.preview || !props.media || !props.client.state.foreground || !props.client.state.online) return
  try {
    const next = await fetchFrames(props.client, props.owner, props.media.id, props.banner ? 'banner' : 'avatar', force)
    if (id !== request) return
    file.value = next
    if (next?.still) playing.value = false
  } catch { if (id === request) failed.value = true }
}
function toggle() {
  playing.value = !playing.value
  if (playing.value && file.value?.still) void load(true)
}
watch([() => props.owner, () => props.media?.id, () => props.preview, () => props.client.state.generation,
  () => props.client.state.online, () => props.client.state.foreground], () => void load(), { immediate: true })
watch(() => [file.value, playing.value, props.client.state.foreground], () => {
  clearInterval(timer)
  const data = file.value
  if (playing.value && data && data.parts.length > 1 && props.client.state.foreground) {
    timer = setInterval(() => { frame.value = (frame.value + 1) % data.parts.length }, 1000 / data.fps)
  }
}, { immediate: true })
onBeforeUnmount(() => { request++; clearInterval(timer); motion.removeEventListener?.('change', reduced) })
</script>
<template>
  <div class="of-portrait" :class="[banner ? 'of-art' : 'of-avatar', generated && 'of-' + (mood?.effect || 'still'), { 'of-paused': !playing || !client.state.foreground }]"
    :style="{ '--of-color': color, '--of-intensity': (mood?.intensity ?? 65) / 100, '--of-speed': 5 / (mood?.speed || 1) + 's' }">
    <img v-if="image" :src="dataUrl(image)" @load="loaded" alt="" draggable="false">
    <template v-if="banner">
      <div v-if="generated" class="of-art-light"></div>
      <svg v-if="generated" class="of-orbits" aria-hidden="true" viewBox="0 0 800 250" preserveAspectRatio="xMidYMid slice">
        <g transform="translate(580 140) rotate(-24)">
          <ellipse v-for="i in 19" :key="i" :cx="i * 3" cy="0" :rx="55 + i * 14" :ry="43 + i * 6" />
        </g>
      </svg>
      <button v-if="animate && !failed" class="of-icon of-motion" :aria-label="playing ? 'Pausar animación' : 'Reproducir animación'" @click.stop="toggle">
        <Pause v-if="playing" :size="15" /><Play v-else :size="15" />
      </button>
    </template>
    <span v-else-if="!image" aria-hidden="true">{{ name.trim().slice(0, 1).toUpperCase() || '♪' }}</span>
  </div>
</template>

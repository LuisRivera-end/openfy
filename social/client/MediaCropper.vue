<script setup lang="ts">
import { computed, onBeforeUnmount, ref } from 'vue'
import { Move, Minus, Plus, RotateCcw, Check, Pause, Play } from '@lucide/vue'
import type { MediaKind } from '../shared/policy'
import { centered, cropRect, maxZoom, moveCrop, type Point, type Crop } from './crop'
import SocialDialog from './SocialDialog.vue'
const props = defineProps<{ file: File, kind: MediaKind, pending: boolean, error: string, moderator: boolean }>()
const emit = defineEmits<{ cancel: [], confirm: [crop: Crop] }>()
const banner = props.kind === 'banner'
const video = props.file.type.startsWith('video/')
const animated = video || props.file.type === 'image/gif'
const src = URL.createObjectURL(props.file)
const surface = ref<HTMLElement>(), movie = ref<HTMLVideoElement>(), still = ref<HTMLCanvasElement>()
const playing = ref(banner && !matchMedia('(prefers-reduced-motion: reduce)').matches)
const crop = ref(centered())
const failure = ref('')
const width = ref(0), height = ref(0)
const ready = computed(() => !!width.value && !failure.value)
const dragging = ref(false)
const pointers = new Map<number, Point>()
const imageStyle = computed(() => {
  if (!ready.value) return { visibility: 'hidden' as const }
  const ratio = banner ? 3 : 1
  const base = cropRect(width.value, height.value, ratio, 1, centered())
  const box = cropRect(width.value, height.value, ratio, 1, crop.value)
  return {
    width: base.width / ratio * 100 + '%', height: base.height * 100 + '%',
    transform: 'translate3d(' + box.x / base.width * 100 + '%, ' + box.y / base.height * 100 + '%, 0) scale(' + crop.value.zoom + ')',
  }
})
function loaded(e: Event) {
  const el = e.target as HTMLImageElement | HTMLVideoElement
  const w = el instanceof HTMLVideoElement ? el.videoWidth : el.naturalWidth
  const h = el instanceof HTMLVideoElement ? el.videoHeight : el.naturalHeight
  if (!w || !h || w * h > (props.file.type === 'image/gif' ? 12e6 : 50e6)) {
    failure.value = 'Esta imagen es demasiado grande.'
    return
  }
  width.value = w
  height.value = h
  if (!video && animated && still.value) {
    const canvas = still.value
    // drawImage captures the same first frame used for a still avatar.
    canvas.width = w
    canvas.height = h
    canvas.getContext('2d')?.drawImage(el, 0, 0)
  }
  if (video && playing.value) void movie.value?.play().catch(() => { playing.value = false })
}
function toggle() {
  playing.value = !playing.value
  if (!movie.value) return
  if (playing.value) void movie.value.play().catch(() => { playing.value = false })
  else movie.value.pause()
}
function loop() { if (movie.value && movie.value.currentTime >= 6) movie.value.currentTime = 0 }
function move(zoom: number, from?: Point, to?: Point) {
  if (!surface.value || !ready.value || props.pending) return
  const bounds = surface.value.getBoundingClientRect()
  if (!bounds.width || !bounds.height) return
  crop.value = moveCrop(width.value, height.value, bounds.width, bounds.height, crop.value,
    zoom, from ?? { x: bounds.width / 2, y: bounds.height / 2 }, to)
}
function point(e: PointerEvent | WheelEvent) {
  const rect = surface.value!.getBoundingClientRect()
  return { x: e.clientX - rect.left, y: e.clientY - rect.top }
}
function gesture() {
  const [first, second] = pointers.values()
  if (!second) return { center: first!, distance: 0 }
  return { center: { x: (first!.x + second.x) / 2, y: (first!.y + second.y) / 2 },
    distance: Math.hypot(first!.x - second.x, first!.y - second.y) }
}
function down(e: PointerEvent) {
  if (!ready.value || e.button !== 0 || props.pending || pointers.size >= 2) return
  surface.value?.setPointerCapture(e.pointerId)
  pointers.set(e.pointerId, point(e))
  dragging.value = true
}
function drag(e: PointerEvent) {
  if (!pointers.has(e.pointerId)) return
  const before = gesture()
  pointers.set(e.pointerId, point(e))
  const after = gesture()
  move(crop.value.zoom * (before.distance > 1 ? after.distance / before.distance : 1), before.center, after.center)
}
function up(e: PointerEvent) {
  pointers.delete(e.pointerId)
  dragging.value = !!pointers.size
}
function wheel(e: WheelEvent) {
  move(crop.value.zoom * Math.exp(-e.deltaY * (e.deltaMode === 0 ? .002 : .035)), point(e))
}
function keydown(e: KeyboardEvent) {
  const step = e.shiftKey ? 24 : 6
  const delta: Record<string, Point> = { ArrowDown: {x:0,y:step}, ArrowUp: {x:0,y:-step}, ArrowLeft: {x:-step,y:0}, ArrowRight: {x:step,y:0} }
  if (delta[e.key]) move(crop.value.zoom, {x:0,y:0}, delta[e.key])
  else if (e.key === '+' || e.key === '=') move(crop.value.zoom + .1)
  else if (e.key === '-') move(crop.value.zoom - .1)
  else return
  e.preventDefault()
}
onBeforeUnmount(() => {
  pointers.clear()
  movie.value?.pause()
  URL.revokeObjectURL(src)
})
</script>
<template>
  <SocialDialog :title="banner ? 'Ajustar banner' : 'Ajustar foto'" size="crop" :locked="pending" @close="emit('cancel')">
    <div class="of-cut" :class="{ 'of-cut-avatar': !banner }">
      <div ref="surface" class="of-crop-view" :class="{ 'is-dragging': dragging }" role="group" tabindex="0"
        aria-label="Área de recorte" aria-describedby="of-drag-help"
        @pointerdown="down" @pointermove="drag" @pointerup="up" @pointercancel="up" @lostpointercapture="up"
        @wheel.prevent="wheel" @keydown="keydown" @contextmenu.prevent>
        <video v-if="video" ref="movie" :style="imageStyle" :src="src" muted playsinline preload="auto" loop
          @loadeddata="loaded" @timeupdate="loop" @error="failure = 'El dispositivo no puede abrir este vídeo.'"/>
        <img v-else v-show="!animated || playing" :style="imageStyle" :src="src" alt="" draggable="false"
          @load="loaded" @error="failure = 'El dispositivo no puede abrir esta imagen.'">
        <canvas v-if="!video && animated" v-show="!playing" ref="still" :style="imageStyle"/>
        <div class="of-crop-guide" aria-hidden="true"/>
      </div>
    </div>
    <div class="of-cut-controls">
      <div class="of-zoom">
        <button class="of-icon" aria-label="Alejar" :disabled="pending || crop.zoom <= 1" @click="move(crop.zoom - .1)"><Minus :size="17"/></button>
        <input type="range" aria-label="Acercamiento" :disabled="pending" min="1" :max="maxZoom" step=".01"
          :value="crop.zoom" @input="move(Number(($event.target as HTMLInputElement).value))">
        <button class="of-icon" aria-label="Acercar" :disabled="pending || crop.zoom >= maxZoom" @click="move(crop.zoom + .1)"><Plus :size="17"/></button>
        <output>{{ Math.round(crop.zoom * 100) }}%</output>
        <button v-if="banner && animated" class="of-icon" :aria-label="playing ? 'Pausar vista previa' : 'Reproducir vista previa'" @click="toggle">
          <Pause v-if="playing" :size="16"/><Play v-else :size="16"/>
        </button>
      </div>
      <p id="of-drag-help" class="of-hint"><Move :size="17"/> Arrastra para mover. Usa dos dedos, la rueda o el control para acercar.</p>
      <p v-if="banner && animated" class="of-hint">Se guardan los primeros seis segundos sin sonido.</p>
      <p v-if="failure || error" role="alert" class="of-danger">{{ failure || error }}</p>
    </div>
    <div class="of-actions of-cut-actions">
      <button type="button" class="of-link" :disabled="pending" @click="crop = centered()"><RotateCcw :size="16"/> Restablecer</button>
      <button type="button" class="of-primary" :disabled="pending || !ready" @click="emit('confirm', { ...crop })">
        <Check :size="17"/>{{ pending ? 'Preparando…' : moderator ? banner ? 'Guardar banner' : 'Guardar foto' : 'Enviar a revisión' }}
      </button>
    </div>
  </SocialDialog>
</template>

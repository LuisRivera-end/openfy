<script setup lang="ts">
import { Camera, Image, X } from '@lucide/vue'
import { onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { parseInvite } from './host'

const props = defineProps<{ foreground: boolean }>()
const emit = defineEmits<{ value: [data: string], close: [] }>()
const player = ref<HTMLVideoElement>()
const picker = ref<HTMLInputElement>()
const active = ref(false)
const message = ref('')
let stream: MediaStream | undefined
let timer: ReturnType<typeof setTimeout> | undefined
let serial = 0
let mounted = false

function stop() {
  serial++
  clearTimeout(timer)
  stream?.getTracks().forEach(track => track.stop())
  stream = undefined
  if (player.value) player.value.srcObject = null
  active.value = false
}
function close() { stop(); emit('close') }
function finish(value: string) {
  stop()
  if (parseInvite(value)) emit('value', value)
  else message.value = 'Ese QR no es una invitación de Amigos. Los de sincronización se abren en Ajustes.'
}
function available(run: number) {
  return run === serial && mounted && props.foreground && !document.hidden
}
async function decode(source: CanvasImageSource, width: number, height: number, limit: number) {
  const ratio = Math.min(1, limit / Math.max(width, height))
  const canvas = document.createElement('canvas')
  canvas.width = Math.max(1, Math.round(width * ratio))
  canvas.height = Math.max(1, Math.round(height * ratio))
  const ctx = canvas.getContext('2d', { willReadFrequently: true })
  if (!ctx) throw new Error()
  ctx.drawImage(source, 0, 0, canvas.width, canvas.height)
  const pixels = ctx.getImageData(0, 0, canvas.width, canvas.height)
  const { default: jsQR } = await import('jsqr')
  return jsQR(pixels.data, pixels.width, pixels.height, { inversionAttempts: 'dontInvert' })?.data
}
async function frame(run: number, video: HTMLVideoElement) {
  if (!available(run)) return
  try {
    if (video.readyState >= 2 && video.videoWidth && video.videoHeight) {
      const value = await decode(video, video.videoWidth, video.videoHeight, 640)
      if (!available(run)) return
      if (value) { finish(value); return }
    }
    timer = setTimeout(() => void frame(run, video), 240)
  } catch {
    if (available(run)) { stop(); message.value = 'No se pudo leer la cámara. Elige una imagen o pega el código.' }
  }
}
async function start() {
  stop()
  const run = serial
  if (!available(run)) return
  if (!navigator.mediaDevices?.getUserMedia) {
    message.value = 'La cámara no está disponible aquí. Elige una imagen o pega el código.'
    return
  }
  active.value = true
  message.value = 'Apunta al QR de Amigos. La imagen se procesa solo en este dispositivo.'
  try {
    const media = await navigator.mediaDevices.getUserMedia({
      video: { facingMode: { ideal: 'environment' }, width: { ideal: 960 } }, audio: false,
    })
    const video = player.value
    if (!available(run) || !video) { media.getTracks().forEach(track => track.stop()); return }
    stream = media
    for (const track of media.getVideoTracks()) track.addEventListener('ended', () => {
      if (available(run)) { stop(); message.value = 'La cámara se desconectó. Puedes intentarlo de nuevo.' }
    }, { once: true })
    video.srcObject = media
    await video.play()
    await frame(run, video)
  } catch {
    if (available(run)) { stop(); message.value = 'No se pudo abrir la cámara. Revisa el permiso, elige una imagen o pega el código.' }
  }
}
async function readImage() {
  const file = picker.value?.files?.[0]
  if (!file || !picker.value) return
  picker.value.value = ''
  stop()
  const run = serial
  if (!/^image\/(png|jpeg|webp)$/.test(file.type) || file.size > 10_000_000) {
    message.value = 'Elige un PNG, JPEG o WebP de hasta 10 MB.'
    return
  }
  const url = URL.createObjectURL(file)
  try {
    const img = document.createElement('img')
    img.src = url
    await img.decode()
    if (!available(run)) return
    const value = await decode(img, img.naturalWidth, img.naturalHeight, 1400)
    if (!available(run)) return
    if (value) finish(value)
    else message.value = 'No se encontró un QR. Prueba con otra imagen.'
  } catch { if (available(run)) message.value = 'No se pudo leer la imagen de la invitación.' }
  finally { URL.revokeObjectURL(url) }
}
function hide() { if (document.hidden) close() }
watch(() => props.foreground, value => { if (!value) close() })
onMounted(() => {
  mounted = true
  document.addEventListener('visibilitychange', hide)
  window.addEventListener('pagehide', close)
  void start()
})
onBeforeUnmount(() => {
  mounted = false
  document.removeEventListener('visibilitychange', hide)
  window.removeEventListener('pagehide', close)
  stop()
})
</script>
<template>
  <section class="of-camera of-stack" aria-label="Lector de invitaciones">
    <video v-show="active" ref="player" playsinline muted aria-label="Vista de la cámara"></video>
    <p role="status">{{ message }}</p>
    <input ref="picker" hidden type="file" accept="image/jpeg,image/png,image/webp" aria-label="Imagen de la invitación" @change="readImage">
    <div class="of-actions">
      <button v-if="!active" class="of-chip" @click="start"><Camera :size="16"/> Abrir cámara</button>
      <button class="of-chip" @click="stop(); picker?.click()"><Image :size="16"/> Leer imagen QR</button>
      <button class="of-link" @click="close"><X :size="16"/> Cerrar lector</button>
    </div>
  </section>
</template>

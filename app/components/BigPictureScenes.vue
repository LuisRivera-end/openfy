<script setup lang="ts">
import type { LyricsLine } from '../../shared/types/lyrics'
import lyricIconsJson from '../../shared/lyric-icons.json'
import { BIG_PICTURE_SCENES, kineticStack, kineticWords, sceneAt, sceneSections, type KineticWord, type LyricIcon, type SceneSection } from '../../shared/utils/kinetic'
import { loadArtwork } from '../composables/useArtwork'
import { PHONE_AMBIENT } from '../lib/ambient-gl'
import { audioBands } from '../lib/audio-graph'
import { createScenesRenderer, type ScenesRenderer } from '../lib/scenes-gl'
import { fallbackScenesTint, resolveScenesPalette, sampleScenesTint, SCENES_BOX_INK, type SceneRgb } from '../lib/scenes-palette'

const lyricIcons = lyricIconsJson as Record<LyricIcon, { tilt: number; paths: string[] }>

const props = defineProps<{
  trackId: string
  lines: LyricsLine[] | null
  artwork: string | null
  palette: string[]
  playing: boolean
}>()

const player = usePlayerStore()
const appearance = useAppearanceStore()
const surface = ref<HTMLElement>()
const canvas = ref<HTMLCanvasElement>()
const stack = ref<HTMLElement>()
const rendererType = ref<'webgl' | 'css'>('css')
const prefersReduced = ref(false)
const hidden = ref(false)
const reduced = computed(() => prefersReduced.value || !appearance.effects)
const running = computed(() => props.playing && player.playing && !hidden.value)
const animating = computed(() => running.value && !reduced.value)

const clock = ref(player.position)
const words = computed<KineticWord[]>(() => props.lines ? kineticWords(props.lines, props.trackId) : [])
const sections = computed<SceneSection[]>(() => sceneSections(words.value, props.trackId))
const section = computed(() => sceneAt(sections.value, clock.value))
const scene = computed(() => section.value.scene)
const sung = computed(() => kineticStack(words.value, clock.value))
const prev = computed(() => sung.value.prev)
const current = computed(() => sung.value.current)
const next = computed(() => sung.value.next)
const fullLine = computed(() => current.value && props.lines?.[current.value.line]?.text)
const visibleWords = computed(() => {
  const entries = []
  if (prev.value) entries.push({ role: 'prev', word: prev.value })
  if (current.value) entries.push({ role: 'current', word: current.value })
  if (next.value) entries.push({ role: 'next', word: next.value })
  return entries
})

const sampledTint = shallowRef<SceneRgb | null>(null)
const colors = computed(() => resolveScenesPalette(scene.value, sampledTint.value ?? fallbackScenesTint(props.palette)))
const cssRgb = (rgb: SceneRgb) => `rgb(${rgb.map(channel => channel * 255).join(' ')})`
const sceneStyle = computed(() => ({
  '--scenes-accent': cssRgb(colors.value.accent),
  '--scenes-vignette': cssRgb(colors.value.vignette),
  '--scenes-box-ink': SCENES_BOX_INK,
  '--scenes-word-in': `${BIG_PICTURE_SCENES.wordInMs}ms`,
}))

let renderer: ScenesRenderer | null = null
let clockFrame = 0
let observer: ResizeObserver | undefined
let reducedQuery: MediaQueryList | undefined
let measure: CanvasRenderingContext2D | null = null
let scrimLayout = { center: .5, right: 0, wordRight: 0 }
let scrimRight = 0

// Use the media clock while playing. Only a real jump interrupts its frame-by-frame timing.
watch(() => player.position, value => {
  if (!clockFrame || Math.abs(value - clock.value) > .75) clock.value = value
})
watch(() => props.trackId, () => { clock.value = player.position }, { flush: 'sync' })

function tick() {
  clockFrame = 0
  if (!running.value || !words.value.length) return
  clock.value = player.livePosition()
  clockFrame = requestAnimationFrame(tick)
}

function restartClock() {
  cancelAnimationFrame(clockFrame)
  clockFrame = 0
  clock.value = running.value ? player.livePosition() : player.position
  if (running.value && words.value.length) clockFrame = requestAnimationFrame(tick)
}
watch([running, words], restartClock)

watch(() => props.artwork, async (source, _, onCleanup) => {
  sampledTint.value = null
  if (!source || !import.meta.client) return
  let stale = false
  onCleanup(() => { stale = true })
  try {
    const image = await loadArtwork(source, 128)
    if (!stale) sampledTint.value = sampleScenesTint(image)
  } catch {
    // The supplied palette covers unavailable or unreadable artwork.
  }
}, { immediate: true })

function fitWord(word: HTMLElement | null, size: number, available: number) {
  if (!word) return size
  // offsetWidth includes the star and box padding, independent of stage rotation and word animation.
  word.style.fontSize = `${size}px`
  const fitted = size * Math.min(1, available / Math.max(1, word.offsetWidth))
  word.style.fontSize = `${fitted}px`
  return fitted
}

function fitWords() {
  const stage = surface.value, area = stack.value
  if (!stage || !area || !stage.clientWidth || !stage.clientHeight) return
  const style = getComputedStyle(area)
  const baseSize = Number.parseFloat(style.fontSize)
  const previous = area.querySelector<HTMLElement>('.is-prev')
  const word = area.querySelector<HTMLElement>('.is-current')
  const following = area.querySelector<HTMLElement>('.is-next')
  const width = Math.max(1, area.clientWidth - 3)
  let currentSize = baseSize
  if (measure && current.value) {
    measure.font = `${style.fontWeight} ${baseSize}px ${style.fontFamily}`
    const ink = measure.measureText(current.value.text)
    // Tame words with both tall ascenders and descenders, as in the approved stack.
    currentSize *= Math.min(1, baseSize * .8 / Math.max(1, ink.actualBoundingBoxAscent + ink.actualBoundingBoxDescent))
  }
  const neighborSize = fitWord(word, currentSize, width) * .28
  area.style.setProperty('--scenes-neighbor-size', `${neighborSize}px`)
  fitWord(previous, neighborSize, width / 1.16)
  fitWord(following, neighborSize, width)

  const right = Math.max(
    word ? word.offsetLeft + word.offsetWidth : 0,
    previous ? previous.offsetLeft + previous.offsetWidth * 1.16 : 0,
    following ? following.offsetLeft + following.offsetWidth : 0,
  )
  scrimLayout = {
    center: (area.offsetTop + area.offsetHeight / 2) / stage.clientHeight,
    right: (area.offsetLeft + area.offsetWidth) / stage.clientWidth + .025,
    wordRight: right ? (area.offsetLeft + right) / stage.clientWidth + .025 : 0,
  }
}

function lyricScrim(): [number, number, number] {
  if (!words.value.length) return [0, 0, 0]
  // A still needs enough coverage for future words without redrawing on each lyric change.
  if (!animating.value) return [scrimLayout.center, scrimLayout.right, .32]
  scrimRight = Math.max(scrimLayout.wordRight, scrimRight - .018)
  const style = current.value?.style
  const ceiling = style === 'accent' || style === 'icon' ? .32 : .36
  return [scrimLayout.center, scrimRight, ceiling]
}

function resize() {
  if (hidden.value) return
  fitWords()
  renderer?.resize()
  renderer?.renderOnce()
}

function syncRenderer(sceneChanged: boolean, instant: boolean) {
  if (!renderer) return
  renderer.setActive(animating.value)
  if (sceneChanged) renderer.setScene(scene.value, instant || !animating.value)
  renderer.setPalette(colors.value)
  if (!hidden.value) renderer.renderOnce()
}

watch([scene, reduced, () => props.trackId, animating, colors, hidden, () => words.value.length > 0],
  ([name, reducedNow, id], [previousName, reducedBefore, previousId]) => {
    const instant = id !== previousId || (reducedNow && !reducedBefore)
    syncRenderer(instant || name !== previousName, instant)
  }, { flush: 'post' })
watch([visibleWords, stack], fitWords, { flush: 'post' })

function onVisibility() {
  hidden.value = document.hidden
  if (hidden.value) renderer?.setActive(false)
  else resize()
}
function onReduced() { prefersReduced.value = reducedQuery?.matches ?? false }
function useFallback() {
  renderer?.dispose()
  renderer = null
  rendererType.value = 'css'
}

onMounted(() => {
  reducedQuery = matchMedia('(prefers-reduced-motion: reduce)')
  onReduced()
  hidden.value = document.hidden
  reducedQuery.addEventListener('change', onReduced)
  document.addEventListener('visibilitychange', onVisibility)
  document.fonts.addEventListener('loadingdone', fitWords)
  document.fonts.addEventListener('loadingerror', fitWords)
  measure = document.createElement('canvas').getContext('2d')

  if (canvas.value) {
    const touch = matchMedia('(pointer: coarse)').matches
    renderer = createScenesRenderer(canvas.value, useFallback, { ...(touch ? PHONE_AMBIENT : {}), lyricScrim })
    if (renderer) {
      rendererType.value = 'webgl'
      renderer.setPulse(audioBands)
    }
  }
  // Observe the available stack area as well as the stage so dock and orientation changes refit it.
  observer = new ResizeObserver(resize)
  if (surface.value) observer.observe(surface.value)
  if (stack.value) observer.observe(stack.value)
  resize()
  syncRenderer(true, true)
  restartClock()
})

watch(stack, (element, previous) => {
  if (previous) observer?.unobserve(previous)
  if (element) observer?.observe(element)
}, { flush: 'post' })

onBeforeUnmount(() => {
  cancelAnimationFrame(clockFrame)
  observer?.disconnect()
  reducedQuery?.removeEventListener('change', onReduced)
  document.removeEventListener('visibilitychange', onVisibility)
  document.fonts.removeEventListener('loadingdone', fitWords)
  document.fonts.removeEventListener('loadingerror', fitWords)
  renderer?.dispose()
})
</script>

<template>
  <div
    ref="surface"
    class="scenes"
    :data-scene="scene"
    :data-section="section.index"
    :data-renderer="rendererType"
    :data-reduced-motion="reduced"
    :style="sceneStyle"
    aria-hidden="false"
  >
    <canvas ref="canvas" class="scenes-canvas" aria-hidden="true" />
    <div v-if="lines" ref="stack" class="scenes-stack" aria-hidden="true">
      <span
        v-for="{ role, word } in visibleWords"
        :key="`${word.line}:${word.word}`"
        class="scenes-word"
        :class="`is-${role}`"
        :data-style="word.style"
        :data-icon="role === 'current' && word.style === 'icon' ? word.icon : undefined"
        :data-line="word.line"
        :data-word="word.word"
      >
        <svg
          v-if="role === 'current' && word.style === 'icon' && word.icon"
          class="scenes-icon"
          :data-icon="word.icon"
          viewBox="0 0 24 24"
          fill="currentColor"
          fill-rule="evenodd"
          :style="lyricIcons[word.icon].tilt ? { transform: `rotate(${lyricIcons[word.icon].tilt}deg)` } : undefined"
          aria-hidden="true"
        ><path v-for="d in lyricIcons[word.icon].paths" :key="d" :d="d" /></svg>{{ word.text }}
      </span>
    </div>
    <p v-if="fullLine" class="sr-only">{{ fullLine }}</p>
  </div>
</template>

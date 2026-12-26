<script setup lang="ts">
import type { LyricsLine } from '../../shared/types/lyrics'
import lyricIconsJson from '../../shared/lyric-icons.json'
import { BIG_PICTURE_SCENES, kineticStack, kineticWords, sceneAt, sceneSections, type KineticWord, type LyricIcon, type SceneSection } from '../../shared/utils/kinetic'
import { loadArtwork } from '../composables/useArtwork'
import { PHONE_AMBIENT } from '../lib/ambient-gl'
import { audioBands } from '../lib/audio-graph'
import { createScenesRenderer, type ScenesRenderer } from '../lib/scenes-gl'
import {
  WEB_SCENES,
  atmosphereGain,
  fallbackScenesColors,
  motionSpeedParams,
  normalizeScenesAtmosphere,
  normalizeScenesBlendBalance,
  normalizeScenesBlendMode,
  normalizeScenesLayout,
  normalizeScenesMotionSpeed,
  normalizeScenesMotionStyle,
  normalizeScenesTypography,
  normalizeWebScene,
  pickWebScene,
  resolveScenesPalette,
  sampleScenesColors,
  SCENES_BOX_INK,
  SCENES_STUDIO_PRESETS,
  type BigPictureSceneChoice,
  type BigPictureSceneMode,
  type SceneRgb,
  type ScenesBlendMode,
  type ScenesColorGrade,
  type ScenesLayout,
  type ScenesMotionSpeed,
  type ScenesMotionStyle,
  type ScenesTypography,
  type WebSceneName,
} from '../lib/scenes-palette'

const lyricIcons = lyricIconsJson as Record<LyricIcon, { tilt: number; paths: string[] }>

const props = defineProps<{
  trackId: string
  lines: LyricsLine[] | null
  artwork: string | null
  palette: string[]
  playing: boolean
  previewTime?: number
  sceneMode?: BigPictureSceneMode
  singleScene?: WebSceneName
  scenePool?: readonly WebSceneName[]
  sceneOverride?: BigPictureSceneChoice
  showContextLine?: boolean
  blendMode?: ScenesBlendMode
  blendScene?: WebSceneName
  blendBalance?: number
  colorGrade?: Partial<ScenesColorGrade>
  layout?: ScenesLayout
  typography?: ScenesTypography
  motionStyle?: ScenesMotionStyle
  motionSpeed?: ScenesMotionSpeed
}>()

const emit = defineEmits<{ 'scene-change': [scene: WebSceneName] }>()

const player = usePlayerStore()
const appearance = useAppearanceStore()
const surface = ref<HTMLElement>()
const canvas = ref<HTMLCanvasElement>()
const stack = ref<HTMLElement>()
const rendererType = ref<'webgl' | 'css'>('css')
const eclipse3D = computed(() => appearance.eclipseAvailable && appearance.scenesEclipse3D)
const eclipseState = ref<'original' | 'loading' | '3d' | 'fallback'>('original')
const prefersReduced = ref(false)
const hidden = ref(false)
const sceneTransitioning = ref(false)
const reduced = computed(() => prefersReduced.value || !appearance.effects)
const preview = computed(() => props.previewTime !== undefined)
const running = computed(() => !preview.value && props.playing && player.playing && !hidden.value)
const animating = computed(() => (preview.value ? props.playing && !hidden.value : running.value) && !reduced.value)

const resolvedBlendMode = computed<ScenesBlendMode>(() => normalizeScenesBlendMode(props.blendMode))
const resolvedBlendScene = computed<WebSceneName>(() => normalizeWebScene(props.blendScene, 'orbit'))
const resolvedBlendBalance = computed<number>(() => normalizeScenesBlendBalance(props.blendBalance))
const resolvedLayout = computed<ScenesLayout>(() => normalizeScenesLayout(props.layout))
const resolvedTypography = computed<ScenesTypography>(() => normalizeScenesTypography(props.typography))
const resolvedMotionStyle = computed<ScenesMotionStyle>(() => normalizeScenesMotionStyle(props.motionStyle))
const resolvedMotionSpeed = computed<ScenesMotionSpeed>(() => normalizeScenesMotionSpeed(props.motionSpeed))
const resolvedAtmosphere = computed(() => normalizeScenesAtmosphere(props.colorGrade?.atmosphere))
const speedParams = computed(() => motionSpeedParams(resolvedMotionSpeed.value))
const scrimMode = computed<'left' | 'center' | 'bottom'>(() =>
  resolvedLayout.value === 'center' ? 'center' : resolvedLayout.value === 'cinema' ? 'bottom' : 'left',
)
const colorMode = computed(() => props.colorGrade?.mode ?? 'album')

const clock = ref(props.previewTime ?? player.position)
watch(() => props.previewTime, time => { if (typeof time === 'number') clock.value = time })
const words = computed<KineticWord[]>(() => props.lines ? kineticWords(props.lines, props.trackId) : [])
const wordsByLine = computed(() => {
  const map = new Map<number, KineticWord[]>()
  for (const word of words.value) {
    let list = map.get(word.line)
    if (!list) {
      list = []
      map.set(word.line, list)
    }
    list.push(word)
  }
  return map
})
const sections = computed<SceneSection[]>(() => sceneSections(words.value, props.trackId))
const section = computed(() => sceneAt(sections.value, clock.value))
const activeScene = computed<WebSceneName>(() => {
  if (props.sceneMode) {
    return pickWebScene(
      props.sceneMode,
      props.singleScene ?? 'aurora',
      props.scenePool ?? WEB_SCENES,
      section.value.index,
      props.trackId,
    )
  }
  return props.sceneOverride && props.sceneOverride !== 'auto'
    ? props.sceneOverride
    : section.value.scene
})

// Keep the still independent of text options. In particular the eclipse has a single shared silhouette.
const gradedStill = computed(() => {
  const grade = props.colorGrade
  if (rendererType.value !== 'css' || grade?.mode !== 'preset') return
  return SCENES_STUDIO_PRESETS.find(p =>
    p.sceneMode === 'single' && p.singleScene === activeScene.value && p.blendMode === resolvedBlendMode.value &&
    (p.blendMode === 'none' || (p.blendScene === resolvedBlendScene.value && p.blendBalance === resolvedBlendBalance.value)) &&
    p.colorPreset === grade.preset && p.colorIntensity === grade.intensity && p.hueShift === grade.hueShift &&
    p.atmosphere === grade.atmosphere,
  )?.id
})

let sceneShiftTimer: ReturnType<typeof setTimeout> | undefined
watch(activeScene, (value, previous) => {
  emit('scene-change', value)
  if (previous !== undefined && value !== previous && !reduced.value && animating.value) {
    sceneTransitioning.value = true
    clearTimeout(sceneShiftTimer)
    sceneShiftTimer = setTimeout(() => { sceneTransitioning.value = false }, 900)
  } else if (reduced.value) {
    sceneTransitioning.value = false
  }
}, { immediate: true })
watch(reduced, isReduced => {
  if (isReduced) {
    clearTimeout(sceneShiftTimer)
    sceneTransitioning.value = false
  }
})

const sung = computed(() => kineticStack(words.value, clock.value))
const prev = computed(() => sung.value.prev)
const current = computed(() => sung.value.current)
const next = computed(() => sung.value.next)
const fullLine = computed(() => current.value && props.lines?.[current.value.line]?.text)
const currentLineWords = computed<KineticWord[]>(() =>
  current.value ? (wordsByLine.value.get(current.value.line) ?? []) : [],
)
const showContext = computed(() =>
  props.showContextLine !== false && !!current.value && currentLineWords.value.length > 1,
)
const visibleWords = computed(() => {
  const entries = []
  if (prev.value) entries.push({ role: 'prev', word: prev.value })
  if (current.value) entries.push({ role: 'current', word: current.value })
  if (next.value) entries.push({ role: 'next', word: next.value })
  return entries
})
const showBreath = computed(() => !!props.lines?.length && !visibleWords.value.length)

const sampledColors = shallowRef<{ primary: SceneRgb; secondary: SceneRgb | null } | null>(null)
const resolvedSource = computed(() => sampledColors.value ?? fallbackScenesColors(props.palette))
const colors = computed(() =>
  resolveScenesPalette(
    activeScene.value,
    resolvedSource.value?.primary ?? null,
    resolvedSource.value?.secondary ?? null,
    props.colorGrade,
  ),
)
const cssRgb = (rgb: SceneRgb) =>
  `rgb(${rgb.map(channel => Math.round(Math.max(0, Math.min(1, channel)) * 255)).join(' ')})`
const paletteStyle = computed(() => ({
  '--scenes-primary': cssRgb(colors.value.primary),
  '--scenes-secondary': cssRgb(colors.value.secondary),
  '--scenes-accent': cssRgb(colors.value.accent),
  '--scenes-deep': cssRgb(colors.value.deep),
  '--scenes-vignette': cssRgb(colors.value.vignette),
}))
// The HUD is a sibling of the scene and shares its resolved artwork colors.
defineExpose({ paletteStyle, eclipseState })
const sceneStyle = computed(() => ({
  ...paletteStyle.value,
  '--scenes-box-ink': SCENES_BOX_INK,
  '--scenes-word-in': `${Math.round(BIG_PICTURE_SCENES.wordInMs * speedParams.value.wordInScale)}ms`,
  '--scenes-word-scale': speedParams.value.wordInScale.toFixed(3),
  '--scenes-blend-balance': resolvedBlendBalance.value.toFixed(3),
}))

let renderer: ScenesRenderer | null = null
let clockFrame = 0
let observer: ResizeObserver | undefined
let reducedQuery: MediaQueryList | undefined
let measure: CanvasRenderingContext2D | null = null
let scrimLayout = { center: .5, right: 0, wordRight: 0 }
let scrimRight = 0
let lastTickMs = 0
let prevBass = 0
let beat = 0
let mountedTrackId = ''

function writeStackDynamics(progress: number, beatLevel: number) {
  const progressStr = progress.toFixed(3)
  const beatStr = beatLevel.toFixed(3)
  stack.value?.style.setProperty('--scenes-progress', progressStr)
  stack.value?.style.setProperty('--scenes-beat', beatStr)
}

function resetStackDynamics() {
  prevBass = 0
  beat = 0
  lastTickMs = 0
  writeStackDynamics(0, 0)
}

// Use the media clock while playing. Only a real jump interrupts its frame-by-frame timing.
watch(() => player.position, value => {
  if (preview.value) return
  if (!clockFrame || Math.abs(value - clock.value) > .75) clock.value = value
})
watch(() => props.trackId, () => { clock.value = player.position }, { flush: 'sync' })

function tick(now: number) {
  clockFrame = 0
  if (!running.value || !words.value.length) return
  clock.value = player.livePosition()
  // Drive word progress illumination and beat micro-lift via CSS variables without Vue re-renders.
  if (animating.value) {
    const dt = lastTickMs ? Math.min(.1, Math.max(.001, (now - lastTickMs) / 1000)) : 1 / 60
    lastTickMs = now
    const bass = audioBands().bass
    const rise = Math.max(0, bass - prevBass)
    prevBass = bass
    const reactivity = speedParams.value.reactivity
    const impulse = Math.min(1.25, (rise * 5.2 + Math.max(0, bass - .32) * .45) * reactivity)
    beat = impulse > beat
      ? beat + (impulse - beat) * (1 - Math.exp(-dt / .035))
      : beat * Math.exp(-dt / .22)
    if (beat < .002) beat = 0
    writeStackDynamics(sung.value.progress, beat)
  }
  clockFrame = requestAnimationFrame(tick)
}

function restartClock() {
  cancelAnimationFrame(clockFrame)
  clockFrame = 0
  clock.value = props.previewTime ?? (running.value ? player.livePosition() : player.position)
  if (!animating.value || !words.value.length) resetStackDynamics()
  if (running.value && words.value.length) clockFrame = requestAnimationFrame(tick)
}
watch([running, words], restartClock)
watch(animating, active => { if (!active) resetStackDynamics() })

watch(() => props.artwork, async (source, _, onCleanup) => {
  sampledColors.value = null
  if (!source || !import.meta.client) return
  let stale = false
  onCleanup(() => { stale = true })
  try {
    const image = await loadArtwork(source, 128)
    if (!stale) sampledColors.value = sampleScenesColors(image)
  } catch {
    // The supplied palette covers unavailable or unreadable artwork.
  }
}, { immediate: true })

function fitWord(word: HTMLElement | null, size: number, available: number) {
  if (!word) return size
  // offsetWidth includes the icon and box padding, independent of stage rotation and word animation.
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
  const padLeft = Number.parseFloat(style.paddingLeft) || 0
  const padRight = Number.parseFloat(style.paddingRight) || 0
  const padTop = Number.parseFloat(style.paddingTop) || 0
  const padBottom = Number.parseFloat(style.paddingBottom) || 0
  const previous = area.querySelector<HTMLElement>('.is-prev')
  const word = area.querySelector<HTMLElement>('.is-current')
  const following = area.querySelector<HTMLElement>('.is-next')
  const contextEl = area.querySelector<HTMLElement>('.scenes-context')
  const innerWidth = Math.max(1, area.clientWidth - padLeft - padRight - 4)
  const innerHeight = Math.max(1, area.clientHeight - padTop - padBottom)

  let currentSize = baseSize
  if (measure && current.value) {
    measure.font = `${style.fontWeight} ${baseSize}px ${style.fontFamily}`
    const ink = measure.measureText(current.value.text)
    // Tame words with both tall ascenders and descenders so the stack keeps balanced vertical proportions.
    currentSize *= Math.min(1, baseSize * .84 / Math.max(1, ink.actualBoundingBoxAscent + ink.actualBoundingBoxDescent))
  }

  // Reserve vertical space for neighbors, gaps, and optional context line so words never bleed into the HUD.
  const rowGap = Number.parseFloat(style.rowGap) || 0
  const contextMarginTop = contextEl ? Number.parseFloat(getComputedStyle(contextEl).marginTop) || 0 : 0
  const contextReserve = contextEl ? contextEl.offsetHeight + contextMarginTop + rowGap : 0
  const availableHeight = Math.max(1, innerHeight - contextReserve - rowGap * 2)
  const isCinema = resolvedLayout.value === 'cinema'
  const neighborRatio = isCinema ? .30 : .28
  const boxFactor = current.value?.style === 'box' ? 1.15 : 1.02
  const maxCurrentByHeight = availableHeight / (boxFactor + neighborRatio * 2)
  currentSize = Math.min(currentSize, maxCurrentByHeight)

  // Leave room for transient scale and italic overhang even on very long tokens.
  let fittedCurrent = fitWord(word, currentSize, innerWidth * (resolvedTypography.value === 'serif' ? .90 : .95))
  let neighborSize = Math.max(12, fittedCurrent * neighborRatio)
  area.style.setProperty('--scenes-neighbor-size', `${neighborSize}px`)
  let fittedPrev = fitWord(previous, neighborSize, innerWidth / 1.12)
  let fittedNext = fitWord(following, neighborSize, innerWidth)

  // Final DOM safety clamp against actual rendered height (handles extreme font metrics or descenders).
  if (area.scrollHeight > area.clientHeight + 1 && visibleWords.value.length) {
    const ratio = Math.max(.48, area.clientHeight / Math.max(1, area.scrollHeight))
    if (word) {
      fittedCurrent *= ratio
      word.style.fontSize = `${fittedCurrent}px`
    }
    neighborSize = Math.max(11, neighborSize * ratio)
    area.style.setProperty('--scenes-neighbor-size', `${neighborSize}px`)
    if (previous) {
      fittedPrev *= ratio
      previous.style.fontSize = `${Math.max(11, fittedPrev)}px`
    }
    if (following) {
      fittedNext *= ratio
      following.style.fontSize = `${Math.max(11, fittedNext)}px`
    }
  }

  // Keep the sung word in view when the full sentence is wider than its column.
  const token = contextEl?.querySelector<HTMLElement>('.is-active-token')
  if (contextEl && token) {
    contextEl.scrollLeft = token.offsetLeft + token.offsetWidth / 2 - contextEl.clientWidth / 2
  }
  const layoutMode = resolvedLayout.value
  const centerY = isCinema
    ? (area.offsetTop + area.offsetHeight * .68) / stage.clientHeight
    : (area.offsetTop + area.offsetHeight / 2) / stage.clientHeight

  if (layoutMode === 'center') {
    const maxWidth = Math.max(
      word ? word.offsetWidth : 0,
      previous ? previous.offsetWidth * 1.12 : 0,
      following ? following.offsetWidth : 0,
      contextEl ? Math.min(innerWidth, contextEl.offsetWidth) : 0,
    )
    const halfArea = Math.min(.46, area.clientWidth / (2 * stage.clientWidth) + .03)
    const halfWords = maxWidth ? Math.min(.46, maxWidth / (2 * stage.clientWidth) + .05) : 0
    scrimLayout = { center: centerY, right: halfArea, wordRight: halfWords }
  } else if (layoutMode === 'cinema') {
    const maxWidth = Math.max(
      word ? word.offsetWidth : 0,
      previous ? previous.offsetWidth * 1.12 : 0,
      following ? following.offsetWidth : 0,
      contextEl ? Math.min(innerWidth, contextEl.offsetWidth) : 0,
    )
    scrimLayout = {
      center: centerY,
      right: Math.min(.92, area.clientWidth / stage.clientWidth),
      wordRight: maxWidth ? Math.min(.92, maxWidth / stage.clientWidth + .08) : 0,
    }
  } else {
    const right = Math.max(
      word ? word.offsetLeft + word.offsetWidth : 0,
      previous ? previous.offsetLeft + previous.offsetWidth * 1.12 : 0,
      following ? following.offsetLeft + following.offsetWidth : 0,
      contextEl ? contextEl.offsetLeft + Math.min(innerWidth, contextEl.offsetWidth) : 0,
    )
    scrimLayout = {
      center: centerY,
      right: (area.offsetLeft + area.offsetWidth) / stage.clientWidth + .025,
      wordRight: right ? (area.offsetLeft + right) / stage.clientWidth + .025 : 0,
    }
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

function syncRenderer(sceneChanged: boolean, instant: boolean, paletteInstant = instant) {
  if (!renderer) return
  renderer.setActive(animating.value)
  if (sceneChanged || !animating.value) renderer.setScene(activeScene.value, instant || !animating.value)
  renderer.setBlend(
    resolvedBlendMode.value,
    resolvedBlendScene.value,
    resolvedBlendBalance.value,
    instant || !animating.value,
  )
  renderer.setStyle({
    atmosphere: atmosphereGain(resolvedAtmosphere.value),
    speedScale: speedParams.value.timeScale,
    reactivity: speedParams.value.reactivity,
    scrimMode: scrimMode.value,
    eclipse3D: eclipse3D.value,
  })
  renderer.setPalette(colors.value, paletteInstant || !animating.value)
  if (!hidden.value) renderer.renderOnce()
}

watch(
  [
    activeScene,
    reduced,
    () => props.trackId,
    animating,
    colors,
    hidden,
    () => words.value.length > 0,
    resolvedBlendMode,
    resolvedBlendScene,
    resolvedBlendBalance,
    resolvedAtmosphere,
    resolvedMotionSpeed,
    scrimMode,
    eclipse3D,
  ],
  ([name, reducedNow, id], [previousName, reducedBefore, previousId]) => {
    const trackChanged = id !== previousId
    const instant = trackChanged || (reducedNow && !reducedBefore)
    syncRenderer(instant || name !== previousName, instant, instant || !mountedTrackId)
    mountedTrackId = id
  },
  { flush: 'post' },
)
watch([visibleWords, showContext, stack, resolvedLayout, resolvedTypography], fitWords, { flush: 'post' })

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
  eclipseState.value = 'original'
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

  // Observe the available stack area as well as the stage; only resize/redraw WebGL2 when the stage itself changes.
  observer = new ResizeObserver((entries) => {
    if (hidden.value) return
    fitWords()
    if (entries.some(entry => entry.target === surface.value)) {
      renderer?.resize()
      renderer?.renderOnce()
    }
  })
  if (surface.value) observer.observe(surface.value)
  if (stack.value) observer.observe(stack.value)
  mountedTrackId = props.trackId
  resize()
  restartClock()
  if (!canvas.value) return
  const touch = matchMedia('(pointer: coarse)').matches
  renderer = createScenesRenderer(canvas.value, useFallback, {
    ...(preview.value ? { resolution: 1, maxFps: 24 } : touch ? PHONE_AMBIENT : {}),
    lyricScrim,
    onFirstFrame: () => { rendererType.value = 'webgl' },
    onAwaitingOriginal: () => { rendererType.value = 'css' },
    onEclipseChange: state => { eclipseState.value = state },
  })
  if (!renderer) return
  if (!preview.value) renderer.setPulse(audioBands)
  renderer.resize()
  syncRenderer(true, true, true)
})

watch(stack, (element, previous) => {
  if (previous) observer?.unobserve(previous)
  if (element) observer?.observe(element)
  if (element && !animating.value) resetStackDynamics()
}, { flush: 'post' })

onBeforeUnmount(() => {
  clearTimeout(sceneShiftTimer)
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
    :class="{ 'is-scene-shifting': sceneTransitioning }"
    :data-scene="activeScene"
    :data-section="section.index"
    :data-preview="preview || undefined"
    :data-renderer="rendererType"
    :data-eclipse="eclipse3D ? eclipseState : undefined"
    :data-reduced-motion="reduced"
    :data-blend-mode="resolvedBlendMode"
    :data-blend-scene="resolvedBlendMode !== 'none' ? resolvedBlendScene : undefined"
    :data-layout="resolvedLayout"
    :data-typography="resolvedTypography"
    :data-motion-style="resolvedMotionStyle"
    :data-motion-speed="resolvedMotionSpeed"
    :data-color-mode="colorMode"
    :style="sceneStyle"
    :aria-hidden="preview || undefined"
  >
    <div v-if="rendererType === 'css'" class="scenes-still" aria-hidden="true">
      <img v-if="gradedStill" class="is-graded" :src="'/scenes/' + gradedStill + '.webp'" alt="">
      <template v-else>
        <img :src="'/scenes/' + activeScene + '.webp'" alt="">
        <img v-if="resolvedBlendMode !== 'none'" :src="'/scenes/' + resolvedBlendScene + '.webp'" alt="">
      </template>
    </div>
    <canvas ref="canvas" class="scenes-canvas" aria-hidden="true" />
    <div v-if="lines" ref="stack" class="scenes-stack" aria-hidden="true">
      <div v-if="showBreath" class="scenes-breath" aria-hidden="true"><span /><span /><span /></div>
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
          :style="lyricIcons[word.icon].tilt ? { '--icon-tilt': `${lyricIcons[word.icon].tilt}deg` } : undefined"
          aria-hidden="true"
        ><path v-for="d in lyricIcons[word.icon].paths" :key="d" :d="d" /></svg><span class="scenes-word-ink">{{ word.text }}</span>
      </span>
      <p v-if="showContext" :key="current?.line" class="scenes-context">
        <template v-for="(token, index) in currentLineWords" :key="`${token.line}:${token.word}`"><span
          :class="{ 'is-active-token': current && token.line === current.line && token.word === current.word }"
        >{{ token.text }}</span>{{ index < currentLineWords.length - 1 ? ' ' : '' }}</template>
      </p>
    </div>
    <p v-if="fullLine" class="sr-only">{{ fullLine }}</p>
  </div>
</template>

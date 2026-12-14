<script setup lang="ts">
import type { MixSceneSignal } from '../stores/player'
import { BIG_PICTURE } from '../../shared/utils/immersive'
import {
  MIX_SCENE,
  mixArrange,
  mixDescribe,
  mixFrameFor,
  mixGrow,
  mixIncomingInFront,
  mixParseArrangement,
  mixPhaseSeconds,
  mixPresents,
  mixSeconds,
  mixStepClock,
  type MixArrangement,
  type MixBox,
  type MixCaptionAlign,
  type MixDescription,
  type MixSceneLayout,
} from '../../shared/utils/mix-scene'

export interface MixCrossVisibility {
  active: boolean
  hideCover: boolean
  hideInfo: boolean
  hideLyrics: boolean
  landed: boolean
}

const props = defineProps<{
  slotEl: HTMLElement | undefined
  stageEl: HTMLElement | undefined
  bigPicture: boolean
  mobile: boolean
  turned: boolean
  idle: boolean
  scenes: boolean
  videoStage: boolean
  portrait: boolean
  layout: string
}>()

const emit = defineEmits<{
  visibility: [state: MixCrossVisibility]
}>()

const { t } = useI18n()
const player = usePlayerStore()
const appearance = useAppearanceStore()
const systemReducedMotion = useMediaQuery('(prefers-reduced-motion: reduce)')

const activeScene = shallowRef<MixSceneSignal | null>(null)
const activeArrangement = ref<MixArrangement>('pair')
const incomingInFront = ref(false)
const showRoles = ref(false)
const fadingOut = ref(false)
const a11yText = ref('')
const labelText = ref('')
const initialFigureText = ref('')
const noteText = ref('')
const railGradient = ref('linear-gradient(90deg, #ffffff, #ffffff)')
const figureLong = ref(false)

const veilRef = ref<HTMLElement>()
const beamsRef = ref<HTMLElement>()
const outCoverRef = ref<HTMLElement>()
const inCoverRef = ref<HTMLElement>()
const outCaptionRef = ref<HTMLElement>()
const inCaptionRef = ref<HTMLElement>()
const bridgeRef = ref<HTMLElement>()
const railRef = ref<HTMLElement>()
const capRef = ref<HTMLElement>()
const figureRef = ref<HTMLElement>()

let rafId = 0
let fadeTimer: ReturnType<typeof setTimeout> | undefined
let landedTimer: ReturnType<typeof setTimeout> | undefined
let a11yTimer: ReturnType<typeof setTimeout> | undefined
let transitionMeasureTimer: ReturnType<typeof setTimeout> | undefined
let resizeObserver: ResizeObserver | undefined

let prevClock: number | null = null
let lastFrameMs = 0
let currentDescription: MixDescription | null = null
let lastFigureRendered = ''
let infoLanded = false
let lyricsLanded = false
let activeGeneration = -1
let landingToFinish = false
const settledGenerations = new Set<number>()

interface MeasuredGeometry {
  slot: MixBox
  stage: MixBox
  viewportWidth: number
  pair: MixSceneLayout
  portrait: boolean
  railTravel: number
}

let geo: MeasuredGeometry | null = null
let glideFrom: MeasuredGeometry | null = null
let glideTo: MeasuredGeometry | null = null
let glideStartedAt = 0
let lastStaticPairWidth = -1
let lastStaticBridgeWidth = -1
let lastStaticBridgeHeight = -1

const canRunEnvironment = computed(() => {
  if (!props.bigPicture && !props.portrait) return false
  if (props.scenes || props.videoStage) return false
  if (!appearance.effects || systemReducedMotion.value) return false
  return true
})

const canPresent = computed(() => {
  const signal = player.mixScene
  if (!signal) return false
  if (!mixPresents(signal.durationSec)) return false
  return canRunEnvironment.value
})

function emitVisibility(vis: MixCrossVisibility) {
  emit('visibility', vis)
}

function railColor(palette?: string[] | null): string {
  const first = palette?.[0]
  if (first && /^#[0-9a-fA-F]{6}/.test(first)) {
    const r = parseInt(first.slice(1, 3), 16)
    const g = parseInt(first.slice(3, 5), 16)
    const b = parseInt(first.slice(5, 7), 16)
    const lift = (channel: number) => Math.round(channel + (255 - channel) * 0.35)
    return `rgb(${lift(r)} ${lift(g)} ${lift(b)})`
  }
  return '#ffffff'
}

function formatFigure(desc: MixDescription, secondsLeft: number): string {
  if (desc.figure.kind === 'seconds') {
    return t('player.mix.seconds', { seconds: mixSeconds(secondsLeft) })
  }
  if (desc.figure.from === desc.figure.to) {
    return t('player.mix.bpm', { bpm: desc.figure.to })
  }
  return t('player.mix.bpmChange', { from: desc.figure.from, to: desc.figure.to })
}

function formatNote(desc: MixDescription): string {
  switch (desc.note.kind) {
    case 'crossfade':
      return t('player.mix.noteCrossfade')
    case 'automix':
      return t('player.mix.noteAutomix')
    case 'tempoSync':
      return t('player.mix.tempoSync')
    case 'key':
      return t('player.mix.key', { key: desc.note.key })
    case 'keyChange':
      return t('player.mix.keyChange', { from: desc.note.from, to: desc.note.to })
  }
}

function measureElementInStage(el: Element | null | undefined): MixBox | null {
  if (!el) return null
  const rect = el.getBoundingClientRect()
  if (rect.width <= 0 || rect.height <= 0) return null
  const stageEl = props.mobile ? props.stageEl : undefined
  if (!stageEl) {
    return { x: rect.left, y: rect.top, width: rect.width, height: rect.height }
  }
  const stageRect = stageEl.getBoundingClientRect()
  const rotation = new DOMMatrixReadOnly(getComputedStyle(stageEl).transform)
  if (rotation.b > 0.5) {
    return {
      x: rect.top - stageRect.top,
      y: stageRect.right - rect.right,
      width: rect.height,
      height: rect.width,
    }
  }
  return {
    x: rect.left - stageRect.left,
    y: rect.top - stageRect.top,
    width: rect.width,
    height: rect.height,
  }
}

function measureGeometry(): MeasuredGeometry | null {
  const stageEl = props.stageEl
  const viewportWidth = props.mobile && stageEl ? stageEl.clientWidth : window.innerWidth
  const viewportHeight = props.mobile && stageEl ? stageEl.clientHeight : window.innerHeight
  if (viewportWidth <= 0 || viewportHeight <= 0) return null

  // In portrait phone mode, .immersive-artwork-slot uses display: contents, so measure .immersive-artwork inside it.
  const artTarget = props.slotEl?.querySelector('.immersive-artwork') ?? props.slotEl
  const slot = measureElementInStage(artTarget)
  if (!slot) return null

  const contentEl = stageEl?.querySelector('.immersive-content')
  const headerEl = contentEl?.querySelector(':scope > header')
  const headerBox = measureElementInStage(headerEl)
  const stageTop = headerBox ? headerBox.y + headerBox.height : 0

  let stageBottom = viewportHeight - 24
  if (!(props.bigPicture && props.idle)) {
    const dockEl = contentEl?.querySelector<HTMLElement>('.immersive-seek')
      ?? contentEl?.querySelector<HTMLElement>('.immersive-transport')
    const dockBox = measureElementInStage(dockEl)
    if (dockBox) {
      let dockY = dockBox.y
      if (dockEl && !props.turned) {
        const m42 = new DOMMatrixReadOnly(getComputedStyle(dockEl).transform).m42
        if (Number.isFinite(m42)) dockY -= m42
      }
      stageBottom = dockY
    }
  }

  const stageHeight = Math.max(120, stageBottom - stageTop)
  const stage: MixBox = { x: 0, y: stageTop, width: viewportWidth, height: stageHeight }
  const isPortrait = props.portrait && !props.bigPicture
  const pair = mixArrange(activeArrangement.value, isPortrait, stage, viewportWidth)

  return {
    slot,
    stage,
    viewportWidth,
    pair,
    portrait: isPortrait,
    railTravel: 0,
  }
}

function applyCaptionBox(el: HTMLElement | undefined, box: MixBox, align: MixCaptionAlign) {
  if (!el) return
  el.style.width = `${Math.max(1, box.width)}px`
  el.style.height = `${Math.max(1, box.height)}px`
  el.style.transform = `translate3d(${box.x}px, ${box.y}px, 0)`
  el.style.textAlign = align === 'start' ? 'left' : align === 'end' ? 'right' : 'center'
}

function applyStaticLayout() {
  if (!geo) return
  const { slot, pair, portrait } = geo
  const arrangement = activeArrangement.value
  showRoles.value = pair.showRoles

  const baseW = Math.max(1, slot.width)
  const baseH = Math.max(1, slot.height)
  for (const el of [outCoverRef.value, inCoverRef.value]) {
    if (!el) continue
    el.style.width = `${baseW}px`
    el.style.height = `${baseH}px`
  }

  applyCaptionBox(outCaptionRef.value, pair.leftCaption, pair.leftCaptionAlign)
  applyCaptionBox(inCaptionRef.value, pair.rightCaption, pair.rightCaptionAlign)

  if (bridgeRef.value) {
    const inset = !portrait && arrangement === 'pair' ? 12 : 0
    const bridgeW = Math.max(40, pair.bridge.width - inset * 2)
    bridgeRef.value.style.width = `${bridgeW}px`
    bridgeRef.value.style.height = `${pair.bridge.height}px`
    bridgeRef.value.style.transform = `translate3d(${pair.bridge.x + inset}px, ${pair.bridge.y}px, 0)`

    if (figureRef.value) {
      if (portrait) {
        figureRef.value.style.fontSize = ''
      } else {
        const maxByHeight = arrangement === 'pair'
          ? 44
          : Math.min(32, Math.max(18, Math.round(pair.bridge.height * 0.27)))
        const chars = Math.max(4, initialFigureText.value.length)
        const fitted = Math.round(Math.min(maxByHeight, Math.max(18, bridgeW / (0.6 * chars))))
        figureRef.value.style.fontSize = `${fitted}px`
      }
    }

    const capW = capRef.value?.offsetWidth || (portrait || arrangement !== 'pair' ? 10 : 16)
    const railW = railRef.value?.clientWidth || bridgeW
    geo.railTravel = Math.max(0, railW - capW)
  }
  lastStaticPairWidth = pair.left.width
  lastStaticBridgeWidth = pair.bridge.width
  lastStaticBridgeHeight = pair.bridge.height
}

function renderFrame(t: number, d: number) {
  if (!geo || !activeScene.value) return
  const { slot, stage, viewportWidth, portrait, railTravel } = geo
  const arrangement = activeArrangement.value
  const state = mixFrameFor(arrangement, portrait, t, d, slot, stage, viewportWidth)

  if (veilRef.value) {
    veilRef.value.style.opacity = String(MIX_SCENE.veilOpacity * state.beams)
  }
  if (beamsRef.value) {
    beamsRef.value.style.opacity = String(MIX_SCENE.beamAlpha * state.beams)
  }

  const baseW = Math.max(1, slot.width)
  const baseH = Math.max(1, slot.height)

  const front = mixIncomingInFront(arrangement, state.outgoingGain, state.incomingGain)
  if (front !== incomingInFront.value) incomingInFront.value = front

  if (outCoverRef.value) {
    const sx = state.outgoing.width / baseW
    const sy = state.outgoing.height / baseH
    outCoverRef.value.style.transform = `translate3d(${state.outgoing.x}px, ${state.outgoing.y}px, 0) scale(${sx}, ${sy})`
    outCoverRef.value.style.opacity = String(state.outgoingOpacity)
    outCoverRef.value.style.zIndex = arrangement === 'diagonal' ? (front ? '1' : '2') : ''
  }
  if (inCoverRef.value) {
    const sx = state.incoming.width / baseW
    const sy = state.incoming.height / baseH
    inCoverRef.value.style.transform = `translate3d(${state.incoming.x}px, ${state.incoming.y}px, 0) scale(${sx}, ${sy})`
    inCoverRef.value.style.opacity = String(state.incomingOpacity)
    inCoverRef.value.style.zIndex = arrangement === 'diagonal' ? (front ? '2' : '1') : ''
  }

  if (outCaptionRef.value) {
    outCaptionRef.value.style.opacity = String(state.captions * (0.65 + 0.35 * state.outgoingGain))
  }
  if (inCaptionRef.value) {
    inCaptionRef.value.style.opacity = String(state.captions * (0.65 + 0.35 * state.incomingGain))
  }

  if (bridgeRef.value) {
    bridgeRef.value.style.opacity = String(state.captions)
  }
  if (capRef.value) {
    capRef.value.style.transform = `translate3d(${state.fader * railTravel}px, -50%, 0)`
  }

  if (currentDescription?.countdown && figureRef.value) {
    const text = formatFigure(currentDescription, d - t)
    if (text !== lastFigureRendered) {
      lastFigureRendered = text
      figureRef.value.textContent = text
    }
  }

  const grow = mixGrow(t, d)
  let visChanged = false
  if (!infoLanded && grow >= MIX_SCENE.infoLands) {
    infoLanded = true
    visChanged = true
  }
  if (!lyricsLanded && grow >= MIX_SCENE.lyricsLand) {
    lyricsLanded = true
    visChanged = true
  }
  if (visChanged) {
    emitVisibility({
      active: true,
      hideCover: true,
      hideInfo: !infoLanded,
      hideLyrics: !lyricsLanded,
      landed: false,
    })
  }
}

function boxesEqual(a: MixBox, b: MixBox): boolean {
  return Math.abs(a.x - b.x) < 0.5
    && Math.abs(a.y - b.y) < 0.5
    && Math.abs(a.width - b.width) < 0.5
    && Math.abs(a.height - b.height) < 0.5
}

function lerpBoxLocal(a: MixBox, b: MixBox, u: number): MixBox {
  return {
    x: a.x + (b.x - a.x) * u,
    y: a.y + (b.y - a.y) * u,
    width: a.width + (b.width - a.width) * u,
    height: a.height + (b.height - a.height) * u,
  }
}

function stepGeometryGlide(nowMs: number) {
  if (glideStartedAt <= 0 || !glideFrom || !glideTo) return
  const raw = Math.min(1, Math.max(0, (nowMs - glideStartedAt) / BIG_PICTURE.compactMs))
  const u = raw * raw * (3 - 2 * raw)
  const slot = lerpBoxLocal(glideFrom.slot, glideTo.slot, u)
  const stage = lerpBoxLocal(glideFrom.stage, glideTo.stage, u)
  const viewportWidth = glideFrom.viewportWidth + (glideTo.viewportWidth - glideFrom.viewportWidth) * u
  const portrait = glideTo.portrait
  const pair = mixArrange(activeArrangement.value, portrait, stage, viewportWidth)
  geo = {
    slot,
    stage,
    viewportWidth,
    pair,
    portrait,
    railTravel: geo?.railTravel ?? 0,
  }
  if (
    pair.left.width !== lastStaticPairWidth
    || pair.bridge.width !== lastStaticBridgeWidth
    || pair.bridge.height !== lastStaticBridgeHeight
  ) {
    applyStaticLayout()
  }
  if (raw >= 1) {
    glideStartedAt = 0
    glideFrom = null
    geo = glideTo
    applyStaticLayout()
  }
}

function applyGeometry(nextGeo: MeasuredGeometry, animateGlide: boolean) {
  if (!geo) {
    geo = nextGeo
    glideTo = nextGeo
    glideStartedAt = 0
    applyStaticLayout()
    return
  }
  const target = glideTo ?? geo
  if (boxesEqual(target.slot, nextGeo.slot) && boxesEqual(target.stage, nextGeo.stage) && target.portrait === nextGeo.portrait) {
    return
  }
  if (animateGlide && appearance.effects && !systemReducedMotion.value) {
    glideFrom = geo
    glideTo = nextGeo
    glideStartedAt = performance.now()
    return
  }
  glideStartedAt = 0
  glideFrom = null
  glideTo = nextGeo
  geo = nextGeo
  applyStaticLayout()
}

function shouldFinishLanding(scene: MixSceneSignal): boolean {
  if (player.mixScene !== null) return false
  if (!canRunEnvironment.value || !player.playing) return false
  if (player.current?.id !== scene.incoming.id) return false
  const phase = mixPhaseSeconds(scene.durationSec)
  return prevClock !== null && prevClock >= scene.durationSec - phase
}

function stopLoop() {
  cancelAnimationFrame(rafId)
  rafId = 0
}

function finishLanded() {
  stopLoop()
  clearTimeout(fadeTimer)
  fadeTimer = undefined
  clearTimeout(landedTimer)
  clearTimeout(transitionMeasureTimer)
  transitionMeasureTimer = undefined
  if (activeGeneration >= 0) settledGenerations.add(activeGeneration)
  activeScene.value = null
  incomingInFront.value = false
  showRoles.value = false
  fadingOut.value = false
  geo = null
  glideFrom = null
  glideTo = null
  glideStartedAt = 0
  prevClock = null
  landingToFinish = false
  activeGeneration = -1
  emitVisibility({
    active: false,
    hideCover: false,
    hideInfo: false,
    hideLyrics: false,
    landed: true,
  })
  landedTimer = setTimeout(() => {
    landedTimer = undefined
    emitVisibility({
      active: false,
      hideCover: false,
      hideInfo: false,
      hideLyrics: false,
      landed: false,
    })
  }, 60)
}

function abortScene(immediate = false) {
  stopLoop()
  clearTimeout(fadeTimer)
  fadeTimer = undefined
  clearTimeout(landedTimer)
  landedTimer = undefined
  clearTimeout(a11yTimer)
  a11yTimer = undefined
  clearTimeout(transitionMeasureTimer)
  transitionMeasureTimer = undefined
  a11yText.value = ''
  prevClock = null
  landingToFinish = false
  if (activeGeneration >= 0) settledGenerations.add(activeGeneration)
  activeGeneration = -1

  if (!activeScene.value) {
    fadingOut.value = false
    geo = null
    glideFrom = null
    glideTo = null
    glideStartedAt = 0
    emitVisibility({
      active: false,
      hideCover: false,
      hideInfo: false,
      hideLyrics: false,
      landed: false,
    })
    return
  }

  if (immediate || !appearance.effects || props.videoStage || systemReducedMotion.value) {
    activeScene.value = null
    incomingInFront.value = false
    showRoles.value = false
    fadingOut.value = false
    geo = null
    glideFrom = null
    glideTo = null
    glideStartedAt = 0
    emitVisibility({
      active: false,
      hideCover: false,
      hideInfo: false,
      hideLyrics: false,
      landed: false,
    })
    return
  }

  // Hide overlay extras at once and fade the real player back in over 240 ms.
  fadingOut.value = true
  emitVisibility({
    active: true,
    hideCover: false,
    hideInfo: false,
    hideLyrics: false,
    landed: false,
  })
  fadeTimer = setTimeout(() => {
    fadeTimer = undefined
    activeScene.value = null
    incomingInFront.value = false
    showRoles.value = false
    fadingOut.value = false
    geo = null
    glideFrom = null
    glideTo = null
    glideStartedAt = 0
    emitVisibility({
      active: false,
      hideCover: false,
      hideInfo: false,
      hideLyrics: false,
      landed: false,
    })
  }, 240)
}

function tick(nowMs: number) {
  rafId = 0
  const scene = activeScene.value
  if (!scene || !geo || fadingOut.value) return
  if (landingToFinish) {
    if (!canRunEnvironment.value || !player.playing || player.current?.id !== scene.incoming.id || player.mixScene !== null) {
      abortScene()
      return
    }
  } else if (!canPresent.value || player.mixScene?.generation !== scene.generation) {
    if (shouldFinishLanding(scene)) {
      landingToFinish = true
    } else {
      abortScene()
      return
    }
  }

  stepGeometryGlide(nowMs)

  const dt = prevClock === null ? 0 : Math.max(0, (nowMs - lastFrameMs) / 1000)
  lastFrameMs = nowMs
  const estimate = landingToFinish ? scene.durationSec : player.mixSceneElapsedSec()
  const t = mixStepClock(prevClock, estimate, scene.durationSec, dt)
  prevClock = t

  renderFrame(t, scene.durationSec)

  if (t >= scene.durationSec && glideStartedAt === 0) {
    finishLanded()
    return
  }
  rafId = requestAnimationFrame(tick)
}

function startScene(signal: MixSceneSignal) {
  if (settledGenerations.has(signal.generation)) return
  if (player.mixSceneElapsedSec() > mixPhaseSeconds(signal.durationSec)) {
    settledGenerations.add(signal.generation)
    return
  }

  stopLoop()
  clearTimeout(fadeTimer)
  fadeTimer = undefined
  clearTimeout(landedTimer)
  landedTimer = undefined
  clearTimeout(a11yTimer)
  a11yTimer = undefined
  clearTimeout(transitionMeasureTimer)
  transitionMeasureTimer = undefined

  fadingOut.value = false
  activeArrangement.value = mixParseArrangement(appearance.mixLayout)
  incomingInFront.value = false
  showRoles.value = activeArrangement.value === 'diagonal'
  infoLanded = false
  lyricsLanded = false
  landingToFinish = false
  prevClock = null
  lastFrameMs = performance.now()
  activeGeneration = signal.generation
  glideFrom = null
  glideTo = null
  glideStartedAt = 0
  lastStaticPairWidth = -1
  lastStaticBridgeWidth = -1
  lastStaticBridgeHeight = -1
  a11yText.value = ''

  if (signal.incoming.artwork) {
    void loadArtwork(signal.incoming.artwork, 1024).catch(() => {})
  }

  const desc = mixDescribe({
    mode: signal.mode,
    durationSec: signal.durationSec,
    planKind: signal.planKind,
    outgoing: signal.outgoing.mixAnalysis ?? null,
    incoming: signal.incoming.mixAnalysis ?? null,
  })
  currentDescription = desc
  labelText.value = t(desc.label === 'automix' ? 'player.mix.labelAutomix' : 'player.mix.labelCrossfade')
  const fig = formatFigure(desc, signal.durationSec)
  initialFigureText.value = fig
  lastFigureRendered = fig
  figureLong.value = fig.length > 8
  const note = formatNote(desc)
  noteText.value = note
  const modeName = t(desc.label === 'automix' ? 'player.mix.modeAutomix' : 'player.mix.modeCrossfade')
  const a11yFigure = desc.countdown
    ? t('player.mix.a11ySeconds', { seconds: mixSeconds(signal.durationSec) })
    : fig
  const announcementText = t('player.mix.a11y', { mode: modeName, figure: a11yFigure, note })

  railGradient.value = `linear-gradient(90deg, ${railColor(signal.outgoing.palette)}, ${railColor(signal.incoming.palette)})`
  activeScene.value = signal

  emitVisibility({
    active: true,
    hideCover: true,
    hideInfo: true,
    hideLyrics: true,
    landed: false,
  })

  void nextTick(() => {
    if (!activeScene.value || activeScene.value.generation !== signal.generation || fadingOut.value) return
    geo = measureGeometry()
    if (!geo) {
      abortScene(true)
      return
    }
    glideTo = geo
    applyStaticLayout()
    renderFrame(0, signal.durationSec)
    a11yText.value = announcementText
    a11yTimer = setTimeout(() => {
      a11yTimer = undefined
      a11yText.value = ''
    }, 1000)
    rafId = requestAnimationFrame(tick)
  })
}

function handleResize(animateGlide = true) {
  if (!activeScene.value || fadingOut.value) return
  const nextGeo = measureGeometry()
  if (!nextGeo) return
  applyGeometry(nextGeo, animateGlide)
  if (prevClock !== null && glideStartedAt === 0) {
    renderFrame(prevClock, activeScene.value.durationSec)
  }
}

watch(
  () => [canPresent.value, player.mixScene?.generation ?? -1, player.playing, player.current?.id] as const,
  ([present, gen]) => {
    if (landingToFinish) {
      if (present && player.mixScene && gen !== activeGeneration && !settledGenerations.has(gen)) {
        startScene(player.mixScene)
      } else if (!canRunEnvironment.value || !player.playing || player.current?.id !== activeScene.value?.incoming.id || player.mixScene !== null) {
        abortScene()
      }
      return
    }
    if (present && player.mixScene) {
      if (gen !== activeGeneration && !settledGenerations.has(gen)) {
        startScene(player.mixScene)
      }
    } else if (activeScene.value && !fadingOut.value) {
      if (shouldFinishLanding(activeScene.value)) {
        landingToFinish = true
      } else {
        abortScene()
      }
    }
  },
  { immediate: true },
)

watch(
  () => [props.idle, props.layout, props.turned, props.portrait, props.bigPicture],
  () => {
    if (!activeScene.value || fadingOut.value) return
    clearTimeout(transitionMeasureTimer)
    handleResize(true)
    transitionMeasureTimer = setTimeout(() => {
      transitionMeasureTimer = undefined
      handleResize(true)
    }, BIG_PICTURE.compactMs + 20)
  },
  { flush: 'post' },
)

watch(
  () => props.stageEl,
  (el) => {
    resizeObserver?.disconnect()
    resizeObserver = undefined
    if (el && typeof ResizeObserver !== 'undefined') {
      resizeObserver = new ResizeObserver(() => handleResize(true))
      resizeObserver.observe(el)
    }
  },
  { immediate: true },
)

const onWindowResize = () => handleResize(true)

onMounted(() => {
  window.addEventListener('resize', onWindowResize)
})

onBeforeUnmount(() => {
  stopLoop()
  clearTimeout(fadeTimer)
  clearTimeout(landedTimer)
  clearTimeout(a11yTimer)
  clearTimeout(transitionMeasureTimer)
  resizeObserver?.disconnect()
  window.removeEventListener('resize', onWindowResize)
  emitVisibility({
    active: false,
    hideCover: false,
    hideInfo: false,
    hideLyrics: false,
    landed: false,
  })
})
</script>

<template>
  <div
    v-if="activeScene"
    class="mix-cross-scene"
    :class="{
      'is-fading-out': fadingOut,
      'is-portrait': portrait && !bigPicture,
      'is-diagonal': activeArrangement === 'diagonal',
      'is-stacked': activeArrangement === 'stacked',
    }"
    :data-mix-layout="activeArrangement"
    :data-incoming-front="incomingInFront ? 'true' : 'false'"
  >
    <div ref="veilRef" class="mix-cross-veil" aria-hidden="true" />
    <div ref="beamsRef" class="mix-cross-beams" aria-hidden="true">
      <div class="mix-cross-beam mix-cross-beam-1" />
      <div class="mix-cross-beam mix-cross-beam-2" />
      <div class="mix-cross-beam mix-cross-beam-3" />
      <div class="mix-cross-beam mix-cross-beam-4" />
    </div>

    <div ref="outCoverRef" class="mix-cross-cover mix-cross-cover-out" aria-hidden="true">
      <AlbumCover
        :src="activeScene.outgoing.artwork"
        :palette="activeScene.outgoing.palette"
        :size="1024"
        class="mix-cross-cover-art"
      />
    </div>
    <div ref="inCoverRef" class="mix-cross-cover mix-cross-cover-in" aria-hidden="true">
      <AlbumCover
        :src="activeScene.incoming.artwork"
        :palette="activeScene.incoming.palette"
        :size="1024"
        class="mix-cross-cover-art"
      />
    </div>

    <div ref="outCaptionRef" class="mix-cross-caption mix-cross-caption-out" aria-hidden="true">
      <div v-if="showRoles" class="mix-cross-caption-role">{{ t('player.mix.roleOut') }}</div>
      <div class="mix-cross-caption-title">{{ activeScene.outgoing.title }}</div>
      <div class="mix-cross-caption-artist">{{ activeScene.outgoing.artist }}</div>
    </div>
    <div ref="inCaptionRef" class="mix-cross-caption mix-cross-caption-in" aria-hidden="true">
      <div v-if="showRoles" class="mix-cross-caption-role">{{ t('player.mix.roleIn') }}</div>
      <div class="mix-cross-caption-title">{{ activeScene.incoming.title }}</div>
      <div class="mix-cross-caption-artist">{{ activeScene.incoming.artist }}</div>
    </div>

    <div ref="bridgeRef" class="mix-cross-bridge" aria-hidden="true">
      <div class="mix-cross-bridge-visual">
        <div class="mix-cross-label">{{ labelText }}</div>
        <div class="mix-cross-rail-wrap">
          <div ref="railRef" class="mix-cross-rail" :style="{ background: railGradient }">
            <div ref="capRef" class="mix-cross-cap" />
          </div>
        </div>
        <div ref="figureRef" class="mix-cross-figure" :class="{ 'is-long': figureLong }">{{ initialFigureText }}</div>
        <div class="mix-cross-note">{{ noteText }}</div>
      </div>
    </div>
  </div>
  <span class="sr-only" role="status" aria-live="polite">{{ a11yText }}</span>
</template>

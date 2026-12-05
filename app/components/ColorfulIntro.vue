<script setup lang="ts">
import gsap from 'gsap'
import { Volume2, VolumeX } from '@lucide/vue'
import { PALETTE_PRESETS } from '../../shared/utils/palette'
import { isColorTheme, themePalette } from '../../shared/utils/themes'
import type { ThemeId } from '../../shared/types/theme'
import type { ReleaseNote } from '../../shared/utils/release-notes'

const props = defineProps<{ release: ReleaseNote }>()
const emit = defineEmits<{ done: [] }>()

const { t, resolvedLocale } = useI18n()
const appearance = useAppearanceStore()
const player = usePlayerStore()
const localeKey = computed<'en' | 'es'>(() => resolvedLocale.value.startsWith('en') ? 'en' : 'es')

const rootEl = ref<HTMLElement>()
const skipBtnRef = ref<HTMLButtonElement>()
const muteBtnRef = ref<HTMLButtonElement>()
const exploreBtnRef = ref<HTMLButtonElement>()
const showcaseRef = ref<HTMLElement>()
const desktopFrameRef = ref<HTMLElement>()
const mobileFrameRef = ref<HTMLElement>()
const hudSubtitleRef = ref<HTMLElement>()
const hudColorNameRef = ref<HTMLElement>()
const desktopProgressRef = ref<HTMLElement>()
const mobileProgressRef = ref<HTMLElement>()

const initialReduced = !appearance.effectiveMotionUi
  || (import.meta.client && matchMedia('(prefers-reduced-motion: reduce)').matches)
const animating = ref(false)
const loopsActive = ref(false)
const finalStageInteractive = ref(initialReduced)
const controlsVisible = ref(false)
const audioMuted = ref(initialReduced || player.playing)
let userToggledMute = false
let autoplayBlocked = false
let hideControlsTimer: ReturnType<typeof setTimeout> | null = null
let audioEl: HTMLAudioElement | null = null

const BLOB_X = [-25, 25, -20, 20] as const
const BLOB_Y = [-20, -15, 20, 18] as const
const BLOB_DRIFT_X = [6, -6, 5, -5] as const
const BLOB_DRIFT_Y = [-5, 6, -6, 5] as const
const BLOB_DRIFT_ROT = [8, -8, 7, -7] as const
const BLOB_DRIFT_HALF = [2.4, 2.7, 2.95, 3.2] as const

const LETTER_SCATTER_X = [-60, -44, -26, -12, 12, 26, 44, 60] as const
const LETTER_SCATTER_Y = [110, -95, 120, -105, 105, -120, 95, -110] as const
const LETTER_SCATTER_RY = [-40, -28, -18, -10, 10, 18, 28, 40] as const

const PARTICLE_COUNT = 16
const PARTICLE_SIZES = [6, 8, 5, 9, 7, 10, 4, 8, 6, 9, 5, 7, 8, 6, 10, 5] as const
const CTA_BURST_DIST = [72, 112, 86, 118, 64, 104, 92, 120, 68, 108, 82, 116, 62, 100, 88, 114] as const

const spectrum = PALETTE_PRESETS.map(preset => preset.seed)
const hueOrderedSpectrum = [...spectrum].sort((a, b) => {
  const [ha, sa] = gsap.utils.splitColor(a, true) as [number, number, number]
  const [hb, sb] = gsap.utils.splitColor(b, true) as [number, number, number]
  if (sa < 8 && sb >= 8) return 1
  if (sb < 8 && sa >= 8) return -1
  return ha - hb
})

const blobs = [spectrum[9]!, spectrum[6]!, spectrum[2]!, spectrum[0]!]
const shockwaveColors = [spectrum[9]!, spectrum[3]!] as const
const wipeColors = [
  spectrum[10]!,
  spectrum[9]!,
  spectrum[8]!,
  spectrum[6]!,
  spectrum[5]!,
  spectrum[3]!,
  spectrum[2]!,
  spectrum[0]!,
]
const letterSeeds = [
  spectrum[9]!,
  spectrum[8]!,
  spectrum[6]!,
  spectrum[5]!,
  spectrum[3]!,
  spectrum[2]!,
  spectrum[1]!,
  spectrum[0]!,
]
const titleLetters = [...'Colorful'].map((char, index) => ({
  char,
  color: letterSeeds[index % letterSeeds.length]!,
}))

const particlePool = Array.from({ length: PARTICLE_COUNT }, (_, index) => ({
  id: index,
  size: PARTICLE_SIZES[index]!,
  initialColor: hueOrderedSpectrum[index % hueOrderedSpectrum.length]!,
}))

type WebColorStyle = Exclude<ThemeId, 'classic'>

const SHOWCASE_STYLES: readonly { id: WebColorStyle, start: number }[] = [
  { id: 'glass', start: 5.0 },
  { id: 'clay', start: 8.0 },
  { id: 'minimal', start: 11.0 },
]
const CYCLE_PRESETS = ['lilac', 'blue', 'mint', 'pink'] as const
const STEP_SEC = 0.75
const COLOR_FADE = 0.30
const CURTAIN = 4.05
const CURTAIN_SWAP = 4.45
const SHOWCASE_IN = 4.55
const SHOWCASE_EXIT = 14.0
const FEATURES = 14.68
const FEATURE_STEPS = [15.4, 16.2] as const
const CTA = 15.55
const CTA_BURST = 15.95
const CTA_SHEEN = 16.55
const CREDIT = 16.35
const INTERACTIVE = 16.9
const TIMELINE_END = 18.0

const releaseYear = new Date().getFullYear()

const activeAccent = computed(() => {
  const id = isColorTheme(appearance.theme) ? appearance.theme : 'glass'
  return themePalette(id, 'dark', 'web', appearance.themeColors).tokens.accent
})

const newItems = computed(() => {
  const texts = localeKey.value === 'en'
    ? [
        t('colorfulIntro.highlights.one'),
        t('colorfulIntro.highlights.two'),
        t('colorfulIntro.highlights.three'),
      ]
    : props.release.items.filter(item => item.type === 'new').slice(0, 3).map(item => item.text)
  return texts.map((text, index) => ({
    text,
    color: spectrum[(index * 4 + 1) % spectrum.length]!,
  }))
})

interface ShowcaseVars {
  styleId: WebColorStyle
  label: string
  subtitle: string
  vars: Record<string, string>
}

interface ShowcaseEvent {
  at: number
  data: ShowcaseVars
}

const showcaseEvents = computed<ShowcaseEvent[]>(() => {
  const events: ShowcaseEvent[] = []
  for (const st of SHOWCASE_STYLES) {
    const subtitle = t(`settings.personalization.themes.${st.id}.philosophy`)
    CYCLE_PRESETS.forEach((presetId, idx) => {
      const preset = PALETTE_PRESETS.find(p => p.id === presetId) ?? PALETTE_PRESETS[0]!
      const pal = themePalette(st.id, 'dark', 'web', { [st.id]: { preset: presetId } })
      const clayRef = pal.clay ?? themePalette('clay', 'dark', 'web', { clay: { preset: presetId } }).clay!
      const tk = pal.tokens
      events.push({
        at: st.start + idx * STEP_SEC,
        data: {
          styleId: st.id,
          label: preset.name[localeKey.value],
          subtitle,
          vars: {
            '--op-bg': tk.bg,
            '--op-surface': tk.surface,
            '--op-surface-alt': tk.surfaceAlt,
            '--op-raised': tk.raised,
            '--op-text': tk.text,
            '--op-text-strong': tk.textStrong,
            '--op-text-muted': tk.textMuted,
            '--op-accent': tk.accent,
            '--op-accent-soft': tk.accentSoft,
            '--op-on-accent': tk.onAccent,
            '--op-line': tk.line,
            '--op-glass': tk.glass,
            '--op-glass-border': tk.glassBorder,
            '--op-sidebar': tk.sidebarGlass,
            '--op-player': tk.playerGlass,
            '--op-tile': tk.tile,
            '--op-well': clayRef.well,
            '--op-clay-boundary': clayRef.boundary,
            '--op-clay-drop': clayRef.dropContact,
            '--op-clay-ambient': clayRef.dropAmbient,
            '--op-clay-hl': clayRef.highlight,
            '--op-clay-shade': clayRef.shade,
            '--op-pebble': clayRef.pebble.fill,
            '--op-pebble-gloss': clayRef.pebble.gloss,
          },
        },
      })
    })
  }
  return events
})

const featureEvents = computed(() => newItems.value.map((item, index) => [
  { at: FEATURE_STEPS[0], value: spectrum[(index * 4 + 3) % spectrum.length]! },
  { at: FEATURE_STEPS[1], value: item.color },
]))

function hexToRgba(hex: string): [number, number, number, number] {
  if (!hex || hex[0] !== '#') return [0, 0, 0, 1]
  const h = hex.slice(1)
  return [
    parseInt(h.slice(0, 2), 16),
    parseInt(h.slice(2, 4), 16),
    parseInt(h.slice(4, 6), 16),
    h.length === 8 ? parseInt(h.slice(6, 8), 16) / 255 : 1,
  ]
}

function lerpColor(aHex: string, bHex: string, p: number): string {
  const a = hexToRgba(aHex)
  const b = hexToRgba(bHex)
  const r = Math.round(a[0] + (b[0] - a[0]) * p)
  const g = Math.round(a[1] + (b[1] - a[1]) * p)
  const bl = Math.round(a[2] + (b[2] - a[2]) * p)
  const al = a[3] + (b[3] - a[3]) * p
  return al > 0.996 ? `rgb(${r},${g},${bl})` : `rgba(${r},${g},${bl},${al.toFixed(3)})`
}

const smoothstep = (p: number) => -(Math.cos(Math.PI * Math.max(0, Math.min(1, p))) - 1) / 2

let cachedEls: {
  hudPills: HTMLElement[]
  accents: HTMLElement[]
  swatches: HTMLElement[]
} | null = null

let activeStyleApplied = ''

function applyFrameState(time: number) {
  const events = showcaseEvents.value
  if (events.length && showcaseRef.value) {
    let idx = 0
    for (let i = 0; i < events.length; i++) {
      if (events[i]!.at <= time) idx = i
    }
    const cur = events[idx]!
    const prev = idx > 0 ? events[idx - 1]! : cur
    const p = idx === 0 ? 1 : smoothstep((time - cur.at) / COLOR_FADE)

    if (activeStyleApplied !== cur.data.styleId) {
      activeStyleApplied = cur.data.styleId
      const cls = `style-${cur.data.styleId}`
      if (desktopFrameRef.value) desktopFrameRef.value.className = `op-desktop ${cls}`
      if (mobileFrameRef.value) mobileFrameRef.value.className = `op-phone-screen ${cls}`
      cachedEls?.hudPills.forEach((pill) => {
        pill.classList.toggle('is-active', pill.dataset.style === cur.data.styleId)
      })
      if (hudSubtitleRef.value) hudSubtitleRef.value.textContent = cur.data.subtitle
    }
    if (hudColorNameRef.value && hudColorNameRef.value.textContent !== cur.data.label) {
      hudColorNameRef.value.textContent = cur.data.label
    }
    for (const key of Object.keys(cur.data.vars)) {
      const val = p >= 1
        ? cur.data.vars[key]!
        : lerpColor(prev.data.vars[key]!, cur.data.vars[key]!, p)
      showcaseRef.value.style.setProperty(key, val)
    }
  }

  const pct = `${Math.min(88, 28 + Math.max(0, time - 4.6) * 4.2).toFixed(2)}%`
  if (desktopProgressRef.value) desktopProgressRef.value.style.width = pct
  if (mobileProgressRef.value) mobileProgressRef.value.style.width = pct

  if (cachedEls) {
    newItems.value.forEach((item, index) => {
      const seq = featureEvents.value[index]!
      let current = -1
      for (let i = 0; i < seq.length; i++) if (seq[i]!.at <= time) current = i
      const color = current < 0
        ? item.color
        : lerpColor(current > 0 ? seq[current - 1]!.value : item.color, seq[current]!.value, smoothstep((time - seq[current]!.at) / 0.35))
      const accent = cachedEls!.accents[index]
      const swatch = cachedEls!.swatches[index]
      if (accent) accent.style.backgroundColor = color
      if (swatch) swatch.style.backgroundColor = color
    })
  }
}

let ctx: gsap.Context | null = null
let activeTimeline: gsap.core.Timeline | null = null
let loopTweens: gsap.core.Animation[] = []
let finished = false

function clearHideControlsTimer() {
  if (hideControlsTimer !== null) {
    clearTimeout(hideControlsTimer)
    hideControlsTimer = null
  }
}

function scheduleHideControls() {
  clearHideControlsTimer()
  if (finished || finalStageInteractive.value) return
  hideControlsTimer = setTimeout(() => {
    const active = document.activeElement
    if (active === skipBtnRef.value || active === muteBtnRef.value) return
    controlsVisible.value = false
  }, 3000)
}

function tryPlayAudio(syncTime?: number) {
  if (!audioEl || finished || audioMuted.value) return
  if (typeof syncTime === 'number' && Number.isFinite(syncTime) && syncTime >= 0 && syncTime < TIMELINE_END - 0.3) {
    try { audioEl.currentTime = syncTime } catch {}
  }
  audioEl.muted = false
  const playPromise = audioEl.play()
  if (playPromise && typeof playPromise.catch === 'function') {
    playPromise.catch(() => {
      autoplayBlocked = true
      audioMuted.value = true
    })
  }
}

function stopAudio() {
  if (!audioEl) return
  try {
    audioEl.pause()
    audioEl.currentTime = 0
  } catch {}
}

function revealControls() {
  if (finished) return
  controlsVisible.value = true
  scheduleHideControls()
  if (autoplayBlocked && !userToggledMute && !player.playing && activeTimeline) {
    autoplayBlocked = false
    audioMuted.value = false
    tryPlayAudio(activeTimeline.time())
  }
}

function onStageClick() {
  revealControls()
}

function toggleMute() {
  userToggledMute = true
  autoplayBlocked = false
  audioMuted.value = !audioMuted.value
  scheduleHideControls()
  if (!audioEl) return
  if (audioMuted.value) {
    audioEl.muted = true
    audioEl.pause()
  } else {
    tryPlayAudio(activeTimeline ? activeTimeline.time() : 0)
  }
}

function killAnimations() {
  animating.value = false
  loopsActive.value = false
  clearHideControlsTimer()
  stopAudio()
  activeTimeline?.kill()
  activeTimeline = null
  for (const tween of loopTweens) tween.kill()
  loopTweens = []
}

function finish() {
  if (finished) return
  finished = true
  killAnimations()
  emit('done')
}

function focusables(): HTMLElement[] {
  const items: HTMLElement[] = []
  if (controlsVisible.value) {
    if (muteBtnRef.value && !initialReduced) items.push(muteBtnRef.value)
    if (skipBtnRef.value) items.push(skipBtnRef.value)
  }
  if (finalStageInteractive.value && exploreBtnRef.value) items.push(exploreBtnRef.value)
  return items
}

function onKeyDown(event: KeyboardEvent) {
  if (finished) return
  if (event.key === 'Escape') {
    event.preventDefault()
    event.stopPropagation()
    finish()
    return
  }
  if (event.key === 'Enter') {
    const active = document.activeElement
    if (active === muteBtnRef.value) return
    event.preventDefault()
    event.stopPropagation()
    finish()
    return
  }
  if (event.key === 'Tab') {
    event.preventDefault()
    event.stopPropagation()
    if (!controlsVisible.value && !finalStageInteractive.value) {
      controlsVisible.value = true
      scheduleHideControls()
    }
    nextTick(() => {
      const list = focusables()
      if (!list.length) return
      const currentIndex = list.indexOf(document.activeElement as HTMLElement)
      const delta = event.shiftKey ? -1 : 1
      const nextIndex = currentIndex === -1 ? 0 : (currentIndex + delta + list.length) % list.length
      list[nextIndex]?.focus({ preventScroll: true })
    })
  }
}

function onFocusIn(event: FocusEvent) {
  if (finished || !rootEl.value) return
  const target = event.target as Node | null
  if (!target || !rootEl.value.contains(target)) {
    if (finalStageInteractive.value && exploreBtnRef.value) exploreBtnRef.value.focus({ preventScroll: true })
    else rootEl.value.focus({ preventScroll: true })
  }
}

function setFinalFrame() {
  killAnimations()
  finalStageInteractive.value = true
  gsap.set('.ci-blob', {
    opacity: 0.48,
    x: (i: number) => `${BLOB_X[i] ?? 0}vw`,
    y: (i: number) => `${BLOB_Y[i] ?? 0}vh`,
    rotation: 0,
  })
  gsap.set(
    [
      '.ci-spark',
      '.ci-ring',
      '.ci-logo-halo',
      '.ci-particle',
      '.ci-logo',
      '.ci-kicker',
      '.ci-title',
      '.ci-subtitle',
      '.ci-letter-sheen',
      '.ci-showcase',
      '.ci-cta-sheen',
    ],
    { opacity: 0 },
  )
  gsap.set('.ci-orbit-ring', { rotation: 0 })
  gsap.set('.ci-wipe-stripe', { scaleY: 0, transformOrigin: 'top' })
  gsap.set('.ci-card', { x: 0, opacity: 1 })
  gsap.set('.ci-card-swatch', { scale: 1, opacity: 1 })
  gsap.set('.ci-card-accent', { scaleY: 1, opacity: 1 })
  gsap.set('.ci-cta', { y: 0, opacity: 1, scale: 1 })
  gsap.set('.ci-credit', { y: 0, opacity: 1 })
  nextTick(() => exploreBtnRef.value?.focus({ preventScroll: true }))
}

function startAmbientLoop() {
  if (finished || !rootEl.value) return
  loopsActive.value = true
  const blobEls = gsap.utils.toArray<HTMLElement>('.ci-blob', rootEl.value)
  blobEls.forEach((el, index) => {
    const baseX = BLOB_X[index] ?? 0
    const baseY = BLOB_Y[index] ?? 0
    const dx = BLOB_DRIFT_X[index] ?? 5
    const dy = BLOB_DRIFT_Y[index] ?? 5
    const rot = BLOB_DRIFT_ROT[index] ?? 7
    const halfPeriod = BLOB_DRIFT_HALF[index] ?? 2.8
    const tween = gsap.to(el, {
      x: `${baseX + dx}vw`,
      y: `${baseY + dy}vh`,
      rotation: rot,
      duration: halfPeriod,
      ease: 'sine.inOut',
      yoyo: true,
      repeat: -1,
    })
    loopTweens.push(tween)
  })
}

function startCtaSheenLoop() {
  if (finished || !rootEl.value) return
  loopsActive.value = true
  const sheenEl = rootEl.value.querySelector<HTMLElement>('.ci-cta-sheen')
  if (!sheenEl) return
  const tween = gsap.fromTo(
    sheenEl,
    { xPercent: -160, skewX: -20, opacity: 0.85 },
    {
      xPercent: 340,
      skewX: -20,
      opacity: 0.85,
      duration: 0.68,
      ease: 'power2.inOut',
      repeat: -1,
      repeatDelay: 1.75,
    },
  )
  loopTweens.push(tween)
}

function buildTimeline() {
  killAnimations()
  animating.value = true
  finalStageInteractive.value = false
  activeStyleApplied = ''

  const scope = rootEl.value!
  const q = gsap.utils.selector(scope)

  const stageRect = scope.getBoundingClientRect()
  const stageW = stageRect.width || window.innerWidth
  const stageH = stageRect.height || window.innerHeight
  const stageCx = stageRect.left + stageW / 2
  const stageCy = stageRect.top + stageH / 2
  const ignitionRadius = Math.min(stageW, stageH) * 0.22

  const letterEls = q('.ci-letter') as HTMLElement[]
  const letterCenters = letterEls.map((el, index) => {
    const r = el.getBoundingClientRect()
    if (!r.width && !r.height) return { x: (index - 3.5) * 44, y: 0 }
    return { x: r.left + r.width / 2 - stageCx, y: r.top + r.height / 2 - stageCy }
  })

  const ctaRect = exploreBtnRef.value?.getBoundingClientRect()
  const ctaCenter = ctaRect && (ctaRect.width || ctaRect.height)
    ? { x: ctaRect.left + ctaRect.width / 2 - stageCx, y: ctaRect.top + ctaRect.height / 2 - stageCy }
    : { x: 0, y: 120 }

  const particleEls = q('.ci-particle') as HTMLElement[]
  const ignitionCount = hueOrderedSpectrum.length
  const ignitionParticles = particleEls.slice(0, ignitionCount)
  const burstColorAt = gsap.utils.wrap(hueOrderedSpectrum)

  cachedEls = {
    hudPills: q('.ci-hud-style-pill') as HTMLElement[],
    accents: q('.ci-card-accent') as HTMLElement[],
    swatches: q('.ci-card-swatch') as HTMLElement[],
  }

  gsap.set('.ci-spark', { scale: 0, opacity: 0 })
  gsap.set('.ci-orbit-ring', { rotation: 0 })
  gsap.set(particleEls, { x: 0, y: 0, scale: 0, opacity: 0 })
  gsap.set('.ci-ring', { scale: 0.3, opacity: 0 })
  gsap.set('.ci-logo-halo', { scale: 0.6, opacity: 0 })
  gsap.set('.ci-blob', { opacity: 0, x: 0, y: 0, rotation: 0 })
  gsap.set('.ci-logo', { scale: 0, rotation: -120, y: 0, opacity: 0 })
  gsap.set('.ci-kicker', { opacity: 0, y: 12 })
  gsap.set('.ci-subtitle', { opacity: 0, y: 10 })
  gsap.set('.ci-title', { opacity: 1 })
  gsap.set('.ci-letter', { opacity: 0, x: 0, y: 0, rotationX: 0, rotationY: 0, scale: 1 })
  gsap.set('.ci-letter-base', { opacity: 1 })
  gsap.set('.ci-letter-sheen', { opacity: 0, backgroundPosition: '100% 0%' })
  gsap.set('.ci-letter-paint', { opacity: 0 })
  gsap.set('.ci-wipe-stripe', { scaleY: 0, transformOrigin: 'bottom' })
  gsap.set('.ci-showcase', { opacity: 0, y: 32, scale: 0.93 })
  gsap.set('.ci-morph-sheen', { opacity: 0, backgroundPosition: '100% 0%' })
  gsap.set('.ci-card', { opacity: 0, x: -36 })
  gsap.set('.ci-card-swatch', { scale: 0, opacity: 1 })
  gsap.set('.ci-card-accent', { scaleY: 0, transformOrigin: 'top', opacity: 1 })
  gsap.set('.ci-cta', { opacity: 0, y: 18, scale: 0.9 })
  gsap.set('.ci-cta-sheen', { opacity: 0, xPercent: -160, skewX: -20 })
  gsap.set('.ci-credit', { opacity: 0, y: 8 })

  applyFrameState(0)

  const tl = gsap.timeline({
    defaults: { ease: 'power3.out' },
    onUpdate: () => applyFrameState(tl.time()),
    onComplete: () => {
      animating.value = false
    },
  })

  // Opening (0.00 - 4.00 s)
  tl.to('.ci-spark', { scale: 1, opacity: 1, duration: 0.32, ease: 'power4.out' }, 0)
    .to(ignitionParticles, {
      x: (i: number) => Math.cos((i / ignitionCount) * Math.PI * 2 - Math.PI / 2) * ignitionRadius,
      y: (i: number) => Math.sin((i / ignitionCount) * Math.PI * 2 - Math.PI / 2) * ignitionRadius,
      scale: 1,
      opacity: 1,
      duration: 0.38,
      stagger: 0.02,
      ease: 'expo.out',
    }, 0)
    .to('.ci-orbit-ring', { rotation: 120, duration: 0.62, ease: 'power2.inOut' }, 0.38)
    .to(ignitionParticles, { x: 0, y: 0, scale: 0.4, duration: 0.42, ease: 'power3.in' }, 0.58)
    .to(['.ci-spark', ...ignitionParticles], { opacity: 0, scale: 0, duration: 0.12, ease: 'power2.in' }, 0.94)
    .set('.ci-orbit-ring', { rotation: 0 }, 1.08)
    .to('.ci-logo', { opacity: 1, duration: 0.1, ease: 'power2.out' }, 0.98)
    .to('.ci-logo', { scale: 1, rotation: 0, duration: 0.52, ease: 'back.out(2.2)' }, 0.98)
    .fromTo('.ci-ring', { scale: 0.3, opacity: 0.9 }, { scale: 3.1, opacity: 0, duration: 0.54, stagger: 0.09, ease: 'expo.out', immediateRender: false }, 0.98)
    .to('.ci-logo-halo', { opacity: 0.8, scale: 1.35, duration: 0.22, ease: 'power2.out' }, 0.98)
    .to('.ci-logo-halo', { opacity: 0, scale: 1.6, duration: 0.38, ease: 'power2.inOut' }, 1.2)
    .to('.ci-blob', {
      opacity: 0.52,
      duration: 1.0,
      x: (i: number) => `${BLOB_X[i] ?? 0}vw`,
      y: (i: number) => `${BLOB_Y[i] ?? 0}vh`,
      stagger: 0.08,
    }, 0.95)
    .call(startAmbientLoop, undefined, 2.0)
    .to('.ci-logo', { scale: 0.4, y: '-28vh', duration: 0.48, ease: 'power2.inOut' }, 1.55)
    .fromTo('.ci-letter',
      {
        x: (i: number) => LETTER_SCATTER_X[i] ?? 0,
        y: (i: number) => LETTER_SCATTER_Y[i] ?? 100,
        rotationX: -100,
        rotationY: (i: number) => LETTER_SCATTER_RY[i] ?? 0,
        scale: 0.6,
        opacity: 0,
      },
      {
        x: 0,
        y: 0,
        rotationX: 0,
        rotationY: 0,
        scale: 1,
        opacity: 1,
        duration: 0.76,
        stagger: { each: 0.036, from: 'center' },
        ease: 'back.out(1.6)',
        immediateRender: false,
      },
      1.75)
    .fromTo('.ci-kicker', { opacity: 0, y: 12 }, { opacity: 0.85, y: 0, duration: 0.38, immediateRender: false }, 2.2)
    .fromTo('.ci-subtitle', { opacity: 0, y: 10 }, { opacity: 0.88, y: 0, duration: 0.4, immediateRender: false }, 2.3)
    .set('.ci-letter-sheen', { opacity: 1 }, 2.62)
    .fromTo('.ci-letter-sheen', { backgroundPosition: '100% 0%' }, { backgroundPosition: '0% 0%', duration: 0.28, stagger: 0.035, ease: 'power1.inOut', immediateRender: false }, 2.62)
    .set('.ci-letter-sheen', { opacity: 0 }, 3.18)
    .to('.ci-letter-paint', { opacity: 1, duration: 0.4, stagger: 0.04, ease: 'power2.out' }, 3.05)
    .to('.ci-letter-base', { opacity: 0, duration: 0.4, stagger: 0.04, ease: 'power2.out' }, 3.05)
    .to('.ci-letter', { y: -16, scale: 1.12, duration: 0.18, ease: 'sine.inOut', stagger: { each: 0.04, repeat: 1, yoyo: true } }, 3.05)

  titleLetters.forEach((letter, index) => {
    const startAt = 3.05 + index * 0.04
    const origin = letterCenters[index] ?? { x: (index - 3.5) * 44, y: 0 }
    const leftParticle = particleEls[index * 2]
    const rightParticle = particleEls[index * 2 + 1]
    if (leftParticle) {
      tl.set(leftParticle, { backgroundColor: letter.color }, startAt)
      tl.fromTo(leftParticle, { x: origin.x - 4, y: origin.y - 6, scale: 0.9, opacity: 1 }, { x: origin.x - 20, y: origin.y - 44, scale: 0.35, opacity: 0, duration: 0.48, ease: 'power2.out', immediateRender: false }, startAt)
    }
    if (rightParticle) {
      tl.set(rightParticle, { backgroundColor: letter.color }, startAt)
      tl.fromTo(rightParticle, { x: origin.x + 4, y: origin.y - 6, scale: 0.9, opacity: 1 }, { x: origin.x + 20, y: origin.y - 44, scale: 0.35, opacity: 0, duration: 0.48, ease: 'power2.out', immediateRender: false }, startAt)
    }
  })

  // 8-stripe diagonal curtain (4.05 - 4.85 s)
  tl.to('.ci-wipe-stripe', { scaleY: 1, duration: 0.32, stagger: { each: 0.032, from: 'center' }, ease: 'power3.in' }, CURTAIN)
    .set(['.ci-title', '.ci-kicker', '.ci-subtitle', '.ci-logo'], { opacity: 0 }, CURTAIN_SWAP)
    .set('.ci-wipe-stripe', { transformOrigin: 'top' }, CURTAIN_SWAP)
    .to('.ci-wipe-stripe', { scaleY: 0, duration: 0.34, stagger: { each: 0.032, from: 'center' }, ease: 'power3.out' }, CURTAIN_SWAP)

  // Device-adaptive Openfy Showcase (4.55 - 14.55 s, strict 80 BPM beats 5.00 + k*0.75)
  tl.to('.ci-showcase', { opacity: 1, y: 0, scale: 1, duration: 0.52, ease: 'back.out(1.25)' }, SHOWCASE_IN)

  showcaseEvents.value.forEach((ev, idx) => {
    if (idx === 0) return
    tl.fromTo('.ci-hud-color', { scale: 1.09 }, { scale: 1, duration: 0.3, ease: 'power2.out', immediateRender: false }, ev.at)
  })

  ;[7.88, 10.88].forEach((at) => {
    tl.to('.ci-device-wrap', { scale: 0.964, duration: 0.12, ease: 'power2.in' }, at)
      .to('.ci-device-wrap', { scale: 1, duration: 0.36, ease: 'back.out(1.8)' }, at + 0.12)
      .fromTo('.ci-morph-sheen', { opacity: 0.9, backgroundPosition: '100% 0%' }, { opacity: 0, backgroundPosition: '0% 0%', duration: 0.44, ease: 'power2.inOut', immediateRender: false }, at + 0.04)
  })

  tl.to('.ci-showcase', { opacity: 0, y: -38, scale: 0.94, duration: 0.45, ease: 'power2.in' }, SHOWCASE_EXIT)

  // Final stage (14.68 - 18.00 s; interactive at 16.90 s)
  tl.fromTo('.ci-card', { x: -36, opacity: 0 }, { x: 0, opacity: 1, duration: 0.42, stagger: 0.12, immediateRender: false }, FEATURES)
    .fromTo('.ci-card-swatch', { scale: 0 }, { scale: 1, duration: 0.42, stagger: 0.12, ease: 'back.out(3)', immediateRender: false }, FEATURES + 0.1)
    .fromTo('.ci-card-accent', { scaleY: 0 }, { scaleY: 1, duration: 0.42, stagger: 0.12, immediateRender: false }, FEATURES + 0.04)

  FEATURE_STEPS.forEach((at) => {
    tl.fromTo('.ci-card-swatch', { scale: 1.24 }, { scale: 1, duration: 0.34, ease: 'power2.out', immediateRender: false }, at)
  })

  tl.fromTo('.ci-cta', { y: 18, opacity: 0, scale: 0.9 }, { y: 0, opacity: 1, scale: 1, duration: 0.44, ease: 'back.out(2)', immediateRender: false }, CTA)

  particleEls.forEach((el, index) => {
    const angle = (index / PARTICLE_COUNT) * Math.PI * 2 + (index % 2 === 0 ? 0.08 : -0.06)
    const dist = CTA_BURST_DIST[index] ?? 90
    tl.set(el, { backgroundColor: burstColorAt(index) }, CTA_BURST)
    tl.fromTo(el,
      { x: ctaCenter.x, y: ctaCenter.y, scale: 1, opacity: 1 },
      {
        x: ctaCenter.x + Math.cos(angle) * dist,
        y: ctaCenter.y + Math.sin(angle) * dist,
        scale: 0.35,
        opacity: 0,
        duration: 0.68,
        ease: 'expo.out',
        immediateRender: false,
      },
      CTA_BURST)
  })
  tl.call(startCtaSheenLoop, undefined, CTA_SHEEN)
    .fromTo('.ci-credit', { y: 8, opacity: 0 }, { y: 0, opacity: 1, duration: 0.4, immediateRender: false }, CREDIT)
    .call(() => {
      if (!finished) finalStageInteractive.value = true
    }, undefined, INTERACTIVE)
    .set({}, {}, TIMELINE_END)

  tryPlayAudio(0)
  return tl
}

onMounted(() => {
  window.addEventListener('keydown', onKeyDown, true)
  document.addEventListener('focusin', onFocusIn, true)
  rootEl.value?.focus({ preventScroll: true })

  if (import.meta.client && !initialReduced) {
    audioEl = new Audio('/audio/colorful-intro.m4a')
    audioEl.preload = 'auto'
    audioEl.muted = audioMuted.value
  }

  if (!rootEl.value) return
  ctx = gsap.context(() => {
    const mm = gsap.matchMedia()
    mm.add(
      {
        reduced: '(prefers-reduced-motion: reduce)',
        motion: '(prefers-reduced-motion: no-preference)',
      },
      (context) => {
        const reduce = Boolean(context.conditions?.reduced) || !appearance.effectiveMotionUi
        if (reduce) {
          setFinalFrame()
          return
        }
        activeTimeline = buildTimeline()
        return () => {
          killAnimations()
        }
      },
      rootEl.value,
    )
  }, rootEl.value)
})

onUnmounted(() => {
  window.removeEventListener('keydown', onKeyDown, true)
  document.removeEventListener('focusin', onFocusIn, true)
  killAnimations()
  audioEl = null
  ctx?.revert()
  ctx = null
})
</script>

<template>
  <div
    ref="rootEl"
    class="ci-stage"
    :class="{ 'is-animating': animating, 'is-looping': loopsActive }"
    :style="{ '--ci-active-accent': activeAccent }"
    role="dialog"
    aria-modal="true"
    :aria-label="t('colorfulIntro.dialogAria')"
    tabindex="-1"
    @click="onStageClick"
  >
    <div class="ci-blobs" aria-hidden="true">
      <div
        v-for="(color, index) in blobs"
        :key="index"
        class="ci-blob"
        :style="{ '--ci-blob-color': color }"
      />
    </div>

    <div class="ci-rings" aria-hidden="true">
      <div
        v-for="(color, index) in shockwaveColors"
        :key="index"
        class="ci-ring"
        :style="{ '--ci-ring-color': color }"
      />
    </div>

    <div class="ci-logo-halo" aria-hidden="true" />
    <div class="ci-spark" aria-hidden="true" />

    <div class="ci-logo" aria-hidden="true">
      <img
        :src="appearance.logoUrl"
        alt=""
        width="96"
        height="96"
        :class="{ 'is-custom': appearance.resolvedLogo.isCustom }"
      >
    </div>

    <p class="ci-kicker" aria-hidden="true">{{ t('colorfulIntro.kicker', { version: release.version }) }}</p>

    <div class="ci-title" aria-label="Colorful">
      <span class="ci-sr-only">Colorful</span>
      <span
        v-for="(letter, index) in titleLetters"
        :key="index"
        class="ci-letter"
        aria-hidden="true"
      >
        <span class="ci-letter-base">{{ letter.char }}</span>
        <span class="ci-letter-sheen">{{ letter.char }}</span>
        <span class="ci-letter-paint" :style="{ color: letter.color }">{{ letter.char }}</span>
      </span>
    </div>

    <p class="ci-subtitle">{{ t('colorfulIntro.subtitle') }}</p>

    <!-- Faithful device-adaptive Openfy UI showcase -->
    <div ref="showcaseRef" class="ci-showcase" aria-hidden="true">
      <div class="ci-hud">
        <div class="ci-hud-styles">
          <span
            v-for="st in SHOWCASE_STYLES"
            :key="st.id"
            class="ci-hud-style-pill"
            :class="{ 'is-active': st.id === 'glass' }"
            :data-style="st.id"
          >
            {{ t(`settings.personalization.themes.${st.id}.name`) }}
          </span>
        </div>
        <div class="ci-hud-right">
          <span ref="hudSubtitleRef" class="ci-hud-subtitle">{{ t('settings.personalization.themes.glass.philosophy') }}</span>
          <div class="ci-hud-color">
            <span class="ci-hud-dot" />
            <span ref="hudColorNameRef" class="ci-hud-color-name">{{ PALETTE_PRESETS[0]!.name[localeKey] }}</span>
          </div>
        </div>
      </div>

      <div class="ci-device-wrap">
        <div class="ci-device-aura" />

        <!-- Desktop Openfy shell -->
        <div ref="desktopFrameRef" class="op-desktop style-glass">
          <div class="op-ambient" />
          <div class="ci-morph-sheen" />

          <aside class="op-sidebar">
            <div class="op-brand">
              <svg class="op-brand-icon" viewBox="0 0 512 512">
                <rect width="512" height="512" rx="112" fill="var(--op-bg)" />
                <circle cx="256" cy="256" r="155" fill="var(--op-accent)" />
                <circle cx="256" cy="256" r="91" fill="none" stroke="var(--op-bg)" stroke-width="18" />
                <circle cx="256" cy="256" r="29" fill="var(--op-bg)" />
                <path d="M304 161v111" stroke="var(--op-accent)" stroke-width="33" stroke-linecap="round" />
              </svg>
              <span class="op-brand-word">openfy<span class="op-brand-dot">.</span></span>
            </div>

            <div class="op-nav-item is-active">
              <svg viewBox="0 0 24 24"><path d="M3 10.5L12 3l9 7.5" /><path d="M5 9.5V20h14V9.5" /></svg>
              <span>{{ t('nav.home') }}</span>
            </div>
            <div class="op-nav-item">
              <svg viewBox="0 0 24 24"><path d="M4 19V5" /><path d="M9 19V5" /><path d="M14 5l6 14" /></svg>
              <span>{{ t('library.title') }}</span>
            </div>

            <div class="op-side-divider" />
            <div class="op-side-heading"><span>{{ t('nav.yourCollection') }}</span><span>+</span></div>

            <div class="op-col-item">
              <div class="op-col-tile"><svg viewBox="0 0 24 24"><path d="M3 14v-3a9 9 0 0 1 18 0v3" /><path d="M21 19a2 2 0 0 1-2 2h-1v-6h3zM3 15h3v6H5a2 2 0 0 1-2-2z" /></svg></div>
              <div class="op-col-copy"><div class="op-col-title">{{ t('nav.mostPlayed') }}</div><div class="op-col-sub">{{ t('nav.historySubtitle') }}</div></div>
            </div>
            <div class="op-col-item">
              <div class="op-col-tile is-fav"><svg viewBox="0 0 24 24"><path d="M12 20.5s-7.5-4.7-9.2-9.2C1.6 8.1 3.7 5 7 5c1.9 0 3.5 1 5 2.7C13.5 6 15.1 5 17 5c3.3 0 5.4 3.1 4.2 6.3-1.7 4.5-9.2 9.2-9.2 9.2z" /></svg></div>
              <div class="op-col-copy"><div class="op-col-title">{{ t('nav.favorites') }}</div><div class="op-col-sub">{{ t('counts.song_other', { count: 48 }) }}</div></div>
            </div>
            <div class="op-col-item">
              <div class="op-col-tile"><svg viewBox="0 0 24 24"><path d="M12 4v11" /><path d="M7 11l5 5 5-5" /><path d="M5 19h14" /></svg></div>
              <div class="op-col-copy"><div class="op-col-title">{{ t('nav.downloads') }}</div><div class="op-col-sub">{{ t('nav.onThisDevice') }}</div></div>
            </div>

            <div class="op-side-cta-copy">
              <strong>{{ t('colorfulIntro.playlistHintTitle') }}</strong>
              <span>{{ t('colorfulIntro.playlistHintSub') }}</span>
            </div>
            <div class="op-create-btn">{{ t('collection.createPlaylist') }}</div>

            <div class="op-side-footer">
              <div class="op-nav-item op-nav-footer">
                <svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="3" /><path d="M12 2v3M12 19v3M4.2 4.2l2.1 2.1M17.7 17.7l2.1 2.1M2 12h3M19 12h3" /></svg>
                <span>{{ t('nav.settings') }}</span>
              </div>
              <div class="op-status-row"><span class="op-status-dot" /><span>{{ t('connection.pcConnected') }}</span></div>
            </div>
          </aside>

          <div class="op-main-col">
            <header class="op-topbar">
              <div class="op-search">
                <svg viewBox="0 0 24 24"><circle cx="11" cy="11" r="7" /><path d="M20 20l-3.5-3.5" /></svg>
                <span>{{ t('home.welcomeTitle') }}</span>
              </div>
              <div class="op-top-actions">
                <div class="op-pill-btn">+ {{ t('home.importMusic') }}</div>
                <div class="op-icon-btn">
                  <svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="3" /><path d="M12 2v3M12 19v3M4.2 4.2l2.1 2.1M17.7 17.7l2.1 2.1M2 12h3M19 12h3" /></svg>
                </div>
              </div>
            </header>

            <main class="op-body">
              <div class="op-page-title">{{ t('home.title') }}</div>

              <div class="op-shelf-head">
                <span>{{ t('home.suggestionsTitle') }}</span>
                <span class="op-shelf-controls">
                  <span class="op-shelf-refresh">{{ t('common.refresh') }}</span>
                  <span class="op-shelf-arrows">‹ ›</span>
                </span>
              </div>

              <div class="op-featured-row">
                <article class="op-featured-card" style="--card-surface: #1f2338">
                  <div class="op-featured-cover art-1">
                    <span class="op-featured-play"><svg viewBox="0 0 24 24"><path d="M8 5v14l11-7z" /></svg></span>
                  </div>
                  <div class="op-featured-copy"><strong>Ondas de Verano</strong><span>Openfy Sessions</span></div>
                  <span class="op-featured-more">⋯</span>
                </article>
                <article class="op-featured-card" style="--card-surface: #361e17">
                  <div class="op-featured-cover art-2" />
                  <div class="op-featured-copy"><strong>Sol de Medianoche</strong><span>Alba Norte</span></div>
                  <span class="op-featured-more">⋯</span>
                </article>
                <article class="op-featured-card" style="--card-surface: #132a29">
                  <div class="op-featured-cover art-3" />
                  <div class="op-featured-copy"><strong>Eco Cristal</strong><span>Viento Sur</span></div>
                  <span class="op-featured-more">⋯</span>
                </article>
                <article class="op-featured-card" style="--card-surface: #321728">
                  <div class="op-featured-cover art-4" />
                  <div class="op-featured-copy"><strong>Pulso Nocturno</strong><span>Mirador</span></div>
                  <span class="op-featured-more">⋯</span>
                </article>
              </div>

              <div class="op-shelf-head">
                <span>{{ t('home.releasesOfYear', { year: releaseYear }) }}</span>
                <span class="op-shelf-controls"><span class="op-shelf-arrows">‹ ›</span></span>
              </div>

              <div class="op-release-row">
                <div class="op-release-card"><div class="op-release-art art-r1" /><div class="op-release-title">Horizonte</div><div class="op-release-sub">Nube Azul · {{ releaseYear }}</div></div>
                <div class="op-release-card"><div class="op-release-art art-r2" /><div class="op-release-title">Luz de Noche</div><div class="op-release-sub">Marea · {{ releaseYear }}</div></div>
                <div class="op-release-card"><div class="op-release-art art-r3" /><div class="op-release-title">Bosque Claro</div><div class="op-release-sub">Trébol · {{ releaseYear }}</div></div>
                <div class="op-release-card"><div class="op-release-art art-r4" /><div class="op-release-title">Ámbar Vivo</div><div class="op-release-sub">Estación 9 · {{ releaseYear }}</div></div>
                <div class="op-release-card"><div class="op-release-art art-r5" /><div class="op-release-title">Cielo Lila</div><div class="op-release-sub">Brisa · {{ releaseYear }}</div></div>
              </div>
            </main>
          </div>

          <footer class="op-player">
            <div class="op-player-controls">
              <svg class="only-minimal" viewBox="0 0 24 24" style="fill:none;stroke:currentColor;stroke-width:2"><path d="M16 3h5v5M4 20L21 3M21 16v5h-5M15 15l6 6M4 4l5 5" /></svg>
              <svg viewBox="0 0 24 24"><path d="M6 6h2v12H6zm3.5 6l8.5 6V6z" /></svg>
              <div class="op-play-btn"><svg viewBox="0 0 24 24"><path d="M7 5h4v14H7zm6 0h4v14h-4z" /></svg></div>
              <svg viewBox="0 0 24 24"><path d="M16 6h2v12h-2zM6 18l8.5-6L6 6z" /></svg>
              <svg class="only-minimal" viewBox="0 0 24 24" style="fill:none;stroke:currentColor;stroke-width:2"><path d="M17 2l4 4-4 4" /><path d="M3 11V9a4 4 0 0 1 4-4h14" /><path d="M7 22l-4-4 4-4" /><path d="M21 13v2a4 4 0 0 1-4 4H3" /></svg>
            </div>
            <div class="op-player-now">
              <div class="op-player-thumb art-1" />
              <div class="op-player-info">
                <div class="op-player-titles">
                  <span class="op-player-name">Ondas de Verano</span>
                  <span class="op-player-artist">Openfy Sessions</span>
                </div>
                <div class="op-progress-track"><div ref="desktopProgressRef" class="op-progress-fill" /></div>
              </div>
            </div>
            <div class="op-player-tools">
              <svg class="only-minimal" viewBox="0 0 24 24"><path d="M12 18.5a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7z" /><path d="M15.5 15V5l5-1v7" /></svg>
              <svg viewBox="0 0 24 24"><path d="M4 6h16M4 12h10M4 18h10" /><path d="M18 14v6l4-3z" /></svg>
              <svg class="only-minimal" viewBox="0 0 24 24"><path d="M11 5L6 9H2v6h4l5 4z" /><path d="M15.5 8.5a5 5 0 0 1 0 7" /></svg>
              <div class="op-vol-track only-minimal"><div class="op-vol-fill" /></div>
              <svg class="only-minimal" viewBox="0 0 24 24"><path d="M15 3h6v6M9 21H3v-6M21 3l-7 7M3 21l7-7" /></svg>
            </div>
          </footer>
        </div>

        <!-- Mobile Openfy shell -->
        <div class="op-mobile">
          <div ref="mobileFrameRef" class="op-phone-screen style-glass">
            <div class="op-ambient" />
            <div class="ci-morph-sheen" />
            <div class="op-island" />

            <header class="op-m-header">
              <span class="op-brand-word op-m-brand">openfy<span class="op-brand-dot">.</span></span>
              <div class="op-icon-btn">
                <svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="3" /><path d="M12 2v3M12 19v3M4.2 4.2l2.1 2.1M17.7 17.7l2.1 2.1M2 12h3M19 12h3" /></svg>
              </div>
            </header>

            <div class="op-m-search-wrap">
              <div class="op-m-search">
                <svg viewBox="0 0 24 24"><circle cx="11" cy="11" r="7" /><path d="M20 20l-3.5-3.5" /></svg>
                <span>{{ t('home.welcomeTitle') }}</span>
              </div>
            </div>

            <main class="op-m-content">
              <div class="op-page-title op-m-title">{{ t('home.title') }}</div>

              <div class="op-shelf-head op-m-shelf-head">
                <span>{{ t('home.suggestionsTitle') }}</span>
                <span class="op-m-refresh-btn">
                  <svg viewBox="0 0 24 24"><path d="M21 12a9 9 0 1 1-2.64-6.36" /><path d="M21 3v6h-6" /></svg>
                </span>
              </div>

              <div class="op-m-featured-row">
                <article class="op-featured-card" style="--card-surface: #1f2338">
                  <div class="op-featured-cover art-1">
                    <span class="op-featured-play"><svg viewBox="0 0 24 24"><path d="M8 5v14l11-7z" /></svg></span>
                  </div>
                  <div class="op-featured-copy"><strong>Ondas de Verano</strong><span>Openfy Sessions</span></div>
                  <span class="op-featured-more">⋯</span>
                </article>
                <article class="op-featured-card" style="--card-surface: #361e17">
                  <div class="op-featured-cover art-2" />
                  <div class="op-featured-copy"><strong>Sol de Medianoche</strong><span>Alba Norte</span></div>
                  <span class="op-featured-more">⋯</span>
                </article>
              </div>

              <div class="op-shelf-head op-m-shelf-head">
                <span>{{ t('home.releasesOfYear', { year: releaseYear }) }}</span>
              </div>

              <div class="op-m-release-row">
                <div class="op-release-card"><div class="op-release-art art-r1" /><div class="op-release-title">Horizonte</div><div class="op-release-sub">Nube Azul</div></div>
                <div class="op-release-card"><div class="op-release-art art-r2" /><div class="op-release-title">Luz de Noche</div><div class="op-release-sub">Marea</div></div>
                <div class="op-release-card"><div class="op-release-art art-r3" /><div class="op-release-title">Bosque Claro</div><div class="op-release-sub">Trébol</div></div>
              </div>
            </main>

            <div class="op-m-dock-area">
              <div class="op-m-mini">
                <div class="op-m-mini-art art-1" />
                <div class="op-m-mini-info">
                  <div class="op-m-mini-title">Ondas de Verano</div>
                  <div class="op-m-mini-sub">Openfy Sessions</div>
                </div>
                <div class="op-play-btn op-m-play"><svg viewBox="0 0 24 24"><path d="M7 5h4v14H7zm6 0h4v14h-4z" /></svg></div>
                <span class="op-m-mini-next"><svg viewBox="0 0 24 24"><path d="M16 6h2v12h-2zM6 18l8.5-6L6 6z" /></svg></span>
                <div class="op-m-mini-bar"><div ref="mobileProgressRef" class="op-progress-fill" /></div>
              </div>

              <nav class="op-m-tabs">
                <div class="op-m-tab is-active">
                  <svg viewBox="0 0 24 24"><path d="M3 10.5L12 3l9 7.5" /><path d="M5 9.5V20h14V9.5" /></svg>
                  <span>{{ t('nav.home') }}</span>
                </div>
                <div class="op-m-tab">
                  <svg viewBox="0 0 24 24"><circle cx="11" cy="11" r="7" /><path d="M20 20l-3.5-3.5" /></svg>
                  <span>{{ t('nav.search') }}</span>
                </div>
                <div class="op-m-tab">
                  <svg viewBox="0 0 24 24"><path d="M4 19V5" /><path d="M9 19V5" /><path d="M14 5l6 14" /></svg>
                  <span>{{ t('nav.library') }}</span>
                </div>
                <div class="op-m-tab">
                  <svg viewBox="0 0 24 24"><path d="M12 4v11" /><path d="M7 11l5 5 5-5" /><path d="M5 19h14" /></svg>
                  <span>{{ t('nav.downloads') }}</span>
                </div>
              </nav>
            </div>
          </div>
        </div>
      </div>
    </div>

    <div class="ci-final" :class="{ 'is-interactive': finalStageInteractive }">
      <ul class="ci-cards" :aria-label="t('colorfulIntro.highlightsAria')">
        <li v-for="(item, index) in newItems" :key="index" class="ci-card">
          <span class="ci-card-accent" :style="{ backgroundColor: item.color }" aria-hidden="true" />
          <span class="ci-card-swatch" :style="{ backgroundColor: item.color }" aria-hidden="true" />
          <p class="ci-card-text">{{ item.text }}</p>
        </li>
      </ul>

      <button
        ref="exploreBtnRef"
        type="button"
        class="ci-cta"
        :tabindex="finalStageInteractive ? 0 : -1"
        :aria-hidden="finalStageInteractive ? undefined : 'true'"
        @click.stop="finish"
      >
        <span class="ci-cta-label">{{ t('colorfulIntro.explore') }}</span>
        <span class="ci-cta-sheen" aria-hidden="true" />
      </button>

      <p class="ci-credit">{{ t('colorfulIntro.credit') }}</p>
    </div>

    <div class="ci-particles" aria-hidden="true">
      <div class="ci-orbit-ring">
        <span
          v-for="particle in particlePool"
          :key="particle.id"
          class="ci-particle"
          :style="{
            width: `${particle.size}px`,
            height: `${particle.size}px`,
            backgroundColor: particle.initialColor,
          }"
        />
      </div>
    </div>

    <div class="ci-wipe" aria-hidden="true">
      <div
        v-for="(color, index) in wipeColors"
        :key="index"
        class="ci-wipe-stripe"
        :style="{ backgroundColor: color }"
      />
    </div>

    <!-- Controls remain hidden until screen interaction (click/touch/keyboard) -->
    <div
      v-show="controlsVisible"
      class="ci-controls"
      @click.stop
    >
      <button
        v-if="!initialReduced"
        ref="muteBtnRef"
        type="button"
        class="ci-ctrl-icon"
        :aria-label="audioMuted ? t('colorfulIntro.unmute') : t('colorfulIntro.mute')"
        :aria-pressed="audioMuted"
        @click.stop="toggleMute"
      >
        <VolumeX v-if="audioMuted" :size="18" />
        <Volume2 v-else :size="18" />
      </button>
      <button
        ref="skipBtnRef"
        type="button"
        class="ci-skip"
        @click.stop="finish"
      >
        {{ t('colorfulIntro.skip') }}
      </button>
    </div>
  </div>
</template>

<style scoped>
.ci-stage {
  --ci-bg: #0b0a10;
  --ci-surface: rgba(255, 255, 255, 0.08);
  --ci-border: rgba(255, 255, 255, 0.14);
  --ci-ink: #f4f2fa;
  --ci-muted: #b8b4c6;
  --ci-cta-bg: #b5a6d6;
  --ci-cta-ink: #161224;
  --ci-skip-bg: rgba(255, 255, 255, 0.14);
  --ci-skip-bg-hover: rgba(255, 255, 255, 0.22);
  --focus: var(--ci-ink);

  position: fixed;
  inset: 0;
  z-index: 900;
  display: grid;
  place-items: center;
  overflow: hidden;
  background: var(--ci-bg);
  color: var(--ci-ink);
  font-family: var(--font-sans, system-ui, sans-serif);
  color-scheme: dark;
  isolation: isolate;
  touch-action: manipulation;
  outline: none;
}

.ci-sr-only {
  position: absolute;
  width: 1px;
  height: 1px;
  padding: 0;
  margin: -1px;
  overflow: hidden;
  clip: rect(0, 0, 0, 0);
  white-space: nowrap;
  border: 0;
}

.ci-blobs {
  position: absolute;
  inset: 0;
  z-index: 0;
  display: grid;
  place-items: center;
  overflow: hidden;
  pointer-events: none;
}

.ci-blob {
  position: absolute;
  width: 60vmax;
  height: 60vmax;
  border-radius: 50%;
  background: radial-gradient(circle, var(--ci-blob-color) 0%, transparent 66%);
  opacity: 0;
  mix-blend-mode: screen;
}

.ci-rings {
  position: absolute;
  inset: 0;
  z-index: 1;
  display: grid;
  place-items: center;
  pointer-events: none;
}

.ci-ring {
  position: absolute;
  width: 96px;
  height: 96px;
  border-radius: 50%;
  border: 2px solid var(--ci-ring-color);
  opacity: 0;
}

.ci-logo-halo {
  position: absolute;
  z-index: 1;
  width: 210px;
  height: 210px;
  border-radius: 50%;
  background: radial-gradient(
    circle,
    var(--ci-ink) 0%,
    color-mix(in srgb, var(--ci-active-accent) 60%, transparent) 42%,
    transparent 72%
  );
  mix-blend-mode: screen;
  opacity: 0;
  pointer-events: none;
}

.ci-spark {
  position: absolute;
  z-index: 2;
  width: 24px;
  height: 24px;
  border-radius: 50%;
  background: radial-gradient(circle, rgba(255, 255, 255, 1) 0%, rgba(255, 255, 255, 0.72) 38%, transparent 72%);
  opacity: 0;
  pointer-events: none;
}

.ci-logo {
  position: absolute;
  z-index: 2;
  width: 96px;
  height: 96px;
  display: grid;
  place-items: center;
  border-radius: 26px;
  opacity: 0;
  pointer-events: none;
}

.ci-logo img {
  width: 100%;
  height: 100%;
  display: block;
  object-fit: contain;
  border-radius: 22px;
  filter: drop-shadow(0 20px 44px rgba(0, 0, 0, 0.55));
}

.ci-logo img.is-custom {
  object-fit: cover;
}

.ci-kicker {
  position: absolute;
  z-index: 2;
  top: calc(50% - clamp(58px, 11vw, 116px));
  margin: 0;
  padding: 0 16px;
  font-size: 0.875rem;
  font-weight: 500;
  letter-spacing: 0.08em;
  color: #c8c4d6;
  text-align: center;
  opacity: 0;
  pointer-events: none;
}

.ci-title {
  position: absolute;
  z-index: 2;
  display: flex;
  align-items: baseline;
  justify-content: center;
  max-width: calc(100vw - 32px);
  font-size: clamp(46px, 13vw, 136px);
  font-weight: 800;
  line-height: 1;
  letter-spacing: -0.04em;
  perspective: 700px;
  pointer-events: none;
}

.ci-subtitle {
  position: absolute;
  z-index: 2;
  top: calc(50% + clamp(38px, 7.6vw, 84px));
  margin: 0;
  padding: 0 16px;
  font-size: clamp(0.95rem, 2.2vw, 1.35rem);
  font-weight: 600;
  letter-spacing: 0.22em;
  text-transform: uppercase;
  color: #e4e0f0;
  text-align: center;
  opacity: 0;
  pointer-events: none;
}

.ci-letter {
  position: relative;
  display: inline-block;
  opacity: 0;
}

.ci-letter-base {
  display: inline-block;
  background: linear-gradient(180deg, #ffffff 0%, #dcd8ea 100%);
  -webkit-background-clip: text;
  background-clip: text;
  color: transparent;
}

.ci-letter-sheen {
  position: absolute;
  inset: 0;
  display: inline-block;
  background: linear-gradient(110deg, transparent 34%, rgba(255, 255, 255, 0.85) 50%, transparent 66%);
  background-size: 320% 100%;
  background-position: 100% 0%;
  -webkit-background-clip: text;
  background-clip: text;
  color: transparent;
  opacity: 0;
  pointer-events: none;
}

.ci-letter-paint {
  position: absolute;
  inset: 0;
  display: inline-block;
  opacity: 0;
}

/* ============================================================================
   DEVICE-ADAPTIVE OPENFY SHOWCASE
   ============================================================================ */
.ci-showcase {
  --op-bg: #110e18;
  --op-surface: #1a1624;
  --op-surface-alt: #1d1828;
  --op-raised: #252033;
  --op-text: #f4f0fb;
  --op-text-strong: #ffffff;
  --op-text-muted: #b8aecb;
  --op-accent: #c3b2ee;
  --op-accent-soft: #b5a6d6;
  --op-on-accent: #1b1430;
  --op-line: rgba(255, 255, 255, 0.08);
  --op-glass: rgba(42, 34, 64, 0.86);
  --op-glass-border: rgba(255, 255, 255, 0.12);
  --op-sidebar: #1a1526;
  --op-player: #1e1830;
  --op-tile: #2a2438;
  --op-well: #15101f;
  --op-clay-boundary: #8e82aa;
  --op-clay-drop: rgba(11, 7, 20, 0.7);
  --op-clay-ambient: rgba(11, 7, 20, 0.45);
  --op-clay-hl: rgba(255, 255, 255, 0.10);
  --op-clay-shade: rgba(0, 0, 0, 0.35);
  --op-pebble: #bba8f0;
  --op-pebble-gloss: rgba(255, 255, 255, 0.25);

  position: absolute;
  inset: 0;
  z-index: 2;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 14px;
  padding: max(18px, env(safe-area-inset-top, 0px)) 20px max(18px, env(safe-area-inset-bottom, 0px));
  opacity: 0;
  pointer-events: none;
}

.ci-hud {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  width: min(940px, calc(100vw - 40px));
  padding: 6px 10px 6px 8px;
  border-radius: 999px;
  background: rgba(20, 17, 28, 0.76);
  border: 1px solid rgba(255, 255, 255, 0.14);
  backdrop-filter: blur(18px);
  box-shadow: 0 12px 34px rgba(0, 0, 0, 0.42);
}

.ci-hud-styles {
  display: flex;
  align-items: center;
  gap: 4px;
}

.ci-hud-style-pill {
  padding: 5px 13px;
  border-radius: 999px;
  font-size: 0.8125rem;
  font-weight: 600;
  color: rgba(244, 240, 251, 0.56);
}

.ci-hud-style-pill.is-active {
  color: var(--op-on-accent);
  background: var(--op-accent);
  box-shadow: 0 0 20px color-mix(in srgb, var(--op-accent) 45%, transparent);
}

.ci-hud-right {
  display: flex;
  align-items: center;
  gap: 10px;
  min-width: 0;
}

.ci-hud-subtitle {
  font-size: 0.75rem;
  color: rgba(244, 240, 251, 0.62);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.ci-hud-color {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 5px 12px 5px 9px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.07);
  border: 1px solid rgba(255, 255, 255, 0.10);
  flex: none;
}

.ci-hud-dot {
  width: 10px;
  height: 10px;
  border-radius: 50%;
  background: var(--op-accent);
  box-shadow: 0 0 12px var(--op-accent);
}

.ci-hud-color-name {
  font-size: 0.8125rem;
  font-weight: 600;
  color: #f4f0fb;
  min-width: 46px;
}

.ci-device-wrap {
  position: relative;
  display: grid;
  place-items: center;
}

.ci-device-aura {
  position: absolute;
  inset: -38px;
  border-radius: 44px;
  background: radial-gradient(ellipse at 50% 48%, color-mix(in srgb, var(--op-accent) 30%, transparent) 0%, transparent 70%);
  pointer-events: none;
  z-index: 0;
}

.ci-morph-sheen {
  position: absolute;
  inset: 0;
  z-index: 20;
  border-radius: inherit;
  background: linear-gradient(112deg, transparent 30%, rgba(255, 255, 255, 0.22) 50%, transparent 70%);
  background-size: 260% 100%;
  background-position: 100% 0%;
  opacity: 0;
  pointer-events: none;
}

/* --- Desktop Openfy shell --- */
.op-desktop {
  position: relative;
  z-index: 1;
  width: min(940px, calc(100vw - 40px));
  height: min(544px, calc(100vh - 116px));
  border-radius: 22px;
  overflow: hidden;
  background: var(--op-bg);
  color: var(--op-text);
  border: 1px solid var(--op-glass-border);
  box-shadow: 0 30px 80px rgba(0, 0, 0, 0.65), 0 0 0 1px rgba(255, 255, 255, 0.06);
  display: grid;
  grid-template-columns: 204px 1fr;
}

.op-ambient {
  position: absolute;
  inset: 0;
  pointer-events: none;
  background:
    radial-gradient(circle at 76% 84%, color-mix(in srgb, var(--op-accent) 20%, transparent) 0%, transparent 50%),
    radial-gradient(circle at 32% 16%, color-mix(in srgb, var(--op-accent) 10%, transparent) 0%, transparent 45%);
}

.op-sidebar {
  position: relative;
  z-index: 2;
  display: flex;
  flex-direction: column;
  padding: 12px 12px 10px;
  background: var(--op-sidebar);
  border-right: 1px solid var(--op-line);
  min-height: 0;
  overflow: hidden;
}

.op-brand {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 0 6px 9px;
}

.op-brand-icon {
  width: 22px;
  height: 22px;
  flex: none;
}

.op-brand-word {
  font-family: 'Nunito', var(--font-sans, system-ui, sans-serif);
  font-size: 19px;
  font-weight: 900;
  letter-spacing: -0.04em;
  color: var(--op-text-strong);
  line-height: 1;
}

.op-brand-dot {
  color: var(--op-accent);
}

.op-nav-item {
  position: relative;
  display: flex;
  align-items: center;
  gap: 9px;
  height: 30px;
  padding: 0 10px;
  border-radius: 10px;
  font-size: 12px;
  font-weight: 600;
  color: var(--op-text-muted);
  margin-bottom: 1px;
}

.op-nav-item.is-active {
  color: var(--op-text-strong);
  background: var(--op-raised);
}

.op-nav-item.is-active::before {
  content: '';
  position: absolute;
  left: 0;
  top: 6px;
  bottom: 6px;
  width: 3px;
  border-radius: 99px;
  background: var(--op-accent);
}

.op-nav-item svg {
  width: 14px;
  height: 14px;
  stroke: currentColor;
  fill: none;
  stroke-width: 2;
  stroke-linecap: round;
  stroke-linejoin: round;
  flex: none;
}

.op-nav-footer {
  height: 24px;
  margin: 0;
  padding-left: 6px;
}

.op-side-divider {
  height: 1px;
  background: var(--op-line);
  margin: 7px 2px;
}

.op-side-heading {
  display: flex;
  align-items: center;
  justify-content: space-between;
  font-size: 10.5px;
  font-weight: 600;
  color: var(--op-text-muted);
  padding: 0 6px 5px;
}

.op-col-item {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 3px 5px;
  border-radius: 8px;
  margin-bottom: 1px;
}

.op-col-copy {
  min-width: 0;
}

.op-col-tile {
  width: 27px;
  height: 27px;
  border-radius: 7px;
  background: var(--op-tile);
  color: var(--op-text);
  display: grid;
  place-items: center;
  flex: none;
}

.op-col-tile.is-fav {
  background: var(--op-accent);
  color: var(--op-on-accent);
}

.op-col-tile svg {
  width: 13px;
  height: 13px;
  stroke: currentColor;
  fill: none;
  stroke-width: 2;
  stroke-linecap: round;
  stroke-linejoin: round;
}

.op-col-tile.is-fav svg {
  fill: currentColor;
  stroke: none;
}

.op-col-title {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--op-text-strong);
  line-height: 1.15;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.op-col-sub {
  font-size: 9.5px;
  color: var(--op-text-muted);
  margin-top: 1px;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.op-side-cta-copy {
  padding: 6px 6px 0;
}

.op-side-cta-copy strong {
  display: block;
  font-size: 10.5px;
  font-weight: 700;
  color: var(--op-text-strong);
}

.op-side-cta-copy span {
  display: block;
  font-size: 9.5px;
  color: var(--op-text-muted);
  margin-top: 1px;
}

.op-create-btn {
  margin-top: 5px;
  margin-left: 5px;
  align-self: flex-start;
  padding: 5px 12px;
  border-radius: 999px;
  background: var(--op-raised);
  border: 1px solid var(--op-glass-border);
  color: var(--op-text-strong);
  font-size: 10.5px;
  font-weight: 600;
}

.op-side-footer {
  margin-top: auto;
  padding-top: 6px;
  border-top: 1px solid var(--op-line);
  display: flex;
  flex-direction: column;
  gap: 2px;
}

.op-status-row {
  display: flex;
  align-items: center;
  gap: 7px;
  font-size: 10px;
  color: var(--op-text-muted);
  padding-left: 6px;
}

.op-status-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: var(--op-accent);
}

.op-main-col {
  position: relative;
  z-index: 2;
  display: flex;
  flex-direction: column;
  min-width: 0;
  height: 100%;
}

.op-topbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 11px 20px;
  border-bottom: 1px solid var(--op-line);
}

.op-search {
  display: flex;
  align-items: center;
  gap: 8px;
  width: min(268px, 48%);
  height: 33px;
  padding: 0 13px;
  border-radius: 999px;
  background: var(--op-surface);
  border: 1px solid var(--op-glass-border);
  color: var(--op-text-muted);
  font-size: 11.5px;
  white-space: nowrap;
  overflow: hidden;
}

.op-search svg {
  width: 14px;
  height: 14px;
  stroke: currentColor;
  fill: none;
  stroke-width: 2;
  flex: none;
}

.op-top-actions {
  display: flex;
  align-items: center;
  gap: 8px;
}

.op-pill-btn {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 31px;
  padding: 0 13px;
  border-radius: 999px;
  background: var(--op-raised);
  border: 1px solid var(--op-glass-border);
  color: var(--op-text-strong);
  font-size: 11.5px;
  font-weight: 600;
  white-space: nowrap;
}

.op-icon-btn {
  width: 31px;
  height: 31px;
  border-radius: 999px;
  background: var(--op-raised);
  border: 1px solid var(--op-glass-border);
  color: var(--op-text);
  display: grid;
  place-items: center;
  flex: none;
}

.op-icon-btn svg {
  width: 14px;
  height: 14px;
  stroke: currentColor;
  fill: none;
  stroke-width: 2;
}

.op-body {
  flex: 1;
  padding: 11px 20px 76px;
  display: flex;
  flex-direction: column;
  gap: 8px;
  overflow: hidden;
}

.op-page-title {
  font-size: 22px;
  font-weight: 800;
  letter-spacing: -0.03em;
  color: var(--op-text-strong);
  line-height: 1.1;
}

.op-shelf-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  font-size: 13.5px;
  font-weight: 700;
  color: var(--op-text-strong);
}

.op-shelf-controls {
  display: flex;
  align-items: center;
  gap: 9px;
  font-size: 11px;
  color: var(--op-text-muted);
}

.op-shelf-refresh {
  font-weight: 500;
}

.op-shelf-arrows {
  opacity: 0.65;
}

.op-featured-row {
  display: grid;
  grid-template-columns: repeat(4, 1fr);
  gap: 11px;
}

.op-featured-card {
  position: relative;
  aspect-ratio: 4 / 4.35;
  border-radius: 11px;
  overflow: hidden;
  border: 1px solid var(--op-glass-border);
  background: var(--card-surface);
  display: flex;
  flex-direction: column;
}

.op-featured-cover {
  position: relative;
  width: 100%;
  aspect-ratio: 1 / 0.88;
  overflow: hidden;
  flex: none;
}

.op-featured-play {
  position: absolute;
  top: 8px;
  right: 8px;
  width: 27px;
  height: 27px;
  border-radius: 50%;
  background: var(--op-accent);
  color: var(--op-on-accent);
  display: grid;
  place-items: center;
  box-shadow: 0 4px 12px rgba(0, 0, 0, 0.35);
}

.op-featured-play svg {
  width: 12px;
  height: 12px;
  fill: currentColor;
}

.op-featured-copy {
  position: absolute;
  inset: auto 0 0;
  padding: 18px 26px 9px 10px;
  background: linear-gradient(transparent 0%, color-mix(in srgb, var(--card-surface) 88%, transparent) 38%, var(--card-surface) 70%);
}

.op-featured-copy strong {
  display: block;
  font-size: 12.5px;
  font-weight: 700;
  color: #ffffff;
  line-height: 1.22;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.op-featured-copy span {
  display: block;
  font-size: 10px;
  color: rgba(255, 255, 255, 0.78);
  margin-top: 2px;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.op-featured-more {
  position: absolute;
  right: 7px;
  bottom: 8px;
  width: 19px;
  height: 19px;
  border-radius: 50%;
  background: rgba(0, 0, 0, 0.32);
  color: #fff;
  display: grid;
  place-items: center;
  font-size: 11px;
}

.op-release-row {
  display: grid;
  grid-template-columns: repeat(5, 1fr);
  gap: 10px;
}

.op-release-card {
  display: flex;
  flex-direction: column;
  gap: 5px;
  padding: 6px;
  border-radius: 10px;
  background: color-mix(in srgb, var(--op-surface) 60%, transparent);
  border: 1px solid transparent;
}

.op-release-art {
  width: 100%;
  aspect-ratio: 1 / 0.56;
  border-radius: 7px;
  overflow: hidden;
  position: relative;
}

.op-release-title {
  font-size: 11px;
  font-weight: 600;
  color: var(--op-text-strong);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.op-release-sub {
  font-size: 9.5px;
  color: var(--op-text-muted);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.art-1 { background: linear-gradient(145deg, #2e4a7d 0%, #6d59a8 52%, #19162b 100%); }
.art-1::before { content: ''; position: absolute; width: 72%; height: 72%; right: -14%; top: -14%; border-radius: 50%; background: radial-gradient(circle, #a8c4ff 0%, transparent 70%); opacity: 0.65; }
.art-1::after { content: ''; position: absolute; left: 14%; bottom: 16%; width: 38%; height: 38%; border-radius: 50%; border: 2px solid rgba(255, 255, 255, 0.42); }
.art-2 { background: linear-gradient(140deg, #9f4b3c 0%, #d88f52 55%, #2b1812 100%); }
.art-2::before { content: ''; position: absolute; inset: 16% 18%; border-radius: 10px; border: 2px solid rgba(255, 236, 204, 0.38); transform: rotate(12deg); }
.art-2::after { content: ''; position: absolute; width: 46%; height: 46%; left: 27%; top: 27%; border-radius: 50%; background: radial-gradient(circle, #ffe0b2 0%, transparent 72%); opacity: 0.7; }
.art-3 { background: linear-gradient(150deg, #1b5c58 0%, #48a999 54%, #102424 100%); }
.art-3::before { content: ''; position: absolute; left: -10%; top: 20%; width: 120%; height: 24%; background: rgba(255, 255, 255, 0.16); transform: rotate(-18deg); }
.art-3::after { content: ''; position: absolute; right: 14%; bottom: 14%; width: 32%; height: 32%; border-radius: 50%; background: #a7f3d0; opacity: 0.45; }
.art-4 { background: linear-gradient(145deg, #6e2b58 0%, #c86490 54%, #24101d 100%); }
.art-4::before { content: ''; position: absolute; left: 18%; top: 18%; width: 64%; height: 64%; border-radius: 50%; background: radial-gradient(circle, #fbcfe8 0%, transparent 66%); opacity: 0.52; }
.art-r1 { background: linear-gradient(135deg, #3b5284, #7c93c3); }
.art-r2 { background: linear-gradient(135deg, #7c3f58, #d17a88); }
.art-r3 { background: linear-gradient(135deg, #2d6a4f, #74c69d); }
.art-r4 { background: linear-gradient(135deg, #8c5a2b, #e2b068); }
.art-r5 { background: linear-gradient(135deg, #4b3b75, #9f86c0); }

/* Desktop PlayerBar */
.op-player {
  position: absolute;
  left: calc(204px + (100% - 204px) / 2);
  bottom: 12px;
  transform: translateX(-50%);
  width: min(440px, calc(100% - 236px));
  height: 54px;
  padding: 0 15px;
  border-radius: 999px;
  background: var(--op-player);
  border: 1px solid var(--op-glass-border);
  backdrop-filter: blur(22px);
  box-shadow: 0 14px 36px rgba(0, 0, 0, 0.48);
  display: flex;
  align-items: center;
  gap: 13px;
  z-index: 8;
}

.op-player-controls {
  display: flex;
  align-items: center;
  gap: 10px;
  color: var(--op-text);
  flex: none;
}

.op-player-controls svg {
  width: 14px;
  height: 14px;
  fill: currentColor;
}

.op-player-controls .only-minimal,
.op-player-tools .only-minimal {
  display: none;
}

.op-play-btn {
  width: 33px;
  height: 33px;
  border-radius: 50%;
  background: var(--op-accent);
  color: var(--op-on-accent);
  display: grid;
  place-items: center;
  flex: none;
}

.op-play-btn svg {
  width: 14px;
  height: 14px;
  fill: currentColor;
}

.op-player-now {
  display: flex;
  align-items: center;
  gap: 10px;
  flex: 1;
  min-width: 0;
}

.op-player-thumb {
  width: 33px;
  height: 33px;
  border-radius: 8px;
  flex: none;
  position: relative;
  overflow: hidden;
}

.op-player-info {
  flex: 1;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.op-player-titles {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 6px;
}

.op-player-name {
  font-size: 12px;
  font-weight: 700;
  color: var(--op-text-strong);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.op-player-artist {
  font-size: 10px;
  color: var(--op-text-muted);
  white-space: nowrap;
}

.op-progress-track {
  width: 100%;
  height: 3.5px;
  border-radius: 99px;
  background: var(--op-line);
  overflow: hidden;
}

.op-progress-fill {
  height: 100%;
  width: 32%;
  border-radius: 99px;
  background: var(--op-accent);
}

.op-player-tools {
  display: flex;
  align-items: center;
  gap: 10px;
  color: var(--op-text-muted);
  flex: none;
}

.op-player-tools svg {
  width: 14px;
  height: 14px;
  stroke: currentColor;
  fill: none;
  stroke-width: 2;
}

.op-vol-track {
  width: 50px;
  height: 3px;
  border-radius: 99px;
  background: var(--op-line);
}

.op-vol-fill {
  width: 68%;
  height: 100%;
  border-radius: 99px;
  background: var(--op-accent);
}

/* Desktop Clay */
.op-desktop.style-clay {
  padding: 10px;
  gap: 10px;
  grid-template-columns: 198px 1fr;
  border-color: var(--op-clay-boundary);
}
.op-desktop.style-clay .op-ambient { opacity: 0.14; }
.op-desktop.style-clay .op-sidebar {
  border-radius: 26px;
  border: 1px solid var(--op-clay-hl);
  background: var(--op-surface);
  box-shadow: inset 0 2px 3px var(--op-clay-hl), inset 0 -4px 8px var(--op-clay-shade), 0 12px 24px var(--op-clay-drop);
}
.op-desktop.style-clay .op-nav-item.is-active {
  background: var(--op-well);
  border: 1px solid var(--op-clay-boundary);
  border-radius: 999px;
  box-shadow: inset 0 2px 5px var(--op-clay-shade);
}
.op-desktop.style-clay .op-nav-item.is-active::before { left: 8px; width: 2.5px; }
.op-desktop.style-clay .op-topbar {
  border-radius: 24px;
  padding: 8px 14px;
  background: var(--op-surface);
  border: 1px solid var(--op-clay-hl);
  box-shadow: inset 0 2px 3px var(--op-clay-hl), inset 0 -3px 7px var(--op-clay-shade), 0 10px 20px var(--op-clay-drop);
}
.op-desktop.style-clay .op-search {
  background: var(--op-well);
  border: 1px solid var(--op-clay-boundary);
  box-shadow: inset 0 2px 6px var(--op-clay-shade);
}
.op-desktop.style-clay .op-pill-btn,
.op-desktop.style-clay .op-icon-btn,
.op-desktop.style-clay .op-create-btn {
  background: var(--op-raised);
  border: 1px solid var(--op-clay-hl);
  box-shadow: inset 0 1.5px 2px var(--op-clay-hl), inset 0 -3px 5px var(--op-clay-shade), 0 6px 14px var(--op-clay-drop);
}
.op-desktop.style-clay .op-col-tile {
  border-radius: 10px;
  box-shadow: inset 0 1.5px 2px var(--op-clay-hl), inset 0 -2px 4px var(--op-clay-shade), 0 4px 10px var(--op-clay-drop);
}
.op-desktop.style-clay .op-body { padding: 10px 8px 72px; }
.op-desktop.style-clay .op-featured-card {
  border-radius: 20px;
  border: 1px solid var(--op-clay-hl);
  box-shadow: 0 12px 24px var(--op-clay-drop);
}
.op-desktop.style-clay .op-release-card {
  border-radius: 15px;
  background: var(--op-surface);
  border: 1px solid var(--op-clay-hl);
  box-shadow: inset 0 1.5px 2px var(--op-clay-hl), inset 0 -3px 6px var(--op-clay-shade), 0 8px 16px var(--op-clay-drop);
}
.op-desktop.style-clay .op-player {
  border-radius: 28px;
  background: var(--op-surface);
  backdrop-filter: none;
  border: 1px solid var(--op-clay-hl);
  box-shadow: inset 0 2px 4px var(--op-clay-hl), inset 0 -5px 10px var(--op-clay-shade), 0 16px 32px var(--op-clay-drop);
}
.op-desktop.style-clay .op-play-btn,
.op-desktop.style-clay .op-featured-play {
  background: var(--op-pebble);
  box-shadow: inset 0 2.5px 4px var(--op-pebble-gloss), inset 0 -3px 5px var(--op-clay-shade), 0 4px 10px var(--op-clay-drop);
}

/* Desktop Minimal */
.op-desktop.style-minimal {
  border-radius: 12px;
  border: 1px solid var(--op-glass-border);
  box-shadow: 0 24px 64px rgba(0, 0, 0, 0.55);
}
.op-desktop.style-minimal .op-ambient { opacity: 0; }
.op-desktop.style-minimal .op-sidebar {
  background: var(--op-bg);
  border-right: 1px solid var(--op-line);
  padding-bottom: 64px;
}
.op-desktop.style-minimal .op-nav-item.is-active {
  background: transparent;
  color: var(--op-accent);
  border-radius: 4px;
}
.op-desktop.style-minimal .op-nav-item.is-active::before { width: 2px; border-radius: 0; }
.op-desktop.style-minimal .op-col-tile,
.op-desktop.style-minimal .op-col-tile.is-fav {
  border-radius: 5px;
  background: transparent;
  border: 1px solid var(--op-line);
  color: var(--op-text);
}
.op-desktop.style-minimal .op-col-tile.is-fav {
  border-color: var(--op-accent);
  color: var(--op-accent);
}
.op-desktop.style-minimal .op-col-tile.is-fav svg { fill: none; stroke: currentColor; stroke-width: 2; }
.op-desktop.style-minimal .op-search,
.op-desktop.style-minimal .op-pill-btn,
.op-desktop.style-minimal .op-icon-btn,
.op-desktop.style-minimal .op-create-btn {
  border-radius: 6px;
  background: transparent;
  border: 1px solid var(--op-glass-border);
  box-shadow: none;
}
.op-desktop.style-minimal .op-featured-card { border-radius: 6px; border: 1px solid var(--op-line); box-shadow: none; }
.op-desktop.style-minimal .op-featured-play { border-radius: 6px; box-shadow: none; }
.op-desktop.style-minimal .op-release-card { border-radius: 6px; background: transparent; border: 1px solid var(--op-line); }
.op-desktop.style-minimal .op-release-art { border-radius: 4px; }
.op-desktop.style-minimal .op-player {
  left: 0;
  right: 0;
  bottom: 0;
  transform: none;
  width: 100%;
  height: 56px;
  border-radius: 0;
  border: 0;
  border-top: 1px solid var(--op-line);
  background: var(--op-surface);
  backdrop-filter: none;
  box-shadow: none;
  padding: 0 20px;
  display: grid;
  grid-template-columns: 1fr auto 1fr;
  gap: 16px;
}
.op-desktop.style-minimal .op-player-now { order: 1; max-width: 260px; }
.op-desktop.style-minimal .op-player-controls { order: 2; justify-self: center; gap: 14px; }
.op-desktop.style-minimal .op-player-controls .only-minimal { display: block; opacity: 0.72; }
.op-desktop.style-minimal .op-player-tools { order: 3; justify-self: end; }
.op-desktop.style-minimal .op-player-tools .only-minimal { display: block; }
.op-desktop.style-minimal .op-play-btn { border-radius: 6px; box-shadow: none; }

/* --- Mobile Openfy shell --- */
.op-mobile {
  display: none;
  position: relative;
  z-index: 1;
  width: min(356px, calc(100vw - 32px));
  height: min(670px, calc(100vh - 116px));
  border-radius: 40px;
  padding: 9px;
  background: #17151f;
  border: 1.5px solid rgba(255, 255, 255, 0.16);
  box-shadow: 0 28px 74px rgba(0, 0, 0, 0.72);
}

.op-phone-screen {
  position: relative;
  flex: 1;
  border-radius: 32px;
  overflow: hidden;
  background: var(--op-bg);
  color: var(--op-text);
  display: flex;
  flex-direction: column;
}

.op-island {
  position: relative;
  z-index: 5;
  width: 84px;
  height: 20px;
  margin: 9px auto 4px;
  border-radius: 999px;
  background: #07060a;
  flex: none;
}

.op-m-header {
  position: relative;
  z-index: 3;
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 4px 16px 6px;
}

.op-m-brand { font-size: 20px; }

.op-m-search-wrap {
  position: relative;
  z-index: 3;
  padding: 0 16px 8px;
}

.op-m-search {
  display: flex;
  align-items: center;
  gap: 8px;
  height: 35px;
  padding: 0 13px;
  border-radius: 999px;
  background: var(--op-surface);
  border: 1px solid var(--op-glass-border);
  color: var(--op-text-muted);
  font-size: 12px;
}

.op-m-search svg {
  width: 14px;
  height: 14px;
  stroke: currentColor;
  fill: none;
  stroke-width: 2;
  flex: none;
}

.op-m-content {
  position: relative;
  z-index: 3;
  flex: 1;
  padding: 2px 16px 128px;
  display: flex;
  flex-direction: column;
  gap: 9px;
  -webkit-mask-image: linear-gradient(to bottom, #000 0%, #000 72%, transparent 90%);
  mask-image: linear-gradient(to bottom, #000 0%, #000 72%, transparent 90%);
}

.op-m-title { font-size: 20px; }
.op-m-shelf-head { font-size: 13.5px; }

.op-m-featured-row {
  display: flex;
  gap: 10px;
  margin-right: -16px;
  overflow: hidden;
}

.op-m-featured-row .op-featured-card {
  width: 196px;
  flex: none;
  aspect-ratio: 4 / 4.55;
}

.op-m-release-row {
  display: flex;
  gap: 9px;
  margin-right: -16px;
  overflow: hidden;
}

.op-m-release-row .op-release-card {
  width: 104px;
  flex: none;
  padding: 5px;
}

.op-m-release-row .op-release-art { aspect-ratio: 1; }

.op-m-refresh-btn {
  width: 28px;
  height: 28px;
  border-radius: 50%;
  display: grid;
  place-items: center;
  color: var(--op-text-muted);
}

.op-m-refresh-btn svg {
  width: 15px;
  height: 15px;
  stroke: currentColor;
  fill: none;
  stroke-width: 2;
}

.op-m-dock-area {
  position: absolute;
  left: 12px;
  right: 12px;
  bottom: 12px;
  z-index: 6;
  display: flex;
  flex-direction: column;
  gap: 7px;
}

.op-m-mini {
  height: 50px;
  padding: 0 11px;
  border-radius: 17px;
  background: var(--op-player);
  border: 1px solid var(--op-glass-border);
  backdrop-filter: blur(22px);
  box-shadow: 0 10px 26px rgba(0, 0, 0, 0.42);
  display: flex;
  align-items: center;
  gap: 9px;
  position: relative;
  overflow: hidden;
}

.op-m-mini-art {
  width: 33px;
  height: 33px;
  border-radius: 8px;
  flex: none;
  position: relative;
  overflow: hidden;
}

.op-m-mini-info { flex: 1; min-width: 0; }
.op-m-mini-title { font-size: 12px; font-weight: 700; color: var(--op-text-strong); line-height: 1.2; }
.op-m-mini-sub { font-size: 10.5px; color: var(--op-text-muted); }
.op-m-play { width: 30px; height: 30px; }
.op-m-mini-next { color: var(--op-text); display: grid; place-items: center; }
.op-m-mini-next svg { width: 15px; height: 15px; fill: currentColor; }
.op-m-mini-bar { position: absolute; left: 11px; right: 11px; bottom: 0; height: 2.5px; border-radius: 99px; background: var(--op-line); overflow: hidden; }

.op-m-tabs {
  height: 56px;
  padding: 5px;
  border-radius: 999px;
  background: var(--op-player);
  border: 1px solid var(--op-glass-border);
  backdrop-filter: blur(24px);
  box-shadow: 0 12px 30px rgba(0, 0, 0, 0.46);
  display: grid;
  grid-template-columns: repeat(4, 1fr);
  align-items: center;
}

.op-m-tab {
  position: relative;
  height: 100%;
  border-radius: 999px;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 2px;
  font-size: 9.5px;
  font-weight: 600;
  color: var(--op-text-muted);
}

.op-m-tab svg {
  width: 15px;
  height: 15px;
  stroke: currentColor;
  fill: none;
  stroke-width: 2;
  stroke-linecap: round;
  stroke-linejoin: round;
}

.op-m-tab.is-active {
  color: var(--op-text-strong);
  background: color-mix(in srgb, var(--op-accent) 26%, var(--op-raised));
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.22);
}

/* Mobile Clay */
.op-phone-screen.style-clay .op-ambient { opacity: 0.14; }
.op-phone-screen.style-clay .op-m-search {
  background: var(--op-well);
  border: 1px solid var(--op-clay-boundary);
  box-shadow: inset 0 2px 6px var(--op-clay-shade);
}
.op-phone-screen.style-clay .op-icon-btn,
.op-phone-screen.style-clay .op-m-refresh-btn {
  background: var(--op-surface);
  border: 1px solid var(--op-clay-hl);
  box-shadow: inset 0 1.5px 2px var(--op-clay-hl), inset 0 -3px 5px var(--op-clay-shade), 0 6px 14px var(--op-clay-drop);
}
.op-phone-screen.style-clay .op-featured-card {
  border-radius: 20px;
  border: 1px solid var(--op-clay-hl);
  box-shadow: 0 10px 20px var(--op-clay-drop);
}
.op-phone-screen.style-clay .op-release-card {
  border-radius: 15px;
  background: var(--op-surface);
  border: 1px solid var(--op-clay-hl);
  box-shadow: inset 0 1.5px 2px var(--op-clay-hl), inset 0 -3px 6px var(--op-clay-shade), 0 8px 16px var(--op-clay-drop);
}
.op-phone-screen.style-clay .op-m-mini,
.op-phone-screen.style-clay .op-m-tabs {
  background: var(--op-surface);
  backdrop-filter: none;
  border: 1px solid var(--op-clay-hl);
  box-shadow: inset 0 2px 3px var(--op-clay-hl), inset 0 -4px 8px var(--op-clay-shade), 0 12px 24px var(--op-clay-drop);
}
.op-phone-screen.style-clay .op-m-tab.is-active {
  background: var(--op-well);
  color: var(--op-accent);
  border: 1px solid var(--op-clay-boundary);
  box-shadow: inset 0 2px 5px var(--op-clay-shade);
}
.op-phone-screen.style-clay .op-play-btn,
.op-phone-screen.style-clay .op-featured-play {
  background: var(--op-pebble);
  box-shadow: inset 0 2.5px 4px var(--op-pebble-gloss), inset 0 -3px 5px var(--op-clay-shade), 0 4px 10px var(--op-clay-drop);
}

/* Mobile Minimal */
.op-phone-screen.style-minimal .op-ambient { opacity: 0; }
.op-phone-screen.style-minimal .op-m-search,
.op-phone-screen.style-minimal .op-icon-btn {
  border-radius: 6px;
  background: transparent;
  border: 1px solid var(--op-glass-border);
  box-shadow: none;
}
.op-phone-screen.style-minimal .op-featured-card { border-radius: 6px; border: 1px solid var(--op-line); box-shadow: none; }
.op-phone-screen.style-minimal .op-featured-play { border-radius: 6px; box-shadow: none; }
.op-phone-screen.style-minimal .op-release-card { border-radius: 6px; background: transparent; border: 1px solid var(--op-line); }
.op-phone-screen.style-minimal .op-release-art,
.op-phone-screen.style-minimal .op-m-mini-art { border-radius: 4px; }
.op-phone-screen.style-minimal .op-m-dock-area { left: 0; right: 0; bottom: 0; gap: 0; }
.op-phone-screen.style-minimal .op-m-mini {
  border-radius: 0;
  border: 0;
  border-top: 1px solid var(--op-line);
  background: var(--op-surface);
  backdrop-filter: none;
  box-shadow: none;
  padding: 0 14px;
}
.op-phone-screen.style-minimal .op-m-mini-bar { left: 0; right: 0; border-radius: 0; }
.op-phone-screen.style-minimal .op-m-tabs {
  border-radius: 0;
  padding: 0 5px 6px;
  height: 58px;
  border: 0;
  border-top: 1px solid var(--op-line);
  background: var(--op-bg);
  backdrop-filter: none;
  box-shadow: none;
}
.op-phone-screen.style-minimal .op-m-tab { border-radius: 0; }
.op-phone-screen.style-minimal .op-m-tab.is-active { background: transparent; box-shadow: none; color: var(--op-accent); }
.op-phone-screen.style-minimal .op-m-tab.is-active::before {
  content: '';
  position: absolute;
  top: 0;
  left: 22%;
  right: 22%;
  height: 2px;
  background: var(--op-accent);
}
.op-phone-screen.style-minimal .op-play-btn { border-radius: 6px; }

/* Switch between Desktop & Mobile Openfy views based on viewport width */
@media (max-width: 760px) {
  .op-desktop { display: none; }
  .op-mobile { display: flex; }
  .ci-hud { width: min(356px, calc(100vw - 32px)); padding: 6px 9px; gap: 6px; }
  .ci-hud-style-pill { padding: 4px 10px; font-size: 0.75rem; }
  .ci-hud-subtitle { display: none; }
  .ci-hud-color { padding: 4px 10px 4px 8px; gap: 6px; }
  .ci-hud-color-name { font-size: 0.75rem; min-width: 40px; }
}

/* ============================================================================
   FINAL STAGE
   ============================================================================ */
.ci-final {
  position: relative;
  z-index: 2;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 16px;
  width: min(100%, 560px);
  max-height: 100%;
  padding: max(76px, calc(env(safe-area-inset-top, 0px) + 68px)) 20px max(24px, calc(env(safe-area-inset-bottom, 0px) + 20px));
  overflow-y: auto;
  pointer-events: none;
}

.ci-final.is-interactive {
  pointer-events: auto;
}

.ci-cards {
  list-style: none;
  margin: 0;
  padding: 0;
  width: 100%;
  display: grid;
  gap: 12px;
}

.ci-card {
  position: relative;
  display: flex;
  align-items: flex-start;
  gap: 14px;
  padding: 15px 16px;
  border-radius: 18px;
  background: var(--ci-surface);
  border: 1px solid var(--ci-border);
  backdrop-filter: blur(18px);
  overflow: hidden;
  opacity: 0;
}

.ci-card-accent {
  position: absolute;
  left: 0;
  top: 0;
  bottom: 0;
  width: 2px;
  transform-origin: top;
  pointer-events: none;
}

.ci-card-swatch {
  width: 14px;
  height: 14px;
  margin-top: 4px;
  border-radius: 4px;
  flex: none;
}

.ci-card-text {
  margin: 0;
  font-size: 0.9375rem;
  line-height: 1.45;
  color: var(--ci-ink);
  overflow-wrap: anywhere;
}

.ci-cta {
  position: relative;
  overflow: hidden;
  margin-top: 6px;
  min-height: 44px;
  min-width: 44px;
  padding: 12px 30px;
  border: 0;
  border-radius: 999px;
  background: var(--ci-cta-bg);
  color: var(--ci-cta-ink);
  font: 600 1rem/1.2 inherit;
  cursor: pointer;
  opacity: 0;
  transition: filter 150ms ease;
}

.ci-cta-label {
  position: relative;
  z-index: 1;
}

.ci-cta-sheen {
  position: absolute;
  top: -20%;
  bottom: -20%;
  left: 0;
  z-index: 2;
  width: 42%;
  background: linear-gradient(90deg, transparent 0%, rgba(255, 255, 255, 0.58) 50%, transparent 100%);
  opacity: 0;
  pointer-events: none;
}

.ci-cta:hover { filter: brightness(1.06); }
.ci-cta:focus-visible { outline: 2px solid var(--ci-ink); outline-offset: 3px; }

.ci-credit {
  margin: 0;
  font-size: 0.8125rem;
  line-height: 1.4;
  color: var(--ci-muted);
  text-align: center;
  opacity: 0;
}

.ci-particles {
  position: absolute;
  inset: 0;
  z-index: 3;
  display: grid;
  place-items: center;
  pointer-events: none;
}

.ci-orbit-ring {
  position: absolute;
  inset: 0;
  display: grid;
  place-items: center;
  pointer-events: none;
}

.ci-particle {
  position: absolute;
  border-radius: 50%;
  opacity: 0;
}

.ci-wipe {
  position: absolute;
  inset: -4vh -28vh;
  z-index: 4;
  display: flex;
  transform: skewX(-12deg);
  pointer-events: none;
}

.ci-wipe-stripe {
  flex: 1;
  margin-inline: -1px;
  transform: scaleY(0);
  transform-origin: bottom;
}

/* Touch-revealed top-right controls (Mute + Skip) */
.ci-controls {
  position: fixed;
  top: max(16px, calc(env(safe-area-inset-top, 0px) + 12px));
  right: max(16px, calc(env(safe-area-inset-right, 0px) + 12px));
  z-index: 10;
  display: flex;
  align-items: center;
  gap: 8px;
  animation: ci-controls-in 180ms ease-out;
}

@keyframes ci-controls-in {
  from { opacity: 0; transform: translateY(-6px); }
  to { opacity: 1; transform: translateY(0); }
}

.ci-ctrl-icon {
  min-width: 44px;
  min-height: 44px;
  display: grid;
  place-items: center;
  border: 1px solid rgba(255, 255, 255, 0.16);
  border-radius: 999px;
  background: var(--ci-skip-bg);
  color: var(--ci-ink);
  cursor: pointer;
  backdrop-filter: blur(12px);
  transition: background-color 150ms ease;
}

.ci-ctrl-icon:hover { background: var(--ci-skip-bg-hover); }
.ci-ctrl-icon:focus-visible { outline: 2px solid var(--ci-ink); outline-offset: 3px; }

.ci-skip {
  min-height: 44px;
  min-width: 44px;
  padding: 10px 18px;
  border: 1px solid rgba(255, 255, 255, 0.16);
  border-radius: 999px;
  background: var(--ci-skip-bg);
  color: var(--ci-ink);
  font: 500 0.875rem/1 inherit;
  cursor: pointer;
  backdrop-filter: blur(12px);
  transition: background-color 150ms ease;
}

.ci-skip:hover { background: var(--ci-skip-bg-hover); }
.ci-skip:focus-visible { outline: 2px solid var(--ci-ink); outline-offset: 3px; }

.ci-stage.is-animating .ci-spark,
.ci-stage.is-animating .ci-ring,
.ci-stage.is-animating .ci-logo-halo,
.ci-stage.is-animating .ci-orbit-ring,
.ci-stage.is-animating .ci-particle,
.ci-stage.is-animating .ci-blob,
.ci-stage.is-animating .ci-logo,
.ci-stage.is-animating .ci-kicker,
.ci-stage.is-animating .ci-subtitle,
.ci-stage.is-animating .ci-letter,
.ci-stage.is-animating .ci-letter-base,
.ci-stage.is-animating .ci-letter-paint,
.ci-stage.is-animating .ci-wipe-stripe,
.ci-stage.is-animating .ci-showcase,
.ci-stage.is-animating .ci-device-wrap,
.ci-stage.is-animating .ci-card,
.ci-stage.is-animating .ci-card-swatch,
.ci-stage.is-animating .ci-card-accent,
.ci-stage.is-animating .ci-cta,
.ci-stage.is-animating .ci-credit {
  will-change: transform, opacity;
}

.ci-stage.is-looping .ci-blob,
.ci-stage.is-looping .ci-cta-sheen {
  will-change: transform;
}

@media (max-width: 480px) {
  .ci-card {
    padding: 13px 14px;
    gap: 12px;
  }

  .ci-card-text {
    font-size: 0.875rem;
  }
}
</style>

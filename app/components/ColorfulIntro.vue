<script setup lang="ts">
import gsap from 'gsap'
import { PALETTE_PRESETS } from '../../shared/utils/palette'
import { THEMES, isColorTheme, themePalette } from '../../shared/utils/themes'
import type { ReleaseNote } from '../../shared/utils/release-notes'

const props = defineProps<{ release: ReleaseNote }>()
const emit = defineEmits<{ done: [] }>()

const { t } = useI18n()
const appearance = useAppearanceStore()

const rootEl = ref<HTMLElement>()
const skipBtnRef = ref<HTMLButtonElement>()
const exploreBtnRef = ref<HTMLButtonElement>()

const initialReduced = !appearance.effectiveMotionUi
  || (import.meta.client && matchMedia('(prefers-reduced-motion: reduce)').matches)
const animating = ref(false)
const loopsActive = ref(false)
const finalStageInteractive = ref(initialReduced)

const BLOB_X = [-25, 25, -20, 20] as const
const BLOB_Y = [-20, -15, 20, 18] as const
const BLOB_DRIFT_X = [6, -6, 5, -5] as const
const BLOB_DRIFT_Y = [-5, 6, -6, 5] as const
const BLOB_DRIFT_ROT = [8, -8, 7, -7] as const
// Half-cycle durations with yoyo: true yield full periods of 5.2s, 5.9s, 6.4s, and 7.0s.
const BLOB_DRIFT_HALF = [2.6, 2.95, 3.2, 3.5] as const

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
  // Keep low-saturation neutrals at the end of the hue wheel.
  if (sa < 8 && sb >= 8) return 1
  if (sb < 8 && sa >= 8) return -1
  return ha - hb
})

const blobs = [spectrum[9]!, spectrum[6]!, spectrum[2]!, spectrum[0]!]
const shockwaveColors = [spectrum[9]!, spectrum[3]!] as const
// Eight chromatic stripes distributed around the hue circle.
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

interface CardColors { accent: string, bg: string, text: string, border: string, label: string }

const presetName = (preset: (typeof PALETTE_PRESETS)[number]) => preset.name.es

const styleCards = computed(() => {
  const highlightedId = isColorTheme(appearance.theme) ? appearance.theme : 'glass'
  return THEMES.filter(theme => isColorTheme(theme.id)).map((theme) => {
    const colorsOf = (colors: typeof appearance.themeColors, label: string): CardColors => {
      const { tokens } = themePalette(theme.id, 'dark', 'web', colors)
      return { accent: tokens.accent, bg: tokens.bg, text: tokens.text, border: tokens.glassBorder || tokens.line, label }
    }
    const choice = appearance.themeColors[theme.id as keyof typeof appearance.themeColors]
    const userPreset = choice && 'preset' in choice ? PALETTE_PRESETS.find(p => p.id === choice.preset) : undefined
    const baseLabel = choice && 'custom' in choice ? 'Personalizado' : presetName(userPreset ?? PALETTE_PRESETS[0]!)
    const base = colorsOf(appearance.themeColors, baseLabel)
    return {
      id: theme.id,
      name: t(`settings.personalization.themes.${theme.id}.name`),
      highlighted: theme.id === highlightedId,
      ...base,
      base,
      presets: PALETTE_PRESETS.map(preset => colorsOf({ [theme.id]: { preset: preset.id } }, presetName(preset))),
    }
  })
})

const activeAccent = computed(
  () => styleCards.value.find(card => card.highlighted)?.accent ?? spectrum[0]!,
)

const newItems = computed(() =>
  props.release.items
    .filter(item => item.type === 'new')
    .slice(0, 3)
    .map((item, index) => ({
      text: item.text,
      color: spectrum[(index * 4 + 1) % spectrum.length]!,
    })),
)

// --- 30 s schedule (seconds) shared in spirit with Windows and Android ---------------------------------------
const LETTER_STEPS = [6.0, 7.0, 8.0] as const
const CURTAIN = 8.6
const CARDS_IN = 9.5
const SHOW_START = 10.5
const SHOW_SECONDS = 12 // one preset per second across every style
const CHORUS_STEPS = [22.5, 23.5] as const
const SETTLE = 24.5
const HIGHLIGHT = 24.6
const CARDS_EXIT = 25.4
const FEATURES = 25.9
const FEATURE_STEPS = [26.9, 27.9, 28.9] as const
const CTA = 27.2
const CTA_BURST = 27.75
const CTA_SHEEN = 28.3
const CREDIT = 28.8
const INTERACTIVE = 29.5
const TIMELINE_END = 30
const COLOR_FADE = 0.4

type ColorEvent<T> = { at: number, value: T }

/** The value of a colour track at time t: the last event that has started, cross-faded from the previous one. */
function colorTrack<T extends string>(events: ColorEvent<T>[], base: T, time: number): string {
  let current = -1
  for (let i = 0; i < events.length; i++) if (events[i]!.at <= time) current = i
  if (current < 0) return base
  const from = current > 0 ? events[current - 1]!.value : base
  const p = Math.min(1, (time - events[current]!.at) / COLOR_FADE)
  return gsap.utils.interpolate(from, events[current]!.value, -(Math.cos(Math.PI * p) - 1) / 2) as string
}

function lastEvent<T>(events: ColorEvent<T>[], time: number): T | undefined {
  let found: T | undefined
  for (const event of events) if (event.at <= time) found = event.value
  return found
}

/** Spotlight slot of each card: the 12 presets are split evenly across the coloured styles. */
const slotSeconds = computed(() => SHOW_SECONDS / Math.max(1, styleCards.value.length))

/** Colour events of every style card: its spotlight presets, the chorus and the return to the user's colour. */
const cardEvents = computed(() => styleCards.value.map((card, index) => {
  const events: ColorEvent<CardColors>[] = []
  const count = styleCards.value.length
  for (let k = 0; k < SHOW_SECONDS; k++) {
    if (Math.floor(k / slotSeconds.value) === index) events.push({ at: SHOW_START + k, value: card.presets[k % card.presets.length]! })
  }
  const slotEnd = SHOW_START + (index + 1) * slotSeconds.value
  if (index < count - 1) events.push({ at: slotEnd, value: card.base })
  CHORUS_STEPS.forEach((at, step) => events.push({ at, value: card.presets[(2 + step * 5 + index * 3) % card.presets.length]! }))
  events.push({ at: SETTLE, value: card.base })
  return events.sort((a, b) => a.at - b.at)
}))

const letterEvents = titleLetters.map((_, index) =>
  LETTER_STEPS.map((at, step) => ({ at, value: letterSeeds[(index + step + 1) % letterSeeds.length]! })))

const featureEvents = computed(() => newItems.value.map((item, index) => [
  ...FEATURE_STEPS.slice(0, -1).map((at, step) => ({ at, value: spectrum[(index * 4 + step * 3 + 3) % spectrum.length]! })),
  { at: FEATURE_STEPS[FEATURE_STEPS.length - 1]!, value: item.color },
]))

let colorEls: { cards: HTMLElement[], labels: HTMLElement[], paints: HTMLElement[], accents: HTMLElement[], swatches: HTMLElement[] } | null = null

/** Writes every cross-faded colour for timeline time t straight onto the elements (no Vue re-render per frame). */
function applyColors(time: number) {
  if (!colorEls) return
  styleCards.value.forEach((card, index) => {
    const el = colorEls!.cards[index]
    if (!el) return
    const events = cardEvents.value[index]!
    const pick = (key: keyof Omit<CardColors, 'label'>) => colorTrack(events.map(e => ({ at: e.at, value: e.value[key] })), card.base[key], time)
    el.style.setProperty('--ci-sw-accent', pick('accent'))
    el.style.setProperty('--ci-sw-bg', pick('bg'))
    el.style.setProperty('--ci-sw-text', pick('text'))
    el.style.setProperty('--ci-sw-border', pick('border'))
    const label = colorEls!.labels[index]
    const text = (lastEvent(events, time) ?? card.base).label
    if (label && label.textContent !== text) label.textContent = text
  })
  colorEls.paints.forEach((el, index) => { el.style.color = colorTrack(letterEvents[index]!, titleLetters[index]!.color, time) })
  newItems.value.forEach((item, index) => {
    const color = colorTrack(featureEvents.value[index]!, item.color, time)
    const accent = colorEls!.accents[index], swatch = colorEls!.swatches[index]
    if (accent) accent.style.backgroundColor = color
    if (swatch) swatch.style.backgroundColor = color
  })
}

let ctx: gsap.Context | null = null
let activeTimeline: gsap.core.Timeline | null = null
let loopTweens: gsap.core.Animation[] = []
let finished = false

function killAnimations() {
  animating.value = false
  loopsActive.value = false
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
  if (skipBtnRef.value) items.push(skipBtnRef.value)
  if (finalStageInteractive.value && exploreBtnRef.value) items.push(exploreBtnRef.value)
  return items
}

function onKeyDown(event: KeyboardEvent) {
  if (finished) return
  if (event.key === 'Escape' || event.key === 'Enter') {
    event.preventDefault()
    event.stopPropagation()
    finish()
    return
  }
  if (event.key === 'Tab') {
    event.preventDefault()
    event.stopPropagation()
    const list = focusables()
    if (!list.length) return
    const currentIndex = list.indexOf(document.activeElement as HTMLElement)
    const delta = event.shiftKey ? -1 : 1
    const nextIndex = currentIndex === -1 ? 0 : (currentIndex + delta + list.length) % list.length
    list[nextIndex]?.focus({ preventScroll: true })
  }
}

function onFocusIn(event: FocusEvent) {
  if (finished || !rootEl.value) return
  const target = event.target as Node | null
  if (!target || !rootEl.value.contains(target)) {
    skipBtnRef.value?.focus({ preventScroll: true })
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
      '.ci-letter-sheen',
      '.ci-swatch',
      '.ci-swatch-halo',
      '.ci-swatch-ring',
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
    const halfPeriod = BLOB_DRIFT_HALF[index] ?? 3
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
      duration: 0.75,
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

  const scope = rootEl.value!
  const q = gsap.utils.selector(scope)

  // Batch all layout reads at identity transform before GSAP writes to avoid layout thrashing.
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

  // Initial state for every animated element.
  gsap.set('.ci-spark', { scale: 0, opacity: 0 })
  gsap.set('.ci-orbit-ring', { rotation: 0 })
  gsap.set(particleEls, { x: 0, y: 0, scale: 0, opacity: 0 })
  gsap.set('.ci-ring', { scale: 0.3, opacity: 0 })
  gsap.set('.ci-logo-halo', { scale: 0.6, opacity: 0 })
  gsap.set('.ci-blob', { opacity: 0, x: 0, y: 0, rotation: 0 })
  gsap.set('.ci-logo', { scale: 0, rotation: -120, y: 0, opacity: 0 })
  gsap.set('.ci-kicker', { opacity: 0, y: 12 })
  gsap.set('.ci-title', { opacity: 1 })
  gsap.set('.ci-letter', { opacity: 0, x: 0, y: 0, rotationX: 0, rotationY: 0, scale: 1 })
  gsap.set('.ci-letter-base', { opacity: 1 })
  gsap.set('.ci-letter-sheen', { opacity: 0, backgroundPosition: '100% 0%' })
  gsap.set('.ci-letter-paint', { opacity: 0 })
  gsap.set('.ci-wipe-stripe', { scaleY: 0, transformOrigin: 'bottom' })
  gsap.set('.ci-swatch', { opacity: 0 })
  gsap.set('.ci-swatch-ring', { opacity: 0 })
  gsap.set('.ci-swatch-halo', { opacity: 0, scale: 0.85 })
  gsap.set('.ci-card', { opacity: 0, x: -40 })
  gsap.set('.ci-card-swatch', { scale: 0, opacity: 1 })
  gsap.set('.ci-card-accent', { scaleY: 0, transformOrigin: 'top', opacity: 1 })
  gsap.set('.ci-cta', { opacity: 0, y: 20, scale: 0.9 })
  gsap.set('.ci-cta-sheen', { opacity: 0, xPercent: -160, skewX: -20 })
  gsap.set('.ci-credit', { opacity: 0, y: 8 })

  const swatchCenter = (styleCards.value.length - 1) / 2
  colorEls = {
    cards: q('.ci-swatch') as HTMLElement[],
    labels: q('.ci-swatch-color') as HTMLElement[],
    paints: q('.ci-letter-paint') as HTMLElement[],
    accents: q('.ci-card-accent') as HTMLElement[],
    swatches: q('.ci-card-swatch') as HTMLElement[],
  }
  const tl = gsap.timeline({
    defaults: { ease: 'power3.out' },
    onUpdate: () => applyColors(tl.time()),
    onComplete: () => {
      animating.value = false
    },
  })

  // Phase 1 (0.00 - 0.90): Ignition spark and 12 hue-ordered spectrum particles expanding to 22 vmin.
  tl.addLabel('ignition', 0)
    .to('.ci-spark', { scale: 1, opacity: 1, duration: 0.45, ease: 'power4.out' }, 'ignition')
    .to(
      ignitionParticles,
      {
        x: (i: number) => Math.cos((i / ignitionCount) * Math.PI * 2 - Math.PI / 2) * ignitionRadius,
        y: (i: number) => Math.sin((i / ignitionCount) * Math.PI * 2 - Math.PI / 2) * ignitionRadius,
        scale: 1,
        opacity: 1,
        duration: 0.55,
        stagger: 0.03,
        ease: 'expo.out',
      },
      'ignition',
    )

  // Phase 2 (0.60 - 1.70+): Particles orbit 120 deg and converge to center; logo pops in at 1.50.
  tl.addLabel('orbit', 0.6)
    .to('.ci-orbit-ring', { rotation: 120, duration: 0.9, ease: 'power2.inOut' }, 'orbit')
    .to(
      ignitionParticles,
      {
        x: 0,
        y: 0,
        scale: 0.4,
        duration: 0.6,
        ease: 'power3.in',
      },
      0.9,
    )
    .to(['.ci-spark', ...ignitionParticles], { opacity: 0, scale: 0, duration: 0.14, ease: 'power2.in' }, 1.44)
    .set('.ci-orbit-ring', { rotation: 0 }, 1.6)
    .to('.ci-logo', { opacity: 1, duration: 0.12, ease: 'power2.out' }, 1.5)
    .to('.ci-logo', { scale: 1, rotation: 0, duration: 0.7, ease: 'back.out(2.2)' }, 1.5)

  // Phase 3 (1.50 - 2.30): Dual shockwave rings and radial logo glow pulse.
  tl.addLabel('shockwave', 1.5)
    .fromTo(
      '.ci-ring',
      { scale: 0.3, opacity: 0.9 },
      {
        scale: 3.2,
        opacity: 0,
        duration: 0.68,
        stagger: 0.12,
        ease: 'expo.out',
        immediateRender: false,
      },
      'shockwave',
    )
    .to('.ci-logo-halo', { opacity: 0.8, scale: 1.35, duration: 0.28, ease: 'power2.out' }, 'shockwave')
    .to('.ci-logo-halo', { opacity: 0, scale: 1.6, duration: 0.52, ease: 'power2.inOut' }, 1.78)

  // Phase 4 (1.40 - loop): Ambient blobs spread out, then drift continuously until dismissed.
  tl.addLabel('ambient', 1.4)
    .to(
      '.ci-blob',
      {
        opacity: 0.55,
        duration: 1.4,
        x: (i: number) => `${BLOB_X[i] ?? 0}vw`,
        y: (i: number) => `${BLOB_Y[i] ?? 0}vh`,
        stagger: 0.1,
      },
      'ambient',
    )
    .call(startAmbientLoop, undefined, 3.1)

  // Phase 5 (2.40 - 3.10): Logo moves up and shrinks out of the way.
  tl.addLabel('logoExit', 2.4)
    .to('.ci-logo', { scale: 0.4, y: '-28vh', duration: 0.7, ease: 'power2.inOut' }, 'logoExit')

  // Phase 6 (2.70 - 3.90): 3D scattered title letters converge from center; kicker enters at 3.40.
  tl.addLabel('title3d', 2.7)
    .fromTo(
      '.ci-letter',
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
        duration: 1.05,
        stagger: { each: 0.05, from: 'center' },
        ease: 'back.out(1.6)',
        immediateRender: false,
      },
      'title3d',
    )
    .fromTo(
      '.ci-kicker',
      { opacity: 0, y: 12 },
      { opacity: 0.85, y: 0, duration: 0.5, ease: 'power3.out', immediateRender: false },
      3.4,
    )

  // Phase 7 (4.00 - 4.70): Diagonal -20 deg white sheen sweeps left-to-right over base letters.
  tl.addLabel('sheen', 4.0)
    .set('.ci-letter-sheen', { opacity: 1 }, 'sheen')
    .fromTo(
      '.ci-letter-sheen',
      { backgroundPosition: '100% 0%' },
      {
        backgroundPosition: '0% 0%',
        duration: 0.35,
        stagger: 0.05,
        ease: 'power1.inOut',
        immediateRender: false,
      },
      'sheen',
    )
    .set('.ci-letter-sheen', { opacity: 0 }, 4.7)

  // Phase 8 (4.60 - 5.60): Color wave paints letters one by one with bounce and 2 rising particles each.
  tl.addLabel('colorWave', 4.6)
    .to('.ci-letter-paint', { opacity: 1, duration: 0.55, stagger: 0.06, ease: 'power2.out' }, 'colorWave')
    .to('.ci-letter-base', { opacity: 0, duration: 0.55, stagger: 0.06, ease: 'power2.out' }, 'colorWave')
    .to(
      '.ci-letter',
      {
        y: -18,
        scale: 1.12,
        duration: 0.225,
        ease: 'sine.inOut',
        stagger: { each: 0.06, repeat: 1, yoyo: true },
      },
      'colorWave',
    )

  titleLetters.forEach((letter, index) => {
    const startAt = 4.6 + index * 0.06
    const origin = letterCenters[index] ?? { x: (index - 3.5) * 44, y: 0 }
    const leftParticle = particleEls[index * 2]
    const rightParticle = particleEls[index * 2 + 1]
    if (leftParticle) {
      tl.set(leftParticle, { backgroundColor: letter.color }, startAt)
      tl.fromTo(
        leftParticle,
        { x: origin.x - 4, y: origin.y - 6, scale: 0.9, opacity: 1 },
        {
          x: origin.x - 20,
          y: origin.y - 46,
          scale: 0.35,
          opacity: 0,
          duration: 0.6,
          ease: 'power2.out',
          immediateRender: false,
        },
        startAt,
      )
    }
    if (rightParticle) {
      tl.set(rightParticle, { backgroundColor: letter.color }, startAt)
      tl.fromTo(
        rightParticle,
        { x: origin.x + 4, y: origin.y - 6, scale: 0.9, opacity: 1 },
        {
          x: origin.x + 20,
          y: origin.y - 46,
          scale: 0.35,
          opacity: 0,
          duration: 0.6,
          ease: 'power2.out',
          immediateRender: false,
        },
        startAt,
      )
    }
  })

  // Letters keep cycling: every second each painted letter cross-fades to its neighbour's colour (6.0 - 8.4).
  // Phase 9 (8.60 - 9.70): 8-stripe skewed (-12 deg) curtain wipes up from center, then clears upward.
  const curtainSwap = CURTAIN + 0.55
  tl.addLabel('curtain', CURTAIN)
    .to(
      '.ci-wipe-stripe',
      {
        scaleY: 1,
        duration: 0.4,
        stagger: { each: 0.05, from: 'center' },
        ease: 'power3.in',
      },
      'curtain',
    )
    .set(['.ci-title', '.ci-kicker', '.ci-logo'], { opacity: 0 }, curtainSwap)
    .set('.ci-wipe-stripe', { transformOrigin: 'top' }, curtainSwap)
    .to(
      '.ci-wipe-stripe',
      {
        scaleY: 0,
        duration: 0.4,
        stagger: { each: 0.05, from: 'center' },
        ease: 'power3.out',
      },
      curtainSwap,
    )

  // Phase 10 (9.50 - 10.40): style cards deal in with 3D flip and fan rotation.
  tl.addLabel('styleCards', CARDS_IN)
    .fromTo(
      '.ci-swatch',
      {
        y: '60vh',
        rotationY: 180,
        rotation: (i: number) => (i - swatchCenter) * 10,
        scale: 0.9,
        opacity: 0,
      },
      {
        y: 0,
        rotationY: 0,
        rotation: (i: number) => (i - swatchCenter) * 6,
        scale: 1,
        opacity: 1,
        duration: 0.72,
        stagger: 0.12,
        ease: 'back.out(1.3)',
        immediateRender: false,
      },
      'styleCards',
    )

  // Phase 11 (10.50 - 22.50): each style takes the spotlight in turn and shows a new preset every second.
  const swatchEls = q('.ci-swatch') as HTMLElement[]
  const faceEls = q('.ci-swatch-face') as HTMLElement[]
  styleCards.value.forEach((_, index) => {
    const at = SHOW_START + index * slotSeconds.value
    tl.to(swatchEls, {
      y: (i: number) => (i === index ? -18 : 0),
      scale: (i: number) => (i === index ? 1.14 : 0.9),
      opacity: (i: number) => (i === index ? 1 : 0.45),
      duration: 0.35,
      ease: 'power3.out',
    }, at)
  })
  cardEvents.value.forEach((events, index) => {
    const face = faceEls[index]
    if (!face) return
    for (const event of events) {
      tl.fromTo(face, { scale: 1.07 }, { scale: 1, duration: 0.45, ease: 'power2.out', immediateRender: false }, event.at)
    }
  })

  // Phase 12 (22.50 - 24.50): chorus — every card changes colour together, then returns to the user's colour.
  tl.to(swatchEls, { y: 0, scale: 1, opacity: 1, duration: 0.35, ease: 'power3.out' }, CHORUS_STEPS[0])

  // Phase 13 (24.60 - 25.05): the active style rises with its ring and halo.
  tl.to(
    swatchEls,
    {
      y: (i: number) => (styleCards.value[i]?.highlighted ? -24 : 0),
      scale: (i: number) => (styleCards.value[i]?.highlighted ? 1.12 : 0.94),
      opacity: (i: number) => (styleCards.value[i]?.highlighted ? 1 : 0.7),
      duration: 0.45,
      ease: 'power3.out',
    },
    HIGHLIGHT,
  )
    .to('.ci-swatch.is-highlighted .ci-swatch-ring', { opacity: 1, duration: 0.45, ease: 'power3.out' }, HIGHLIGHT)
    .fromTo(
      '.ci-swatch.is-highlighted .ci-swatch-halo',
      { opacity: 0, scale: 0.85 },
      { opacity: 0.6, scale: 1.05, duration: 0.5, ease: 'power3.out', immediateRender: false },
      HIGHLIGHT,
    )

  // Phase 14 (25.40 - 25.95): style cards sweep upward out of frame.
  tl.to(
    swatchEls,
    {
      y: -80,
      opacity: 0,
      duration: 0.4,
      stagger: 0.05,
      ease: 'power2.in',
    },
    CARDS_EXIT,
  )

  // Phase 15 (25.90 - 29.30): feature cards slide in, then their colours change every second.
  tl.addLabel('features', FEATURES)
    .fromTo(
      '.ci-card',
      { x: -40, opacity: 0 },
      { x: 0, opacity: 1, duration: 0.55, stagger: 0.18, ease: 'power3.out', immediateRender: false },
      'features',
    )
    .fromTo(
      '.ci-card-swatch',
      { scale: 0 },
      { scale: 1, duration: 0.55, stagger: 0.18, ease: 'back.out(3)', immediateRender: false },
      FEATURES + 0.15,
    )
    .fromTo(
      '.ci-card-accent',
      { scaleY: 0 },
      { scaleY: 1, duration: 0.55, stagger: 0.18, ease: 'power3.out', immediateRender: false },
      FEATURES + 0.05,
    )
  for (const at of FEATURE_STEPS) {
    tl.fromTo('.ci-card-swatch', { scale: 1.25 }, { scale: 1, duration: 0.45, ease: 'power2.out', immediateRender: false }, at)
  }

  // Phase 16 (27.20 - 28.30 + burst + sheen loop): CTA lands, bursts 16 spectrum particles, then loops sheen.
  tl.addLabel('cta', CTA)
    .fromTo(
      '.ci-cta',
      { y: 20, opacity: 0, scale: 0.9 },
      { y: 0, opacity: 1, scale: 1, duration: 0.55, ease: 'back.out(2)', immediateRender: false },
      'cta',
    )

  particleEls.forEach((el, index) => {
    const angle = (index / PARTICLE_COUNT) * Math.PI * 2 + (index % 2 === 0 ? 0.08 : -0.06)
    const dist = CTA_BURST_DIST[index] ?? 90
    tl.set(el, { backgroundColor: burstColorAt(index) }, CTA_BURST)
    tl.fromTo(
      el,
      { x: ctaCenter.x, y: ctaCenter.y, scale: 1, opacity: 1 },
      {
        x: ctaCenter.x + Math.cos(angle) * dist,
        y: ctaCenter.y + Math.sin(angle) * dist,
        scale: 0.35,
        opacity: 0,
        duration: 0.8,
        ease: 'expo.out',
        immediateRender: false,
      },
      CTA_BURST,
    )
  })
  tl.call(startCtaSheenLoop, undefined, CTA_SHEEN)

  // Phase 17 (28.80 - 30.00): credit enters, the final stage becomes interactive and the timeline ends at 30 s.
  tl.addLabel('credit', CREDIT)
    .fromTo(
      '.ci-credit',
      { y: 8, opacity: 0 },
      { y: 0, opacity: 1, duration: 0.5, ease: 'power3.out', immediateRender: false },
      'credit',
    )
    .call(() => {
      if (!finished) finalStageInteractive.value = true
    }, undefined, INTERACTIVE)
    .set({}, {}, TIMELINE_END)

  return tl
}

onMounted(() => {
  window.addEventListener('keydown', onKeyDown, true)
  document.addEventListener('focusin', onFocusIn, true)
  skipBtnRef.value?.focus({ preventScroll: true })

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
    aria-label="Novedades: Colorful"
    @click="finish"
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

    <p class="ci-kicker" aria-hidden="true">Novedades · Openfy {{ release.version }}</p>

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

    <div class="ci-swatches" aria-hidden="true">
      <div
        v-for="card in styleCards"
        :key="card.id"
        class="ci-swatch"
        :class="[`ci-swatch--${card.id}`, { 'is-highlighted': card.highlighted }]"
        :style="{
          '--ci-sw-accent': card.accent,
          '--ci-sw-bg': card.bg,
          '--ci-sw-text': card.text,
          '--ci-sw-border': card.border,
        }"
      >
        <span class="ci-swatch-halo" aria-hidden="true" />
        <div class="ci-swatch-face">
          <span class="ci-swatch-ring" aria-hidden="true" />
          <span class="ci-swatch-color">{{ card.label }}</span>
          <span class="ci-swatch-name">{{ card.name }}</span>
        </div>
      </div>
    </div>

    <div class="ci-final" :class="{ 'is-interactive': finalStageInteractive }">
      <ul class="ci-cards" aria-label="Novedades de Colorful">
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
        <span class="ci-cta-label">Explorar Colorful</span>
        <span class="ci-cta-sheen" aria-hidden="true" />
      </button>

      <p class="ci-credit">Colorful nació de una idea de mile.rodrizz</p>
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

    <button
      ref="skipBtnRef"
      type="button"
      class="ci-skip"
      @click.stop="finish"
    >
      Saltar
    </button>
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
  background: radial-gradient(
    circle,
    rgba(255, 255, 255, 1) 0%,
    rgba(255, 255, 255, 0.72) 38%,
    transparent 72%
  );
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
  background: linear-gradient(
    110deg,
    transparent 34%,
    rgba(255, 255, 255, 0.85) 50%,
    transparent 66%
  );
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

.ci-swatches {
  position: absolute;
  z-index: 2;
  display: flex;
  align-items: center;
  justify-content: center;
  gap: clamp(10px, 3vw, 22px);
  max-width: calc(100vw - 24px);
  padding: 0 12px;
  perspective: 900px;
  pointer-events: none;
}

.ci-swatch {
  position: relative;
  width: min(27vw, 168px);
  aspect-ratio: 3 / 4;
  backface-visibility: hidden;
  opacity: 0;
}

.ci-swatch-halo {
  position: absolute;
  inset: -24px;
  z-index: 0;
  border-radius: 36px;
  background: radial-gradient(circle, var(--ci-sw-accent) 0%, transparent 68%);
  opacity: 0;
  pointer-events: none;
}

.ci-swatch-face {
  position: relative;
  z-index: 1;
  width: 100%;
  height: 100%;
  border-radius: 22px;
  padding: clamp(10px, 2.5vw, 18px);
  display: flex;
  flex-direction: column;
  justify-content: flex-end;
  background: linear-gradient(155deg, var(--ci-sw-accent) 0%, var(--ci-sw-bg) 72%);
  color: var(--ci-sw-text);
  border: 1px solid var(--ci-sw-border);
  box-shadow: 0 20px 50px rgba(0, 0, 0, 0.45);
}

.ci-swatch--clay .ci-swatch-face {
  border-radius: 26px;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.2),
    inset 0 -3px 8px rgba(0, 0, 0, 0.35),
    0 18px 42px rgba(0, 0, 0, 0.45);
}

.ci-swatch--minimal .ci-swatch-face {
  border-radius: 14px;
  background: linear-gradient(160deg, color-mix(in srgb, var(--ci-sw-accent) 42%, var(--ci-sw-bg)) 0%, var(--ci-sw-bg) 78%);
  box-shadow: none;
}

.ci-swatch-ring {
  position: absolute;
  inset: -1px;
  border-radius: inherit;
  border: 2px solid var(--ci-sw-accent);
  opacity: 0;
  pointer-events: none;
}

.ci-swatch-color {
  font-size: clamp(0.6875rem, 1.8vw, 0.8125rem);
  font-weight: 500;
  letter-spacing: 0.04em;
  opacity: 0.8;
}

.ci-swatch-name {
  font-size: clamp(0.875rem, 2.4vw, 1.125rem);
  font-weight: 600;
  line-height: 1.2;
}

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
  background: linear-gradient(
    90deg,
    transparent 0%,
    rgba(255, 255, 255, 0.58) 50%,
    transparent 100%
  );
  opacity: 0;
  pointer-events: none;
}

.ci-cta:hover {
  filter: brightness(1.06);
}

.ci-cta:focus-visible {
  outline: 2px solid var(--ci-ink);
  outline-offset: 3px;
}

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

.ci-skip {
  position: fixed;
  top: max(16px, calc(env(safe-area-inset-top, 0px) + 12px));
  right: max(16px, calc(env(safe-area-inset-right, 0px) + 12px));
  z-index: 10;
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

.ci-skip:hover {
  background: var(--ci-skip-bg-hover);
}

.ci-skip:focus-visible {
  outline: 2px solid var(--ci-ink);
  outline-offset: 3px;
}

.ci-stage.is-animating .ci-spark,
.ci-stage.is-animating .ci-ring,
.ci-stage.is-animating .ci-logo-halo,
.ci-stage.is-animating .ci-orbit-ring,
.ci-stage.is-animating .ci-particle,
.ci-stage.is-animating .ci-blob,
.ci-stage.is-animating .ci-logo,
.ci-stage.is-animating .ci-kicker,
.ci-stage.is-animating .ci-letter,
.ci-stage.is-animating .ci-letter-base,
.ci-stage.is-animating .ci-letter-paint,
.ci-stage.is-animating .ci-wipe-stripe,
.ci-stage.is-animating .ci-swatch,
.ci-stage.is-animating .ci-swatch-halo,
.ci-stage.is-animating .ci-swatch-ring,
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

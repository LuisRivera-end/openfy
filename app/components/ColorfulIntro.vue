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
const finalStageInteractive = ref(initialReduced)

const BLOB_X = [-25, 25, -20, 20] as const
const BLOB_Y = [-20, -15, 20, 18] as const

const spectrum = PALETTE_PRESETS.map(preset => preset.seed)
const blobs = [spectrum[9]!, spectrum[6]!, spectrum[2]!, spectrum[0]!]
const wipeColors = [spectrum[9]!, spectrum[6]!, spectrum[3]!, spectrum[0]!]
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

const styleCards = computed(() => {
  const highlightedId = isColorTheme(appearance.theme) ? appearance.theme : 'glass'
  return THEMES.filter(theme => isColorTheme(theme.id)).map((theme) => {
    const { tokens } = themePalette(theme.id, 'dark', 'web', appearance.themeColors)
    return {
      id: theme.id,
      name: t(`settings.personalization.themes.${theme.id}.name`),
      highlighted: theme.id === highlightedId,
      accent: tokens.accent,
      bg: tokens.bg,
      text: tokens.text,
      border: tokens.glassBorder || tokens.line,
    }
  })
})

const newItems = computed(() =>
  props.release.items
    .filter(item => item.type === 'new')
    .slice(0, 3)
    .map((item, index) => ({
      text: item.text,
      color: spectrum[(index * 4 + 1) % spectrum.length]!,
    })),
)

let ctx: gsap.Context | null = null
let activeTimeline: gsap.core.Timeline | null = null
let finished = false

function finish() {
  if (finished) return
  finished = true
  animating.value = false
  activeTimeline?.kill()
  activeTimeline = null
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
  animating.value = false
  finalStageInteractive.value = true
  gsap.set('.ci-blob', {
    opacity: 0.48,
    x: (i: number) => `${BLOB_X[i] ?? 0}vw`,
    y: (i: number) => `${BLOB_Y[i] ?? 0}vh`,
  })
  gsap.set(['.ci-logo', '.ci-kicker', '.ci-title', '.ci-swatch'], { opacity: 0 })
  gsap.set('.ci-wipe-stripe', { scaleY: 0, transformOrigin: 'top' })
  gsap.set('.ci-card', { x: 0, opacity: 1 })
  gsap.set('.ci-cta', { y: 0, opacity: 1, scale: 1 })
  gsap.set('.ci-credit', { y: 0, opacity: 1 })
}

function buildTimeline() {
  animating.value = true
  finalStageInteractive.value = false
  gsap.set('.ci-blob', { opacity: 0, x: 0, y: 0 })
  gsap.set('.ci-logo', { scale: 0, rotate: -120, y: 0, opacity: 1 })
  gsap.set('.ci-kicker', { opacity: 0, y: 10 })
  gsap.set('.ci-title', { opacity: 1 })
  gsap.set('.ci-letter', { opacity: 0 })
  gsap.set('.ci-letter-base', { opacity: 1 })
  gsap.set('.ci-letter-paint', { opacity: 0 })
  gsap.set('.ci-wipe-stripe', { scaleY: 0, transformOrigin: 'bottom' })
  gsap.set('.ci-swatch', { opacity: 0 })
  gsap.set('.ci-card', { opacity: 0 })
  gsap.set('.ci-cta', { opacity: 0 })
  gsap.set('.ci-credit', { opacity: 0 })

  const swatchCenter = (styleCards.value.length - 1) / 2
  const tl = gsap.timeline({
    defaults: { ease: 'power3.out' },
    onComplete: () => {
      animating.value = false
    },
  })

  // 1. Logo spins in with a bounce while blurred colour blobs drift.
  tl.to('.ci-logo', { scale: 1, rotate: 0, duration: 0.9, ease: 'back.out(1.8)' })
    .to('.ci-blob', {
      opacity: 0.55,
      duration: 1.4,
      x: (i: number) => `${BLOB_X[i] ?? 0}vw`,
      y: (i: number) => `${BLOB_Y[i] ?? 0}vh`,
      stagger: 0.1,
    }, '<')
    .to('.ci-logo', { scale: 0.4, y: '-28vh', duration: 0.7, ease: 'power2.inOut' }, '+=0.3')

    // 2. Title letters enter, then crossfade opacity to each preset seed colour.
    .fromTo('.ci-letter', { y: 80, opacity: 0, rotateX: -90 }, {
      y: 0,
      opacity: 1,
      rotateX: 0,
      duration: 0.7,
      stagger: 0.05,
    }, '-=0.3')
    .fromTo('.ci-kicker', { opacity: 0, y: 10 }, { opacity: 0.85, y: 0, duration: 0.5 }, '-=0.4')
    .to('.ci-letter-paint', { opacity: 1, duration: 0.6, stagger: 0.04 }, '+=0.2')
    .to('.ci-letter-base', { opacity: 0, duration: 0.6, stagger: 0.04 }, '<')

    // 3. Four-stripe colour wipe (scaleY bottom then top).
    .to('.ci-wipe-stripe', { scaleY: 1, duration: 0.5, stagger: 0.07, ease: 'power2.in' }, '+=0.5')
    .set(['.ci-title', '.ci-kicker', '.ci-logo'], { opacity: 0 })
    .to('.ci-wipe-stripe', { scaleY: 0, transformOrigin: 'top', duration: 0.5, stagger: 0.07, ease: 'power2.out' })

    // 4. Coloured style cards fan in, active style (or Glass) stands out, then exit.
    .fromTo('.ci-swatch', {
      y: 120,
      opacity: 0,
      rotate: (i: number) => (i - swatchCenter) * 8,
    }, {
      y: 0,
      opacity: 1,
      rotate: (i: number) => (i - swatchCenter) * 4,
      duration: 0.7,
      stagger: 0.1,
      ease: 'back.out(1.4)',
    }, '-=0.3')
    .to('.ci-swatch', {
      scale: (i: number) => (styleCards.value[i]?.highlighted ? 1.12 : 0.92),
      duration: 0.4,
      stagger: 0,
    }, '+=0.6')
    .to('.ci-swatch', {
      y: -60,
      opacity: 0,
      duration: 0.5,
      stagger: 0.06,
      ease: 'power2.in',
    }, '+=0.5')

    // 5. New-item cards enter with a stagger, then CTA and credit appear.
    .call(() => { finalStageInteractive.value = true })
    .fromTo('.ci-card', { x: -40, opacity: 0 }, { x: 0, opacity: 1, duration: 0.6, stagger: 0.15 })
    .fromTo('.ci-cta', { y: 20, opacity: 0, scale: 0.9 }, {
      y: 0,
      opacity: 1,
      scale: 1,
      duration: 0.5,
      ease: 'back.out(2)',
    }, '-=0.2')
    .fromTo('.ci-credit', { y: 8, opacity: 0 }, { y: 0, opacity: 1, duration: 0.5 }, '-=0.1')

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
      },
      rootEl.value,
    )
  }, rootEl.value)
})

onUnmounted(() => {
  window.removeEventListener('keydown', onKeyDown, true)
  document.removeEventListener('focusin', onFocusIn, true)
  activeTimeline?.kill()
  activeTimeline = null
  ctx?.revert()
  ctx = null
})
</script>

<template>
  <div
    ref="rootEl"
    class="ci-stage"
    :class="{ 'is-animating': animating }"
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
        <span class="ci-swatch-name">{{ card.name }}</span>
      </div>
    </div>

    <div class="ci-final" :class="{ 'is-interactive': finalStageInteractive }">
      <ul class="ci-cards" aria-label="Novedades de Colorful">
        <li v-for="(item, index) in newItems" :key="index" class="ci-card">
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
        Explorar Colorful
      </button>

      <p class="ci-credit">Colorful nació de una idea de mile.rodrizz</p>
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

.ci-logo {
  position: absolute;
  width: 96px;
  height: 96px;
  display: grid;
  place-items: center;
  border-radius: 26px;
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

.ci-letter-paint {
  position: absolute;
  inset: 0;
  display: inline-block;
  opacity: 0;
}

.ci-swatches {
  position: absolute;
  display: flex;
  align-items: center;
  justify-content: center;
  gap: clamp(10px, 3vw, 22px);
  max-width: calc(100vw - 24px);
  padding: 0 12px;
  pointer-events: none;
}

.ci-swatch {
  width: min(27vw, 168px);
  aspect-ratio: 3 / 4;
  border-radius: 22px;
  padding: clamp(10px, 2.5vw, 18px);
  display: flex;
  flex-direction: column;
  justify-content: flex-end;
  background: linear-gradient(155deg, var(--ci-sw-accent) 0%, var(--ci-sw-bg) 72%);
  color: var(--ci-sw-text);
  border: 1px solid var(--ci-sw-border);
  box-shadow: 0 20px 50px rgba(0, 0, 0, 0.45);
  opacity: 0;
}

.ci-swatch--clay {
  border-radius: 26px;
  box-shadow:
    inset 0 1px 0 rgba(255, 255, 255, 0.2),
    inset 0 -3px 8px rgba(0, 0, 0, 0.35),
    0 18px 42px rgba(0, 0, 0, 0.45);
}

.ci-swatch--minimal {
  border-radius: 14px;
  background: linear-gradient(160deg, color-mix(in srgb, var(--ci-sw-accent) 42%, var(--ci-sw-bg)) 0%, var(--ci-sw-bg) 78%);
  box-shadow: none;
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
  display: flex;
  align-items: flex-start;
  gap: 14px;
  padding: 15px 16px;
  border-radius: 18px;
  background: var(--ci-surface);
  border: 1px solid var(--ci-border);
  backdrop-filter: blur(18px);
  opacity: 0;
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

.ci-wipe {
  position: absolute;
  inset: 0;
  z-index: 4;
  display: flex;
  pointer-events: none;
}

.ci-wipe-stripe {
  flex: 1;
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

.ci-stage.is-animating .ci-blob,
.ci-stage.is-animating .ci-logo,
.ci-stage.is-animating .ci-kicker,
.ci-stage.is-animating .ci-letter,
.ci-stage.is-animating .ci-letter-base,
.ci-stage.is-animating .ci-letter-paint,
.ci-stage.is-animating .ci-wipe-stripe,
.ci-stage.is-animating .ci-swatch,
.ci-stage.is-animating .ci-card,
.ci-stage.is-animating .ci-cta,
.ci-stage.is-animating .ci-credit {
  will-change: transform, opacity;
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

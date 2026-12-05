<script setup lang="ts">
import { Info, Play } from '@lucide/vue'
import type { PaletteStyle } from '../../shared/types/theme'
import { normalizeSeed } from '../../shared/utils/palette'

const props = defineProps<{
  styleId: PaletteStyle
  seed: string
  adjusted: boolean
}>()

const emit = defineEmits<{
  select: [hex: string]
}>()

const { t } = useI18n()
const appearance = useAppearanceStore()

function hexToHsv(hex: string): { h: number; s: number; v: number } {
  const clean = normalizeSeed(hex)?.slice(1) ?? 'B5A6D6'
  const r = parseInt(clean.slice(0, 2), 16) / 255
  const g = parseInt(clean.slice(2, 4), 16) / 255
  const b = parseInt(clean.slice(4, 6), 16) / 255
  const max = Math.max(r, g, b)
  const min = Math.min(r, g, b)
  const d = max - min
  let h = 0
  if (d > 1e-6) {
    if (max === r) h = 60 * (((g - b) / d) % 6)
    else if (max === g) h = 60 * ((b - r) / d + 2)
    else h = 60 * ((r - g) / d + 4)
  }
  if (h < 0) h += 360
  const s = max <= 1e-6 ? 0 : (d / max) * 100
  const v = max * 100
  return { h, s, v }
}

function hsvToHex(h: number, s: number, v: number): string {
  const hue = ((h % 360) + 360) % 360
  const sat = Math.max(0, Math.min(100, s)) / 100
  const val = Math.max(0, Math.min(100, v)) / 100
  const c = val * sat
  const x = c * (1 - Math.abs(((hue / 60) % 2) - 1))
  const m = val - c
  let r1 = 0
  let g1 = 0
  let b1 = 0
  if (hue < 60) [r1, g1, b1] = [c, x, 0]
  else if (hue < 120) [r1, g1, b1] = [x, c, 0]
  else if (hue < 180) [r1, g1, b1] = [0, c, x]
  else if (hue < 240) [r1, g1, b1] = [0, x, c]
  else if (hue < 300) [r1, g1, b1] = [x, 0, c]
  else [r1, g1, b1] = [c, 0, x]
  const toByte = (n: number) => Math.max(0, Math.min(255, Math.round((n + m) * 255))).toString(16).toUpperCase().padStart(2, '0')
  return `#${toByte(r1)}${toByte(g1)}${toByte(b1)}`
}

const initial = hexToHsv(props.seed)
const hue = ref(initial.h)
const sat = ref(initial.s)
const val = ref(initial.v)
const hexDraft = ref(props.seed.replace(/^#/, '').toUpperCase())
const hexError = ref('')
const dragging = ref(false)
const toneWellRef = ref<HTMLElement>()

const hexInputId = 'custom-color-hex'
const hexErrorId = 'custom-color-hex-error'

const styleName = computed(() => t(`settings.personalization.themes.${props.styleId}.name`))
const pureHueCss = computed(() => `hsl(${Math.round(hue.value)} 100% 50%)`)
const currentSeed = computed(() => normalizeSeed(props.seed) ?? '#B5A6D6')
const reticleStyle = computed(() => ({
  left: `${Math.max(0, Math.min(100, sat.value))}%`,
  top: `${Math.max(0, Math.min(100, 100 - val.value))}%`,
  backgroundColor: currentSeed.value,
}))
const hueThumbStyle = computed(() => ({
  left: `${(Math.max(0, Math.min(360, hue.value)) / 360) * 100}%`,
  backgroundColor: pureHueCss.value,
}))

watch(() => props.seed, (next) => {
  const normalized = normalizeSeed(next)
  if (!normalized) return
  if (hsvToHex(hue.value, sat.value, val.value) !== normalized) {
    const parsed = hexToHsv(normalized)
    hue.value = parsed.h
    sat.value = parsed.s
    val.value = parsed.v
  }
  hexDraft.value = normalized.slice(1)
  hexError.value = ''
})

function commitHsv() {
  const hex = hsvToHex(hue.value, sat.value, val.value)
  hexDraft.value = hex.slice(1)
  hexError.value = ''
  emit('select', hex)
}

function updateToneFromPointer(event: PointerEvent) {
  const el = toneWellRef.value
  if (!el) return
  const rect = el.getBoundingClientRect()
  if (rect.width <= 0 || rect.height <= 0) return
  const x = Math.max(0, Math.min(1, (event.clientX - rect.left) / rect.width))
  const y = Math.max(0, Math.min(1, (event.clientY - rect.top) / rect.height))
  sat.value = x * 100
  val.value = (1 - y) * 100
  commitHsv()
}

function onTonePointerDown(event: PointerEvent) {
  dragging.value = true
  toneWellRef.value?.setPointerCapture?.(event.pointerId)
  toneWellRef.value?.focus()
  updateToneFromPointer(event)
}

function onTonePointerMove(event: PointerEvent) {
  if (!dragging.value) return
  updateToneFromPointer(event)
}

function onTonePointerUp(event: PointerEvent) {
  if (!dragging.value) return
  dragging.value = false
  toneWellRef.value?.releasePointerCapture?.(event.pointerId)
}

function onToneKey(event: KeyboardEvent) {
  const step = event.shiftKey ? 10 : 2
  let handled = true
  if (event.key === 'ArrowRight') sat.value = Math.min(100, sat.value + step)
  else if (event.key === 'ArrowLeft') sat.value = Math.max(0, sat.value - step)
  else if (event.key === 'ArrowUp') val.value = Math.min(100, val.value + step)
  else if (event.key === 'ArrowDown') val.value = Math.max(0, val.value - step)
  else if (event.key === 'Home') sat.value = 0
  else if (event.key === 'End') sat.value = 100
  else if (event.key === 'PageUp') val.value = 100
  else if (event.key === 'PageDown') val.value = 0
  else handled = false

  if (!handled) return
  event.preventDefault()
  commitHsv()
}

function onHueInput(event: Event) {
  const input = event.target as HTMLInputElement
  hue.value = Number(input.value)
  commitHsv()
}

function applyHex() {
  const normalized = normalizeSeed(hexDraft.value)
  if (!normalized) {
    hexError.value = t('settings.personalization.color.invalidHex')
    return
  }
  const parsed = hexToHsv(normalized)
  hue.value = parsed.h
  sat.value = parsed.s
  val.value = parsed.v
  hexDraft.value = normalized.slice(1)
  hexError.value = ''
  emit('select', normalized)
}
</script>

<template>
  <section class="custom-color-panel" :aria-label="t('settings.personalization.color.customTitle')">
    <div class="custom-picker-controls">
      <div class="custom-picker-head">
        <h4 class="custom-picker-title">{{ t('settings.personalization.color.customTitle') }}</h4>
        <span class="custom-seed-badge">
          <span class="custom-seed-dot" :style="{ backgroundColor: currentSeed }" aria-hidden="true"></span>
          <span class="custom-tabular">{{ currentSeed }}</span>
        </span>
      </div>

      <div
        ref="toneWellRef"
        class="custom-tone-well"
        role="slider"
        tabindex="0"
        :aria-label="t('settings.personalization.color.tone')"
        aria-valuemin="0"
        aria-valuemax="100"
        :aria-valuenow="Math.round(sat)"
        :aria-valuetext="`${currentSeed}, ${Math.round(sat)}%, ${Math.round(val)}%`"
        :style="{ backgroundColor: pureHueCss }"
        @pointerdown="onTonePointerDown"
        @pointermove="onTonePointerMove"
        @pointerup="onTonePointerUp"
        @pointercancel="onTonePointerUp"
        @keydown="onToneKey"
      >
        <span class="custom-tone-reticle" :style="reticleStyle" aria-hidden="true"></span>
      </div>

      <div class="custom-hue-wrap">
        <div class="custom-hue-label">
          <label for="custom-color-hue">{{ t('settings.personalization.color.hue') }}</label>
          <span class="custom-tabular">{{ Math.round(hue) }}°</span>
        </div>
        <div class="custom-hue-track">
          <div class="custom-hue-bar" aria-hidden="true"></div>
          <span class="custom-hue-thumb" :style="hueThumbStyle" aria-hidden="true"></span>
          <input
            id="custom-color-hue"
            class="custom-hue-input"
            type="range"
            min="0"
            max="360"
            step="1"
            :value="Math.round(hue)"
            :aria-label="t('settings.personalization.color.hue')"
            :aria-valuetext="`${Math.round(hue)}°`"
            @input="onHueInput"
          >
        </div>
      </div>

      <form class="custom-hex-form" novalidate @submit.prevent="applyHex">
        <label :for="hexInputId" class="sr-only">{{ t('settings.personalization.color.hex') }}</label>
        <div class="custom-hex-wrap" :class="{ 'is-invalid': Boolean(hexError) }">
          <span class="custom-hex-prefix" aria-hidden="true">#</span>
          <input
            :id="hexInputId"
            v-model="hexDraft"
            type="text"
            class="custom-hex-input custom-tabular"
            inputmode="text"
            autocomplete="off"
            autocapitalize="characters"
            spellcheck="false"
            maxlength="7"
            :aria-label="t('settings.personalization.color.hex')"
            :aria-invalid="Boolean(hexError)"
            :aria-describedby="hexError ? hexErrorId : undefined"
            @input="hexError = ''"
          >
        </div>
        <button type="submit" class="button primary custom-hex-apply">
          {{ t('settings.personalization.color.apply') }}
        </button>
      </form>

      <p v-if="hexError" :id="hexErrorId" class="custom-hex-error" role="alert">{{ hexError }}</p>

      <div class="custom-adjusted-region" aria-live="polite">
        <div v-if="adjusted" class="custom-adjusted-notice">
          <Info :size="16" aria-hidden="true" />
          <span>{{ t('settings.personalization.color.adjusted') }}</span>
        </div>
      </div>
    </div>

    <div class="custom-preview-col">
      <span class="custom-preview-label">{{ t('settings.personalization.color.preview', { style: styleName }) }}</span>
      <div class="custom-live-preview" aria-hidden="true">
        <div class="custom-preview-top">
          <span class="custom-preview-brand">
            <img :src="appearance.logoUrl" alt="" width="22" height="22">
            <span>openfy</span>
          </span>
          <span class="custom-preview-chip custom-tabular">{{ currentSeed }}</span>
        </div>

        <div class="custom-preview-card">
          <span class="custom-preview-art"></span>
          <span class="custom-preview-meta">
            <span class="custom-preview-title">{{ styleName }}</span>
            <span class="custom-preview-sub custom-tabular">{{ appearance.palette.tokens.accent }}</span>
          </span>
          <span class="custom-preview-play"><Play :size="14" /></span>
        </div>

        <div class="custom-preview-bar"><span class="custom-preview-bar-fill"></span></div>
      </div>
    </div>
  </section>
</template>

<style scoped>
.custom-color-panel {
  display: grid;
  grid-template-columns: minmax(0, 1.15fr) minmax(0, 0.85fr);
  gap: 18px 20px;
  align-items: start;
  padding: 16px;
  border-radius: 14px;
  background-color: var(--surface);
  border: 1px solid var(--line);
}

@media (max-width: 720px) {
  .custom-color-panel {
    grid-template-columns: 1fr;
    gap: 16px;
    padding: 14px;
  }
}

.custom-picker-controls {
  display: flex;
  flex-direction: column;
  gap: 12px;
  min-width: 0;
}

.custom-picker-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}

.custom-picker-title {
  margin: 0;
  font-size: 13px;
  font-weight: 600;
  color: var(--text-strong);
}

.custom-seed-badge {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  padding: 3px 9px 3px 5px;
  border-radius: 999px;
  background-color: var(--raised);
  border: 1px solid var(--line);
  font-size: 12px;
  font-weight: 600;
  color: var(--text);
}

.custom-seed-dot {
  width: 14px;
  height: 14px;
  border-radius: 999px;
  border: 1px solid color-mix(in srgb, var(--text) 22%, transparent);
  flex-shrink: 0;
}

.custom-tabular {
  font-variant-numeric: tabular-nums;
}

.custom-tone-well {
  position: relative;
  width: 100%;
  height: 156px;
  border-radius: 12px;
  overflow: hidden;
  border: 1px solid var(--line);
  background-image:
    linear-gradient(0deg, hsl(0 0% 0%) 0%, transparent 100%),
    linear-gradient(90deg, hsl(0 0% 100%) 0%, transparent 100%);
  cursor: crosshair;
  touch-action: none;
}

.custom-tone-well:focus-visible {
  outline: 2px solid var(--focus);
  outline-offset: 2px;
}

.custom-tone-reticle {
  position: absolute;
  width: 22px;
  height: 22px;
  border-radius: 999px;
  transform: translate(-50%, -50%);
  border: 2.5px solid var(--bg);
  outline: 1.5px solid var(--text-strong);
  pointer-events: none;
}

.custom-hue-wrap {
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.custom-hue-label {
  display: flex;
  justify-content: space-between;
  align-items: baseline;
  font-size: 12px;
  font-weight: 600;
  color: var(--text-muted);
}

.custom-hue-track {
  position: relative;
  height: 44px;
  display: flex;
  align-items: center;
}

.custom-hue-bar {
  width: 100%;
  height: 14px;
  border-radius: 999px;
  background: linear-gradient(
    90deg,
    hsl(0 100% 55%) 0%,
    hsl(60 100% 50%) 17%,
    hsl(120 85% 50%) 33%,
    hsl(180 90% 50%) 50%,
    hsl(240 100% 62%) 67%,
    hsl(300 100% 58%) 83%,
    hsl(360 100% 55%) 100%
  );
  border: 1px solid var(--line);
}

.custom-hue-thumb {
  position: absolute;
  top: 50%;
  width: 22px;
  height: 22px;
  border-radius: 999px;
  transform: translate(-50%, -50%);
  border: 2.5px solid var(--bg);
  outline: 1.5px solid var(--text-strong);
  pointer-events: none;
}

.custom-hue-input {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  margin: 0;
  opacity: 0;
  cursor: pointer;
}

.custom-hue-track:has(.custom-hue-input:focus-visible) .custom-hue-bar {
  outline: 2px solid var(--focus);
  outline-offset: 4px;
}

.custom-hex-form {
  display: flex;
  align-items: center;
  gap: 8px;
}

.custom-hex-wrap {
  flex: 1 1 auto;
  min-width: 0;
  display: flex;
  align-items: center;
  gap: 6px;
  min-height: 44px;
  padding: 0 12px;
  border-radius: 10px;
  background-color: var(--raised);
  border: 1px solid var(--line);
}

.custom-hex-wrap:focus-within {
  outline: 2px solid var(--focus);
  outline-offset: 2px;
}

.custom-hex-wrap.is-invalid {
  border-color: var(--danger);
}

.custom-hex-prefix {
  font-size: 13px;
  font-weight: 600;
  color: var(--text-muted);
}

.custom-hex-input {
  width: 100%;
  min-width: 0;
  border: 0;
  background: transparent;
  color: var(--text-strong);
  font: inherit;
  font-size: 13px;
  font-weight: 600;
  letter-spacing: 0.04em;
  outline: none;
}

.custom-hex-apply {
  flex: 0 0 auto;
  min-height: 44px;
  padding: 0 18px;
}

.custom-hex-error {
  margin: -4px 0 0;
  font-size: 12px;
  color: var(--danger);
}

.custom-adjusted-region:empty {
  display: none;
}

.custom-adjusted-notice {
  display: flex;
  align-items: center;
  gap: 9px;
  padding: 9px 12px;
  border-radius: 10px;
  background-color: var(--raised);
  border: 1px solid var(--line);
  color: var(--text);
  font-size: 12px;
  line-height: 1.4;
}

.custom-adjusted-notice svg {
  color: var(--accent);
  flex-shrink: 0;
}

.custom-preview-col {
  display: flex;
  flex-direction: column;
  gap: 8px;
  min-width: 0;
}

.custom-preview-label {
  font-size: 12px;
  font-weight: 600;
  color: var(--text-muted);
}

.custom-live-preview {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 12px;
  border-radius: 12px;
  background-color: var(--bg);
  border: 1px solid var(--line);
}

.custom-preview-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.custom-preview-brand {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  font-size: 13px;
  font-weight: 600;
  color: var(--text-strong);
}

.custom-preview-brand img {
  width: 22px;
  height: 22px;
  border-radius: 6px;
}

.custom-preview-chip {
  padding: 3px 8px;
  border-radius: 999px;
  background-color: var(--chip-selected, var(--accent));
  color: var(--on-chip-selected, var(--on-accent));
  font-size: 11px;
  font-weight: 600;
}

.custom-preview-card {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 10px;
  border-radius: 10px;
  background-color: var(--surface);
  border: 1px solid var(--line);
}

.custom-preview-art {
  width: 36px;
  height: 36px;
  border-radius: 8px;
  flex-shrink: 0;
  background: linear-gradient(135deg, var(--accent), var(--accent-soft, var(--raised)));
}

.custom-preview-meta {
  flex: 1 1 auto;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 2px;
}

.custom-preview-title {
  font-size: 13px;
  font-weight: 600;
  color: var(--text-strong);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.custom-preview-sub {
  font-size: 11px;
  color: var(--text-muted);
}

.custom-preview-play {
  width: 34px;
  height: 34px;
  border-radius: 999px;
  background-color: var(--accent);
  color: var(--on-accent);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}

.custom-preview-bar {
  height: 6px;
  border-radius: 999px;
  background-color: var(--raised);
  overflow: hidden;
}

.custom-preview-bar-fill {
  display: block;
  width: 58%;
  height: 100%;
  border-radius: 999px;
  background-color: var(--accent);
}
</style>

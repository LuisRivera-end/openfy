<script setup lang="ts">
import { Check, Plus } from '@lucide/vue'
import type { ColorChoice, PaletteStyle, ThemeId } from '../../shared/types/theme'
import { PALETTE_PRESETS } from '../../shared/utils/palette'
import { isColorTheme, themePalette } from '../../shared/utils/themes'
import { colorChoiceFor, colorSeed, sameColorChoice } from '../../shared/utils/theme-colors'

type WebColorStyle = Exclude<ThemeId, 'classic'> & PaletteStyle

const { t, resolvedLocale } = useI18n()
const appearance = useAppearanceStore()

const activeStyle = computed<WebColorStyle | null>(() => isColorTheme(appearance.theme) ? appearance.theme : null)
const localeKey = computed<'en' | 'es'>(() => resolvedLocale.value.startsWith('en') ? 'en' : 'es')

const activeChoice = computed<ColorChoice | null>(() => {
  if (!activeStyle.value) return null
  return colorChoiceFor(appearance.themeColors, activeStyle.value)
})

const isCustomSelected = computed(() => Boolean(activeChoice.value && 'custom' in activeChoice.value))
const activeSeed = computed(() => activeChoice.value ? colorSeed(activeChoice.value) : '#B5A6D6')
const activeStyleName = computed(() => activeStyle.value ? t(`settings.personalization.themes.${activeStyle.value}.name`) : '')

const customOpen = ref(false)

watch(activeStyle, (style) => {
  if (!style) {
    customOpen.value = false
    return
  }
  const choice = colorChoiceFor(appearance.themeColors, style)
  if (!('custom' in choice)) customOpen.value = false
})

interface SwatchItem {
  id: string
  label: string
  accent: string
  onAccent: string
  selected: boolean
}

// The 12 real accents depend only on style, mode and locale, never on the current choice, so moving the custom
// picker does not recompute them (each one is a full palette transfer).
const presetAccents = computed(() => {
  const style = activeStyle.value
  if (!style) return []
  return PALETTE_PRESETS.map((preset) => {
    const tokens = themePalette(style, appearance.resolvedMode, 'web', { [style]: { preset: preset.id } }).tokens
    return { id: preset.id, label: preset.name[localeKey.value], accent: tokens.accent, onAccent: tokens.onAccent }
  })
})
const presetSwatches = computed<SwatchItem[]>(() => presetAccents.value.map(swatch => ({
  ...swatch,
  selected: sameColorChoice(activeChoice.value ?? undefined, { preset: swatch.id }),
})))

const activeColorSummary = computed(() => {
  if (!activeChoice.value) return ''
  if ('custom' in activeChoice.value) {
    return `${t('settings.personalization.color.custom')} (${activeSeed.value})`
  }
  const preset = PALETTE_PRESETS.find(item => item.id === (activeChoice.value as { preset: string }).preset)
  return preset ? preset.name[localeKey.value] : ''
})

const radios: HTMLButtonElement[] = []
function setRadio(element: unknown, index: number) {
  if (element instanceof HTMLButtonElement) radios[index] = element
}

function selectPreset(presetId: string) {
  if (!activeStyle.value) return
  appearance.setThemeColor(activeStyle.value, { preset: presetId })
  customOpen.value = false
}

function selectCustom() {
  if (!activeStyle.value) return
  if (!isCustomSelected.value) {
    appearance.setThemeColor(activeStyle.value, { custom: activeSeed.value })
  }
  customOpen.value = true
}

// Live apply, throttled: dragging the tone area or hue emits many colours per second, but the app recolours (palette
// transfer, CSS injection and the first-paint cache) at most every 120 ms, always ending on the last colour.
let pendingCustom: string | null = null
let customTimer: ReturnType<typeof setTimeout> | undefined
function flushCustom() {
  if (pendingCustom && activeStyle.value) appearance.setThemeColor(activeStyle.value, { custom: pendingCustom })
  pendingCustom = null
}
function onCustomSelect(hex: string) {
  if (!activeStyle.value) return
  pendingCustom = hex
  if (customTimer) return
  flushCustom()
  customTimer = setTimeout(() => { customTimer = undefined; flushCustom() }, 120)
}
onBeforeUnmount(() => { if (customTimer) clearTimeout(customTimer); flushCustom() })

function selectByIndex(index: number) {
  const preset = PALETTE_PRESETS[index]
  if (preset) selectPreset(preset.id)
  else selectCustom()
}

function onSwatchKey(event: KeyboardEvent, index: number) {
  const total = PALETTE_PRESETS.length + 1
  let next: number | null = null
  if (event.key === 'ArrowRight' || event.key === 'ArrowDown') next = (index + 1) % total
  else if (event.key === 'ArrowLeft' || event.key === 'ArrowUp') next = (index - 1 + total) % total
  else if (event.key === 'Home') next = 0
  else if (event.key === 'End') next = total - 1
  if (next === null) return
  event.preventDefault()
  selectByIndex(next)
  radios[next]?.focus()
}
</script>

<template>
  <div v-if="activeStyle" class="color-row-wrap">
    <div class="color-row">
      <div class="color-row-head">
        <h3 id="theme-color-title" class="color-row-title">{{ t('settings.personalization.color.title') }}</h3>
        <span class="color-row-active">{{ activeStyleName }}: <strong>{{ activeColorSummary }}</strong></span>
      </div>

      <div
        class="color-swatch-group"
        role="radiogroup"
        :aria-label="t('settings.personalization.color.groupLabel', { style: activeStyleName })"
      >
        <button
          v-for="(swatch, index) in presetSwatches"
          :key="swatch.id"
          :ref="element => setRadio(element, index)"
          type="button"
          class="color-swatch"
          :class="{ 'is-selected': swatch.selected }"
          role="radio"
          :aria-checked="swatch.selected"
          :aria-label="swatch.label"
          :tabindex="swatch.selected ? 0 : -1"
          :data-swatch="swatch.id"
          :style="{ '--swatch-fill': swatch.accent, '--swatch-ink': swatch.onAccent }"
          @click="selectPreset(swatch.id)"
          @keydown="onSwatchKey($event, index)"
        >
          <span class="color-swatch-disc" aria-hidden="true">
            <Check v-if="swatch.selected" :size="16" :stroke-width="2.6" />
          </span>
        </button>

        <button
          :ref="element => setRadio(element, PALETTE_PRESETS.length)"
          type="button"
          class="color-swatch is-custom"
          :class="{ 'is-selected': isCustomSelected }"
          role="radio"
          :aria-checked="isCustomSelected"
          :aria-label="t('settings.personalization.color.custom')"
          :aria-expanded="customOpen"
          :tabindex="isCustomSelected ? 0 : -1"
          data-swatch="custom"
          :style="isCustomSelected ? { '--swatch-fill': appearance.palette.tokens.accent, '--swatch-ink': appearance.palette.tokens.onAccent } : undefined"
          @click="selectCustom"
          @keydown="onSwatchKey($event, PALETTE_PRESETS.length)"
        >
          <span class="color-swatch-disc is-conic" aria-hidden="true">
            <span class="color-swatch-custom-inner">
              <Check v-if="isCustomSelected" :size="15" :stroke-width="2.6" />
              <Plus v-else :size="15" :stroke-width="2.2" />
            </span>
          </span>
        </button>
      </div>
    </div>

    <CustomColorPicker
      v-if="customOpen && isCustomSelected"
      :style-id="activeStyle"
      :seed="activeSeed"
      :adjusted="appearance.themeColorAdjusted"
      @select="onCustomSelect"
    />
  </div>
</template>

<style scoped>
.color-row-wrap {
  display: grid;
  gap: 14px;
}

.color-row {
  display: flex;
  flex-direction: column;
  gap: 12px;
  padding: 14px 16px;
  border-radius: 14px;
  background-color: var(--surface);
  border: 1px solid var(--line);
}

.color-row-head {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 8px 16px;
  flex-wrap: wrap;
}

.color-row-title {
  margin: 0;
  font-size: 13px;
  font-weight: 600;
  color: var(--text-strong);
}

.color-row-active {
  font-size: 12px;
  color: var(--text-muted);
}

.color-row-active strong {
  color: var(--text-strong);
  font-weight: 600;
}

.color-swatch-group {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
}

@media (max-width: 560px) {
  .color-row {
    padding: 12px;
  }

  .color-swatch-group {
    display: grid;
    grid-template-columns: repeat(5, minmax(44px, 1fr));
    justify-items: center;
    gap: 8px 4px;
  }
}

.color-swatch {
  position: relative;
  width: 44px;
  height: 44px;
  min-width: 44px;
  min-height: 44px;
  padding: 0;
  border: 0;
  border-radius: 999px;
  background: transparent;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  transition: transform 140ms ease-out;
}

.color-swatch-disc {
  width: 34px;
  height: 34px;
  border-radius: 999px;
  background-color: var(--swatch-fill);
  color: var(--swatch-ink);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  border: 1.5px solid color-mix(in srgb, var(--text) 20%, transparent);
  transition: transform 140ms ease-out, border-color 140ms ease-out;
}

@media (hover: hover) {
  .color-swatch:hover .color-swatch-disc {
    transform: translateY(-1px) scale(1.07);
    border-color: var(--text-strong);
  }

  .color-swatch:not([aria-checked="true"]):hover .color-swatch-disc {
    outline: 1.5px solid color-mix(in srgb, var(--text) 38%, transparent);
    outline-offset: 2px;
  }
}

.color-swatch[aria-checked="true"] .color-swatch-disc {
  border-color: transparent;
  outline: 2px solid var(--text-strong);
  outline-offset: 2px;
}

.color-swatch:focus-visible {
  outline: 2px solid var(--focus);
  outline-offset: 2px;
}

.color-swatch-disc.is-conic {
  background: conic-gradient(
    from 0deg,
    #e68a8c,
    #e6be78,
    #a2c98a,
    #7cc6c4,
    #8db4e6,
    #9ea3ee,
    #b5a6d6,
    #e6a6c8,
    #e68a8c
  );
  padding: 3px;
  border-color: transparent;
}

.color-swatch-custom-inner {
  width: 100%;
  height: 100%;
  border-radius: 999px;
  background-color: var(--surface);
  color: var(--text-strong);
  display: inline-flex;
  align-items: center;
  justify-content: center;
}

.color-swatch[aria-checked="true"] .color-swatch-disc.is-conic .color-swatch-custom-inner {
  background-color: var(--swatch-fill, var(--accent));
  color: var(--swatch-ink, var(--on-accent));
}

:global(:root.reduce-motion) .color-swatch,
:global(:root.reduce-motion) .color-swatch-disc {
  transition: none;
}

@media (prefers-reduced-motion: reduce) {
  .color-swatch,
  .color-swatch-disc {
    transition: none;
  }
}
</style>

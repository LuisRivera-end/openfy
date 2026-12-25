<script setup lang="ts">
import type { TransitionMode } from '../../shared/types/music'
import {
  DEFAULT_CROSSFADE_SECONDS,
  MAX_CROSSFADE_SECONDS,
  MIN_CROSSFADE_SECONDS,
} from '../../shared/utils/mix-analysis'

const effects = useAudioEffectsStore()
const { t } = useI18n()
const tr = (key: string, params?: Record<string, string | number>) => t(`settings.equalizer.transitions.${key}`, params)

const transitionsActive = computed(() => effects.transitionMode !== 'off')
const durationDisabled = computed(() => !transitionsActive.value || effects.smartDuration)
const durationReadout = computed(() =>
  effects.smartDuration && transitionsActive.value
    ? tr('autoReadout')
    : tr('crossfadeSeconds', { value: effects.crossfadeSeconds }),
)
const durationAriaText = computed(() =>
  transitionsActive.value ? durationReadout.value : `${durationReadout.value}, ${tr('off')}`,
)

const modeChoices = computed(() => [
  { value: 'off', label: tr('off') },
  { value: 'crossfade', label: tr('crossfade') },
  { value: 'automix', label: tr('automix') },
])

function durationKey(event: KeyboardEvent) {
  if (durationDisabled.value || event.altKey || event.ctrlKey || event.metaKey) return
  const seconds = effects.crossfadeSeconds
  const targets: Record<string, number> = {
    PageUp: seconds + 2,
    PageDown: seconds - 2,
    Home: MIN_CROSSFADE_SECONDS,
    End: MAX_CROSSFADE_SECONDS,
  }
  if (!Object.hasOwn(targets, event.key)) return
  event.preventDefault()
  effects.setCrossfadeSeconds(targets[event.key]!)
}

function resetDuration() {
  if (durationDisabled.value) return
  effects.setCrossfadeSeconds(DEFAULT_CROSSFADE_SECONDS)
}
</script>

<template>
  <div id="transiciones" class="transitions settings-cards-stack">
    <p class="muted transitions-description">{{ tr('description') }}</p>

    <section class="settings-panel">
      <div class="setting-choice-block">
        <div class="setting-choice-copy">
          <h2 id="transitions-mode-label">{{ tr('mode') }}</h2>
        </div>
        <SettingsChoiceGroup
          id="transitions-mode"
          :model-value="effects.transitionMode"
          :options="modeChoices"
          :aria-label="tr('mode')"
          test-id="transitions-mode"
          @update:model-value="effects.setTransitionMode($event as TransitionMode)"
        />
      </div>
    </section>

    <section class="settings-panel">
      <div class="setting-row transitions-toggle-row" :class="{ 'is-off': !transitionsActive }">
        <div>
          <h3 id="transitions-smart-label">{{ tr('smartDuration') }}</h3>
          <p id="transitions-smart-desc">{{ tr('smartDurationDesc') }}</p>
        </div>
        <label class="switch transitions-switch">
          <input
            type="checkbox"
            switch
            role="switch"
            :checked="effects.smartDuration"
            :disabled="!transitionsActive"
            aria-labelledby="transitions-smart-label"
            aria-describedby="transitions-smart-desc"
            @change="effects.setSmartDuration(($event.target as HTMLInputElement).checked)"
          >
          <span aria-hidden="true" />
        </label>
      </div>
    </section>

    <section class="settings-panel">
      <div class="transitions-duration-card" :class="{ 'is-off': durationDisabled }">
        <div class="transitions-duration-head">
          <h3><label for="transitions-duration">{{ tr('manualDuration') }}</label></h3>
          <span class="duration-value" :class="{ 'is-active': !durationDisabled }" aria-hidden="true">{{ durationReadout }}</span>
        </div>
        <div class="duration-control">
          <input
            id="transitions-duration"
            class="duration-range"
            type="range"
            :min="MIN_CROSSFADE_SECONDS"
            :max="MAX_CROSSFADE_SECONDS"
            step="0.5"
            :value="effects.crossfadeSeconds"
            :disabled="durationDisabled"
            :aria-valuetext="durationAriaText"
            @input="effects.setCrossfadeSeconds(($event.target as HTMLInputElement).valueAsNumber)"
            @keydown="durationKey"
            @dblclick="resetDuration"
          >
        </div>
        <div class="duration-scale" aria-hidden="true">
          <span>{{ tr('crossfadeSeconds', { value: MIN_CROSSFADE_SECONDS }) }}</span>
          <span>{{ tr('crossfadeSeconds', { value: DEFAULT_CROSSFADE_SECONDS }) }}</span>
          <span>{{ tr('crossfadeSeconds', { value: MAX_CROSSFADE_SECONDS }) }}</span>
        </div>
      </div>
    </section>

    <p v-if="effects.transitionMode === 'automix'" class="muted transitions-hint">
      {{ tr('automixDesc') }}
    </p>
  </div>
</template>

<style scoped>
.transitions {
  min-width: 0;
  scroll-margin-top: calc(var(--safe-top) + 16px);
}
.transitions-description {
  margin-bottom: 14px;
  max-width: 65ch;
  font-size: 13px;
  line-height: 1.55;
}
.transitions .setting-row {
  gap: 8px 16px;
  padding: 2px 0;
}
:root .transitions .transitions-toggle-row {
  flex-wrap: nowrap;
}
:root .transitions .transitions-toggle-row > div:first-child {
  flex: 1;
}
.transitions .transitions-switch {
  flex: none;
  min-width: 44px;
  min-height: 44px;
  justify-content: center;
}
.transitions .transitions-switch input {
  position: absolute;
  z-index: 1;
  inset: 0;
  width: 100%;
  height: 100%;
  margin: 0;
  cursor: pointer;
}
.transitions .transitions-switch span {
  pointer-events: none;
}
.transitions .transitions-switch input:disabled {
  cursor: not-allowed;
}
.transitions .transitions-switch input:disabled + span {
  opacity: 0.45;
  cursor: not-allowed;
}
.transitions-toggle-row.is-off,
.transitions-duration-card.is-off {
  opacity: 0.5;
  transition: opacity 160ms ease;
}
.transitions-duration-card {
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.transitions-duration-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}
.transitions-duration-head h3 {
  font-size: 14px;
  font-weight: 600;
  color: var(--text-strong);
}
.duration-control {
  --duration-accent: var(--accent);
  display: flex;
  align-items: center;
  width: 100%;
  min-width: 0;
}
.is-off .duration-control {
  --duration-accent: color-mix(in srgb, var(--accent) 50%, var(--text-muted));
}
:root .app-shell .transitions .duration-control input.duration-range[type="range"] {
  width: 100%;
  min-height: 44px;
  margin: 0;
}
:root .app-shell .transitions .duration-control input.duration-range[type="range"]:disabled {
  cursor: not-allowed;
}
:root .app-shell .transitions .duration-control input.duration-range[type="range"]::-webkit-slider-runnable-track {
  height: 4px;
  border: 0;
  border-radius: 4px;
  background: var(--text-subtle);
  box-shadow: none;
}
:root .app-shell .transitions .duration-control input.duration-range[type="range"]::-moz-range-track {
  height: 4px;
  border: 0;
  border-radius: 4px;
  background: var(--text-subtle);
  box-shadow: none;
}
:root .app-shell .transitions .duration-control input.duration-range[type="range"]::-webkit-slider-thumb {
  width: 20px;
  height: 20px;
  margin-top: -8px;
  border: 2px solid var(--surface);
  border-radius: 50%;
  background: var(--duration-accent);
  box-shadow: none;
}
:root .app-shell .transitions .duration-control input.duration-range[type="range"]::-moz-range-thumb {
  width: 16px;
  height: 16px;
  border: 2px solid var(--surface);
  border-radius: 50%;
  background: var(--duration-accent);
  box-shadow: none;
}
.duration-value {
  font-size: 13px;
  font-weight: 600;
  color: var(--text-muted);
  font-variant-numeric: tabular-nums;
}
.duration-value.is-active {
  color: var(--accent);
}
.duration-scale {
  display: flex;
  justify-content: space-between;
  font-size: 11px;
  color: var(--text-muted);
  font-variant-numeric: tabular-nums;
}
.transitions-hint {
  margin-top: 2px;
  padding: 0 4px;
  font-size: 12px;
  line-height: 1.65;
  max-width: 65ch;
}
:root.reduce-motion .transitions-toggle-row.is-off,
:root.reduce-motion .transitions-duration-card.is-off {
  transition: none;
}
@media (prefers-reduced-motion: reduce) {
  .transitions-toggle-row.is-off,
  .transitions-duration-card.is-off {
    transition: none;
  }
}
</style>

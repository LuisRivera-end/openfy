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
  <section id="transiciones" class="settings-panel transitions" aria-labelledby="transitions-title">
    <h2 id="transitions-title">{{ tr('title') }}</h2>
    <p class="muted transitions-description">{{ tr('description') }}</p>

    <div class="setting-row">
      <div>
        <h3><label for="transitions-mode">{{ tr('mode') }}</label></h3>
      </div>
      <select
        id="transitions-mode"
        class="period-select setting-select transitions-select"
        :value="effects.transitionMode"
        @change="effects.setTransitionMode(($event.target as HTMLSelectElement).value as TransitionMode)"
      >
        <option value="off">{{ tr('off') }}</option>
        <option value="crossfade">{{ tr('crossfade') }}</option>
        <option value="automix">{{ tr('automix') }}</option>
      </select>
    </div>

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

    <div class="transitions-duration setting-row" :class="{ 'is-off': durationDisabled }">
      <div>
        <h3><label for="transitions-duration">{{ tr('manualDuration') }}</label></h3>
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
        <span class="duration-value" aria-hidden="true">{{ durationReadout }}</span>
      </div>
    </div>

    <p v-if="effects.transitionMode === 'automix'" class="muted transitions-hint">
      {{ tr('automixDesc') }}
    </p>
  </section>
</template>

<style scoped>
.transitions {
  min-width: 0;
  scroll-margin-top: calc(var(--safe-top) + 16px);
}
.transitions.settings-panel > h2 {
  margin-bottom: 6px;
}
.transitions-description {
  margin-bottom: 10px;
  max-width: 65ch;
}
.transitions .setting-row {
  gap: 8px 16px;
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
.transitions-duration.is-off {
  opacity: 0.5;
  transition: opacity 160ms ease;
}
:root .transitions.settings-panel .transitions-select {
  min-height: 44px;
  width: min(100%, 16rem);
  max-width: 100%;
  border-color: var(--text-subtle);
  font-size: 14px;
  text-overflow: ellipsis;
}
.duration-control {
  --duration-accent: var(--accent);
  display: flex;
  align-items: center;
  gap: 12px;
  flex: 1 1 15rem;
  max-width: 23rem;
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
  min-width: 10ch;
  text-align: end;
  color: var(--text-muted);
  font-variant-numeric: tabular-nums;
}
.transitions-hint {
  margin-top: 4px;
  font-size: 12px;
  line-height: 1.65;
  max-width: 65ch;
}
:root.reduce-motion .transitions-toggle-row.is-off,
:root.reduce-motion .transitions-duration.is-off {
  transition: none;
}
@media (prefers-reduced-motion: reduce) {
  .transitions-toggle-row.is-off,
  .transitions-duration.is-off {
    transition: none;
  }
}
@media (width < 480px) {
  :root .transitions.settings-panel .transitions-select,
  .duration-control {
    width: 100%;
    max-width: 100%;
  }
}
@media (width < 480px), (pointer: coarse) {
  :root .transitions.settings-panel .transitions-select {
    font-size: 16px;
  }
}
</style>

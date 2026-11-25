<script setup lang="ts">
import { Check, Clock, Monitor, Moon, Sun } from '@lucide/vue'
import type { ResolvedMode, ThemeId, ThemeMode } from '../../shared/types/theme'
import { THEMES, resolveMode, themeTokens } from '../../shared/utils/themes'
import { vSpecular } from '../composables/useMotionUi'

const { t } = useI18n()
const appearance = useAppearanceStore()
const modes = computed<{ value: ThemeMode; label: string; icon: typeof Sun }[]>(() => [
  { value: 'light', label: t('settings.personalization.modes.light'), icon: Sun },
  { value: 'dark', label: t('settings.personalization.modes.dark'), icon: Moon },
  { value: 'system', label: t('settings.personalization.modes.system'), icon: Monitor },
])
/** Two future themes shown as disabled cards. */
const placeholders = [0, 1]
const modeLocked = computed(() => (THEMES.find(theme => theme.id === appearance.theme)?.modes.length ?? 2) < 2)
/** A single-mode theme shows the mode it really uses (Clásico: Oscuro), not the stored preference. */
const checkedMode = computed<ThemeMode>(() => modeLocked.value ? 'dark' : appearance.themeMode)

/** Each card previews its own theme, in the mode that theme would use now, whatever the active theme is. */
function previewStyle(id: ThemeId) {
  const mode: ResolvedMode = resolveMode(id, appearance.themeMode, appearance.systemDark)
  const tokens = themeTokens(id, mode, 'web')
  return {
    '--pv-bg': tokens.bg, '--pv-sidebar': tokens.sidebarGlass, '--pv-tile': tokens.tile, '--pv-player': tokens.playerGlass,
    '--pv-accent': tokens.accent, '--pv-muted': tokens.textMuted,
  }
}

const segmentedRef = ref<HTMLElement>()
useSlidingIndicator(segmentedRef, 'button[aria-checked="true"]', () => [checkedMode.value, modeLocked.value, appearance.theme])

const radios: HTMLButtonElement[] = []
function setRadio(element: unknown, index: number) {
  if (element instanceof HTMLButtonElement) radios[index] = element
}
function choose(value: ThemeMode) {
  if (!modeLocked.value) appearance.themeMode = value
}
/** Radio group keys: arrows move and select (wrapping), as in the WAI-ARIA radio pattern. */
function onModeKey(event: KeyboardEvent, index: number) {
  const step = ({ ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 } as Record<string, number | undefined>)[event.key]
  if (!step || modeLocked.value) return
  event.preventDefault()
  const next = (index + step + modes.value.length) % modes.value.length
  choose(modes.value[next]!.value)
  radios[next]?.focus()
}
</script>

<template>
  <div class="theme-picker">
    <div class="theme-grid">
      <button v-for="theme in THEMES" :key="theme.id" v-specular type="button" class="theme-card" :aria-pressed="appearance.theme === theme.id" @click="appearance.theme = theme.id">
        <span class="theme-preview" :style="previewStyle(theme.id)" aria-hidden="true">
          <span class="theme-preview-rail"><i class="pv-dot"></i><i></i><i></i><i></i></span>
          <span class="theme-preview-main">
            <span class="theme-preview-tiles"><i></i><i></i><i></i></span>
            <span class="theme-preview-player"><i></i></span>
          </span>
        </span>
        <span class="theme-card-head">
          <span class="theme-card-name">{{ t(`settings.personalization.themes.${theme.id}.name`) }}</span>
          <span v-if="theme.modes.length === 1" class="theme-badge">{{ t('settings.personalization.darkOnlyBadge') }}</span>
        </span>
        <span class="theme-card-philosophy">{{ t(`settings.personalization.themes.${theme.id}.philosophy`) }}</span>
        <Transition name="theme-check" :css="appearance.effectiveMotionUi">
          <span v-if="appearance.theme === theme.id" class="theme-check" aria-hidden="true"><Check :size="15" :stroke-width="2.6" /></span>
        </Transition>
      </button>
      <div v-for="slot in placeholders" :key="slot" class="theme-card is-soon" role="group" :aria-label="t('settings.personalization.comingSoonAria')" aria-disabled="true">
        <span class="theme-preview theme-preview-soon" aria-hidden="true"><Clock :size="22" :stroke-width="1.8" /></span>
        <span class="theme-card-head"><span class="theme-card-name">{{ t('settings.personalization.comingSoon') }}</span></span>
        <span class="theme-card-philosophy">{{ t('settings.personalization.comingSoonPhilosophy') }}</span>
      </div>
    </div>
    <div class="theme-mode">
      <div class="theme-mode-copy">
        <h3 id="theme-mode-title">{{ t('settings.personalization.modeTitle') }}</h3>
        <p id="theme-mode-note">{{ modeLocked ? t('settings.personalization.modeLockedNote') : t('settings.personalization.modeNote') }}</p>
      </div>
      <div ref="segmentedRef" class="theme-segmented" role="radiogroup" aria-labelledby="theme-mode-title" aria-describedby="theme-mode-note" :aria-disabled="modeLocked">
        <button v-for="(mode, index) in modes" :key="mode.value" :ref="element => setRadio(element, index)" type="button" role="radio" :aria-checked="checkedMode === mode.value" :tabindex="checkedMode === mode.value ? 0 : -1" :disabled="modeLocked" @click="choose(mode.value)" @keydown="onModeKey($event, index)">
          <component :is="mode.icon" :size="16" :stroke-width="1.8" aria-hidden="true" />{{ mode.label }}
        </button>
      </div>
    </div>
  </div>
</template>

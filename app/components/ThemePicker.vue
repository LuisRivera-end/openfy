<script setup lang="ts">
import { Check, Clock, Monitor, Moon, Sun } from '@lucide/vue'
import type { ResolvedMode, ThemeId, ThemeMode } from '../../shared/types/theme'
import { PALETTE_PRESETS } from '../../shared/utils/palette'
import { colorChoiceFor } from '../../shared/utils/theme-colors'
import { THEMES, isColorTheme, resolveMode, themeById, themePalette } from '../../shared/utils/themes'
import { vSpecular } from '../composables/useMotionUi'

const { t, resolvedLocale } = useI18n()
const appearance = useAppearanceStore()
const localeKey = computed<'en' | 'es'>(() => resolvedLocale.value.startsWith('en') ? 'en' : 'es')
const modes = computed<{ value: ThemeMode; label: string; icon: typeof Sun }[]>(() => [
  { value: 'light', label: t('settings.personalization.modes.light'), icon: Sun },
  { value: 'dark', label: t('settings.personalization.modes.dark'), icon: Moon },
  { value: 'system', label: t('settings.personalization.modes.system'), icon: Monitor },
])
/** Future theme cards fill the grid up to four cards; none show once four themes exist. */
const placeholders = Array.from({ length: Math.max(0, 4 - THEMES.length) }, (_, i) => i)
const modeLocked = computed(() => (THEMES.find(theme => theme.id === appearance.theme)?.modes.length ?? 2) < 2)
/** A single-mode theme shows the mode it really uses (Clásico: Oscuro), not the stored preference. */
const checkedMode = computed<ThemeMode>(() => modeLocked.value ? 'dark' : appearance.themeMode)

/** Each card previews its own theme and its own remembered colour in the mode that theme would use now. */
function previewStyle(id: ThemeId): Record<string, string> {
  const theme = themeById(id)
  const mode: ResolvedMode = resolveMode(id, appearance.themeMode, appearance.systemDark)
  const { tokens, clay } = themePalette(id, mode, 'web', appearance.themeColors)
  return {
    '--pv-bg': tokens.bg,
    '--pv-sidebar': tokens.sidebarGlass,
    '--pv-tile': tokens.tile,
    '--pv-player': tokens.playerGlass,
    '--pv-accent': tokens.accent,
    '--pv-muted': tokens.textMuted,
    ...(clay ? {
      '--pv-clay-drop': clay.dropContact,
      '--pv-clay-highlight': clay.highlight,
      '--pv-clay-border': tokens.line,
    } : {}),
    ...(theme.surface === 'minimal' ? {
      '--pv-line': tokens.line,
      '--pv-ink': tokens.accent,
    } : {}),
  }
}

function cardColorMeta(id: ThemeId): { accent: string; label: string } | null {
  if (!isColorTheme(id)) return null
  const mode: ResolvedMode = resolveMode(id, appearance.themeMode, appearance.systemDark)
  const { tokens } = themePalette(id, mode, 'web', appearance.themeColors)
  const choice = colorChoiceFor(appearance.themeColors, id)
  const label = 'custom' in choice
    ? t('settings.personalization.color.custom')
    : (PALETTE_PRESETS.find(preset => preset.id === choice.preset)?.name[localeKey.value] ?? '')
  return { accent: tokens.accent, label }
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
        <span class="theme-preview" :class="{ 'is-clay': theme.surface === 'clay', 'is-minimal': theme.surface === 'minimal' }" :style="previewStyle(theme.id)" aria-hidden="true">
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
        <span v-if="cardColorMeta(theme.id)" class="theme-card-color">
          <i class="theme-card-color-dot" :style="{ backgroundColor: cardColorMeta(theme.id)!.accent }" aria-hidden="true"></i>
          <span>{{ cardColorMeta(theme.id)!.label }}</span>
        </span>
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
    <ThemeColorRow />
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

<style scoped>
.theme-card {
  grid-template-rows: auto auto 1fr auto;
}

.theme-card-color {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 11.5px;
  color: var(--text-muted);
  margin-top: 2px;
}

.theme-card-color-dot {
  display: inline-block;
  width: 9px;
  height: 9px;
  border-radius: 999px;
  border: 1px solid color-mix(in srgb, var(--text) 18%, transparent);
  flex-shrink: 0;
}

.theme-card.is-soon {
  opacity: 1;
}

.theme-preview.is-clay {
  -webkit-backdrop-filter: none;
  backdrop-filter: none;
  box-shadow: inset 0 0 0 1px var(--pv-clay-border);
}

.theme-preview.is-clay .theme-preview-rail {
  border-right: 1px solid var(--pv-clay-border);
}

.theme-preview.is-clay .theme-preview-rail i {
  border-radius: 999px;
}

.theme-preview.is-clay .theme-preview-tiles i {
  border-radius: 6px;
  box-shadow: 0 2px 4px var(--pv-clay-drop), inset 0 1px 0 var(--pv-clay-highlight);
}

.theme-preview.is-clay .theme-preview-player {
  border-radius: 999px;
  box-shadow: 0 2px 5px var(--pv-clay-drop), inset 0 1px 0 var(--pv-clay-highlight);
}

/* Lila Minimal: hairline rows and one ink bar on a flat ground, with no fills or shadows. */
.theme-preview.is-minimal {
  -webkit-backdrop-filter: none;
  backdrop-filter: none;
  box-shadow: none;
  border-radius: 4px;
}

.theme-preview.is-minimal .theme-preview-rail {
  display: flex;
  padding: 14% 0 14% 16%;
  background: none;
}

.theme-preview.is-minimal .theme-preview-rail::before {
  content: '';
  align-self: stretch;
  width: 2px;
  background: var(--pv-ink);
}

.theme-preview.is-minimal .theme-preview-rail i {
  display: none;
}

.theme-preview.is-minimal .theme-preview-main {
  align-content: center;
  gap: 0;
  padding: 12% 12% 12% 10%;
}

.theme-preview.is-minimal .theme-preview-tiles {
  grid-template-columns: minmax(0, 1fr);
  gap: 0;
}

.theme-preview.is-minimal .theme-preview-tiles i {
  aspect-ratio: 6 / 1;
  border-radius: 0;
  background: none;
  box-shadow: none;
  border-bottom: 1px solid var(--pv-line);
}

.theme-preview.is-minimal .theme-preview-player {
  display: none;
}
</style>

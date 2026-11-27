<script setup lang="ts">
import { EQ_MAX_PREAMP_DB, MANUAL_PRESET_ID, MAX_CUSTOM_PRESETS, MAX_PRESET_NAME, sanitizePresetName } from '../../shared/utils/equalizer'
import type { PresetError, PresetView } from '../../shared/utils/audio-effects-state'
import AppDialog from './AppDialog.vue'

const effects = useAudioEffectsStore()
const route = useRoute()
const section = ref<HTMLElement>()
const preampDragging = ref(false)
const { t, locale } = useI18n()
const eq = (key: string, params?: Record<string, string | number>) => t(`settings.equalizer.${key}`, params)
const equalizer = computed(() => effects.settings.equalizer)
const offDescriptionId = computed(() => effects.enabled ? undefined : 'equalizer-off-desc')
const builtInPresets = computed(() => effects.presets.filter(preset => preset.builtIn))
const customPresets = computed(() => effects.settings.customPresets)
const activeCustom = computed(() => !effects.activePreset.builtIn && effects.activePreset.id !== MANUAL_PRESET_ID ? effects.activePreset : undefined)
const numberFormat = computed(() => new Intl.NumberFormat(locale.value, { signDisplay: 'exceptZero', maximumFractionDigits: 1 }))
const preampGain = computed(() => eq('gain', { value: numberFormat.value.format(equalizer.value.preamp) }))
const presetSelect = ref<HTMLSelectElement>()

function comparableName(value: string) {
  return value.normalize('NFD').replace(/\p{M}/gu, '').toLocaleLowerCase(locale.value)
}

function presetName(preset: PresetView) {
  const key = `settings.equalizer.presets.${preset.id}`
  const label = t(key)
  return label === key ? preset.name : label
}
function selectPreset(event: Event) {
  const select = event.target as HTMLSelectElement
  status.value = undefined
  if (!effects.selectPreset(select.value)) {
    select.value = effects.activePreset.id
    status.value = 'missing'
  }
}

function preampKey(event: KeyboardEvent) {
  if (event.altKey || event.ctrlKey || event.metaKey) return
  const db = equalizer.value.preamp
  const targets: Record<string, number> = {
    ArrowUp: db + 0.5, ArrowRight: db + 0.5, ArrowDown: db - 0.5, ArrowLeft: db - 0.5,
    PageUp: db + 3, PageDown: db - 3, Home: 0, End: EQ_MAX_PREAMP_DB,
  }
  if (!Object.hasOwn(targets, event.key)) return
  event.preventDefault()
  effects.setPreamp(targets[event.key]!)
}

type DialogMode = 'save' | 'rename' | 'delete'
type ErrorKey = 'duplicate' | 'full' | 'nameRequired' | 'missing'
const errorKeys: Record<PresetError, ErrorKey> = { full: 'full', 'invalid-name': 'nameRequired', 'not-found': 'missing' }
const dialog = ref<InstanceType<typeof AppDialog>>()
const dialogOpen = ref(false)
const dialogMode = ref<DialogMode>('save')
const targetPreset = shallowRef<PresetView>()
const name = ref('')
const error = ref<ErrorKey>()
const status = ref<'saved' | 'missing'>()
// Clear the old confirmation before a save publishes its confirmation for the new preset.
watch(() => effects.activePreset.id, () => {
  if (status.value === 'saved') status.value = undefined
}, { flush: 'sync' })
const dialogTitle = computed(() => {
  if (dialogMode.value === 'delete') return eq('deleteTitle', { name: targetPreset.value?.name ?? '' })
  return eq(dialogMode.value === 'save' ? 'saveTitle' : 'renameTitle')
})

async function openDialog(mode: DialogMode, preset?: PresetView) {
  dialogMode.value = mode
  targetPreset.value = preset
  name.value = mode === 'rename' ? preset?.name ?? '' : ''
  error.value = undefined
  status.value = undefined
  await nextTick()
  dialogOpen.value = true
}
function closeDialog() {
  dialogOpen.value = false
}
function submitName() {
  if (!dialogOpen.value) return
  const clean = sanitizePresetName(name.value)
  if (!clean) {
    error.value = 'nameRequired'
    return
  }
  const comparison = comparableName(clean)
  if (comparison === comparableName(eq('manual')) || effects.presets.some(preset =>
    preset.id !== targetPreset.value?.id && comparison === comparableName(preset.builtIn ? presetName(preset) : preset.name))) {
    error.value = 'duplicate'
    return
  }
  const saving = dialogMode.value === 'save'
  const result = saving ? effects.saveCustomPreset(clean) : effects.renameCustomPreset(targetPreset.value?.id ?? '', clean)
  if ('error' in result) {
    error.value = errorKeys[result.error]
    return
  }
  if (saving) status.value = 'saved'
  closeDialog()
}
function deletePreset() {
  if (!dialogOpen.value) return
  if (!effects.deleteCustomPreset(targetPreset.value?.id ?? '')) {
    error.value = 'missing'
    return
  }
  // The delete trigger disappears when the active preset changes to Manual.
  const element = dialog.value?.$el as HTMLDialogElement | undefined
  element?.addEventListener('close', () => presetSelect.value?.focus({ preventScroll: true }), { once: true })
  closeDialog()
}

onMounted(() => {
  // The startup screen can delay mounting until after the router's initial hash scroll.
  if (route.hash === '#ecualizador') section.value?.scrollIntoView()
})
</script>

<template>
  <section id="ecualizador" ref="section" class="settings-panel equalizer" aria-labelledby="equalizer-title">
    <h2 id="equalizer-title">{{ eq('title') }}</h2>
    <p class="muted equalizer-description">{{ eq('description') }}</p>

    <div class="setting-row equalizer-toggle-row">
      <div>
        <h3 id="equalizer-enabled">{{ eq('enabled') }}</h3>
        <p id="equalizer-enabled-desc">{{ eq('enabledDesc') }}</p>
      </div>
      <label class="switch equalizer-switch">
        <input type="checkbox" switch role="switch" :checked="effects.enabled" aria-labelledby="equalizer-enabled"
          aria-describedby="equalizer-enabled-desc" @change="effects.setEnabled(($event.target as HTMLInputElement).checked)">
        <span aria-hidden="true" />
      </label>
    </div>

    <div class="setting-row">
      <div>
        <h3><label for="equalizer-preset">{{ eq('preset') }}</label></h3>
        <p id="equalizer-preset-desc">{{ eq('presetDesc') }}</p>
      </div>
      <select id="equalizer-preset" ref="presetSelect" class="period-select setting-select equalizer-select"
        :value="effects.activePreset.id" aria-describedby="equalizer-preset-desc" @change="selectPreset">
        <option v-if="effects.activePreset.id === MANUAL_PRESET_ID" :value="MANUAL_PRESET_ID" disabled>{{ eq('manual') }}</option>
        <optgroup :label="eq('builtIn')">
          <option v-for="preset in builtInPresets" :key="preset.id" :value="preset.id">{{ presetName(preset) }}</option>
        </optgroup>
        <optgroup v-if="customPresets.length" :label="eq('custom')">
          <option v-for="preset in customPresets" :key="preset.id" :value="preset.id">{{ preset.name }}</option>
        </optgroup>
      </select>
    </div>

    <span v-if="offDescriptionId" :id="offDescriptionId" class="sr-only">{{ eq('off') }}</span>
    <EqualizerCurve
      :bands="equalizer.bands" :preamp="equalizer.preamp" :enabled="effects.enabled" :preamp-dragging="preampDragging"
      :off-description-id="offDescriptionId"
      @band="effects.setBand"
    />

    <div class="equalizer-preamp setting-row" :class="{ 'is-off': !effects.enabled }">
      <div>
        <h3><label for="equalizer-preamp">{{ eq('preamp') }}</label></h3>
        <p id="equalizer-preamp-desc">{{ eq('preampDesc') }}</p>
      </div>
      <div class="preamp-control">
        <input id="equalizer-preamp" class="preamp-range" type="range" :min="-EQ_MAX_PREAMP_DB" :max="EQ_MAX_PREAMP_DB"
          step="0.5" :value="equalizer.preamp" :aria-valuetext="preampGain"
          :aria-describedby="offDescriptionId ? `equalizer-preamp-desc ${offDescriptionId}` : 'equalizer-preamp-desc'"
          @input="effects.setPreamp(($event.target as HTMLInputElement).valueAsNumber)"
          @keydown="preampKey" @pointerdown="preampDragging = true" @pointerup="preampDragging = false" @pointercancel="preampDragging = false"
          @lostpointercapture="preampDragging = false" @change="preampDragging = false" @blur="preampDragging = false">
        <span class="preamp-value" aria-hidden="true">{{ preampGain }}</span>
      </div>
    </div>

    <div class="equalizer-actions">
      <button type="button" class="button subtle" @click="effects.resetBands">{{ eq('reset') }}</button>
      <button type="button" class="button subtle" @click="openDialog('save')">{{ eq('save') }}</button>
      <template v-if="activeCustom">
        <button type="button" class="button subtle" @click="openDialog('rename', activeCustom)">{{ t('common.rename') }}</button>
        <button type="button" class="button subtle" @click="openDialog('delete', activeCustom)">{{ t('common.delete') }}</button>
      </template>
    </div>
    <p class="equalizer-status" role="status">
      {{ status === 'saved' ? eq('saved') : status === 'missing' ? eq('errors.missing') : '' }}
    </p>

    <div class="setting-row equalizer-toggle-row equalizer-normalize">
      <div>
        <h3 id="equalizer-normalize">{{ eq('normalize') }}</h3>
        <p id="equalizer-normalize-desc">{{ eq('normalizeDesc') }}</p>
      </div>
      <label class="switch equalizer-switch">
        <input type="checkbox" switch role="switch" :checked="effects.normalize" aria-labelledby="equalizer-normalize"
          aria-describedby="equalizer-normalize-desc" @change="effects.setNormalize(($event.target as HTMLInputElement).checked)">
        <span aria-hidden="true" />
      </label>
    </div>
  </section>

  <AppDialog ref="dialog" :open="dialogOpen" :title="dialogTitle" class="equalizer-dialog"
    :aria-describedby="dialogMode === 'delete' ? 'equalizer-delete-desc' : undefined" @close="closeDialog">
    <form v-if="dialogMode !== 'delete'" @submit.prevent="submitName">
      <label for="equalizer-preset-name">{{ eq('nameLabel') }}</label>
      <input id="equalizer-preset-name" v-model="name" :maxlength="MAX_PRESET_NAME" :placeholder="eq('namePlaceholder')"
        autofocus autocomplete="off" :aria-invalid="error === 'nameRequired' || error === 'duplicate'" :aria-describedby="error ? 'equalizer-preset-error' : undefined" @input="error = undefined">
      <p v-if="error" id="equalizer-preset-error" class="equalizer-error" role="alert">
        {{ eq(`errors.${error}`, { max: MAX_CUSTOM_PRESETS }) }}
      </p>
      <div class="dialog-actions">
        <button type="button" class="button subtle" @click="closeDialog">{{ t('common.cancel') }}</button>
        <button type="submit" class="button primary">{{ t('common.save') }}</button>
      </div>
    </form>
    <template v-else>
      <p id="equalizer-delete-desc" class="muted">{{ eq('deleteDesc') }}</p>
      <p v-if="error" class="equalizer-error" role="alert">{{ eq(`errors.${error}`) }}</p>
      <div class="dialog-actions">
        <button type="button" class="button subtle" autofocus @click="closeDialog">{{ t('common.cancel') }}</button>
        <button type="button" class="button subtle" @click="deletePreset">{{ t('common.delete') }}</button>
      </div>
    </template>
  </AppDialog>
</template>

<style scoped>
.equalizer {
  min-width: 0;
  scroll-margin-top: calc(var(--safe-top) + 16px);
}
.equalizer.settings-panel > h2 {
  margin-bottom: 6px;
}
.equalizer-description {
  margin-bottom: 10px;
  max-width: 65ch;
}
.equalizer .setting-row {
  gap: 8px 16px;
}
:root .equalizer .equalizer-toggle-row {
  flex-wrap: nowrap;
}
:root .equalizer .equalizer-toggle-row > div:first-child {
  flex: 1;
}
.equalizer .equalizer-switch {
  flex: none;
  min-width: 44px;
  min-height: 44px;
  justify-content: center;
}
.equalizer .equalizer-switch input {
  inset: 0;
  width: 100%;
  height: 100%;
  margin: 0;
  cursor: pointer;
}
.equalizer .equalizer-switch span {
  border: 1px solid var(--text-subtle);
  background: var(--frame-surface);
  padding: 2px;
}
.equalizer .equalizer-switch span::before {
  background: var(--text-muted);
}
.equalizer .equalizer-switch input:checked + span {
  border-color: var(--accent);
  background: var(--accent);
}
.equalizer .equalizer-switch input:checked + span::before {
  background: var(--on-accent);
}
.equalizer .equalizer-switch input:focus-visible + span {
  outline: 2px solid var(--focus);
}
:root[data-theme="lilac-clay"] .equalizer .equalizer-switch span {
  padding: 3px;
}
:root .equalizer.settings-panel .equalizer-select {
  min-height: 44px;
  width: min(100%, 16rem);
  max-width: 100%;
  border-color: var(--text-subtle);
  font-size: 14px;
  text-overflow: ellipsis;
}
.preamp-control {
  --preamp-accent: var(--accent);
  display: flex;
  align-items: center;
  gap: 12px;
  flex: 1 1 15rem;
  max-width: 23rem;
  min-width: 0;
}
.is-off .preamp-control {
  --preamp-accent: color-mix(in srgb, var(--accent) 50%, var(--text-muted));
}
:root .app-shell .equalizer .preamp-control input.preamp-range[type="range"] {
  width: 100%;
  min-height: 44px;
  margin: 0;
}
:root .app-shell .equalizer .preamp-control input.preamp-range[type="range"]::-webkit-slider-runnable-track {
  height: 4px;
  border: 0;
  border-radius: 4px;
  background: var(--text-subtle);
  box-shadow: none;
}
:root .app-shell .equalizer .preamp-control input.preamp-range[type="range"]::-moz-range-track {
  height: 4px;
  border: 0;
  border-radius: 4px;
  background: var(--text-subtle);
  box-shadow: none;
}
:root .app-shell .equalizer .preamp-control input.preamp-range[type="range"]::-webkit-slider-thumb {
  width: 20px;
  height: 20px;
  margin-top: -8px;
  border: 2px solid var(--surface);
  border-radius: 50%;
  background: var(--preamp-accent);
  box-shadow: none;
}
:root .app-shell .equalizer .preamp-control input.preamp-range[type="range"]::-moz-range-thumb {
  width: 16px;
  height: 16px;
  border: 2px solid var(--surface);
  border-radius: 50%;
  background: var(--preamp-accent);
  box-shadow: none;
}
.preamp-value {
  min-width: 9ch;
  text-align: end;
  color: var(--text-muted);
  font-variant-numeric: tabular-nums;
}
.equalizer-actions {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
  padding-bottom: 12px;
}
.equalizer .equalizer-actions .button, .equalizer-dialog .dialog-actions .button {
  min-height: 44px;
  min-width: 44px;
  text-align: center;
  max-width: 100%;
  white-space: normal;
}
:root .app-shell .equalizer .equalizer-actions .button.subtle,
:root .app-shell .equalizer-dialog .dialog-actions .button.subtle {
  border-color: var(--text-muted);
}
.equalizer-error {
  color: var(--text-strong);
  font-weight: 650;
}
.equalizer-status {
  color: var(--text-muted);
  padding-bottom: 10px;
}
.equalizer-status:empty {
  padding-bottom: 0;
}
.equalizer-normalize {
  border-top: 1px solid var(--line);
}
.equalizer-dialog #equalizer-preset-name {
  margin-bottom: 0;
  border-color: var(--text-subtle);
  font-size: 16px;
}
.equalizer-dialog :deep(.app-dialog-heading h2) {
  overflow-wrap: anywhere;
}
.equalizer-dialog #equalizer-preset-name::placeholder {
  color: var(--text-muted);
  opacity: 1;
}
.equalizer-error {
  margin-top: 8px;
}
@media (width < 480px) {
  :root .equalizer.settings-panel .equalizer-select, .preamp-control {
    width: 100%;
    max-width: 100%;
  }
}
</style>

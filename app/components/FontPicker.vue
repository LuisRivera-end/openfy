<script setup lang="ts">
import { Check, Trash2, Type } from '@lucide/vue'
import { DEFAULT_FONT, WEB_FONT_PRESETS, webFontStack } from '../../shared/utils/branding'
import {
  deleteCustomFont,
  fontChoiceFromUserId,
  importCustomFont,
  isWebFontAvailable,
} from '../lib/branding-db'

const { t } = useI18n()
const appearance = useAppearanceStore()
const fontInput = ref<HTMLInputElement>()
const errorMessage = ref('')
const importing = ref(false)
const availability = ref<Record<string, boolean>>({})

interface FontOption {
  id: string
  name: string
  stack: string
  isCustom: boolean
  customId?: string
  available: boolean
}

onMounted(() => {
  const next: Record<string, boolean> = {}
  for (const preset of WEB_FONT_PRESETS) {
    next[preset.id] = preset.id === 'openfy' || preset.id === 'system' ? true : isWebFontAvailable(preset.web)
  }
  availability.value = next
})

const options = computed<FontOption[]>(() => {
  const imported: FontOption[] = appearance.customFonts.map(item => {
    const id = fontChoiceFromUserId(item.id)
    return {
      id,
      name: item.displayName,
      stack: webFontStack(id),
      isCustom: true,
      customId: item.id,
      available: true,
    }
  })
  const presets: FontOption[] = WEB_FONT_PRESETS.map(preset => ({
    id: preset.id,
    name: preset.labelKey ? t(preset.labelKey) : preset.name,
    stack: preset.web,
    isCustom: false,
    available: availability.value[preset.id] ?? true,
  }))
  return [...imported, ...presets]
})

const radios: HTMLButtonElement[] = []
function setRadio(element: unknown, index: number) {
  if (element instanceof HTMLButtonElement) radios[index] = element
}

function choose(id: string) {
  errorMessage.value = ''
  appearance.brandingNotice = ''
  appearance.font = id
}

function onOptionKey(event: KeyboardEvent, index: number) {
  const step = ({ ArrowDown: 1, ArrowRight: 1, ArrowUp: -1, ArrowLeft: -1 } as Record<string, number | undefined>)[event.key]
  if (!step) return
  event.preventDefault()
  const list = options.value
  const next = (index + step + list.length) % list.length
  const chosen = list[next]
  if (chosen) {
    choose(chosen.id)
    radios[next]?.focus()
  }
}

async function onFontSelected(event: Event) {
  const input = event.target as HTMLInputElement
  const file = input.files?.[0]
  input.value = ''
  if (!file) return
  errorMessage.value = ''
  appearance.brandingNotice = ''
  importing.value = true
  try {
    const meta = await importCustomFont(file)
    appearance.customFonts = [
      ...appearance.customFonts.filter(item => item.id !== meta.id),
      meta,
    ]
    appearance.font = fontChoiceFromUserId(meta.id)
  } catch (error) {
    const code = error instanceof Error ? error.message : ''
    errorMessage.value = code === 'FONT_LIMIT'
      ? t('settings.personalization.font.limitReached')
      : t('settings.personalization.font.invalidFile')
  } finally {
    importing.value = false
  }
}

async function removeCustomFont(customId: string) {
  errorMessage.value = ''
  const choice = fontChoiceFromUserId(customId)
  await deleteCustomFont(customId)
  appearance.customFonts = appearance.customFonts.filter(item => item.id !== customId)
  if (appearance.font === choice) appearance.font = DEFAULT_FONT
}
</script>

<template>
  <div class="branding-block">
    <div class="branding-head">
      <div>
        <h3 id="font-picker-title">{{ t('settings.personalization.font.title') }}</h3>
        <p>{{ t('settings.personalization.font.subtitle') }}</p>
      </div>
      <div class="branding-actions">
        <button type="button" class="button subtle" :disabled="importing" @click="fontInput?.click()">
          <Type :size="16" aria-hidden="true" />
          {{ t('settings.personalization.font.importFont') }}
        </button>
      </div>
    </div>

    <p v-if="appearance.brandingNotice || errorMessage" class="branding-error" role="status">
      {{ errorMessage || appearance.brandingNotice }}
    </p>

    <div class="font-list" role="radiogroup" aria-labelledby="font-picker-title">
      <div
        v-for="(option, index) in options"
        :key="option.id"
        class="font-row"
        :class="{ 'is-selected': appearance.font === option.id }"
      >
        <button
          :ref="el => setRadio(el, index)"
          type="button"
          role="radio"
          class="font-option"
          :aria-checked="appearance.font === option.id"
          :tabindex="appearance.font === option.id ? 0 : -1"
          @click="choose(option.id)"
          @keydown="onOptionKey($event, index)"
        >
          <span class="font-option-meta">
            <span class="font-option-name">{{ option.name }}</span>
            <span v-if="option.isCustom" class="theme-badge">{{ t('settings.personalization.font.importedGroup') }}</span>
            <span v-else-if="!option.available" class="font-unavailable">{{ t('settings.personalization.font.unavailable') }}</span>
          </span>
          <span class="font-option-sample" :style="{ fontFamily: option.stack }">
            {{ t('settings.personalization.font.sample') }}
          </span>
          <span v-if="appearance.font === option.id" class="font-check" aria-hidden="true">
            <Check :size="15" :stroke-width="2.6" />
          </span>
        </button>
        <button
          v-if="option.isCustom && option.customId"
          type="button"
          class="icon-button font-remove"
          :aria-label="`${t('settings.personalization.font.remove')} ${option.name}`"
          :title="t('settings.personalization.font.remove')"
          @click="removeCustomFont(option.customId)"
        >
          <Trash2 :size="16" aria-hidden="true" />
        </button>
      </div>
    </div>

    <p class="branding-note">{{ t('settings.personalization.font.disclaimer') }}</p>
    <input
      ref="fontInput"
      data-testid="font-file-input"
      type="file"
      accept=".ttf,.otf,.woff,.woff2,font/ttf,font/otf,font/woff,font/woff2"
      hidden
      @change="onFontSelected"
    >
  </div>
</template>

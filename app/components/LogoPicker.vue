<script setup lang="ts">
import { Check, ImagePlus, Trash2 } from '@lucide/vue'
import type { LogoChoice } from '../../shared/types/branding'
import { OFFICIAL_LOGOS, resolveWebLogo } from '../../shared/utils/branding'
import { isColorTheme } from '../../shared/utils/themes'
import { clearCustomLogo, importCustomLogo } from '../lib/branding-db'

const { t } = useI18n()
const appearance = useAppearanceStore()
const imageInput = ref<HTMLInputElement>()
const errorMessage = ref('')
const importing = ref(false)

interface LogoCardItem {
  id: LogoChoice
  name: string
  description: string
  previewSrc: string | null
  isCustomSlot?: boolean
}

const cards = computed<LogoCardItem[]>(() => {
  const activeSeed = isColorTheme(appearance.theme) ? appearance.palette.seed : undefined
  const autoPreview = resolveWebLogo('auto', appearance.theme, appearance.resolvedMode, null, activeSeed).logoUrl
  const items: LogoCardItem[] = [
    {
      id: 'auto',
      name: t('settings.personalization.logo.auto'),
      description: t('settings.personalization.logo.autoDesc'),
      previewSrc: autoPreview,
    },
    ...OFFICIAL_LOGOS.map(item => ({
      id: item.id as LogoChoice,
      name: t(item.labelKey),
      description: item.id === 'classic'
        ? t('settings.personalization.logo.classicDesc')
        : item.id === 'lilac'
          ? t('settings.personalization.logo.lilacDesc')
          : t(item.labelKey),
      previewSrc: resolveWebLogo(item.id, appearance.theme, appearance.resolvedMode, null, activeSeed).logoUrl,
    })),
    {
      id: 'custom',
      name: t('settings.personalization.logo.custom'),
      description: t('settings.personalization.logo.customDesc'),
      previewSrc: appearance.customLogoDataUrl,
      isCustomSlot: true,
    },
  ]
  return items
})

function selectCard(item: LogoCardItem) {
  errorMessage.value = ''
  if (item.isCustomSlot && !appearance.customLogoDataUrl) {
    imageInput.value?.click()
    return
  }
  appearance.logo = item.id
}

async function onFileSelected(event: Event) {
  const input = event.target as HTMLInputElement
  const file = input.files?.[0]
  input.value = ''
  if (!file) return
  errorMessage.value = ''
  importing.value = true
  try {
    const previewDataUrl = await importCustomLogo(file)
    appearance.customLogoDataUrl = previewDataUrl
    appearance.logo = 'custom'
  } catch {
    errorMessage.value = t('settings.personalization.logo.invalidFile')
  } finally {
    importing.value = false
  }
}

async function removeCustom() {
  errorMessage.value = ''
  await clearCustomLogo()
  appearance.customLogoDataUrl = null
  if (appearance.logo === 'custom') appearance.logo = 'auto'
}
</script>

<template>
  <div class="branding-block">
    <div class="branding-head">
      <div>
        <h3>{{ t('settings.personalization.logo.title') }}</h3>
        <p>{{ t('settings.personalization.logo.subtitle') }}</p>
      </div>
      <div class="branding-actions">
        <button type="button" class="button subtle" :disabled="importing" @click="imageInput?.click()">
          <ImagePlus :size="16" aria-hidden="true" />
          {{ appearance.customLogoDataUrl ? t('settings.personalization.logo.changeImage') : t('settings.personalization.logo.importImage') }}
        </button>
        <button v-if="appearance.customLogoDataUrl" type="button" class="button subtle" @click="removeCustom">
          <Trash2 :size="15" aria-hidden="true" />
          {{ t('settings.personalization.logo.removeImage') }}
        </button>
      </div>
    </div>

    <div class="theme-grid logo-grid">
      <button
        v-for="item in cards"
        :key="item.id"
        type="button"
        class="theme-card logo-card"
        :aria-pressed="appearance.logo === item.id"
        :aria-label="appearance.logo === item.id
          ? t('settings.personalization.logo.cardSelectedAria', { name: item.name })
          : t('settings.personalization.logo.cardAria', { name: item.name })"
        @click="selectCard(item)"
      >
        <span class="logo-card-preview" :class="{ 'is-empty': !item.previewSrc }" aria-hidden="true">
          <img v-if="item.previewSrc" :src="item.previewSrc" :class="{ 'is-custom': item.isCustomSlot }" alt="" width="48" height="48">
          <ImagePlus v-else :size="24" :stroke-width="1.8" />
        </span>
        <span class="theme-card-head">
          <span class="theme-card-name">{{ item.name }}</span>
        </span>
        <span class="theme-card-philosophy">{{ item.description }}</span>
        <span v-if="appearance.logo === item.id" class="theme-check" aria-hidden="true">
          <Check :size="15" :stroke-width="2.6" />
        </span>
      </button>
    </div>

    <p v-if="errorMessage" class="branding-error" role="status">{{ errorMessage }}</p>
    <p class="branding-note">{{ t('settings.personalization.logo.pwaNote') }} {{ t('settings.personalization.logo.disclaimer') }}</p>
    <input
      ref="imageInput"
      data-testid="logo-file-input"
      type="file"
      accept="image/png,image/jpeg,image/webp,image/svg+xml,.png,.jpg,.jpeg,.webp,.svg"
      hidden
      @change="onFileSelected"
    >
  </div>
</template>

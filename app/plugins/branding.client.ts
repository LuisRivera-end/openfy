import { customFontIdFromChoice, DEFAULT_FONT } from '../../shared/utils/branding'
import { loadSavedCustomFonts } from '../lib/branding-db'

export default defineNuxtPlugin(async () => {
  const appearance = useAppearanceStore()
  const { t } = useI18n()

  try {
    const { fonts, failedIds } = await loadSavedCustomFonts()
    appearance.customFonts = fonts
    const activeCustomId = customFontIdFromChoice(appearance.font)
    if (activeCustomId && (failedIds.includes(activeCustomId) || !fonts.some(f => f.id === activeCustomId))) {
      appearance.font = DEFAULT_FONT
      appearance.brandingNotice = t('settings.personalization.font.loadFailed')
    }
  } catch {
    if (customFontIdFromChoice(appearance.font)) {
      appearance.font = DEFAULT_FONT
    }
  }
})

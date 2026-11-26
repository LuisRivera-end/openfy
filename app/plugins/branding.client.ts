import { customFontIdFromChoice, DEFAULT_FONT } from '../../shared/utils/branding'
import { CUSTOM_LOGO_STORAGE_KEY, getCustomLogoPreview, loadSavedCustomFonts } from '../lib/branding-db'

export default defineNuxtPlugin(async () => {
  const appearance = useAppearanceStore()
  const { t } = useI18n()

  try {
    const [{ fonts, failedIds }, savedLogo] = await Promise.all([
      loadSavedCustomFonts(),
      getCustomLogoPreview(),
    ])
    appearance.customFonts = fonts
    const activeCustomId = customFontIdFromChoice(appearance.font)
    if (activeCustomId && (failedIds.includes(activeCustomId) || !fonts.some(f => f.id === activeCustomId))) {
      appearance.font = DEFAULT_FONT
      appearance.brandingNotice = t('settings.personalization.font.loadFailed')
    }
    if (savedLogo) {
      appearance.customLogoDataUrl = savedLogo
      try { localStorage.setItem(CUSTOM_LOGO_STORAGE_KEY, savedLogo) } catch {}
    } else if (appearance.customLogoDataUrl) {
      appearance.customLogoDataUrl = null
      try { localStorage.removeItem(CUSTOM_LOGO_STORAGE_KEY) } catch {}
    }
  } catch {
    if (customFontIdFromChoice(appearance.font)) {
      appearance.font = DEFAULT_FONT
    }
  }
})

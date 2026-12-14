import { defineStore } from 'pinia'
import type { ColorChoice, PaletteStyle, ResolvedMode, ThemeColors, ThemeId, ThemeMode } from '../../shared/types/theme'
import type { FontChoice, LogoChoice } from '../../shared/types/branding'
import { DEFAULT_THEME, DEFAULT_THEME_MODE, isColorTheme, isLiquidTheme, isThemeId, isThemeMode, paletteCss, resolveMode, themeById, themePalette } from '../../shared/utils/themes'
import { colorChoiceFor, migrateThemeId, normalizeColorChoice, normalizeThemeColors } from '../../shared/utils/theme-colors'
import { LILAC_SEED } from '../../shared/utils/palette'
import {
  DEFAULT_FONT,
  DEFAULT_LOGO,
  customFontIdFromChoice,
  normalizeLogoChoice,
  normalizeWebFontChoice,
  resolveWebLogo,
  webFontStack,
} from '../../shared/utils/branding'
import { CUSTOM_LOGO_STORAGE_KEY, type CustomFontMeta } from '../lib/branding-db'
import { bigPictureStyle as normalizeBigPictureStyle, type BigPictureStyle } from '../../shared/utils/kinetic'
import { mixParseArrangement, type MixArrangement } from '../../shared/utils/mix-scene'

/** Glass surfaces: `default` follows the system's reduced-transparency preference; `on` and `off` override it. */
export type TransparencyMode = 'default' | 'on' | 'off'
export type DropletVariant = 'liquid' | 'clay' | 'minimal'
const transparencyModes: readonly TransparencyMode[] = ['default', 'on', 'off']
const APPLE_ICON_SIZES = [120, 152, 167, 180] as const
const THEME_COLORS_KEY = 'openfy-theme-colors'
/** Read by the boot script in nuxt.config.ts before first paint. */
const PALETTE_CACHE_KEY = 'openfy-theme-palette'
const PALETTE_STYLE_ID = 'openfy-palette'

export const useAppearanceStore = defineStore('appearance', () => {
  const effects = ref(true)
  /** Screen transitions, control motion, and micro-interactions (respects prefers-reduced-motion). */
  const motionUi = ref(true)
  /** Narrow expanded player: artwork first; the lyrics view is a remembered choice per device. */
  const immersiveLyrics = ref(false)
  /** Desktop Big Picture: replace the cover with the album's looping video when it has one. */
  const motionArt = ref(true)
  /** Big Picture type, per device (`classic` | `scenes`); unknown stored values fall back to classic. */
  const bigPictureStyle = ref<BigPictureStyle>('classic')
  /** Crossfade/AutoMix scene arrangement, per device (`pair` | `diagonal` | `stacked`); unknown stored values fall back to pair. */
  const mixLayout = ref<MixArrangement>('pair')
  const transparency = ref<TransparencyMode>('default')
  /** Visual theme and colour mode, per device. Clásico Oscuro keeps the :root values of main.css (no attributes). */
  const theme = ref<ThemeId>(DEFAULT_THEME)
  const themeMode = ref<ThemeMode>(DEFAULT_THEME_MODE)
  /** The colour each coloured style remembers (shared/utils/theme-colors.ts); missing styles use Lila. */
  const themeColors = ref<ThemeColors>({})
  /** Per-device logo and font preferences. */
  const logo = ref<LogoChoice>(DEFAULT_LOGO)
  const customLogoDataUrl = ref<string | null>(null)
  const font = ref<FontChoice>(DEFAULT_FONT)
  const customFonts = ref<CustomFontMeta[]>([])
  const brandingNotice = ref('')
  const systemDarkQuery = import.meta.client ? matchMedia('(prefers-color-scheme: dark)') : undefined
  const systemDark = ref(systemDarkQuery?.matches ?? true)
  const systemReducedMotionQuery = import.meta.client ? matchMedia('(prefers-reduced-motion: reduce)') : undefined
  const systemReducedMotion = ref(systemReducedMotionQuery?.matches ?? false)

  if (import.meta.client) {
    try { const saved = localStorage.getItem('openfy-transparency') as TransparencyMode | null; if (saved && transparencyModes.includes(saved)) transparency.value = saved } catch {}
    try { motionArt.value = localStorage.getItem('openfy-motion-art') !== 'off' } catch {}
    try { bigPictureStyle.value = normalizeBigPictureStyle(localStorage.getItem('openfy-big-picture-style')) } catch {}
    try { mixLayout.value = mixParseArrangement(localStorage.getItem('openfy-mix-layout')) } catch {}
    try { localStorage.removeItem('openfy-new-design') } catch {}
    try { effects.value = localStorage.getItem('openfy-motion') !== 'off' } catch {}
    try { motionUi.value = localStorage.getItem('openfy-motion-ui') !== 'off' } catch {}
    try { immersiveLyrics.value = localStorage.getItem('openfy-immersive-lyrics') === 'on' } catch {}
    try { const saved = migrateThemeId(localStorage.getItem('openfy-theme'), 'web'); if (isThemeId(saved)) theme.value = saved } catch {}
    try { themeColors.value = normalizeThemeColors(localStorage.getItem(THEME_COLORS_KEY)) } catch {}
    try { const saved = localStorage.getItem('openfy-theme-mode'); if (isThemeMode(saved)) themeMode.value = saved } catch {}
    try { logo.value = normalizeLogoChoice(localStorage.getItem('openfy-logo')) } catch {}
    try {
      const savedPreview = localStorage.getItem(CUSTOM_LOGO_STORAGE_KEY)
      if (savedPreview && savedPreview.startsWith('data:image/')) customLogoDataUrl.value = savedPreview
    } catch {}
    try { font.value = normalizeWebFontChoice(localStorage.getItem('openfy-font')) } catch {}
  }

  const effectiveMotionUi = computed(() => motionUi.value && !systemReducedMotion.value)
  const isLiquid = computed(() => isLiquidTheme(theme.value))
  const themeSurface = computed(() => themeById(theme.value).surface ?? 'liquid')
  const dropletVariant = computed<DropletVariant | null>(() => {
    if (!effectiveMotionUi.value) return null
    const surface = themeSurface.value
    return surface === 'liquid' || surface === 'clay' || surface === 'minimal' ? surface : null
  })
  const resolvedMode = computed<ResolvedMode>(() => resolveMode(theme.value, themeMode.value, systemDark.value))
  /** The palette shown now (Clásico as defined; a coloured style recoloured to its colour). */
  const palette = computed(() => themePalette(theme.value, resolvedMode.value, 'web', themeColors.value))
  /** The colour of the active style, or null for Clásico. */
  const themeColor = computed<ColorChoice | null>(() => isColorTheme(theme.value) ? colorChoiceFor(themeColors.value, theme.value) : null)
  /** True when a custom colour had to be corrected for contrast (the notice is never shown for presets). */
  const themeColorAdjusted = computed(() => !!themeColor.value && 'custom' in themeColor.value && palette.value.adjusted)
  function setThemeColor(style: PaletteStyle, choice: ColorChoice) {
    const normalized = normalizeColorChoice(choice)
    if (!normalized) return
    themeColors.value = { ...themeColors.value, [style]: normalized }
  }
  const logoSeed = computed(() => isColorTheme(theme.value) ? palette.value.seed : undefined)
  const resolvedLogo = computed(() => resolveWebLogo(logo.value, theme.value, resolvedMode.value, customLogoDataUrl.value, logoSeed.value))
  const logoUrl = computed(() => resolvedLogo.value.logoUrl)

  function apply() {
    if (!import.meta.client) return
    document.documentElement.classList.toggle('reduce-motion', !effects.value)
    try { localStorage.setItem('openfy-motion', effects.value ? 'on' : 'off') } catch {}
  }
  watch(effects, apply, { immediate: true, flush: 'sync' })

  systemReducedMotionQuery?.addEventListener('change', event => { systemReducedMotion.value = event.matches })
  function applyMotionUi() {
    if (!import.meta.client) return
    document.documentElement.dataset.motionUi = effectiveMotionUi.value ? 'on' : 'off'
  }
  watch(effectiveMotionUi, applyMotionUi, { immediate: true, flush: 'sync' })
  watch(motionUi, value => { try { localStorage.setItem('openfy-motion-ui', value ? 'on' : 'off') } catch {} })

  // Windows without activation cannot turn transparency on, so the setting can force the glass regardless.
  const systemReduced = import.meta.client ? matchMedia('(prefers-reduced-transparency: reduce)') : undefined
  function applyTransparency() {
    if (!import.meta.client) return
    const off = transparency.value === 'off' || (transparency.value === 'default' && !!systemReduced?.matches)
    document.documentElement.classList.toggle('transparency-off', off)
  }
  systemReduced?.addEventListener('change', applyTransparency)
  watch(transparency, value => {
    applyTransparency()
    try { if (value === 'default') localStorage.removeItem('openfy-transparency'); else localStorage.setItem('openfy-transparency', value) } catch {}
  }, { immediate: true, flush: 'sync' })

  // "Sistema" follows the operating system while the app is open.
  systemDarkQuery?.addEventListener('change', event => { systemDark.value = event.matches })
  function applyTheme() {
    if (!import.meta.client) return
    const root = document.documentElement
    if (theme.value === 'classic' && resolvedMode.value === 'dark') { delete root.dataset.theme; delete root.dataset.mode }
    else { root.dataset.theme = theme.value; root.dataset.mode = resolvedMode.value }
    if (isLiquid.value) root.dataset.surface = 'liquid'
    else delete root.dataset.surface
    applyPalette()
    document.querySelector('meta[name="theme-color"]')?.setAttribute('content', palette.value.tokens.bg)
    document.querySelector('meta[name="color-scheme"]')?.setAttribute('content', resolvedMode.value)
    // Light themes need dark status-bar glyphs on iPhone; read by iOS when the PWA starts (pending a physical-iPhone check).
    document.querySelector('meta[name="apple-mobile-web-app-status-bar-style"]')?.setAttribute('content', resolvedMode.value === 'light' ? 'default' : 'black-translucent')
  }
  // A coloured style other than Lila adds one <style> block that overrides the generated Lila tokens on :root; descendant
  // overrides in the style layers (tinted pages, immersive player) still win. Both modes are cached for the boot script.
  function applyPalette() {
    const id = theme.value
    const recoloured = isColorTheme(id) && palette.value.seed !== LILAC_SEED
    let tag = document.getElementById(PALETTE_STYLE_ID) as HTMLStyleElement | null
    if (!recoloured) {
      tag?.remove()
      try { localStorage.removeItem(PALETTE_CACHE_KEY) } catch {}
      return
    }
    // `:root:root` outranks the generated Lila block whatever the order of <style>/<link> in <head> (the boot script injects it early).
    const scoped = (mode: ResolvedMode) => paletteCss(id, mode, themeColors.value).replace(/^:root/, ':root:root')
    const css = scoped(resolvedMode.value)
    if (!tag) { tag = document.createElement('style'); tag.id = PALETTE_STYLE_ID; document.head.appendChild(tag) }
    if (tag.textContent !== css) tag.textContent = css
    try {
      const modes = themeById(id).modes
      const cache = Object.fromEntries(modes.map(mode => [mode, { css: mode === resolvedMode.value ? css : scoped(mode), bg: themePalette(id, mode, 'web', themeColors.value).tokens.bg }]))
      localStorage.setItem(PALETTE_CACHE_KEY, JSON.stringify({ theme: id, ...cache }))
    } catch {}
  }
  watch([theme, resolvedMode, themeColors], applyTheme, { immediate: true, flush: 'sync', deep: true })
  watch(themeColors, value => { try { localStorage.setItem(THEME_COLORS_KEY, JSON.stringify(value)) } catch {} }, { deep: true })
  // Another tab changed the style or its colours: follow it, so this tab never rewrites the first-paint cache with stale colours.
  if (import.meta.client) window.addEventListener('storage', (event) => {
    if (event.key === THEME_COLORS_KEY) {
      const next = normalizeThemeColors(event.newValue)
      if (JSON.stringify(next) !== JSON.stringify(themeColors.value)) themeColors.value = next
    }
    else if (event.key === 'openfy-theme') { const next = migrateThemeId(event.newValue, 'web'); if (isThemeId(next) && next !== theme.value) theme.value = next }
    else if (event.key === 'openfy-theme-mode' && isThemeMode(event.newValue) && event.newValue !== themeMode.value) themeMode.value = event.newValue
  })
  watch(theme, value => { try { localStorage.setItem('openfy-theme', value) } catch {} })
  watch(themeMode, value => { try { localStorage.setItem('openfy-theme-mode', value) } catch {} })
  watch(immersiveLyrics, value => { try { localStorage.setItem('openfy-immersive-lyrics', value ? 'on' : 'off') } catch {} })
  watch(motionArt, value => { try { localStorage.setItem('openfy-motion-art', value ? 'on' : 'off') } catch {} })
  watch(bigPictureStyle, value => {
    const normalized = normalizeBigPictureStyle(value)
    if (normalized !== value) { bigPictureStyle.value = normalized; return }
    try { localStorage.setItem('openfy-big-picture-style', normalized) } catch {}
  })
  function setMixLayout(value: unknown) {
    mixLayout.value = mixParseArrangement(value)
  }
  watch(mixLayout, value => {
    const normalized = mixParseArrangement(value)
    if (normalized !== value) { mixLayout.value = normalized; return }
    try { localStorage.setItem('openfy-mix-layout', normalized) } catch {}
  })

  function applyLogo() {
    if (!import.meta.client) return
    const current = resolvedLogo.value
    ;(window as { __openfyBootLogo?: string }).__openfyBootLogo = current.logoUrl
    // The colour logo is a data: SVG; cache it for the boot script so the splash shows it before hydration.
    try {
      if (current.faviconUrl.startsWith('data:image/svg+xml')) localStorage.setItem('openfy-logo-color', JSON.stringify({ theme: theme.value, mode: resolvedMode.value, url: current.faviconUrl }))
      else localStorage.removeItem('openfy-logo-color')
    } catch {}
    const iconTag = document.querySelector<HTMLLinkElement>('link[rel="icon"]')
    if (iconTag) {
      iconTag.href = current.faviconUrl
      iconTag.type = current.isCustom ? 'image/png' : 'image/svg+xml'
    }
    // Apple touch icons and the web manifest stay on the static PNGs per platform policy.
    const appleTags = document.querySelectorAll<HTMLLinkElement>('link[rel="apple-touch-icon"]')
    const baseDir = current.officialId === 'classic' ? '/icons' : `/icons/${current.officialId}`
    for (const tag of appleTags) {
      const sizes = tag.getAttribute('sizes') || ''
      if (current.isCustom && customLogoDataUrl.value) {
        tag.href = customLogoDataUrl.value
        continue
      }
      const matched = APPLE_ICON_SIZES.find(size => sizes === `${size}x${size}`)
      tag.href = matched ? `${baseDir}/apple-touch-icon-${matched}.png` : `${baseDir}/apple-touch-icon.png`
    }
    const secure = location.protocol === 'https:' ? '; Secure' : ''
    try { document.cookie = `openfy-logo=${encodeURIComponent(current.manifestLogo)}; Path=/; Max-Age=315360000; SameSite=Lax${secure}` } catch {}
  }
  watch(resolvedLogo, applyLogo, { immediate: true, flush: 'sync' })
  watch(logo, value => {
    const normalized = normalizeLogoChoice(value)
    if (normalized !== value) { logo.value = normalized; return }
    try { localStorage.setItem('openfy-logo', normalized) } catch {}
  })

  function applyFont() {
    if (!import.meta.client) return
    const choice = normalizeWebFontChoice(font.value)
    const stack = webFontStack(choice)
    const root = document.documentElement
    root.style.setProperty('--font-sans', stack)
    root.dataset.fontPreset = customFontIdFromChoice(choice) ? 'user' : choice
  }
  watch(font, value => {
    const normalized = normalizeWebFontChoice(value)
    if (normalized !== value) { font.value = normalized; return }
    applyFont()
    try { localStorage.setItem('openfy-font', normalized) } catch {}
  }, { immediate: true, flush: 'sync' })

  return {
    effects,
    motionUi,
    effectiveMotionUi,
    immersiveLyrics,
    motionArt,
    bigPictureStyle,
    mixLayout,
    setMixLayout,
    transparency,
    theme,
    themeMode,
    themeColors,
    themeColor,
    themeColorAdjusted,
    palette,
    setThemeColor,
    systemDark,
    resolvedMode,
    isLiquid,
    themeSurface,
    dropletVariant,
    logo,
    customLogoDataUrl,
    resolvedLogo,
    logoUrl,
    font,
    customFonts,
    brandingNotice,
  }
})

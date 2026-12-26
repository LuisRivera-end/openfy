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
import {
  DEFAULT_ECLIPSE_3D,
  DEFAULT_SCENES_COLOR_GRADE,
  SCENES_STUDIO_PRESETS,
  WEB_SCENES,
  bigPictureSceneChoice,
  bigPictureSceneMode as normalizeBigPictureSceneMode,
  computeHarmonicSecondaryHex,
  normalizeScenePool,
  normalizeScenesAtmosphere,
  normalizeScenesBlendBalance,
  normalizeScenesBlendMode,
  normalizeScenesColorIntensity,
  normalizeScenesColorMode,
  normalizeScenesColorPreset,
  normalizeScenesHex,
  normalizeScenesHudStyle,
  normalizeScenesHueShift,
  normalizeScenesLayout,
  normalizeScenesMotionSpeed,
  normalizeScenesMotionStyle,
  normalizeScenesTypography,
  normalizeWebScene,
  supportsEclipse3D,
  type BigPictureSceneChoice,
  type BigPictureSceneMode,
  type ScenesAtmosphere,
  type ScenesBlendMode,
  type ScenesColorGrade,
  type ScenesColorIntensity,
  type ScenesColorMode,
  type ScenesColorPresetId,
  type ScenesHarmony,
  type ScenesHudStyle,
  type ScenesLayout,
  type ScenesMotionSpeed,
  type ScenesMotionStyle,
  type ScenesStudioPresetId,
  type ScenesTypography,
  type WebSceneName,
} from '../lib/scenes-palette'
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
  /** Big Picture «Escenas» scene override, per device (`auto` or a specific WebGL scene, kept synced for backward compat). */
  const bigPictureScene = ref<BigPictureSceneChoice>('auto')
  /** Big Picture «Escenas» scene rotation mode, per device (`auto` | `single` | `custom`). */
  const bigPictureSceneMode = ref<BigPictureSceneMode>('auto')
  /** Big Picture «Escenas» locked scene used when `bigPictureSceneMode === 'single'`. */
  const bigPictureSingleScene = ref<WebSceneName>('aurora')
  /** Big Picture «Escenas» active scene subset used when `bigPictureSceneMode === 'custom'` (never empty). */
  const bigPictureScenePool = ref<WebSceneName[]>([...WEB_SCENES])
  /** Big Picture «Escenas» context line whisper beneath the kinetic word stack. */
  const scenesContextLine = ref(true)
  /** Big Picture «Escenas» Creative Studio blending, color grading, layout, typography, and motion settings. */
  const scenesBlendMode = ref<ScenesBlendMode>('none')
  const scenesBlendScene = ref<WebSceneName>('orbit')
  const scenesBlendBalance = ref(0.45)
  const scenesColorMode = ref<ScenesColorMode>(DEFAULT_SCENES_COLOR_GRADE.mode)
  const scenesColorPreset = ref<ScenesColorPresetId>(DEFAULT_SCENES_COLOR_GRADE.preset)
  const scenesCustomPrimary = ref(DEFAULT_SCENES_COLOR_GRADE.customPrimary)
  const scenesCustomSecondary = ref(DEFAULT_SCENES_COLOR_GRADE.customSecondary)
  const scenesColorIntensity = ref<ScenesColorIntensity>(DEFAULT_SCENES_COLOR_GRADE.intensity)
  const scenesHueShift = ref(DEFAULT_SCENES_COLOR_GRADE.hueShift)
  const scenesAtmosphere = ref<ScenesAtmosphere>(DEFAULT_SCENES_COLOR_GRADE.atmosphere)
  const scenesLayout = ref<ScenesLayout>('editorial')
  const scenesTypography = ref<ScenesTypography>('display')
  const scenesMotionStyle = ref<ScenesMotionStyle>('fluid')
  const scenesMotionSpeed = ref<ScenesMotionSpeed>('normal')
  const scenesHudStyle = ref<ScenesHudStyle>('glass')
  const scenesHudInIdle = ref(true)
  const scenesEclipse3D = ref(DEFAULT_ECLIPSE_3D)
  const eclipseAvailable = computed(() => supportsEclipse3D(
    bigPictureSceneMode.value, bigPictureSingleScene.value, scenesBlendMode.value, scenesBlendScene.value,
  ))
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
    try {
      const savedChoice = bigPictureSceneChoice(localStorage.getItem('openfy-big-picture-scene'))
      const savedSingleRaw = localStorage.getItem('openfy-big-picture-single-scene')
      const rawMode = localStorage.getItem('openfy-big-picture-scene-mode')
      if (savedSingleRaw !== null) bigPictureSingleScene.value = normalizeWebScene(savedSingleRaw, 'aurora')
      else if (savedChoice !== 'auto') bigPictureSingleScene.value = savedChoice
      if (rawMode === null) {
        bigPictureSceneMode.value = savedChoice !== 'auto' ? 'single' : 'auto'
      } else {
        bigPictureSceneMode.value = normalizeBigPictureSceneMode(rawMode)
        if (bigPictureSceneMode.value === 'single' && savedChoice !== 'auto') bigPictureSingleScene.value = savedChoice
      }
      bigPictureScene.value = bigPictureSceneMode.value === 'single' ? bigPictureSingleScene.value : 'auto'
    } catch {}
    try { bigPictureScenePool.value = normalizeScenePool(localStorage.getItem('openfy-big-picture-scene-pool')) } catch {}
    try { scenesContextLine.value = localStorage.getItem('openfy-scenes-context-line') !== 'off' } catch {}
    try { scenesBlendMode.value = normalizeScenesBlendMode(localStorage.getItem('openfy-scenes-blend-mode')) } catch {}
    try { scenesBlendScene.value = normalizeWebScene(localStorage.getItem('openfy-scenes-blend-scene'), 'orbit') } catch {}
    try {
      const raw = localStorage.getItem('openfy-scenes-blend-balance')
      if (raw !== null) scenesBlendBalance.value = normalizeScenesBlendBalance(Number(raw))
    } catch {}
    try { scenesColorMode.value = normalizeScenesColorMode(localStorage.getItem('openfy-scenes-color-mode')) } catch {}
    try { scenesColorPreset.value = normalizeScenesColorPreset(localStorage.getItem('openfy-scenes-color-preset')) } catch {}
    try { scenesCustomPrimary.value = normalizeScenesHex(localStorage.getItem('openfy-scenes-custom-primary'), DEFAULT_SCENES_COLOR_GRADE.customPrimary) } catch {}
    try { scenesCustomSecondary.value = normalizeScenesHex(localStorage.getItem('openfy-scenes-custom-secondary'), DEFAULT_SCENES_COLOR_GRADE.customSecondary) } catch {}
    try { scenesColorIntensity.value = normalizeScenesColorIntensity(localStorage.getItem('openfy-scenes-color-intensity')) } catch {}
    try {
      const raw = localStorage.getItem('openfy-scenes-hue-shift')
      if (raw !== null) scenesHueShift.value = normalizeScenesHueShift(Number(raw))
    } catch {}
    try { scenesAtmosphere.value = normalizeScenesAtmosphere(localStorage.getItem('openfy-scenes-atmosphere')) } catch {}
    try { scenesLayout.value = normalizeScenesLayout(localStorage.getItem('openfy-scenes-layout')) } catch {}
    try { scenesTypography.value = normalizeScenesTypography(localStorage.getItem('openfy-scenes-typography')) } catch {}
    try { scenesMotionStyle.value = normalizeScenesMotionStyle(localStorage.getItem('openfy-scenes-motion-style')) } catch {}
    try { scenesMotionSpeed.value = normalizeScenesMotionSpeed(localStorage.getItem('openfy-scenes-motion-speed')) } catch {}
    try { scenesHudStyle.value = normalizeScenesHudStyle(localStorage.getItem('openfy-scenes-hud-style')) } catch {}
    try { scenesEclipse3D.value = localStorage.getItem('openfy-scenes-eclipse-3d') === 'on' } catch {}
    try { scenesHudInIdle.value = localStorage.getItem('openfy-scenes-hud-idle') !== 'off' } catch {}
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
  let syncingBigPictureScene = false
  function persistBigPictureSceneState() {
    try { localStorage.setItem('openfy-big-picture-scene-mode', bigPictureSceneMode.value) } catch {}
    try { localStorage.setItem('openfy-big-picture-single-scene', bigPictureSingleScene.value) } catch {}
    try { localStorage.setItem('openfy-big-picture-scene', bigPictureSceneMode.value === 'single' ? bigPictureSingleScene.value : 'auto') } catch {}
    if (bigPictureSceneMode.value === 'custom') {
      try { localStorage.setItem('openfy-big-picture-scene-pool', JSON.stringify(normalizeScenePool(bigPictureScenePool.value))) } catch {}
    }
  }
  watch(bigPictureScene, value => {
    const normalized = bigPictureSceneChoice(value)
    if (normalized !== value) { bigPictureScene.value = normalized; return }
    if (syncingBigPictureScene) return
    syncingBigPictureScene = true
    try {
      if (normalized === 'auto') {
        bigPictureSceneMode.value = 'auto'
      } else {
        bigPictureSingleScene.value = normalized
        bigPictureSceneMode.value = 'single'
      }
    } finally {
      syncingBigPictureScene = false
    }
    persistBigPictureSceneState()
  }, { flush: 'sync' })
  watch([bigPictureSceneMode, bigPictureSingleScene], ([mode, single]) => {
    const normalizedMode = normalizeBigPictureSceneMode(mode)
    const normalizedSingle = normalizeWebScene(single, 'aurora')
    if (normalizedMode !== mode) { bigPictureSceneMode.value = normalizedMode; return }
    if (normalizedSingle !== single) { bigPictureSingleScene.value = normalizedSingle; return }
    if (!syncingBigPictureScene) {
      syncingBigPictureScene = true
      try {
        bigPictureScene.value = normalizedMode === 'single' ? normalizedSingle : 'auto'
      } finally {
        syncingBigPictureScene = false
      }
    }
    persistBigPictureSceneState()
  }, { flush: 'sync' })
  watch(bigPictureScenePool, value => {
    const normalized = normalizeScenePool(value)
    if (normalized.length !== value.length || normalized.some((scene, i) => scene !== value[i])) {
      bigPictureScenePool.value = normalized
      return
    }
    try { localStorage.setItem('openfy-big-picture-scene-pool', JSON.stringify(normalized)) } catch {}
  }, { deep: true })
  function setBigPictureSceneMode(mode: BigPictureSceneMode) {
    bigPictureSceneMode.value = normalizeBigPictureSceneMode(mode)
  }
  function selectSingleBigPictureScene(scene: WebSceneName) {
    bigPictureSingleScene.value = normalizeWebScene(scene, 'aurora')
    bigPictureSceneMode.value = 'single'
  }
  function toggleBigPictureSceneInPool(scene: WebSceneName) {
    const normalized = normalizeWebScene(scene, 'aurora')
    const current = normalizeScenePool(bigPictureScenePool.value)
    if (current.includes(normalized)) {
      if (current.length <= 1) return
      bigPictureScenePool.value = current.filter(item => item !== normalized)
    } else {
      const next = new Set([...current, normalized])
      bigPictureScenePool.value = WEB_SCENES.filter(item => next.has(item))
    }
  }
  function selectAllBigPictureScenes() {
    bigPictureScenePool.value = [...WEB_SCENES]
  }
  watch(scenesContextLine, value => { try { localStorage.setItem('openfy-scenes-context-line', value ? 'on' : 'off') } catch {} }, { flush: 'sync' })
  watch(scenesBlendMode, value => {
    const normalized = normalizeScenesBlendMode(value)
    if (normalized !== value) { scenesBlendMode.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-blend-mode', normalized) } catch {}
  }, { flush: 'sync' })
  watch(scenesBlendScene, value => {
    const normalized = normalizeWebScene(value, 'orbit')
    if (normalized !== value) { scenesBlendScene.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-blend-scene', normalized) } catch {}
  }, { flush: 'sync' })
  watch(scenesBlendBalance, value => {
    const normalized = normalizeScenesBlendBalance(value)
    if (normalized !== value) { scenesBlendBalance.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-blend-balance', String(normalized)) } catch {}
  }, { flush: 'sync' })
  watch(scenesColorMode, value => {
    const normalized = normalizeScenesColorMode(value)
    if (normalized !== value) { scenesColorMode.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-color-mode', normalized) } catch {}
  }, { flush: 'sync' })
  watch(scenesColorPreset, value => {
    const normalized = normalizeScenesColorPreset(value)
    if (normalized !== value) { scenesColorPreset.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-color-preset', normalized) } catch {}
  }, { flush: 'sync' })
  watch(scenesCustomPrimary, value => {
    const normalized = normalizeScenesHex(value, DEFAULT_SCENES_COLOR_GRADE.customPrimary)
    if (normalized !== value) { scenesCustomPrimary.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-custom-primary', normalized) } catch {}
  }, { flush: 'sync' })
  watch(scenesCustomSecondary, value => {
    const normalized = normalizeScenesHex(value, DEFAULT_SCENES_COLOR_GRADE.customSecondary)
    if (normalized !== value) { scenesCustomSecondary.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-custom-secondary', normalized) } catch {}
  }, { flush: 'sync' })
  watch(scenesColorIntensity, value => {
    const normalized = normalizeScenesColorIntensity(value)
    if (normalized !== value) { scenesColorIntensity.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-color-intensity', normalized) } catch {}
  }, { flush: 'sync' })
  watch(scenesHueShift, value => {
    const normalized = normalizeScenesHueShift(value)
    if (normalized !== value) { scenesHueShift.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-hue-shift', String(normalized)) } catch {}
  }, { flush: 'sync' })
  watch(scenesAtmosphere, value => {
    const normalized = normalizeScenesAtmosphere(value)
    if (normalized !== value) { scenesAtmosphere.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-atmosphere', normalized) } catch {}
  }, { flush: 'sync' })
  watch(scenesLayout, value => {
    const normalized = normalizeScenesLayout(value)
    if (normalized !== value) { scenesLayout.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-layout', normalized) } catch {}
  }, { flush: 'sync' })
  watch(scenesTypography, value => {
    const normalized = normalizeScenesTypography(value)
    if (normalized !== value) { scenesTypography.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-typography', normalized) } catch {}
  }, { flush: 'sync' })
  watch(scenesMotionStyle, value => {
    const normalized = normalizeScenesMotionStyle(value)
    if (normalized !== value) { scenesMotionStyle.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-motion-style', normalized) } catch {}
  }, { flush: 'sync' })
  watch(scenesMotionSpeed, value => {
    const normalized = normalizeScenesMotionSpeed(value)
    if (normalized !== value) { scenesMotionSpeed.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-motion-speed', normalized) } catch {}
  }, { flush: 'sync' })
  watch(scenesHudStyle, value => {
    const normalized = normalizeScenesHudStyle(value)
    if (normalized !== value) { scenesHudStyle.value = normalized; return }
    try { localStorage.setItem('openfy-scenes-hud-style', normalized) } catch {}
  }, { flush: 'sync' })
  watch(scenesEclipse3D, value => { try { localStorage.setItem('openfy-scenes-eclipse-3d', value ? 'on' : 'off') } catch {} }, { flush: 'sync' })
  watch(scenesHudInIdle, value => { try { localStorage.setItem('openfy-scenes-hud-idle', value ? 'on' : 'off') } catch {} }, { flush: 'sync' })

  const scenesColorGrade = computed<ScenesColorGrade>(() => ({
    mode: scenesColorMode.value,
    preset: scenesColorPreset.value,
    customPrimary: scenesCustomPrimary.value,
    customSecondary: scenesCustomSecondary.value,
    intensity: scenesColorIntensity.value,
    hueShift: scenesHueShift.value,
    atmosphere: scenesAtmosphere.value,
  }))
  const activeScenesStudioPreset = computed<ScenesStudioPresetId | null>(() => {
    for (const preset of SCENES_STUDIO_PRESETS) {
      if (bigPictureSceneMode.value !== preset.sceneMode) continue
      if (preset.sceneMode === 'single' && bigPictureSingleScene.value !== preset.singleScene) continue
      if (preset.sceneMode === 'custom') {
        if (bigPictureScenePool.value.length !== preset.scenePool.length) continue
        if (preset.scenePool.some((item, index) => bigPictureScenePool.value[index] !== item)) continue
      }
      if (scenesBlendMode.value !== preset.blendMode) continue
      if (preset.blendMode !== 'none' && (scenesBlendScene.value !== preset.blendScene || Math.abs(scenesBlendBalance.value - preset.blendBalance) >= 0.015)) continue
      if (scenesColorMode.value !== preset.colorMode) continue
      if (preset.colorMode === 'preset' && scenesColorPreset.value !== preset.colorPreset) continue
      if (scenesColorIntensity.value !== preset.colorIntensity) continue
      if (scenesHueShift.value !== preset.hueShift) continue
      if (scenesAtmosphere.value !== preset.atmosphere) continue
      if (scenesLayout.value !== preset.layout) continue
      if (scenesTypography.value !== preset.typography) continue
      if (scenesMotionStyle.value !== preset.motionStyle) continue
      if (scenesMotionSpeed.value !== preset.motionSpeed) continue
      if (scenesHudStyle.value !== preset.hudStyle) continue
      if (scenesContextLine.value !== preset.contextLine) continue
      return preset.id
    }
    return null
  })
  function applyScenesStudioPreset(id: ScenesStudioPresetId) {
    const preset = SCENES_STUDIO_PRESETS.find(item => item.id === id)
    if (!preset) return
    bigPictureSingleScene.value = normalizeWebScene(preset.singleScene, 'aurora')
    // Trying a single-scene look must keep the user's saved rotation intact.
    if (preset.sceneMode === 'custom') bigPictureScenePool.value = normalizeScenePool([...preset.scenePool])
    bigPictureSceneMode.value = normalizeBigPictureSceneMode(preset.sceneMode)
    scenesBlendMode.value = normalizeScenesBlendMode(preset.blendMode)
    scenesBlendScene.value = normalizeWebScene(preset.blendScene, 'orbit')
    scenesBlendBalance.value = normalizeScenesBlendBalance(preset.blendBalance)
    scenesColorMode.value = normalizeScenesColorMode(preset.colorMode)
    scenesColorPreset.value = normalizeScenesColorPreset(preset.colorPreset)
    scenesColorIntensity.value = normalizeScenesColorIntensity(preset.colorIntensity)
    scenesHueShift.value = normalizeScenesHueShift(preset.hueShift)
    scenesAtmosphere.value = normalizeScenesAtmosphere(preset.atmosphere)
    scenesLayout.value = normalizeScenesLayout(preset.layout)
    scenesTypography.value = normalizeScenesTypography(preset.typography)
    scenesMotionStyle.value = normalizeScenesMotionStyle(preset.motionStyle)
    scenesMotionSpeed.value = normalizeScenesMotionSpeed(preset.motionSpeed)
    scenesHudStyle.value = normalizeScenesHudStyle(preset.hudStyle)
    scenesContextLine.value = preset.contextLine
  }
  function applyScenesHarmony(harmony: ScenesHarmony) {
    scenesCustomSecondary.value = computeHarmonicSecondaryHex(scenesCustomPrimary.value, harmony)
    scenesColorMode.value = 'custom'
  }
  function resetScenesStudio() {
    applyScenesStudioPreset('concert')
    selectAllBigPictureScenes()
    scenesCustomPrimary.value = DEFAULT_SCENES_COLOR_GRADE.customPrimary
    scenesCustomSecondary.value = DEFAULT_SCENES_COLOR_GRADE.customSecondary
    scenesHudStyle.value = 'glass'
    scenesHudInIdle.value = true
    scenesEclipse3D.value = DEFAULT_ECLIPSE_3D
  }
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
    bigPictureScene,
    bigPictureSceneMode,
    bigPictureSingleScene,
    bigPictureScenePool,
    setBigPictureSceneMode,
    selectSingleBigPictureScene,
    toggleBigPictureSceneInPool,
    selectAllBigPictureScenes,
    scenesContextLine,
    scenesBlendMode,
    scenesBlendScene,
    scenesBlendBalance,
    scenesColorMode,
    scenesColorPreset,
    scenesCustomPrimary,
    scenesCustomSecondary,
    scenesColorIntensity,
    scenesHueShift,
    scenesAtmosphere,
    scenesLayout,
    scenesTypography,
    scenesMotionStyle,
    scenesMotionSpeed,
    scenesHudStyle,
    scenesHudInIdle,
    scenesEclipse3D,
    eclipseAvailable,
    scenesColorGrade,
    activeScenesStudioPreset,
    applyScenesStudioPreset,
    applyScenesHarmony,
    resetScenesStudio,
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

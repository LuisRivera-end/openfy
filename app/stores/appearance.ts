import { defineStore } from 'pinia'
import type { ResolvedMode, ThemeId, ThemeMode } from '../../shared/types/theme'
import { DEFAULT_THEME, DEFAULT_THEME_MODE, isLiquidTheme, isThemeId, isThemeMode, resolveMode, themeColor } from '../../shared/utils/themes'
/** Glass surfaces: `default` follows the system's reduced-transparency preference; `on` and `off` override it. */
export type TransparencyMode = 'default' | 'on' | 'off'
const transparencyModes: readonly TransparencyMode[] = ['default', 'on', 'off']
export const useAppearanceStore = defineStore('appearance', () => {
  const effects = ref(true)
  const motionUi = ref(true)
  /** Narrow expanded player: artwork first; the lyrics view is a remembered choice per device. */
  const immersiveLyrics = ref(false)
  /** Desktop Big Picture: replace the cover with the album's looping video when it has one. */
  const motionArt = ref(true)
  const transparency = ref<TransparencyMode>('default')
  /** Visual theme and colour mode, per device. Clásico Oscuro keeps the :root values of main.css (no attributes). */
  const theme = ref<ThemeId>(DEFAULT_THEME)
  const themeMode = ref<ThemeMode>(DEFAULT_THEME_MODE)
  const systemDarkQuery = import.meta.client ? matchMedia('(prefers-color-scheme: dark)') : undefined
  const systemDark = ref(systemDarkQuery?.matches ?? true)
  const systemReducedMotionQuery = import.meta.client ? matchMedia('(prefers-reduced-motion: reduce)') : undefined
  const systemReducedMotion = ref(systemReducedMotionQuery?.matches ?? false)
  if (import.meta.client) {
    try { const saved = localStorage.getItem('openfy-transparency') as TransparencyMode | null; if (saved && transparencyModes.includes(saved)) transparency.value = saved } catch {}
    try { motionArt.value = localStorage.getItem('openfy-motion-art') !== 'off' } catch {}
    try { localStorage.removeItem('openfy-new-design') } catch {}
    try { effects.value = localStorage.getItem('openfy-motion') !== 'off' } catch {}
    try { motionUi.value = localStorage.getItem('openfy-motion-ui') !== 'off' } catch {}
    try { immersiveLyrics.value = localStorage.getItem('openfy-immersive-lyrics') === 'on' } catch {}
    try { const saved = localStorage.getItem('openfy-theme'); if (isThemeId(saved)) theme.value = saved } catch {}
    try { const saved = localStorage.getItem('openfy-theme-mode'); if (isThemeMode(saved)) themeMode.value = saved } catch {}
  }
  const effectiveMotionUi = computed(() => motionUi.value && !systemReducedMotion.value)
  const isLiquid = computed(() => isLiquidTheme(theme.value))
  const resolvedMode = computed<ResolvedMode>(() => resolveMode(theme.value, themeMode.value, systemDark.value))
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
    document.querySelector('meta[name="theme-color"]')?.setAttribute('content', themeColor(theme.value, resolvedMode.value))
    document.querySelector('meta[name="color-scheme"]')?.setAttribute('content', resolvedMode.value)
    // Light themes need dark status-bar glyphs on iPhone; read by iOS when the PWA starts (pending a physical-iPhone check).
    document.querySelector('meta[name="apple-mobile-web-app-status-bar-style"]')?.setAttribute('content', resolvedMode.value === 'light' ? 'default' : 'black-translucent')
  }
  watch([theme, resolvedMode], applyTheme, { immediate: true, flush: 'sync' })
  watch(theme, value => { try { localStorage.setItem('openfy-theme', value) } catch {} })
  watch(themeMode, value => { try { localStorage.setItem('openfy-theme-mode', value) } catch {} })
  watch(immersiveLyrics, value => { try { localStorage.setItem('openfy-immersive-lyrics', value ? 'on' : 'off') } catch {} })
  watch(motionArt, value => { try { localStorage.setItem('openfy-motion-art', value ? 'on' : 'off') } catch {} })
  return { effects, motionUi, effectiveMotionUi, immersiveLyrics, motionArt, transparency, theme, themeMode, systemDark, resolvedMode, isLiquid }
})

import logosData from '../branding/logos.json'
import fontsData from '../fonts/catalog.json'
import type { FontCatalogEntry, FontChoice, LogoChoice, OfficialLogoDefinition } from '../types/branding'
import type { ResolvedMode, ThemeId } from '../types/theme'
import { LILAC_SEED, normalizeSeed } from './palette'
import { colorLogo } from './theme-colors'

const BASE_LOGO_SVG = `<svg width="512" height="512" viewBox="0 0 512 512" xmlns="http://www.w3.org/2000/svg">
  <rect width="512" height="512" rx="112" fill="#09090b"/>
  <circle cx="256" cy="256" r="155" fill="#1ed760"/>
  <circle cx="256" cy="256" r="91" fill="none" stroke="#09090b" stroke-width="18"/>
  <circle cx="256" cy="256" r="29" fill="#09090b"/>
  <path d="M304 161v111" stroke="#1ed760" stroke-width="33" stroke-linecap="round"/>
</svg>`

/** Builds the colour-tinted official Openfy SVG, matching scripts/create-icons.mjs for the Lila seed. */
export function colorLogoSvg(seed: string, resolvedMode: ResolvedMode): string {
  const colors = colorLogo(seed)
  const bg = (resolvedMode === 'light' ? colors.lightBg : colors.bg).toLowerCase()
  const accent = (resolvedMode === 'light' ? colors.lightAccent : colors.accent).toLowerCase()
  return BASE_LOGO_SVG
    .replace(/#09090b/gi, bg)
    .replace(/#1ed760/gi, accent)
}

/** Encodes the colour-tinted official SVG as a data URL for in-app marks, favicons, and boot screens. */
export function colorLogoDataUrl(seed: string, resolvedMode: ResolvedMode): string {
  return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(colorLogoSvg(seed, resolvedMode))}`
}

export const OFFICIAL_LOGOS = logosData.logos as readonly OfficialLogoDefinition[]
export const FONT_CATALOG = fontsData.fonts as readonly FontCatalogEntry[]
export const WEB_FONT_PRESETS = FONT_CATALOG.filter((entry): entry is FontCatalogEntry & { web: string } => typeof entry.web === 'string' && entry.web.length > 0)

export const DEFAULT_LOGO: LogoChoice = 'auto'
export const DEFAULT_FONT: FontChoice = 'openfy'
export const USER_FONT_PREFIX = 'custom:'
export const MAX_CUSTOM_FONT_BYTES = 20 * 1024 * 1024
export const MAX_CUSTOM_FONTS = 10
export const MAX_CUSTOM_LOGO_BYTES = 5 * 1024 * 1024

export const isOfficialLogoId = (value: unknown): value is string =>
  typeof value === 'string' && OFFICIAL_LOGOS.some(logo => logo.id === value)

export const isLogoChoice = (value: unknown): value is LogoChoice =>
  value === 'auto' || value === 'custom' || isOfficialLogoId(value)

export const normalizeLogoChoice = (value: unknown): LogoChoice =>
  isLogoChoice(value) ? value : DEFAULT_LOGO

export const officialLogoForTheme = (theme: ThemeId): OfficialLogoDefinition =>
  OFFICIAL_LOGOS.find(logo => logo.themeIds.includes(theme)) ?? OFFICIAL_LOGOS[0]!

export const officialLogoById = (id: string): OfficialLogoDefinition =>
  OFFICIAL_LOGOS.find(logo => logo.id === id) ?? OFFICIAL_LOGOS[0]!

export interface ResolvedLogoWeb {
  variant: string
  officialId: string
  isCustom: boolean
  logoUrl: string
  faviconUrl: string
  manifestLogo: string
}

export function resolveWebLogo(
  choice: LogoChoice,
  theme: ThemeId,
  resolvedMode: ResolvedMode,
  customDataUrl?: string | null,
  seed?: string | null,
): ResolvedLogoWeb {
  if (choice === 'custom' && customDataUrl) {
    return {
      variant: 'custom',
      officialId: 'classic',
      isCustom: true,
      logoUrl: customDataUrl,
      faviconUrl: customDataUrl,
      manifestLogo: 'classic',
    }
  }
  const official = choice === 'auto' || choice === 'custom'
    ? officialLogoForTheme(theme)
    : officialLogoById(choice)
  const useLight = resolvedMode === 'light' && Boolean(official.lightBg && official.lightAccent)
  const isClassic = official.id === 'classic'
  const normalizedSeed = seed ? normalizeSeed(seed) : undefined
  const svgUrl = isClassic
    ? '/icons/openfy.svg'
    : official.id === 'lilac' && normalizedSeed && normalizedSeed !== LILAC_SEED
      ? colorLogoDataUrl(normalizedSeed, resolvedMode)
      : useLight
        ? `/icons/${official.id}-light/openfy.svg`
        : `/icons/${official.id}/openfy.svg`
  return {
    variant: useLight ? `${official.id}-light` : official.id,
    officialId: official.id,
    isCustom: false,
    logoUrl: svgUrl,
    faviconUrl: svgUrl,
    manifestLogo: official.id,
  }
}

/**
 * Resolves the in-app sidebar logo while a tinted page (artist or album) overrides the chrome palette.
 * Explicit `classic` and imported `custom` logos stay untouched; `auto` and `lilac` follow the page tint
 * in dark mode because tinted page chrome is always dark.
 */
export function resolveChromeWebLogo(
  base: ResolvedLogoWeb,
  choice: LogoChoice,
  pageTintHex?: string | null,
): ResolvedLogoWeb {
  const normalizedTint = pageTintHex ? normalizeSeed(pageTintHex) : undefined
  if (!normalizedTint || base.isCustom || choice === 'classic') return base
  const svgUrl = colorLogoDataUrl(normalizedTint, 'dark')
  return {
    variant: 'tinted',
    officialId: 'lilac',
    isCustom: false,
    logoUrl: svgUrl,
    faviconUrl: svgUrl,
    manifestLogo: base.manifestLogo,
  }
}

export const isCustomFontChoice = (value: unknown): value is string =>
  typeof value === 'string' && /^custom:[a-f0-9]{16}$/.test(value)

export const customFontIdFromChoice = (value: string): string | null =>
  isCustomFontChoice(value) ? value.slice(USER_FONT_PREFIX.length) : null

export const isWebFontPreset = (value: unknown): value is string =>
  typeof value === 'string' && WEB_FONT_PRESETS.some(entry => entry.id === value)

export const isFontChoice = (value: unknown): value is FontChoice =>
  isWebFontPreset(value) || isCustomFontChoice(value)

export function normalizeWebFontChoice(value: unknown): FontChoice {
  return isFontChoice(value) ? value : DEFAULT_FONT
}

export const OPENFY_FALLBACK_STACK = FONT_CATALOG.find(entry => entry.id === DEFAULT_FONT)!.web!

export function webFontStack(choice: FontChoice): string {
  const customId = customFontIdFromChoice(choice)
  if (customId) return `"openfy-user-${customId}", ${OPENFY_FALLBACK_STACK}`
  return WEB_FONT_PRESETS.find(entry => entry.id === choice)?.web ?? OPENFY_FALLBACK_STACK
}

export function buildWebManifest(cookieLogo?: string | null) {
  const official = isOfficialLogoId(cookieLogo) ? officialLogoById(cookieLogo) : officialLogoById('classic')
  const base = official.id === 'classic' ? '/icons' : `/icons/${official.id}`
  return {
    id: '/',
    name: 'Openfy',
    short_name: 'Openfy',
    lang: 'es',
    description: 'Tu música, contigo.',
    theme_color: '#09090b',
    background_color: '#09090b',
    display: 'standalone',
    start_url: '/',
    scope: '/',
    icons: [
      { src: `${base}/icon-192.png`, sizes: '192x192', type: 'image/png' },
      { src: `${base}/icon-512.png`, sizes: '512x512', type: 'image/png', purpose: 'any' },
      { src: `${base}/icon-1024.png`, sizes: '1024x1024', type: 'image/png', purpose: 'any' },
      { src: `${base}/maskable-512.png`, sizes: '512x512', type: 'image/png', purpose: 'maskable' },
    ],
  }
}

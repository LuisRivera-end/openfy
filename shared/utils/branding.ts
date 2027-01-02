import fontsData from '../fonts/catalog.json'
import type { FontCatalogEntry, FontChoice } from '../types/branding'
import type { ResolvedMode, ThemeId } from '../types/theme'
import { normalizeSeed } from './palette'
import { isColorTheme } from './themes'
import { colorLogo } from './theme-colors'

const BASE_LOGO_SVG = `<svg width="512" height="512" viewBox="0 0 512 512" xmlns="http://www.w3.org/2000/svg">
  <rect width="512" height="512" rx="112" fill="#09090b"/>
  <circle cx="256" cy="256" r="155" fill="#1ed760"/>
  <circle cx="256" cy="256" r="91" fill="none" stroke="#09090b" stroke-width="18"/>
  <circle cx="256" cy="256" r="29" fill="#09090b"/>
  <path d="M304 161v111" stroke="#1ed760" stroke-width="33" stroke-linecap="round"/>
</svg>`

/** Builds the Openfy SVG tinted with a style colour. */
export function colorLogoSvg(seed: string, resolvedMode: ResolvedMode): string {
  const colors = colorLogo(seed)
  const bg = (resolvedMode === 'light' ? colors.lightBg : colors.bg).toLowerCase()
  const accent = (resolvedMode === 'light' ? colors.lightAccent : colors.accent).toLowerCase()
  return BASE_LOGO_SVG
    .replace(/#09090b/gi, bg)
    .replace(/#1ed760/gi, accent)
}

/** Encodes the colour-tinted SVG as a data URL for in-app marks, favicons, and boot screens. */
export function colorLogoDataUrl(seed: string, resolvedMode: ResolvedMode): string {
  return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(colorLogoSvg(seed, resolvedMode))}`
}

export const FONT_CATALOG = fontsData.fonts as readonly FontCatalogEntry[]
export const WEB_FONT_PRESETS = FONT_CATALOG.filter((entry): entry is FontCatalogEntry & { web: string } => typeof entry.web === 'string' && entry.web.length > 0)

export const DEFAULT_FONT: FontChoice = 'openfy'
export const USER_FONT_PREFIX = 'custom:'
export const MAX_CUSTOM_FONT_BYTES = 20 * 1024 * 1024
export const MAX_CUSTOM_FONTS = 10

export const CLASSIC_LOGO_URL = '/icons/openfy.svg'

/** The mark shown inside Openfy: green in Clásico, tinted with the style colour everywhere else. */
export function resolveWebLogo(theme: ThemeId, resolvedMode: ResolvedMode, seed?: string | null): string {
  const normalized = isColorTheme(theme) && seed ? normalizeSeed(seed) : undefined
  return normalized ? colorLogoDataUrl(normalized, resolvedMode) : CLASSIC_LOGO_URL
}

/** The sidebar mark while an artist or album page tints the chrome, which is always dark. */
export function resolveChromeWebLogo(base: string, pageTintHex?: string | null): string {
  const tint = pageTintHex ? normalizeSeed(pageTintHex) : undefined
  return tint ? colorLogoDataUrl(tint, 'dark') : base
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

/** Icons outside Openfy cannot follow the style colour, so they always use the original mark. */
export function buildWebManifest() {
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
      { src: '/icons/icon-192.png', sizes: '192x192', type: 'image/png' },
      { src: '/icons/icon-512.png', sizes: '512x512', type: 'image/png', purpose: 'any' },
      { src: '/icons/icon-1024.png', sizes: '1024x1024', type: 'image/png', purpose: 'any' },
      { src: '/icons/maskable-512.png', sizes: '512x512', type: 'image/png', purpose: 'maskable' },
    ],
  }
}

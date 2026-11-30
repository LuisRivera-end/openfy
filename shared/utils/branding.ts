import logosData from '../branding/logos.json'
import fontsData from '../fonts/catalog.json'
import type { FontCatalogEntry, FontChoice, LogoChoice, OfficialLogoDefinition } from '../types/branding'
import type { ResolvedMode, ThemeId } from '../types/theme'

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
  const svgUrl = isClassic
    ? '/icons/openfy.svg'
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

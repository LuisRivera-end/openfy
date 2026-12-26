import { albumDominant } from '../../shared/utils/album-tint'
import { AMBIENT, ambientLuma, gradeAmbient } from '../../shared/utils/ambient'
import { fnv1a } from '../../shared/utils/kinetic'

export const WEB_SCENES = [
  'aurora',
  'relief',
  'contours',
  'nebula',
  'prism',
  'horizon',
  'caustics',
  'orbit',
  'velvet',
] as const
export type WebSceneName = typeof WEB_SCENES[number]

export const BIG_PICTURE_SCENE_MODES = ['auto', 'single', 'custom'] as const
export type BigPictureSceneMode = typeof BIG_PICTURE_SCENE_MODES[number]
export type BigPictureSceneChoice = 'auto' | WebSceneName

export const SCENES_BLEND_MODES = ['none', 'screen', 'veil', 'duet'] as const
export type ScenesBlendMode = typeof SCENES_BLEND_MODES[number]

export const SCENES_COLOR_MODES = ['album', 'preset', 'custom'] as const
export type ScenesColorMode = typeof SCENES_COLOR_MODES[number]

export const SCENES_COLOR_PRESETS = [
  'obsidian-gold',
  'arctic-cyan',
  'crimson-velvet',
  'electric-neon',
  'emerald-mist',
  'silver-noir',
] as const
export type ScenesColorPresetId = typeof SCENES_COLOR_PRESETS[number]

export const SCENES_COLOR_PRESET_SWATCHES: Record<ScenesColorPresetId, { primary: string; secondary: string; deep: string }> = {
  'obsidian-gold': { primary: '#f59e0b', secondary: '#e85d3f', deep: '#140d07' },
  'arctic-cyan': { primary: '#18d4f4', secondary: '#4d7cf6', deep: '#07111a' },
  'crimson-velvet': { primary: '#e6396b', secondary: '#9d4edd', deep: '#150810' },
  'electric-neon': { primary: '#c040ff', secondary: '#14e8d4', deep: '#0e0718' },
  'emerald-mist': { primary: '#19d696', secondary: '#38bdf8', deep: '#071412' },
  'silver-noir': { primary: '#cfd5e2', secondary: '#8e98ad', deep: '#0c0d11' },
}

export const SCENES_COLOR_INTENSITIES = ['subtle', 'balanced', 'vivid'] as const
export type ScenesColorIntensity = typeof SCENES_COLOR_INTENSITIES[number]

export const SCENES_ATMOSPHERES = ['velvet', 'balanced', 'radiant'] as const
export type ScenesAtmosphere = typeof SCENES_ATMOSPHERES[number]

export const SCENES_LAYOUTS = ['editorial', 'center', 'cinema', 'poster'] as const
export type ScenesLayout = typeof SCENES_LAYOUTS[number]

export const SCENES_TYPOGRAPHIES = ['display', 'serif', 'mono', 'condensed'] as const
export type ScenesTypography = typeof SCENES_TYPOGRAPHIES[number]

export const SCENES_MOTION_STYLES = ['fluid', 'elastic', 'focus', 'kinetic'] as const
export type ScenesMotionStyle = typeof SCENES_MOTION_STYLES[number]

export const SCENES_MOTION_SPEEDS = ['calm', 'normal', 'energetic'] as const
export type ScenesMotionSpeed = typeof SCENES_MOTION_SPEEDS[number]

export const SCENES_HARMONIES = ['analogous', 'complementary', 'triadic'] as const
export type ScenesHarmony = typeof SCENES_HARMONIES[number]

export const SCENES_HUD_STYLES = ['glass', 'floating', 'minimal'] as const
export type ScenesHudStyle = typeof SCENES_HUD_STYLES[number]

export const DEFAULT_SCENES_3D = false
export function sceneStill(id: WebSceneName | ScenesStudioPresetId, spatial: boolean) {
  // Native iOS can only read files under the bundled studio directory.
  const base = typeof location !== 'undefined' && location.protocol === 'file:' ? './scenes/' : '/scenes/'
  return base + (spatial ? '3d-' : '') + id + '.webp'
}

export interface ScenesColorGrade {
  mode: ScenesColorMode
  preset: ScenesColorPresetId
  customPrimary: string
  customSecondary: string
  intensity: ScenesColorIntensity
  hueShift: number
  atmosphere: ScenesAtmosphere
}

export const DEFAULT_SCENES_COLOR_GRADE: ScenesColorGrade = {
  mode: 'album',
  preset: 'obsidian-gold',
  customPrimary: '#7c5cff',
  customSecondary: '#22d3ee',
  intensity: 'balanced',
  hueShift: 0,
  atmosphere: 'balanced',
}

export const STUDIO_ARTWORK = {
  'polar-crown': 'aurora',
  'sky-lanterns': 'aurora',
  'dune-sea': 'relief',
  'ink-valley': 'relief',
  'pulse-tunnel': 'contours',
  'tidal-map': 'contours',
  'spiral-galaxy': 'nebula',
  'pulsar': 'nebula',
  'rose-window': 'prism',
  'glass-city': 'prism',
  'solar-highway': 'horizon',
  'midnight-beacon': 'horizon',
  'jellyfish': 'caustics',
  'lotus-pond': 'caustics',
  'binary-suns': 'orbit',
  'space-station': 'orbit',
  'silk-rose': 'velvet',
} as const satisfies Record<string, WebSceneName>

export type StudioArtwork = keyof typeof STUDIO_ARTWORK

export function isStudioArtwork(id: string): id is StudioArtwork {
  return Object.hasOwn(STUDIO_ARTWORK, id)
}

export type ScenesStudioPresetId =
  | StudioArtwork
  | 'concert'
  | 'cosmic-eclipse'
  | 'crystal-ocean'
  | 'cinema-noir'
  | 'liquid-neon'
  | 'silver-minimal'

export interface ScenesStudioPreset {
  id: ScenesStudioPresetId
  artwork?: StudioArtwork
  sceneMode: BigPictureSceneMode
  singleScene: WebSceneName
  scenePool: readonly WebSceneName[]
  blendMode: ScenesBlendMode
  blendScene: WebSceneName
  blendBalance: number
  colorMode: ScenesColorMode
  colorPreset: ScenesColorPresetId
  colorIntensity: ScenesColorIntensity
  hueShift: number
  atmosphere: ScenesAtmosphere
  layout: ScenesLayout
  typography: ScenesTypography
  motionStyle: ScenesMotionStyle
  motionSpeed: ScenesMotionSpeed
  hudStyle: ScenesHudStyle
  contextLine: boolean
}

export function sceneVariants(scene: WebSceneName) {
  return SCENES_STUDIO_PRESETS.filter(p => p.sceneMode === 'single' && p.singleScene === scene)
}

// The legacy editor saved a global layer, even when it did not belong to a named look.
// Recover only known compositions and never carry a layer into a different background.
export function savedSceneVariant(mode: BigPictureSceneMode, scene: WebSceneName, saved: string | null,
  legacy: { blend: string | null; layer: string | null; color: string | null; preset: string | null; typography: string | null }) {
  if (mode !== 'single') return null
  const variants = sceneVariants(scene)
  if (saved !== null) return variants.find(p => p.id === saved) ?? null
  return variants.find(p => {
    // New artworks never existed in the legacy layer editor.
    if (p.artwork) return false
    if (p.blendMode !== 'none') return legacy.blend === p.blendMode && legacy.layer === p.blendScene
    return (!legacy.blend || legacy.blend === 'none') && legacy.color === p.colorMode &&
      legacy.preset === p.colorPreset && legacy.typography === p.typography
  }) ?? null
}

function artwork(id: StudioArtwork, colorPreset: ScenesColorPresetId, hueShift: number, atmosphere: ScenesAtmosphere,
  layout: ScenesLayout, typography: ScenesTypography, motionStyle: ScenesMotionStyle,
  motionSpeed: ScenesMotionSpeed, hudStyle: ScenesHudStyle): ScenesStudioPreset {
  const singleScene = STUDIO_ARTWORK[id]
  return {
    id, artwork: id, sceneMode: 'single', singleScene, scenePool: [singleScene],
    blendMode: 'none', blendScene: 'orbit', blendBalance: .45,
    colorMode: 'preset', colorPreset, hueShift, atmosphere,
    colorIntensity: atmosphere === 'radiant' ? 'vivid' : 'balanced',
    layout, typography, motionStyle, motionSpeed, hudStyle, contextLine: true,
  }
}

export const SCENES_STUDIO_PRESETS: readonly ScenesStudioPreset[] = [
  {
    id: 'concert',
    sceneMode: 'auto',
    singleScene: 'aurora',
    scenePool: [...WEB_SCENES],
    blendMode: 'none',
    blendScene: 'orbit',
    blendBalance: 0.45,
    colorMode: 'album',
    colorPreset: 'obsidian-gold',
    colorIntensity: 'balanced',
    hueShift: 0,
    atmosphere: 'balanced',
    layout: 'editorial',
    typography: 'display',
    motionStyle: 'fluid',
    motionSpeed: 'normal',
    hudStyle: 'glass',
    contextLine: true,
  },
  {
    id: 'cosmic-eclipse',
    sceneMode: 'single',
    singleScene: 'horizon',
    scenePool: ['horizon', 'orbit'],
    blendMode: 'screen',
    blendScene: 'orbit',
    blendBalance: 0.52,
    colorMode: 'preset',
    colorPreset: 'obsidian-gold',
    colorIntensity: 'vivid',
    hueShift: 0,
    atmosphere: 'radiant',
    layout: 'poster',
    typography: 'condensed',
    motionStyle: 'elastic',
    motionSpeed: 'normal',
    hudStyle: 'glass',
    contextLine: true,
  },
  {
    id: 'crystal-ocean',
    sceneMode: 'single',
    singleScene: 'caustics',
    scenePool: ['caustics', 'aurora'],
    blendMode: 'veil',
    blendScene: 'aurora',
    blendBalance: 0.48,
    colorMode: 'preset',
    colorPreset: 'arctic-cyan',
    colorIntensity: 'balanced',
    hueShift: 0,
    atmosphere: 'balanced',
    layout: 'editorial',
    typography: 'display',
    motionStyle: 'fluid',
    motionSpeed: 'calm',
    hudStyle: 'glass',
    contextLine: true,
  },
  {
    id: 'cinema-noir',
    sceneMode: 'single',
    singleScene: 'velvet',
    scenePool: ['velvet', 'contours'],
    blendMode: 'duet',
    blendScene: 'contours',
    blendBalance: 0.46,
    colorMode: 'preset',
    colorPreset: 'crimson-velvet',
    colorIntensity: 'balanced',
    hueShift: 0,
    atmosphere: 'velvet',
    layout: 'cinema',
    typography: 'serif',
    motionStyle: 'focus',
    motionSpeed: 'calm',
    hudStyle: 'floating',
    contextLine: true,
  },
  {
    id: 'liquid-neon',
    sceneMode: 'single',
    singleScene: 'prism',
    scenePool: ['prism', 'nebula'],
    blendMode: 'screen',
    blendScene: 'nebula',
    blendBalance: 0.55,
    colorMode: 'preset',
    colorPreset: 'electric-neon',
    colorIntensity: 'vivid',
    hueShift: 0,
    atmosphere: 'radiant',
    layout: 'center',
    typography: 'mono',
    motionStyle: 'kinetic',
    motionSpeed: 'energetic',
    hudStyle: 'glass',
    contextLine: true,
  },
  {
    id: 'silver-minimal',
    sceneMode: 'single',
    singleScene: 'relief',
    scenePool: ['relief', 'contours'],
    blendMode: 'none',
    blendScene: 'contours',
    blendBalance: 0.40,
    colorMode: 'preset',
    colorPreset: 'silver-noir',
    colorIntensity: 'subtle',
    hueShift: 0,
    atmosphere: 'velvet',
    layout: 'editorial',
    typography: 'serif',
    motionStyle: 'focus',
    motionSpeed: 'calm',
    hudStyle: 'minimal',
    contextLine: false,
  },
  artwork('polar-crown', 'emerald-mist', 0, 'radiant', 'cinema', 'serif', 'fluid', 'calm', 'glass'),
  artwork('sky-lanterns', 'obsidian-gold', -8, 'balanced', 'editorial', 'display', 'focus', 'normal', 'floating'),
  artwork('dune-sea', 'obsidian-gold', 3, 'balanced', 'poster', 'condensed', 'fluid', 'calm', 'minimal'),
  artwork('ink-valley', 'emerald-mist', 17, 'balanced', 'cinema', 'serif', 'focus', 'calm', 'floating'),
  artwork('pulse-tunnel', 'electric-neon', 0, 'radiant', 'center', 'mono', 'kinetic', 'energetic', 'minimal'),
  artwork('tidal-map', 'arctic-cyan', -25, 'balanced', 'editorial', 'display', 'fluid', 'calm', 'glass'),
  artwork('spiral-galaxy', 'electric-neon', 16, 'balanced', 'editorial', 'serif', 'fluid', 'normal', 'glass'),
  artwork('pulsar', 'arctic-cyan', 19, 'radiant', 'poster', 'condensed', 'elastic', 'energetic', 'floating'),
  artwork('rose-window', 'crimson-velvet', 29, 'radiant', 'cinema', 'serif', 'focus', 'calm', 'minimal'),
  artwork('glass-city', 'arctic-cyan', 4, 'balanced', 'poster', 'mono', 'kinetic', 'energetic', 'glass'),
  artwork('solar-highway', 'crimson-velvet', -20, 'radiant', 'editorial', 'condensed', 'kinetic', 'energetic', 'floating'),
  artwork('midnight-beacon', 'arctic-cyan', 20, 'balanced', 'cinema', 'serif', 'fluid', 'calm', 'minimal'),
  artwork('jellyfish', 'electric-neon', -24, 'radiant', 'editorial', 'display', 'fluid', 'calm', 'glass'),
  artwork('lotus-pond', 'crimson-velvet', 18, 'balanced', 'cinema', 'serif', 'focus', 'calm', 'floating'),
  artwork('binary-suns', 'obsidian-gold', -12, 'radiant', 'poster', 'condensed', 'elastic', 'normal', 'glass'),
  artwork('space-station', 'silver-noir', 0, 'balanced', 'editorial', 'mono', 'focus', 'normal', 'minimal'),
  artwork('silk-rose', 'crimson-velvet', 17, 'balanced', 'cinema', 'serif', 'fluid', 'calm', 'glass'),
] as const

/** Normalized sRGB triple with channels in [0, 1]. */
export type SceneRgb = [number, number, number]

export interface ScenesPalette {
  /** Ungraded cover sRGB (or curated/preset primary when no cover is supplied). */
  tint: SceneRgb
  /** Vivid atmospheric main light color. */
  primary: SceneRgb
  /** Complementary or harmonic secondary light color. */
  secondary: SceneRgb
  /** Saturated luminous spotlight ink guaranteed legible on dark stages and box pills. */
  accent: SceneRgb
  /** Velvety dark concert floor tinted to the primary hue. */
  deep: SceneRgb
  /** Graded primary mid-tone kept for vignette compatibility. */
  vignette: SceneRgb
}

interface Oklab {
  L: number
  a: number
  b: number
}

interface Oklch {
  L: number
  C: number
  h: number
}

/** Dark ink used inside highlighted box lyric pills. */
export const SCENES_BOX_INK = '#09090d'

/** Curated vivid preview hex per scene for the UI picker and settings gallery. */
export const SCENE_SWATCHES: Record<WebSceneName, string> = {
  aurora: '#22dca0',
  relief: '#ec46a8',
  contours: '#0fc9fa',
  nebula: '#9b5cff',
  prism: '#4b86ff',
  horizon: '#fb923c',
  caustics: '#22d3ee',
  orbit: '#818cf8',
  velvet: '#f472b6',
}

const CURATED_SCENES: Record<WebSceneName, { primary: string; secondary: string; deep: string }> = {
  aurora: { primary: '#1cd69b', secondary: '#6562f6', deep: '#071413' },
  relief: { primary: '#e843a2', secondary: '#a456f7', deep: '#140914' },
  contours: { primary: '#08c6f8', secondary: '#4d76f2', deep: '#081119' },
  nebula: { primary: '#924ef7', secondary: '#f2608a', deep: '#0d0817' },
  prism: { primary: '#3d82f6', secondary: '#f0a642', deep: '#080e19' },
  horizon: { primary: '#f97316', secondary: '#e13b72', deep: '#170c08' },
  caustics: { primary: '#00d6c2', secondary: '#249ef8', deep: '#061418' },
  orbit: { primary: '#6e78fa', secondary: '#1cb8fa', deep: '#090b18' },
  velvet: { primary: '#e83e8c', secondary: '#a24ef5', deep: '#160811' },
}

const INTENSITY_CHROMA_SCALE: Record<ScenesColorIntensity, number> = {
  subtle: 0.68,
  balanced: 1.0,
  vivid: 1.28,
}

const ATMOSPHERE_DEEP_L: Record<ScenesAtmosphere, number> = {
  velvet: 0.088,
  balanced: 0.102,
  radiant: 0.118,
}

const ATMOSPHERE_GAIN: Record<ScenesAtmosphere, number> = {
  velvet: 0.78,
  balanced: 1.0,
  radiant: 1.24,
}

const MOTION_SPEED_PARAMS: Record<ScenesMotionSpeed, { timeScale: number; reactivity: number; wordInScale: number }> = {
  calm: { timeScale: 0.62, reactivity: 0.72, wordInScale: 1.28 },
  normal: { timeScale: 1.0, reactivity: 1.0, wordInScale: 1.0 },
  energetic: { timeScale: 1.42, reactivity: 1.32, wordInScale: 0.78 },
}

const HARMONY_ROTATION_DEG: Record<ScenesHarmony, number> = {
  analogous: 42,
  complementary: 180,
  triadic: 120,
}

const MIN_COVER_CHROMA = 0.06
const MIN_SECONDARY_SEPARATION_DEG = 30
const SAMPLE_MIN_SEPARATION_DEG = 35
const HUE_BUCKETS = 24
const MIN_ACCENT_DEEP_CONTRAST = 7.0
const MIN_ACCENT_BOX_CONTRAST = 7.5
// Small headroom ensures 8-bit CSS serialization still clears the WCAG contrast thresholds.
const ACCENT_DEEP_TARGET = 7.1
const ACCENT_BOX_TARGET = 7.6

const clamp = (value: number, low = 0, high = 1) => Math.min(high, Math.max(low, value))
const wrapHue = (deg: number) => ((deg % 360) + 360) % 360

function isInList<T extends string>(list: readonly T[], value: unknown): value is T {
  return typeof value === 'string' && (list as readonly string[]).includes(value)
}

function isWebSceneName(value: unknown): value is WebSceneName {
  return isInList(WEB_SCENES, value)
}

export function bigPictureSceneMode(value: unknown): BigPictureSceneMode {
  return isInList(BIG_PICTURE_SCENE_MODES, value) ? value : 'auto'
}

export function bigPictureSceneChoice(value: unknown): BigPictureSceneChoice {
  return isWebSceneName(value) ? value : 'auto'
}

export function normalizeWebScene(value: unknown, fallback: WebSceneName = 'aurora'): WebSceneName {
  return isWebSceneName(value) ? value : fallback
}

export function normalizeScenesBlendMode(value: unknown): ScenesBlendMode {
  return isInList(SCENES_BLEND_MODES, value) ? value : 'none'
}

export function normalizeScenesBlendBalance(value: unknown): number {
  const num = typeof value === 'number' ? value : typeof value === 'string' && value.trim() !== '' ? Number(value) : Number.NaN
  return Number.isFinite(num) ? Math.round(clamp(num, 0.15, 0.85) * 100) / 100 : 0.45
}

export function normalizeScenesColorMode(value: unknown): ScenesColorMode {
  return isInList(SCENES_COLOR_MODES, value) ? value : 'album'
}

export function normalizeScenesColorPreset(value: unknown): ScenesColorPresetId {
  return isInList(SCENES_COLOR_PRESETS, value) ? value : 'obsidian-gold'
}

export function normalizeScenesHex(value: unknown, fallback: string): string {
  if (typeof value === 'string') {
    const match = /^#?([0-9a-f]{6})$/i.exec(value.trim())
    if (match) return `#${match[1]!.toLowerCase()}`
  }
  const fallbackMatch = /^#?([0-9a-f]{6})$/i.exec(fallback.trim())
  return fallbackMatch ? `#${fallbackMatch[1]!.toLowerCase()}` : '#7c5cff'
}

export function normalizeScenesColorIntensity(value: unknown): ScenesColorIntensity {
  return isInList(SCENES_COLOR_INTENSITIES, value) ? value : 'balanced'
}

export function normalizeScenesHueShift(value: unknown): number {
  const num = typeof value === 'number' ? value : typeof value === 'string' && value.trim() !== '' ? Number(value) : Number.NaN
  if (!Number.isFinite(num)) return 0
  return Math.round(clamp(num, -60, 60)) || 0
}

export function normalizeScenesAtmosphere(value: unknown): ScenesAtmosphere {
  return isInList(SCENES_ATMOSPHERES, value) ? value : 'balanced'
}

export function normalizeScenesLayout(value: unknown): ScenesLayout {
  return isInList(SCENES_LAYOUTS, value) ? value : 'editorial'
}

export function normalizeScenesTypography(value: unknown): ScenesTypography {
  return isInList(SCENES_TYPOGRAPHIES, value) ? value : 'display'
}

export function normalizeScenesMotionStyle(value: unknown): ScenesMotionStyle {
  return isInList(SCENES_MOTION_STYLES, value) ? value : 'fluid'
}

export function normalizeScenesMotionSpeed(value: unknown): ScenesMotionSpeed {
  return isInList(SCENES_MOTION_SPEEDS, value) ? value : 'normal'
}

export function normalizeScenesHudStyle(value: unknown): ScenesHudStyle {
  return isInList(SCENES_HUD_STYLES, value) ? value : 'glass'
}

export function atmosphereGain(atmosphere: ScenesAtmosphere): number {
  return ATMOSPHERE_GAIN[normalizeScenesAtmosphere(atmosphere)]
}

export function motionSpeedParams(speed: ScenesMotionSpeed): { timeScale: number; reactivity: number; wordInScale: number } {
  const params = MOTION_SPEED_PARAMS[normalizeScenesMotionSpeed(speed)]
  return { ...params }
}

/** Accepts an array or JSON string of scene ids, deduplicates valid entries, and falls back to all scenes. */
export function normalizeScenePool(value: unknown): WebSceneName[] {
  let raw: unknown = value
  if (typeof raw === 'string') {
    try {
      raw = JSON.parse(raw)
    } catch {
      return [...WEB_SCENES]
    }
  }
  if (!Array.isArray(raw)) return [...WEB_SCENES]

  const seen = new Set<WebSceneName>()
  const result: WebSceneName[] = []
  for (const entry of raw) {
    if (isWebSceneName(entry) && !seen.has(entry)) {
      seen.add(entry)
      result.push(entry)
    }
  }
  return result.length ? result : [...WEB_SCENES]
}

/** Deterministic scene selector across auto (all 9), single, or custom pool modes. */
export function pickWebScene(
  mode: BigPictureSceneMode,
  singleScene: WebSceneName,
  customPool: readonly WebSceneName[],
  sectionIndex: number,
  trackId: string,
): WebSceneName {
  if (mode === 'single') return normalizeWebScene(singleScene)
  const index = Math.max(0, Math.floor(sectionIndex))
  if (mode === 'custom') {
    const pool = customPool.length ? customPool : WEB_SCENES
    return pool[(fnv1a(trackId) + index) % pool.length]!
  }
  return WEB_SCENES[(fnv1a(trackId) + index) % WEB_SCENES.length]!
}

function parseHex(value: string): SceneRgb | null {
  const hex = /^#?([0-9a-f]{6})$/i.exec(value.trim())?.[1]
  if (!hex) return null
  const rgb = Number.parseInt(hex, 16)
  return [(rgb >> 16) / 255, ((rgb >> 8) & 255) / 255, (rgb & 255) / 255]
}

function rgbToHex([r, g, b]: SceneRgb): string {
  const toByte = (c: number) => Math.round(clamp(c) * 255).toString(16).padStart(2, '0')
  return `#${toByte(r)}${toByte(g)}${toByte(b)}`
}

function srgbToLinear(channel: number): number {
  return channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4
}

function linearToSrgb(channel: number): number {
  const v = clamp(channel)
  return v <= 0.0031308 ? 12.92 * v : 1.055 * v ** (1 / 2.4) - 0.055
}

function rgbToOklab([red, green, blue]: SceneRgb): Oklab {
  const r = srgbToLinear(red)
  const g = srgbToLinear(green)
  const b = srgbToLinear(blue)
  const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
  const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
  const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
  return {
    L: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
  }
}

function oklabToLinearRgb({ L, a, b }: Oklab): SceneRgb {
  const l = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3
  const m = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3
  const s = (L - 0.0894841775 * a - 1.2914855480 * b) ** 3
  return [
    4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
  ]
}

function oklabToOklch({ L, a, b }: Oklab): Oklch {
  const C = Math.hypot(a, b)
  const deg = (Math.atan2(b, a) * 180) / Math.PI
  return { L, C, h: wrapHue(deg) }
}

function oklchToOklab({ L, C, h }: Oklch): Oklab {
  const rad = (h * Math.PI) / 180
  return { L, a: C * Math.cos(rad), b: C * Math.sin(rad) }
}

function isInLinearSrgbGamut([r, g, b]: SceneRgb): boolean {
  const eps = 1e-5
  return r >= -eps && r <= 1 + eps && g >= -eps && g <= 1 + eps && b >= -eps && b <= 1 + eps
}

/** Gamut-maps an OKLCH color into sRGB by preserving lightness and hue and binary-searching chroma. */
function oklchToSrgb(L: number, C: number, h: number): SceneRgb {
  const clampedL = clamp(L)
  const safeC = Math.max(0, C)
  const candidate = oklabToLinearRgb(oklchToOklab({ L: clampedL, C: safeC, h }))
  if (isInLinearSrgbGamut(candidate)) {
    return [linearToSrgb(candidate[0]), linearToSrgb(candidate[1]), linearToSrgb(candidate[2])]
  }
  let low = 0
  let high = safeC
  for (let i = 0; i < 18; i++) {
    const mid = (low + high) * 0.5
    if (isInLinearSrgbGamut(oklabToLinearRgb(oklchToOklab({ L: clampedL, C: mid, h })))) low = mid
    else high = mid
  }
  const mapped = oklabToLinearRgb(oklchToOklab({ L: clampedL, C: low, h }))
  return [linearToSrgb(mapped[0]), linearToSrgb(mapped[1]), linearToSrgb(mapped[2])]
}

function hueDistance(a: number, b: number): number {
  const diff = Math.abs(wrapHue(a - b))
  return Math.min(diff, 360 - diff)
}

function rgbToOklch(rgb: SceneRgb): Oklch {
  return oklabToOklch(rgbToOklab(rgb))
}

function relativeLuminance([r, g, b]: SceneRgb): number {
  return ambientLuma(srgbToLinear(r), srgbToLinear(g), srgbToLinear(b))
}

function contrastRatio(a: SceneRgb, b: SceneRgb): number {
  const la = relativeLuminance(a)
  const lb = relativeLuminance(b)
  const hi = Math.max(la, lb)
  const lo = Math.min(la, lb)
  return (hi + 0.05) / (lo + 0.05)
}

const BOX_INK_RGB = parseHex(SCENES_BOX_INK)!

/** Computes a gamut-mapped harmonic secondary hex by rotating OKLCH hue (+42/+180/+120 deg). */
export function computeHarmonicSecondaryHex(primaryHex: string, harmony: ScenesHarmony): string {
  const safePrimary = normalizeScenesHex(primaryHex, DEFAULT_SCENES_COLOR_GRADE.customPrimary)
  const rgb = parseHex(safePrimary)!
  const lch = rgbToOklch(rgb)
  const delta = HARMONY_ROTATION_DEG[harmony] ?? 42
  const rotatedHue = wrapHue(lch.h + delta)
  if (lch.C < 0.04) {
    return rgbToHex(oklchToSrgb(clamp(lch.L, 0.56, 0.72), lch.C, rotatedHue))
  }
  return rgbToHex(oklchToSrgb(clamp(lch.L, 0.58, 0.70), clamp(lch.C, 0.14, 0.24), rotatedHue))
}

/**
 * Lifts spotlight ink in OKLCH space while keeping maximum in-gamut chroma
 * at the lowest lightness that meets both contrast targets.
 */
function resolveAccentInk(hue: number, baseChroma: number, deep: SceneRgb, preserveMonochrome = false): SceneRgb {
  const desiredChroma = preserveMonochrome
    ? clamp(baseChroma, 0, 0.03)
    : Math.min(0.24, Math.max(baseChroma * 0.96, 0.165))
  const deepTarget = Math.max(MIN_ACCENT_DEEP_CONTRAST, ACCENT_DEEP_TARGET)
  const boxTarget = Math.max(MIN_ACCENT_BOX_CONTRAST, ACCENT_BOX_TARGET)

  for (let L = 0.72; L <= 0.99; L += 0.004) {
    const candidate = oklchToSrgb(L, desiredChroma, hue)
    if (
      contrastRatio(candidate, BOX_INK_RGB) >= boxTarget
      && contrastRatio(candidate, deep) >= deepTarget
    ) {
      return candidate
    }
  }
  return oklchToSrgb(0.95, Math.min(desiredChroma, 0.06), hue)
}

/** Extracts 1–2 distinct vibrant colors from track palette hex strings. */
export function fallbackScenesColors(colors: readonly string[]): { primary: SceneRgb; secondary: SceneRgb | null } | null {
  const parsed: { rgb: SceneRgb; lch: Oklch; score: number }[] = []
  for (const raw of colors) {
    const rgb = parseHex(raw)
    if (!rgb) continue
    const lch = rgbToOklch(rgb)
    const midWeight = Math.sin(clamp((lch.L - 0.1) / 0.85) * Math.PI)
    const score = lch.C * (0.45 + 0.55 * midWeight)
    parsed.push({ rgb, lch, score })
  }
  if (!parsed.length) return null

  const sorted = [...parsed].sort((a, b) => b.score - a.score)
  const primaryEntry = sorted[0]!
  if (primaryEntry.lch.C < 0.04) {
    return { primary: parsed[0]!.rgb, secondary: null }
  }

  let secondary: SceneRgb | null = null
  for (let i = 1; i < sorted.length; i++) {
    const candidate = sorted[i]!
    if (candidate.lch.C < 0.055) continue
    if (hueDistance(candidate.lch.h, primaryEntry.lch.h) >= SAMPLE_MIN_SEPARATION_DEG) {
      secondary = candidate.rgb
      break
    }
  }
  return { primary: primaryEntry.rgb, secondary }
}

export function fallbackScenesTint(colors: readonly string[]): SceneRgb | null {
  return fallbackScenesColors(colors)?.primary ?? null
}

interface HueBucket {
  weight: number
  count: number
  L: number
  a: number
  b: number
}

/**
 * Samples a 64x64 artwork thumbnail into OKLCH hue buckets, picking the strongest
 * vibrant cluster as primary and a second distinct cluster >= 35° away if present.
 */
export function sampleScenesColors(image: HTMLImageElement): { primary: SceneRgb; secondary: SceneRgb | null } | null {
  const size = AMBIENT.textureSize
  const scratch = document.createElement('canvas')
  scratch.width = scratch.height = size
  const context = scratch.getContext('2d', { willReadFrequently: true })
  if (!context) return null
  context.drawImage(image, 0, 0, size, size)
  const { data } = context.getImageData(0, 0, size, size)

  const buckets: HueBucket[] = Array.from({ length: HUE_BUCKETS }, () => ({
    weight: 0,
    count: 0,
    L: 0,
    a: 0,
    b: 0,
  }))

  let chromaticPixels = 0
  for (let i = 0; i < data.length; i += 4) {
    if (data[i + 3]! < 128) continue
    const r = data[i]!
    const g = data[i + 1]!
    const b = data[i + 2]!
    if (ambientLuma(r, g, b) < 0.08 * 255) continue

    const lab = rgbToOklab([r / 255, g / 255, b / 255])
    const lch = oklabToOklch(lab)
    if (lch.C < 0.055 || lch.L < 0.14 || lch.L > 0.94) continue

    chromaticPixels++
    const idx = Math.floor((lch.h / 360) * HUE_BUCKETS) % HUE_BUCKETS
    const lightEnvelope = 0.35 + 0.65 * Math.sin(clamp((lch.L - 0.12) / 0.84) * Math.PI)
    const w = (0.04 + lch.C ** 1.65 * 22) * lightEnvelope
    const bucket = buckets[idx]!
    bucket.weight += w
    bucket.count++
    bucket.L += lab.L * w
    bucket.a += lab.a * w
    bucket.b += lab.b * w
  }

  if (chromaticPixels < 8) {
    const darkDominant = albumDominant(data, size, size, 4)
    const fallback = darkDominant ? parseHex(darkDominant) : null
    return fallback ? { primary: fallback, secondary: null } : null
  }

  const representative = (index: number): { rgb: SceneRgb; lch: Oklch; weight: number } | null => {
    const center = buckets[index]!
    if (center.weight <= 0) return null
    let totalW = center.weight
    let sumL = center.L
    let sumA = center.a
    let sumB = center.b
    // Fold immediate neighbors lightly so cluster hue stays smooth across bucket borders.
    for (const delta of [-1, 1]) {
      const neighbor = buckets[(index + delta + HUE_BUCKETS) % HUE_BUCKETS]!
      if (neighbor.weight <= 0) continue
      const share = neighbor.weight * 0.35
      totalW += share
      sumL += (neighbor.L / neighbor.weight) * share
      sumA += (neighbor.a / neighbor.weight) * share
      sumB += (neighbor.b / neighbor.weight) * share
    }
    const lab = { L: sumL / totalW, a: sumA / totalW, b: sumB / totalW }
    const lch = oklabToOklch(lab)
    const rgb = oklchToSrgb(lch.L, lch.C, lch.h)
    return { rgb, lch, weight: center.weight }
  }

  let primaryIndex = -1
  let primaryWeight = 0
  for (let i = 0; i < HUE_BUCKETS; i++) {
    const bucket = buckets[i]!
    if (bucket.weight > primaryWeight) {
      primaryWeight = bucket.weight
      primaryIndex = i
    }
  }
  const primaryRep = primaryIndex >= 0 ? representative(primaryIndex) : null
  if (!primaryRep) {
    const darkDominant = albumDominant(data, size, size, 4)
    const fallback = darkDominant ? parseHex(darkDominant) : null
    return fallback ? { primary: fallback, secondary: null } : null
  }

  let secondaryRgb: SceneRgb | null = null
  let bestSecondaryWeight = primaryWeight * 0.18
  for (let i = 0; i < HUE_BUCKETS; i++) {
    const bucket = buckets[i]!
    if (bucket.count < 8 || bucket.weight <= bestSecondaryWeight) continue
    const candidate = representative(i)
    if (!candidate) continue
    if (hueDistance(candidate.lch.h, primaryRep.lch.h) >= SAMPLE_MIN_SEPARATION_DEG) {
      bestSecondaryWeight = bucket.weight
      secondaryRgb = candidate.rgb
    }
  }

  return { primary: primaryRep.rgb, secondary: secondaryRgb }
}

export function sampleScenesTint(image: HTMLImageElement): SceneRgb | null {
  return sampleScenesColors(image)?.primary ?? null
}

function resolveAlbumBasePalette(
  scene: WebSceneName,
  cover: SceneRgb | null,
  secondaryCover?: SceneRgb | null,
): ScenesPalette {
  const coverLch = cover ? rgbToOklch(cover) : null

  if (!cover || !coverLch || coverLch.C < MIN_COVER_CHROMA) {
    const curated = CURATED_SCENES[scene]
    const primary = parseHex(curated.primary)!
    const secondary = parseHex(curated.secondary)!
    const deep = parseHex(curated.deep)!
    const primaryLch = rgbToOklch(primary)
    const accent = resolveAccentInk(primaryLch.h, Math.max(primaryLch.C, 0.18), deep)
    const vignette = gradeAmbient(primary)
    return {
      tint: cover ?? primary,
      primary,
      secondary,
      accent,
      deep,
      vignette,
    }
  }

  const primaryL = clamp(coverLch.L, 0.60, 0.68)
  const primaryC = Math.min(0.24, Math.max(coverLch.C, 0.14))
  const primary = oklchToSrgb(primaryL, primaryC, coverLch.h)

  let secondary: SceneRgb
  const secLch = secondaryCover ? rgbToOklch(secondaryCover) : null
  if (
    secLch
    && secLch.C >= MIN_COVER_CHROMA
    && hueDistance(secLch.h, coverLch.h) >= MIN_SECONDARY_SEPARATION_DEG
  ) {
    const secL = clamp(secLch.L, 0.56, 0.66)
    const secC = Math.min(0.24, Math.max(secLch.C, 0.13))
    secondary = oklchToSrgb(secL, secC, secLch.h)
  } else {
    const harmonicHue = wrapHue(coverLch.h + 48)
    const secL = clamp(primaryL - 0.02, 0.56, 0.66)
    const secC = Math.min(0.23, Math.max(primaryC * 0.92, 0.13))
    secondary = oklchToSrgb(secL, secC, harmonicHue)
  }

  const deepC = clamp(coverLch.C * 0.22, 0.025, 0.04)
  const deep = oklchToSrgb(0.102, deepC, coverLch.h)
  const accent = resolveAccentInk(coverLch.h, primaryC, deep)
  const vignette = gradeAmbient(primary)

  return {
    tint: cover,
    primary,
    secondary,
    accent,
    deep,
    vignette,
  }
}

/**
 * Resolves the full living OKLCH palette for a scene from album cover colors,
 * curated studio color presets, or user custom hexes with hue shift, intensity,
 * and atmosphere grading while guaranteeing WCAG contrast invariants.
 */
export function resolveScenesPalette(
  scene: WebSceneName,
  cover: SceneRgb | null,
  secondaryCover?: SceneRgb | null,
  grade?: Partial<ScenesColorGrade>,
): ScenesPalette {
  const mode = normalizeScenesColorMode(grade?.mode)
  const preset = normalizeScenesColorPreset(grade?.preset)
  const intensity = normalizeScenesColorIntensity(grade?.intensity)
  const hueShift = normalizeScenesHueShift(grade?.hueShift)
  const atmosphere = normalizeScenesAtmosphere(grade?.atmosphere)

  // Preserve exact Round 2 output whenever no creative grade overrides are active.
  if (mode === 'album' && intensity === 'balanced' && hueShift === 0 && atmosphere === 'balanced') {
    return resolveAlbumBasePalette(scene, cover, secondaryCover)
  }

  const chromaScale = INTENSITY_CHROMA_SCALE[intensity]
  const deepL = ATMOSPHERE_DEEP_L[atmosphere]

  if (mode === 'preset') {
    const swatch = SCENES_COLOR_PRESET_SWATCHES[preset]
    const pBase = rgbToOklch(parseHex(swatch.primary)!)
    const sBase = rgbToOklch(parseHex(swatch.secondary)!)
    const dBase = rgbToOklch(parseHex(swatch.deep)!)
    const pHue = wrapHue(pBase.h + hueShift)
    const sHue = wrapHue(sBase.h + hueShift)

    if (preset === 'silver-noir') {
      // Preserve architectural silver/slate restraint instead of inflating chroma.
      const pC = clamp(pBase.C * chromaScale, 0.008, 0.036)
      const sC = clamp(sBase.C * chromaScale, 0.008, 0.034)
      const dC = clamp(dBase.C * chromaScale, 0.004, 0.016)
      const primary = oklchToSrgb(clamp(pBase.L, 0.78, 0.88), pC, pHue)
      const secondary = oklchToSrgb(clamp(sBase.L, 0.62, 0.72), sC, sHue)
      const deep = oklchToSrgb(deepL, dC, pHue)
      const accent = resolveAccentInk(pHue, pC * 0.85, deep, true)
      return {
        tint: primary,
        primary,
        secondary,
        accent,
        deep,
        vignette: gradeAmbient(primary),
      }
    }

    const pC = clamp(pBase.C * chromaScale, 0.075, 0.27)
    const sC = clamp(sBase.C * chromaScale, 0.07, 0.26)
    const primary = oklchToSrgb(clamp(pBase.L, 0.58, 0.72), pC, pHue)
    const secondary = oklchToSrgb(clamp(sBase.L, 0.54, 0.70), sC, sHue)
    const deep = oklchToSrgb(deepL, clamp(pC * 0.20, 0.018, 0.045), pHue)
    const accent = resolveAccentInk(pHue, clamp(pC, 0.10, 0.24), deep)
    return {
      tint: primary,
      primary,
      secondary,
      accent,
      deep,
      vignette: gradeAmbient(primary),
    }
  }

  if (mode === 'custom') {
    const customPrimary = normalizeScenesHex(grade?.customPrimary, DEFAULT_SCENES_COLOR_GRADE.customPrimary)
    const customSecondary = normalizeScenesHex(grade?.customSecondary, DEFAULT_SCENES_COLOR_GRADE.customSecondary)
    const rawPrimary = parseHex(customPrimary)!
    const rawSecondary = parseHex(customSecondary)!
    const pBase = rgbToOklch(rawPrimary)
    const sBase = rgbToOklch(rawSecondary)
    const pHue = wrapHue(pBase.h + hueShift)
    const sHue = wrapHue(sBase.h + hueShift)
    const primaryMono = pBase.C < 0.03
    const secondaryMono = sBase.C < 0.03

    const primaryL = primaryMono ? clamp(pBase.L, 0.58, 0.76) : clamp(pBase.L, 0.56, 0.74)
    const primaryC = primaryMono
      ? clamp(pBase.C * chromaScale, 0, 0.028)
      : clamp(Math.max(pBase.C, 0.13) * chromaScale, 0.08, 0.28)
    const primary = oklchToSrgb(primaryL, primaryC, pHue)

    const secondaryL = secondaryMono ? clamp(sBase.L, 0.50, 0.70) : clamp(sBase.L, 0.54, 0.72)
    const secondaryC = secondaryMono
      ? clamp(sBase.C * chromaScale, 0, 0.028)
      : clamp(Math.max(sBase.C, 0.12) * chromaScale, 0.07, 0.27)
    const secondary = oklchToSrgb(secondaryL, secondaryC, sHue)

    const deepC = primaryMono ? clamp(pBase.C * 0.2, 0, 0.012) : clamp(primaryC * 0.20, 0.018, 0.044)
    const deep = oklchToSrgb(deepL, deepC, pHue)
    const accent = resolveAccentInk(pHue, primaryC, deep, primaryMono)
    return {
      tint: rawPrimary,
      primary,
      secondary,
      accent,
      deep,
      vignette: gradeAmbient(primary),
    }
  }

  // Album mode with active hue shift, intensity, or atmosphere grading.
  const base = resolveAlbumBasePalette(scene, cover, secondaryCover)
  const pBase = rgbToOklch(base.primary)
  const sBase = rgbToOklch(base.secondary)
  const dBase = rgbToOklch(base.deep)
  const pHue = wrapHue(pBase.h + hueShift)
  const sHue = wrapHue(sBase.h + hueShift)
  const pC = clamp(pBase.C * chromaScale, 0.06, 0.27)
  const sC = clamp(sBase.C * chromaScale, 0.055, 0.26)
  const primary = oklchToSrgb(pBase.L, pC, pHue)
  const secondary = oklchToSrgb(sBase.L, sC, sHue)
  const deep = oklchToSrgb(deepL, clamp(dBase.C * chromaScale, 0.016, 0.044), pHue)
  const accent = resolveAccentInk(pHue, pC, deep)

  return {
    tint: base.tint,
    primary,
    secondary,
    accent,
    deep,
    vignette: gradeAmbient(primary),
  }
}

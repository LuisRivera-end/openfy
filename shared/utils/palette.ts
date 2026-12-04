import type { ClayTokens, ThemeTokens } from '../types/theme'
import presetTable from '../palette/presets.json'

/**
 * Colorful palette engine: recolours a hand-tuned Lila reference palette to any seed colour.
 *
 * Every Lila token is read as an OKLCH offset from the Lila seed (#B5A6D6) and replayed on the new
 * seed, so each style keeps its own lightness ladder, shadows, rims and glass veils. Rules, written
 * to be ported verbatim to C# (Openfy.Core/Palette.cs) and Kotlin (ui/Palette.kt):
 *
 * 1. Parsing: `#RRGGBB` or `#RRGGBBAA`, case-insensitive, `#` optional for the seed. An invalid seed
 *    is the Lila seed. A seed equal to the Lila seed returns the reference unchanged (`adjusted=false`).
 * 2. Colour space: sRGB (IEC 61966-2-1 transfer, exponent 2.4) → linear → OKLab (Ottosson 2020
 *    matrices below) → OKLCH with hue in degrees `[0, 360)` from `atan2(b, a)`.
 * 3. Per token with OKLCH (L, C, h) and the seeds (L0, C0, h0) Lila and (L1, C1, h1) new:
 *    - fixed tokens (`FIXED_TOKENS`) and achromatic tokens (`C < 0.004`) are copied unchanged;
 *    - `k = min(C1 / C0, 1.25)` (a seed never makes a style louder than 1.25× Lila); `C' = C * k`; for low-chroma tones (`C < 0.03`) `C' = min(C', C * 1.5)`;
 *      for surface-depth tones (`L < 0.3` or `L > 0.9`) `C' = min(C', C)` (backgrounds never get louder than Lila);
 *    - `h' = h1 + wrap(h - h0)` with `wrap` into `(-180, 180]`; an achromatic seed (`C1 < 0.004`) uses `h1 = h0`;
 *    - `L' = L`;
 *    - gamut: if (L', C', h') is outside sRGB, binary-search C in `[0, C']` for 24 steps and keep the in-gamut bound;
 *    - alpha is copied from the reference byte.
 * 4. Channel rounding: `floor(clamp01(v) * 255 + 0.5)`; output is uppercase `#RRGGBB` (+ the reference `AA`).
 * 5. Contrast pass, in `CONTRAST_RULES` order, only between opaque colours: the floor for a pair is
 *    `min(target, ratio of the same pair in the reference)`. While a foreground is below its floor on
 *    any of its backgrounds, step its L by 0.005 (up when the first background's luminance is < 0.2,
 *    else down), re-apply the gamut rule, at most 200 steps. Any step marks the result `adjusted`.
 * 6. `adjusted` is also true when `|L1 - L0| > 0.25`, because the visible accent then differs from the picked swatch.
 * 7. Strings that embed colours (`glassShadow`) have each hex recoloured by rules 3–4 and no contrast rule.
 */

export interface PalettePreset { id: string; seed: string; name: { es: string; en: string } }
export const PALETTE_PRESETS = presetTable.presets as readonly PalettePreset[]
export const DEFAULT_PALETTE_PRESET = presetTable.default
export const LILAC_SEED = '#B5A6D6'

export interface PaletteReference { tokens: ThemeTokens; clay?: ClayTokens }
export interface PaletteResult { tokens: ThemeTokens; clay?: ClayTokens; adjusted: boolean }

export const FIXED_TOKENS: readonly string[] = ['danger', 'statusOffline']

type Rule = readonly [foreground: string, backgrounds: readonly string[], target: number]
/** Contrast rules over `tokens` (and `clay.*` names prefixed with `clay.`), applied in order. */
export const CONTRAST_RULES: readonly Rule[] = [
  ['accent', ['bg', 'surface'], 3],
  ['accentHover', ['bg', 'surface'], 3],
  ['accentPressed', ['bg', 'surface'], 3],
  ['focus', ['bg', 'surface'], 3],
  ['glassBorder', ['bg', 'surface'], 3],
  ['text', ['bg', 'surface', 'raised'], 4.5],
  ['textStrong', ['bg', 'surface', 'raised'], 4.5],
  ['textSoft', ['bg', 'surface', 'raised'], 4.5],
  ['textBody', ['bg', 'surface', 'raised'], 4.5],
  ['textSecondary', ['bg', 'surface', 'raised'], 4.5],
  ['textMuted', ['bg', 'surface', 'raised'], 4.5],
  ['textSubtle', ['bg', 'surface', 'raised'], 4.5],
  ['textMeta', ['bg', 'surface', 'raised'], 4.5],
  ['textFaint', ['bg', 'surface'], 4.5],
  ['onAccent', ['accent', 'accentHover', 'accentPressed'], 4.5],
  ['onAccentAlt', ['accent'], 4.5],
  ['onText', ['text'], 4.5],
  ['onChipSelected', ['chipSelected'], 4.5],
  ['frameMuted', ['frameBackground', 'frameSurface'], 4.5],
  ['panelMuted', ['bg'], 4.5],
  ['avatarInk', ['avatarFill'], 4.5],
  ['clay.boundary', ['raised', 'clay.well'], 3],
]

// --- colour math -------------------------------------------------------------------------------

type Lch = [number, number, number]
const clamp01 = (v: number) => (v < 0 ? 0 : v > 1 ? 1 : v)
const toLinear = (c: number) => (c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4))
const fromLinear = (c: number) => (c <= 0.0031308 ? 12.92 * c : 1.055 * Math.pow(c, 1 / 2.4) - 0.055)
const byte = (v: number) => Math.floor(clamp01(v) * 255 + 0.5)

function parse(hex: string): { rgb: [number, number, number]; alpha: string } | undefined {
  const m = /^#?([0-9a-fA-F]{6})([0-9a-fA-F]{2})?$/.exec(hex.trim())
  if (!m) return undefined
  const n = parseInt(m[1]!, 16)
  return { rgb: [(n >> 16) & 255, (n >> 8) & 255, n & 255], alpha: (m[2] ?? '').toUpperCase() }
}

function rgbToLch([r8, g8, b8]: [number, number, number]): Lch {
  const r = toLinear(r8 / 255), g = toLinear(g8 / 255), b = toLinear(b8 / 255)
  const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
  const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
  const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
  const L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
  const A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
  const B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
  let h = Math.atan2(B, A) * 180 / Math.PI
  if (h < 0) h += 360
  return [L, Math.sqrt(A * A + B * B), h]
}

function lchToLinear([L, C, h]: Lch): [number, number, number] {
  const rad = h * Math.PI / 180
  const A = C * Math.cos(rad), B = C * Math.sin(rad)
  const l = L + 0.3963377774 * A + 0.2158037573 * B
  const m = L - 0.1055613458 * A - 0.0638541728 * B
  const s = L - 0.0894841775 * A - 1.2914855480 * B
  const l3 = l * l * l, m3 = m * m * m, s3 = s * s * s
  return [
    4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
    -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
    -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3,
  ]
}

const inGamut = (lch: Lch) => lchToLinear(lch).every(v => v >= -1e-6 && v <= 1 + 1e-6)

function gamut([L, C, h]: Lch): Lch {
  const lc: Lch = [clamp01(L), C, h]
  if (inGamut(lc)) return lc
  let lo = 0, hi = C
  for (let i = 0; i < 24; i++) {
    const mid = (lo + hi) / 2
    if (inGamut([lc[0], mid, h])) lo = mid
    else hi = mid
  }
  return [lc[0], lo, h]
}

function lchToRgb(lch: Lch): [number, number, number] {
  const [r, g, b] = lchToLinear(lch)
  return [byte(fromLinear(clamp01(r))), byte(fromLinear(clamp01(g))), byte(fromLinear(clamp01(b)))]
}

const hex2 = (n: number) => n.toString(16).toUpperCase().padStart(2, '0')
const format = (rgb: [number, number, number], alpha = '') => `#${hex2(rgb[0])}${hex2(rgb[1])}${hex2(rgb[2])}${alpha}`

function luminance([r, g, b]: [number, number, number]): number {
  return 0.2126 * toLinear(r / 255) + 0.7152 * toLinear(g / 255) + 0.0722 * toLinear(b / 255)
}
export function contrastRatio(a: string, b: string): number {
  const pa = parse(a), pb = parse(b)
  if (!pa || !pb) return 1
  const la = luminance(pa.rgb), lb = luminance(pb.rgb)
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05)
}

/** Normalised `#RRGGBB` for a seed, or undefined when it is not a 6-digit hex colour. */
export function normalizeSeed(seed: unknown): string | undefined {
  if (typeof seed !== 'string') return undefined
  const p = parse(seed)
  return p && !p.alpha ? format(p.rgb) : undefined
}

// --- transfer ----------------------------------------------------------------------------------

interface Transfer { k: number; h0: number; h1: number }

function transferColor(hex: string, t: Transfer): string {
  const p = parse(hex)
  if (!p) return hex
  const [L, C, h] = rgbToLch(p.rgb)
  if (C < 0.004) return hex.toUpperCase()
  let c = C * t.k
  if (C < 0.03) c = Math.min(c, C * 1.5)
  if (L < 0.3 || L > 0.9) c = Math.min(c, C)
  let d = h - t.h0
  while (d > 180) d -= 360
  while (d <= -180) d += 360
  let nh = t.h1 + d
  nh = ((nh % 360) + 360) % 360
  return format(lchToRgb(gamut([L, c, nh])), p.alpha)
}

const recolorString = (value: string, t: Transfer) => value.replace(/#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?\b/g, m => transferColor(m, t))

function step(hex: string, up: boolean): string {
  const p = parse(hex)!
  const [L, C, h] = rgbToLch(p.rgb)
  return format(lchToRgb(gamut([L + (up ? 0.005 : -0.005), C, h])), p.alpha)
}

function opaque(hex: string | undefined): boolean {
  const alpha = hex ? parse(hex)?.alpha : undefined
  return alpha === '' || alpha === 'FF'
}

/** Recolours one reference palette (one style, one mode) to `seed`. */
export function transferPalette(reference: PaletteReference, seed: unknown): PaletteResult {
  const target = normalizeSeed(seed) ?? LILAC_SEED
  if (target === LILAC_SEED) return { tokens: { ...reference.tokens }, clay: reference.clay && structuredClone(reference.clay), adjusted: false }

  const [L0, C0, h0] = rgbToLch(parse(LILAC_SEED)!.rgb)
  const [L1, C1, h1raw] = rgbToLch(parse(target)!.rgb)
  const h1 = C1 < 0.004 ? h0 : h1raw
  const t: Transfer = { k: Math.min(C1 / C0, 1.25), h0, h1 }

  const tokens = {} as ThemeTokens
  for (const [name, value] of Object.entries(reference.tokens) as [keyof ThemeTokens, string][]) {
    tokens[name] = FIXED_TOKENS.includes(name) ? value : name === 'glassShadow' ? recolorString(value, t) : transferColor(value, t)
  }
  let clay: ClayTokens | undefined
  if (reference.clay) {
    const c = reference.clay
    clay = {
      radius: { ...c.radius },
      well: transferColor(c.well, t), boundary: transferColor(c.boundary, t),
      dropContact: transferColor(c.dropContact, t), dropAmbient: transferColor(c.dropAmbient, t),
      highlight: transferColor(c.highlight, t), shade: transferColor(c.shade, t), pressed: transferColor(c.pressed, t),
      pebble: { fill: transferColor(c.pebble.fill, t), gloss: transferColor(c.pebble.gloss, t), bounce: transferColor(c.pebble.bounce, t) },
    }
  }

  const get = (bag: 'out' | 'ref', name: string): string | undefined => {
    if (name.startsWith('clay.')) {
      const key = name.slice(5) as 'well' | 'boundary'
      return bag === 'out' ? clay?.[key] : reference.clay?.[key]
    }
    return (bag === 'out' ? tokens : reference.tokens)[name as keyof ThemeTokens]
  }
  const set = (name: string, value: string) => {
    if (name.startsWith('clay.')) { if (clay) clay[name.slice(5) as 'well' | 'boundary'] = value }
    else tokens[name as keyof ThemeTokens] = value
  }

  let adjusted = Math.abs(L1 - L0) > 0.25
  for (const [fg, bgs, goal] of CONTRAST_RULES) {
    let color = get('out', fg)
    if (!opaque(color)) continue
    const pairs = bgs.flatMap((bg) => {
      const out = get('out', bg), ref = get('ref', bg), refFg = get('ref', fg)
      if (!opaque(out) || !opaque(ref) || !refFg) return []
      return [{ bg: out!, floor: Math.min(goal, contrastRatio(refFg, ref!)) }]
    })
    if (!pairs.length) continue
    const up = luminance(parse(pairs[0]!.bg)!.rgb) < 0.2
    for (let i = 0; i < 200 && pairs.some(p => contrastRatio(color!, p.bg) < p.floor - 1e-9); i++) {
      color = step(color!, up)
      adjusted = true
    }
    set(fg, color!)
  }
  return { tokens, clay, adjusted }
}

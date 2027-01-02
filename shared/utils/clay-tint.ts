type Rgb = [number, number, number]

export interface ClayTint {
  slab: string
  surface: string
  raised: string
  well: string
  boundary: string
  text: string
  textMuted: string
  accent: string
  onAccent: string
  dropContact: string
  dropAmbient: string
  highlight: string
  shade: string
}

/**
 * Deterministic tinted clay palette derived in plain sRGB from a page tint hex.
 *
 * Rounding & mixing rules (for verbatim porting to C# and Kotlin):
 * 1. Channel rounding: `round(x) = floor(x + 0.5)` for non-negative values, clamped to [0, 255].
 * 2. Linear integer sRGB mix: `mix(a, b, w)` with integer percent `w` in [0, 100] computes
 *    `round(((100 - w) * a[i] + w * b[i]) / 100)` per channel.
 * 3. Input parsing & dark ceiling: parse 6-digit hex (case-insensitive, optional `#`); invalid or
 *    missing input defaults to `#09090B`. Keep `src` as parsed for hue extraction, then compute `slab`:
 *    if `luminance(src) <= 0.08`, `slab = src`; otherwise iterate `w = 1..100` for `mix(src, BLACK, w)`
 *    and take the first color with `luminance <= 0.08`.
 * 4. Tonal ladder:
 *    - `surface = mix(slab, WHITE, 10)`
 *    - `raised = mix(slab, WHITE, 16)`
 *    - `well = mix(slab, BLACK, 34)`
 *    - `onAccent = mix(slab, BLACK, 70)`
 * 5. Contrast-clamped neutrals (integer `w` loops):
 *    - `boundary`: first `w` in `0..100` for `mix(slab, WHITE, w)` with contrast >= 3.0 against
 *      `well`, `surface` and `raised`.
 *    - `text`: first `w` descending `6..0` for `mix(WHITE, slab, w)` with contrast >= 4.5 against
 *      `well`, `slab`, `surface` and `raised` (falls back to `#FFFFFF`).
 *    - `textMuted`: first `w` in `62..100` for `mix(slab, WHITE, w)` with contrast >= 4.5 against
 *      `well`, `slab`, `surface` and `raised`.
 * 6. Vivid hue-preserving pastel `accent` (no trig):
 *    - Let `maxC = max(src)`, `minC = min(src)`, `spread = maxC - minC`.
 *    - If `spread <= 8` (near-achromatic), `baseAccent = [216, 216, 216]`.
 *    - Otherwise, scale channels to preserve RGB hue ratio:
 *      `vivid[i] = round(((src[i] - minC) * 255) / spread)`
 *      `sat = min(40, max(18, round((spread * 40) / 48)))`
 *      `baseAccent = mix([232, 232, 232], vivid, sat)`
 *    - Lighten toward white: first `w` in `0..100` for `mix(baseAccent, WHITE, w)` with
 *      contrast >= 4.5 on `slab` and `well`, >= 3.0 on `raised`, and `contrast(onAccent, candidate) >= 4.5`.
 * 7. Fixed clay scrim/rim alphas (`#RRGGBBAA` uppercase, `round(alpha * 255)`):
 *    - `dropContact = #0000008C` (black 0.55)
 *    - `dropAmbient = #00000061` (black 0.38)
 *    - `highlight = #FFFFFF1F` (white 0.12)
 *    - `shade = #0000008C` (black 0.55)
 */

const BASE: Rgb = [9, 9, 11]
const WHITE: Rgb = [255, 255, 255]
const BLACK: Rgb = [0, 0, 0]
const NEUTRAL_ACCENT: Rgb = [216, 216, 216]
const PASTEL_ANCHOR: Rgb = [232, 232, 232]

const MAX_SLAB_LUMINANCE = 0.08
const SURFACE_WEIGHT = 10
const RAISED_WEIGHT = 16
const WELL_WEIGHT = 34
const ON_ACCENT_WEIGHT = 70
const TEXT_TINT_MAX_WEIGHT = 6
const MUTED_START_WEIGHT = 62
const ACHROMATIC_SPREAD = 8
const MAX_ACCENT_SAT = 40
const MIN_ACCENT_SAT = 18
const ACCENT_SPREAD_SCALE = 48

const DROP_CONTACT = '#0000008C'
const DROP_AMBIENT = '#00000061'
const HIGHLIGHT = '#FFFFFF1F'
const SHADE = '#0000008C'

const round = (value: number) => Math.floor(value + 0.5)
const clampByte = (value: number) => Math.min(255, Math.max(0, round(value)))
const hex = (rgb: Rgb) => '#' + rgb.map(byte => byte.toString(16).padStart(2, '0')).join('').toUpperCase()
const mix = (a: Rgb, b: Rgb, weight: number): Rgb => [
  clampByte(((100 - weight) * a[0] + weight * b[0]) / 100),
  clampByte(((100 - weight) * a[1] + weight * b[1]) / 100),
  clampByte(((100 - weight) * a[2] + weight * b[2]) / 100),
]

function linear(byte: number): number {
  const s = byte / 255
  return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4
}

function luminance([r, g, b]: Rgb): number {
  return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
}

function contrast(a: Rgb, b: Rgb): number {
  const la = luminance(a)
  const lb = luminance(b)
  const hi = Math.max(la, lb)
  const lo = Math.min(la, lb)
  return (hi + 0.05) / (lo + 0.05)
}

function parseHex(input?: string | null): Rgb {
  const digits = /^#?([0-9a-f]{6})$/i.exec(input?.trim() ?? '')?.[1]
  if (!digits) return BASE
  const value = Number.parseInt(digits, 16)
  return [(value >> 16) & 255, (value >> 8) & 255, value & 255]
}

/** Choose ink by relative luminance, including the crossover between #757575 and #767676. */
export function contrastInk(background: string): string {
  const rgb = parseHex(background)
  return contrast(rgb, BLACK) >= contrast(rgb, WHITE) ? '#000000' : '#FFFFFF'
}

// Profile colours are already derived from the banner. Keep the background, then constrain
// each relief surface and each secondary colour against the same foreground.
export function profileClayTint(background: string): ClayTint {
  const slab = parseHex(background)
  const light = contrastInk(background) === '#000000'
  const ink = light ? BLACK : WHITE
  const paper = light ? WHITE : BLACK
  function readable(start: Rgb, toward: Rgb, against: Rgb[], floor: number): Rgb {
    for (let step = 0; step <= 100; step++) {
      const color = mix(start, toward, step)
      if (against.every(other => contrast(color, other) >= floor)) return color
    }
    return toward
  }
  const relief = (weight: number) => readable(mix(slab, weight < 0 ? BLACK : WHITE, Math.abs(weight)), paper, [ink], 4.5)
  const surface = relief(light ? 16 : 10)
  const raised = relief(light ? 36 : 16)
  const well = relief(light ? -8 : -34)
  const surfaces = [slab, surface, raised, well]
  const accent = readable(light ? mix(slab, BLACK, 65) : parseHex(clayTint(background).accent), ink, surfaces, 4.5)
  return {
    slab: hex(slab), surface: hex(surface), raised: hex(raised), well: hex(well),
    boundary: hex(readable(slab, ink, surfaces, 3)), text: hex(ink),
    textMuted: hex(readable(mix(slab, ink, light ? 56 : 62), ink, surfaces, 4.5)),
    accent: hex(accent), onAccent: contrastInk(hex(accent)),
    dropContact: light ? '#00000028' : DROP_CONTACT, dropAmbient: light ? '#00000018' : DROP_AMBIENT,
    highlight: light ? '#FFFFFFA6' : HIGHLIGHT, shade: light ? '#00000024' : SHADE,
  }
}

export function clayTint(tintHex?: string | null): ClayTint {
  const src = parseHex(tintHex)

  let slab: Rgb = src
  if (luminance(slab) > MAX_SLAB_LUMINANCE) {
    slab = BLACK
    for (let weight = 1; weight <= 100; weight++) {
      const candidate = mix(src, BLACK, weight)
      if (luminance(candidate) <= MAX_SLAB_LUMINANCE) {
        slab = candidate
        break
      }
    }
  }

  const surface = mix(slab, WHITE, SURFACE_WEIGHT)
  const raised = mix(slab, WHITE, RAISED_WEIGHT)
  const well = mix(slab, BLACK, WELL_WEIGHT)
  const onAccent = mix(slab, BLACK, ON_ACCENT_WEIGHT)

  let boundary: Rgb = WHITE
  for (let weight = 0; weight <= 100; weight++) {
    const candidate = mix(slab, WHITE, weight)
    if (
      contrast(candidate, well) >= 3 &&
      contrast(candidate, surface) >= 3 &&
      contrast(candidate, raised) >= 3
    ) {
      boundary = candidate
      break
    }
  }

  let text: Rgb = WHITE
  for (let weight = TEXT_TINT_MAX_WEIGHT; weight >= 0; weight--) {
    const candidate = mix(WHITE, slab, weight)
    if (
      contrast(candidate, well) >= 4.5 &&
      contrast(candidate, slab) >= 4.5 &&
      contrast(candidate, surface) >= 4.5 &&
      contrast(candidate, raised) >= 4.5
    ) {
      text = candidate
      break
    }
  }

  let textMuted: Rgb = WHITE
  for (let weight = MUTED_START_WEIGHT; weight <= 100; weight++) {
    const candidate = mix(slab, WHITE, weight)
    if (
      contrast(candidate, well) >= 4.5 &&
      contrast(candidate, slab) >= 4.5 &&
      contrast(candidate, surface) >= 4.5 &&
      contrast(candidate, raised) >= 4.5
    ) {
      textMuted = candidate
      break
    }
  }

  const maxC = Math.max(src[0], src[1], src[2])
  const minC = Math.min(src[0], src[1], src[2])
  const spread = maxC - minC

  let baseAccent: Rgb
  if (spread <= ACHROMATIC_SPREAD) {
    baseAccent = NEUTRAL_ACCENT
  } else {
    const vivid: Rgb = [
      clampByte(((src[0] - minC) * 255) / spread),
      clampByte(((src[1] - minC) * 255) / spread),
      clampByte(((src[2] - minC) * 255) / spread),
    ]
    const sat = Math.min(MAX_ACCENT_SAT, Math.max(MIN_ACCENT_SAT, round((spread * MAX_ACCENT_SAT) / ACCENT_SPREAD_SCALE)))
    baseAccent = mix(PASTEL_ANCHOR, vivid, sat)
  }

  let accent: Rgb = WHITE
  for (let weight = 0; weight <= 100; weight++) {
    const candidate = mix(baseAccent, WHITE, weight)
    if (
      contrast(candidate, slab) >= 4.5 &&
      contrast(candidate, well) >= 4.5 &&
      contrast(candidate, raised) >= 3 &&
      contrast(onAccent, candidate) >= 4.5
    ) {
      accent = candidate
      break
    }
  }

  return {
    slab: hex(slab),
    surface: hex(surface),
    raised: hex(raised),
    well: hex(well),
    boundary: hex(boundary),
    text: hex(text),
    textMuted: hex(textMuted),
    accent: hex(accent),
    onAccent: hex(onAccent),
    dropContact: DROP_CONTACT,
    dropAmbient: DROP_AMBIENT,
    highlight: HIGHLIGHT,
    shade: SHADE,
  }
}

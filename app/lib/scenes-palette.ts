import { albumDominant } from '../../shared/utils/album-tint'
import { AMBIENT, ambientLuma, gradeAmbient } from '../../shared/utils/ambient'
import type { SceneName } from '../../shared/utils/kinetic'

export type SceneRgb = [number, number, number]

export interface ScenesPalette {
  /** Ungraded cover sRGB, or the scene's own edge color. All channels are 0–1. */
  tint: SceneRgb
  accent: SceneRgb
  vignette: SceneRgb
}

const VIDEO_COLORS = {
  aurora: { accent: '#c8fa7a', vignette: '#38ae80' },
  relief: { accent: '#f6a9ed', vignette: '#e026d6' },
  contours: { accent: '#89edf7', vignette: '#454548' },
} satisfies Record<SceneName, { accent: string; vignette: string }>

export const SCENES_BOX_INK = '#09080e'

function parseHex(value: string): SceneRgb | null {
  const hex = /^#?([0-9a-f]{6})$/i.exec(value.trim())?.[1]
  if (!hex) return null
  const rgb = Number.parseInt(hex, 16)
  return [(rgb >> 16) / 255, ((rgb >> 8) & 255) / 255, (rgb & 255) / 255]
}

export function fallbackScenesTint(colors: readonly string[]): SceneRgb | null {
  for (const color of colors) {
    const rgb = parseHex(color)
    if (rgb) return rgb
  }
  return null
}

/** The mockup's saturation-weighted histogram keeps dark cover borders out of the tint. */
export function sampleScenesTint(image: HTMLImageElement): SceneRgb | null {
  const size = AMBIENT.textureSize
  const scratch = document.createElement('canvas')
  scratch.width = scratch.height = size
  const context = scratch.getContext('2d', { willReadFrequently: true })
  if (!context) return null
  context.drawImage(image, 0, 0, size, size)
  const { data } = context.getImageData(0, 0, size, size)
  const buckets: ({ score: number; count: number; sum: SceneRgb } | undefined)[] = Array(4096)
  for (let i = 0; i < data.length; i += 4) {
    if (data[i + 3]! < 128) continue
    const r = data[i]!, g = data[i + 1]!, b = data[i + 2]!
    if (ambientLuma(r, g, b) < .14 * 255) continue
    const saturation = (Math.max(r, g, b) - Math.min(r, g, b)) / 255
    const key = (r >> 4) * 256 + (g >> 4) * 16 + (b >> 4)
    const bucket = buckets[key] ??= { score: 0, count: 0, sum: [0, 0, 0] }
    bucket.score += 1 + saturation ** 2 * 14
    bucket.count++
    bucket.sum[0] += r
    bucket.sum[1] += g
    bucket.sum[2] += b
  }
  let best: typeof buckets[number]
  for (const bucket of buckets) {
    if (bucket && (!best || bucket.score > best.score)) best = bucket
  }
  if (!best) {
    const darkDominant = albumDominant(data, size, size, 4)
    return darkDominant ? parseHex(darkDominant) : null
  }
  const { sum: [r, g, b], count } = best
  return [r / count / 255, g / count / 255, b / count / 255]
}

function linear(srgb: number) {
  return srgb <= .04045 ? srgb / 12.92 : ((srgb + .055) / 1.055) ** 2.4
}

/** OKLCH chroma is the length of the OKLab a/b vector. Measure before grading or lifting. */
function chroma([red, green, blue]: SceneRgb) {
  const r = linear(red), g = linear(green), b = linear(blue)
  const l = Math.cbrt(.4122214708 * r + .5363325363 * g + .0514459929 * b)
  const m = Math.cbrt(.2119034982 * r + .6806995451 * g + .1073969566 * b)
  const s = Math.cbrt(.0883024619 * r + .2817188376 * g + .6299787005 * b)
  return Math.hypot(
    1.9779984951 * l - 2.428592205 * m + .4505937099 * s,
    .0259040371 * l + .7827717662 * m - .808675766 * s,
  )
}

const luminance = ([r, g, b]: SceneRgb) => ambientLuma(linear(r), linear(g), linear(b))
const BOX_INK_LUMINANCE = luminance(parseHex(SCENES_BOX_INK)!)

export function resolveScenesPalette(scene: SceneName, cover: SceneRgb | null): ScenesPalette {
  const video = VIDEO_COLORS[scene]
  const tint = cover ?? parseHex(video.vignette)!
  const vignette = cover ? gradeAmbient(cover) : tint
  let accent = cover && chroma(cover) >= .08 ? vignette : parseHex(video.accent)!
  // Bright ink must read over the scene, and the same accent also backs the dark box ink.
  while ((luminance(accent) + .05) / (BOX_INK_LUMINANCE + .05) < 13) {
    const lift = (channel: number) => channel + (1 - channel) * .14
    accent = [lift(accent[0]), lift(accent[1]), lift(accent[2])]
  }
  return { tint, accent, vignette }
}

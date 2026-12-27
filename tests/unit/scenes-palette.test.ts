import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import contract from '../fixtures/scenes-studio-contract.json'
import { spatialQuality } from '../../app/lib/scenes-3d/quality'
import {
  BIG_PICTURE_SCENE_MODES,
  DEFAULT_SCENES_COLOR_GRADE,
  DEFAULT_SCENES_3D,
  sceneStill,
  sceneVariants,
  savedSceneVariant,
  SCENES_ATMOSPHERES,
  SCENES_BLEND_MODES,
  SCENES_BOX_INK,
  SCENES_COLOR_INTENSITIES,
  SCENES_COLOR_MODES,
  SCENES_COLOR_PRESETS,
  SCENES_COLOR_PRESET_SWATCHES,
  SCENES_HARMONIES,
  SCENES_HUD_STYLES,
  SCENES_LAYOUTS,
  SCENES_MOTION_SPEEDS,
  SCENES_MOTION_STYLES,
  SCENES_STUDIO_PRESETS,
  STUDIO_ARTWORK,
  SCENES_TYPOGRAPHIES,
  SCENE_SWATCHES,
  WEB_SCENES,
  atmosphereGain,
  bigPictureSceneChoice,
  bigPictureSceneMode,
  computeHarmonicSecondaryHex,
  fallbackScenesColors,
  fallbackScenesTint,
  motionSpeedParams,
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
  pickWebScene,
  resolveScenesPalette,
  type SceneRgb,
  type WebSceneName,
} from '../../app/lib/scenes-palette'

function srgbToLinear(c: number): number {
  return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4
}

function luminance([r, g, b]: SceneRgb): number {
  return 0.2126 * srgbToLinear(r) + 0.7152 * srgbToLinear(g) + 0.0722 * srgbToLinear(b)
}

function contrast(a: SceneRgb, b: SceneRgb): number {
  const la = luminance(a)
  const lb = luminance(b)
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05)
}

function parseHex(hex: string): SceneRgb {
  const n = Number.parseInt(hex.replace('#', ''), 16)
  return [(n >> 16) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255]
}

function rgbToOklch([red, green, blue]: SceneRgb): { L: number; C: number; h: number } {
  const r = srgbToLinear(red), g = srgbToLinear(green), b = srgbToLinear(blue)
  const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
  const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
  const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
  const L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
  const a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
  const bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
  return {
    L,
    C: Math.hypot(a, bb),
    h: (((Math.atan2(bb, a) * 180) / Math.PI) % 360 + 360) % 360,
  }
}

function hueSeparation(a: number, b: number): number {
  const diff = Math.abs((((a - b) % 360) + 360) % 360)
  return Math.min(diff, 360 - diff)
}

function expectValidRgbChannels(rgb: SceneRgb, label: string) {
  for (const channel of rgb) {
    expect(Number.isFinite(channel), `${label} finite`).toBe(true)
    expect(channel, `${label} >= 0`).toBeGreaterThanOrEqual(0)
    expect(channel, `${label} <= 1`).toBeLessThanOrEqual(1)
  }
}

const BOX_INK = parseHex(SCENES_BOX_INK)

describe('scenes-palette', () => {
  it('exposes all nine web scenes, modes, and swatches', () => {
    expect(WEB_SCENES).toEqual(contract.scenes)
    expect(BIG_PICTURE_SCENE_MODES).toEqual(contract.modes)
    expect(SCENES_BLEND_MODES).toEqual(contract.blendModes)
    expect(SCENES_LAYOUTS).toEqual(contract.layouts)
    expect(SCENES_TYPOGRAPHIES).toEqual(contract.typographies)
    expect(SCENES_MOTION_STYLES).toEqual(contract.motionStyles)
    expect(SCENES_MOTION_SPEEDS).toEqual(contract.speeds)
    expect(SCENES_HUD_STYLES).toEqual(contract.hud)
    for (const [normalize, limits] of [[normalizeScenesBlendBalance, contract.balance], [normalizeScenesHueShift, contract.hue]] as const) {
      expect(normalize(-100)).toBe(limits.min)
      expect(normalize(100)).toBe(limits.max)
      expect(normalize(NaN)).toBe(limits.default)
    }
    for (const scene of WEB_SCENES) {
      expect(SCENE_SWATCHES[scene]).toMatch(/^#[0-9a-f]{6}$/i)
    }
  })

  it('groups fixed looks under their own scene and keeps automatic rotation separate', () => {
    const { variants, automatic } = contract.navigation
    const catalog = Object.fromEntries(WEB_SCENES.filter(id => sceneVariants(id).length)
      .map(id => [id, sceneVariants(id).map(p => p.id)]))
    expect(catalog).toEqual(variants)
    expect(SCENES_STUDIO_PRESETS.filter(p => p.sceneMode === 'auto').map(p => p.id)).toEqual([automatic])
  })

  it('only restores a saved look on its own fixed scene and drops arbitrary layers', () => {
    const legacy = { blend: 'screen', layer: 'orbit', color: 'custom', preset: null, typography: 'serif' }
    expect(savedSceneVariant('single', 'horizon', null, legacy)?.id).toBe('cosmic-eclipse')
    expect(savedSceneVariant('single', 'horizon', 'original', legacy)).toBeNull()
    expect(savedSceneVariant('single', 'horizon', 'unknown', legacy)).toBeNull()
    expect(savedSceneVariant('single', 'horizon', null, { ...legacy, layer: 'velvet' })).toBeNull()
    expect(savedSceneVariant('single', 'prism', 'cosmic-eclipse', legacy)).toBeNull()
    for (const mode of ['auto', 'custom'] as const) {
      expect(savedSceneVariant(mode, 'horizon', 'cosmic-eclipse', legacy)).toBeNull()
    }
    expect(savedSceneVariant('single', 'relief', null, {
      ...legacy, blend: 'none', color: 'preset', preset: 'silver-noir',
    })?.id).toBe('silver-minimal')
  })

  it('keeps 3D optional in every mode, with dedicated stills and a shared eclipse', () => {
    const spec = contract.spatial3D
    expect(DEFAULT_SCENES_3D).toBe(spec.default)
    expect(BIG_PICTURE_SCENE_MODES).toEqual(spec.modes)
    expect(SCENES_BLEND_MODES).toEqual(spec.blends)
    const eclipse = SCENES_STUDIO_PRESETS.find(p => p.id === 'cosmic-eclipse')!
    expect([eclipse.singleScene, eclipse.blendMode, eclipse.blendScene]).toEqual(Object.values(spec.eclipse))
    expect(spec.fallback).toBe('original')
    for (const id of [...WEB_SCENES, ...SCENES_STUDIO_PRESETS.map(p => p.id)]) {
      const still = sceneStill(id, true)
      expect(still).toBe('/scenes/' + spec.stillPrefix + id + '.webp')
      const data = readFileSync(new URL('../../public' + still, import.meta.url))
      expect(data.toString('ascii', 8, 12), id).toBe('WEBP')
      expect(data.equals(readFileSync(new URL('../../public' + sceneStill(id, false), import.meta.url))), id).toBe(false)
    }
  })

  it('adapts only after sustained missed frames and recovers slowly without counting a pause', () => {
    const quality = spatialQuality(1000 / 60)
    const sample = (frames: number, ms: number) => {
      let scale = 1
      for (let i = 0; i < frames; i++) scale = quality(ms)
      return scale
    }
    expect(sample(40, 34)).toBe(1)
    expect(quality(30_000)).toBe(1)
    expect(sample(5, 34)).toBe(1)
    expect(sample(40, 34)).toBe(.875)
    expect(sample(200, 34)).toBe(.625)
    expect(quality(0)).toBe(.625)
    expect(sample(270, 17)).toBe(.625)
    expect(sample(90, 17)).toBe(.75)
    expect(sample(1100, 17)).toBe(1)
  })

  it('normalizes scene choices, modes, and single scenes', () => {
    expect(bigPictureSceneChoice('auto')).toBe('auto')
    for (const scene of WEB_SCENES) {
      expect(bigPictureSceneChoice(scene)).toBe(scene)
      expect(normalizeWebScene(scene)).toBe(scene)
    }
    for (const invalid of [null, undefined, '', 'classic', 'matrix', 42, {}]) {
      expect(bigPictureSceneChoice(invalid)).toBe('auto')
      expect(normalizeWebScene(invalid)).toBe('aurora')
      expect(normalizeWebScene(invalid, 'velvet')).toBe('velvet')
    }

    for (const mode of BIG_PICTURE_SCENE_MODES) expect(bigPictureSceneMode(mode)).toBe(mode)
    for (const invalid of [null, undefined, '', 'all', 'pool', 1, {}]) {
      expect(bigPictureSceneMode(invalid)).toBe('auto')
    }
  })

  it('normalizes custom scene pools from arrays or JSON strings and falls back when empty', () => {
    expect(normalizeScenePool(['orbit', 'velvet', 'orbit', 'invalid', 123, 'horizon'])).toEqual([
      'orbit',
      'velvet',
      'horizon',
    ])
    expect(normalizeScenePool('["caustics","horizon","caustics","bogus"]')).toEqual([
      'caustics',
      'horizon',
    ])
    expect(normalizeScenePool([])).toEqual([...WEB_SCENES])
    expect(normalizeScenePool(['nope'])).toEqual([...WEB_SCENES])
    expect(normalizeScenePool('not-json')).toEqual([...WEB_SCENES])
    expect(normalizeScenePool(null)).toEqual([...WEB_SCENES])
  })

  it('picks deterministic scenes across auto, single, and custom pool modes', () => {
    for (const section of [0, 1, 2, 7]) {
      expect(pickWebScene('single', 'horizon', ['orbit', 'velvet'], section, 'track-a')).toBe('horizon')
    }

    const autoSeen = new Set<WebSceneName>()
    for (let i = 0; i < WEB_SCENES.length; i++) {
      autoSeen.add(pickWebScene('auto', 'aurora', [], i, 'track-rotate'))
    }
    expect(autoSeen.size).toBe(WEB_SCENES.length)
    expect(pickWebScene('auto', 'aurora', [], 0, 'track-rotate')).toBe(
      pickWebScene('auto', 'aurora', [], WEB_SCENES.length, 'track-rotate'),
    )
    expect(pickWebScene('auto', 'aurora', [], -3, 'track-rotate')).toBe(
      pickWebScene('auto', 'aurora', [], 0, 'track-rotate'),
    )

    const subset: WebSceneName[] = ['orbit', 'velvet', 'caustics']
    const customPicked = [0, 1, 2, 3].map(i => pickWebScene('custom', 'aurora', subset, i, 'track-subset'))
    for (const picked of customPicked) expect(subset).toContain(picked)
    expect(new Set(customPicked.slice(0, 3)).size).toBe(3)
    expect(customPicked[3]).toBe(customPicked[0])

    expect(pickWebScene('custom', 'aurora', ['velvet'], 0, 'track-one')).toBe('velvet')
    expect(pickWebScene('custom', 'aurora', ['velvet'], 1, 'track-one')).toBe('velvet')
    expect(WEB_SCENES).toContain(pickWebScene('custom', 'aurora', [], 2, 'track-empty'))
  })

  it('extracts vibrant primary and distinct secondary colors from hex arrays', () => {
    expect(fallbackScenesColors([])).toBeNull()
    expect(fallbackScenesColors(['invalid', '#123'])).toBeNull()
    const pair = fallbackScenesColors(['#222224', '#e02d56', '#d8325d', '#2499e0'])
    expect(pair).not.toBeNull()
    expect(pair!.secondary).not.toBeNull()
    const primaryH = rgbToOklch(pair!.primary).h
    const secondaryH = rgbToOklch(pair!.secondary!).h
    expect(hueSeparation(primaryH, secondaryH)).toBeGreaterThanOrEqual(35)
    expect(fallbackScenesTint(['#222224', '#e02d56'])).toEqual(pair!.primary)

    const neutral = fallbackScenesColors(['#333333', '#777777'])
    expect(neutral).not.toBeNull()
    expect(neutral!.secondary).toBeNull()
  })

  it('guarantees contrast and chroma preservation for saturated album covers', () => {
    const covers: Record<string, SceneRgb> = {
      crimson: parseHex('#d91f26'),
      gold: parseHex('#e8a317'),
      violet: parseHex('#7c3aed'),
      emerald: parseHex('#12b878'),
      blue: parseHex('#1a55e8'),
      magenta: parseHex('#d928a8'),
    }

    for (const [name, cover] of Object.entries(covers)) {
      const palette = resolveScenesPalette('horizon', cover)
      for (const role of [palette.primary, palette.secondary, palette.accent, palette.deep, palette.vignette]) {
        expectValidRgbChannels(role, name)
      }

      expect(contrast(palette.accent, palette.deep), `${name} vs deep`).toBeGreaterThanOrEqual(7.0)
      expect(contrast(palette.accent, BOX_INK), `${name} vs box ink`).toBeGreaterThanOrEqual(7.5)

      const primaryLch = rgbToOklch(palette.primary)
      const secondaryLch = rgbToOklch(palette.secondary)
      const accentLch = rgbToOklch(palette.accent)
      const deepLch = rgbToOklch(palette.deep)

      expect(primaryLch.C, `${name} primary chroma`).toBeGreaterThanOrEqual(0.13)
      expect(secondaryLch.C, `${name} secondary chroma`).toBeGreaterThanOrEqual(0.11)
      expect(accentLch.C, `${name} accent chroma`).toBeGreaterThanOrEqual(0.08)
      expect(deepLch.L, `${name} deep lightness`).toBeLessThanOrEqual(0.14)
      expect(deepLch.C, `${name} deep chroma`).toBeGreaterThanOrEqual(0.02)
      expect(hueSeparation(primaryLch.h, secondaryLch.h), `${name} hue separation`).toBeGreaterThanOrEqual(30)
    }
  })

  it('honors a vibrant distinct secondary cover color and ignores near-identical ones', () => {
    const cover = parseHex('#e83a6f')
    const distinct = parseHex('#2ca8f0')
    const close = parseHex('#e64560')

    const withDistinct = resolveScenesPalette('nebula', cover, distinct)
    expect(hueSeparation(rgbToOklch(withDistinct.primary).h, rgbToOklch(withDistinct.secondary).h)).toBeGreaterThanOrEqual(90)
    expect(hueSeparation(rgbToOklch(withDistinct.secondary).h, rgbToOklch(distinct).h)).toBeLessThan(8)

    const withClose = resolveScenesPalette('nebula', cover, close)
    expect(hueSeparation(rgbToOklch(withClose.primary).h, rgbToOklch(withClose.secondary).h)).toBeGreaterThanOrEqual(35)
  })

  it('uses distinct curated cinematic fallback palettes for null and neutral covers across all nine scenes', () => {
    const seenPrimaryHues: number[] = []
    for (const scene of WEB_SCENES) {
      const fromNull = resolveScenesPalette(scene, null)
      const fromGrey = resolveScenesPalette(scene, parseHex('#6e6e72'))

      expect(fromGrey.primary).toEqual(fromNull.primary)
      expect(fromGrey.secondary).toEqual(fromNull.secondary)
      expect(fromGrey.accent).toEqual(fromNull.accent)
      expect(fromGrey.deep).toEqual(fromNull.deep)

      expect(contrast(fromNull.accent, fromNull.deep), `${scene} fallback vs deep`).toBeGreaterThanOrEqual(7.0)
      expect(contrast(fromNull.accent, BOX_INK), `${scene} fallback vs box ink`).toBeGreaterThanOrEqual(7.5)
      expect(rgbToOklch(fromNull.primary).C, `${scene} fallback primary chroma`).toBeGreaterThanOrEqual(0.14)
      expect(rgbToOklch(fromNull.secondary).C, `${scene} fallback secondary chroma`).toBeGreaterThanOrEqual(0.12)
      seenPrimaryHues.push(rgbToOklch(fromNull.primary).h)
    }

    const distinctHueBands = new Set(seenPrimaryHues.map(h => Math.round(h / 25)))
    expect(distinctHueBands.size).toBeGreaterThanOrEqual(6)
  })

  it('normalizes all Round 3 studio options, gains, and motion parameters', () => {
    for (const mode of SCENES_BLEND_MODES) expect(normalizeScenesBlendMode(mode)).toBe(mode)
    expect(normalizeScenesBlendMode('multiply')).toBe('none')

    expect(normalizeScenesBlendBalance(0.52)).toBe(0.52)
    expect(normalizeScenesBlendBalance('0.64')).toBe(0.64)
    expect(normalizeScenesBlendBalance(0.01)).toBe(0.15)
    expect(normalizeScenesBlendBalance(2.0)).toBe(0.85)
    expect(normalizeScenesBlendBalance('bad')).toBe(0.45)

    for (const mode of SCENES_COLOR_MODES) expect(normalizeScenesColorMode(mode)).toBe(mode)
    expect(normalizeScenesColorMode('invalid')).toBe('album')

    for (const preset of SCENES_COLOR_PRESETS) {
      expect(normalizeScenesColorPreset(preset)).toBe(preset)
      expect(SCENES_COLOR_PRESET_SWATCHES[preset].primary).toMatch(/^#[0-9a-f]{6}$/i)
      expect(SCENES_COLOR_PRESET_SWATCHES[preset].secondary).toMatch(/^#[0-9a-f]{6}$/i)
      expect(SCENES_COLOR_PRESET_SWATCHES[preset].deep).toMatch(/^#[0-9a-f]{6}$/i)
    }
    expect(normalizeScenesColorPreset('bogus')).toBe('obsidian-gold')

    expect(normalizeScenesHex('#AAbbCC', '#112233')).toBe('#aabbcc')
    expect(normalizeScenesHex('ff00aa', '#112233')).toBe('#ff00aa')
    expect(normalizeScenesHex('bad', '#112233')).toBe('#112233')

    for (const intensity of SCENES_COLOR_INTENSITIES) expect(normalizeScenesColorIntensity(intensity)).toBe(intensity)
    expect(normalizeScenesColorIntensity('max')).toBe('balanced')

    expect(normalizeScenesHueShift(35.6)).toBe(36)
    expect(normalizeScenesHueShift('-120')).toBe(-60)
    expect(normalizeScenesHueShift(120)).toBe(60)
    expect(normalizeScenesHueShift(-0)).toBe(0)
    expect(normalizeScenesHueShift('nope')).toBe(0)

    for (const atmosphere of SCENES_ATMOSPHERES) expect(normalizeScenesAtmosphere(atmosphere)).toBe(atmosphere)
    expect(normalizeScenesAtmosphere('dark')).toBe('balanced')
    expect(atmosphereGain('velvet')).toBe(0.78)
    expect(atmosphereGain('balanced')).toBe(1.0)
    expect(atmosphereGain('radiant')).toBe(1.24)

    for (const layout of SCENES_LAYOUTS) expect(normalizeScenesLayout(layout)).toBe(layout)
    expect(normalizeScenesLayout('wide')).toBe('editorial')

    for (const typo of SCENES_TYPOGRAPHIES) expect(normalizeScenesTypography(typo)).toBe(typo)
    expect(normalizeScenesTypography('comic')).toBe('display')

    for (const style of SCENES_MOTION_STYLES) expect(normalizeScenesMotionStyle(style)).toBe(style)
    expect(normalizeScenesMotionStyle('bounce')).toBe('fluid')

    for (const speed of SCENES_MOTION_SPEEDS) expect(normalizeScenesMotionSpeed(speed)).toBe(speed)
    expect(normalizeScenesMotionSpeed('turbo')).toBe('normal')
    expect(motionSpeedParams('calm')).toEqual({ timeScale: 0.62, reactivity: 0.72, wordInScale: 1.28 })
    expect(motionSpeedParams('normal')).toEqual({ timeScale: 1.0, reactivity: 1.0, wordInScale: 1.0 })
    expect(motionSpeedParams('energetic')).toEqual({ timeScale: 1.42, reactivity: 1.32, wordInScale: 0.78 })

    expect(SCENES_HUD_STYLES).toEqual(['glass', 'floating', 'minimal'])
    for (const hudStyle of SCENES_HUD_STYLES) expect(normalizeScenesHudStyle(hudStyle)).toBe(hudStyle)
    for (const invalid of [null, undefined, '', 'solid', 'dock', 42, {}]) {
      expect(normalizeScenesHudStyle(invalid)).toBe('glass')
    }
  })

  it('computes gamut-mapped OKLCH harmonic secondary hexes', () => {
    const baseHex = '#e6396b'
    const baseHue = rgbToOklch(parseHex(baseHex)).h
    const expectedAngles: Record<(typeof SCENES_HARMONIES)[number], number> = {
      analogous: 42,
      complementary: 180,
      triadic: 120,
    }
    for (const harmony of SCENES_HARMONIES) {
      const hex = computeHarmonicSecondaryHex(baseHex, harmony)
      expect(hex).toMatch(/^#[0-9a-f]{6}$/)
      const rotatedHue = rgbToOklch(parseHex(hex)).h
      expect(hueSeparation(baseHue, rotatedHue), harmony).toBeGreaterThanOrEqual(expectedAngles[harmony] - 6)
    }
    // Monochrome inputs stay valid hex strings.
    expect(computeHarmonicSecondaryHex('#888888', 'complementary')).toMatch(/^#[0-9a-f]{6}$/)
  })

  it('preserves exact Round 2 output with default grade and enforces contrast across all 6 color presets, intensities, and atmospheres', () => {
    const cover = parseHex('#2c88c9')
    expect(resolveScenesPalette('aurora', cover, null, DEFAULT_SCENES_COLOR_GRADE)).toEqual(
      resolveScenesPalette('aurora', cover, null),
    )

    for (const preset of SCENES_COLOR_PRESETS) {
      for (const intensity of SCENES_COLOR_INTENSITIES) {
        for (const atmosphere of SCENES_ATMOSPHERES) {
          for (const hueShift of [-60, 0, 60]) {
            const palette = resolveScenesPalette('horizon', cover, null, {
              mode: 'preset',
              preset,
              intensity,
              atmosphere,
              hueShift,
            })
            for (const role of [palette.primary, palette.secondary, palette.accent, palette.deep, palette.vignette]) {
              expectValidRgbChannels(role, `${preset}:${intensity}:${atmosphere}:${hueShift}`)
            }
            expect(contrast(palette.accent, palette.deep), `${preset}:${intensity}:${atmosphere}:${hueShift} vs deep`)
              .toBeGreaterThanOrEqual(7.0)
            expect(contrast(palette.accent, BOX_INK), `${preset}:${intensity}:${atmosphere}:${hueShift} vs box`)
              .toBeGreaterThanOrEqual(7.5)
          }
        }
      }
    }

    // silver-noir intentionally keeps restrained low-chroma silvery elegance.
    const silver = resolveScenesPalette('relief', cover, null, {
      mode: 'preset',
      preset: 'silver-noir',
      intensity: 'subtle',
      atmosphere: 'velvet',
    })
    expect(rgbToOklch(silver.primary).C).toBeLessThan(0.04)
    expect(rgbToOklch(silver.accent).C).toBeLessThan(0.04)
  })

  it('handles extreme custom colors, hue shift, and intensity levels while guaranteeing WCAG contrast', () => {
    const extremes = ['#000000', '#ffffff', '#ff0000', '#00ff00', '#0000ff', '#ffff00']
    for (const primaryHex of extremes) {
      for (const secondaryHex of ['#000000', '#ffffff', '#00ffff', '#ff00ff']) {
        for (const intensity of SCENES_COLOR_INTENSITIES) {
          for (const hueShift of [-45, 0, 45]) {
            const palette = resolveScenesPalette('prism', null, null, {
              mode: 'custom',
              customPrimary: primaryHex,
              customSecondary: secondaryHex,
              intensity,
              hueShift,
              atmosphere: 'radiant',
            })
            for (const role of [palette.primary, palette.secondary, palette.accent, palette.deep, palette.vignette]) {
              expectValidRgbChannels(role, `custom ${primaryHex}/${secondaryHex}`)
            }
            expect(contrast(palette.accent, palette.deep), `custom ${primaryHex} vs deep`).toBeGreaterThanOrEqual(7.0)
            expect(contrast(palette.accent, BOX_INK), `custom ${primaryHex} vs box`).toBeGreaterThanOrEqual(7.5)
          }
        }
      }
    }

    // Verify hue shift actually rotates album primary hue and intensity scales chroma.
    const baseCover = parseHex('#e04b7a')
    const shifted = resolveScenesPalette('velvet', baseCover, null, { mode: 'album', hueShift: 55 })
    const unshifted = resolveScenesPalette('velvet', baseCover, null)
    expect(hueSeparation(rgbToOklch(unshifted.primary).h, rgbToOklch(shifted.primary).h)).toBeGreaterThanOrEqual(45)

    const subtle = resolveScenesPalette('velvet', baseCover, null, { mode: 'album', intensity: 'subtle' })
    const vivid = resolveScenesPalette('velvet', baseCover, null, { mode: 'album', intensity: 'vivid' })
    expect(rgbToOklch(vivid.primary).C).toBeGreaterThan(rgbToOklch(subtle.primary).C)

    const velvetFloor = resolveScenesPalette('velvet', baseCover, null, { mode: 'album', atmosphere: 'velvet' })
    const radiantFloor = resolveScenesPalette('velvet', baseCover, null, { mode: 'album', atmosphere: 'radiant' })
    expect(rgbToOklch(radiantFloor.deep).L).toBeGreaterThan(rgbToOklch(velvetFloor.deep).L)
  })

  it('defines all studio presets with distinct configurations', () => {
    expect(SCENES_STUDIO_PRESETS.map(p => ({
      id: p.id, mode: p.sceneMode, base: p.singleScene, blend: p.blendMode,
      hud: p.hudStyle, ...(p.artwork && { artwork: true }),
      layer: p.blendMode === 'none' ? null : p.blendScene, layout: p.layout, type: p.typography,
    }))).toEqual(contract.presets)
    for (const id of [...contract.scenes, ...contract.presets.map(p => p.id)]) {
      const data = readFileSync(new URL(`../../public/scenes/${id}.webp`, import.meta.url))
      expect(data.toString('ascii', 8, 12), id).toBe('WEBP')
    }

    for (const preset of SCENES_STUDIO_PRESETS) {
      expect(BIG_PICTURE_SCENE_MODES).toContain(preset.sceneMode)
      expect(WEB_SCENES).toContain(preset.singleScene)
      expect(preset.scenePool.length).toBeGreaterThan(0)
      for (const scene of preset.scenePool) expect(WEB_SCENES).toContain(scene)
      expect(SCENES_BLEND_MODES).toContain(preset.blendMode)
      expect(WEB_SCENES).toContain(preset.blendScene)
      expect(preset.blendBalance).toBeGreaterThanOrEqual(0.15)
      expect(preset.blendBalance).toBeLessThanOrEqual(0.85)
      expect(SCENES_COLOR_MODES).toContain(preset.colorMode)
      expect(SCENES_COLOR_PRESETS).toContain(preset.colorPreset)
      expect(SCENES_COLOR_INTENSITIES).toContain(preset.colorIntensity)
      expect(SCENES_ATMOSPHERES).toContain(preset.atmosphere)
      expect(SCENES_LAYOUTS).toContain(preset.layout)
      expect(SCENES_TYPOGRAPHIES).toContain(preset.typography)
      expect(SCENES_MOTION_STYLES).toContain(preset.motionStyle)
      expect(SCENES_MOTION_SPEEDS).toContain(preset.motionSpeed)
      expect(SCENES_HUD_STYLES).toContain(preset.hudStyle)

      const resolved = resolveScenesPalette(preset.singleScene, null, null, {
        mode: preset.colorMode,
        preset: preset.colorPreset,
        intensity: preset.colorIntensity,
        hueShift: preset.hueShift,
        atmosphere: preset.atmosphere,
      })
      expect(contrast(resolved.accent, resolved.deep), `${preset.id} vs deep`).toBeGreaterThanOrEqual(7.0)
      expect(contrast(resolved.accent, BOX_INK), `${preset.id} vs box`).toBeGreaterThanOrEqual(7.5)
    }

    expect(new Set(SCENES_STUDIO_PRESETS.map(p => p.id)).size).toBe(contract.presets.length)
  })

  it('assigns dedicated artwork only by explicit selection, even with matching legacy colors', () => {
    for (const scene of WEB_SCENES) {
      const works = sceneVariants(scene).filter(p => p.artwork)
      const expected = contract.presets.filter(p => p.artwork && p.base === scene).map(p => p.id)
      expect(works.map(p => p.id), scene).toEqual(expected)
      expect(works.length, scene).toBeGreaterThan(0)
      for (const card of works) {
        expect(card.artwork).toBe(card.id)
        expect(STUDIO_ARTWORK[card.artwork!]).toBe(scene)
        const legacy = {
          blend: 'none', layer: null, color: card.colorMode, preset: card.colorPreset, typography: card.typography,
        }
        expect(savedSceneVariant('single', scene, card.id, legacy)).toBe(card)
        expect(savedSceneVariant('single', scene, null, legacy)).toBeNull()
      }
    }
  })
})

import { describe, expect, it } from 'vitest'
import social from '../fixtures/social-contract.json'
import { clayTint, profileClayTint, type ClayTint } from '../../shared/utils/clay-tint'
import contract from '../fixtures/clay-tint-contract.json'

const linear = (byte: number) => {
  const s = byte / 255
  return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4
}
const rgb = (hex: string) => [1, 3, 5].map(offset => Number.parseInt(hex.slice(offset, offset + 2), 16))
const luminance = (hex: string) => {
  const [r, g, b] = rgb(hex).map(linear)
  return 0.2126 * r! + 0.7152 * g! + 0.0722 * b!
}
const contrast = (a: string, b: string) => {
  const la = luminance(a)
  const lb = luminance(b)
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05)
}

const COLOR_FIELDS = ['slab', 'surface', 'raised', 'well', 'boundary', 'text', 'textMuted', 'accent', 'onAccent'] as const
const ALPHA_FIELDS = ['dropContact', 'dropAmbient', 'highlight', 'shade'] as const

function assertContrastFloors(tint: ClayTint, label: string) {
  expect(luminance(tint.slab), `${label} slab luminance <= 0.08`).toBeLessThanOrEqual(0.08)
  expect(contrast(tint.boundary, tint.well), `${label} boundary on well`).toBeGreaterThanOrEqual(3)
  expect(contrast(tint.boundary, tint.surface), `${label} boundary on surface`).toBeGreaterThanOrEqual(3)
  expect(contrast(tint.boundary, tint.raised), `${label} boundary on raised`).toBeGreaterThanOrEqual(3)
  for (const ground of ['well', 'slab', 'surface', 'raised'] as const) {
    expect(contrast(tint.text, tint[ground]), `${label} text on ${ground}`).toBeGreaterThanOrEqual(4.5)
    expect(contrast(tint.textMuted, tint[ground]), `${label} textMuted on ${ground}`).toBeGreaterThanOrEqual(4.5)
  }
  expect(contrast(tint.accent, tint.slab), `${label} accent on slab`).toBeGreaterThanOrEqual(4.5)
  expect(contrast(tint.accent, tint.well), `${label} accent on well`).toBeGreaterThanOrEqual(4.5)
  expect(contrast(tint.accent, tint.raised), `${label} accent on raised`).toBeGreaterThanOrEqual(3)
  expect(contrast(tint.onAccent, tint.accent), `${label} onAccent on accent`).toBeGreaterThanOrEqual(4.5)
}

describe('social profile contrast', () => {
  const rule = social.friendsPanel.contrast
  it('preserves the banner and switches ink at the contrast crossover', () => {
    expect(profileClayTint('#757575').text).toBe(rule.darkInk)
    expect(profileClayTint('#767676').text).toBe(rule.lightInk)
    expect(profileClayTint('#F8ECB6').text).toBe(rule.lightInk)
    expect(profileClayTint('#4F2917').text).toBe(rule.darkInk)
  })
  it('keeps readable controls across greys, saturated colours and actual banners', () => {
    const colors = ['#F8ECB6', '#F6D8B3', '#4F2917', '#FF0000', '#00FF00', '#0000FF', '#00FFFF', '#FF00FF', '#FFFF00']
    for (let n = 0; n <= 255; n++) colors.push('#' + n.toString(16).padStart(2, '0').repeat(3))
    for (const color of colors) {
      const tint = profileClayTint(color)
      expect(tint.slab).toBe(color.toUpperCase())
      for (const surface of [tint.slab, tint.raised, tint.surface, tint.well]) {
        for (const ink of [tint.text, tint.textMuted, tint.accent])
          expect(contrast(surface, ink), color + ' ' + ink).toBeGreaterThanOrEqual(rule.text)
        expect(contrast(surface, tint.boundary)).toBeGreaterThanOrEqual(rule.boundary)
      }
      expect(contrast(tint.accent, tint.onAccent)).toBeGreaterThanOrEqual(rule.text)
    }
  })
})

describe('clay tint contract', () => {
  it.each(contract.tints)('derives $name ($input)', ({ name, input, expected }) => {
    const actual = clayTint(input)
    expect(actual).toEqual(expected)
    for (const key of COLOR_FIELDS) expect(actual[key], `${name}.${key}`).toMatch(/^#[0-9A-F]{6}$/)
    for (const key of ALPHA_FIELDS) expect(actual[key], `${name}.${key}`).toMatch(/^#[0-9A-F]{8}$/)
    assertContrastFloors(actual, name)
  })

  it('uses the neutral dark base for missing or whitespace input and accepts unprefixed lowercase hex', () => {
    expect(clayTint()).toEqual(clayTint('#09090B'))
    expect(clayTint(null)).toEqual(clayTint('#09090B'))
    expect(clayTint('  f2e9d8  ')).toEqual(clayTint('#F2E9D8'))
  })

  it('preserves dark slab inputs verbatim and clamps bright inputs to luminance <= 0.08', () => {
    expect(clayTint('#211A30').slab).toBe('#211A30')
    expect(clayTint('#003B00').slab).toBe('#003B00')
    expect(luminance(clayTint('#FFFFFF').slab)).toBeLessThanOrEqual(0.08)
  })

  it('satisfies every contrast floor across the sRGB cube', () => {
    for (let r = 0; r <= 255; r += 51) {
      for (let g = 0; g <= 255; g += 51) {
        for (let b = 0; b <= 255; b += 51) {
          const hex = '#' + [r, g, b].map(c => c.toString(16).padStart(2, '0')).join('')
          assertContrastFloors(clayTint(hex), hex)
        }
      }
    }
  })
})

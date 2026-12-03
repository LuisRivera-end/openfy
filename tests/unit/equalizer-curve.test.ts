import { describe, expect, it } from 'vitest'
import { equalizerBandSlopes, equalizerCurvePaths } from '../../app/lib/equalizer-curve'
import { EQ_MAX_GAIN_DB, EQ_PRESETS } from '../../shared/utils/equalizer'

const geometry = { width: 1000, height: 224, inset: 22, maxGainDb: EQ_MAX_GAIN_DB }
const bandX = (index: number) => (index + 0.5) * geometry.width / 10
const gainY = (db: number) => geometry.height / 2 - db * (geometry.height - 2 * geometry.inset) / (2 * geometry.maxGainDb)

interface CubicSegment {
  x0: number
  y0: number
  cx1: number
  cy1: number
  cx2: number
  cy2: number
  x1: number
  y1: number
}

function parseCurvePath(path: string): { start: [number, number]; segments: CubicSegment[] } {
  const moveMatch = path.match(/^M(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)/)
  expect(moveMatch).not.toBeNull()
  let x0 = Number(moveMatch![1])
  let y0 = Number(moveMatch![2])
  const start: [number, number] = [x0, y0]
  const segments: CubicSegment[] = []
  const cubicRe = /C(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)/g
  for (const match of path.matchAll(cubicRe)) {
    const seg: CubicSegment = {
      x0,
      y0,
      cx1: Number(match[1]),
      cy1: Number(match[2]),
      cx2: Number(match[3]),
      cy2: Number(match[4]),
      x1: Number(match[5]),
      y1: Number(match[6]),
    }
    segments.push(seg)
    x0 = seg.x1
    y0 = seg.y1
  }
  return { start, segments }
}

const evalCubic = (p0: number, c1: number, c2: number, p1: number, t: number) => {
  const u = 1 - t
  return u * u * u * p0 + 3 * u * u * t * c1 + 3 * u * t * t * c2 + t * t * t * p1
}

describe('equalizerCurvePaths', () => {
  it('starts, passes through, and ends exactly on every band point', () => {
    const bands = [-11, -7.5, -1, 4.5, 5.5, 4.5, 7.5, 1.5, 9, -8]
    const { curvePath, fillPath } = equalizerCurvePaths(bands, geometry)
    const { start, segments } = parseCurvePath(curvePath)

    expect(segments).toHaveLength(9)
    expect(start[0]).toBeCloseTo(bandX(0), 2)
    expect(start[1]).toBeCloseTo(gainY(bands[0]!), 2)

    segments.forEach((seg, index) => {
      expect(seg.x1).toBeCloseTo(bandX(index + 1), 2)
      expect(seg.y1).toBeCloseTo(gainY(bands[index + 1]!), 2)
    })

    const zeroY = gainY(0).toFixed(2)
    expect(fillPath).toBe(`${curvePath} L${bandX(9).toFixed(2)},${zeroY} L${bandX(0).toFixed(2)},${zeroY} Z`)
  })

  it('maintains C1 continuity and monotonicity without overshoot across all presets and extremes', () => {
    const cases = [
      ...EQ_PRESETS.map(preset => preset.bands),
      [-12, 12, -12, 12, -12, 12, -12, 12, -12, 12],
      [0, 0, 0, 12, 12, 0, 0, 0, 0, 0],
      [-12, -6, 0, 0, 6, 12, 12, 6, 0, -12],
    ]

    for (const bands of cases) {
      const { curvePath } = equalizerCurvePaths(bands, geometry)
      const { segments } = parseCurvePath(curvePath)
      expect(segments).toHaveLength(9)

      for (let i = 0; i < segments.length; i++) {
        const seg = segments[i]!
        const minY = Math.min(seg.y0, seg.y1)
        const maxY = Math.max(seg.y0, seg.y1)
        for (let step = 0; step <= 20; step++) {
          const y = evalCubic(seg.y0, seg.cy1, seg.cy2, seg.y1, step / 20)
          expect(y).toBeGreaterThanOrEqual(minY - 0.05)
          expect(y).toBeLessThanOrEqual(maxY + 0.05)
        }
        if (i > 0) {
          const prev = segments[i - 1]!
          // Both segments share x-step dx = 100, so matching (y1 - cy2) and (cy1 - y0) guarantees C1 continuity.
          expect(prev.y1 - prev.cy2).toBeCloseTo(seg.cy1 - seg.y0, 1)
        }
      }
    }
  })

  it('keeps flat segments completely flat and handles non-finite inputs safely', () => {
    expect(equalizerBandSlopes([0, 0, 0, 0, 0, 0, 0, 0, 0, 0])).toEqual(new Array(10).fill(0))
    const { curvePath, fillPath } = equalizerCurvePaths([Number.NaN, 3, Number.POSITIVE_INFINITY, -3, 0, 0, 0, 0, 0, 0], geometry)
    expect(curvePath).not.toContain('NaN')
    expect(fillPath).not.toContain('NaN')
  })
})

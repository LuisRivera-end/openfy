import { EQ_BAND_COUNT, EQ_MAX_GAIN_DB } from '../../shared/utils/equalizer'

export interface EqualizerCurveGeometry {
  width: number
  height: number
  inset: number
  maxGainDb?: number
}

export interface EqualizerCurvePaths {
  curvePath: string
  fillPath: string
}

const finiteOrZero = (value: number) => (Number.isFinite(value) ? value : 0)

/**
 * Monotone cubic Hermite (PCHIP) slopes in dB per band step for equally spaced bands.
 * Preserves local extrema and flat plateaus without overshoot or ringing.
 */
export function equalizerBandSlopes(values: readonly number[]): number[] {
  const count = values.length
  if (count <= 1) return new Array(count).fill(0)

  const deltas = Array.from({ length: count - 1 }, (_, i) => finiteOrZero(values[i + 1]!) - finiteOrZero(values[i]!))
  const slopes = new Array<number>(count).fill(0)

  for (let i = 1; i < count - 1; i++) {
    const prev = deltas[i - 1]!
    const next = deltas[i]!
    if (prev * next > 0) {
      slopes[i] = (2 * prev * next) / (prev + next)
    }
  }

  const endpointSlope = (first: number, second: number) => {
    if (first === 0) return 0
    let slope = (3 * first - second) / 2
    if (slope * first <= 0) return 0
    if (first * second <= 0 && Math.abs(slope) > 2 * Math.abs(first)) slope = 2 * first
    return slope
  }

  slopes[0] = endpointSlope(deltas[0]!, deltas[1] ?? deltas[0]!)
  slopes[count - 1] = endpointSlope(deltas[count - 2]!, deltas[count - 3] ?? deltas[count - 2]!)
  return slopes
}

const fmt = (value: number) => value.toFixed(2)

/**
 * Builds SVG cubic Bezier paths for the equalizer curve and zero-referenced fill
 * passing directly through each band point `(bandX(i), pointsDb[i])`.
 */
export function equalizerCurvePaths(
  pointsDb: readonly number[],
  { width, height, inset, maxGainDb = EQ_MAX_GAIN_DB }: EqualizerCurveGeometry,
): EqualizerCurvePaths {
  const count = pointsDb.length || EQ_BAND_COUNT
  const span = height - 2 * inset
  const stepX = width / count
  const bandX = (index: number) => (index + 0.5) * stepX
  const gainY = (db: number) => height / 2 - db * span / (2 * maxGainDb)
  const dbToDy = -span / (2 * maxGainDb)

  const values = pointsDb.length ? pointsDb.map(finiteOrZero) : new Array<number>(EQ_BAND_COUNT).fill(0)
  const slopes = equalizerBandSlopes(values)

  const segments: string[] = [`M${fmt(bandX(0))},${fmt(gainY(values[0]!))}`]
  for (let i = 0; i < count - 1; i++) {
    const x0 = bandX(i)
    const x1 = bandX(i + 1)
    const y0 = gainY(values[i]!)
    const y1 = gainY(values[i + 1]!)
    const dy0 = slopes[i]! * dbToDy
    const dy1 = slopes[i + 1]! * dbToDy

    segments.push(
      `C${fmt(x0 + stepX / 3)},${fmt(y0 + dy0 / 3)} ${fmt(x1 - stepX / 3)},${fmt(y1 - dy1 / 3)} ${fmt(x1)},${fmt(y1)}`,
    )
  }

  const curvePath = segments.join(' ')
  const zeroY = fmt(gainY(0))
  const fillPath = `${curvePath} L${fmt(bandX(count - 1))},${zeroY} L${fmt(bandX(0))},${zeroY} Z`
  return { curvePath, fillPath }
}

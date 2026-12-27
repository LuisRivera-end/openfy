// Count late draws over complete windows. A resize or tab switch must not count as GPU pressure.
export function spatialQuality(interval: number) {
  let scale = 1, elapsed = 0, draws = 0, late = 0, stable = 0
  return (ms: number) => {
    if (ms <= 0 || ms > 500) {
      elapsed = draws = late = stable = 0
      return scale
    }
    elapsed += ms
    draws++
    if (ms > interval * 1.42) late++
    if (elapsed >= 1500) {
      const ratio = late / draws
      stable = ratio < .04 ? stable + 1 : 0
      if (ratio > .20) scale = Math.max(.625, scale - .125)
      if (stable >= 4) {
        scale = Math.min(1, scale + .125)
        stable = 0
      }
      elapsed = draws = late = 0
    }
    return scale
  }
}

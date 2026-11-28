/**
 * Static curve of the Web Audio DynamicsCompressorNode, reproduced from the specification (and the Blink/WebKit
 * implementation behind it) so the graph can cancel the node's automatic makeup gain.
 *
 * The specification multiplies the output by (1 / fullRangeGain) ^ 0.6, where fullRangeGain is the compressor's
 * static response to a full-scale (1.0) input. Without compensating it, a signal below the threshold would come
 * out louder than it went in. `limiterMakeupGain` returns that factor; the graph places its inverse after the node.
 */
const dbToLinear = (db: number) => 10 ** (db / 20)
const linearToDb = (linear: number) => 20 * Math.log10(linear)

export interface LimiterCurve { thresholdDb: number, kneeDb: number, ratio: number }

export function limiterMakeupGain({ thresholdDb, kneeDb, ratio }: LimiterCurve): number {
  const linearThreshold = dbToLinear(thresholdDb)
  const kneeThresholdDb = thresholdDb + kneeDb
  const kneeThreshold = dbToLinear(kneeThresholdDb)
  const kneeCurve = (x: number, k: number) => x < linearThreshold ? x : linearThreshold + (1 - Math.exp(-k * (x - linearThreshold))) / k
  const slopeAt = (x: number, k: number) => {
    if (x < linearThreshold) return 1
    const x2 = x * 1.001
    return (linearToDb(kneeCurve(x2, k)) - linearToDb(kneeCurve(x, k))) / (linearToDb(x2) - linearToDb(x))
  }
  // Same geometric bisection the engines use to find the curvature that matches the 1:ratio slope at the knee.
  let low = 0.1, high = 10000, k = 5
  for (let i = 0; i < 15; i++) {
    if (slopeAt(kneeThreshold, k) < 1 / ratio) high = k; else low = k
    k = Math.sqrt(low * high)
  }
  const yKneeDb = linearToDb(kneeCurve(kneeThreshold, k))
  const saturate = (x: number) => x < kneeThreshold ? kneeCurve(x, k) : dbToLinear(yKneeDb + (1 / ratio) * (linearToDb(x) - kneeThresholdDb))
  return (1 / saturate(1)) ** 0.6
}

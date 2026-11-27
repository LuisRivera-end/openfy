/**
 * Loudness normalization ("Ajustar volumen") rules shared by every client. The gain is applied
 * after the equalizer and followed by a limiter. Pinned by tests/fixtures/audio-effects-contract.json.
 */
export const TARGET_LUFS = -16
export const MAX_BOOST_DB = 6
export const PEAK_CEILING_DBTP = -1
export const GAIN_RAMP_MS = 50
export const LIMITER = { thresholdDb: -1, attackMs: 5, releaseMs: 100 } as const
/** ReplayGain 2.0 reference loudness. */
export const REPLAYGAIN_REFERENCE_LUFS = -18
/**
 * Provisional: YouTube reports `loudnessDb` relative to a reference of about -14 LUFS.
 * Phase F1 calibrates this against ffmpeg ebur128 measurements of real streams.
 */
export const YOUTUBE_REFERENCE_LUFS = -14

export interface LoudnessInfo { integrated?: number | null, truePeak?: number | null }

const finite = (value: unknown): value is number => typeof value === 'number' && Number.isFinite(value)
export const dbToGain = (db: number) => 10 ** (db / 20)
export const gainToDb = (gain: number) => 20 * Math.log10(gain)

/**
 * Normalization gain in dB for a track. Reaches TARGET_LUFS and never boosts more than MAX_BOOST_DB.
 * The peak ceiling only limits a boost (gain <= max(0, PEAK_CEILING_DBTP - truePeak)): a loud track
 * with a hot peak is still attenuated to the target and the limiter handles the remaining peaks.
 * A track whose peak is unknown is never boosted. Rounded to 0.01 dB with Math.round semantics.
 */
export function normalizationGain(info: LoudnessInfo | null | undefined): number {
  if (!info || !finite(info.integrated)) return 0
  let gain = TARGET_LUFS - info.integrated
  if (finite(info.truePeak)) gain = Math.min(gain, Math.max(0, PEAK_CEILING_DBTP - info.truePeak))
  else gain = Math.min(gain, 0)
  gain = Math.min(gain, MAX_BOOST_DB)
  return Math.round(gain * 100) / 100 + 0
}

/** ReplayGain track gain (dB, relative to -18 LUFS) to integrated loudness. */
export const replayGainToLufs = (trackGainDb: number) => REPLAYGAIN_REFERENCE_LUFS - trackGainDb
/** ReplayGain linear peak to dB. */
export const replayGainPeakToDb = (linearPeak: number) => 20 * Math.log10(linearPeak)
/** YouTube `loudnessDb` to an approximate integrated loudness. */
export const youtubeLoudnessToLufs = (loudnessDb: number) => YOUTUBE_REFERENCE_LUFS + loudnessDb

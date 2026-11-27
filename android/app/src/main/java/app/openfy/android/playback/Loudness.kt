package app.openfy.android.playback

import kotlin.math.floor
import kotlin.math.log10
import kotlin.math.pow

/**
 * Loudness normalization ("Ajustar volumen") rules. Twin of shared/utils/loudness.ts, pinned by
 * tests/fixtures/audio-effects-contract.json. The gain is applied after the equalizer and followed by a limiter.
 */
object Loudness {
    const val TARGET_LUFS = -16.0
    const val MAX_BOOST_DB = 6.0
    const val PEAK_CEILING_DBTP = -1.0
    const val GAIN_RAMP_MS = 50.0
    const val LIMITER_THRESHOLD_DB = -1.0
    const val LIMITER_ATTACK_MS = 5.0
    const val LIMITER_RELEASE_MS = 100.0
    /** ReplayGain 2.0 reference loudness. */
    const val REPLAYGAIN_REFERENCE_LUFS = -18.0
    /** Provisional, as on the other clients: YouTube reports `loudnessDb` relative to about -14 LUFS. */
    const val YOUTUBE_REFERENCE_LUFS = -14.0
}

/** Measured or reported loudness of a track; `truePeakDb == null` means the peak is unknown. */
data class LoudnessInfo(val integrated: Double?, val truePeakDb: Double?)

fun dbToGain(db: Double) = 10.0.pow(db / 20)
fun gainToDb(gain: Double) = 20 * log10(gain)

private fun Double?.finite() = this != null && this.isFinite()

/**
 * Normalization gain in dB for a track. Reaches the target, never boosts more than [Loudness.MAX_BOOST_DB], never lets the
 * true peak pass the ceiling, and never boosts when the peak is unknown.
 */
fun normalizationGain(info: LoudnessInfo?): Double {
    if (info == null || !info.integrated.finite()) return 0.0
    var gain = Loudness.TARGET_LUFS - info.integrated!!
    gain = if (info.truePeakDb.finite()) minOf(gain, Loudness.PEAK_CEILING_DBTP - info.truePeakDb!!) else minOf(gain, 0.0)
    gain = minOf(gain, Loudness.MAX_BOOST_DB)
    return floor(gain * 100 + 0.5) / 100 + 0.0
}

/** ReplayGain track gain (dB, relative to -18 LUFS) to integrated loudness. */
fun replayGainToLufs(trackGainDb: Double) = Loudness.REPLAYGAIN_REFERENCE_LUFS - trackGainDb
/** ReplayGain linear peak to dB. */
fun replayGainPeakToDb(linearPeak: Double) = 20 * log10(linearPeak)
/** YouTube `loudnessDb` to an approximate integrated loudness. */
fun youtubeLoudnessToLufs(loudnessDb: Double) = Loudness.YOUTUBE_REFERENCE_LUFS + loudnessDb

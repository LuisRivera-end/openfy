namespace Openfy.Core;

/// <summary>
/// Loudness normalization ("Ajustar volumen") rules shared with the PWA (shared/utils/loudness.ts) and
/// Android. The gain is applied after the equalizer and followed by a limiter. Pinned by
/// tests/fixtures/audio-effects-contract.json.
/// </summary>
public static class Loudness
{
    public const double TargetLufs = -16;
    public const double MaxBoostDb = 6;
    public const double PeakCeilingDbtp = -1;
    public const double GainRampMs = 50;
    public const double LimiterThresholdDb = -1;
    public const double LimiterAttackMs = 5;
    public const double LimiterReleaseMs = 100;
    /// <summary>ReplayGain 2.0 reference loudness.</summary>
    public const double ReplayGainReferenceLufs = -18;
    /// <summary>YouTube reports loudnessDb relative to -14 LUFS (checked against ffmpeg ebur128 on 12 streams, 2026-11-27: mean offset -14.03 LU, SD 0.03).</summary>
    public const double YouTubeReferenceLufs = -14;

    public static double DbToGain(double db) => Math.Pow(10, db / 20);
    public static double GainToDb(double gain) => 20 * Math.Log10(gain);

    private static double RoundHalfUp(double value)
    {
        double floor = Math.Floor(value);
        return value - floor >= 0.5 ? floor + 1 : floor;
    }

    /// <summary>
    /// Normalization gain in dB for a track. Reaches the target and never boosts more than MaxBoostDb.
    /// The peak ceiling only limits a boost (max(0, ceiling - peak)): a loud track with a hot peak is still
    /// attenuated. A track whose peak is unknown is never boosted.
    /// </summary>
    public static double NormalizationGain(double? integrated, double? truePeak)
    {
        if (integrated is not { } loudness || !double.IsFinite(loudness)) return 0;
        double gain = TargetLufs - loudness;
        if (truePeak is { } peak && double.IsFinite(peak)) gain = Math.Min(gain, Math.Max(0, PeakCeilingDbtp - peak));
        else gain = Math.Min(gain, 0);
        gain = Math.Min(gain, MaxBoostDb);
        return RoundHalfUp(gain * 100) / 100 + 0.0;
    }

    public static double NormalizationGain(TrackLoudness? loudness) => loudness == null ? 0 : NormalizationGain(loudness.Integrated, loudness.TruePeak);

    /// <summary>ReplayGain track gain (dB, relative to -18 LUFS) to integrated loudness.</summary>
    public static double ReplayGainToLufs(double trackGainDb) => ReplayGainReferenceLufs - trackGainDb;
    /// <summary>ReplayGain linear peak to dB.</summary>
    public static double ReplayGainPeakToDb(double linearPeak) => 20 * Math.Log10(linearPeak);
    /// <summary>YouTube loudnessDb to an approximate integrated loudness.</summary>
    public static double YouTubeLoudnessToLufs(double loudnessDb) => YouTubeReferenceLufs + loudnessDb;

    /// <summary>Gain for a YouTube item: the true peak is unknown, so it never boosts.</summary>
    public static double YouTubeNormalizationGain(double? loudnessDb)
        => loudnessDb is { } value && double.IsFinite(value) ? NormalizationGain(YouTubeLoudnessToLufs(value), null) : 0;
}

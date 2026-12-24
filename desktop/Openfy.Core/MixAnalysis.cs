using System.Globalization;
using System.Text.RegularExpressions;

namespace Openfy.Core;

public readonly record struct CamelotKey(int Number, char Letter);

public readonly record struct BpmMatchResult(double MatchedToBpm, double Ratio, double DiffFraction);

public readonly record struct EqualPowerGains(double OutGain, double InGain);

public sealed record TransitionTrackInput(double DurationSec, TrackMixAnalysis? Analysis = null,
    string? AlbumId = null, double? Disc = null, double? TrackNumber = null);

public sealed record TransitionOptions(string Mode, double CrossfadeSeconds, bool SmartDuration = false, bool InOrder = false);

public sealed record TransitionPlan(
    string Kind,
    double DurationSec,
    double OutgoingStartSec,
    double IncomingStartSec,
    bool BassSwap,
    double InitialPlaybackRate,
    double TargetPlaybackRate,
    double PreloadLeadSec,
    double CompatibilityScore,
    double OutCurvePower = 1.0,
    double InCurvePower = 1.0,
    double RateHoldSec = 0,
    double RateRecoverSec = 0);

/// <summary>
/// Pure DJ-grade mixing, harmonic/BPM compatibility, and Smart Shuffle rules shared with
/// the PWA (shared/utils/mix-analysis.ts) and Android. Values are pinned by
/// tests/fixtures/mix-contract.json.
/// </summary>
public static partial class MixAnalysis
{
    public const string DefaultTransitionMode = "off";
    public const double DefaultCrossfadeSeconds = 6.0;
    public const double MinCrossfadeSeconds = 2.0;
    public const double MaxCrossfadeSeconds = 12.0;
    public const double BeatmatchMaxDiff = 0.08;
    public const double PreloadLeadSeconds = 15.0;
    public const bool DefaultSmartDuration = true;
    public const double MinSmartDurationSeconds = 1.0;
    public const double MaxSmartOutroWindowSeconds = 25.0;

    public const double MinBpmConfidence = 0.35;
    public const double MinKeyConfidence = 0.35;
    public const double RateRecoverSeconds = 8;
    public const double GaplessPreloadSeconds = 10;

    private static readonly int[] PhraseBeatCounts = [2, 4, 8, 12, 16, 24, 32, 48, 64];

    [GeneratedRegex(@"\A(0?[1-9]|1[0-2])([AB])\z")]
    private static partial Regex CamelotPattern();

    private static double Clamp(double value, double low, double high) => Math.Min(high, Math.Max(low, value));

    private static double LerpClamp(double value, double inMin, double inMax, double outMin, double outMax)
    {
        if (!double.IsFinite(value)) return outMin;
        if (inMax == inMin) return outMin;
        double t = Clamp((value - inMin) / (inMax - inMin), 0.0, 1.0);
        return outMin + t * (outMax - outMin);
    }

    /// <summary>JavaScript Math.round: halves round toward positive infinity.</summary>
    private static double JsRound(double value)
    {
        if (!double.IsFinite(value)) return value;
        double floor = Math.Floor(value);
        return value - floor >= 0.5 ? floor + 1 : floor;
    }

    public static string NormalizeShuffleMode(string? mode, bool legacyShuffle = false)
    {
        if (mode != null)
        {
            string normalized = Equalizer.JsTrim(mode).ToLowerInvariant();
            if (normalized is "off" or "shuffle" or "smart") return normalized;
        }
        return legacyShuffle ? "shuffle" : "off";
    }

    public static string NextShuffleMode(string? mode) => mode switch
    {
        "off" => "shuffle",
        "shuffle" => "smart",
        _ => "off",
    };

    public static string SanitizeTransitionMode(string? value)
        => value is "crossfade" or "automix" ? value : DefaultTransitionMode;

    public static bool SanitizeSmartDuration(bool? value) => value ?? DefaultSmartDuration;

    /// <summary>Clamped to [2, 12] seconds and snapped to 0.5 s steps; non-finite values default to 6 s.</summary>
    public static double SanitizeCrossfadeSeconds(double value)
    {
        if (!double.IsFinite(value)) return DefaultCrossfadeSeconds;
        return JsRound(Clamp(value, MinCrossfadeSeconds, MaxCrossfadeSeconds) * 2.0) / 2.0 + 0.0;
    }

    /// <summary>Clamped to [2, 12] seconds and snapped to 0.5 s steps; null or non-finite values default to 6 s.</summary>
    public static double SanitizeCrossfadeSeconds(double? value)
        => value is { } n ? SanitizeCrossfadeSeconds(n) : DefaultCrossfadeSeconds;

    public static CamelotKey? ParseCamelot(string? code)
    {
        if (code == null) return null;
        var match = CamelotPattern().Match(Equalizer.JsTrim(code).ToUpperInvariant());
        if (!match.Success) return null;
        return new CamelotKey(int.Parse(match.Groups[1].ValueSpan, CultureInfo.InvariantCulture), match.Groups[2].ValueSpan[0]);
    }

    /// <summary>Circular 12-hour Camelot distance; null if either key is invalid.</summary>
    public static int? CamelotDistance(string? a, string? b)
    {
        if (ParseCamelot(a) is not { } ca || ParseCamelot(b) is not { } cb) return null;
        int raw = Math.Abs(ca.Number - cb.Number);
        int wheelDiff = Math.Min(raw, 12 - raw);
        if (ca.Letter == cb.Letter) return wheelDiff;
        return wheelDiff == 0 ? 1 : wheelDiff + 1;
    }

    public static double CamelotCompatibilityScore(string? a, string? b) => CamelotDistance(a, b) switch
    {
        null => 0.5,
        0 => 1.0,
        1 => 0.9,
        2 => 0.65,
        3 => 0.4,
        int dist => Math.Max(0.1, 1.0 - dist * 0.2),
    };

    public static BpmMatchResult? BpmMatch(double fromBpm, double toBpm)
    {
        if (!double.IsFinite(fromBpm) || !double.IsFinite(toBpm) || fromBpm <= 0 || toBpm <= 0) return null;
        double bestCandidate = toBpm;
        double bestDiff = Math.Abs(bestCandidate - fromBpm) / fromBpm;
        CheckCandidate(toBpm * 2.0, fromBpm, ref bestCandidate, ref bestDiff);
        CheckCandidate(toBpm * 0.5, fromBpm, ref bestCandidate, ref bestDiff);
        return new BpmMatchResult(bestCandidate, fromBpm / bestCandidate, bestDiff);

        static void CheckCandidate(double candidate, double fromBpm, ref double bestCandidate, ref double bestDiff)
        {
            double diff = Math.Abs(candidate - fromBpm) / fromBpm;
            if (diff < bestDiff)
            {
                bestDiff = diff;
                bestCandidate = candidate;
            }
        }
    }

    public static double BpmCompatibilityScore(double? bpmA, double? bpmB)
    {
        if (bpmA is not { } a || bpmB is not { } b) return 0.5;
        if (BpmMatch(a, b) is not { } match) return 0.5;
        double diff = match.DiffFraction;
        if (diff <= 0.02) return 1.0;
        if (diff <= 0.08) return 1.0 - ((diff - 0.02) / 0.06) * 0.28;
        if (diff <= 0.16) return 0.72 - ((diff - 0.08) / 0.08) * 0.37;
        return Math.Max(0.05, 0.35 - (diff - 0.16) * 1.2);
    }

    private static bool IsBpmReliable(TrackMixAnalysis? a) =>
        a != null && double.IsFinite(a.Bpm) && a.Bpm > 0
        && (a.BpmConfidence is not double c || (double.IsFinite(c) && c >= MinBpmConfidence));

    private static bool IsKeyReliable(TrackMixAnalysis? a) =>
        a != null && ParseCamelot(a.Camelot) != null
        && (a.KeyConfidence is not double c || (double.IsFinite(c) && c >= MinKeyConfidence));

    public static double TrackCompatibilityScore(TrackMixAnalysis? a, TrackMixAnalysis? b)
    {
        bool hasBpm = IsBpmReliable(a) && IsBpmReliable(b);
        bool hasCamelot = IsKeyReliable(a) && IsKeyReliable(b);
        if (!hasBpm && !hasCamelot) return 0.5;
        return 0.55 * (hasBpm ? BpmCompatibilityScore(a!.Bpm, b!.Bpm) : 0.5)
             + 0.45 * (hasCamelot ? CamelotCompatibilityScore(a!.Camelot, b!.Camelot) : 0.5);
    }

    /// <summary>Whether the next streaming song may be analyzed: only while transitions need cues and the network allows it.</summary>
    public static bool ShouldAnalyzeStream(string mode, bool smartDuration, bool online, string network, bool allowMetered)
    {
        if (mode == "off" || mode == "crossfade" && !smartDuration || !online) return false;
        return network == "unmetered" || network == "metered" && allowMetered;
    }

    public static bool IsAlbumContinuation(TransitionTrackInput outgoing, TransitionTrackInput incoming)
    {
        static double DiscOf(double? disc) => disc is double d && d > 0 && double.IsInteger(d) ? d : 1;
        if (string.IsNullOrEmpty(outgoing.AlbumId) || outgoing.AlbumId != incoming.AlbumId
            || outgoing.TrackNumber is not double a || !double.IsInteger(a) || a <= 0
            || incoming.TrackNumber is not double b || !double.IsInteger(b) || b <= 0) return false;
        double from = DiscOf(outgoing.Disc), to = DiscOf(incoming.Disc);
        return (to == from && b == a + 1) || (to == from + 1 && b == 1);
    }

    public static double SnapOutgoingStartToBeat(double start, TrackMixAnalysis? analysis)
    {
        if (!double.IsFinite(start) || !IsBpmReliable(analysis) || !double.IsFinite(analysis!.BeatOffsetMs)) return start;
        double period = 60.0 / analysis.Bpm;
        double offset = analysis.BeatOffsetMs / 1000.0;
        double k = Math.Floor((start - offset) / period + 1e-9);
        double snapped = offset + k * period;
        if (snapped < 0) snapped = offset + (k + 1) * period;
        return double.IsFinite(snapped) ? snapped : start;
    }

    public static EqualPowerGains ComputeEqualPowerGains(double progress, double outCurvePower = 1.0, double inCurvePower = 1.0)
    {
        double t = double.IsFinite(progress) ? Clamp(progress, 0.0, 1.0) : 0.0;
        double outPower = double.IsFinite(outCurvePower) ? Clamp(outCurvePower, 0.5, 2.0) : 1.0;
        double inPower = double.IsFinite(inCurvePower) ? Clamp(inCurvePower, 0.5, 2.0) : 1.0;
        double tOut = outPower == 1.0 ? t : Math.Pow(t, outPower);
        double tIn = inPower == 1.0 ? t : Math.Pow(t, inPower);
        return new EqualPowerGains(Math.Cos((tOut * Math.PI) / 2.0), Math.Sin((tIn * Math.PI) / 2.0));
    }

    private static TransitionPlan NonePlan(double outgoingDurationSec, double compatibilityScore) => new(
        Kind: "none",
        DurationSec: 0.0,
        OutgoingStartSec: Math.Max(0.0, outgoingDurationSec),
        IncomingStartSec: 0.0,
        BassSwap: false,
        InitialPlaybackRate: 1.0,
        TargetPlaybackRate: 1.0,
        PreloadLeadSec: Math.Min(GaplessPreloadSeconds, Math.Max(0, outgoingDurationSec)),
        CompatibilityScore: compatibilityScore);

    private static double SnapIncomingStartToBeat(
        double incomingStartSec,
        double inDur,
        TrackMixAnalysis? analysis)
    {
        if (analysis == null
            || !double.IsFinite(analysis.Bpm)
            || analysis.Bpm <= 0.0
            || !double.IsFinite(analysis.BeatOffsetMs))
        {
            return incomingStartSec;
        }
        double beatPeriod = 60.0 / analysis.Bpm;
        double offsetSec = analysis.BeatOffsetMs / 1000.0;
        double maxWindow = inDur * 0.25;
        double kMin = Math.Ceiling((0.0 - offsetSec) / beatPeriod);
        double kMax = Math.Floor((maxWindow - offsetSec) / beatPeriod);
        if (kMin > kMax) return incomingStartSec;
        double k = Clamp(JsRound((incomingStartSec - offsetSec) / beatPeriod), kMin, kMax);
        return Clamp(offsetSec + k * beatPeriod, 0.0, maxWindow);
    }

    private static TransitionPlan ComputeSmartTransitionPlan(
        string mode,
        double outDur,
        double inDur,
        TransitionTrackInput outgoing,
        TransitionTrackInput incoming,
        double compatibilityScore)
    {
        double maxSafeDur = Math.Min(outDur * 0.4, inDur * 0.4);
        if (maxSafeDur < 0.5) return NonePlan(outDur, compatibilityScore);

        var outAnalysis = outgoing.Analysis;
        double outroStartMsVal = outAnalysis?.OutroStartMs ?? double.NaN;
        bool hasValidOutro = double.IsFinite(outroStartMsVal)
            && outroStartMsVal > outDur * 0.6 * 1000.0
            && outroStartMsVal <= outDur * 1000.0;
        double outActiveEnd = hasValidOutro ? outroStartMsVal / 1000.0 : outDur;

        double maxOutDecay = Math.Max(0.5, Math.Min(MaxSmartOutroWindowSeconds, outDur * 0.38));
        double outDecaySec;
        if (outAnalysis?.OutroFadeStartMs is { } outroFadeStartMs
            && double.IsFinite(outroFadeStartMs)
            && outroFadeStartMs >= outDur * 0.55 * 1000.0
            && outroFadeStartMs <= outActiveEnd * 1000.0)
        {
            outDecaySec = Clamp(outActiveEnd - outroFadeStartMs / 1000.0, 0.5, maxOutDecay);
        }
        else if (hasValidOutro && outroStartMsVal < outDur * 1000.0)
        {
            outDecaySec = Clamp((outDur - outActiveEnd) * 1.4, 2.0, 14.0);
        }
        else
        {
            outDecaySec = Clamp(outDur * 0.045, 3.0, 12.0);
        }

        var inAnalysis = incoming.Analysis;
        double maxIntroSec = Math.Min(inDur * 0.25, 20.0);
        double introEndMsVal = inAnalysis?.IntroEndMs ?? double.NaN;
        bool hasValidIntro = double.IsFinite(introEndMsVal)
            && introEndMsVal > 0.0
            && introEndMsVal <= maxIntroSec * 1000.0;
        double inEntry = hasValidIntro ? introEndMsVal / 1000.0 : 0.0;

        double maxInRise = Math.Max(0.5, Math.Min(MaxSmartOutroWindowSeconds, inDur * 0.38));
        double inRiseSec;
        if (inAnalysis?.IntroPeakMs is { } introPeakMs
            && double.IsFinite(introPeakMs)
            && introPeakMs >= inEntry * 1000.0
            && introPeakMs <= Math.Min(inDur * 0.35, MaxSmartOutroWindowSeconds + inEntry) * 1000.0)
        {
            inRiseSec = Clamp(introPeakMs / 1000.0 - inEntry, 0.5, maxInRise);
        }
        else if (hasValidIntro)
        {
            inRiseSec = Clamp(inEntry * 1.2 + 2.0, 2.0, 14.0);
        }
        else
        {
            inRiseSec = Clamp(inDur * 0.04, 3.0, 12.0);
        }

        double avg = 0.55 * outDecaySec + 0.45 * inRiseSec;
        double minSide = Math.Min(outDecaySec, inRiseSec);
        double maxSide = Math.Max(outDecaySec, inRiseSec);
        double rawSmartDur = (minSide < 2.5 && maxSide > 8.0)
            ? 0.45 * avg + 0.55 * Math.Max(minSide * 2.2, 2.5)
            : avg;

        double minDur = Math.Min(MinSmartDurationSeconds, maxSafeDur);
        string kind;
        double durationSec;
        bool bassSwap;
        double initialPlaybackRate = 1.0;
        const double targetPlaybackRate = 1.0;

        if (mode == "crossfade")
        {
            kind = "crossfade";
            bassSwap = false;
            durationSec = Clamp(rawSmartDur, minDur, maxSafeDur);
        }
        else
        {
            BpmMatchResult? match = IsBpmReliable(outAnalysis) && IsBpmReliable(inAnalysis)
                ? BpmMatch(outAnalysis!.Bpm, inAnalysis!.Bpm)
                : null;
            if (match is { } m && m.DiffFraction <= BeatmatchMaxDiff && compatibilityScore >= 0.65)
            {
                kind = "beatmatch";
                bassSwap = true;
                initialPlaybackRate = Clamp(m.Ratio, 1.0 - BeatmatchMaxDiff, 1.0 + BeatmatchMaxDiff);
                double scale = Clamp(1.0 + (compatibilityScore - 0.75) * 0.35, 0.95, 1.15);
                double targetDur = Clamp(rawSmartDur * scale, minDur, maxSafeDur);
                double beatSec = 60.0 / outAnalysis!.Bpm;
                double bestCand = targetDur;
                double bestDiff = double.PositiveInfinity;
                foreach (int beats in PhraseBeatCounts)
                {
                    double cand = beats * beatSec;
                    if (cand >= minDur && cand <= maxSafeDur)
                    {
                        double diff = Math.Abs(cand - targetDur);
                        if (diff < bestDiff)
                        {
                            bestDiff = diff;
                            bestCand = cand;
                        }
                    }
                }
                durationSec = bestCand;
            }
            else if (compatibilityScore >= 0.4)
            {
                kind = "crossfade";
                bassSwap = true;
                durationSec = Clamp(rawSmartDur * 0.85, minDur, maxSafeDur);
            }
            else
            {
                kind = "fade";
                bassSwap = false;
                durationSec = Clamp(rawSmartDur * 0.5, Math.Min(1.2, maxSafeDur), Math.Min(4.5, maxSafeDur));
            }
        }

        double rawOutStart = Math.Max(outDur * 0.55, Math.Min(outDur - durationSec, outActiveEnd - durationSec));
        double outgoingStartSec = Clamp(rawOutStart, 0.0, Math.Max(0.0, outDur - 0.5));
        durationSec = Math.Min(durationSec, Math.Max(0.0, outDur - outgoingStartSec));

        double incomingStartSec = inEntry;
        if (kind == "beatmatch")
        {
            outgoingStartSec = SnapOutgoingStartToBeat(outgoingStartSec, outAnalysis);
            durationSec = Math.Min(durationSec, Math.Max(0.0, outDur - outgoingStartSec));
            incomingStartSec = SnapIncomingStartToBeat(incomingStartSec, inDur, inAnalysis);
        }

        double outCurvePower = LerpClamp(outDecaySec, 2.5, 12.0, 1.25, 0.85);
        double inCurvePower = LerpClamp(inRiseSec, 2.5, 12.0, 1.25, 0.82);
        double preloadLeadSec = Math.Min(outgoingStartSec, Math.Max(PreloadLeadSeconds, durationSec + 6.0));

        return new TransitionPlan(
            Kind: kind,
            DurationSec: durationSec,
            OutgoingStartSec: outgoingStartSec,
            IncomingStartSec: incomingStartSec,
            BassSwap: bassSwap,
            InitialPlaybackRate: initialPlaybackRate,
            TargetPlaybackRate: targetPlaybackRate,
            PreloadLeadSec: preloadLeadSec,
            CompatibilityScore: compatibilityScore,
            OutCurvePower: outCurvePower,
            InCurvePower: inCurvePower,
            RateHoldSec: kind == "beatmatch" ? durationSec : 0,
            RateRecoverSec: kind == "beatmatch" ? RateRecoverSeconds : 0);
    }

    public static TransitionPlan ComputeTransitionPlan(
        TransitionTrackInput outgoing,
        TransitionTrackInput incoming,
        TransitionOptions options)
    {
        ArgumentNullException.ThrowIfNull(outgoing);
        ArgumentNullException.ThrowIfNull(incoming);
        ArgumentNullException.ThrowIfNull(options);

        string mode = SanitizeTransitionMode(options.Mode);
        double outDur = double.IsFinite(outgoing.DurationSec) ? Math.Max(0.0, outgoing.DurationSec) : 0.0;
        double inDur = double.IsFinite(incoming.DurationSec) ? Math.Max(0.0, incoming.DurationSec) : 0.0;
        double compatibilityScore = TrackCompatibilityScore(outgoing.Analysis, incoming.Analysis);

        if (mode == "off" || outDur <= 1.0 || inDur <= 1.0) return NonePlan(outDur, compatibilityScore);

        if (options.InOrder && IsAlbumContinuation(outgoing, incoming)) return NonePlan(outDur, compatibilityScore);

        if (options.SmartDuration)
        {
            return ComputeSmartTransitionPlan(mode, outDur, inDur, outgoing, incoming, compatibilityScore);
        }

        double maxDur = Math.Min(SanitizeCrossfadeSeconds(options.CrossfadeSeconds), Math.Min(outDur * 0.35, inDur * 0.35));
        if (maxDur < 0.5) return NonePlan(outDur, compatibilityScore);

        if (mode == "crossfade")
        {
            double duration = maxDur;
            double outStart = Math.Max(0.0, outDur - duration);
            return new TransitionPlan(
                Kind: "crossfade",
                DurationSec: duration,
                OutgoingStartSec: outStart,
                IncomingStartSec: 0.0,
                BassSwap: false,
                InitialPlaybackRate: 1.0,
                TargetPlaybackRate: 1.0,
                PreloadLeadSec: Math.Min(PreloadLeadSeconds, outStart),
                CompatibilityScore: compatibilityScore);
        }

        BpmMatchResult? match = IsBpmReliable(outgoing.Analysis) && IsBpmReliable(incoming.Analysis)
            ? BpmMatch(outgoing.Analysis!.Bpm, incoming.Analysis!.Bpm)
            : null;

        string kind;
        double durationSec = maxDur;
        bool bassSwap;
        double initialPlaybackRate = 1.0;
        const double targetPlaybackRate = 1.0;

        if (match is { } m && m.DiffFraction <= BeatmatchMaxDiff && compatibilityScore >= 0.65)
        {
            kind = "beatmatch";
            bassSwap = true;
            initialPlaybackRate = Clamp(m.Ratio, 1.0 - BeatmatchMaxDiff, 1.0 + BeatmatchMaxDiff);
        }
        else if (compatibilityScore >= 0.4)
        {
            kind = "crossfade";
            bassSwap = true;
        }
        else
        {
            kind = "fade";
            durationSec = Math.Min(maxDur, 4.0);
            bassSwap = false;
        }

        double baseOut = Math.Max(0.0, outDur - durationSec);
        double outgoingStartSec = baseOut;
        if (outgoing.Analysis?.OutroStartMs is { } outroStartMs && double.IsFinite(outroStartMs))
        {
            double outroSec = outroStartMs / 1000.0;
            if (outroSec >= outDur * 0.6 && outroSec <= outDur - Math.Min(durationSec, 2.0))
            {
                if (outDur - outroSec <= durationSec * 1.5)
                {
                    outgoingStartSec = Math.Min(baseOut, outroSec);
                }
                else
                {
                    outgoingStartSec = Math.Max(outDur * 0.65, Math.Min(baseOut, outroSec));
                }
                outgoingStartSec = Math.Max(outDur * 0.6, Math.Min(baseOut, outgoingStartSec));
                durationSec = Math.Min(durationSec, Math.Max(0.0, outDur - outgoingStartSec));
            }
        }

        double incomingStartSec = 0.0;
        double maxIntroSec = Math.Min(inDur * 0.25, 20.0);
        if (incoming.Analysis?.IntroEndMs is { } introEndMs
            && double.IsFinite(introEndMs)
            && introEndMs > 0.0
            && introEndMs <= maxIntroSec * 1000.0)
        {
            incomingStartSec = introEndMs / 1000.0;
        }

        if (kind == "beatmatch")
        {
            outgoingStartSec = SnapOutgoingStartToBeat(outgoingStartSec, outgoing.Analysis);
            durationSec = Math.Min(durationSec, Math.Max(0.0, outDur - outgoingStartSec));
            incomingStartSec = SnapIncomingStartToBeat(incomingStartSec, inDur, incoming.Analysis);
        }

        return new TransitionPlan(
            Kind: kind,
            DurationSec: durationSec,
            OutgoingStartSec: outgoingStartSec,
            IncomingStartSec: incomingStartSec,
            BassSwap: bassSwap,
            InitialPlaybackRate: initialPlaybackRate,
            TargetPlaybackRate: targetPlaybackRate,
            PreloadLeadSec: Math.Min(PreloadLeadSeconds, outgoingStartSec),
            CompatibilityScore: compatibilityScore,
            RateHoldSec: kind == "beatmatch" ? durationSec : 0,
            RateRecoverSec: kind == "beatmatch" ? RateRecoverSeconds : 0);
    }
}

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
    double RateRecoverSec = 0,
    double OutHold = 0,
    bool WatchEnding = false,
    string Reason = "none");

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

    /// <summary>Below this, a section's beat grid is ignored: a doubtful bar gets a clean fade, never a beatmatch.</summary>
    public const double MinGridConfidence = 0.5;
    /// <summary>A recording that fades for longer than this is mixed from the start of its fade.</summary>
    public const double FadeOutMinSeconds = 2;
    /// <summary>Longest overlap of two songs that do not share a beat, unless the listener chose the length of a plain crossfade.</summary>
    public const double MaxUnsyncedSeconds = 4;
    /// <summary>Without cues the next song is ready this long before the end, so the ending watch can bring it in.</summary>
    public const double UnanalyzedPreloadSeconds = 35;

    /// <summary>Bars a beatmatched overlap may last.</summary>
    public static ReadOnlySpan<int> BeatmatchBars => [2, 4, 8];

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

    /// <summary><paramref name="outHold"/> (0..1): share of the mix in which the outgoing song keeps its level,
    /// because its recording already fades.</summary>
    public static EqualPowerGains ComputeEqualPowerGains(double progress, double outCurvePower = 1.0, double inCurvePower = 1.0, double outHold = 0.0)
    {
        double t = double.IsFinite(progress) ? Clamp(progress, 0.0, 1.0) : 0.0;
        double outPower = double.IsFinite(outCurvePower) ? Clamp(outCurvePower, 0.5, 2.0) : 1.0;
        double inPower = double.IsFinite(inCurvePower) ? Clamp(inCurvePower, 0.5, 2.0) : 1.0;
        double hold = double.IsFinite(outHold) ? Clamp(outHold, 0.0, 0.9) : 0.0;
        double leaving = hold == 0.0 ? t : Math.Max(0.0, (t - hold) / (1.0 - hold));
        double tOut = outPower == 1.0 ? leaving : Math.Pow(leaving, outPower);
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

    private readonly record struct Grid(double Bpm, double DownbeatSec);
    private readonly record struct GridMatch(string Reason, Grid Out = default, Grid In = default, double Rate = 1);

    /// <summary>Where the outgoing song stops being worth hearing, and where its own fade starts (null when it does not fade).</summary>
    private static (double End, double? FadeStart, bool Marked) OutgoingEnding(double outDur, TrackMixAnalysis? analysis)
    {
        double? Mark(double? ms) => ms is { } v && double.IsFinite(v) && v > outDur * 600 && v <= outDur * 1000 ? v / 1000 : null;
        double? marked = Mark(analysis?.AudibleEndMs) ?? Mark(analysis?.OutroStartMs);
        double end = marked ?? outDur;
        double? fadeStart = analysis?.OutroFadeStartMs is { } fadeMs && double.IsFinite(fadeMs)
            && fadeMs >= outDur * 550 && fadeMs <= end * 1000 ? fadeMs / 1000 : null;
        return (end, fadeStart, marked != null);
    }

    private static Grid? SectionGrid(double? bpm, double? downbeatMs) =>
        bpm is { } tempo && double.IsFinite(tempo) && tempo > 0 && downbeatMs is { } beat && double.IsFinite(beat)
            ? new Grid(tempo, beat / 1000) : null;

    /// <summary>Decides whether both songs can share a tempo, using only the two sections that overlap.</summary>
    private static GridMatch MatchGrids(TrackMixAnalysis? outgoing, TrackMixAnalysis? incoming, double compatibility)
    {
        if (outgoing == null || incoming == null) return new("no-analysis");
        if (SectionGrid(outgoing.OutroBpm, outgoing.OutroDownbeatMs) is not { } from
            || SectionGrid(incoming.IntroBpm, incoming.IntroDownbeatMs) is not { } into
            || outgoing.OutroGridConfidence is not { } outSure || !double.IsFinite(outSure)
            || incoming.IntroGridConfidence is not { } inSure || !double.IsFinite(inSure)) return new("no-grid");
        if (Math.Min(outSure, inSure) < MinGridConfidence) return new("confidence");
        if (BpmMatch(from.Bpm, into.Bpm) is not { } match || match.DiffFraction > BeatmatchMaxDiff) return new("tempo");
        if (compatibility < 0.65) return new("compatibility");
        return new("beat", from, into, Clamp(match.Ratio, 1.0 - BeatmatchMaxDiff, 1.0 + BeatmatchMaxDiff));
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

        bool smart = options.SmartDuration;
        double maxDur = Math.Min(outDur, inDur) * (smart ? 0.4 : 0.35);
        if (maxDur < 0.5) return NonePlan(outDur, compatibilityScore);

        var (end, fadeStart, marked) = OutgoingEnding(outDur, outgoing.Analysis);
        double maxIntroSec = Math.Min(inDur * 0.25, 20.0);
        double introEndMs = incoming.Analysis?.IntroEndMs ?? double.NaN;
        bool hasIntro = double.IsFinite(introEndMs) && introEndMs > 0 && introEndMs <= maxIntroSec * 1000;
        double entry = hasIntro ? introEndMs / 1000 : 0.0;

        double target, outCurvePower = 1.0, inCurvePower = 1.0;
        if (smart)
        {
            double outDecaySec = fadeStart is { } fadeAt
                ? Clamp(end - fadeAt, 0.5, Math.Max(0.5, Math.Min(MaxSmartOutroWindowSeconds, outDur * 0.38)))
                : marked && end < outDur ? Clamp((outDur - end) * 1.4, 2.0, 14.0) : Clamp(outDur * 0.045, 3.0, 12.0);
            double inRiseSec = incoming.Analysis?.IntroPeakMs is { } introPeakMs && double.IsFinite(introPeakMs)
                && introPeakMs >= entry * 1000 && introPeakMs <= Math.Min(inDur * 0.35, MaxSmartOutroWindowSeconds + entry) * 1000
                ? Clamp(introPeakMs / 1000 - entry, 0.5, Math.Max(0.5, Math.Min(MaxSmartOutroWindowSeconds, inDur * 0.38)))
                : hasIntro ? Clamp(entry * 1.2 + 2.0, 2.0, 14.0) : Clamp(inDur * 0.04, 3.0, 12.0);
            double avg = 0.55 * outDecaySec + 0.45 * inRiseSec;
            double minSide = Math.Min(outDecaySec, inRiseSec);
            target = minSide < 2.5 && Math.Max(outDecaySec, inRiseSec) > 8.0 ? 0.45 * avg + 0.55 * Math.Max(minSide * 2.2, 2.5) : avg;
            outCurvePower = LerpClamp(outDecaySec, 2.5, 12.0, 1.25, 0.85);
            inCurvePower = LerpClamp(inRiseSec, 2.5, 12.0, 1.25, 0.82);
        }
        else
        {
            target = Math.Min(SanitizeCrossfadeSeconds(options.CrossfadeSeconds), maxDur);
        }

        // A recording that already fades is mixed from the start of its fade and only pulled down in the second half.
        bool fades = fadeStart is { } fading && end - fading > FadeOutMinSeconds;
        if (fades) outCurvePower = 1.0;
        double outHold = fades ? 0.5 : 0.0;
        double earliest = outDur * 0.55;
        double StartFor(double duration) => Math.Max(earliest, fades ? Math.Min(end - duration, fadeStart!.Value) : end - duration);

        var grids = mode == "automix" ? MatchGrids(outgoing.Analysis, incoming.Analysis, compatibilityScore) : new GridMatch("fixed");
        string reason = grids.Reason;
        int bars = 0;
        double barSec = 0;
        if (reason == "beat")
        {
            barSec = 240.0 / grids.Out.Bpm;
            double wanted = smart ? target * Clamp(1.0 + (compatibilityScore - 0.75) * 0.35, 0.95, 1.15) : target;
            double longest = Math.Min(maxDur, end - earliest);
            double bestDiff = double.PositiveInfinity;
            foreach (int count in BeatmatchBars)
            {
                double diff = Math.Abs(count * barSec - wanted);
                if (count * barSec <= longest && diff < bestDiff) { bestDiff = diff; bars = count; }
            }
            if (bars == 0) reason = "too-short";
        }

        string kind;
        bool bassSwap = false;
        double durationSec, outgoingStartSec, incomingStartSec = entry, initialPlaybackRate = 1.0;
        if (bars > 0)
        {
            kind = "beatmatch";
            bassSwap = true;
            initialPlaybackRate = grids.Rate;
            durationSec = bars * barSec;
            // The first beat of a bar at or before the ideal start: at most one bar early, never late.
            double outBar = Math.Floor((StartFor(durationSec) - grids.Out.DownbeatSec) / barSec + 1e-9);
            outgoingStartSec = grids.Out.DownbeatSec + outBar * barSec;
            // Starting early must not end early: the last word is heard, so the mix lasts until the audible end.
            double reach = end - outgoingStartSec;
            if (reach > durationSec && reach < durationSec + barSec)
            {
                double planned = durationSec;
                durationSec = Math.Max(planned, Math.Min(reach, maxDur));
                // It holds its level only for the added time, then leaves over the planned length.
                if (!fades) outHold = (durationSec - planned) / durationSec;
            }
            double inBarSec = 240.0 / grids.In.Bpm;
            double first = Math.Ceiling(-grids.In.DownbeatSec / inBarSec - 1e-9);
            double last = Math.Floor((inDur * 0.25 - grids.In.DownbeatSec) / inBarSec);
            double nearest = JsRound((entry - grids.In.DownbeatSec) / inBarSec);
            incomingStartSec = Math.Max(0.0, grids.In.DownbeatSec + Math.Max(first, Math.Min(last, nearest)) * inBarSec);
        }
        else
        {
            if (mode == "crossfade")
            {
                kind = "crossfade";
                durationSec = target;
            }
            else if (compatibilityScore >= 0.4)
            {
                kind = "crossfade";
                bassSwap = true;
                durationSec = smart ? target * 0.85 : target;
            }
            else
            {
                kind = "fade";
                durationSec = smart ? Clamp(target * 0.5, 1.2, 4.5) : target;
            }
            durationSec = Clamp(durationSec, Math.Min(MinSmartDurationSeconds, maxDur), maxDur);
            if (mode == "crossfade" && !smart) outgoingStartSec = StartFor(durationSec);
            else
            {
                // Without a shared beat the drums clash: overlap briefly, once the outgoing song is really ending.
                durationSec = Math.Min(durationSec, MaxUnsyncedSeconds);
                outgoingStartSec = Math.Max(earliest, end - durationSec);
            }
            durationSec = Math.Min(durationSec, end - outgoingStartSec);
        }

        bool watchEnding = outgoing.Analysis == null;
        double preloadLeadSec = smart ? Math.Max(PreloadLeadSeconds, durationSec + 6.0) : PreloadLeadSeconds;
        if (watchEnding) preloadLeadSec = Math.Max(preloadLeadSec, outgoingStartSec - (outDur - UnanalyzedPreloadSeconds));

        return new TransitionPlan(
            Kind: kind,
            DurationSec: durationSec,
            OutgoingStartSec: outgoingStartSec,
            IncomingStartSec: incomingStartSec,
            BassSwap: bassSwap,
            InitialPlaybackRate: initialPlaybackRate,
            TargetPlaybackRate: 1.0,
            PreloadLeadSec: Math.Min(outgoingStartSec, preloadLeadSec),
            CompatibilityScore: compatibilityScore,
            OutCurvePower: outCurvePower,
            InCurvePower: inCurvePower,
            RateHoldSec: kind == "beatmatch" ? durationSec : 0,
            RateRecoverSec: kind == "beatmatch" ? RateRecoverSeconds : 0,
            OutHold: outHold,
            WatchEnding: watchEnding,
            Reason: reason);
    }

    /// <summary>The quick fade <see cref="EndingWatch"/> asks for, keeping the entry point of the prepared song.</summary>
    public static TransitionPlan WatchedEndingPlan(TransitionPlan plan, double positionSec, double durationSec) => plan with
    {
        Kind = "fade",
        DurationSec = Math.Max(0, Math.Min(EndingWatch.FadeSeconds, durationSec - positionSec)),
        OutgoingStartSec = positionSec,
        BassSwap = false,
        InitialPlaybackRate = 1,
        TargetPlaybackRate = 1,
        PreloadLeadSec = 0,
        OutCurvePower = 1,
        InCurvePower = 1,
        RateHoldSec = 0,
        RateRecoverSec = 0,
        OutHold = 0,
        WatchEnding = false,
        Reason = "watcher",
    };
}

/// <summary>
/// Safety net for a song without cues: tells when it has become much quieter than it normally is, near its end.
/// The normal level is the 70th percentile of what was heard so far, in a 0.5 dB histogram from -80 to 0 dB.
/// </summary>
public sealed class EndingWatch(double durationSec)
{
    /// <summary>Milliseconds between two levels.</summary>
    public const int SampleMs = 100;
    internal const double FadeSeconds = 3;
    private const double WindowSeconds = 30, MinTrackSeconds = 60, DropDb = 12;
    private const int SmoothSamples = 5, HoldSamples = 10, MinHistory = 100;

    private readonly int[] histogram = new int[160];
    private readonly double[] recent = new double[SmoothSamples];
    private int heard, recentCount, quiet;
    private double last = double.NaN;
    private bool fired;

    /// <summary>One RMS level (linear, 0..1) every <see cref="SampleMs"/>. True once, when the next song should come in now.</summary>
    public bool Sample(double positionSec, double level)
    {
        if (!double.IsFinite(positionSec)) return false;
        if (Math.Abs(positionSec - last) > 0.5) { recentCount = 0; quiet = 0; fired = false; }
        last = positionSec;
        double rms = double.IsFinite(level) && level > 0 ? level : 0;
        double db = Math.Min(0, 20 * Math.Log10(Math.Max(rms, 1e-4)));
        if (db > -60) { histogram[Math.Min(159, (int)Math.Floor((db + 80) * 2))]++; heard++; }
        recent[recentCount++ % SmoothSamples] = rms;
        double left = durationSec - positionSec;
        if (fired || recentCount < SmoothSamples || heard < MinHistory
            || !(durationSec > MinTrackSeconds) || left > WindowSeconds || left <= 0.5)
        {
            quiet = 0;
            return false;
        }
        double sum = 0;
        foreach (double value in recent) sum += value;
        double smoothDb = 20 * Math.Log10(Math.Max(sum / SmoothSamples, 1e-4));
        quiet = smoothDb < NormalDb() - DropDb ? quiet + 1 : 0;
        fired = quiet >= HoldSamples;
        return fired;
    }

    private double NormalDb()
    {
        int seen = 0;
        for (int bin = 0; bin < histogram.Length; bin++)
        {
            seen += histogram[bin];
            if (seen >= heard * 0.7) return -80 + (bin + 0.5) * 0.5;
        }
        return 0;
    }
}

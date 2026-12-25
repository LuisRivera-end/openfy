namespace Openfy.Core;

/// <summary>What the session log keeps about one mix: numbers and fixed words, never titles or addresses.</summary>
public sealed record MixLogDetail(
    string Kind,
    string Reason,
    double? DurationSec,
    double? LateMs,
    double? OutgoingLevelDb,
    double? Rate,
    double? OutgoingBpm,
    double? IncomingBpm,
    double? OutgoingConfidence,
    double? IncomingConfidence)
{
    /// <param name="lateSec">Seconds between the planned start and the moment it sounded.</param>
    /// <param name="outgoingLevel">Linear RMS of the outgoing song when the mix started.</param>
    public static MixLogDetail From(TransitionPlan plan, TrackMixAnalysis? outgoing, TrackMixAnalysis? incoming, double lateSec, double outgoingLevel) => new(
        plan.Kind, plan.Reason, Round(plan.DurationSec, 2), Round(lateSec * 1000, 1),
        outgoingLevel > 0 ? Round(20 * Math.Log10(outgoingLevel), 1) : null, Round(plan.InitialPlaybackRate, 4),
        Round(outgoing?.OutroBpm ?? outgoing?.Bpm, 2), Round(incoming?.IntroBpm ?? incoming?.Bpm, 2),
        Round(outgoing?.OutroGridConfidence, 2), Round(incoming?.IntroGridConfidence, 2));

    private static double? Round(double? value, int digits) => value is { } number && double.IsFinite(number) ? Math.Round(number, digits) : null;
}

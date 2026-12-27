namespace Openfy.Core;

public abstract record SleepTimerState
{
    private SleepTimerState() { }
    public sealed record Off : SleepTimerState;
    public sealed record At(long EndEpochMillis) : SleepTimerState;
    public sealed record EndOfTrack : SleepTimerState;

    public long Remaining(long now) => this is At at ? Math.Max(0, at.EndEpochMillis - now) : 0;
}

public static class SleepTimer
{
    public static IReadOnlyList<int> Minutes { get; } = Array.AsReadOnly<int>([5, 15, 30, 45, 60]);
    public const int FadeDurationMs = 3000;

    public static bool ShouldPauseInsteadOfAdvance(SleepTimerState state) => state is SleepTimerState.EndOfTrack;

    // The monitor clears Playing before publishing Ended. Let automatic advance consume the fade.
    public static bool ShouldKeepFadeWhenStopped(PlaybackPresenceState state) =>
        state is PlaybackPresenceState.Playing or PlaybackPresenceState.Buffering or PlaybackPresenceState.Ended;

    public static string FormatRemaining(long milliseconds)
    {
        // Round up so a live timer never reads 0:00 before its deadline.
        long seconds = (long)Math.Ceiling(Math.Max(0, milliseconds) / 1000d);
        return seconds >= 3600
            ? FormattableString.Invariant($"{seconds / 3600}:{seconds / 60 % 60:00}:{seconds % 60:00}")
            : FormattableString.Invariant($"{seconds / 60}:{seconds % 60:00}");
    }

    public static double FadeGain(double elapsedMs, double durationMs, double startGain) =>
        durationMs <= 0 ? 0 : Math.Clamp(startGain, 0, 1) * (1 - Math.Clamp(elapsedMs / durationMs, 0, 1));
}

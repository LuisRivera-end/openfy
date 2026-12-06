namespace Openfy.Core;

/// <summary>Actions that keep a music video synchronized with the audio playback clock.</summary>
public enum VideoDriftAction
{
    /// <summary>Playback is within tolerance; no adjustment is needed.</summary>
    None,

    /// <summary>Playback rate is temporarily nudged to close a small drift.</summary>
    Nudge,

    /// <summary>Drift exceeds the nudge threshold; seek directly to the audio position.</summary>
    Seek
}

/// <summary>Result of evaluating drift between the audio and music video clocks.</summary>
/// <param name="Action">The synchronization action to apply.</param>
/// <param name="Rate">Target playback rate when <see cref="Action"/> is <see cref="VideoDriftAction.Nudge"/>.</param>
/// <param name="To">Target position in seconds when <see cref="Action"/> is <see cref="VideoDriftAction.Seek"/>.</param>
public sealed record VideoDrift(VideoDriftAction Action, double Rate = 1, double To = 0);

/// <summary>
/// Pure music-video playback, synchronization, and failure-recovery contract shared with the PWA.
/// The native twin of shared/utils/music-video.ts. Values are pinned by tests/fixtures/music-video-contract.json.
/// </summary>
public static class MusicVideo
{
    /// <summary>Maximum number of retry attempts after a transient video load failure.</summary>
    public const int Retries = 5;

    /// <summary>Backoff delays in milliseconds between consecutive video retry attempts.</summary>
    public static readonly IReadOnlyList<int> RetryDelays = [1000, 2000, 4000, 6000, 8000];

    /// <summary>Idle delay in milliseconds before floating video overlay controls hide.</summary>
    public const int HideControlsMs = 3000;

    /// <summary>Lead offset in seconds applied when seeking the video to align with audio.</summary>
    public const double SeekLeadSeconds = 0.15;

    /// <summary>Timeout in milliseconds waiting for the initial video frame on first load.</summary>
    public const int FirstFrameTimeoutMs = 8000;

    /// <summary>Timeout in milliseconds waiting for the first video frame during a retry.</summary>
    public const int RetryFrameTimeoutMs = 4000;

    /// <summary>Maximum playback position in seconds at which a late-resolved clip may switch audio.</summary>
    public const double LateSwitchSeconds = 5.0;

    private const double DriftNoneThresholdSeconds = 0.08;
    private const double DriftNudgeMaxSeconds = 0.4;
    private const double DriftFastRate = 1.03;
    private const double DriftSlowRate = 0.97;

    private static double Clamp(double value, double min, double max) =>
        Math.Min(Math.Max(value, min), max);

    /// <summary>Maps a playback position between audio and video durations, keeping it inside the target bounds.</summary>
    public static double MapPosition(double position, double? fromDuration, double? toDuration)
    {
        double safePosition = double.IsFinite(position) ? position : 0;
        if (fromDuration is not > 0 || toDuration is not > 0)
        {
            double upper = toDuration is { } to && to != 0 && !double.IsNaN(to)
                ? to - 1
                : safePosition;
            return Clamp(safePosition, 0, Math.Max(0, upper));
        }

        return Clamp(safePosition / fromDuration.Value * toDuration.Value, 0, Math.Max(0, toDuration.Value - 1));
    }

    /// <summary>Decides how to keep the video aligned with the audio clock (times in seconds).</summary>
    public static VideoDrift Drift(double audioTime, double videoTime)
    {
        double delta = audioTime - videoTime;
        double size = Math.Abs(delta);
        if (size < DriftNoneThresholdSeconds)
            return new VideoDrift(VideoDriftAction.None);
        if (size <= DriftNudgeMaxSeconds)
            return new VideoDrift(VideoDriftAction.Nudge, Rate: delta > 0 ? DriftFastRate : DriftSlowRate);
        return new VideoDrift(VideoDriftAction.Seek, To: audioTime);
    }

    /// <summary>Returns <c>true</c> only for official music videos (<c>"OMV"</c>); UGC, ATV, and unknown types return <c>false</c>.</summary>
    public static bool IsSelfVideo(string? videoType) => videoType == "OMV";

    /// <summary>Returns <c>true</c> when a late-resolved clip may still switch the audible stream near the start.</summary>
    public static bool ShouldLateSwitch(double position) => position < LateSwitchSeconds;

    /// <summary>Floating controls hide only while playing in overlay, idle, and with the queue closed.</summary>
    public static bool ControlsHidden(bool overlay, bool idle, bool playing, bool queueOpen) =>
        overlay && idle && playing && !queueOpen;

    /// <summary>
    /// Computes the fallback audio target after a definitive video failure, or <c>null</c> when the audio
    /// is already the song's own stream.
    /// </summary>
    public static (string VideoId, double Position)? FailureRecovery(
        string songVideoId,
        double? songDuration,
        string audibleVideoId,
        double? audibleDuration,
        double position)
    {
        if (audibleVideoId == songVideoId) return null;
        return (songVideoId, MapPosition(position, audibleDuration, songDuration));
    }

    /// <summary>Returns <paramref name="match"/> unless it is <c>null</c> or its video ID failed earlier this session.</summary>
    public static T? UsableMatch<T>(
        T? match,
        Func<T, string?> videoId,
        IReadOnlySet<string> failedVideoIds) where T : class
    {
        if (match is null) return null;
        string? id = videoId(match);
        if (id is null) return match;
        return failedVideoIds.Contains(id) ? null : match;
    }
}

namespace Openfy.Core;

public enum RecoveryAction { Skip, Limit, End, Offline, Retry, NetworkStopped }
public enum PlaybackFailureKind { Restriction, Access, Transport, Other }

public sealed record RecoveryNotice(string MediaId, RecoveryAction Action, int Number = 0);

/// <summary>
/// What to do when a YouTube song cannot be played. State for one playback queue, already in playback order.
/// Twin of QueueRecovery.kt (reference) and queue-recovery.ts, pinned by tests/fixtures/queue-recovery-contract.json.
/// </summary>
public sealed class QueueRecovery
{
    public const int SkipDelayMs = 750, ConfirmMs = 3000, MaxRestrictions = 3;
    public static IReadOnlyList<int> RetryDelaysMs { get; } = Array.AsReadOnly<int>([1000, 2000]);

    private readonly HashSet<string> failed = [];
    private int consecutive, retries;
    public bool NeedsConfirmation => consecutive > 0 || retries > 0;

    /// <summary>Provider labels sent with a failed stream; <paramref name="status"/> is null when no HTTP answer arrived.</summary>
    public static PlaybackFailureKind Classify(string? code, int? status, string? availability, string? accessReason)
    {
        if (code is "INVALID_ID" or "UNSUPPORTED_FORMAT") return PlaybackFailureKind.Restriction;
        if (code == "UNAVAILABLE" && availability is "LOGIN_REQUIRED" or "UNPLAYABLE" or "AGE_CHECK_REQUIRED")
        {
            if (accessReason is "HUMAN_CHECK" or "SIGN_IN") return PlaybackFailureKind.Access;
            return availability != "LOGIN_REQUIRED" || accessReason is "AGE_CHECK" or "PRIVATE" or "MEMBERS_ONLY"
                ? PlaybackFailureKind.Restriction : PlaybackFailureKind.Access;
        }
        return code == "AUDIO_UNAVAILABLE" || status is null or 408 or >= 500 and <= 599 ? PlaybackFailureKind.Transport : PlaybackFailureKind.Other;
    }

    public void NewQueue() { failed.Clear(); Confirmed(); }
    public void ChangedItem() => retries = 0;
    public void Confirmed() => consecutive = retries = 0;

    public RecoveryNotice Transport(string id, bool online)
    {
        if (!online) return new(id, RecoveryAction.Offline);
        if (retries >= RetryDelaysMs.Count) return new(id, RecoveryAction.NetworkStopped);
        return new(id, RecoveryAction.Retry, ++retries);
    }

    public RecoveryNotice Restricted(string id, bool hasNext)
    {
        failed.Add(id);
        consecutive++;
        return new(id, consecutive >= MaxRestrictions ? RecoveryAction.Limit : hasNext ? RecoveryAction.Skip : RecoveryAction.End, consecutive);
    }

    /// <summary>Never wraps, even with repeat-all, and never overrides repeat-one.</summary>
    public int? NextIndex(int index, IReadOnlyList<string> ids, bool repeatOne)
    {
        if (repeatOne || index < 0 || index >= ids.Count) return null;
        for (int i = index + 1; i < ids.Count; i++)
            if (ids[i] != ids[index] && !failed.Contains(ids[i])) return i;
        return null;
    }
}

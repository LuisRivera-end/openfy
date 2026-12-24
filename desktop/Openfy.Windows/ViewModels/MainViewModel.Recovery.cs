using System.Diagnostics;
using Openfy.Core;
using Openfy.Windows.Services;

namespace Openfy.Windows.ViewModels;

/// <summary>
/// Skips restricted YouTube songs and retries the network with the shared <see cref="QueueRecovery"/> rule.
/// A pending step owns a selection generation, so any other selection, seek or pause cancels it.
/// </summary>
public sealed partial class MainViewModel
{
    private readonly QueueRecovery recovery = new();
    private string? recoveryQueueId;
    private long? recoveredPlayingSince;
    private bool retryingStream;
    public RecoveryNotice? RecoveryNotice { get; private set; }
    public bool CanRetryPlayback => !playbackLoading && Error.Length > 0 && RecoveryNotice is { } notice
        && (notice.Action != RecoveryAction.Offline || StreamReachable);
    private bool StreamReachable => InternetAvailable && Host.Connected;

    private void ClearRecovery() { RecoveryNotice = null; Error = ""; }

    /// <summary>Another queue entry starts with its own retries.</summary>
    private void TrackRecoveryEntry()
    {
        if (recoveryQueueId == Current?.Entry.QueueId) return;
        recoveryQueueId = Current?.Entry.QueueId;
        recovery.ChangedItem();
    }

    /// <summary>Called on every tick: playback counts as recovered after playing without interruption.</summary>
    private void ConfirmRecovery()
    {
        if (!recovery.NeedsConfirmation || !Playing || Buffering || !EnginePositionMatchesSelection) { recoveredPlayingSince = null; return; }
        recoveredPlayingSince ??= Stopwatch.GetTimestamp();
        if (Stopwatch.GetElapsedTime(recoveredPlayingSince.Value).TotalMilliseconds >= QueueRecovery.ConfirmMs) recovery.Confirmed();
    }

    private bool TryRecover(SongRow row, long generation, double position, Exception? failure = null)
    {
        if (disposed || row.Entry.Source != "youtube" || !engineRemote || generation != selectionGeneration || failure is OperationCanceledException) return false;
        if (failure != null)
        {
            // The song had already opened: something else failed.
            if (engineGeneration == generation) return false;
            SessionLog.Write("audio.stream", "failed", row.Key, error: failure);
        }
        _ = RecoverAsync(row, position);
        return true;
    }

    private int? RecoveryTarget() => SuppressSleepTransitions ? null
        : recovery.NextIndex(index, Queue.Select(row => row.Key).ToArray(), repeat == "one");

    private async Task RecoverAsync(SongRow row, double position)
    {
        int own = selectionGeneration = ++generationSeed;
        Engine.InvalidateSelection(own);
        playbackLoading = true;
        playbackLoadingGeneration = own;
        NotifyBuffering();
        try
        {
            var (kind, accessReason) = StreamReachable ? await Api.StreamFailureAsync(AudibleVideoId(row.Entry)!) : (PlaybackFailureKind.Transport, null);
            if (disposed || own != selectionGeneration) return;
            if (kind is PlaybackFailureKind.Access or PlaybackFailureKind.Other)
            {
                StopRecovery(null, kind == PlaybackFailureKind.Other
                    ? I18n.T("recovery.unavailableTitle") + ". " + I18n.T("recovery.endBody")
                    : I18n.T(accessReason == "HUMAN_CHECK" ? "recovery.humanCheck" : "recovery.signIn"));
                return;
            }
            var notice = kind == PlaybackFailureKind.Restriction
                ? recovery.Restricted(row.Key, RecoveryTarget() != null)
                : recovery.Transport(row.Key, StreamReachable);
            SessionLog.Write("audio.recovery", notice.Action.ToString(), row.Key);
            if (notice.Action is not (RecoveryAction.Skip or RecoveryAction.Retry)) { StopRecovery(notice); return; }
            ShowRecovery(notice);
            await Task.Delay(notice.Action == RecoveryAction.Skip ? QueueRecovery.SkipDelayMs : QueueRecovery.RetryDelaysMs[notice.Number - 1]);
            if (disposed || own != selectionGeneration) return;
            if (notice.Action == RecoveryAction.Retry)
            {
                if (!StreamReachable) { StopRecovery(recovery.Transport(row.Key, false)); return; }
                // The notice stays until the song opens.
                retryingStream = true;
                Task<bool> load;
                try { load = LoadCurrentAsync(true, position); } finally { retryingStream = false; }
                await load;
                return;
            }
            if (RecoveryTarget() is not { } next) { StopRecovery(notice with { Action = RecoveryAction.End }); return; }
            index = next;
            Listening.Select(Current!.Entry);
            await LoadCurrentAsync(true, 0);
        }
        catch (Exception failure) { SessionLog.Write("audio.recovery", "failed", row.Key, error: failure); Error = failure.Message; }
        finally { if (playbackLoadingGeneration == own) { playbackLoading = false; NotifyBuffering(); } }
    }

    private void StopRecovery(RecoveryNotice? notice, string? message = null)
    {
        playbackLoading = false;
        NotifyBuffering();
        if (notice != null) ShowRecovery(notice);
        else { RecoveryNotice = null; Error = message ?? ""; }
        _ = PersistAsync();
    }

    private void ShowRecovery(RecoveryNotice notice)
    {
        RecoveryNotice = notice;
        var (title, body) = notice.Action switch
        {
            RecoveryAction.Skip => ("unavailableTitle", "skipBody"),
            RecoveryAction.Limit => ("pausedTitle", "limitBody"),
            RecoveryAction.End => ("unavailableTitle", "endBody"),
            RecoveryAction.Offline => StreamReachable ? ("onlineTitle", "onlineBody") : ("offlineTitle", "offlineBody"),
            RecoveryAction.Retry => ("retryTitle", "retryBody"),
            _ => ("pausedTitle", "networkBody"),
        };
        Error = $"{I18n.T("recovery." + title)}. {I18n.T("recovery." + body, ("number", notice.Number.ToString()))}";
    }

    private void RefreshRecoveryNotice()
    {
        if (RecoveryNotice is { Action: RecoveryAction.Offline } notice && Error.Length > 0) ShowRecovery(notice);
    }
}

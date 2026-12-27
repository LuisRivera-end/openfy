using Openfy.Core;

namespace Openfy.Windows.ViewModels;

/// <summary>Mixup cues of the current and next streaming songs. The server decodes its start and end in memory.</summary>
public sealed partial class MainViewModel
{
    private sealed record StreamMixReply(TrackMixAnalysis? Analysis);
    private readonly Dictionary<string, TrackMixAnalysis?> streamMix = new(StringComparer.Ordinal);
    private (string Id, bool Downloaded, CancellationTokenSource Cancel)? streamMixRequest;

    /// <summary>Cues for transitions. Shuffle keeps using <see cref="TrackAnalysisFor"/>, so an answer never reorders the queue.</summary>
    internal TrackMixAnalysis? MixCuesFor(SongRow? row) =>
        TrackAnalysisFor(row) ?? (row?.Entry is { Source: "youtube", Song: { } song } ? streamMix.GetValueOrDefault(song.VideoId) : null);

    private bool MayAnalyzeStream(bool downloaded) => MixAnalysis.ShouldAnalyzeStream(
        AudioEffects.TransitionMode, AudioEffects.SmartDuration, Host.Connected && (downloaded || InternetAvailable),
        !downloaded && IsMeteredNetwork() ? "metered" : "unmetered", Settings.MixAnalyzeOnMetered);

    /// <summary>One analysis at a time: the current song first, because its ending is needed sooner, then the next one.</summary>
    private void AnalyzeMixStreams(SongRow current, SongRow next)
    {
        static string? Id(SongRow row) => row.Entry is { Source: "youtube", Song: { } song } ? song.VideoId : null;
        if (streamMixRequest is { } running && running.Id != Id(current) && running.Id != Id(next)) CancelStreamAnalysis();
        foreach (var row in new[] { current, next })
        {
            if (streamMixRequest != null) return;
            if (Id(row) is not { } id || streamMix.ContainsKey(id)) continue;
            bool downloaded = Library.AudioFor(row.Entry) != null;
            if (MayAnalyzeStream(downloaded)) _ = AnalyzeStreamAsync(id, downloaded);
        }
    }

    private EndingWatch? endingWatch;
    private (string? QueueId, string Key, double Duration) endingWatchSong;
    private int endingHeardGeneration;

    /// <summary>Feeds the levels rendered since the last tick. True once the current song, which has no cues, has gone quiet
    /// near its end; it stays true until a seek or another song.</summary>
    private bool EndingHeard(SongRow current, bool watch)
    {
        var song = (current.Entry.QueueId, current.Key, Duration);
        if (endingWatch == null || endingWatchSong != song)
        {
            endingWatch = new(Duration);
            endingWatchSong = song;
            endingHeardGeneration = 0;
        }
        while (Engine.TryReadLevel(out long generation, out double position, out double level))
            if (generation == engineGeneration && endingWatch.Sample(position, level) && watch) endingHeardGeneration = engineGeneration;
        return endingHeardGeneration != 0 && endingHeardGeneration == engineGeneration;
    }

    private void LogMix(TransitionPlan plan, SongRow? outgoing, SongRow incoming)
    {
        var detail = MixLogDetail.From(plan, MixCuesFor(outgoing), MixCuesFor(incoming), Engine.TransitionLateSeconds, Engine.TransitionOutgoingLevel);
        string target = $"{outgoing?.Key} > {incoming.Key}";
        ThreadPool.QueueUserWorkItem(_ => SessionLog.Write("mix.transition", "started", target, detail: detail));
    }

    private async Task AnalyzeStreamAsync(string id, bool downloaded)
    {
        var cancel = new CancellationTokenSource();
        streamMixRequest = (id, downloaded, cancel);
        TrackMixAnalysis? analysis = null;
        try
        {
            analysis = (await Api.GetAsync<StreamMixReply>($"api/music/youtube/{Uri.EscapeDataString(id)}/mix-analysis", cancel.Token)).Analysis;
        }
        catch (Exception failure)
        {
            // A failure is not retried during this session, like the other clients.
            if (!cancel.IsCancellationRequested) SessionLog.Write("mix.stream", "failed", id, error: failure);
        }
        if (cancel.IsCancellationRequested || disposed) return;
        streamMix[id] = analysis;
        streamMixRequest = null;
    }

    private void CancelStreamAnalysis()
    {
        streamMixRequest?.Cancel.Cancel();
        streamMixRequest = null;
    }

    /// <summary>Stops an analysis that the current connection no longer allows.</summary>
    private void RefreshStreamAnalysis()
    {
        if (streamMixRequest is { } running && !MayAnalyzeStream(running.Downloaded)) CancelStreamAnalysis();
    }

    public void SetMixAnalyzeOnMetered(bool enabled)
    {
        Settings.MixAnalyzeOnMetered = enabled;
        RefreshStreamAnalysis();
        _ = RunAsync(PersistAsync);
    }
}

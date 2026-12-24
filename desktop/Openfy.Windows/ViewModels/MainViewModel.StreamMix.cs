using Openfy.Core;

namespace Openfy.Windows.ViewModels;

/// <summary>Mixup cues of the next streaming song. The server decodes its start and end in memory.</summary>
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

    private void AnalyzeUpcomingStream(SongRow next)
    {
        string? id = next.Entry is { Source: "youtube", Song: { } song } ? song.VideoId : null;
        if (streamMixRequest is { } running && running.Id != id) CancelStreamAnalysis();
        if (id == null || streamMixRequest != null || streamMix.ContainsKey(id)) return;
        bool downloaded = Library.AudioFor(next.Entry) != null;
        if (MayAnalyzeStream(downloaded)) _ = AnalyzeStreamAsync(id, downloaded);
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

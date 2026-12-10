using Openfy.Core;
using Openfy.Windows.Audio;

namespace Openfy.Windows.ViewModels;

public sealed partial class MainViewModel
{
    private const string RecapSeenFile = "recap-seen";
    private const string RecapPeriodsCacheFile = "recap-periods";

    public RecapAudioPlayer RecapAudio { get; private set; } = null!;
    public RecapPeriod[] RecapPeriods { get; private set; } = [];
    public RecapPeriod? HomeRecapPeriod { get; private set; }
    public RecapSummary? HomeRecapSummary { get; private set; }
    private readonly HashSet<string> seenRecapPeriods = new(StringComparer.Ordinal);
    private readonly Dictionary<string, RecapSummary> recapSummaries = new(StringComparer.Ordinal);
    private Task? recapRefreshTask;
    private bool recapSeenLoaded;

    private void InitializeRecap()
    {
        RecapAudio = new RecapAudioPlayer(Api, Host, Store, Engine, () => Library, ui);
    }

    public bool IsRecapSeen(string? periodId) =>
        !string.IsNullOrEmpty(periodId) && seenRecapPeriods.Contains(periodId);

    public async Task LoadRecapSeenAsync(CancellationToken cancellation = default)
    {
        if (recapSeenLoaded) return;
        recapSeenLoaded = true;
        try
        {
            var saved = await Store.ReadAsync<RecapSeenState>(RecapSeenFile, cancellation);
            if (saved?.SeenPeriodIds != null)
            {
                foreach (string id in saved.SeenPeriodIds)
                    if (!string.IsNullOrWhiteSpace(id)) seenRecapPeriods.Add(id);
            }
        }
        catch (Exception error) when (error is not OperationCanceledException)
        {
            SessionLog.Write("recap.seen", "failed", error: error);
        }
    }

    public async Task MarkRecapSeenAsync(string periodId)
    {
        if (string.IsNullOrWhiteSpace(periodId)) return;
        await LoadRecapSeenAsync();
        if (!seenRecapPeriods.Add(periodId)) return;
        try
        {
            await Store.WriteAsync(RecapSeenFile, new RecapSeenState(seenRecapPeriods.Order(StringComparer.Ordinal).ToArray()));
        }
        catch (Exception error)
        {
            SessionLog.Write("recap.seen.save", "failed", periodId, error: error);
        }
        if (page == "home") ContentChanged?.Invoke();
    }

    public Task RefreshRecapAsync(CancellationToken cancellation = default)
    {
        if (recapRefreshTask is { IsCompleted: false }) return recapRefreshTask;
        return recapRefreshTask = RefreshRecapCoreAsync(cancellation);
    }

    private async Task RefreshRecapCoreAsync(CancellationToken cancellation)
    {
        await LoadRecapSeenAsync(cancellation);
        RecapPeriod[] periods = RecapPeriods;
        try
        {
            var result = await Api.GetAsync<RecapPeriods>("api/recap", cancellation);
            periods = result.Periods ?? [];
            await Store.WriteAsync(RecapPeriodsCacheFile, result);
        }
        catch when (!cancellation.IsCancellationRequested)
        {
            var cached = await Store.ReadAsync<RecapPeriods>(RecapPeriodsCacheFile, cancellation);
            if (cached?.Periods != null) periods = cached.Periods;
        }

        RecapPeriods = periods;
        long nowMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        var eligible = periods.FirstOrDefault(p => RecapRules.IsHomePeriodEligible(p, nowMs));
        HomeRecapPeriod = eligible;

        if (eligible != null)
        {
            var summary = await LoadRecapSummaryAsync(eligible.Id, cancellation);
            HomeRecapSummary = summary;
        }
        else
        {
            HomeRecapSummary = null;
        }

        if (page == "home") ContentChanged?.Invoke();
    }

    public async Task<RecapSummary?> LoadRecapSummaryAsync(string periodId, CancellationToken cancellation = default)
    {
        string cacheFile = "recap-" + periodId;
        try
        {
            var summary = await Api.GetAsync<RecapSummary>("api/recap/" + Uri.EscapeDataString(periodId), cancellation);
            recapSummaries[periodId] = summary;
            await Store.WriteAsync(cacheFile, summary);
            return summary;
        }
        catch when (!cancellation.IsCancellationRequested)
        {
            if (recapSummaries.TryGetValue(periodId, out var mem)) return mem;
            var cached = await Store.ReadAsync<RecapSummary>(cacheFile, cancellation);
            if (cached != null) recapSummaries[periodId] = cached;
            return cached;
        }
    }

    public PlaybackEntry? PlaybackEntryForRecapTrack(RecapTrack? track)
    {
        if (track == null) return null;
        if (track.Item?.Entry is { } itemEntry) return itemEntry;
        if (track.Source == "local") return new("local", track.Key);
        string videoId = track.Key.StartsWith("youtube:", StringComparison.Ordinal) ? track.Key["youtube:".Length..] : track.Key;
        if (FindSaved(videoId) is { } saved) return new("youtube", Song: saved.Song);
        return new("youtube", Song: new YouTubeSong(videoId, track.Title, [track.Artist], track.Album, track.Artwork, null));
    }

    public PlaybackEntry? PlaybackEntryForRecapGroup(RecapGroup? group, RecapSummary summary)
    {
        if (group == null) return null;
        var match = summary.Top.Tracks.Concat(summary.Discoveries.TopNew)
            .FirstOrDefault(tr => tr.Key == group.TrackKey);
        if (match != null) return PlaybackEntryForRecapTrack(match);

        if (!string.IsNullOrEmpty(group.TrackKey))
        {
            if (!group.TrackKey.StartsWith("youtube:", StringComparison.Ordinal))
                return new("local", group.TrackKey);
            string videoId = group.TrackKey["youtube:".Length..];
            if (FindSaved(videoId) is { } saved) return new("youtube", Song: saved.Song);
        }

        if (!string.IsNullOrEmpty(group.Name) && !string.IsNullOrEmpty(group.Subtitle))
        {
            string videoId = group.TrackKey?.StartsWith("youtube:", StringComparison.Ordinal) == true
                ? group.TrackKey["youtube:".Length..] : "";
            return new("youtube", Song: new YouTubeSong(videoId, group.Name, [group.Subtitle], group.Name, group.Artwork, null, AlbumId: group.Id));
        }
        return null;
    }
}

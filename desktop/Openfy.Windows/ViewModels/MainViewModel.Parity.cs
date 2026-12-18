using Openfy.Core;

namespace Openfy.Windows.ViewModels;

public sealed partial class MainViewModel
{
    public void PlayNext(IReadOnlyList<SongRow> songs, ListeningContext? context)
        => InsertSongs(songs, context, QueueInsertion.Next);

    public void EnqueueAll(IReadOnlyList<SongRow> songs, ListeningContext? context)
        => InsertSongs(songs, context, Settings.QueuePosition);

    private void InsertSongs(IReadOnlyList<SongRow> songs, ListeningContext? context, string position)
    {
        if (songs.Count == 0) return;
        var (at, manual) = QueueInsertion.Block(position, index, Queue.Count,
            i => manualQueueIds.Contains(Queue[i].Entry.QueueId!));
        int originalAt = originalQueue.Count;
        if (at < Queue.Count)
        {
            failedPreload = null;
            InvalidatePreparedNext();
            var previous = Queue[at - 1].Entry.QueueId;
            int anchor = originalQueue.FindIndex(entry => entry.QueueId == previous);
            if (anchor >= 0) originalAt = anchor + 1;
        }
        foreach (var song in songs)
        {
            var entry = song.Entry with { QueueId = Guid.NewGuid().ToString(), Context = context };
            if (manual) manualQueueIds.Add(entry.QueueId!);
            Queue.Insert(at++, song with { Entry = entry });
            originalQueue.Insert(originalAt++, entry);
        }
        RefreshQueue();
        _ = PersistAsync();
    }

    private sealed record SuggestionResponse(string[] Suggestions);

    public async Task<IReadOnlyList<string>> SearchSuggestionsAsync(string query, CancellationToken cancellation)
    {
        query = query.Trim();
        if (query.Length is < SearchSuggestions.MinChars or > 200 || cancellation.IsCancellationRequested) return [];
        try
        {
            if (!Host.Connected || !System.Net.NetworkInformation.NetworkInterface.GetIsNetworkAvailable()) return [];
            var response = await Api.GetAsync<SuggestionResponse>("api/music/suggestions?q=" + Uri.EscapeDataString(query), cancellation);
            return SearchSuggestions.Visible(query, response.Suggestions);
        }
        catch { return []; } // Suggestions must never interrupt the results search.
    }
}

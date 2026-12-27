using System.Text.Json.Serialization;

namespace Openfy.Core;

/// <summary>Mirror of shared/types/spotify-import.ts (HTTP contract under /api/spotify-import).</summary>
public record SpotifyImportTotals(int Tracks, int Saved, int Playlists);
public record SpotifyImportProgress(int Processed, int Matched, int Review, int Missing, int Omitted);
public record SpotifyImportJob(string Id, string Phase, string CreatedAt, SpotifyImportTotals Totals, SpotifyImportProgress Progress,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Error = null)
{
    /// <summary>Running and paused jobs are polled; the rest only change through user actions.</summary>
    [JsonIgnore] public bool Active => Phase is SpotifyImport.Running or SpotifyImport.Paused;
    [JsonIgnore] public int ProcessedPercent => Totals.Tracks <= 0 ? 0 : Math.Min(100, (int)Math.Round(Progress.Processed * 100.0 / Totals.Tracks, MidpointRounding.AwayFromZero));
}
public record SpotifyReviewTrack(string Title, string[] Artists, string? Album = null, double? DurationMs = null);
public record SpotifyReviewItem(int Index, SpotifyReviewTrack Track, string Status, YouTubeSong[] Candidates);
public record SpotifyTrackResult(string Status, YouTubeSong[] Candidates, string? SongId = null);
/// <summary>Body of POST /:id/review; a null videoId omits the track and must be sent as JSON null.</summary>
public record SpotifyReviewChoice(int Index, string? VideoId);

public static class SpotifyImport
{
    public const string Preview = "preview", Running = "running", Paused = "paused", Failed = "failed", Complete = "complete", Cancelled = "cancelled";
    public const long ArchiveBytes = 200L * 1024 * 1024;
    public const int MaxCandidates = 3;
    public static readonly TimeSpan PollInterval = TimeSpan.FromSeconds(2);
    /// <summary>Statuses whose server message is already user-facing Spanish, as in the PWA store.</summary>
    public static bool HasServerMessage(System.Net.HttpStatusCode? status) => status is System.Net.HttpStatusCode.BadRequest
        or System.Net.HttpStatusCode.Conflict or System.Net.HttpStatusCode.RequestEntityTooLarge or System.Net.HttpStatusCode.UnsupportedMediaType;

    public const string Root = "api/spotify-import";
    public static string StartPath(string id) => $"{Root}/{Uri.EscapeDataString(id)}/start";
    public static string ReviewPath(string id) => $"{Root}/{Uri.EscapeDataString(id)}/review";
    public static string JobPath(string id) => $"{Root}/{Uri.EscapeDataString(id)}";
}

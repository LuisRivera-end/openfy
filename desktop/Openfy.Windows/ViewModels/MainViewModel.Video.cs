using Openfy.Core;
using global::Windows.Networking.Connectivity;

namespace Openfy.Windows.ViewModels;

public sealed partial class MainViewModel
{
    private const int VideoMissTtlMs = 300_000;
    private const int VideoResolveRetryDelayMs = 1_500;
    private const int QueueVideoResolveConcurrency = 2;

    internal readonly Dictionary<string, MusicVideoResult> VideoMatches = new(StringComparer.Ordinal);
    internal readonly HashSet<string> FailedVideoIds = new(StringComparer.Ordinal);
    private readonly Dictionary<string, long> videoMisses = new(StringComparer.Ordinal);
    private readonly Dictionary<string, Task<MusicVideoResult?>> videoRequests = new(StringComparer.Ordinal);
    private readonly HashSet<string> videoResolving = new(StringComparer.Ordinal);
    private readonly Queue<YouTubeSong> queueVideoPending = new();
    private readonly HashSet<string> queueVideoInFlight = new(StringComparer.Ordinal);
    private string? videoEntryToken;
    private string? artistVideosCursor;
    private bool artistVideosStarted;
    private bool artistVideosExpandable;

    /// <summary>Session-only music video toggle; never persisted.</summary>
    public bool VideoMode { get; private set; }

    /// <summary>Session-only synchronized captions toggle for the video player.</summary>
    public bool VideoCaptions { get; set; }

    /// <summary>Music video clip currently shown for the active track, or null for cover art.</summary>
    public MusicVideoResult? LoadedVideo { get; private set; }

    /// <summary>True when the current queue entry suffered a definitive video load failure.</summary>
    public bool VideoFailed { get; private set; }

    /// <summary>True while a video match request is in flight for the active YouTube entry.</summary>
    public bool VideoResolvingCurrent =>
        Current?.Entry is { Source: "youtube", Song: { } song } && videoResolving.Contains(song.VideoId);

    /// <summary>Whether the «Canción | Vídeo» switch is available in Big Picture for the current track.</summary>
    public bool VideoOptionAvailable =>
        MusicVideo.IsOptionAvailable(
            isYouTube: Current?.Entry is { Source: "youtube" },
            videoMode: VideoMode,
            connected: IsVideoConnected,
            hasMatch: VideoMatch(Current?.Entry) != null);

    internal bool HasPendingVideoTarget =>
        Current?.Entry is { Source: "youtube" } entry
        && VideoMatch(entry) is { } match
        && (match.Kind == "self" || VideoCounterpart(entry) != null);

    /// <summary>Whether Big Picture should show the black video stage instead of the song layout.</summary>
    public bool VideoStageActive =>
        MusicVideo.IsStageActive(
            isYouTube: Current?.Entry is { Source: "youtube" },
            videoMode: VideoMode,
            connected: IsVideoConnected,
            hasLoadedVideo: !string.IsNullOrEmpty(LoadedVideo?.VideoId),
            resolving: VideoResolvingCurrent,
            failed: VideoFailed,
            hasPendingTarget: HasPendingVideoTarget || videoAccess != "stream");

    /// <summary>Whether additional artist music videos can be loaded via <see cref="ArtistVideosAsync"/>.</summary>
    public bool MoreArtistVideosAvailable => !artistVideosStarted ? artistVideosExpandable : artistVideosCursor != null;

    /// <summary>Raised on the UI thread when VideoMode, LoadedVideo, VideoFailed, or resolving state changes.</summary>
    public event Action? VideoChanged;

    /// <summary>Raised when a video card is tapped so the app opens Big Picture in video mode.</summary>
    public event Action? VideoPlayerRequested;
    internal bool VideoWindowVisible { get; set; }

    internal bool IsVideoConnected => Host.Connected && InternetAvailable;

    private string videoAccess = "stream";

    /// <summary>"consent" while video mode waits for permission on a metered connection; otherwise "stream".</summary>
    public string VideoAccess => videoAccess;
    private bool VideoStreams => IsVideoConnected && videoAccess == "stream";

    /// <summary>The network or the consent changed: the clip starts or gives way to the song.</summary>
    internal void RefreshVideoAccess()
    {
        string access = MusicVideo.Access(IsMeteredNetwork() ? "metered" : "unmetered", Settings.VideoMeteredConsent);
        if (access == videoAccess) return;
        videoAccess = access;
        NotifyVideoChanged();
        if (VideoMode) _ = RunAsync(() => SetVideoModeAsync(true));
    }

    public async Task AuthorizeMeteredVideoAsync()
    {
        Settings.VideoMeteredConsent = true;
        RefreshVideoAccess();
        await PersistAsync();
    }

    internal static bool IsMeteredNetwork()
    {
        try
        {
            var cost = NetworkInformation.GetInternetConnectionProfile()?.GetConnectionCost();
            return cost != null && (cost.Roaming || cost.OverDataLimit
                || cost.NetworkCostType is NetworkCostType.Fixed or NetworkCostType.Variable);
        }
        catch { return false; }
    }

    private string? lastPrepared;
    private long lastPreparedAt;

    // Hints only resolve formats. The media requests and their error handling remain independent.
    internal async Task PrepareVideoAsync(string? id = null)
    {
        if (disposed || !IsVideoConnected || IsMeteredNetwork()) return;
        long now = Environment.TickCount64;
        if (lastPrepared == id && lastPreparedAt != 0 && now - lastPreparedAt < 10000) return;
        lastPrepared = id;
        lastPreparedAt = now;
        try
        {
            string query = id == null ? "" : "?videoId=" + Uri.EscapeDataString(id);
            using var response = await Api.Http.PostAsync("api/music/video/prepare" + query, null);
        }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException or ObjectDisposedException) { }
    }

    internal string? CurrentClipId => VideoMatch(Current?.Entry)?.VideoId;

    /// <summary>
    /// True when a video resolution answer is already known for <paramref name="song"/>:
    /// a cached entry in <see cref="VideoMatches"/> (with or without a clip) or any recorded miss
    /// (even after the 5-minute retry TTL expires, so presentation does not flicker back to pending).
    /// </summary>
    public bool IsVideoResolved(YouTubeSong song)
    {
        if (string.IsNullOrEmpty(song.VideoId)) return true;
        return VideoMatches.ContainsKey(song.VideoId) || videoMisses.ContainsKey(song.VideoId);
    }

    /// <summary>
    /// True when <paramref name="song"/> needs a video resolution request:
    /// no cached entry in <see cref="VideoMatches"/>, not already in flight, not an unfailed self-video (OMV),
    /// and either never missed or its 5-minute miss TTL has expired.
    /// </summary>
    public bool ShouldRequestVideo(YouTubeSong song)
    {
        if (string.IsNullOrEmpty(song.VideoId)) return false;
        if (VideoMatches.ContainsKey(song.VideoId)) return false;
        if (videoRequests.ContainsKey(song.VideoId) || queueVideoInFlight.Contains(song.VideoId)) return false;
        if (MusicVideo.IsSelfVideo(song.VideoType) && !FailedVideoIds.Contains(song.VideoId)) return false;
        if (videoMisses.TryGetValue(song.VideoId, out long missedAt)
            && Environment.TickCount64 - missedAt < VideoMissTtlMs)
        {
            return false;
        }
        return true;
    }

    /// <summary>
    /// Replaces the not-yet-started queue-card resolution list with <paramref name="visible"/>,
    /// resolving up to two eligible YouTube songs concurrently in FIFO order via <see cref="ResolveVideoAsync"/>.
    /// </summary>
    public void ResolveQueueVideos(IReadOnlyList<YouTubeSong> visible)
    {
        queueVideoPending.Clear();
        if (disposed || visible.Count == 0 || !IsVideoConnected)
            return;

        var seen = new HashSet<string>(StringComparer.Ordinal);
        for (int i = 0; i < visible.Count; i++)
        {
            var song = visible[i];
            if (string.IsNullOrEmpty(song.VideoId) || !seen.Add(song.VideoId))
                continue;
            if (!ShouldRequestVideo(song))
                continue;
            queueVideoPending.Enqueue(song);
        }

        DrainQueueVideoResolves();
    }

    private void DrainQueueVideoResolves()
    {
        if (disposed || queueVideoPending.Count == 0 || !IsVideoConnected)
        {
            queueVideoPending.Clear();
            return;
        }

        while (queueVideoInFlight.Count < QueueVideoResolveConcurrency && queueVideoPending.Count > 0)
        {
            var song = queueVideoPending.Dequeue();
            if (!ShouldRequestVideo(song))
                continue;

            if (MusicVideo.IsSelfVideo(song.VideoType))
            {
                _ = ResolveVideoAsync(song, notifyStart: false);
                continue;
            }

            queueVideoInFlight.Add(song.VideoId);
            _ = RunQueueVideoResolveAsync(song);
        }
    }

    private async Task RunQueueVideoResolveAsync(YouTubeSong song)
    {
        try
        {
            await ResolveVideoAsync(song, notifyStart: false);
        }
        catch
        {
            // ResolveVideoAsync records failures in videoMisses and SessionLog.
        }
        finally
        {
            RunOnUi(() =>
            {
                queueVideoInFlight.Remove(song.VideoId);
                DrainQueueVideoResolves();
            });
        }
    }

    private double CurrentAudiblePosition => engineKey == Current?.Key ? Engine.AudiblePosition : Position;

    private double? SongDuration(YouTubeSong song) =>
        FindSaved(song.VideoId)?.LocalAudio?.Duration is > 0 and var localDur ? localDur : song.Duration;

    private MusicVideoResult? VideoMatch(PlaybackEntry? entry)
    {
        if (entry is not { Source: "youtube", Song: { } song }) return null;
        if (!VideoMatches.TryGetValue(song.VideoId, out var raw)) return null;
        var usable = MusicVideo.UsableMatch(raw, match => match.VideoId, FailedVideoIds);
        return string.IsNullOrEmpty(usable?.VideoId) ? null : usable;
    }

    /// <summary>Counterpart clip whose audio replaces the song in video mode when connected, excluding failed clips.</summary>
    internal MusicVideoResult? VideoCounterpart(PlaybackEntry? entry)
    {
        if (!VideoMode || !VideoStreams) return null;
        return VideoMatch(entry) is { Kind: "counterpart" } match ? match : null;
    }

    /// <summary>Video ID whose audio the engine should play for a YouTube entry.</summary>
    internal string? AudibleVideoId(PlaybackEntry entry) =>
        entry.Source == "youtube" ? VideoCounterpart(entry)?.VideoId ?? entry.Song?.VideoId : null;

    /// <summary>Any usable music video match for the entry while video mode, connection, and matching stream are active.</summary>
    internal MusicVideoResult? VideoShownFor(PlaybackEntry? entry)
    {
        if (!VideoMode || !VideoStreams) return null;
        var match = VideoMatch(entry);
        if (match is null) return null;
        if (match.Kind == "counterpart" && !(Engine.VideoStart is { Waiting: true } pending
            && pending.Generation == selectionGeneration && pending.VideoId == match.VideoId)
            && (Current?.Entry is not { } currentEntry
                || currentEntry.QueueId != entry?.QueueId
                || currentEntry.Key != entry?.Key
                || engineKey != Current?.Key
                || engineAudibleVideoId != match.VideoId))
            return null;
        return match;
    }

    /// <summary>Toggles session video mode and switches the active deck recording if the audible stream changed.</summary>
    /// <param name="openPlayer">Also open Big Picture (the player bar's switch); the stage's own switch leaves it.</param>
    public async Task SetVideoModeAsync(bool on, bool openPlayer = false)
    {
        var row = Current;
        var entry = row?.Entry;
        string? before = entry is { Source: "youtube", Song: { } currentSong }
            ? (engineKey == row?.Key ? engineAudibleVideoId ?? currentSong.VideoId : AudibleVideoId(entry))
            : null;
        if (VideoMode == on && (entry is not { Source: "youtube" } || AudibleVideoId(entry) == before))
        {
            if (on && openPlayer) RunOnUi(() => VideoPlayerRequested?.Invoke());
            return;
        }
        VideoMode = on;
        // Open Big Picture only once the mode is on, so it reveals the video stage and not the song layout first.
        if (on && openPlayer) RunOnUi(() => VideoPlayerRequested?.Invoke());
        // Clean cuts while video mode is on: music video intros and outros do not mix well.
        failedPreload = null;
        InvalidatePreparedNext();
        if (on) Engine.CancelTransition();

        if (entry is not { Source: "youtube", Song: { } song })
        {
            LoadedVideo = null;
            NotifyVideoChanged();
            if (!on) _ = MaybePrepareNextAsync();
            return;
        }

        if (on && !VideoMatches.ContainsKey(song.VideoId))
            _ = ResolveVideoAsync(song);

        if (before != AudibleVideoId(entry))
        {
            LoadedVideo = VideoShownFor(entry);
            NotifyVideoChanged();
            await SwitchDeckRecordingAsync(CurrentAudiblePosition);
        }
        else
        {
            LoadedVideo = VideoShownFor(entry);
            NotifyVideoChanged();
        }

        if (!on) _ = MaybePrepareNextAsync();
    }

    /// <summary>Resolves the official music video for a YouTube song with deduplication, 5 min miss cache, and transient retries.</summary>
    public Task<MusicVideoResult?> ResolveVideoAsync(YouTubeSong song) =>
        ResolveVideoAsync(song, notifyStart: true);

    private Task<MusicVideoResult?> ResolveVideoAsync(YouTubeSong song, bool notifyStart)
    {
        if (disposed) return Task.FromResult<MusicVideoResult?>(null);
        if (VideoMatches.TryGetValue(song.VideoId, out var known))
            return Task.FromResult<MusicVideoResult?>(known);

        // Only OMV is treated as its own music video; UGC never counts as self.
        if (MusicVideo.IsSelfVideo(song.VideoType))
        {
            var self = new MusicVideoResult(song.VideoId, song.Duration, "self");
            RunOnUi(() =>
            {
                VideoMatches[song.VideoId] = self;
                videoMisses.Remove(song.VideoId);
                OnVideoResolved(song.VideoId);
                NotifyVideoChanged();
            });
            return Task.FromResult<MusicVideoResult?>(self);
        }

        if (!IsVideoConnected) return Task.FromResult<MusicVideoResult?>(null);
        if (videoMisses.TryGetValue(song.VideoId, out long missedAt) && Environment.TickCount64 - missedAt < VideoMissTtlMs)
            return Task.FromResult<MusicVideoResult?>(null);
        if (videoRequests.TryGetValue(song.VideoId, out var pending))
            return pending;

        var request = ResolveVideoCoreAsync(song);
        videoRequests[song.VideoId] = request;
        videoResolving.Add(song.VideoId);
        bool isCurrent = Current?.Entry is { Source: "youtube", Song: { } currentSong }
            && string.Equals(currentSong.VideoId, song.VideoId, StringComparison.Ordinal);
        if (notifyStart || isCurrent)
            NotifyVideoChanged();
        return request;
    }

    private async Task<MusicVideoResult?> ResolveVideoCoreAsync(YouTubeSong song)
    {
        try
        {
            for (int attempt = 0; ; attempt++)
            {
                if (disposed) return null;
                try
                {
                    var result = await Api.SendAsync<MusicVideoResult>("api/music/video/resolve", HttpMethod.Post, new { song });
                    RunOnUi(() =>
                    {
                        VideoMatches[song.VideoId] = result;
                        videoMisses.Remove(song.VideoId);
                        videoRequests.Remove(song.VideoId);
                        videoResolving.Remove(song.VideoId);
                        OnVideoResolved(song.VideoId);
                        NotifyVideoChanged();
                    });
                    return result;
                }
                catch (HttpRequestException failure) when (attempt < MusicVideo.Retries && IsTransientVideoResolveStatus(failure))
                {
                    SessionLog.Write("video.resolve", "retry", song.VideoId, error: failure);
                    await Task.Delay(VideoResolveRetryDelayMs);
                }
            }
        }
        catch (Exception failure)
        {
            SessionLog.Write("video.resolve", "failed", song.VideoId, error: failure);
            RunOnUi(() =>
            {
                videoMisses[song.VideoId] = Environment.TickCount64;
                videoRequests.Remove(song.VideoId);
                videoResolving.Remove(song.VideoId);
                NotifyVideoChanged();
            });
            return null;
        }
    }

    private static bool IsTransientVideoResolveStatus(HttpRequestException failure) =>
        (int?)failure.StatusCode is 408 or 425 or 502 or 503 or 504;

    private void OnVideoResolved(string videoId)
    {
        var entry = Current?.Entry;
        if (!VideoMode || entry is not { Source: "youtube", Song: { } song } || song.VideoId != videoId)
            return;

        var counterpart = VideoCounterpart(entry);
        double fromPos = CurrentAudiblePosition;
        if (counterpart != null && (engineKey != Current?.Key || engineAudibleVideoId != counterpart.VideoId) && MusicVideo.ShouldLateSwitch(fromPos) && (engineKey == Current?.Key || Playing))
            _ = SwitchDeckRecordingAsync(fromPos);
        else
            LoadedVideo = VideoShownFor(entry);
    }

    /// <summary>Records a definitive video playback failure for the session and restores song audio if a counterpart was audible.</summary>
    public async Task MarkVideoFailedAsync(string videoId)
    {
        if (string.IsNullOrEmpty(videoId) || FailedVideoIds.Contains(videoId)) return;

        var row = Current;
        var entry = row?.Entry;
        // Evaluate ownership and audible counterpart before adding to FailedVideoIds.
        var match = entry is { Source: "youtube", Song: { } song } ? VideoMatches.GetValueOrDefault(song.VideoId) : null;
        bool belongs = match?.VideoId == videoId;
        bool audible = belongs && engineKey == row?.Key && engineAudibleVideoId == videoId && videoId != entry!.Song!.VideoId;

        FailedVideoIds.Add(videoId);
        if (!belongs) return;

        VideoFailed = true;
        LoadedVideo = VideoShownFor(entry);
        NotifyVideoChanged();

        if (audible)
        {
            double fromPos = CurrentAudiblePosition;
            double? fromDuration = Engine.Duration > 0 ? Engine.Duration : Duration > 0 ? Duration : match?.Duration;
            if (MusicVideo.FailureRecovery(entry!.Song!.VideoId, SongDuration(entry.Song), videoId, fromDuration, fromPos) is { } recovery)
                await ReloadDeckRecordingAsync(recovery.Position);
            else
                await SwitchDeckRecordingAsync(fromPos);
        }

        LoadedVideo = VideoShownFor(Current?.Entry);
        NotifyVideoChanged();
    }

    private async Task SwitchDeckRecordingAsync(double fromPosition)
    {
        if (Current?.Entry is not { Source: "youtube", Song: { } song } entry) return;
        double? fromDuration = Engine.Duration > 0 ? Engine.Duration : Duration > 0 ? Duration : null;
        var target = VideoCounterpart(entry);
        double? toDuration = target != null ? target.Duration : SongDuration(song);
        double mappedPosition = MusicVideo.MapPosition(fromPosition, fromDuration, toDuration);
        await ReloadDeckRecordingAsync(mappedPosition);
    }

    private async Task ReloadDeckRecordingAsync(double mappedPosition)
    {
        string? expectedKey = Current?.Key;
        int expectedGeneration = selectionGeneration;
        if (expectedKey == null) return;
        SampleListening();
        await Listening.CheckpointAsync();
        if (disposed || selectionGeneration != expectedGeneration || Current?.Key != expectedKey) return;
        await LoadCurrentAsync(Playing, mappedPosition, prepare: engineKey == Current?.Key);
    }

    /// <summary>Starts a queue of YouTube music videos in video mode and requests Big Picture video playback.</summary>
    public async Task PlayVideosAsync(IReadOnlyList<YouTubeVideo> videos, int start, ListeningContext? context = null)
    {
        if (videos.Count == 0) return;
        int targetIndex = Math.Clamp(start, 0, videos.Count - 1);
        _ = PrepareVideoAsync(videos[targetIndex].VideoId);
        var rows = new SongRow[videos.Count];
        for (int i = 0; i < videos.Count; i++)
        {
            var song = videos[i].ToSong();
            if (MusicVideo.IsSelfVideo(song.VideoType) && !VideoMatches.ContainsKey(song.VideoId))
                VideoMatches[song.VideoId] = new MusicVideoResult(song.VideoId, song.Duration, "self");
            rows[i] = Describe(new("youtube", Song: song));
        }

        VideoMode = true;
        failedPreload = null;
        InvalidatePreparedNext();
        Engine.CancelTransition();
        NotifyVideoChanged();

        await StartCollectionAsync(rows, targetIndex, false, context, asVideos: true);
    }

    /// <summary>Updates video state when the active track changes or reloads and pre-resolves current and next tracks.</summary>
    internal void OnCurrentEntryChanged()
    {
        TrackRecoveryEntry();
        var row = Current;
        string? token = row?.Entry.QueueId ?? row?.Key;
        if (!string.Equals(token, videoEntryToken, StringComparison.Ordinal))
        {
            videoEntryToken = token;
            VideoFailed = false;
        }

        var entry = row?.Entry;
        LoadedVideo = VideoShownFor(entry);
        NotifyVideoChanged();

        if (entry is not { Source: "youtube", Song: { } song }) return;

        if (!FailedVideoIds.Contains(song.VideoId))
            _ = ResolveVideoAsync(song);

        if (VideoMode && NextAutomatic?.Entry is { Source: "youtube", Song: { } nextSong } && !FailedVideoIds.Contains(nextSong.VideoId))
            _ = ResolveVideoAsync(nextSong);
    }

    /// <summary>Re-evaluates video availability and triggers resolution for the active YouTube song when connected.</summary>
    internal void RefreshCurrentVideoResolution()
    {
        var entry = Current?.Entry;
        LoadedVideo = VideoShownFor(entry);
        NotifyVideoChanged();
        if (entry is { Source: "youtube", Song: { } song }
            && !FailedVideoIds.Contains(song.VideoId)
            && !VideoMatches.ContainsKey(song.VideoId))
        {
            _ = ResolveVideoAsync(song);
        }
    }

    /// <summary>Resets artist video shelf pagination state when an artist profile is loaded.</summary>
    internal void ResetArtistVideos(ArtistProfile profile)
    {
        artistVideosStarted = false;
        artistVideosCursor = null;
        artistVideosExpandable = profile.Expandable.GetValueOrDefault("videos");
        Replace(Videos, profile.Videos ?? []);
    }

    /// <summary>Loads the full or next page of an artist's music videos for "Ver todos".</summary>
    public async Task ArtistVideosAsync(bool reset = false)
    {
        if (catalogId == null) return;
        if (!reset && artistVideosStarted && artistVideosCursor == null) return;
        int own = contentGeneration;
        string? cursor = reset ? null : artistVideosCursor;
        string path = $"api/music/artists/{Uri.EscapeDataString(catalogId)}/releases?kind=videos"
            + (cursor != null ? "&cursor=" + Uri.EscapeDataString(cursor) : "");
        var result = await Api.GetAsync<VideoPage>(path);
        if (own != contentGeneration || page != "artist") return;
        if (reset || !artistVideosStarted) Videos.Clear();
        artistVideosStarted = true;
        foreach (var video in result.Videos)
            if (!Videos.Any(old => old.VideoId == video.VideoId))
                Videos.Add(video);
        artistVideosCursor = result.NextCursor;
        ContentChanged?.Invoke();
    }

    private void RunOnUi(Action action)
    {
        if (SynchronizationContext.Current != null) action();
        else ui(action);
    }

    private void NotifyVideoChanged() => RunOnUi(() =>
    {
        Notify(nameof(VideoMode));
        Notify(nameof(LoadedVideo));
        Notify(nameof(VideoFailed));
        Notify(nameof(VideoResolvingCurrent));
        Notify(nameof(VideoOptionAvailable));
        Notify(nameof(VideoStageActive));
        VideoChanged?.Invoke();
    });
}

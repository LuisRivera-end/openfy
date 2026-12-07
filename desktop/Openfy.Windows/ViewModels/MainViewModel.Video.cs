using System.Net.NetworkInformation;
using Openfy.Core;

namespace Openfy.Windows.ViewModels;

public sealed partial class MainViewModel
{
    private const int VideoMissTtlMs = 300_000;
    private const int VideoResolveRetryDelayMs = 1_500;

    internal readonly Dictionary<string, MusicVideoResult> VideoMatches = new(StringComparer.Ordinal);
    internal readonly HashSet<string> FailedVideoIds = new(StringComparer.Ordinal);
    private readonly Dictionary<string, long> videoMisses = new(StringComparer.Ordinal);
    private readonly Dictionary<string, Task<MusicVideoResult?>> videoRequests = new(StringComparer.Ordinal);
    private readonly HashSet<string> videoResolving = new(StringComparer.Ordinal);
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

    /// <summary>Whether additional artist music videos can be loaded via <see cref="ArtistVideosAsync"/>.</summary>
    public bool MoreArtistVideosAvailable => !artistVideosStarted ? artistVideosExpandable : artistVideosCursor != null;

    /// <summary>Raised on the UI thread when VideoMode, LoadedVideo, VideoFailed, or resolving state changes.</summary>
    public event Action? VideoChanged;

    /// <summary>Raised when a video card is tapped so the app opens Big Picture in video mode.</summary>
    public event Action? VideoPlayerRequested;

    private bool IsVideoConnected => Host.Connected && NetworkInterface.GetIsNetworkAvailable();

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
        if (!VideoMode || !IsVideoConnected) return null;
        if (VideoMatch(entry) is not { Kind: "counterpart" } match) return null;
        // Local first: a downloaded copy keeps playing unless the user switched this very song to video.
        if (entry != null && Library.AudioFor(entry) != null && entry.Song?.VideoId != explicitVideoId) return null;
        return match;
    }

    /// <summary>Song the user switched to video; video mode carried to later songs never replaces a download.</summary>
    private string? explicitVideoId;

    /// <summary>Video ID whose audio the engine should play for a YouTube entry.</summary>
    internal string? AudibleVideoId(PlaybackEntry entry) =>
        entry.Source == "youtube" ? VideoCounterpart(entry)?.VideoId ?? entry.Song?.VideoId : null;

    /// <summary>Any usable music video match for the entry while video mode, connection, and matching stream are active.</summary>
    internal MusicVideoResult? VideoShownFor(PlaybackEntry? entry)
    {
        if (!VideoMode || !IsVideoConnected) return null;
        var match = VideoMatch(entry);
        if (match is null) return null;
        if (match.Kind == "counterpart"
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
        explicitVideoId = on && Current?.Entry is { Source: "youtube", Song: { } explicitSong } ? explicitSong.VideoId : null;
        if (VideoMode == on) { if (on && openPlayer) RunOnUi(() => VideoPlayerRequested?.Invoke()); return; }
        var row = Current;
        var entry = row?.Entry;
        string? before = entry is { Source: "youtube", Song: { } currentSong }
            ? (engineKey == row?.Key ? engineAudibleVideoId ?? currentSong.VideoId : AudibleVideoId(entry))
            : null;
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
    public Task<MusicVideoResult?> ResolveVideoAsync(YouTubeSong song)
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
        RunOnUi(() => VideoPlayerRequested?.Invoke());
    }

    /// <summary>Updates video state when the active track changes or reloads and pre-resolves current and next tracks.</summary>
    internal void OnCurrentEntryChanged()
    {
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
        VideoChanged?.Invoke();
    });
}

using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Text.Json;
using Windows.Networking.Connectivity;
using Openfy.Core;
using Openfy.Windows.Audio;
using Openfy.Windows.Services;

namespace Openfy.Windows.ViewModels;

public record SongRow(PlaybackEntry Entry, string Title, string Artist, string Album, double Duration, string? Artwork)
{
    public string[] Genres { get; init; } = [];
    public string Genre => Genres.Length > 0 ? string.Join(", ", Genres) : "Sin género";
    public bool Favorite { get; init; }
    public int Plays { get; init; }
    public long ListenedMs { get; init; }
    public string Minutes => (ListenedMs / 60000d).ToString("N1");
    public long AddedAt { get; init; }
    public string Length => TimeSpan.FromSeconds(Math.Max(0, Duration)).ToString(@"m\:ss");
    public string Key => Entry.Key;
    public override string ToString() => Title + " · " + Artist;
}

/// <summary>An AutoMix/Crossfade mix about to start: <see cref="Outgoing"/> is the song still current when it is raised.</summary>
public sealed record MixStart(long Generation, double DurationSec, SongRow Incoming, TransitionPlan? Plan = null, SongRow? Outgoing = null);

public sealed partial class MainViewModel : INotifyPropertyChanged, IAsyncDisposable
{
    private const int RepeatShuffleRecoveryMatches = 5;
    private const int CurrentLyricsFormat = 4;
    public BackendClient Api { get; private set; } = new();
    public BackendHost Host { get; }
    private ArtworkService? artworkService;
    public ArtworkService Artwork => artworkService ??= new(Host);
    public AudioEngine Engine { get; }
    public AtomicStore Store { get; } = new(StateDirectory());
    public DesktopSettings Settings { get; private set; } = new();
    public Library Library { get; private set; } = new([], []);
    private Dictionary<string, TrackInfo> tracksById = new();
    private Dictionary<string, SavedYouTubeSong> savedById = new();
    private TrackInfo? FindTrack(string? id) => id != null ? tracksById.GetValueOrDefault(id) : null;
    private SavedYouTubeSong? FindSaved(string? id) => id != null ? savedById.GetValueOrDefault(id) : null;
    public bool IsDownloaded(PlaybackEntry entry) => entry.Source == "local" ? FindTrack(entry.TrackId) != null : FindSaved(entry.Song?.VideoId)?.LocalAudio != null;
    private Library? describedLibrary;
    private ListeningStats? describedStatistics;
    private SongRow[]? describedSongs;
    public IReadOnlyList<SongRow> LibrarySongs {
        get {
            if (describedSongs == null || !ReferenceEquals(describedLibrary, Library) || !ReferenceEquals(describedStatistics, Statistics)) {
                describedLibrary = Library; describedStatistics = Statistics;
                describedSongs = BuildLibraryRows(Library.Tracks.ToArray(), Library.SavedSongs.ToArray(), Statistics, default);
            }
            return describedSongs;
        }
    }
    public ObservableCollection<SongRow> Queue { get; } = new BatchedObservableCollection<SongRow>();
    public ObservableCollection<SongRow> Upcoming { get; } = new BatchedObservableCollection<SongRow>();
    /// <summary>Repeat-all preview of the round after this one: the same reshuffled round transport will adopt, or the queue again in order.</summary>
    public ObservableCollection<SongRow> NextRound { get; } = new BatchedObservableCollection<SongRow>();
    public int CurrentIndex => index;
    internal int VideoMissCount => videoMisses.Count;
    public event Action? QueueChanged;
    private void RefreshQueue()
    {
        Replace(Upcoming, Queue.Skip(index + 1));
        Replace(NextRound, repeat != "all" || Queue.Count == 0 ? [] : ShuffleEnabled && Queue.Count > 1 ? NextShuffleRound() : Queue);
        QueueChanged?.Invoke();
    }
    /// <summary>Plays a song of the next round, adopting that round as the queue first.</summary>
    public async Task JumpToNextRoundAsync(string queueId)
    {
        if (repeat != "all") return;
        if (ShuffleEnabled && Queue.Count > 1) Replace(Queue, NextShuffleRound());
        await JumpAsync(Queue.ToList().FindIndex(row => row.Entry.QueueId == queueId));
    }
    public ObservableCollection<SongRow> Songs { get; private set; } = new BatchedObservableCollection<SongRow>();
    public ObservableCollection<YouTubeArtist> Artists { get; } = [];
    public ObservableCollection<YouTubeAlbum> Albums { get; } = [];
    public ObservableCollection<YouTubeAlbum> Singles { get; } = [];
    public ObservableCollection<YouTubeArtist> SimilarArtists { get; } = [];
    private readonly Action<Action> ui;
    private Task? refreshTask;
    private bool refreshPending;
    private readonly List<PlaybackEntry> originalQueue = [];
    private SongRow[]? nextShuffleRound;
    private int index, selectionGeneration, generationSeed, lyricsGeneration;
    private string shuffleMode = "off", repeat = "off", heading = "Tu música, a tu manera.", status = "Iniciando Openfy…", error = "", title = "Tu música, contigo", artist = "Elige una canción para empezar", album = "", cover = "", query = "", page = "home", settingsSection = "";
    private bool busy, initialized, playbackLoading, lastNotifiedBuffering;
    private int playbackLoadingGeneration;
    private long preparedNextGeneration;
    private string? preparedNextKey, preparedNextQueueId;
    private SongRow? preparedNextRow;
    private int preparedNextIndex = -1;
    private bool preparedNextStartsNewRound;
    private SongRow[]? preparedNextRoundSnapshot;
    private TransitionPlan? preparedNextPlan;
    private bool preparingNext, suppressQueueInvalidation;
    private (string Key, string? QueueId, int SelectionGeneration)? failedPreload;
    private double position, duration, volume = .75;
    private LyricsResult? lyrics;
    private string? nextCursor, artistCursor, albumCursor, releaseCursor, singlesCursor, catalogId;
    private string? playlistId;
    private string? localAlbumId, localArtistName;
    private string libraryFilter = "";
    private DateTime lastSave = DateTime.MinValue;
    private string? engineKey;
    private int engineGeneration;
    private bool engineRemote;
    private string? engineAudibleVideoId;
    private string? artworkIdentity;
    private int contentGeneration;
    private CancellationTokenSource? searchCancellation;
    private bool artistSongsStarted;
    private bool albumsStarted, singlesStarted;
    private SearchSnapshot? savedSearch;
    private record SearchSnapshot(string Query, SongRow[] Songs, YouTubeArtist[] Artists, YouTubeAlbum[] Albums, string? Cursor, string? ArtistCursor, string? AlbumCursor, YouTubeVideo[] Videos, string? VideoCursor);
    public SongRow? Current => index >= 0 && index < Queue.Count ? Queue[index] : null;
    public string Heading { get => heading; private set { heading = value; Notify(); } }
    public string Description { get; private set; } = "";
    public string? CatalogArtwork { get; private set; }
    /** Wide artist header image; null when the provider only has a portrait. */
    public string? CatalogBanner { get; private set; }
    public string CatalogSubtitle { get; private set; } = "";
    public string CatalogKind { get; private set; } = "";
    public string LibraryFilter => libraryFilter;
    public bool MoreArtistsAvailable => artistCursor != null;
    public bool MoreSongsAvailable => page == "search" ? nextCursor != null : page == "artist" && (!artistSongsStarted || nextCursor != null);
    public bool MoreAlbumsAvailable => page == "search" ? albumCursor != null : !albumsStarted || releaseCursor != null;
    public bool MoreSinglesAvailable => !singlesStarted || singlesCursor != null;
    public Playlist? CurrentPlaylist => page == "playlist" ? Library.Playlists.Find(list => list.Id == playlistId) : null;
    public string Status { get => status; private set { status = value; Notify(); } }
    public string Error { get => error; private set { error = value; if (value.Length == 0) errorAlert = null; Notify(); } }
    public string Title { get => title; private set { title = value; Notify(); } }
    public string Artist { get => artist; private set { artist = value; Notify(); } }
    public string Album { get => album; private set { album = value; Notify(); } }
    public string Cover { get => cover; private set { cover = value; Notify(); } }
    public string Query { get => query; set { query = value; Notify(); } }
    public string Page => page;
    public string SettingsSection => settingsSection;
    public static string NormalizeSettingsSection(string? section) => section switch
    {
        "personalization" or "library" or "playback" or "equalizer" or "transitions" or "shortcuts" or "android" or "system" or "spotify-import" or "report" or "suggest" => section,
        _ => "",
    };
    private static string SettingsHeading(string section) => NormalizeSettingsSection(section) switch
    {
        "personalization" => I18n.T("settings.personalization.title"),
        "library" => I18n.T("settings.library.title"),
        "playback" => I18n.T("settings.playbackAndAppearance.title"),
        "equalizer" => I18n.T("settings.equalizer.title"),
        "transitions" => I18n.T("settings.hub.transitionsTitle"),
        "shortcuts" => I18n.T("shortcuts.title"),
        "android" => I18n.T("desktop.settings.androidSection"),
        "system" => I18n.T("settings.hub.systemTitle"),
        "spotify-import" => I18n.T("spotifyImport.title"),
        "report" => I18n.T("settings.contact.reportTitle"),
        "suggest" => I18n.T("settings.contact.ideaTitle"),
        _ => I18n.T("settings.title"),
    };
    private string? CurrentLocalId => page == "settings" ? settingsSection : null;
    public bool Busy { get => busy; private set { busy = value; Notify(); } }
    public bool Playing => Engine.Playing;
    public bool Buffering => playbackLoading || (Engine.Playing && Engine.Buffering);
    private void NotifyBuffering()
    {
        bool current = Buffering;
        if (current == lastNotifiedBuffering) return;
        lastNotifiedBuffering = current;
        Notify(nameof(Buffering));
    }
    public string PlayLabel => Playing ? "Pausar" : "Reproducir";
    public string ShuffleMode => shuffleMode;
    public bool ShuffleEnabled => shuffleMode != "off";
    public bool SmartShuffleEnabled => shuffleMode == "smart";
    public string RepeatMode => repeat;
    internal TrackMixAnalysis? TrackAnalysisFor(SongRow? row)
        => row?.Entry.Source == "local" ? FindTrack(row.Entry.TrackId)?.MixAnalysis : null;
    private TransitionTrackInput TransitionInputFor(SongRow row, double duration)
    {
        var track = row.Entry.Source == "local" ? FindTrack(row.Entry.TrackId) : null;
        return new(duration, MixCuesFor(row), track?.AlbumId ?? row.Entry.Song?.AlbumId, track?.Disc, track?.TrackNumber);
    }
    public SongRow? NextAutomatic {
        get {
            if (Immersive.NextIndex(Queue.Count, index, repeat) is not int next) return null;
            var entry = (StartsNewShuffleRound(next) ? NextShuffleRound()[0] : Queue[next]).Entry;
            return entry.Source == "youtube" || FindTrack(entry.TrackId) != null ? Describe(entry) : null;
        }
    }
    public int SelectionGeneration => selectionGeneration;
    public double Position { get => position; private set {
        if (position == value) return;
        // With lyrics on screen this runs 20 times a second; the label only changes once.
        string before = PositionText; position = value; Notify();
        if (PositionText != before) Notify(nameof(PositionText));
    } }
    public bool EnginePositionMatchesSelection => engineKey == Current?.Key && engineGeneration == selectionGeneration;
    /// <summary>Live playback clock for word sweeps and scenes; holds the target position while an asynchronous seek is reopening the engine.</summary>
    public double LivePosition => Engine.Playing && EnginePositionMatchesSelection ? Engine.Position : Position;
    public double Duration { get => duration; private set { if (duration == value) return; duration = value; Notify(); Notify(nameof(DurationText)); } }
    public double Volume { get => volume; set { volume = value; Engine.SetVolume(value); Notify(); } }
    public string PositionText => TimeSpan.FromSeconds(Math.Max(0, Position)).ToString(@"m\:ss");
    public string DurationText => TimeSpan.FromSeconds(Math.Max(0, Duration)).ToString(@"m\:ss");
    public LyricsResult? Lyrics { get => lyrics; private set { lyrics = value; Notify(); } }
    public bool LyricsVisible { get; set; }
    /// <summary>A lyrics request for the current song is in flight (Lyrics is null while loading and after a failure).</summary>
    public bool LyricsPending { get; private set; }
    public bool LyricsLoadFailed { get; private set; }
    private string? pendingLyricsKey;
    private CancellationTokenSource? networkDebounce;
    private bool disposed;
    public bool NeedsLyricsRefresh => Lyrics == null || LyricsLoadFailed || Lyrics.Format != CurrentLyricsFormat
        || (Lyrics.Status == "not_found" && Lyrics.ExpiresAt <= DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
    /// <summary>Set while the mini or widget is visible; with Settings.CompactLyrics they show the sung line.</summary>
    public bool CompactLyricsVisible { get; private set; }
    internal bool MainWindowVisible { get; private set; } = true;
    private bool fullPlayerVisible;
    public bool FullPlayerVisible => fullPlayerVisible;
    public event Action<bool>? FullPlayerChanged;
    private bool AnyWindowVisible => MainWindowVisible || fullPlayerVisible || CompactLyricsVisible;
    public bool WantsLyrics => (MainWindowVisible || fullPlayerVisible) && (LyricsVisible || VideoMode && VideoCaptions)
        || CompactLyricsVisible && Settings.CompactLyrics;
    internal void SetPlaybackWindows(bool main, bool full, bool compact)
    {
        if (main == MainWindowVisible && full == fullPlayerVisible && compact == CompactLyricsVisible) return;
        bool hadLyrics = WantsLyrics, wasVisible = AnyWindowVisible, restored = main && !MainWindowVisible;
        MainWindowVisible = main;
        Notify(nameof(MainWindowVisible));
        if (fullPlayerVisible != full)
        {
            fullPlayerVisible = full;
            FullPlayerChanged?.Invoke(full);
        }
        CompactLyricsVisible = compact;
        if (restored) RefreshPendingTelemetry(restored: true);
        if (!hadLyrics && WantsLyrics && NeedsLyricsRefresh) _ = RunAsync(() => LoadLyricsAsync());
        if (!wasVisible && AnyWindowVisible) { Notify(nameof(Position)); Notify(nameof(PositionText)); }
    }
    public string[] Palette { get; private set; } = ["#28483e", "#18212e", "#111113"];
    /// <summary>64×64 BGRA cover for the ambient shader; null falls back to <see cref="Palette"/>.</summary>
    public byte[]? AmbientPixels { get; private set; }
    /// <summary>True between a track change and its artwork arriving; renderers keep the previous cover meanwhile.</summary>
    public bool ArtworkPending { get; private set; }
    public Func<string[]> RenderDiagnostics { get; set; } = () => [];
    public event PropertyChangedEventHandler? PropertyChanged;
    public event Action? ContentChanged;
    public event Action? SearchLeaving;
    public event Action? ArtworkChanged;
    /// <summary>Raised when an engine crossfade starts, before the incoming song is promoted (Big Picture two-cover mix).</summary>
    public event Action<MixStart>? MixStarting;
    /// <summary>True when the next song arrives through a crossfade/AutoMix instead of a cut.
    /// Video mode keeps clean cuts for YouTube clips; repeat-one never advances.</summary>
    public bool MixesTransitions => !SuppressSleepTransitions && AudioEffects.TransitionMode != "off" && RepeatMode != "one"
        && !(VideoMode && Current?.Entry.Source == "youtube");
    public event Action? LyricsChanged;
    public event Action? SettingsChanged;
    public void NotifySettingsChanged() => SettingsChanged?.Invoke();
    public MainViewModel(Action<Action> dispatch)
    {
        Queue.CollectionChanged += (_, change) => {
            // Refreshing a row's description keeps the round (and its preview) as it is; any other change reshuffles it.
            if (change.Action == System.Collections.Specialized.NotifyCollectionChangedAction.Replace && nextShuffleRound != null
                && change.OldItems is [SongRow before] && change.NewItems is [SongRow after] && before.Entry.QueueId == after.Entry.QueueId
                && Array.FindIndex(nextShuffleRound, row => row.Entry.QueueId == after.Entry.QueueId) is var slot and >= 0)
                nextShuffleRound[slot] = after;
            else nextShuffleRound = null;
            queueRevision++;
            if (!suppressQueueInvalidation) {
                failedPreload = null;
                InvalidatePreparedNext();
            }
        };
        ui = dispatch; Host = new(Api); Engine = new(Api); Listening = new(Api, Store); playbackStore = new(Store); InitializeRecap();
        NetworkInformation.NetworkStatusChanged += OnNetworkStatusChanged;
        InternetAvailable = HasInternetAccess();
        Host.Status += value => ui(() => Status = value);
        Host.Event += (type, payload) => {
            if (type == "tracksChanged") ui(() => {
                if (refreshTask is { IsCompleted: false }) refreshPending = true;
                foreach (var track in payload.GetProperty("tracks").Deserialize<TrackInfo[]>(Contracts.Json) ?? []) {
                    int at = Library.Tracks.FindIndex(old => old.Id == track.Id);
                    if (at < 0) Library.Tracks.Insert(0, track); else Library.Tracks[at] = track;
                    tracksById[track.Id] = track;
                }
                Library = Library with { };
                describedSongs = null;
                if (IsLocalPage && !ContentLoading && (page != "settings" || settingsSection is "" or "library")) ShowLocal(page, CurrentLocalId);
                Notify(nameof(Library));
                if (!Engine.IsTransitionActive) { failedPreload = null; _ = MaybePrepareNextAsync(); }
            });
            if (type == "libraryChanged") ui(() => _ = RunAsync(RefreshAsync, background: true));
            if (type == "lyricsChanged") ui(() => { if (WantsLyrics && Current?.Key == payload.GetProperty("key").GetString()) _ = RunAsync(() => LoadLyricsAsync(), background: true); });
            if (type == "telemetryChanged") ui(QueueTelemetryRefresh);
            if (type == "importProgress") ui(() => Status = "Importando: " + payload.GetProperty("filename").GetString());
            if (type == "conversionProgress") ui(() => Status = "Preparando audio para iPhone: " + payload.GetProperty("progress").GetInt32() + "%");
            if (type == "downloadProgress") ui(() => OnDownloadProgress(payload));
        };
        Host.Reconnected += () => ui(() => { failedPreload = null; RefreshCurrentVideoResolution(); if (initialized) _ = RunAsync(async () => { await RefreshAsync(); await ActivityAsync(); await Listening.FlushAsync(); QueueTelemetryRefresh(); if (WantsLyrics && NeedsLyricsRefresh) await LoadLyricsAsync(); }); });
        Engine.PresenceChanged += snapshot => ui(() => OnAudioPresence(snapshot));
        Engine.Changed += () => ui(() => { SampleListening(); if (!Engine.Playing) _ = Listening.CheckpointAsync(); Notify(nameof(Playing)); Notify(nameof(PlayLabel)); NotifyBuffering(); _ = ActivityAsync(); _ = MaybePrepareNextAsync(); });
        Engine.TransitionStarted += gen => ui(() => OnTransitionStarted(gen));
        Engine.TransitionCompleted += gen => ui(() => OnTransitionCompleted(gen));
    }
    public bool InternetAvailable { get; private set; }
    private static bool HasInternetAccess()
    {
        if (Environment.GetCommandLineArgs().Contains("--offline-test")) return false;
        try {
            return NetworkInformation.GetInternetConnectionProfile()?.GetNetworkConnectivityLevel()
                == NetworkConnectivityLevel.InternetAccess;
        }
        catch (Exception error) { SessionLog.Write("network.profile", "failed", error: error); return false; }
    }
    private void OnNetworkStatusChanged(object sender)
    {
        ui(() => {
            if (disposed) return;
            RefreshVideoAccess();
            RefreshStreamAnalysis();
            bool available = HasInternetAccess();
            if (available == InternetAvailable) return;
            InternetAvailable = available;
            RefreshRecoveryNotice();
            Notify(nameof(InternetAvailable));
            NotifyVideoChanged();
            if (page == "home") ContentChanged?.Invoke();
            networkDebounce?.Cancel();
            networkDebounce?.Dispose();
            networkDebounce = null;
            if (!available || !initialized) return;
            var cts = networkDebounce = new CancellationTokenSource();
            _ = HandleNetworkAvailableAsync(cts.Token);
        });
    }
    private async Task HandleNetworkAvailableAsync(CancellationToken token)
    {
        try { await Task.Delay(1500, token); } catch (OperationCanceledException) { return; }
        if (disposed || token.IsCancellationRequested || !Host.Connected) return;
        RefreshCurrentVideoResolution();
        _ = LoadRecommendationsAsync();
        await RunAsync(async () => {
            try { await Api.SendAsync<JsonElement>("api/lyrics/backfill", HttpMethod.Post, cancellation: token); } catch { }
            if (WantsLyrics && NeedsLyricsRefresh && (!LyricsPending || LyricsLoadFailed)) await LoadLyricsAsync();
        });
    }
    private readonly Dictionary<string, Task> startupStages = new();
    private async Task StartupStageAsync(string name, Func<Task> action, CancellationToken cancellation)
    {
        cancellation.ThrowIfCancellationRequested();
        if (startupStages.TryGetValue(name, out var previous) && (previous.IsCanceled || previous.IsFaulted)) startupStages.Remove(name);
        if (!startupStages.TryGetValue(name, out var task)) startupStages[name] = task = action();
        try { await task.WaitAsync(cancellation); }
        catch { if (task.IsCompleted) startupStages.Remove(name); throw; }
        cancellation.ThrowIfCancellationRequested();
    }
    public async Task InitializeAsync(CancellationToken cancellation = default)
    {
        await PrepareStartupSettingsAsync(cancellation);
        await Task.WhenAll(Host.StartAsync(cancellation), StartupStageAsync("listening", Listening.InitializeAsync, cancellation));
        await StartupStageAsync("library", () => RefreshAsync(cancellation), cancellation);
        await StartupStageAsync("playback", async () => {
            var saved = await Store.ReadAsync<JsonElement>("playback", cancellation);
            if (saved.ValueKind != JsonValueKind.Object) return;
            if (saved.TryGetProperty("version", out _)) await RestoreAsync(await playbackStore.ReadAsync(saved, cancellation));
            else await RestoreSnapshotAsync(saved);
        }, cancellation);
        initialized = true;
        SessionLog.Write("startup.network", InternetAvailable ? "online" : "offline");
    }
    public Task PrepareStartupSettingsAsync(CancellationToken cancellation) => StartupStageAsync("settings", async () => { Settings = await Store.ReadAsync<DesktopSettings>("settings", cancellation) ?? new(); Engine.SetEffects(Settings.AudioEffects); RefreshVideoAccess(); }, cancellation);
    public async Task PrepareStartupContentAsync(CancellationToken cancellation)
    {
        var statistics = await Store.ReadAsync<ListeningStats>("listening-stats", cancellation);
        Statistics = statistics ?? Statistics;
        var recent = await Store.ReadAsync<RecentListening>("listening-recent-v2", cancellation);
        RecentListening = recent ?? RecentListening;
        await LoadRecapSeenAsync(cancellation);
        RecentSearches = Core.RecentSearches.Restore(await Store.ReadAsync<string[]>(RecentSearchesFile, cancellation) ?? []);
        var cachedPeriods = await Store.ReadAsync<RecapPeriods>(RecapPeriodsCacheFile, cancellation);
        if (cachedPeriods?.Periods != null)
        {
            RecapPeriods = cachedPeriods.Periods;
            var cachedEligible = cachedPeriods.Periods.FirstOrDefault(p => RecapRules.IsHomePeriodEligible(p, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()));
            HomeRecapPeriod = cachedEligible;
            if (cachedEligible != null)
                HomeRecapSummary = await Store.ReadAsync<RecapSummary>("recap-" + cachedEligible.Id, cancellation);
        }
        var discovery = await Store.ReadAsync<Recommendations>("listening-discovery-v2", cancellation);
        if (discovery?.AlgorithmVersion == Openfy.Core.Recommendations.CurrentAlgorithm) Recommendations = discovery;
        if (IsLocalPage) ShowLocal(page, CurrentLocalId);
        // Only local caches participate in the window handoff. Observe refreshes
        // independently so a slow provider cannot keep the splash on screen.
        _ = RefreshStartupContentAsync(cancellation);
    }
    private async Task RefreshStartupContentAsync(CancellationToken cancellation)
    {
        try {
            await Task.WhenAll(RefreshListeningAsync(cancellation), LoadRecommendationsAsync(cancellation: cancellation));
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
        catch (Exception error) { SessionLog.Write("startup.content", "failed", error: error); }
    }
    private int operations;
    public int Operations => Volatile.Read(ref operations);
    public string ActivityId => ClientId;
    public DesktopUpdates? Updates { get; set; }
    /// <param name="background">Not started by the user: it leaves the alert on screen alone unless it fails.</param>
    public async Task RunAsync(Func<Task> action, bool background = false)
    {
        Interlocked.Increment(ref operations);
        try { if (!background) Error = ""; await action(); }
        catch (Exception failure) { SessionLog.Write("app.operation", "failed", error: failure); ShowFailure(failure, () => RunAsync(action)); }
        finally { Interlocked.Decrement(ref operations); }
    }
    public Task RefreshAsync() => RefreshAsync(CancellationToken.None);
    private Task RefreshAsync(CancellationToken cancellation)
    {
        if (refreshTask is { IsCompleted: false }) { refreshPending = true; return refreshTask; }
        return refreshTask = RefreshCoreAsync(cancellation);
    }
    private async Task RefreshCoreAsync(CancellationToken cancellation)
    {
        do
        {
            refreshPending = false;
            await RefreshSnapshotsAsync(cancellation);
            if (engineRemote && Current is { } current && engineKey == current.Key
                && current.Entry.Song is { } currentSong && engineAudibleVideoId == currentSong.VideoId
                && VideoCounterpart(current.Entry) == null
                && Library.AudioFor(current.Entry) != null) {
                SampleListening(); await Listening.CheckpointAsync();
                await LoadCurrentAsync(Playing, Engine.AudiblePosition, true);
            }
            if (IsLocalPage && !ContentLoading && (page != "settings" || settingsSection is "" or "library")) ShowLocal(page, CurrentLocalId);
            else if (page == "album") ContentChanged?.Invoke();
            Notify(nameof(Library));
        } while (refreshPending);
    }
    public async Task RetryBackendAsync() { if (!initialized) await InitializeAsync(); else { await Host.StartAsync(); await RefreshAsync(); await ActivityAsync(); } }
    public SongRow Describe(PlaybackEntry entry)
    {
        if (entry.Source == "youtube") { var song = entry.Song!; var saved = FindSaved(song.VideoId); var audio = saved?.LocalAudio; return DecorateSong(new(entry, song.Title, string.Join(", ", song.Artists), song.Album ?? saved?.Song.Album ?? "YouTube Music", audio?.Duration ?? song.Duration ?? 0, audio != null ? audio.Artwork : song.Artwork)); }
        var track = FindTrack(entry.TrackId);
        return DecorateSong(track == null ? new(entry, "Archivo no disponible", "", "", 0, null) : new(entry, track.Title, track.Artist, track.Album, track.Duration, track.Artwork));
    }
    public void ShowLocal(string target, string? id = null)
    {
        ContentLoading = false; PageLoadError = "";
        SearchSongsLoading = SearchArtistsLoading = SearchAlbumsLoading = false;
        SaveSearch();
        // Filtering and library refreshes keep the same album presentation in flight.
        if (page != "localalbum" || target != "localalbum" || LocalNavigationKey(target, id) != filterViewKey)
        {
            EndAlbumPresentation();
            contentGeneration++; searchCancellation?.Cancel(); CancelSearchLoads();
        }
        ShowLocalCore(target, id);
    }
    private void ShowLocalCore(string target, string? id)
    {
        string key = LocalNavigationKey(target, id);
        bool sameAlbum = target == "localalbum" && page == target && key == filterViewKey && albumPresentationCancellation != null;
        Description = sameAlbum ? CatalogAlbumDescription?.Text ?? "" : "";
        if (filterViewKey != key) {
            filterViewKey = key;
            var previousFilters = Settings.LibraryFilters.GetValueOrDefault(key);
            Filters = previousFilters ?? new();
            if (target is "library" or "favorites" or "playlist" or "localalbum" or "localartist" or "localSearch") Filters = Filters.ForCollection();
            Settings.LibraryFilters[key] = Filters; libraryFilter = Filters.Query;
            if (previousFilters != null && previousFilters != Filters) _ = PersistAsync();
        }
        page = target;
        if (target == "playlist" && id != null) playlistId = id;
        settingsSection = target == "settings" ? NormalizeSettingsSection(id) : "";
        Busy = false; Artists.Clear(); Albums.Clear(); Singles.Clear(); nextCursor = artistCursor = null;
        IEnumerable<TrackInfo> tracks = Library.Tracks;
        Heading = target switch { "home" => "Tu música, a tu manera.", "downloads" => "Descargas", "settings" => SettingsHeading(settingsSection), "favorites" => "Tus favoritas", "localSearch" => "Encuentra tu próxima canción", "playlist" => Library.Playlists.Find(item => item.Id == playlistId)?.Name ?? "Playlist", "localalbum" => Library.Tracks.Find(track => track.AlbumId == localAlbumId)?.Album ?? Library.SavedSongs.FirstOrDefault(saved => SavedAlbumKey(saved.Song) == localAlbumId)?.Song.Album ?? "Álbum no disponible", "localartist" => localArtistName ?? "Artista no disponible", _ => "Tu biblioteca" };
        if (target == "favorites") tracks = tracks.Where(track => track.Favorite);
        if (target == "localalbum") tracks = tracks.Where(track => track.AlbumId == localAlbumId).OrderBy(track => track.Disc).ThenBy(track => track.TrackNumber);
        if (target == "localartist") tracks = tracks.Where(track => track.Artist == localArtistName);
        IEnumerable<SongRow> rows = target switch {
            "home" or "downloads" or "settings" => [],
            "favorites" => LibrarySongs.Where(row => row.Favorite),
            "localSearch" when !InternetAvailable => LibrarySongs.Where(row => IsDownloaded(row.Entry)),
            "library" or "localSearch" => LibrarySongs,
            _ => tracks.Select(track => Describe(new("local", track.Id)))
        };
        if (target is "localalbum" or "localartist")
            rows = rows.Concat(Library.SavedSongs.Where(saved => (target != "favorites" || saved.Favorite) && (target != "localartist" || string.Join(", ", saved.Song.Artists) == localArtistName) && (target != "localalbum" || SavedAlbumKey(saved.Song) == localAlbumId)).Select(saved => Describe(new("youtube", Song: saved.Song))));
        if (target == "playlist") rows = (CurrentPlaylist?.TrackIds ?? []).Select(IndexedEntry).OfType<PlaybackEntry>().Select(Describe);
        if (target == "localalbum" && OfflineCollections.FirstOrDefault(item => "youtube:" + item.Id == localAlbumId) is { } cachedAlbum) rows = cachedAlbum.Entries.Select(Describe);
        var collection = rows.ToArray();
        UnfilteredSongs = collection;
        CatalogArtwork = target == "favorites" ? null : collection.FirstOrDefault(track => track.Artwork != null)?.Artwork;
        CatalogSubtitle = "";
        CatalogKind = target switch { "favorites" => "Hecha por ti", "playlist" => "Playlist personal", "localartist" => "Artista en tu biblioteca", _ => "" };
        if (target == "localalbum")
        {
            var first = tracks.FirstOrDefault();
            var saved = collection.FirstOrDefault()?.Entry.Song;
            var verified = saved?.AlbumId is { } albumId ? CachedPage(albumPages, albumId) : null;
            CatalogAlbumArtists = first != null
                ? [new(null, string.IsNullOrWhiteSpace(first.AlbumArtist) ? first.Artist : first.AlbumArtist)]
                : verified?.Artists is { Length: > 0 } credits ? credits : AlbumTrackArtists(saved);
            var years = tracks.Select(track => track.Year).Where(year => year is > 0).Distinct().Take(2).ToArray();
            CatalogAlbumYear = first != null ? years.Length == 1 ? years[0] : null : verified?.Year;
            CatalogSubtitle = string.Join(", ", CatalogAlbumArtists.Select(artist => artist.Name));
            if (!sameAlbum)
            {
                var request = first != null ? new AlbumPresentationRequest("local", TrackId: first.Id)
                    : YouTubeAlbumPresentation(saved?.AlbumId, CatalogAlbumArtists.Select(artist => artist.Name), Heading);
                BeginAlbumPresentation(key, request, verified?.Description);
                Description = CatalogAlbumDescription?.Text ?? "";
            }
        }
        string filter = target == "localSearch" ? Query : libraryFilter;
        rows = ApplyFilters(collection, Filters with { Query = filter });
        // Hidden pages keep the last collection's containers and rows ready for
        // returning to it; Home renders its own shelves from LibrarySongs.
        if (target is not ("home" or "downloads" or "settings")) { UseLocalSongs(key); Replace(Songs, rows); }
        Notify(nameof(Page)); Notify(nameof(SettingsSection)); Notify(nameof(Route)); Notify(nameof(LibraryFilter));
        ContentChanged?.Invoke();
    }
    private bool IsLocalPage => page is "home" or "settings" or "downloads" or "library" or "favorites" or "playlist" or "localSearch" or "localalbum" or "localartist";
    public void ShowLocalAlbum(string id) { if (localAlbumId != id) libraryFilter = ""; localAlbumId = id; ShowLocal("localalbum"); }
    public void ShowLocalArtist(string name) { if (localArtistName != name) libraryFilter = ""; localArtistName = name; ShowLocal("localartist"); }
    public void FilterLibrary(string value) { libraryFilter = value; Filters.Query = value; if (IsLocalPage) ShowLocal(page, CurrentLocalId); _ = PersistAsync(); }
    public async Task ArtistAsync(string id)
    {
        SaveSearch();
        var cached = CachedPage(artistPages, id); catalogId = id;
        var cancellation = BeginContentNavigation("artist", cached == null); int own = contentGeneration;
        UseRemoteSongs(); Songs.Clear(); Artists.Clear(); Albums.Clear(); Singles.Clear();
        try
        {
            var profile = cached ?? await Api.GetAsync<ArtistProfile>("api/music/artists/" + Uri.EscapeDataString(id), cancellation);
            if (own != contentGeneration) return;
            if (cached == null) RememberPage(artistPages, id, profile);
            page = "artist"; catalogId = id; artistSongsStarted = albumsStarted = singlesStarted = false;
            nextCursor = releaseCursor = singlesCursor = null;
            Heading = profile.Name; Description = profile.Description ?? ""; CatalogArtwork = profile.Artwork; CatalogBanner = profile.Banner; CatalogSubtitle = "YouTube Music"; CatalogKind = "Artista"; Artists.Clear();
            Replace(SimilarArtists, profile.Similar ?? []);
            Replace(Songs, profile.TopSongs.Select(song => Describe(new("youtube", Song: song))));
            Replace(Albums, profile.Albums); Replace(Singles, profile.Singles);
            ResetArtistVideos(profile);
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
        catch (Exception failure) { if (own == contentGeneration) PageLoadError = I18n.T(Alerts.ReasonKey(Alerts.From(failure))); }
        finally { FinishContentNavigation(own); }
    }
    public async Task ArtistSongsAsync(bool reset = false)
    {
        if (catalogId == null) return;
        int own = contentGeneration;
        var result = await Api.GetAsync<SongPage>($"api/music/artists/{Uri.EscapeDataString(catalogId)}/songs" + (!reset && nextCursor != null ? "?cursor=" + Uri.EscapeDataString(nextCursor) : ""));
        if (own != contentGeneration || page != "artist") return;
        if (reset || !artistSongsStarted) Songs.Clear();
        artistSongsStarted = true;
        Replace(Songs, Songs.Concat(result.Songs.Select(song => Describe(new("youtube", Song: song)))).DistinctBy(row => row.Key));
        nextCursor = result.NextCursor; ContentChanged?.Invoke();
    }
    public async Task ReleasesAsync(bool singles = false)
    {
        if (catalogId == null) return;
        if (singles ? !MoreSinglesAvailable : !MoreAlbumsAvailable) return;
        int own = contentGeneration;
        var cursor = singles ? singlesCursor : releaseCursor;
        var result = await Api.GetAsync<ReleasePage>($"api/music/artists/{Uri.EscapeDataString(catalogId)}/releases?kind={(singles ? "singles" : "albums")}" + (cursor != null ? "&cursor=" + Uri.EscapeDataString(cursor) : ""));
        if (own != contentGeneration || page != "artist") return;
        var collection = singles ? Singles : Albums;
        if (cursor == null) collection.Clear();
        foreach (var item in result.Albums) if (!collection.Any(old => old.Id == item.Id)) collection.Add(item);
        if (singles) singlesCursor = result.NextCursor; else releaseCursor = result.NextCursor;
        if (singles) singlesStarted = true; else albumsStarted = true;
        ContentChanged?.Invoke();
    }
    public async Task AlbumAsync(string id)
    {
        SaveSearch();
        var offline = OfflineCollections.FirstOrDefault(target => target.Kind == "album" && target.Id == id);
        var remembered = CachedPage(albumPages, id); catalogId = id;
        var cancellation = BeginContentNavigation("album", offline == null && remembered == null); int own = contentGeneration;
        UseRemoteSongs(); Songs.Clear(); Artists.Clear(); Albums.Clear(); Singles.Clear();
        try
        {
            var album = offline != null ? new AlbumDetail(id, offline.Title, remembered?.Artists ?? [], offline.Artwork, remembered?.Year,
                offline.Entries.Where(entry => entry.Song != null).Select(entry => entry.Song!).ToArray(), remembered?.Description)
                : remembered ?? await FetchAlbumAsync(id, cancellation);
            if (own != contentGeneration) return;
            catalogAlbum = album;
            page = "album"; catalogId = id; Heading = album.Title; CatalogArtwork = album.Artwork; CatalogKind = ""; nextCursor = null;
            CatalogAlbumArtists = album.Artists.Length > 0 ? album.Artists : AlbumTrackArtists(album.Songs.FirstOrDefault());
            CatalogAlbumYear = album.Year;
            CatalogSubtitle = string.Join(", ", CatalogAlbumArtists.Select(artist => artist.Name));
            UnfilteredSongs = album.Songs.Select(song => Describe(new("youtube", Song: song))).ToArray();
            Replace(Songs, UnfilteredSongs);
            BeginAlbumPresentation("album:" + id, YouTubeAlbumPresentation(id, CatalogAlbumArtists.Select(artist => artist.Name), album.Title), album.Description);
            Description = CatalogAlbumDescription?.Text ?? "";
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
        catch (Exception failure) { if (own == contentGeneration) PageLoadError = I18n.T(Alerts.ReasonKey(Alerts.From(failure))); }
        finally { FinishContentNavigation(own); }
    }
    private AlbumDetail? catalogAlbum;
    /// <summary>A saved album opens with its stored tracks when YouTube Music cannot answer.</summary>
    private async Task<AlbumDetail> FetchAlbumAsync(string id, CancellationToken cancellation)
    {
        var saved = Library.SavedAlbums?.Find(album => album.Id == id);
        var stored = saved == null ? null : new AlbumDetail(saved.Id, saved.Title, saved.Artists, saved.Artwork, saved.Year, saved.Songs);
        if (stored != null && !InternetAvailable) return stored;
        try
        {
            var album = await Api.GetAsync<AlbumDetail>("api/music/albums/" + Uri.EscapeDataString(id), cancellation);
            RememberPage(albumPages, id, album);
            return album;
        }
        catch (Exception) when (stored != null && !cancellation.IsCancellationRequested) { return stored; }
    }
    public bool CanSaveAlbum => page == "album" && catalogAlbum?.Id == catalogId && (AlbumSaved || catalogAlbum?.Songs.Length > 0);
    public bool AlbumSaved => page == "album" && Library.SavedAlbums?.Exists(album => album.Id == catalogId) == true;
    /// <summary>Keeps the whole album in the library; it neither downloads audio nor adds loose songs.</summary>
    public async Task ToggleSavedAlbumAsync()
    {
        if (!CanSaveAlbum || catalogAlbum is not { } album) return;
        string path = "api/music/saved-albums/" + Uri.EscapeDataString(album.Id);
        if (AlbumSaved) await Api.SendAsync<JsonElement>(path, HttpMethod.Delete);
        else await Api.SendAsync<SavedAlbum>(path, HttpMethod.Put, new { album.Title, album.Artists, album.Artwork, album.Year, album.Songs });
        await RefreshAsync(); ContentChanged?.Invoke();
    }
    /// <summary>Saved albums with at least one song that passes the filters of the open library view.</summary>
    public SavedAlbum[] VisibleSavedAlbums()
    {
        var filters = Filters with { Query = libraryFilter, Sort = "default" };
        return SavedAlbums.NewestFirst(Library.SavedAlbums ?? []).Where(album => ApplyFilters(album.Songs.Select(song => Describe(new("youtube", Song: song))), filters).Any()).ToArray();
    }
    public async Task MoreAsync() { if (page == "search" && nextCursor != null) await SearchAsync(true); else if (page == "artist" && (!artistSongsStarted || nextCursor != null)) await ArtistSongsAsync(); }
    private void SaveSearch() { if (page == "search" && Songs.Count + Artists.Count + Albums.Count + Videos.Count > 0) { SearchLeaving?.Invoke(); savedSearch = new(Query, Songs.ToArray(), Artists.ToArray(), Albums.ToArray(), nextCursor, artistCursor, albumCursor, Videos.ToArray(), videoCursor); } }
    public bool RestoreSearch()
    {
        if (savedSearch == null) return false;
        EndAlbumPresentation();
        UseRemoteSongs();
        ContentLoading = false; PageLoadError = ""; SearchSongsLoading = SearchArtistsLoading = SearchAlbumsLoading = false;
        contentGeneration++; searchCancellation?.Cancel(); searchCancellation?.Dispose(); searchCancellation = new(); CancelSearchLoads(); Busy = false; page = "search"; Heading = "Buscar música"; Description = ""; CatalogArtwork = null; CatalogSubtitle = ""; CatalogKind = ""; Query = savedSearch.Query;
        Replace(Songs, savedSearch.Songs); Replace(Artists, savedSearch.Artists); Replace(Albums, savedSearch.Albums); Replace(Videos, savedSearch.Videos); videoCursor = savedSearch.VideoCursor; SearchVideosLoading = false; Singles.Clear(); SimilarArtists.Clear(); nextCursor = savedSearch.Cursor; artistCursor = savedSearch.ArtistCursor; albumCursor = savedSearch.AlbumCursor; ContentChanged?.Invoke(); return true;
    }
    public void EmptySearch()
    {
        EndAlbumPresentation();
        ResetSearchLoads();
        UseRemoteSongs();
        ContentLoading = false; PageLoadError = ""; SearchSongsLoading = SearchArtistsLoading = SearchAlbumsLoading = false;
        contentGeneration++; searchCancellation?.Cancel(); searchCancellation?.Dispose(); searchCancellation = null; Busy = false; page = "search"; Heading = "Encuentra tu próxima canción"; Description = ""; CatalogArtwork = null; CatalogSubtitle = ""; CatalogKind = "";
        Songs.Clear(); Artists.Clear(); Albums.Clear(); Singles.Clear(); SimilarArtists.Clear(); nextCursor = artistCursor = albumCursor = null; ContentChanged?.Invoke();
    }
    public ListeningContext? PageContext => page switch {
        "favorites" => new("favorites"),
        "playlist" when playlistId != null => new("playlist", playlistId),
        "localalbum" when localAlbumId != null => new("album", localAlbumId, Heading, CatalogSubtitle, CatalogArtwork),
        "localartist" when localArtistName != null => new("artist", localArtistName, Heading, "Artista", CatalogArtwork),
        "album" when catalogId != null => new("album", "youtube:" + catalogId, Heading, CatalogSubtitle, CatalogArtwork),
        "artist" when catalogId != null => new("artist", "youtube:" + catalogId, Heading, "Artista", CatalogArtwork),
        _ => null,
    };
    public ListeningContext? ItemContext => page is "search" or "localSearch" or "artist" ? new("song") : PageContext;
    public Task PlayAsync(SongRow song, IEnumerable<SongRow>? collection = null, ListeningContext? context = null)
    {
        var rows = (collection ?? [song]).ToArray();
        return StartCollectionAsync(rows, Math.Max(0, Array.IndexOf(rows, song)), false, context);
    }
    public Task PlayOrToggleAsync(SongRow song, IEnumerable<SongRow>? collection = null, ListeningContext? context = null) =>
        !VideoMode && Current?.Key == song.Key ? ToggleAsync() : PlayAsync(song, collection, context);
    public Task PlayCollectionAsync(IEnumerable<SongRow> collection, bool shuffled = false, ListeningContext? context = null) => StartCollectionAsync(collection.ToArray(), 0, shuffled, context);
    private async Task StartCollectionAsync(SongRow[] rows, int start, bool shuffled, ListeningContext? context, bool asVideos = false)
    {
        if (rows.Length == 0) return;
        ManualControl();
        if (VideoMode && !asVideos)
        {
            VideoMode = false;
            LoadedVideo = null;
            NotifyVideoChanged();
        }
        Engine.CancelTransition();
        failedPreload = null;
        InvalidatePreparedNext();
        SampleListening(); await Listening.CheckpointAsync();
        Engine.Pause();
        recovery.NewQueue();
        index = start;
        Replace(Queue, rows.Select(row => row with { Entry = row.Entry with { QueueId = Guid.NewGuid().ToString(), Context = context } }));
        originalQueue.Clear(); originalQueue.AddRange(Queue.Select(item => item.Entry));
        shuffleMode = shuffled ? (shuffleMode == "smart" ? "smart" : "shuffle") : "off";
        if (shuffled)
            Replace(Queue, shuffleMode == "smart"
                ? CollectionQueue.SmartMix(Queue.ToArray(), TrackAnalysisFor)
                : CollectionQueue.Mix(Queue));
        Notify(nameof(ShuffleMode)); Notify(nameof(ShuffleEnabled)); Notify(nameof(SmartShuffleEnabled)); Notify(nameof(NextAutomatic));
        Listening.Select(Current!.Entry);
        var loading = LoadCurrentAsync(true, 0, openingVideo: asVideos);
        if (asVideos) RunOnUi(() => VideoPlayerRequested?.Invoke());
        await loading;
    }
    public void Enqueue(SongRow song) => Enqueue(song, ItemContext);
    private readonly HashSet<string> manualQueueIds = [];
    public void Enqueue(SongRow song, ListeningContext? context) => EnqueueAll([song], context);
    public async Task JumpAsync(int value) { if (value < 0 || value >= Queue.Count) return; ManualControl(); Engine.CancelTransition(); failedPreload = null; InvalidatePreparedNext(); SampleListening(); await Listening.CheckpointAsync(); index = value; Listening.Select(Current!.Entry); await LoadCurrentAsync(true, 0); }
    public void RemoveQueue(int value) { if (value < 0 || value >= Queue.Count || value == index) return; failedPreload = null; InvalidatePreparedNext(); if (value == index) return; originalQueue.RemoveAll(entry => entry.QueueId == Queue[value].Entry.QueueId); Queue.RemoveAt(value); if (value < index) index--; RefreshQueue(); _ = PersistAsync(); }
    public async Task ToggleAsync()
    {
        if (Current == null) return;
        ManualControl();
        if (playbackLoading)
        {
            selectionGeneration = ++generationSeed;
            Engine.InvalidateSelection(selectionGeneration);
            if (RecoveryNotice != null) ClearRecovery();
            playbackLoading = false;
            playbackLoadingGeneration = selectionGeneration;
            Engine.Pause();
            NotifyBuffering();
            await PersistAsync();
            return;
        }
        if (Engine.Duration == 0 || engineKey != Current.Key || engineGeneration != selectionGeneration || !Engine.Playing && error.Length > 0 || Engine.CapturePresence().State == PlaybackPresenceState.Ended) await LoadCurrentAsync(true, Engine.CapturePresence().State == PlaybackPresenceState.Ended ? 0 : Position);
        else { presenceStarted = true; Engine.Toggle(); }
        await PersistAsync();
    }
    private async Task<bool> LoadCurrentAsync(bool autoplay, double restore, bool prepare = false, bool openingVideo = false)
    {
        failedPreload = null;
        Engine.CancelTransition();
        InvalidatePreparedNext();
        Listening.Reset(restore);
        var row = Current; if (row == null) return false;
        // A download may have completed since the queue was created.
        row = Describe(row.Entry);
        suppressQueueInvalidation = true;
        try { Queue[index] = row; }
        finally { suppressQueueInvalidation = false; }
        int own = selectionGeneration = ++generationSeed;
        playbackLoading = autoplay;
        playbackLoadingGeneration = own;
        NotifyBuffering();
        BeginDiscordSelection(row, own, autoplay);
        try {
        bool sameLyricsTrack = (Lyrics != null && Lyrics.Key == row.Key) || (LyricsPending && pendingLyricsKey == row.Key);
        if (!sameLyricsTrack) lyricsGeneration++;
        if (!retryingStream) ClearRecovery();
        Title = row.Title; Artist = row.Artist; Album = row.Album; Duration = row.Duration; Position = restore;
        if (artworkIdentity != row.Artwork) { artworkIdentity = row.Artwork; Cover = ""; Palette = ["#28483e", "#18212e", "#111113"]; AmbientPixels = null; ArtworkPending = row.Artwork != null; ArtworkChanged?.Invoke(); }
        if (!sameLyricsTrack)
        {
            LyricsLoadFailed = false; pendingLyricsKey = null;
            Lyrics = null; LyricsPending = WantsLyrics; LyricsChanged?.Invoke();
        }
        Engine.VideoStart = autoplay && VideoMode && VideoStreams && (openingVideo || VideoWindowVisible)
            && VideoMatch(row.Entry)?.VideoId is { } videoId
            ? new VideoStartGate(own, videoId, restore) : null;
        OnCurrentEntryChanged();
        if (row.Artwork != null) _ = PrepareArtworkAsync(row.Artwork, own);
        if (autoplay || prepare)
        {
            double openGain = await PrepareNormalizationAsync(row, own);
            string? openedVideoId = await OpenAudioAsync(row, restore, autoplay, own, openGain);
            if (own != selectionGeneration) return false;
            engineKey = row.Key;
            engineGeneration = own;
            engineAudibleVideoId = openedVideoId;
            if (RecoveryNotice != null) ClearRecovery();
            var shown = VideoShownFor(row.Entry);
            if (LoadedVideo != shown)
            {
                LoadedVideo = shown;
                NotifyVideoChanged();
            }
            ReconcileNormalization(openGain);
            Duration = Engine.Duration;
            // A counterpart's length is the clip's, not the song's: keep the song duration in the queue.
            if (row.Entry.Source == "youtube" && row.Entry.Song is { } song && (openedVideoId == null || openedVideoId == song.VideoId))
            {
                var entry = row.Entry with { Song = song with { Duration = Duration } };
                suppressQueueInvalidation = true;
                try { for (int i = 0; i < Queue.Count; i++) if (Queue[i].Key == row.Key) Queue[i] = Describe(Queue[i].Entry with { Song = entry.Song }); }
                finally { suppressQueueInvalidation = false; }
                for (int i = 0; i < Songs.Count; i++) if (Songs[i].Key == row.Key) Songs[i] = Describe(Songs[i].Entry with { Song = entry.Song });
            }
        }
        else
        {
            engineKey = null;
            engineGeneration = 0;
            engineAudibleVideoId = null;
            Engine.Pause();
        }
        CompleteDiscordSelection(own);
        Notify(nameof(Current)); Notify(nameof(NextAutomatic)); RefreshQueue();
        if (WantsLyrics && (!sameLyricsTrack || (NeedsLyricsRefresh && !(LyricsPending && pendingLyricsKey == row.Key)))) await LoadLyricsAsync();
        await PersistAsync();
        if ((autoplay || prepare) && VideoMode && row.Entry is { Source: "youtube" }
            && VideoCounterpart(row.Entry) is { } lateCounterpart
            && engineAudibleVideoId != lateCounterpart.VideoId
            && MusicVideo.ShouldLateSwitch(Engine.AudiblePosition))
        {
            _ = SwitchDeckRecordingAsync(Engine.AudiblePosition);
        }
        return own == selectionGeneration;
        } catch (Exception failure) {
            if (Engine.VideoStart is { } pending && pending.Generation == own) pending.Release();
            FailDiscordSelection(own);
            if (!autoplay || !TryRecover(row, own, restore, failure)) { Alerts.Mark(failure, "play", replace: true); throw; }
            return false;
        }
        finally { if (playbackLoadingGeneration == own) { playbackLoading = false; NotifyBuffering(); } }
    }
    private async Task PrepareArtworkAsync(string url, int own)
    {
        try
        {
            var artwork = await Artwork.GetAsync(url, 1024);
            byte[]? pixels = null;
            try { pixels = await Graphics.ArtworkPixels.LoadAsync(artwork.Path); } catch (Exception failure) { SessionLog.Write("artwork.ambient", "failed", error: failure); }
            if (own == selectionGeneration) { Cover = artwork.Path; Palette = artwork.Palette; AmbientPixels = pixels; ArtworkPending = false; ArtworkChanged?.Invoke(); }
        }
        catch { if (own == selectionGeneration && ArtworkPending) { ArtworkPending = false; ArtworkChanged?.Invoke(); } }
    }
    public async Task SeekAsync(double seconds)
    {
        Engine.CancelTransition();
        failedPreload = null;
        InvalidatePreparedNext();
        SampleListening(); await Listening.CheckpointAsync();
        bool playing = Playing;
        if (Current == null) return;
        double target = Math.Clamp(seconds, 0, Duration);
        if (await SeekWithinTrackAsync(playing, target)) { ManualControl(); return; }
        // Reopen on the decoder worker so network seeks never block the output thread.
        if (await LoadCurrentAsync(playing, target, true))
        {
            Position = target; ManualControl(); await PersistAsync();
        }
    }
    /// <summary>
    /// Seeks inside the already loaded song without treating it as a new selection: the queue entry, upcoming
    /// rows, lyrics, artwork and video identity stay as they are and only position-related state is published.
    /// The engine has no in-place seek, so the same source is reopened at the target. Returns false when the
    /// full selection path must run instead (nothing loaded, another song loaded, or the source changed).
    /// </summary>
    private async Task<bool> SeekWithinTrackAsync(bool playing, double target)
    {
        var row = Current;
        if (row == null || engineKey != row.Key || engineGeneration != selectionGeneration || engineGeneration == 0 || Error.Length > 0) return false;
        // A video-mode counterpart or a newly finished download changes the audible source: take the full path.
        if (row.Entry.Source == "youtube")
        {
            bool local = VideoCounterpart(row.Entry) == null && Library.AudioFor(row.Entry) != null;
            if (local == engineRemote || (!local && AudibleVideoId(row.Entry) != engineAudibleVideoId)) return false;
        }
        Listening.Reset(target);
        int own = selectionGeneration = ++generationSeed;
        playbackLoading = playing;
        Engine.VideoStart = null;
        playbackLoadingGeneration = own;
        NotifyBuffering();
        Engine.InvalidateSelection(own);
        // Keep Discord on the same song; only its position/state is refreshed once the reopen settles.
        Position = target;
        PromoteDiscordSelection(row, own, playing);
        try
        {
            double openGain = await PrepareNormalizationAsync(row, own);
            if (own != selectionGeneration) return true;
            await OpenAudioAsync(row, target, playing, own, openGain);
            if (own != selectionGeneration) return true;
            engineGeneration = own;
            ReconcileNormalization(openGain);
            if (Engine.Duration > 0) Duration = Engine.Duration;
            // Artwork still loading under the previous generation would be discarded: restart it for this one.
            if (ArtworkPending && row.Artwork != null) _ = PrepareArtworkAsync(row.Artwork, own);
            CompleteDiscordSelection(own);
            Position = target;
            await PersistAsync();
            return true;
        }
        catch (Exception failure) { FailDiscordSelection(own); if (!playing || !TryRecover(row, own, target, failure)) { Alerts.Mark(failure, "play", replace: true); throw; } return true; }
        finally { if (playbackLoadingGeneration == own) { playbackLoading = false; NotifyBuffering(); } }
    }
    /// <summary>Opens the current row's audible source at <paramref name="restore"/>; returns the YouTube id streamed, if any.</summary>
    private async Task<string?> OpenAudioAsync(SongRow row, double restore, bool autoplay, int own, double openGain)
    {
        string? openedVideoId = null;
        if (row.Entry.Source == "youtube") {
            // In video mode a counterpart clip is the audible recording: its stream replaces the song and any download of it.
            var local = VideoCounterpart(row.Entry) == null ? Library.AudioFor(row.Entry) : null;
            engineRemote = local == null;
            if (local != null) {
                try { var path = await Host.CallAsync<AssetPath>("resolveAsset", new { id = local.Asset.Id }); await Engine.OpenAsync(path.Path, false, restore, autoplay, own, openGain); }
                catch (Exception failure) when (failure is IOException or System.Net.Http.HttpRequestException or InvalidOperationException) {
                    SessionLog.Write("audio.local", "failed", row.Key, error: failure);
                    throw new AlertException(AlertReason.DamagedCopy, "The downloaded copy could not be opened.", failure);
                }
            }
            else
            {
                openedVideoId = AudibleVideoId(row.Entry);
                await Engine.OpenAsync($"http://127.0.0.1:{Host.Port}/api/music/youtube/{openedVideoId}/stream", true, restore, autoplay, own, openGain);
            }
        }
        else
        {
            engineRemote = false;
            var track = Library.Tracks.Find(track => track.Id == row.Entry.TrackId) ?? throw new AlertException(AlertReason.Unavailable, "The song is no longer in the library.");
            var original = await Host.CallAsync<AssetPath>("resolveAsset", new { id = track.Original.Id });
            try { await Engine.OpenAsync(original.Path, false, restore, autoplay, own, openGain); }
            catch when (track.Mobile != null && track.Mobile.Id != track.Original.Id)
            {
                var mobile = await Host.CallAsync<AssetPath>("resolveAsset", new { id = track.Mobile.Id });
                await Engine.OpenAsync(mobile.Path, false, restore, autoplay, own, openGain);
            }
        }
        return openedVideoId;
    }
    public async Task AdvanceAsync(int direction, bool automatic = false, long? expectedGeneration = null)
    {
        if (!automatic) ManualControl();
        // Manual skips interrupt a fade but keep an end-of-track request armed.
        if (!automatic && fadeStarted.HasValue) CancelSleepTimer();
        // A drained deck can stop the fade while the listening checkpoint is pending.
        bool endedDuringFade = automatic && fadeStarted.HasValue;
        SampleListening(); await Listening.CheckpointAsync();
        if (expectedGeneration.HasValue && expectedGeneration.Value != selectionGeneration) return;
        bool sleep = endedDuringFade || automatic && SleepDue;
        if (automatic && SleepDue) CancelSleepTimer();
        if (direction < 0 && Position > 3) { await SeekAsync(0); return; }
        Engine.CancelTransition();
        failedPreload = null;
        InvalidatePreparedNext();
        // Sleep selects the next entry even under repeat-one, without changing the preference.
        int next = automatic && !sleep ? Immersive.NextIndex(Queue.Count, index, repeat) ?? Queue.Count : index + direction;
        if (sleep && next >= Queue.Count && repeat != "all") return; // Already paused by the natural end.
        if (next >= Queue.Count) { if (repeat == "all") next = 0; else { Engine.Pause(); return; } }
        if (Queue.Count == 0) return;
        if ((automatic || direction > 0) && StartsNewShuffleRound(next)) Replace(Queue, NextShuffleRound());
        index = Math.Max(0, next); Listening.Select(Current!.Entry); await LoadCurrentAsync(!sleep, 0);
    }
    private bool StartsNewShuffleRound(int next) => ShuffleEnabled && repeat == "all" && Queue.Count > 1 && index == Queue.Count - 1 && next == 0;
    private SongRow[] NextShuffleRound()
    {
        if (nextShuffleRound != null) return nextShuffleRound;
        SongRow[] mixed;
        if (shuffleMode == "smart")
        {
            mixed = CollectionQueue.SmartNextRound(Queue.ToArray(), row => row.Entry.QueueId, TrackAnalysisFor);
        }
        else
        {
            mixed = CollectionQueue.Mix(Queue);
            // The round starts after the last song, so that one never plays twice in a row.
            if (mixed[0].Entry.QueueId == Queue[^1].Entry.QueueId) {
                int other = Random.Shared.Next(1, mixed.Length);
                (mixed[0], mixed[other]) = (mixed[other], mixed[0]);
            }
        }
        // Big Picture previews the same round that transport will start.
        return nextShuffleRound = mixed;
    }
    public void Shuffle()
    {
        if (Current == null) return;
        nextShuffleRound = null;
        failedPreload = null;
        InvalidatePreparedNext();
        string nextMode = MixAnalysis.NextShuffleMode(shuffleMode);
        if (shuffleMode == "off") {
            originalQueue.Clear(); originalQueue.AddRange(Queue.Select(row => row.Entry));
            MixUpcoming();
        } else if (nextMode == "smart") {
            var upcoming = Queue.Skip(index + 1).ToArray();
            Replace(Queue, Queue.Take(index + 1).Concat(CollectionQueue.SmartMix(upcoming, TrackAnalysisFor, seedAnchor: TrackAnalysisFor(Current), hasAnchor: true)));
        } else {
            var ranks = originalQueue.Select((entry, i) => (entry.QueueId, i)).ToDictionary(pair => pair.QueueId!, pair => pair.i);
            var remaining = Queue.Skip(index + 1).OrderBy(row => ranks.GetValueOrDefault(row.Entry.QueueId!, int.MaxValue));
            Replace(Queue, Queue.Take(index + 1).Concat(remaining));
        }
        shuffleMode = nextMode;
        Notify(nameof(ShuffleMode)); Notify(nameof(ShuffleEnabled)); Notify(nameof(SmartShuffleEnabled)); Notify(nameof(NextAutomatic));
        RefreshQueue(); _ = PersistAsync();
    }
    private void MixUpcoming() => Replace(Queue, Queue.Take(index + 1).Concat(CollectionQueue.Mix(Queue.Skip(index + 1))));
    public void ReorderUpcoming(IEnumerable<string> ids)
    {
        failedPreload = null;
        InvalidatePreparedNext();
        var remaining = Queue.Skip(index + 1).ToDictionary(row => row.Entry.QueueId!);
        var order = ids.Distinct().Where(remaining.ContainsKey).Select(id => remaining[id]).ToArray();
        if (order.Length != remaining.Count) return;
        Replace(Queue, Queue.Take(index + 1).Concat(order));
        if (!ShuffleEnabled) { originalQueue.Clear(); originalQueue.AddRange(Queue.Select(row => row.Entry)); }
        Notify(nameof(NextAutomatic));
        RefreshQueue(); _ = PersistAsync();
    }
    public void MoveUpcoming(string id, int direction)
    {
        var ids = Upcoming.Select(row => row.Entry.QueueId!).ToList(); int from = ids.IndexOf(id), to = from + direction;
        if (from < 0 || to < 0 || to >= ids.Count) return;
        ids.RemoveAt(from); ids.Insert(to, id); ReorderUpcoming(ids);
    }
    public void CycleRepeat() { nextShuffleRound = null; failedPreload = null; InvalidatePreparedNext(); repeat = repeat == "off" ? "all" : repeat == "all" ? "one" : "off"; Notify(nameof(RepeatMode)); Notify(nameof(NextAutomatic)); RefreshQueue(); Status = "Repetición: " + (repeat == "off" ? "desactivada" : repeat == "all" ? "toda la cola" : "una canción"); _ = PersistAsync(); }
    public async Task FavoriteAsync(SongRow song)
    {
        bool favorite = !Library.IsFavorite(song.Entry);
        if (song.Entry.Source == "youtube")
            await Api.SendAsync<SavedYouTubeSong>("api/music/saved", HttpMethod.Put, new { song = song.Entry.Song, favorite });
        else await Api.SendAsync<JsonElement>($"api/tracks/{song.Entry.TrackId}/favorite", HttpMethod.Put, new { favorite });
        await RefreshAsync();
    }
    public string SocialPlaylistEdit { get; private set; } = "";
    private void PlaylistEdited(string id)
    {
        SocialPlaylistEdit = id;
        Notify(nameof(SocialPlaylistEdit));
    }
    public async Task CreatePlaylistAsync(string name) { await Api.SendAsync<Playlist>("api/playlists", HttpMethod.Post, new { name }); await RefreshAsync(); }
    public async Task AddToPlaylistAsync(SongRow song, Playlist list)
    {
        try {
        if (song.Entry.Source == "youtube") await Api.SendAsync<SavedYouTubeSong>("api/music/saved", HttpMethod.Put, new { song = song.Entry.Song });
        // A save can refresh the sidebar while this menu still holds an older playlist.
        list = Library.Playlists.Find(current => current.Id == list.Id) ?? list;
        await Api.SendAsync<Playlist>($"api/playlists/{list.Id}", HttpMethod.Put, new { list.Name, trackIds = list.TrackIds.Append(song.Key).Distinct(), list.Revision });
        } catch (Exception failure) { Alerts.Mark(failure, "addToPlaylist", replace: true); throw; }
        await RefreshAsync();
        PlaylistEdited(list.Id);
    }
    public async Task EditPlaylistAsync(Playlist list, string? name = null, string? remove = null)
    {
        await Api.SendAsync<Playlist>($"api/playlists/{list.Id}", HttpMethod.Put, new { name = name ?? list.Name, trackIds = list.TrackIds.Where(id => id != remove), list.Revision });
        await RefreshAsync();
        PlaylistEdited(list.Id);
    }
    public async Task DeletePlaylistAsync(Playlist list)
    {
        await Api.SendAsync<JsonElement>($"api/playlists/{list.Id}", HttpMethod.Delete);
        await RefreshAsync();
        PlaylistEdited(list.Id);
        ShowLocal("library");
    }
    public async Task DeleteLocalTrackAsync(SongRow song)
    {
        if (song.Entry.Source != "local" || string.IsNullOrWhiteSpace(song.Entry.TrackId)) return;
        string trackId = song.Entry.TrackId;
        bool Matches(PlaybackEntry entry) => entry.Source == "local" && entry.TrackId == trackId;
        bool currentRemoved = index >= 0 && index < Queue.Count && Matches(Queue[index].Entry);
        bool hadMatches = Queue.Any(row => Matches(row.Entry)) || originalQueue.Any(Matches);
        if (currentRemoved)
        {
            Engine.CancelTransition();
            failedPreload = null;
            InvalidatePreparedNext();
            await Engine.StopAsync();
        }
        else if (hadMatches)
        {
            failedPreload = null;
            InvalidatePreparedNext();
        }
        await Api.SendAsync<JsonElement>($"api/tracks/{Uri.EscapeDataString(trackId)}", HttpMethod.Delete);
        if (hadMatches)
        {
            int removedBefore = Queue.Take(Math.Max(0, index)).Count(row => Matches(row.Entry));
            var kept = Queue.Where(row => !Matches(row.Entry)).ToArray();
            Replace(Queue, kept);
            originalQueue.RemoveAll(Matches);
            if (Queue.Count == 0)
            {
                index = -1;
                Position = 0;
                Duration = 0;
                Notify(nameof(Current));
                Notify(nameof(Playing));
                Notify(nameof(PlayLabel));
                Notify(nameof(NextAutomatic));
                RefreshQueue();
                _ = PersistAsync();
            }
            else if (currentRemoved)
            {
                index = Math.Min(Math.Max(0, index - removedBefore), Queue.Count - 1);
                Listening.Select(Current!.Entry);
                Notify(nameof(Current));
                Notify(nameof(NextAutomatic));
                RefreshQueue();
                await LoadCurrentAsync(false, 0);
            }
            else
            {
                index = Math.Max(0, index - removedBefore);
                Notify(nameof(NextAutomatic));
                RefreshQueue();
                _ = PersistAsync();
            }
        }
        await RefreshAsync();
    }
    /// <summary>Re-render the lyrics views after a display setting changes.</summary>
    public void RefreshLyricsViews() => LyricsChanged?.Invoke();
    public async Task LoadLyricsAsync(bool refresh = false)
    {
        var current = Current; if (current == null) return;
        if (!refresh && LyricsPending && pendingLyricsKey == current.Key) return;
        int own = ++lyricsGeneration;
        pendingLyricsKey = current.Key;
        LyricsPending = true;
        var cached = await Store.ReadAsync<LyricsResult>(AtomicStore.CacheKey(current.Key));
        var expected = new LyricsSignature(current.Title, current.Entry.Source == "youtube" ? current.Entry.Song!.Artists : current.Artist == "Artista desconocido" ? [] : [current.Artist],
            current.Album is "Sin álbum" or "YouTube Music" ? null : current.Album, Duration > 0 ? Duration : null);
        bool matches = cached != null && LyricsMatching.Same(cached.Signature, expected);
        try
        {
            var result = await Api.SendAsync<LyricsResult>("api/lyrics/resolve", HttpMethod.Post, new { entry = current.Entry, duration = Duration > 0 ? (double?)Duration : null, refresh });
            if (own != lyricsGeneration) return;
            LyricsLoadFailed = false;
            Lyrics = result; await Store.WriteAsync(AtomicStore.CacheKey(current.Key), result);
        }
        catch { if (own == lyricsGeneration) { LyricsLoadFailed = true; Lyrics = matches ? cached : null; if (!matches) Status = "La letra no está disponible. Puedes reintentar."; } }
        finally { if (own == lyricsGeneration) { LyricsPending = false; pendingLyricsKey = null; LyricsChanged?.Invoke(); } }
    }
    public void Tick()
    {
        ConfirmRecovery();
        SampleListening();
        RefreshPendingTelemetry();
        if (initialized && DateTime.UtcNow - lastListeningSave > TimeSpan.FromSeconds(10)) { lastListeningSave = DateTime.UtcNow; _ = SaveListeningAsync(); }
        if (Engine.Playing && Engine.Duration > 0 && EnginePositionMatchesSelection) {
            if (AnyWindowVisible) Position = Engine.Position;
            else position = Engine.Position;
            Duration = Engine.Duration;
        }
        _ = MaybePrepareNextAsync();
        if (initialized && Playing && DateTime.UtcNow - lastSave > TimeSpan.FromSeconds(10)) {
            lastSave = DateTime.UtcNow;
            if (PlaybackState != persistedState) _ = PersistAsync();
            else if (Math.Round(Position, 1) != persistedPosition) _ = CheckpointPositionAsync();
        }
        if (initialized && Playing && DateTime.UtcNow - lastActivityBeat > TimeSpan.FromSeconds(30)) { lastActivityBeat = DateTime.UtcNow; _ = ActivityAsync(); }
    }
    private void InvalidatePreparedNext(bool cancelEngine = true)
    {
        if (cancelEngine)
        {
            long pending = preparedNextGeneration;
            Engine.CancelPreparedNext();
            // The monitor's UI notification may still be queued. Consume the
            // promotion while the queue snapshot for this generation is intact.
            if (pending != preparedNextGeneration) return;
            if (!disposed && pending > 0 && Engine.ActiveGeneration == pending)
            {
                OnTransitionStarted(pending);
                return;
            }
        }
        preparedNextGeneration = 0;
        preparedNextKey = null;
        preparedNextQueueId = null;
        preparedNextRow = null;
        preparedNextIndex = -1;
        preparedNextStartsNewRound = false;
        preparedNextRoundSnapshot = null;
        preparedNextPlan = null;
        preparingNext = false;
        preparedNextLoudnessDb = 0;
    }
    private async Task MaybePrepareNextAsync()
    {
        if (disposed || !initialized || !Playing) return;
        // Clean cuts while video mode is on (saved settings untouched): two clips' intros and outros do not mix well.
        if (SuppressSleepTransitions || RepeatMode == "one" || (VideoMode && Current?.Entry.Source == "youtube"))
        {
            if (preparedNextGeneration != 0) InvalidatePreparedNext();
            return;
        }
        if (Current is not { } current || engineKey != current.Key || Duration <= 0) return;
        if (Engine.IsTransitionActive) return;

        if (Immersive.NextIndex(Queue.Count, index, repeat) is not int nextIdx)
        {
            if (preparedNextGeneration != 0) InvalidatePreparedNext();
            return;
        }

        bool startsNewRound = StartsNewShuffleRound(nextIdx);
        SongRow[]? roundSnapshot = startsNewRound ? NextShuffleRound() : null;
        SongRow nextRow = roundSnapshot != null ? roundSnapshot[0] : Describe(Queue[nextIdx].Entry);
        if (VideoMode && nextRow.Entry.Source == "youtube"
            || nextRow.Entry.Source == "local" && FindTrack(nextRow.Entry.TrackId) == null)
        {
            if (preparedNextGeneration != 0) InvalidatePreparedNext();
            return;
        }

        AnalyzeMixStreams(current, nextRow);
        var plan = MixAnalysis.ComputeTransitionPlan(
            TransitionInputFor(current, Duration),
            TransitionInputFor(nextRow, nextRow.Duration),
            new TransitionOptions(AudioEffects.TransitionMode, AudioEffects.CrossfadeSeconds,
                AudioEffects.SmartDuration, InOrder: !ShuffleEnabled));
        bool endingHeard = EndingHeard(current, plan.WatchEnding);

        if (preparingNext || preparedNextGeneration != 0)
        {
            if (preparedNextKey == nextRow.Key
                && preparedNextQueueId == nextRow.Entry.QueueId
                && preparedNextIndex == nextIdx
                && preparedNextStartsNewRound == startsNewRound
                && (preparedNextPlan == plan || endingHeard))
            {
                // A song without cues that is already fading out: bring the prepared one in now, once.
                if (endingHeard && !preparingNext && preparedNextPlan is { Reason: not "watcher" } armed)
                {
                    var early = MixAnalysis.WatchedEndingPlan(armed, Engine.Position, Duration);
                    if (Engine.StartPreparedNow(preparedNextGeneration, early)) preparedNextPlan = early;
                }
                return;
            }
            int previousSelection = selectionGeneration;
            InvalidatePreparedNext();
            if (selectionGeneration != previousSelection) return;
        }

        double preloadAt = Math.Max(0.0, plan.OutgoingStartSec - plan.PreloadLeadSec);
        if (Position < preloadAt && !endingHeard) return;

        if (failedPreload is { } failed
            && failed.Key == nextRow.Key
            && failed.QueueId == nextRow.Entry.QueueId
            && failed.SelectionGeneration == selectionGeneration)
            return;

        int nextGen = ++generationSeed;
        int originSelection = selectionGeneration;
        preparedNextGeneration = nextGen;
        preparedNextKey = nextRow.Key;
        preparedNextQueueId = nextRow.Entry.QueueId;
        preparedNextRow = nextRow;
        preparedNextIndex = nextIdx;
        preparedNextStartsNewRound = startsNewRound;
        preparedNextRoundSnapshot = roundSnapshot;
        preparedNextPlan = plan;
        preparingNext = true;

        try
        {
            double nextGain = await PrepareNextNormalizationAsync(nextRow, nextGen);
            if (nextGen != preparedNextGeneration || disposed) return;

            if (nextRow.Entry.Source == "youtube")
            {
                var local = Library.AudioFor(nextRow.Entry);
                if (local != null)
                {
                    var path = await Host.CallAsync<AssetPath>("resolveAsset", new { id = local.Asset.Id });
                    if (nextGen != preparedNextGeneration || disposed) return;
                    await Engine.PrepareNextAsync(path.Path, false, plan.IncomingStartSec, nextGain, nextGen, plan);
                }
                else
                {
                    string streamUrl = $"http://127.0.0.1:{Host.Port}/api/music/youtube/{nextRow.Entry.Song!.VideoId}/stream";
                    await Engine.PrepareNextAsync(streamUrl, true, plan.IncomingStartSec, nextGain, nextGen, plan);
                }
            }
            else
            {
                var track = Library.Tracks.Find(item => item.Id == nextRow.Entry.TrackId)
                    ?? throw new AlertException(AlertReason.Unavailable, "The song is no longer in the library.");
                var original = await Host.CallAsync<AssetPath>("resolveAsset", new { id = track.Original.Id });
                if (nextGen != preparedNextGeneration || disposed) return;
                try
                {
                    await Engine.PrepareNextAsync(original.Path, false, plan.IncomingStartSec, nextGain, nextGen, plan);
                }
                catch when (track.Mobile != null && track.Mobile.Id != track.Original.Id)
                {
                    var mobile = await Host.CallAsync<AssetPath>("resolveAsset", new { id = track.Mobile.Id });
                    if (nextGen != preparedNextGeneration || disposed) return;
                    await Engine.PrepareNextAsync(mobile.Path, false, plan.IncomingStartSec, nextGain, nextGen, plan);
                }
            }

            if (nextGen != preparedNextGeneration || disposed)
            {
                if (preparedNextGeneration == 0) Engine.CancelPreparedNext();
                return;
            }
            preparingNext = false;
        }
        catch (Exception failure)
        {
            SessionLog.Write("audio.preload", "failed", nextRow.Key, error: failure);
            if (nextGen == preparedNextGeneration)
            {
                failedPreload = (nextRow.Key, nextRow.Entry.QueueId, originSelection);
                InvalidatePreparedNext();
            }
        }
    }
    private void OnTransitionStarted(long incomingGen)
    {
        if (disposed || incomingGen <= 0 || incomingGen != preparedNextGeneration) return;

        int targetIndex = preparedNextIndex;
        string? targetKey = preparedNextKey;
        string? targetQueueId = preparedNextQueueId;
        bool startsNewRound = preparedNextStartsNewRound;
        SongRow[]? roundSnapshot = preparedNextRoundSnapshot;
        TransitionPlan? plan = preparedNextPlan;
        double promotedLoudnessDb = preparedNextLoudnessDb;

        bool valid = targetIndex >= 0 && (startsNewRound
            ? roundSnapshot != null && targetIndex < roundSnapshot.Length && roundSnapshot[targetIndex].Key == targetKey
            : targetIndex < Queue.Count && Queue[targetIndex].Key == targetKey && (targetQueueId == null || Queue[targetIndex].Entry.QueueId == targetQueueId));

        if (!valid)
        {
            InvalidatePreparedNext(cancelEngine: false);
            Engine.CancelTransition();
            return;
        }

        if (plan is { Kind: not "none", DurationSec: > 0 })
        {
            var incomingRow = startsNewRound ? roundSnapshot![targetIndex] : Queue[targetIndex];
            LogMix(plan, Current, incomingRow);
            MixStarting?.Invoke(new(incomingGen, plan.DurationSec, incomingRow, plan, Current));
        }

        if (engineKey == Current?.Key)
        {
            double outgoingPosition = Math.Max(Position, plan?.OutgoingStartSec ?? Position);
            if (Duration > 0) outgoingPosition = Math.Min(Duration, outgoingPosition);
            Listening.Sample(outgoingPosition, Duration, Engine.Playing && !Engine.Buffering);
        }
        _ = Listening.CheckpointAsync();

        InvalidatePreparedNext(cancelEngine: false);
        failedPreload = null;

        SongRow row;
        suppressQueueInvalidation = true;
        try
        {
            if (startsNewRound && roundSnapshot != null)
            {
                Replace(Queue, roundSnapshot);
                nextShuffleRound = null;
            }
            index = targetIndex;
            row = Describe(Queue[index].Entry);
            Queue[index] = row;

            int promotedGen = (int)incomingGen;
            selectionGeneration = promotedGen;
            if (generationSeed < promotedGen) generationSeed = promotedGen;
            engineKey = row.Key;
            engineGeneration = promotedGen;
            engineRemote = row.Entry.Source == "youtube" && Library.AudioFor(row.Entry) == null;
            engineAudibleVideoId = engineRemote ? row.Entry.Song?.VideoId : null;
            trackLoudnessDb = promotedLoudnessDb;

            lyricsGeneration++;
            Error = "";
            Title = row.Title;
            Artist = row.Artist;
            Album = row.Album;
            Duration = Engine.Duration > 0 ? Engine.Duration : row.Duration;
            Position = Math.Max(0, Engine.Position > 0 || (plan?.IncomingStartSec ?? 0) <= 0 ? Engine.Position : plan!.IncomingStartSec);

            if (row.Entry.Source == "youtube" && row.Entry.Song is { } song && Duration > 0 && song.Duration != Duration)
            {
                var updatedSong = song with { Duration = Duration };
                for (int i = 0; i < Queue.Count; i++)
                    if (Queue[i].Key == row.Key) Queue[i] = Describe(Queue[i].Entry with { Song = updatedSong });
                for (int i = 0; i < Songs.Count; i++)
                    if (Songs[i].Key == row.Key) Songs[i] = Describe(Songs[i].Entry with { Song = updatedSong });
                row = Queue[index];
            }
        }
        finally
        {
            suppressQueueInvalidation = false;
        }

        int finalGen = selectionGeneration;
        if (artworkIdentity != row.Artwork)
        {
            artworkIdentity = row.Artwork;
            Cover = "";
            Palette = ["#28483e", "#18212e", "#111113"];
            AmbientPixels = null;
            ArtworkPending = row.Artwork != null;
            ArtworkChanged?.Invoke();
        }
        LyricsLoadFailed = false;
        pendingLyricsKey = null;
        Lyrics = null;
        LyricsPending = WantsLyrics;
        LyricsChanged?.Invoke();
        OnCurrentEntryChanged();
        if (row.Artwork != null) _ = PrepareArtworkAsync(row.Artwork, finalGen);

        Listening.Select(row.Entry);
        if (Position > 0) Listening.Reset(Position, Engine.Playing && !Engine.Buffering);

        PromoteDiscordSelection(row, finalGen, Engine.Playing);
        CompleteDiscordSelection(finalGen);

        Notify(nameof(Current));
        Notify(nameof(NextAutomatic));
        RefreshQueue();
        if (WantsLyrics) _ = LoadLyricsAsync();
        _ = PersistAsync();
    }
    private void OnTransitionCompleted(long incomingGen)
    {
        if (disposed || incomingGen != selectionGeneration) return;
        if (Engine.Duration > 0 && engineKey == Current?.Key)
            Duration = Engine.Duration;
        Notify(nameof(NextAutomatic));
        _ = MaybePrepareNextAsync();
    }
    private readonly DesktopPlaybackStore playbackStore;
    private long queueRevision;
    private double persistedPosition;
    private readonly record struct QueueState(long Revision, int Count, int OriginalCount, int Index, string Repeat, string Shuffle, double Volume);
    private QueueState? persistedState;
    private QueueState PlaybackState => new(queueRevision, Queue.Count, originalQueue.Count, index, repeat, shuffleMode, Volume);
    private DateTime lastActivityBeat = DateTime.MinValue;
    private byte[]? persistedSettings;
    private double SavedPosition()
    {
        // A counterpart plays on the clip's timeline: save the song's position so a later start without video resumes in place.
        return Current is { Entry: { Source: "youtube", Song: { } playing } } current
            && engineKey == current.Key
            && engineAudibleVideoId is { } audibleId
            && audibleId != playing.VideoId
            ? MusicVideo.MapPosition(
                Position,
                (VideoMatches.TryGetValue(playing.VideoId, out var clip) && clip.VideoId == audibleId ? clip.Duration : null)
                    ?? (Duration > 0 ? Duration : null),
                SongDuration(playing))
            : Position;
    }
    private async Task CheckpointPositionAsync()
    {
        double checkpoint = Math.Round(Position, 1);
        await playbackStore.CheckpointAsync(SavedPosition());
        persistedPosition = checkpoint;
    }
    public async Task PersistAsync()
    {
        var state = PlaybackState;
        double checkpoint = Math.Round(Position, 1);
        await playbackStore.SaveAsync(new PlaybackSnapshot(3, Queue.Select(row => row.Entry).ToList(), index, SavedPosition(), repeat, ShuffleEnabled, Volume, originalQueue.Select(entry => entry.QueueId!).ToList(), shuffleMode) {
            RepeatShuffleMigrated = ShuffleEnabled && repeat == "all" && Queue.Count - index > RepeatShuffleRecoveryMatches,
        });
        persistedState = state;
        persistedPosition = checkpoint;
        // Settings rarely change: skip identical rewrites.
        var settings = System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(Settings, Contracts.Json);
        if (persistedSettings != null && settings.AsSpan().SequenceEqual(persistedSettings)) return;
        await Store.WriteAsync("settings", Settings);
        persistedSettings = settings;
    }
    public async Task RestoreAsync(PlaybackSnapshot saved)
    {
        Engine.CancelTransition();
        failedPreload = null;
        InvalidatePreparedNext();
        recovery.NewQueue();
        var seen = new HashSet<string>();
        var identified = saved.Queue.Select(entry => entry with { QueueId = entry.QueueId is { } id && seen.Add(id) ? id : Guid.NewGuid().ToString() }).ToArray();
        string? selected = identified.ElementAtOrDefault(saved.Index)?.QueueId;
        Replace(Queue, identified.Where(entry => entry.Source == "youtube" && entry.Song != null || Library.Tracks.Any(track => track.Id == entry.TrackId)).Select(Describe));
        index = Math.Max(0, Queue.ToList().FindIndex(row => row.Entry.QueueId == selected)); repeat = saved.Repeat; shuffleMode = MixAnalysis.NormalizeShuffleMode(saved.ShuffleMode, saved.Shuffle); Volume = saved.Volume;
        var rank = (saved.OriginalOrder ?? []).Select((id, i) => (id, i)).DistinctBy(pair => pair.id).ToDictionary(pair => pair.id, pair => pair.i);
        originalQueue.Clear(); originalQueue.AddRange(Queue.OrderBy(row => rank.GetValueOrDefault(row.Entry.QueueId!, int.MaxValue)).Select(row => row.Entry));
        // Old builds wrapped into the original prefix. Require five pending matches before repairing it.
        int prefixLength = index + 1 + RepeatShuffleRecoveryMatches;
        if (ShuffleEnabled && repeat == "all" && !saved.RepeatShuffleMigrated && saved.OriginalOrder != null && Queue.Count >= prefixLength
            && Queue.Take(prefixLength).Select(row => row.Entry.QueueId).SequenceEqual(originalQueue.Take(prefixLength).Select(entry => entry.QueueId)))
        {
            if (shuffleMode == "smart")
            {
                var upcoming = Queue.Skip(index + 1).ToArray();
                Replace(Queue, Queue.Take(index + 1).Concat(CollectionQueue.SmartMix(upcoming, TrackAnalysisFor, seedAnchor: TrackAnalysisFor(Current), hasAnchor: true)));
            }
            else MixUpcoming();
        }
        Notify(nameof(ShuffleMode)); Notify(nameof(ShuffleEnabled)); Notify(nameof(SmartShuffleEnabled)); Notify(nameof(RepeatMode)); Notify(nameof(NextAutomatic));
        RefreshQueue();
        if (Current != null) { Listening.Select(Current.Entry, true); await LoadCurrentAsync(false, saved.Position); }
    }
    public async Task ExportSessionAsync(string path)
    {
        await PersistAsync();
        var playback = await Store.ReadAsync<PlaybackSnapshot>("playback");
        await File.WriteAllTextAsync(path, JsonSerializer.Serialize(new { version = 1, playback, library = LibraryBackup.From(Library), preferences = new { effects = Settings.Effects, theme = Settings.Theme, themeMode = Settings.ThemeMode, themeColors = Settings.ThemeColors } }, Contracts.Json));
    }
    public async Task ImportSessionAsync(string path)
    {
        var json = JsonSerializer.Deserialize<JsonElement>(await File.ReadAllTextAsync(path));
        if (json.TryGetProperty("library", out var backup))
        {
            await Api.SendAsync<JsonElement>("api/library-backup", HttpMethod.Post, backup);
            await RefreshAsync();
            if (!json.TryGetProperty("playback", out var queue) || queue.ValueKind == JsonValueKind.Null) return;
        }
        bool prevEffects = Settings.Effects;
        string prevTheme = Settings.Theme, prevMode = Settings.ThemeMode;
        string? prevSeed = Themes.IsColor(prevTheme) ? ThemeColors.Seed(ThemeColors.For(Settings.ThemeColors, prevTheme)) : null;
        if (json.TryGetProperty("preferences", out var preferences) && preferences.TryGetProperty("effects", out var effects)) Settings.Effects = effects.GetBoolean();
        // Older sessions have no theme fields or use the closed lilac-* ids; unknown values keep the current choice.
        if (preferences.ValueKind == JsonValueKind.Object && preferences.TryGetProperty("theme", out var theme) && theme.ValueKind == JsonValueKind.String && ThemeColors.MigrateThemeId(theme.GetString(), "windows") is { } importedTheme && Themes.IsKnown(importedTheme)) Settings.Theme = importedTheme;
        if (preferences.ValueKind == JsonValueKind.Object && preferences.TryGetProperty("themeColors", out var importedColors)) Settings.ThemeColors = ThemeColors.Normalize(importedColors);
        if (preferences.ValueKind == JsonValueKind.Object && preferences.TryGetProperty("themeMode", out var themeMode) && themeMode.ValueKind == JsonValueKind.String) Settings.ThemeMode = themeMode.GetString()!;
        var snapshot = json.TryGetProperty("playback", out var playback) ? playback : json;
        await RestoreSnapshotAsync(snapshot);
        await PersistAsync();
        if (Settings.Effects != prevEffects) NotifySettingsChanged();
        string? nextSeed = Themes.IsColor(Settings.Theme) ? ThemeColors.Seed(ThemeColors.For(Settings.ThemeColors, Settings.Theme)) : null;
        if ((Settings.Theme != prevTheme || Settings.ThemeMode != prevMode || nextSeed != prevSeed) && Microsoft.UI.Xaml.Application.Current is App app)
            await app.ApplyThemeAsync(fromPersonalization: false);
    }
    private async Task RestoreSnapshotAsync(JsonElement snapshot)
    {
        if (!snapshot.TryGetProperty("version", out _))
        {
            var legacy = snapshot.Deserialize<LegacySnapshot>(Contracts.Json)!;
            await RestoreAsync(new(2, legacy.Queue.Select(id => new PlaybackEntry("local", id)).ToList(), legacy.Index, legacy.Position, legacy.Repeat, legacy.Shuffle, legacy.Volume));
        }
        else await RestoreAsync(snapshot.Deserialize<PlaybackSnapshot>(Contracts.Json)!);
    }
    public Task<PairingInfo> CreatePairingAsync() => Host.CallAsync<PairingInfo>("createPairing");
    public async Task<SyncDeviceInfo[]> ListSyncDevicesAsync()
    {
        var result = await Host.CallAsync<JsonElement>("listSyncDevices");
        if (result.ValueKind == JsonValueKind.Array)
            return result.Deserialize<SyncDeviceInfo[]>(Contracts.Json) ?? [];
        if (result.ValueKind == JsonValueKind.Object && result.TryGetProperty("devices", out var devices))
            return devices.Deserialize<SyncDeviceInfo[]>(Contracts.Json) ?? [];
        return [];
    }
    public Task<SyncDeviceInfo> UpdateSyncDeviceAsync(string id, bool? syncLibrary = null, bool? syncTelemetry = null)
        => Host.CallAsync<SyncDeviceInfo>("updateSyncDevice", new UpdateSyncDeviceParameters(id, syncLibrary, syncTelemetry));
    public Task RevokeSyncDeviceAsync(string id) => Host.CallAsync<JsonElement>("revokeSyncDevice", new { id });
    private sealed record UpdateSyncDeviceParameters(
        string Id,
        [property: System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull)] bool? SyncLibrary = null,
        [property: System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull)] bool? SyncTelemetry = null);
    public async Task ActivityAsync(bool closed = false) { try { await Api.SendAsync<JsonElement>("api/activity", HttpMethod.Post, new { clientId = ClientId, playing = Playing, ready = !Playing && !Busy && Operations == 0, closed }); } catch { } }
    private string ClientId { get; } = Guid.NewGuid().ToString();
    public async Task ExportDiagnosticsAsync(string path) => await File.WriteAllTextAsync(path, JsonSerializer.Serialize(new { at = DateTimeOffset.UtcNow, backend = Host.Connected, Host.Port, Playing, Position, Duration, audio = "WASAPI", process = Environment.ProcessId, rendering = RenderDiagnostics() }, Contracts.Json));
    public async ValueTask DisposeAsync() {
        disposed = true;
        NetworkInformation.NetworkStatusChanged -= OnNetworkStatusChanged;
        networkDebounce?.Cancel();
        networkDebounce?.Dispose();
        networkDebounce = null;
        EndAlbumPresentation();
        await CloseDiscordAsync();
        SampleListening(); Engine.CancelTransition(); InvalidatePreparedNext(); Engine.Pause();
        if (initialized) { await Listening.CheckpointAsync(); using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(2)); await Listening.FlushAsync(deadline.Token); await PersistAsync(); await ActivityAsync(true); }
        await Engine.DisposeAsync(); await RecapAudio.DisposeAsync(); await Host.DisposeAsync(); Api.Dispose();
    }
    private static void Replace<T>(ObservableCollection<T> target, IEnumerable<T> values)
    {
        var copied = values.ToArray();
        if (target.Count == 0 && copied.Length > 1 && target is BatchedObservableCollection<T> batch) { batch.ReplaceAll(copied); return; }
        if (typeof(T) == typeof(SongRow)) {
            if (target is BatchedObservableCollection<T> changing && target.Count > 0) {
                string Id(T item) { var row = (SongRow)(object)item!; return row.Entry.QueueId ?? row.Key; }
                int different = Math.Abs(target.Count - copied.Length);
                for (int i = 0; i < Math.Min(target.Count, copied.Length) && different <= 32; i++) if (Id(target[i]) != Id(copied[i])) different++;
                if (different > 32) { changing.ReplaceAll(copied); return; }
            }
            CollectionUpdates.Replace(target, copied, item => { var row = (SongRow)(object)item!; return row.Entry.QueueId ?? row.Key; },
                (left, right) => SameSongRow((SongRow)(object)left!, (SongRow)(object)right!));
            return;
        }
        for (int i = 0; i < copied.Length; i++) {
            if (i < target.Count && EqualityComparer<T>.Default.Equals(target[i], copied[i])) continue;
            int found = -1;
            for (int j = i + 1; j < target.Count; j++) if (EqualityComparer<T>.Default.Equals(target[j], copied[i])) { found = j; break; }
            if (found >= 0) target.Move(found, i);
            else target.Insert(i, copied[i]);
        }
        while (target.Count > copied.Length) target.RemoveAt(target.Count - 1);
    }
    private static bool SameSongRow(SongRow left, SongRow right)
    {
        if (ReferenceEquals(left, right)) return true;
        if (left.Key != right.Key || left.Entry.QueueId != right.Entry.QueueId || left.Entry.Context != right.Entry.Context
            || left.Title != right.Title || left.Artist != right.Artist || left.Album != right.Album || left.Duration != right.Duration
            || left.Artwork != right.Artwork || left.Favorite != right.Favorite || left.Plays != right.Plays
            || left.ListenedMs != right.ListenedMs || left.AddedAt != right.AddedAt || !left.Genres.SequenceEqual(right.Genres)) return false;
        return SameSong(left.Entry.Song, right.Entry.Song);
    }
    private static bool SameSong(YouTubeSong? a, YouTubeSong? b)
    {
        if (ReferenceEquals(a, b)) return true;
        if (a == null || b == null) return a == b;
        return a.VideoId == b.VideoId && a.Title == b.Title && a.Album == b.Album && a.AlbumId == b.AlbumId && a.Artwork == b.Artwork && a.Duration == b.Duration
            && a.Artists.SequenceEqual(b.Artists) && (a.ArtistRefs ?? []).SequenceEqual(b.ArtistRefs ?? []) && (a.Genres ?? []).SequenceEqual(b.Genres ?? []);
    }
    private void Notify([CallerMemberName] string? name = null) => PropertyChanged?.Invoke(this, new(name));
    private record LegacySnapshot(List<string> Queue, int Index, double Position, string Repeat, bool Shuffle, double Volume);
    public static string StateDirectory() { var args = Environment.GetCommandLineArgs(); int at = Array.IndexOf(args, "--state-dir"); return at >= 0 && at + 1 < args.Length ? Path.GetFullPath(args[at + 1]) : Environment.GetEnvironmentVariable("OPENFY_STATE_DIR") is { Length: > 0 } state ? Path.GetFullPath(state) : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Openfy", "desktop"); }
}

using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;
using global::Windows.Foundation;
using global::Windows.Graphics.DirectX;
using global::Windows.Networking.Connectivity;
using MediaPlaybackSession = global::Windows.Media.Playback.MediaPlaybackSession;
using MediaPlaybackState = global::Windows.Media.Playback.MediaPlaybackState;
using MediaPlayer = global::Windows.Media.Playback.MediaPlayer;
using MediaPlayerFailedEventArgs = global::Windows.Media.Playback.MediaPlayerFailedEventArgs;
using MediaSource = global::Windows.Media.Core.MediaSource;

namespace Openfy.Windows.Views;

/// <summary>
/// Muted, video-only music video surface rendered through Win2D frame-server mode and slaved to the audio clock.
/// Audio keeps the effects graph, WASAPI output, and system media controls; this surface only follows it.
/// </summary>
internal sealed class MusicVideoSurface : IDisposable
{
    private const int SyncIntervalMs = 250;
    private const int SeekCooldownMs = 1500;
    private const double SeekOverrideDeltaSeconds = 1.0;
    private const double MinSeekStepSeconds = 0.08;
    private const double EndMarginSeconds = 0.25;

    private static int mediaSourcesCreated;
    private static int mediaSourcesDisposed;

    private readonly MainViewModel model;
    private readonly Func<double> audiblePosition;
    private readonly Func<bool> audioPlaying;
    private readonly Func<bool> audioBuffering;
    private readonly CanvasControl view;
    private readonly DispatcherQueue dispatcher;
    private readonly DispatcherQueueTimer syncTimer;
    private readonly DispatcherQueueTimer retryTimer;

    private MediaPlayer? player;
    private CanvasRenderTarget? frame;
    private Uri? currentOverrideSource;
    private string? activeVideoId;
    private int generation;
    private int frameQueued;
    private bool framePending;
    private bool hasVideoFrame;
    private bool sourceAttached;
    private bool seeking;
    private long lastSeekTick;
    private double lastSeekTarget;
    private bool mediaEnded;
    private int retries;
    private long firstFrameWaitMs;
    private long lastBudgetTick;
    private bool disposed;

    /// <summary>Black, non-interactive Win2D canvas drawing the letterboxed 16:9 video frame.</summary>
    public UIElement View => view;

    /// <summary>Identifier of the video currently loaded or retrying, or <c>null</c> when released.</summary>
    public string? VideoId { get; private set; }

    /// <summary>Current video playback position in seconds, or <c>null</c> without a source (drift measurements).</summary>
    public double? Position => player?.PlaybackSession.Position.TotalSeconds;

    /// <summary>Whether at least one decoded frame is available for the current source.</summary>
    public bool Ready { get; private set; }

    /// <summary>Total retry attempts triggered during the current <see cref="Load"/> call.</summary>
    internal int RetryCount { get; private set; }

    /// <summary>Most recent failure or retry reason recorded during the current <see cref="Load"/> call.</summary>
    internal string? LastRetryReason { get; private set; }

    internal uint FrameWidth => frame?.SizeInPixels.Width ?? 0;
    internal uint FrameHeight => frame?.SizeInPixels.Height ?? 0;
    internal bool SourceAttached => sourceAttached;
    internal static int MediaSourcesCreated => Volatile.Read(ref mediaSourcesCreated);
    internal static int MediaSourcesDisposed => Volatile.Read(ref mediaSourcesDisposed);

    /// <summary>Raised on the UI thread when <see cref="Ready"/> changes.</summary>
    public event Action? ReadyChanged;

    /// <summary>Raised on the UI thread after retries are exhausted; passes the failed video ID without touching audio.</summary>
    public event Action<string>? Failed;

    public MusicVideoSurface(
        MainViewModel model,
        Func<double> audiblePosition,
        Func<bool> audioPlaying,
        Func<bool> audioBuffering)
    {
        this.model = model;
        this.audiblePosition = audiblePosition;
        this.audioPlaying = audioPlaying;
        this.audioBuffering = audioBuffering;

        // A normal XAML surface can be clipped and layered under UI chrome; MediaPlayerElement's swapchain cannot.
        // Frames stay on the GPU and redraw only when the decoder delivers a frame or XAML resizes the stage.
        view = new CanvasControl
        {
            ClearColor = Microsoft.UI.Colors.Black,
            IsHitTestVisible = false,
            IsTabStop = false,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch
        };
        AutomationProperties.SetName(view, "Vídeo musical");
        AutomationProperties.SetAccessibilityView(view, AccessibilityView.Raw);
        view.CreateResources += OnCreateResources;
        view.Draw += OnDraw;

        dispatcher = view.DispatcherQueue ?? DispatcherQueue.GetForCurrentThread();
        syncTimer = dispatcher.CreateTimer();
        syncTimer.Interval = TimeSpan.FromMilliseconds(SyncIntervalMs);
        syncTimer.IsRepeating = true;
        syncTimer.Tick += OnSyncTick;

        retryTimer = dispatcher.CreateTimer();
        retryTimer.IsRepeating = false;
        retryTimer.Tick += OnRetryTick;
    }

    /// <summary>Loads a muted video stream for <paramref name="videoId"/>, or <paramref name="overrideSource"/> when supplied.</summary>
    public void Load(string videoId, Uri? overrideSource = null)
    {
        if (disposed) return;
        if (string.IsNullOrWhiteSpace(videoId))
        {
            Release();
            return;
        }

        if (string.Equals(VideoId, videoId, StringComparison.Ordinal)
            && Equals(currentOverrideSource, overrideSource)
            && (sourceAttached || retryTimer.IsRunning))
        {
            return;
        }

        Interlocked.Increment(ref generation);
        retryTimer.Stop();
        retries = 0;
        RetryCount = 0;
        LastRetryReason = null;
        VideoId = videoId;
        Volatile.Write(ref activeVideoId, videoId);
        currentOverrideSource = overrideSource;
        DropSource();
        AttachCurrentSource();
        syncTimer.Start();
        Sync();
    }

    /// <summary>Drops the active media source and releases decoder resources while keeping the view reusable.</summary>
    public void Release()
    {
        Interlocked.Increment(ref generation);
        syncTimer.Stop();
        retryTimer.Stop();
        retries = 0;
        VideoId = null;
        Volatile.Write(ref activeVideoId, null);
        currentOverrideSource = null;
        DropSource();
        DisposePlayer();
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        Release();
        syncTimer.Tick -= OnSyncTick;
        retryTimer.Tick -= OnRetryTick;
        view.CreateResources -= OnCreateResources;
        view.Draw -= OnDraw;
        view.RemoveFromVisualTree();
    }

    private void EnsurePlayer()
    {
        if (player != null) return;
        var created = new MediaPlayer
        {
            IsMuted = true,
            AutoPlay = false,
            IsLoopingEnabled = false,
            IsVideoFrameServerEnabled = true
        };
        // System media controls and audio focus belong strictly to AudioEngine, never to this video.
        created.CommandManager.IsEnabled = false;
        created.VideoFrameAvailable += OnVideoFrameAvailable;
        created.MediaOpened += OnMediaOpened;
        created.MediaEnded += OnMediaEnded;
        created.MediaFailed += OnMediaFailed;
        created.PlaybackSession.SeekCompleted += OnSeekCompleted;
        player = created;
    }

    private void DisposePlayer()
    {
        if (player == null) return;
        player.VideoFrameAvailable -= OnVideoFrameAvailable;
        player.MediaOpened -= OnMediaOpened;
        player.MediaEnded -= OnMediaEnded;
        player.MediaFailed -= OnMediaFailed;
        player.PlaybackSession.SeekCompleted -= OnSeekCompleted;
        player.Pause();
        SetSource(null);
        player.Dispose();
        player = null;
    }

    private void AttachCurrentSource()
    {
        if (disposed || string.IsNullOrEmpty(VideoId)) return;
        EnsurePlayer();
        try
        {
            Uri sourceUri = currentOverrideSource ?? BuildDefaultSourceUri(VideoId);
            sourceAttached = true;
            hasVideoFrame = false;
            framePending = false;
            seeking = false;
            mediaEnded = false;
            firstFrameWaitMs = 0;
            lastBudgetTick = 0;
            var source = MediaSource.CreateFromUri(sourceUri);
            if (MemoryTrace.Enabled) Interlocked.Increment(ref mediaSourcesCreated);
            SetSource(source);
        }
        catch
        {
            HandleFailure("source-open");
        }
    }

    private Uri BuildDefaultSourceUri(string videoId)
    {
        string quality = IsMeteredNetwork() ? "360" : "1080";
        // Media Foundation rejects YouTube's fragmented MP4 edit list (MF_E_END_OF_STREAM); the server renames `edts` to `free`.
        return new Uri($"http://127.0.0.1:{model.Host.Port}/api/music/youtube/{Uri.EscapeDataString(videoId)}/video?q={quality}&edits=0");
    }

    private static bool IsMeteredNetwork()
    {
        try
        {
            var cost = NetworkInformation.GetInternetConnectionProfile()?.GetConnectionCost();
            if (cost == null) return false;
            return cost.Roaming
                || cost.OverDataLimit
                || cost.NetworkCostType is NetworkCostType.Fixed or NetworkCostType.Variable;
        }
        catch
        {
            return false;
        }
    }

    // MediaSource owns a Media Foundation pipeline: dispose the previous one immediately rather than waiting for finalization.
    private void SetSource(MediaSource? next)
    {
        if (player == null)
        {
            if (next != null)
            {
                next.Dispose();
                if (MemoryTrace.Enabled) Interlocked.Increment(ref mediaSourcesDisposed);
            }
            return;
        }
        var previous = player.Source as MediaSource;
        player.Source = next;
        if (previous != null)
        {
            previous.Dispose();
            if (MemoryTrace.Enabled) Interlocked.Increment(ref mediaSourcesDisposed);
        }
    }

    private void DropSource()
    {
        sourceAttached = false;
        framePending = false;
        hasVideoFrame = false;
        seeking = false;
        mediaEnded = false;
        firstFrameWaitMs = 0;
        lastBudgetTick = 0;
        if (player != null)
        {
            player.Pause();
            SetSource(null);
        }
        frame?.Dispose();
        frame = null;
        SetReady(false);
        view.Invalidate();
    }

    private void SetReady(bool value)
    {
        if (Ready == value) return;
        Ready = value;
        ReadyChanged?.Invoke();
    }

    private void OnSyncTick(DispatcherQueueTimer sender, object args) => Sync();

    private void OnRetryTick(DispatcherQueueTimer sender, object args)
    {
        sender.Stop();
        if (disposed || string.IsNullOrEmpty(VideoId)) return;
        AttachCurrentSource();
        Sync();
    }

    private void Sync()
    {
        if (disposed || retryTimer.IsRunning || !sourceAttached || player == null || string.IsNullOrEmpty(VideoId))
            return;

        bool playing = audioPlaying();
        bool buffering = audioBuffering();
        double audible = SanitizeSeconds(audiblePosition());
        var session = player.PlaybackSession;

        if (!playing || buffering)
        {
            // Pause the first-frame failure clock whenever audio is paused or buffering.
            lastBudgetTick = 0;
            SetPlaybackRate(session, 1.0);
            if (session.PlaybackState is MediaPlaybackState.Playing or MediaPlaybackState.Buffering or MediaPlaybackState.Opening)
                player.Pause();

            if (!playing && !buffering && CanInspectTimeline(session))
            {
                double videoPos = session.Position.TotalSeconds;
                var pausedDrift = MusicVideo.Drift(audible, videoPos);
                if (pausedDrift.Action != VideoDriftAction.None && session.CanSeek)
                {
                    double target = ClampSeekTarget(audible, session.NaturalDuration.TotalSeconds);
                    if (!IsSeekPending(target) && Math.Abs(target - videoPos) >= MinSeekStepSeconds)
                        SeekTo(session, target);
                }
            }
            return;
        }

        if (!Ready)
        {
            long now = Environment.TickCount64;
            if (lastBudgetTick != 0) firstFrameWaitMs += now - lastBudgetTick;
            lastBudgetTick = now;

            long timeoutMs = retries > 0 ? MusicVideo.RetryFrameTimeoutMs : MusicVideo.FirstFrameTimeoutMs;
            if (firstFrameWaitMs >= timeoutMs)
            {
                HandleFailure("first-frame-timeout");
                return;
            }
        }

        if (CanInspectTimeline(session))
        {
            double durationSec = session.NaturalDuration.TotalSeconds;
            if (mediaEnded && audible >= durationSec - EndMarginSeconds)
            {
                SetPlaybackRate(session, 1.0);
                return;
            }
            if (mediaEnded) mediaEnded = false;

            double videoPos = session.Position.TotalSeconds;
            var drift = MusicVideo.Drift(audible, videoPos);
            switch (drift.Action)
            {
                case VideoDriftAction.None:
                    SetPlaybackRate(session, 1.0);
                    break;
                case VideoDriftAction.Nudge:
                    SetPlaybackRate(session, drift.Rate);
                    break;
                case VideoDriftAction.Seek:
                    SetPlaybackRate(session, 1.0);
                    if (session.CanSeek)
                    {
                        double target = ClampSeekTarget(drift.To + MusicVideo.SeekLeadSeconds, durationSec);
                        if (!IsSeekPending(target) && Math.Abs(target - videoPos) >= MinSeekStepSeconds)
                            SeekTo(session, target);
                    }
                    break;
            }
        }

        if (session.PlaybackState is MediaPlaybackState.None or MediaPlaybackState.Opening or MediaPlaybackState.Paused)
            player.Play();
    }

    private static bool CanInspectTimeline(MediaPlaybackSession session) =>
        session.PlaybackState != MediaPlaybackState.Opening && session.NaturalDuration > TimeSpan.Zero;

    private static double SanitizeSeconds(double seconds) =>
        double.IsFinite(seconds) && seconds > 0 ? seconds : 0;

    private static double ClampSeekTarget(double target, double durationSeconds) =>
        durationSeconds > 0 ? Math.Clamp(target, 0, Math.Max(0, durationSeconds - 0.05)) : Math.Max(0, target);

    private static void SetPlaybackRate(MediaPlaybackSession session, double rate)
    {
        if (Math.Abs(session.PlaybackRate - rate) > 0.001)
            session.PlaybackRate = rate;
    }

    private bool IsSeekPending(double target)
    {
        if (!seeking) return false;
        if (Math.Abs(target - lastSeekTarget) > SeekOverrideDeltaSeconds) return false;
        if (Environment.TickCount64 - lastSeekTick < SeekCooldownMs) return true;
        seeking = false;
        return false;
    }

    private void SeekTo(MediaPlaybackSession session, double target)
    {
        seeking = true;
        lastSeekTick = Environment.TickCount64;
        lastSeekTarget = target;
        mediaEnded = false;
        session.Position = TimeSpan.FromSeconds(target);
    }

    private void HandleFailure(string reason, string? failedId = null)
    {
        if (disposed) return;
        string? targetId = failedId ?? VideoId;
        if (string.IsNullOrEmpty(targetId)) return;

        Interlocked.Increment(ref generation);
        DropSource();
        retryTimer.Stop();

        LastRetryReason = reason;
        if (retries >= MusicVideo.Retries)
        {
            SessionLog.Write("video.surface", "failed", targetId);
            Release();
            Failed?.Invoke(targetId);
            return;
        }

        int delay = MusicVideo.RetryDelays[Math.Min(retries, MusicVideo.RetryDelays.Count - 1)];
        retries++;
        RetryCount++;
        SessionLog.Write("video.surface", $"retry:{reason}", targetId);
        retryTimer.Interval = TimeSpan.FromMilliseconds(delay);
        retryTimer.Start();
    }

    private void OnCreateResources(CanvasControl sender, object args)
    {
        frame?.Dispose();
        frame = null;
        framePending = sourceAttached && hasVideoFrame;
    }

    // Coalesce decoder events so a busy UI thread never accumulates obsolete frames.
    private void OnVideoFrameAvailable(MediaPlayer sender, object args)
    {
        int own = Volatile.Read(ref generation);
        if (Interlocked.Exchange(ref frameQueued, 1) != 0) return;
        if (!dispatcher.TryEnqueue(() =>
        {
            Interlocked.Exchange(ref frameQueued, 0);
            if (disposed || own != generation || !ReferenceEquals(sender, player) || !sourceAttached) return;
            hasVideoFrame = true;
            framePending = true;
            MarkFrameReady();
            view.Invalidate();
        }))
        {
            Interlocked.Exchange(ref frameQueued, 0);
        }
    }

    private void OnMediaOpened(MediaPlayer sender, object args)
    {
        int own = Volatile.Read(ref generation);
        dispatcher.TryEnqueue(() =>
        {
            if (disposed || own != generation || !ReferenceEquals(sender, player) || !sourceAttached) return;
            Sync();
        });
    }

    private void OnMediaEnded(MediaPlayer sender, object args)
    {
        int own = Volatile.Read(ref generation);
        dispatcher.TryEnqueue(() =>
        {
            if (disposed || own != generation || !ReferenceEquals(sender, player) || !sourceAttached) return;
            mediaEnded = true;
        });
    }

    private void OnSeekCompleted(MediaPlaybackSession sender, object args)
    {
        int own = Volatile.Read(ref generation);
        dispatcher.TryEnqueue(() =>
        {
            if (disposed || own != generation || player == null || !ReferenceEquals(sender, player.PlaybackSession)) return;
            seeking = false;
        });
    }

    private void OnMediaFailed(MediaPlayer sender, MediaPlayerFailedEventArgs args)
    {
        int own = Volatile.Read(ref generation);
        string? failedId = Volatile.Read(ref activeVideoId);
        string errorName = args.ExtendedErrorCode is { } extended
            ? $"{args.Error}:0x{extended.HResult:X8}"
            : args.Error.ToString();
        dispatcher.TryEnqueue(() =>
        {
            if (disposed || own != generation || !ReferenceEquals(sender, player) || !sourceAttached) return;
            HandleFailure(errorName, failedId);
        });
    }

    private void OnDraw(CanvasControl sender, CanvasDrawEventArgs args)
    {
        if (disposed || player == null || !sourceAttached) return;
        try
        {
            var session = player.PlaybackSession;
            uint width = session.NaturalVideoWidth;
            uint height = session.NaturalVideoHeight;
            if (width == 0 || height == 0 || sender.ActualWidth <= 0 || sender.ActualHeight <= 0) return;

            if (framePending)
            {
                if (frame == null || frame.SizeInPixels.Width != width || frame.SizeInPixels.Height != height)
                {
                    frame?.Dispose();
                    frame = new CanvasRenderTarget(
                        sender,
                        width,
                        height,
                        96,
                        DirectXPixelFormat.B8G8R8A8UIntNormalized,
                        CanvasAlphaMode.Ignore);
                }
                player.CopyFrameToVideoSurface(frame);
                framePending = false;
                MarkFrameReady();
            }

            if (frame == null) return;
            DrawLetterboxedFrame(args.DrawingSession, frame, sender.ActualWidth, sender.ActualHeight);
        }
        catch (Exception error) when (!sender.Device.IsDeviceLost(error.HResult))
        {
            SessionLog.Write("video.render", "failed", VideoId, error: error);
            HandleFailure("render-failed");
        }
    }

    private void MarkFrameReady()
    {
        retries = 0;
        firstFrameWaitMs = 0;
        lastBudgetTick = 0;
        SetReady(true);
    }

    private static void DrawLetterboxedFrame(CanvasDrawingSession drawing, CanvasRenderTarget frame, double canvasWidth, double canvasHeight)
    {
        double frameWidth = frame.Size.Width;
        double frameHeight = frame.Size.Height;
        if (frameWidth <= 0 || frameHeight <= 0) return;

        double scale = Math.Min(canvasWidth / frameWidth, canvasHeight / frameHeight);
        double drawWidth = frameWidth * scale;
        double drawHeight = frameHeight * scale;
        double x = (canvasWidth - drawWidth) / 2;
        double y = (canvasHeight - drawHeight) / 2;
        var destination = new Rect(x, y, drawWidth, drawHeight);
        var source = new Rect(0, 0, frameWidth, frameHeight);
        drawing.DrawImage(frame, destination, source);
    }
}

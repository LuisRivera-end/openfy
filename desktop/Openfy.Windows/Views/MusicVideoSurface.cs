using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Openfy.Core;
using Openfy.Windows.Services;
using Openfy.Windows.ViewModels;
using global::Windows.Foundation;
using global::Windows.Graphics.DirectX;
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
/// <remarks>
/// Normal use presents off the UI thread: each decoded frame is copied and presented into a
/// <see cref="CanvasSwapChain"/> directly from the <c>VideoFrameAvailable</c> callback, so pointer floods or other
/// UI-thread work never drop video frames. The swap chain panel stays a regular XAML element, so the chrome, bars and
/// lyrics layered after it remain on top. <c>MediaPlayer.GetSurface</c> is not usable here: it requires a
/// <c>Windows.UI.Composition</c> compositor, while WinUI 3 trees use <c>Microsoft.UI.Composition</c>.
/// Check runs (<see cref="App.CheckRun"/>) keep the previous UI-thread <see cref="CanvasControl"/> path, because
/// RenderTargetBitmap captures (--visual-players, --video-check) cannot read a swap chain.
/// </remarks>
internal sealed class MusicVideoSurface : IDisposable
{
    private const int SyncIntervalMs = 250;
    private const int SeekCooldownMs = 1500;
    private const double SeekOverrideDeltaSeconds = 1.0;
    // After a seek lands the decoder needs a moment to deliver frames; drift seeks in that window only stack up.
    private const int PostSeekCooldownMs = 600;
    // A hinted seek (user picked a position) suppresses drift seeks until audio reaches the target or this expires.
    private const int HintWindowMs = 1500;
    private const double HintArrivalSeconds = 0.6;
    private const double SettleFastRate = 1.03, SettleSlowRate = 0.97;
    private const int ScrubIntervalMs = 150;
    private const double ScrubMinDeltaSeconds = 0.5;
    private const double MinSeekStepSeconds = 0.08;
    private const double EndMarginSeconds = 0.25;

    private static int mediaSourcesCreated;
    private static int mediaSourcesDisposed;

    private readonly MainViewModel model;
    private readonly Func<double> audiblePosition;
    private readonly Func<bool> audioPlaying;
    private readonly Func<bool> audioBuffering;
    private readonly bool compat = App.CheckRun && !App.VideoBenchmark;
    private readonly Grid host;
    private readonly CanvasControl? view;
    private readonly CanvasSwapChainPanel? panel;
    private readonly object renderGate = new();
    private CanvasSwapChain? swapChain;
    private float desiredWidth, desiredHeight, desiredDpi = 96;
    private int firstFrameGeneration = -1;
    private int redrawQueued;
    private int framesDelivered, framesPresented, framesDropped, pointerMoves;
    private long metricsTick;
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
    private long seekCompletedTick;
    private long hintUntilTick;
    private double hintTarget;
    private bool scrubbing;
    private long lastScrubTick;
    private double lastScrubTarget = double.NaN;
    private bool mediaEnded;
    private int retries;
    private long firstFrameWaitMs;
    private long lastBudgetTick;
    private VideoStartGate? start;
    private bool disposed;

    /// <summary>Black, non-interactive host presenting the letterboxed 16:9 video frame.</summary>
    public UIElement View => host;

    /// <summary>Whether the video stage is on screen; gates the per-second <c>video.fps</c> diagnostics.</summary>
    public Func<bool>? IsOnScreen { get; set; }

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
        host = new Grid
        {
            Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Black),
            IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch
        };
        AutomationProperties.SetName(host, "Vídeo musical");
        AutomationProperties.SetAccessibilityView(host, AccessibilityView.Raw);
        if (compat)
        {
            view = new CanvasControl
            {
                ClearColor = Microsoft.UI.Colors.Black,
                IsHitTestVisible = false,
                IsTabStop = false,
                HorizontalAlignment = HorizontalAlignment.Stretch,
                VerticalAlignment = VerticalAlignment.Stretch
            };
            view.CreateResources += OnCreateResources;
            view.Draw += OnDraw;
            host.Children.Add(view);
        }
        else
        {
            panel = new CanvasSwapChainPanel
            {
                IsHitTestVisible = false,
                HorizontalAlignment = HorizontalAlignment.Stretch,
                VerticalAlignment = VerticalAlignment.Stretch
            };
            panel.SizeChanged += OnPanelSizeChanged;
            panel.CompositionScaleChanged += OnPanelScaleChanged;
            host.Children.Add(panel);
        }

        dispatcher = host.DispatcherQueue ?? DispatcherQueue.GetForCurrentThread();
        syncTimer = dispatcher.CreateTimer();
        syncTimer.Interval = TimeSpan.FromMilliseconds(SyncIntervalMs);
        syncTimer.IsRepeating = true;
        syncTimer.Tick += OnSyncTick;

        retryTimer = dispatcher.CreateTimer();
        retryTimer.IsRepeating = false;
        retryTimer.Tick += OnRetryTick;
        model.Engine.Changed += OnAudioChanged;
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

        var pending = model.Engine.VideoStart;
        if (pending is not { Waiting: true } || pending.VideoId != videoId) pending = null;
        if ((pending == null || ReferenceEquals(start, pending)) && string.Equals(VideoId, videoId, StringComparison.Ordinal)
            && Equals(currentOverrideSource, overrideSource)
            && (sourceAttached || retryTimer.IsRunning))
        {
            return;
        }

        start?.Release();
        start = pending;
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
        start?.Release();
        start = null;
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
        model.Engine.Changed -= OnAudioChanged;
        Release();
        syncTimer.Tick -= OnSyncTick;
        retryTimer.Tick -= OnRetryTick;
        if (view != null)
        {
            view.CreateResources -= OnCreateResources;
            view.Draw -= OnDraw;
            view.RemoveFromVisualTree();
        }
        if (panel != null)
        {
            panel.SizeChanged -= OnPanelSizeChanged;
            panel.CompositionScaleChanged -= OnPanelScaleChanged;
            lock (renderGate)
            {
                swapChain?.Dispose();
                swapChain = null;
                frame?.Dispose();
                frame = null;
            }
            panel.SwapChain = null;
            panel.RemoveFromVisualTree();
        }
    }

    /// <summary>Counts a pointer move over the stage for the <c>video.fps</c> diagnostics; never blocks.</summary>
    public void NotePointerMove() => Interlocked.Increment(ref pointerMoves);

    /// <summary>
    /// Previews a timeline drag: pauses the video and seeks it to <paramref name="target"/> (throttled), without
    /// touching audio. <see cref="SeekHint"/> ends the preview.
    /// </summary>
    public void Scrub(TimeSpan target)
    {
        if (disposed || player == null || !sourceAttached || retryTimer.IsRunning) return;
        var session = player.PlaybackSession;
        if (!CanInspectTimeline(session) || !session.CanSeek) return;
        scrubbing = true;
        if (session.PlaybackState is MediaPlaybackState.Playing or MediaPlaybackState.Buffering) player.Pause();
        SetPlaybackRate(session, 1.0);
        double seconds = ClampSeekTarget(SanitizeSeconds(target.TotalSeconds), session.NaturalDuration.TotalSeconds);
        long now = Environment.TickCount64;
        if (now - lastScrubTick < ScrubIntervalMs) return;
        if (double.IsFinite(lastScrubTarget) && Math.Abs(seconds - lastScrubTarget) <= ScrubMinDeltaSeconds) return;
        lastScrubTick = now;
        lastScrubTarget = seconds;
        SeekTo(session, seconds);
    }

    /// <summary>
    /// Seeds the video at a seek target the moment it is known, without waiting for audio to reopen, and keeps
    /// <see cref="Sync"/> from seeking again until audio reports a position near the target (or a short timeout).
    /// </summary>
    public void SeekHint(TimeSpan target)
    {
        bool wasScrubbing = scrubbing;
        scrubbing = false;
        lastScrubTarget = double.NaN;
        if (disposed || player == null || !sourceAttached || retryTimer.IsRunning) return;
        var session = player.PlaybackSession;
        if (!CanInspectTimeline(session) || !session.CanSeek) return;
        double seconds = ClampSeekTarget(SanitizeSeconds(target.TotalSeconds), session.NaturalDuration.TotalSeconds);
        hintTarget = seconds;
        hintUntilTick = Environment.TickCount64 + HintWindowMs;
        SetPlaybackRate(session, 1.0);
        if (Math.Abs(session.Position.TotalSeconds - seconds) >= MinSeekStepSeconds) SeekTo(session, seconds);
        if (wasScrubbing && audioPlaying()) player.Play();
    }

    // True while drift seeks must wait: a user hint is in flight or a seek has only just landed.
    private bool DriftSeekSuppressed(double audible)
    {
        long now = Environment.TickCount64;
        if (hintUntilTick != 0)
        {
            if (now < hintUntilTick && Math.Abs(audible - hintTarget) > HintArrivalSeconds) return true;
            hintUntilTick = 0;
            seekCompletedTick = now; // give the decoder the post-seek cooldown once audio has caught up
        }
        return seekCompletedTick != 0 && now - seekCompletedTick < PostSeekCooldownMs;
    }

    private void EnsurePlayer()
    {
        if (player != null) return;
        var created = new MediaPlayer
        {
            IsMuted = true,
            AutoPlay = false,
            IsLoopingEnabled = false,
            // Both paths copy frames themselves; the swap chain path does it on the decoder's callback thread.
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
            hintUntilTick = 0; seekCompletedTick = 0; scrubbing = false; lastScrubTarget = double.NaN;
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
        int quality = MusicVideo.Quality(MainViewModel.IsMeteredNetwork() ? "metered" : "unmetered");
        // Media Foundation rejects YouTube's fragmented MP4 edit list (MF_E_END_OF_STREAM); the server renames `edts` to `free`.
        return new Uri($"http://127.0.0.1:{model.Host.Port}/api/music/youtube/{Uri.EscapeDataString(videoId)}/video?q={quality}&edits=0");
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
        lock (renderGate)
        {
            frame?.Dispose();
            frame = null;
        }
        SetReady(false);
        view?.Invalidate();
        RequestRedraw();
    }

    private void SetReady(bool value)
    {
        if (Ready == value) return;
        Ready = value;
        ReadyChanged?.Invoke();
    }

    private void OnSyncTick(DispatcherQueueTimer sender, object args)
    {
        Sync();
        ReportFps();
    }

    // Do not wait for the 250 ms drift timer after WASAPI starts.
    private void OnAudioChanged()
    {
        if (Volatile.Read(ref activeVideoId) != null && !model.Engine.Buffering) dispatcher.TryEnqueue(Sync);
    }

    private bool PreparingFrame()
    {
        if (start == null || player == null) return false;
        if (!ReferenceEquals(start, model.Engine.VideoStart) || !start.Waiting)
        {
            start = null;
            return false;
        }
        var session = player.PlaybackSession;
        if (!CanInspectTimeline(session) || seeking) return true;
        double target = ClampSeekTarget(start.Position, session.NaturalDuration.TotalSeconds);
        if (session.CanSeek && Math.Abs(session.Position.TotalSeconds - target) > MinSeekStepSeconds)
        {
            if (!IsSeekPending(target)) SeekTo(session, target);
            return true;
        }
        if (hasVideoFrame) start.FrameReady();
        return true;
    }

    // Once per second while the stage is on screen; the file write runs on the thread pool so it never blocks.
    private void ReportFps()
    {
        long now = Environment.TickCount64;
        long elapsed = now - metricsTick;
        if (metricsTick != 0 && elapsed < 1000) return;
        bool first = metricsTick == 0;
        metricsTick = now;
        int delivered = Interlocked.Exchange(ref framesDelivered, 0);
        int presented = Interlocked.Exchange(ref framesPresented, 0);
        int dropped = Interlocked.Exchange(ref framesDropped, 0);
        int moves = Interlocked.Exchange(ref pointerMoves, 0);
        if (first || !Ready || IsOnScreen?.Invoke() != true) return;
        string outcome = $"mode={(compat ? "canvas" : "swapchain")} delivered={delivered} presented={presented} dropped={dropped} pointerMoves={moves}";
        ThreadPool.QueueUserWorkItem(_ =>
        {
            try { SessionLog.Write("video.fps", outcome, elapsedMs: elapsed); } catch { }
        });
    }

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

        if (scrubbing) return;
        if (PreparingFrame()) return;
        if (hasVideoFrame && !Ready) MarkFrameReady();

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
                if (pausedDrift.Action != VideoDriftAction.None && session.CanSeek && !DriftSeekSuppressed(audible))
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
                    if (DriftSeekSuppressed(audible))
                    {
                        // Only rate nudges while a hinted or just-completed seek settles.
                        SetPlaybackRate(session, audible > videoPos ? SettleFastRate : SettleSlowRate);
                        break;
                    }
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
        // Media Foundation probes the MP4 tail while opening. A transient failure
        // there must not let the audio run through the normal one-second backoff.
        bool retryOpening = retries == 0 && !Ready && start?.RetryOpening() == true;
        if (!retryOpening)
        {
            start?.Release();
            start = null;
        }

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

        int delay = retryOpening ? 100 : MusicVideo.RetryDelays[Math.Min(retries, MusicVideo.RetryDelays.Count - 1)];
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

    private void OnVideoFrameAvailable(MediaPlayer sender, object args)
    {
        Interlocked.Increment(ref framesDelivered);
        if (compat) QueueCanvasFrame(sender);
        else PresentFrame(sender);
    }

    // Swap chain path, on the decoder's callback thread: copy and present without touching the UI thread.
    private void PresentFrame(MediaPlayer sender)
    {
        int own = Volatile.Read(ref generation);
        if (!Monitor.TryEnter(renderGate))
        {
            Interlocked.Increment(ref framesDropped);
            return;
        }
        bool presented = false;
        try
        {
            if (disposed || !ReferenceEquals(sender, player) || !sourceAttached || own != Volatile.Read(ref generation)) return;
            presented = RenderLocked(sender);
        }
        catch (Exception error)
        {
            HandleRenderErrorLocked(error, own);
            return;
        }
        finally
        {
            Monitor.Exit(renderGate);
        }
        if (!presented) return;
        Interlocked.Increment(ref framesPresented);
        // First presented frame of this load: same semantics as the canvas path's MarkFrameReady.
        if (Interlocked.Exchange(ref firstFrameGeneration, own) == own) return;
        dispatcher.TryEnqueue(() =>
        {
            if (disposed || own != generation || !ReferenceEquals(sender, player) || !sourceAttached) return;
            hasVideoFrame = true;
            MarkFrameReady();
        });
    }

    // Must hold renderGate. Copies a new frame when source is supplied, then letterboxes the latest frame.
    private bool RenderLocked(MediaPlayer? source)
    {
        var device = CanvasDevice.GetSharedDevice();
        if (source != null)
        {
            var session = source.PlaybackSession;
            uint width = session.NaturalVideoWidth;
            uint height = session.NaturalVideoHeight;
            if (width == 0 || height == 0) return false;
            if (frame == null || frame.Device != device || frame.SizeInPixels.Width != width || frame.SizeInPixels.Height != height)
            {
                frame?.Dispose();
                frame = new CanvasRenderTarget(device, width, height, 96, DirectXPixelFormat.B8G8R8A8UIntNormalized, CanvasAlphaMode.Ignore);
            }
            source.CopyFrameToVideoSurface(frame);
        }
        var chain = swapChain;
        if (chain == null || desiredWidth <= 0 || desiredHeight <= 0) return false;
        if (Math.Abs(chain.Size.Width - desiredWidth) > 0.5 || Math.Abs(chain.Size.Height - desiredHeight) > 0.5 || Math.Abs(chain.Dpi - desiredDpi) > 0.01)
            chain.ResizeBuffers(desiredWidth, desiredHeight, desiredDpi);
        using (var drawing = chain.CreateDrawingSession(Microsoft.UI.Colors.Black))
        {
            if (frame != null) DrawLetterboxedFrame(drawing, frame, chain.Size.Width, chain.Size.Height);
        }
        chain.Present(0);
        return frame != null;
    }

    private void HandleRenderErrorLocked(Exception error, int own)
    {
        bool lost = swapChain?.Device.IsDeviceLost(error.HResult) == true || frame?.Device.IsDeviceLost(error.HResult) == true;
        frame?.Dispose();
        frame = null;
        if (lost)
        {
            // The shared device is replaced after a loss; rebuild the swap chain on the UI thread.
            swapChain?.Dispose();
            swapChain = null;
            dispatcher.TryEnqueue(() =>
            {
                if (disposed || panel == null) return;
                panel.SwapChain = null;
                EnsureSwapChain();
            });
            return;
        }
        string? id = Volatile.Read(ref activeVideoId);
        dispatcher.TryEnqueue(() =>
        {
            if (disposed || own != generation) return;
            SessionLog.Write("video.render", "failed", id, error: error);
            HandleFailure("render-failed");
        });
    }

    // Redraws the last frame (resize, DPI change, cleared source) off the UI thread.
    private void RequestRedraw()
    {
        if (compat || disposed) return;
        if (Interlocked.Exchange(ref redrawQueued, 1) != 0) return;
        ThreadPool.QueueUserWorkItem(_ =>
        {
            Interlocked.Exchange(ref redrawQueued, 0);
            lock (renderGate)
            {
                if (disposed) return;
                try { RenderLocked(null); }
                catch (Exception error) { HandleRenderErrorLocked(error, Volatile.Read(ref generation)); }
            }
        });
    }

    private void OnPanelSizeChanged(object sender, SizeChangedEventArgs args) => EnsureSwapChain();

    private void OnPanelScaleChanged(SwapChainPanel sender, object args) => EnsureSwapChain();

    private void EnsureSwapChain()
    {
        if (disposed || panel == null) return;
        double width = panel.ActualWidth;
        double height = panel.ActualHeight;
        if (width <= 0 || height <= 0) return;
        float dpi = 96f * Math.Max(0.1f, panel.CompositionScaleX);
        bool created = false;
        lock (renderGate)
        {
            desiredWidth = (float)width;
            desiredHeight = (float)height;
            desiredDpi = dpi;
            if (swapChain == null)
            {
                try
                {
                    swapChain = new CanvasSwapChain(CanvasDevice.GetSharedDevice(), desiredWidth, desiredHeight, desiredDpi);
                    created = true;
                }
                catch (Exception error)
                {
                    SessionLog.Write("video.render", "swapchain-failed", error: error);
                    return;
                }
            }
        }
        if (created) panel.SwapChain = swapChain;
        RequestRedraw();
    }

    // Canvas (check-run) path: coalesce decoder events so a busy UI thread never accumulates obsolete frames.
    private void QueueCanvasFrame(MediaPlayer sender)
    {
        int own = Volatile.Read(ref generation);
        if (Interlocked.Exchange(ref frameQueued, 1) != 0)
        {
            Interlocked.Increment(ref framesDropped);
            return;
        }
        if (!dispatcher.TryEnqueue(() =>
        {
            Interlocked.Exchange(ref frameQueued, 0);
            if (disposed || own != generation || !ReferenceEquals(sender, player) || !sourceAttached) return;
            hasVideoFrame = true;
            framePending = true;
            MarkFrameReady();
            view?.Invalidate();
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
            seekCompletedTick = Environment.TickCount64;
            if (start != null) Sync();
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
                Interlocked.Increment(ref framesPresented);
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
        if (PreparingFrame()) return;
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

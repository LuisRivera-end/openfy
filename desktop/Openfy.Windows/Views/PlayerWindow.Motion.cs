using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Geometry;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Openfy.Core;
using Openfy.Windows.ViewModels;
using MediaPlaybackState = global::Windows.Media.Playback.MediaPlaybackState;
using MediaPlayer = global::Windows.Media.Playback.MediaPlayer;
using MediaPlayerFailedEventArgs = global::Windows.Media.Playback.MediaPlayerFailedEventArgs;

namespace Openfy.Windows.Views;

/// <summary>
/// Motion art: the album's silent looping video over the static cover of the fullscreen window
/// (web twin: MotionArt.vue and useMotionArt.ts). The backend finds, stores and serves the file.
/// </summary>
public sealed partial class PlayerWindow
{
    private sealed record MotionAnswer(string? Url, long RetryAt);
    /// <summary>Videos are reused; negatives and failures expire instead of sticking for the session.</summary>
    private static readonly Dictionary<string, MotionAnswer> MotionKnown = [];
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? motionRetryTimer;
    private Grid? artHost;
    private CanvasControl? motionView;
    private CanvasRenderTarget? motionFrame;
    private MediaPlayer? motionPlayer;
    private CompositionScopedBatch? motionFadeBatch;
    private global::Windows.Foundation.TypedEventHandler<object, CompositionBatchCompletedEventArgs>? motionFadeCompleted;
    private string? motionKey, motionUrl;
    private int motionGeneration;
    private bool motionShown, motionHiding;
    private int motionFrameQueued;
    private bool motionFramePending;
    private int motionFramesDrawn;
    // Normal use presents off the UI thread (see MusicVideoSurface): the decoder callback copies the frame and presents
    // it into a transparent swap chain, so pointer floods on the UI thread never delay the cover video. Check runs keep
    // the CanvasControl path because RenderTargetBitmap captures cannot read a swap chain.
    private readonly bool motionCompat = App.CheckRun;
    private readonly object motionGate = new();
    private FrameworkElement? motionElement;
    private CanvasSwapChainPanel? motionPanel;
    private CanvasSwapChain? motionChain;
    private float motionWidth, motionHeight, motionDpi = 96, motionRadius;
    private int motionRevealQueued, motionRedrawQueued;
    private int motionDelivered, motionPresented, motionDropped;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? motionFpsTimer;
    private long motionFpsTick;

    // The 56 px cover of the stacked layout stays static; the split and docked-cover artwork can play it.
    private bool MotionWanted => Full && !released && !VideoStageOn && model.Settings.MotionArt && PictureMotion && layout is Immersive.Split or Immersive.Cover;
    internal bool MotionVisible => motionShown && motionUrl != null;
    internal bool MotionPlaying => motionPlayer?.PlaybackSession.PlaybackState == MediaPlaybackState.Playing;

    private string? MotionAlbum(PlaybackEntry entry)
    {
        if (entry.Source == "local") return model.Library.Tracks.FirstOrDefault(track => track.Id == entry.TrackId)?.AlbumId is { Length: > 0 } id ? "local:" + id : null;
        return entry.Song is { Album.Length: > 0, Artists.Length: > 0 } song ? ("youtube:" + song.Artists[0] + "\n" + song.Album).ToLowerInvariant() : null;
    }

    /// <summary>Follows the scene on screen, reusing videos and respecting negative-answer deadlines.</summary>
    private void RefreshMotion()
    {
        if (!MotionWanted || model.Current is not { } current) { HideMotion(); return; }
        // While a transition is held the outgoing scene, and its video, stay as they are.
        if (current.Entry.QueueId != visualQueueId) return;
        if (MotionAlbum(current.Entry) is not { } key) { HideMotion(); return; }
        if (key == motionKey) {
            if (MotionKnown.TryGetValue(key, out var answer) && answer.RetryAt <= Environment.TickCount64) MotionKnown.Remove(key);
            else { if (answer is { Url: null }) RetryMotionAt(answer.RetryAt); SyncMotionPlayback(); return; }
        }
        HideMotion(); motionKey = key;
        if (MotionKnown.TryGetValue(key, out var known) && known.RetryAt > Environment.TickCount64) {
            if (known.Url != null) ShowMotion(known.Url); else RetryMotionAt(known.RetryAt);
            return;
        }
        MotionKnown.Remove(key);
        _ = ResolveMotionAsync(current.Entry, key, motionGeneration);
    }

    private async Task ResolveMotionAsync(PlaybackEntry entry, string key, int own)
    {
        try {
            var result = await model.Api.SendAsync<MotionArtResult>("api/motion/resolve", HttpMethod.Post, new { entry });
            string? url = result.Status == "ready" ? result.Url : null;
            long wait = result.RetryAfterMs > 0 ? result.RetryAfterMs : result.Status == "none" ? 30L * 24 * 3_600_000 : 24L * 3_600_000;
            var answer = new MotionAnswer(url, url != null ? long.MaxValue : Environment.TickCount64 + Math.Clamp(wait, 1000, 30L * 24 * 3_600_000));
            MotionKnown[key] = answer;
            if (own == motionGeneration && motionKey == key && MotionWanted) {
                if (url != null) ShowMotion(url); else RetryMotionAt(answer.RetryAt);
            }
        } catch (Exception error) {
            long wait = error.Data["RetryAfterMs"] is long retry ? Math.Clamp(retry, 1000, 30L * 24 * 3_600_000) : 15 * 60_000;
            var answer = new MotionAnswer(null, Environment.TickCount64 + wait);
            MotionKnown[key] = answer;
            if (own == motionGeneration && motionKey == key) RetryMotionAt(answer.RetryAt);
        }
    }

    private void RetryMotionAt(long deadline)
    {
        if (!MotionWanted || !AppWindow.IsVisible || deadline == long.MaxValue) return;
        if (motionRetryTimer?.IsRunning == true) return;
        if (motionRetryTimer == null) {
            motionRetryTimer = DispatcherQueue.CreateTimer(); motionRetryTimer.IsRepeating = false;
            motionRetryTimer.Tick += RetryMotion;
        }
        motionRetryTimer.Stop();
        motionRetryTimer.Interval = TimeSpan.FromMilliseconds(Math.Max(1, Math.Min(deadline - Environment.TickCount64, 2_147_000_000)));
        motionRetryTimer.Start();
    }
    private void RetryMotion(Microsoft.UI.Dispatching.DispatcherQueueTimer sender, object args)
    {
        sender.Stop(); motionKey = null; RefreshMotion();
    }

    private void CancelMotionFade()
    {
        if (motionFadeBatch == null) return;
        if (motionFadeCompleted != null) motionFadeBatch.Completed -= motionFadeCompleted;
        motionFadeCompleted = null;
        motionFadeBatch.Dispose();
        motionFadeBatch = null;
    }

    private void ShowMotion(string url)
    {
        if (artHost == null || released || model.Api.Http.BaseAddress is not { } origin) return;
        CancelMotionFade();
        motionHiding = false;
        motionGeneration++;
        if (motionPlayer == null || motionElement == null) {
            motionPlayer = new MediaPlayer { IsLoopingEnabled = true, IsMuted = true, AutoPlay = false, IsVideoFrameServerEnabled = true };
            // The system media controls belong to the music, never to this video.
            motionPlayer.CommandManager.IsEnabled = false;
            motionPlayer.VideoFrameAvailable += MotionFrameAvailable;
            motionPlayer.MediaFailed += MotionFailed;
            // A normal XAML surface can be clipped. MediaPlayerElement's independent video surface cannot.
            // Frames stay on the GPU; redraw only when the decoder supplies a frame or XAML resizes the cover.
            if (motionCompat) {
                motionView = new CanvasControl { ClearColor = Microsoft.UI.Colors.Transparent, Opacity = 0, IsHitTestVisible = false, IsTabStop = false };
                motionView.CreateResources += (_, _) => { motionFrame?.Dispose(); motionFrame = null; motionFramePending = motionUrl != null; };
                motionView.Draw += DrawMotion;
                motionElement = motionView;
            } else {
                motionPanel = new CanvasSwapChainPanel { Opacity = 0, IsHitTestVisible = false };
                motionPanel.SizeChanged += MotionPanelSizeChanged;
                motionPanel.CompositionScaleChanged += MotionPanelScaleChanged;
                motionElement = motionPanel;
            }
            AutomationProperties.SetAccessibilityView(motionElement, AccessibilityView.Raw);
            artHost.Children.Add(motionElement);
        }
        motionUrl = url; motionShown = false;
        motionRadius = (float)artworkFrame.CornerRadius.TopLeft;
        ElementCompositionPreview.GetElementVisual(motionElement).StopAnimation("Opacity");
        motionElement.Opacity = 0;
        StartMotionFps();
        SetMotionSource(global::Windows.Media.Core.MediaSource.CreateFromUri(new Uri(origin, url)));
        SyncMotionPlayback();
    }
    // MediaSource owns a Media Foundation pipeline: close the previous one now instead of waiting for its finalizer.
    private void SetMotionSource(global::Windows.Media.Core.MediaSource? next)
    {
        if (motionPlayer == null) { next?.Dispose(); return; }
        var previous = motionPlayer.Source as global::Windows.Media.Core.MediaSource;
        motionPlayer.Source = next;
        previous?.Dispose();
    }

    /// <summary>The video runs only with the music, in a visible window.</summary>
    private void SyncMotionPlayback()
    {
        if (motionPlayer == null || motionUrl == null) return;
        if (model.Playing && !released && AppWindow.IsVisible) motionPlayer.Play(); else motionPlayer.Pause();
    }
    private void PauseMotion() { motionRetryTimer?.Stop(); if (motionUrl != null) motionPlayer?.Pause(); }

    private void HideMotion()
    {
        CancelMotionFade();
        int own = ++motionGeneration;
        bool wasShown = motionShown;
        motionKey = null; motionUrl = null; motionShown = false;
        motionRetryTimer?.Stop();
        if (motionElement == null || !wasShown || !PictureMotion || released) {
            motionHiding = false;
            if (motionElement != null) {
                ElementCompositionPreview.GetElementVisual(motionElement).StopAnimation("Opacity");
                motionElement.Opacity = 0;
            }
            if (motionPlayer != null) { motionPlayer.Pause(); SetMotionSource(null); }
            DropMotionFrame();
            return;
        }
        motionHiding = true;
        var element = motionElement;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        var compositor = visual.Compositor;
        var anim = compositor.CreateScalarKeyFrameAnimation();
        anim.InsertKeyFrame(1f, 0f, compositor.CreateCubicBezierEasingFunction(new(0.4f, 0f), new(1f, 1f)));
        anim.Duration = TimeSpan.FromMilliseconds(200);
        var batch = motionFadeBatch = compositor.CreateScopedBatch(CompositionBatchTypes.Animation);
        motionFadeCompleted = (_, _) => {
            CancelMotionFade();
            if (released || own != motionGeneration) return;
            motionHiding = false;
            visual.StopAnimation("Opacity");
            element.Opacity = 0;
            if (motionPlayer != null) { motionPlayer.Pause(); SetMotionSource(null); }
            DropMotionFrame();
        };
        batch.Completed += motionFadeCompleted;
        visual.StartAnimation("Opacity", anim);
        batch.End();
    }

    private void DropMotionFrame()
    {
        motionFramePending = false;
        StopMotionFps();
        lock (motionGate) { motionFrame?.Dispose(); motionFrame = null; }
    }

    private void MotionFrameAvailable(MediaPlayer sender, object args)
    {
        Interlocked.Increment(ref motionDelivered);
        if (motionCompat) QueueMotionCanvasFrame(sender); else PresentMotionFrame(sender);
    }

    // Swap chain path, on the decoder's callback thread: a frame that arrives while the previous one is still
    // being presented is dropped instead of queued.
    private void PresentMotionFrame(MediaPlayer sender)
    {
        int own = Volatile.Read(ref motionGeneration);
        if (!Monitor.TryEnter(motionGate)) { Interlocked.Increment(ref motionDropped); return; }
        bool presented = false;
        try {
            if (released || !ReferenceEquals(sender, motionPlayer) || own != Volatile.Read(ref motionGeneration)) return;
            presented = RenderMotionLocked(sender);
        } catch (Exception error) {
            HandleMotionRenderErrorLocked(error, own);
            return;
        } finally { Monitor.Exit(motionGate); }
        if (!presented) return;
        Interlocked.Increment(ref motionFramesDrawn);
        Interlocked.Increment(ref motionPresented);
        // Reveal only after a decoded frame is actually on the swap chain. Retried on later frames until it sticks:
        // a hide racing the first frame must not leave the cover video hidden (and motion.fps silent) for the load.
        if (Volatile.Read(ref motionShown) || Interlocked.Exchange(ref motionRevealQueued, 1) == 1) return;
        if (!DispatcherQueue.TryEnqueue(() => {
            Volatile.Write(ref motionRevealQueued, 0);
            if (released || own != motionGeneration || motionPanel == null || motionUrl == null) return;
            RevealMotion(motionPanel);
        })) Volatile.Write(ref motionRevealQueued, 0);
    }

    // Must hold motionGate. Copies a new frame when a source is supplied, then draws the latest one.
    private bool RenderMotionLocked(MediaPlayer? source)
    {
        var device = CanvasDevice.GetSharedDevice();
        if (source != null) {
            var session = source.PlaybackSession;
            uint width = session.NaturalVideoWidth, height = session.NaturalVideoHeight;
            if (width == 0 || height == 0) return false;
            if (motionFrame == null || motionFrame.Device != device || motionFrame.SizeInPixels.Width != width || motionFrame.SizeInPixels.Height != height) {
                motionFrame?.Dispose();
                motionFrame = new CanvasRenderTarget(device, width, height, 96, global::Windows.Graphics.DirectX.DirectXPixelFormat.B8G8R8A8UIntNormalized, CanvasAlphaMode.Ignore);
            }
            source.CopyFrameToVideoSurface(motionFrame);
        }
        var chain = motionChain;
        if (chain == null || motionWidth <= 0 || motionHeight <= 0) return false;
        if (Math.Abs(chain.Size.Width - motionWidth) > 0.5 || Math.Abs(chain.Size.Height - motionHeight) > 0.5 || Math.Abs(chain.Dpi - motionDpi) > 0.01)
            chain.ResizeBuffers(motionWidth, motionHeight, motionDpi);
        using (var drawing = chain.CreateDrawingSession(Microsoft.UI.Colors.Transparent))
            DrawMotionFrame(drawing, new(0, 0, chain.Size.Width, chain.Size.Height), motionRadius);
        chain.Present(0);
        return motionFrame != null && source != null;
    }

    private void HandleMotionRenderErrorLocked(Exception error, int own)
    {
        bool lost = motionChain?.Device.IsDeviceLost(error.HResult) == true || motionFrame?.Device.IsDeviceLost(error.HResult) == true;
        motionFrame?.Dispose(); motionFrame = null;
        if (lost) {
            // The shared device is replaced after a loss; rebuild the swap chain on the UI thread.
            motionChain?.Dispose(); motionChain = null;
            DispatcherQueue.TryEnqueue(() => {
                if (released || motionPanel == null) return;
                motionPanel.SwapChain = null;
                EnsureMotionChain();
            });
            return;
        }
        DispatcherQueue.TryEnqueue(() => {
            if (released || own != motionGeneration) return;
            SessionLog.Write("motion.render", "failed", error: error);
            string? key = motionKey; HideMotion(); motionKey = key;
        });
    }

    // Redraws the last frame (resize, DPI or corner change) off the UI thread.
    private void RequestMotionRedraw()
    {
        if (motionCompat || released) return;
        if (Interlocked.Exchange(ref motionRedrawQueued, 1) != 0) return;
        ThreadPool.QueueUserWorkItem(_ => {
            Interlocked.Exchange(ref motionRedrawQueued, 0);
            lock (motionGate) {
                if (released) return;
                try { RenderMotionLocked(null); }
                catch (Exception error) { HandleMotionRenderErrorLocked(error, Volatile.Read(ref motionGeneration)); }
            }
        });
    }

    private void MotionPanelSizeChanged(object sender, SizeChangedEventArgs args) => EnsureMotionChain();
    private void MotionPanelScaleChanged(SwapChainPanel sender, object args) => EnsureMotionChain();

    private void EnsureMotionChain()
    {
        if (released || motionPanel == null) return;
        double width = motionPanel.ActualWidth, height = motionPanel.ActualHeight;
        if (width <= 0 || height <= 0) return;
        bool created = false;
        lock (motionGate) {
            motionWidth = (float)width; motionHeight = (float)height;
            motionDpi = 96f * Math.Max(0.1f, motionPanel.CompositionScaleX);
            motionRadius = (float)artworkFrame.CornerRadius.TopLeft;
            if (motionChain == null) {
                try {
                    // Premultiplied (the default) keeps the rounded corners transparent over the static cover.
                    motionChain = new CanvasSwapChain(CanvasDevice.GetSharedDevice(), motionWidth, motionHeight, motionDpi);
                    created = true;
                } catch (Exception error) {
                    SessionLog.Write("motion.render", "swapchain-failed", error: error);
                    return;
                }
            }
        }
        if (created) motionPanel.SwapChain = motionChain;
        RequestMotionRedraw();
    }

    private void RevealMotion(FrameworkElement element)
    {
        if (motionShown || motionHiding) return;
        motionShown = true;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        visual.StopAnimation("Opacity");
        element.Opacity = 1;
        if (!PictureMotion) return;
        var compositor = visual.Compositor;
        var anim = compositor.CreateScalarKeyFrameAnimation();
        anim.InsertKeyFrame(0f, 0f);
        anim.InsertKeyFrame(1f, 1f, compositor.CreateCubicBezierEasingFunction(new(0f, 0f), new(0.2f, 1f)));
        anim.Duration = TimeSpan.FromMilliseconds(450);
        visual.StartAnimation("Opacity", anim);
    }

    private void StartMotionFps()
    {
        if (motionFpsTimer == null) {
            motionFpsTimer = DispatcherQueue.CreateTimer();
            motionFpsTimer.Interval = TimeSpan.FromSeconds(1); motionFpsTimer.IsRepeating = true;
            motionFpsTimer.Tick += ReportMotionFps;
        }
        motionFpsTick = Environment.TickCount64;
        Interlocked.Exchange(ref motionDelivered, 0); Interlocked.Exchange(ref motionPresented, 0); Interlocked.Exchange(ref motionDropped, 0);
        motionFpsTimer.Start();
    }
    private void StopMotionFps() => motionFpsTimer?.Stop();

    // Once per second while the cover video is visible; the file write runs on the thread pool so it never blocks.
    private void ReportMotionFps(Microsoft.UI.Dispatching.DispatcherQueueTimer sender, object args)
    {
        long now = Environment.TickCount64, elapsed = now - motionFpsTick;
        motionFpsTick = now;
        int delivered = Interlocked.Exchange(ref motionDelivered, 0);
        int presented = Interlocked.Exchange(ref motionPresented, 0);
        int dropped = Interlocked.Exchange(ref motionDropped, 0);
        if (released || !MotionVisible || !AppWindow.IsVisible) return;
        string outcome = $"mode={(motionCompat ? "canvas" : "swapchain")} delivered={delivered} presented={presented} dropped={dropped}";
        ThreadPool.QueueUserWorkItem(_ => { try { SessionLog.Write("motion.fps", outcome, elapsedMs: elapsed); } catch { } });
    }

    // Canvas (check-run) path: coalesce decoder events so a busy UI never accumulates a queue of obsolete frames.
    private void QueueMotionCanvasFrame(MediaPlayer sender)
    {
        int own = Volatile.Read(ref motionGeneration);
        if (Interlocked.Exchange(ref motionFrameQueued, 1) != 0) { Interlocked.Increment(ref motionDropped); return; }
        if (!DispatcherQueue.TryEnqueue(() => {
            Interlocked.Exchange(ref motionFrameQueued, 0);
            if (released || own != motionGeneration || sender != motionPlayer || motionUrl == null || motionView == null) return;
            motionFramePending = true;
            motionView.Invalidate();
        })) Interlocked.Exchange(ref motionFrameQueued, 0);
    }

    private void DrawMotion(CanvasControl sender, CanvasDrawEventArgs args)
    {
        if (released || motionPlayer == null || (motionUrl == null && !motionHiding)) return;
        try {
            var session = motionPlayer.PlaybackSession;
            uint width = session.NaturalVideoWidth, height = session.NaturalVideoHeight;
            if (width == 0 || height == 0 || sender.ActualWidth <= 0 || sender.ActualHeight <= 0) return;
            if (motionFramePending) {
                if (motionFrame == null || motionFrame.SizeInPixels.Width != width || motionFrame.SizeInPixels.Height != height) {
                    motionFrame?.Dispose();
                    motionFrame = new CanvasRenderTarget(sender, width, height, 96, global::Windows.Graphics.DirectX.DirectXPixelFormat.B8G8R8A8UIntNormalized, CanvasAlphaMode.Ignore);
                }
                motionPlayer.CopyFrameToVideoSurface(motionFrame);
                motionFramePending = false;
                Interlocked.Increment(ref motionFramesDrawn);
                Interlocked.Increment(ref motionPresented);
            }
            if (motionFrame == null) return;
            var destination = new global::Windows.Foundation.Rect(0, 0, sender.ActualWidth, sender.ActualHeight);
            DrawMotionFrame(args.DrawingSession, destination, (float)artworkFrame.CornerRadius.TopLeft);
            // Reveal only after a decoded frame has actually been drawn, never on PlaybackState alone.
            RevealMotion(sender);
        } catch (Exception error) when (!sender.Device.IsDeviceLost(error.HResult)) {
            SessionLog.Write("motion.render", "failed", error: error);
            string? key = motionKey; HideMotion(); motionKey = key;
        }
    }

    // Callable from any thread: the corner radius is passed in, never read from XAML here.
    private void DrawMotionFrame(CanvasDrawingSession drawing, global::Windows.Foundation.Rect destination, float radius)
    {
        if (motionFrame == null) return;
        double width = motionFrame.Size.Width, height = motionFrame.Size.Height;
        double scale = Math.Max(destination.Width / width, destination.Height / height);
        double cropWidth = destination.Width / scale, cropHeight = destination.Height / scale;
        var source = new global::Windows.Foundation.Rect((width - cropWidth) / 2, (height - cropHeight) / 2, cropWidth, cropHeight);
        using var clip = CanvasGeometry.CreateRoundedRectangle(drawing, destination, radius, radius);
        using (drawing.CreateLayer(1, clip)) drawing.DrawImage(motionFrame, destination, source);
    }
    private void MotionFailed(MediaPlayer sender, MediaPlayerFailedEventArgs args) => DispatcherQueue.TryEnqueue(() => {
        if (released) return;
        if (motionKey != null) MotionKnown[motionKey] = new(null, long.MaxValue);
        string? key = motionKey; HideMotion(); motionKey = key;
    });

    private void ReleaseMotion()
    {
        CancelMotionFade();
        motionHiding = false;
        if (motionRetryTimer != null) { motionRetryTimer.Stop(); motionRetryTimer.Tick -= RetryMotion; motionRetryTimer = null; }
        if (motionPlayer == null) return;
        motionPlayer.VideoFrameAvailable -= MotionFrameAvailable; motionPlayer.MediaFailed -= MotionFailed;
        motionPlayer.Pause(); SetMotionSource(null);
        if (motionView != null) { motionView.Draw -= DrawMotion; motionView.RemoveFromVisualTree(); }
        if (motionFpsTimer != null) { motionFpsTimer.Stop(); motionFpsTimer.Tick -= ReportMotionFps; motionFpsTimer = null; }
        if (motionPanel != null) {
            motionPanel.SizeChanged -= MotionPanelSizeChanged; motionPanel.CompositionScaleChanged -= MotionPanelScaleChanged;
            motionPanel.SwapChain = null; motionPanel.RemoveFromVisualTree();
        }
        lock (motionGate) { motionChain?.Dispose(); motionChain = null; motionFrame?.Dispose(); motionFrame = null; }
        motionPlayer.Dispose(); motionPlayer = null; motionView = null; motionPanel = null; motionElement = null; motionUrl = null; motionKey = null;
    }

    // Isolated opt-in QA, driven by --visual-players --motion-check. The backend of a check run never contacts
    // the provider, so the data directory must already hold the video of at least one fixture album.
    internal async Task<object> VerifyMotionAsync(string directory)
    {
        void Require(bool condition, string message) { if (!condition) throw new InvalidOperationException(message); }
        async Task<bool> Wait(Func<bool> condition, int milliseconds) {
            long start = Environment.TickCount64;
            while (!condition() && Environment.TickCount64 - start < milliseconds) { model.Tick(); await Task.Delay(40); }
            return condition();
        }
        var rows = model.Library.Tracks.Select(track => model.Describe(new("local", track.Id))).ToArray();
        Require(Full && rows.Length >= 2, "Se necesitan al menos dos canciones para comprobar las portadas animadas.");
        var states = new List<object>();
        SongRow? animated = null, still = null;
        foreach (var row in rows) {
            await model.PlayCollectionAsync([row]); model.Tick(); ResetBigPicture();
            Require(await Wait(() => visualQueueId == model.Current?.Entry.QueueId && !sceneSwitching, 6000), "La escena no llegó a la canción de prueba.");
            RefreshMotion();
            bool shown = await Wait(() => MotionVisible && MotionPlaying, 7000);
            states.Add(new { row.Title, row.Album, shown });
            if (shown) animated ??= row; else still ??= row;
        }
        Require(animated != null, "Ninguna canción de prueba mostró su portada animada.");
        Require(still != null, "Todas las canciones mostraron vídeo: falta el caso sin portada animada.");
        await model.PlayCollectionAsync([animated!]); model.Tick(); ResetBigPicture();
        Require(await Wait(() => MotionVisible && MotionPlaying, 7000), "La portada animada no volvió al repetir su álbum.");
        var size = motionPlayer!.PlaybackSession; uint width = size.NaturalVideoWidth, height = size.NaturalVideoHeight;
        Require(motionPlayer.IsLoopingEnabled && motionPlayer.IsMuted && !motionPlayer.CommandManager.IsEnabled, "El vídeo no está en bucle, silenciado y fuera de los controles del sistema.");
        Require(motionPlayer.IsVideoFrameServerEnabled && motionFrame != null, "No se dibujó ningún fotograma en la superficie recortable.");
        Require(Math.Abs(motionView!.ActualWidth - artworkFrame.ActualWidth) < 1 && Math.Abs(motionView.ActualHeight - artworkFrame.ActualHeight) < 1, "El vídeo no ocupa el hueco de la portada.");
        int framesBefore = motionFramesDrawn;
        Require(await Wait(() => motionFramesDrawn >= framesBefore + 10, 4000), "La portada mostró una imagen fija en vez de vídeo.");
        // Position can stay at zero for this silent frame-server player. Decoder events beyond the
        // complete clip duration prove it loops instead of merely retaining its final frame.
        Require(size.NaturalDuration > TimeSpan.Zero, "No se obtuvo la duración del vídeo.");
        await Task.Delay(size.NaturalDuration + TimeSpan.FromMilliseconds(300));
        int afterClip = motionFramesDrawn;
        Require(await Wait(() => MotionPlaying && motionFramesDrawn >= afterClip + 10, 4000), "El vídeo dejó de entregar fotogramas después de la duración del clip.");
        await CaptureAsync(Path.Combine(directory, "motion-playing.png"));
        var cornerChecks = new List<object>();
        // Read pixels from the same GPU drawing path, at two cover sizes, including after a resize while paused.
        async Task CheckCorners(string name) {
            Require(motionFrame != null, "Se perdió el fotograma durante la prueba de esquinas.");
            int w = (int)Math.Round(motionView.ActualWidth), h = (int)Math.Round(motionView.ActualHeight);
            using var target = new CanvasRenderTarget(motionView, w, h, 96);
            using (var draw = target.CreateDrawingSession()) { draw.Clear(Microsoft.UI.Colors.Transparent); DrawMotionFrame(draw, new(0, 0, w, h), (float)artworkFrame.CornerRadius.TopLeft); }
            byte[] pixels = target.GetPixelBytes();
            int[] alpha = [pixels[3], pixels[(w - 1) * 4 + 3], pixels[((h - 1) * w) * 4 + 3], pixels[(h * w - 1) * 4 + 3]];
            Require(alpha.All(a => a == 0) && pixels[((h / 2) * w + w / 2) * 4 + 3] == 255, "El vídeo no tiene las cuatro esquinas transparentes y el centro opaco.");
            await target.SaveAsync(Path.Combine(directory, name + "-cover.png"), CanvasBitmapFileFormat.Png);
            cornerChecks.Add(new { w, h, alpha, radius = artworkFrame.CornerRadius.TopLeft });
        }
        await CheckCorners("motion-playing");
        int hold = Array.IndexOf(Environment.GetCommandLineArgs(), "--motion-hold");
        if (hold >= 0) await Task.Delay(int.Parse(Environment.GetCommandLineArgs()[hold + 1]));
        await model.ToggleAsync(); model.Tick(); UpdatePlayback();
        Require(await Wait(() => !MotionPlaying, 4000) && MotionVisible, "Pausar la música no detuvo el vídeo en su último fotograma.");
        await Task.Delay(250); int pausedFrames = motionFramesDrawn;
        await Task.Delay(500); Require(motionFramesDrawn == pausedFrames, "El renderizador siguió procesando vídeo en pausa.");
        AppWindow.SetPresenter(Microsoft.UI.Windowing.AppWindowPresenterKind.Overlapped); AppWindow.Resize(new(1100, 780));
        await Task.Delay(600); await CheckCorners("motion-paused-resized");
        await CaptureAsync(Path.Combine(directory, "motion-paused-resized.png"));
        await model.ToggleAsync(); model.Tick(); UpdatePlayback();
        Require(await Wait(() => MotionPlaying, 4000), "Reanudar la música no reanudó el vídeo.");
        await model.PlayCollectionAsync([still!]); model.Tick();
        Require(await Wait(() => visualQueueId == model.Current?.Entry.QueueId && !sceneSwitching && !MotionVisible, 6000), "El vídeo siguió visible en un álbum sin portada animada.");
        model.Settings.MotionArt = false;
        await model.PlayCollectionAsync([animated!]); model.Tick(); ResetBigPicture();
        Require(!await Wait(() => MotionVisible, 2500), "El ajuste desactivado no impidió la portada animada.");
        model.Settings.MotionArt = true; model.Settings.Effects = false; ResetBigPicture();
        Require(!await Wait(() => MotionVisible, 2500), "Sin movimiento ambiental siguió apareciendo la portada animada.");
        model.Settings.Effects = true; ResetBigPicture();
        Require(await Wait(() => MotionVisible && MotionPlaying, 7000), "Reactivar los ajustes no recuperó la portada animada.");
        string retryKey = MotionAlbum(animated!.Entry)!;
        HideMotion(); MotionKnown[retryKey] = new(null, Environment.TickCount64 + 350); RefreshMotion();
        Require(!MotionVisible, "Un resultado negativo no conservó la portada fija durante su espera.");
        Require(await Wait(() => MotionVisible && MotionPlaying, 5000), "El resultado negativo no venció sin cambiar de álbum.");
        Close();
        Require(await Wait(() => !MotionPlaying, 4000), "Cerrar la pantalla completa no detuvo el vídeo.");
        return new { states, width, height, framesDrawn = motionFramesDrawn, cornerChecks, loops = true, muted = true, pausesWithMusic = true, pausedRendererSleeps = true, negativeExpires = true, hiddenWithoutVideo = true, settingOff = true, effectsOff = true, closedStops = true };
    }
}
